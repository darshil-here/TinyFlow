#import <AVFoundation/AVFoundation.h>
#import <AudioToolbox/AudioToolbox.h>
#import <CoreAudio/CoreAudio.h>

#include "tinyflow-settings.h"

#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static const AudioDeviceID testDevice = 42;

static AudioDeviceID testDefaultDevice = 42;
static AudioDeviceID testUnitDevice = 42;
static UInt32 testDeviceAlive = 1;
static BOOL testFailAllStarts = NO;
static UInt32 testDeviceTransport = kAudioDeviceTransportTypeBuiltIn;
static NSString *const testDeviceUIDString = @"test-device-42";

typedef struct {
    AudioDeviceID id;
    char uid[64];
    UInt32 transport;
    UInt32 inputChannels;
    UInt32 alive;
    UInt32 hidden;
} TestExtraDevice;

static const UInt32 kTestMaxExtraDevices = 4;
static TestExtraDevice testExtraDevices[4];
static UInt32 testExtraDeviceCount = 0;

static AudioDeviceID testDefaultOutputDevice = 100;
static AudioDeviceID testOutputDevice = 100;
static UInt32 testOutputAlive = 1;
static UInt32 testOutputHasMute = 1;
static UInt32 testOutputHasVolume = 1;
static UInt32 testOutputMute = 0;
static Float32 testOutputVolume = 0.8f;
static UInt32 testOutputMuteSetCalls = 0;
static UInt32 testOutputVolumeSetCalls = 0;

static BOOL testPreferBuiltinMic = YES;
static BOOL testTurnOffMic = YES;
static TFOtherAudioAction testOtherAudioAction = TFOtherAudioActionDoNothing;

static TestExtraDevice *test_find_extra(AudioDeviceID deviceID) {
    for (UInt32 i = 0; i < testExtraDeviceCount; i++) {
        if (testExtraDevices[i].id == deviceID) return &testExtraDevices[i];
    }
    return NULL;
}

static void test_add_extra_device(AudioDeviceID deviceID, const char *uid, UInt32 transport,
                                  UInt32 inputChannels, UInt32 alive, UInt32 hidden) {
    if (testExtraDeviceCount >= kTestMaxExtraDevices) return;
    TestExtraDevice *d = &testExtraDevices[testExtraDeviceCount++];
    memset(d, 0, sizeof(*d));
    d->id = deviceID;
    snprintf(d->uid, sizeof(d->uid), "%s", uid ?: "");
    d->transport = transport;
    d->inputChannels = inputChannels;
    d->alive = alive;
    d->hidden = hidden;
}

@interface TestInput : NSObject
@property (nonatomic, strong) AVAudioFormat *format;
@property (nonatomic, copy) AVAudioNodeTapBlock tap;
@property (nonatomic) BOOL throwOnFormatQuery;
@end

@implementation TestInput
- (AudioUnit)audioUnit { return (AudioUnit)(intptr_t)1; }
- (AVAudioFormat *)inputFormatForBus:(AVAudioNodeBus)bus {
    (void)bus;
    if (self.throwOnFormatQuery) {
        [NSException raise:@"TestAudioException" format:@"Simulated format query failure."];
    }
    return self.format;
}
- (AVAudioFormat *)outputFormatForBus:(AVAudioNodeBus)bus { (void)bus; return self.format; }
- (void)installTapOnBus:(AVAudioNodeBus)bus bufferSize:(AVAudioFrameCount)frames
                 format:(AVAudioFormat *)format block:(AVAudioNodeTapBlock)tap {
    (void)bus; (void)frames; (void)format;
    self.tap = tap;
}
- (void)removeTapOnBus:(AVAudioNodeBus)bus { (void)bus; self.tap = nil; }
@end

@interface TestEngine : NSObject
@property (nonatomic, strong) TestInput *inputNode;
@property (nonatomic, getter=isRunning) BOOL running;
@property (nonatomic) NSUInteger starts;
@property (nonatomic) BOOL failStart;
@end

static __weak TestEngine *latestEngine;

@implementation TestEngine
- (instancetype)init {
    if ((self = [super init])) {
        _inputNode = [TestInput new];
        _inputNode.format = [[AVAudioFormat alloc] initStandardFormatWithSampleRate:48000 channels:1];
        latestEngine = self;
    }
    return self;
}
- (void)prepare {}
- (void)stop { self.running = NO; }
- (void)reset {}
- (BOOL)startAndReturnError:(NSError **)error {
    self.starts++;
    if (self.failStart || testFailAllStarts) {
        if (error != NULL) *error = nil;
        return NO;
    }
    self.running = YES;
    return YES;
}
@end

static OSStatus test_get_property(AudioDeviceID deviceID,
                                  const AudioObjectPropertyAddress *address,
                                  UInt32 qualifierSize,
                                  const void *qualifier,
                                  UInt32 *ioSize,
                                  void *out) {
    UInt32 size = ioSize != NULL ? *ioSize : 0;
    switch (address->mSelector) {
        case kAudioHardwarePropertyDefaultInputDevice:
            *(AudioDeviceID *)out = testDefaultDevice;
            return noErr;
        case kAudioHardwarePropertyDefaultOutputDevice:
            *(AudioDeviceID *)out = testDefaultOutputDevice;
            return noErr;
        case kAudioHardwarePropertyDevices: {
            AudioDeviceID ids[1 + 4];
            UInt32 count = 0;
            ids[count++] = testDevice;
            for (UInt32 i = 0; i < testExtraDeviceCount; i++) {
                ids[count++] = testExtraDevices[i].id;
            }
            if (size < count * sizeof(AudioDeviceID)) return kAudioHardwareBadPropertySizeError;
            memcpy(out, ids, count * sizeof(AudioDeviceID));
            if (ioSize != NULL) *ioSize = count * sizeof(AudioDeviceID);
            return noErr;
        }
        case kAudioHardwarePropertyTranslateUIDToDevice: {
            if (qualifier == NULL || qualifierSize != sizeof(CFStringRef)) {
                return kAudioHardwareUnknownPropertyError;
            }
            CFStringRef cfUID = *(const CFStringRef *)qualifier;
            NSString *uid = (__bridge NSString *)cfUID;
            AudioDeviceID matched = kAudioObjectUnknown;
            if ([uid isEqualToString:testDeviceUIDString]) {
                matched = testDevice;
            } else {
                for (UInt32 i = 0; i < testExtraDeviceCount; i++) {
                    if ([uid isEqualToString:[NSString stringWithUTF8String:testExtraDevices[i].uid]]) {
                        matched = testExtraDevices[i].id;
                        break;
                    }
                }
            }
            *(AudioDeviceID *)out = matched;
            return noErr;
        }
        case kAudioDevicePropertyDeviceIsAlive:
            if (deviceID == testDevice) {
                *(UInt32 *)out = testDeviceAlive;
                return noErr;
            }
            if (deviceID == testOutputDevice) {
                *(UInt32 *)out = testOutputAlive;
                return noErr;
            }
            if (test_find_extra(deviceID) != NULL) {
                *(UInt32 *)out = test_find_extra(deviceID)->alive;
                return noErr;
            }
            return kAudioHardwareUnknownPropertyError;
        case kAudioDevicePropertyIsHidden:
            if (deviceID == testDevice || deviceID == testOutputDevice) {
                *(UInt32 *)out = 0;
                return noErr;
            }
            if (test_find_extra(deviceID) != NULL) {
                *(UInt32 *)out = test_find_extra(deviceID)->hidden;
                return noErr;
            }
            return kAudioHardwareUnknownPropertyError;
        case kAudioDevicePropertyTransportType:
            if (deviceID == testDevice) {
                *(UInt32 *)out = testDeviceTransport;
                return noErr;
            }
            if (test_find_extra(deviceID) != NULL) {
                *(UInt32 *)out = test_find_extra(deviceID)->transport;
                return noErr;
            }
            if (deviceID == testOutputDevice) {
                *(UInt32 *)out = kAudioDeviceTransportTypeBuiltIn;
                return noErr;
            }
            return kAudioHardwareUnknownPropertyError;
        case kAudioDevicePropertyStreamConfiguration: {
            AudioBufferList *buffers = out;
            if (deviceID == testDevice) {
                buffers->mNumberBuffers = 1;
                buffers->mBuffers[0].mNumberChannels = 1;
                return noErr;
            }
            if (test_find_extra(deviceID) != NULL) {
                buffers->mNumberBuffers = 1;
                buffers->mBuffers[0].mNumberChannels = test_find_extra(deviceID)->inputChannels;
                return noErr;
            }
            buffers->mNumberBuffers = 1;
            buffers->mBuffers[0].mNumberChannels = 0;
            return noErr;
        }
        case kAudioDevicePropertyDeviceUID: {
            NSString *uid = nil;
            if (deviceID == testDevice) uid = testDeviceUIDString;
            else if (test_find_extra(deviceID) != NULL) {
                uid = [NSString stringWithUTF8String:test_find_extra(deviceID)->uid];
            } else if (deviceID == testOutputDevice) {
                uid = @"test-output-100";
            }
            if (uid == nil) return kAudioHardwareUnknownPropertyError;
            *(CFStringRef *)out = CFRetain((__bridge CFStringRef)uid);
            return noErr;
        }
        case kAudioObjectPropertyName: {
            *(CFStringRef *)out = CFRetain(CFSTR("Test Audio Device"));
            return noErr;
        }
        case kAudioDevicePropertyMute:
            if (deviceID != testOutputDevice || !testOutputAlive || !testOutputHasMute ||
                address->mElement != kAudioObjectPropertyElementMain) {
                return kAudioHardwareUnknownPropertyError;
            }
            *(UInt32 *)out = testOutputMute;
            return noErr;
        case kAudioDevicePropertyVolumeScalar:
            if (deviceID != testOutputDevice || !testOutputAlive || !testOutputHasVolume ||
                address->mElement != kAudioObjectPropertyElementMain) {
                return kAudioHardwareUnknownPropertyError;
            }
            *(Float32 *)out = testOutputVolume;
            return noErr;
        default:
            return kAudioHardwareUnknownPropertyError;
    }
}

static OSStatus test_get_property_size(AudioObjectPropertyAddress *address, UInt32 *outSize) {
    if (address->mSelector == kAudioHardwarePropertyDevices) {
        *outSize = (1 + testExtraDeviceCount) * sizeof(AudioDeviceID);
        return noErr;
    }
    *outSize = sizeof(AudioBufferList);
    return noErr;
}

static OSStatus test_set_property(AudioDeviceID deviceID,
                                  const AudioObjectPropertyAddress *address,
                                  UInt32 qualifierSize,
                                  const void *qualifier,
                                  UInt32 size,
                                  const void *data) {
    (void)qualifierSize; (void)qualifier;
    if (address->mSelector == kAudioDevicePropertyMute) {
        if (deviceID != testOutputDevice || !testOutputAlive || !testOutputHasMute ||
            address->mElement != kAudioObjectPropertyElementMain || size != sizeof(UInt32)) {
            return kAudioHardwareUnknownPropertyError;
        }
        testOutputMute = *(const UInt32 *)data;
        testOutputMuteSetCalls++;
        return noErr;
    }
    if (address->mSelector == kAudioDevicePropertyVolumeScalar) {
        if (deviceID != testOutputDevice || !testOutputAlive || !testOutputHasVolume ||
            address->mElement != kAudioObjectPropertyElementMain || size != sizeof(Float32)) {
            return kAudioHardwareUnknownPropertyError;
        }
        testOutputVolume = *(const Float32 *)data;
        testOutputVolumeSetCalls++;
        return noErr;
    }
    return kAudioHardwareUnknownPropertyError;
}

static OSStatus test_unit_set_property(AudioUnit unit, AudioUnitPropertyID property,
                                       AudioUnitScope scope, AudioUnitElement element,
                                       const void *data, UInt32 size) {
    (void)unit; (void)scope; (void)element;
    if (property == kAudioOutputUnitProperty_CurrentDevice && data != NULL && size == sizeof(AudioDeviceID)) {
        testUnitDevice = *(const AudioDeviceID *)data;
    }
    return noErr;
}

BOOL tf_setting_prefer_builtin_mic(void) { return testPreferBuiltinMic; }
BOOL tf_setting_turn_off_mic_when_not_dictating(void) { return testTurnOffMic; }
TFOtherAudioAction tf_setting_other_audio_action(void) { return testOtherAudioAction; }

static void reset_hardware(void) {
    testDefaultDevice = testDevice;
    testUnitDevice = testDevice;
    testDeviceAlive = 1;
    testFailAllStarts = NO;
    testDeviceTransport = kAudioDeviceTransportTypeBuiltIn;
    testExtraDeviceCount = 0;
    testDefaultOutputDevice = testOutputDevice;
    testOutputAlive = 1;
    testOutputHasMute = 1;
    testOutputHasVolume = 1;
    testOutputMute = 0;
    testOutputVolume = 0.8f;
    testOutputMuteSetCalls = 0;
    testOutputVolumeSetCalls = 0;
    testPreferBuiltinMic = YES;
    testTurnOffMic = YES;
    testOtherAudioAction = TFOtherAudioActionDoNothing;
}

// Exercise the real capture and notification handlers without accessing a microphone.
#define AVAudioEngine TestEngine
#define AVAudioInputNode TestInput
#define AudioObjectHasProperty(...) YES
#define AudioObjectGetPropertyData(id, address, qsize, qualifier, outSize, out) test_get_property(id, address, qsize, qualifier, outSize, out)
#define AudioObjectGetPropertyDataSize(id, address, qsize, qualifier, out) test_get_property_size(address, out)
#define AudioObjectSetPropertyData(id, address, qsize, qualifier, size, data) test_set_property(id, address, qsize, qualifier, size, data)
#define AudioObjectAddPropertyListenerBlock(...) noErr
#define AudioObjectRemovePropertyListenerBlock(...) noErr
#define AudioUnitSetProperty(unit, property, scope, element, data, size) test_unit_set_property(unit, property, scope, element, data, size)
#define AudioUnitGetProperty(unit, property, scope, element, out, size) (*(AudioDeviceID *)(out) = testUnitDevice, noErr)
#define TF_AUDIO_NO_FRAMES_TIMEOUT_SECONDS 0.4
#import "../native/audio.m"

static void check(BOOL passed, NSString *detail) {
    if (!passed) {
        fprintf(stderr, "%s\n", detail.UTF8String);
        exit(EXIT_FAILURE);
    }
}

static void configuration_changed(TestEngine *engine) {
    [NSNotificationCenter.defaultCenter postNotificationName:AVAudioEngineConfigurationChangeNotification
                                                       object:engine];
    [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
}

static void deliver_samples(TestInput *input, float value) {
    AVAudioPCMBuffer *buffer = [[AVAudioPCMBuffer alloc] initWithPCMFormat:input.format frameCapacity:4800];
    buffer.frameLength = 4800;
    for (AVAudioFrameCount i = 0; i < buffer.frameLength; i++) {
        buffer.floatChannelData[0][i] = value;
    }
    input.tap(buffer, [AVAudioTime timeWithSampleTime:0 atRate:input.format.sampleRate]);
}

static void deliver_audio(TestInput *input) {
    deliver_samples(input, 0.1f);
}

static void deliver_silence(TestInput *input) {
    deliver_samples(input, 0.0f);
}

static void pump_run_loop(NSTimeInterval seconds) {
    [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:seconds]];
}

static void test_prefer_builtin_mic_routing(void) {
    NSError *err = nil;
    TFAudioCapture *capture = [TFAudioCapture new];
    TFAudioEnded ended = ^(NSError * _Nullable e) { (void)e; };

    // Default Bluetooth with a built-in input available routes to the built-in mic.
    reset_hardware();
    testDeviceTransport = kAudioDeviceTransportTypeBluetooth;
    test_add_extra_device(43, "built-in-43", kAudioDeviceTransportTypeBuiltIn, 1, 1, 0);
    check([capture startWithDeviceUID:@"" ended:ended error:&err],
          @"Bluetooth default with built-in available must start.");
    check(testUnitDevice == 43 && capture.session->_boundDeviceID == 43,
          @"Prefer built-in mic must route Bluetooth System Default to the built-in input.");
    [capture cancel];

    // Bluetooth LE defaults also route to the built-in input.
    reset_hardware();
    testDeviceTransport = kAudioDeviceTransportTypeBluetoothLE;
    test_add_extra_device(43, "built-in-43", kAudioDeviceTransportTypeBuiltIn, 1, 1, 0);
    check([capture startWithDeviceUID:@"" ended:ended error:&err],
          @"Bluetooth LE default with built-in available must start.");
    check(testUnitDevice == 43 && capture.session->_boundDeviceID == 43,
          @"Prefer built-in mic must route Bluetooth LE System Default to the built-in input.");
    [capture cancel];

    // No built-in input with channels falls back to the default device.
    reset_hardware();
    testDeviceTransport = kAudioDeviceTransportTypeBluetooth;
    test_add_extra_device(43, "built-in-43", kAudioDeviceTransportTypeBuiltIn, 0, 1, 0);
    check([capture startWithDeviceUID:@"" ended:ended error:&err],
          @"Bluetooth default without built-in input must fall back to default.");
    check(testUnitDevice == testDevice && capture.session->_boundDeviceID == testDevice,
          @"Missing built-in input channels must fall back to the default microphone.");
    [capture cancel];

    // Hidden built-in input is ignored.
    reset_hardware();
    testDeviceTransport = kAudioDeviceTransportTypeBluetooth;
    test_add_extra_device(43, "built-in-43", kAudioDeviceTransportTypeBuiltIn, 1, 1, 1);
    check([capture startWithDeviceUID:@"" ended:ended error:&err],
          @"Bluetooth default with only hidden built-in input must start.");
    check(testUnitDevice == testDevice && capture.session->_boundDeviceID == testDevice,
          @"Hidden built-in input must not be selected.");
    [capture cancel];

    // Turning the preference off keeps the Bluetooth default.
    reset_hardware();
    testPreferBuiltinMic = NO;
    testDeviceTransport = kAudioDeviceTransportTypeBluetooth;
    test_add_extra_device(43, "built-in-43", kAudioDeviceTransportTypeBuiltIn, 1, 1, 0);
    check([capture startWithDeviceUID:@"" ended:ended error:&err],
          @"Prefer built-in OFF must start on the default microphone.");
    check(testUnitDevice == testDevice && capture.session->_boundDeviceID == testDevice,
          @"Prefer built-in OFF must keep the Bluetooth default microphone.");
    [capture cancel];

    // Explicit UID is always honored, even for a Bluetooth device while built-in exists.
    reset_hardware();
    testDeviceTransport = kAudioDeviceTransportTypeBluetooth;
    test_add_extra_device(43, "built-in-43", kAudioDeviceTransportTypeBuiltIn, 1, 1, 0);
    check([capture startWithDeviceUID:testDeviceUIDString ended:ended error:&err],
          @"Explicit Bluetooth UID must start when built-in exists.");
    check(testUnitDevice == testDevice && capture.session->_boundDeviceID == testDevice,
          @"Explicit microphone UID must always be honored.");
    [capture cancel];

    // Non-Bluetooth default is used even if another built-in device exists.
    reset_hardware();
    testDeviceTransport = kAudioDeviceTransportTypeBuiltIn;
    test_add_extra_device(43, "built-in-43", kAudioDeviceTransportTypeBuiltIn, 1, 1, 0);
    check([capture startWithDeviceUID:@"" ended:ended error:&err],
          @"Built-in default must start.");
    check(testUnitDevice == testDevice && capture.session->_boundDeviceID == testDevice,
          @"Built-in default must not be replaced by another built-in device.");
    [capture cancel];

    // Explicit built-in UID works while the default is Bluetooth.
    reset_hardware();
    testDeviceTransport = kAudioDeviceTransportTypeBluetooth;
    test_add_extra_device(43, "built-in-43", kAudioDeviceTransportTypeBuiltIn, 1, 1, 0);
    check([capture startWithDeviceUID:@"built-in-43" ended:ended error:&err],
          @"Explicit built-in UID must start.");
    check(testUnitDevice == 43 && capture.session->_boundDeviceID == 43,
          @"Explicit built-in microphone UID must bind that device.");
    [capture cancel];
    reset_hardware();
}

static void test_warm_idle_lifecycle(void) {
    reset_hardware();
    testTurnOffMic = NO;
    NSError *startError = nil;
    __block NSError *callbackError = nil;
    __block NSUInteger completions = 0;
    TFAudioEnded ended = ^(NSError * _Nullable e) {
        callbackError = e;
        completions++;
    };

    TFAudioCapture *first = [TFAudioCapture new];
    check([first startWithDeviceUID:@"" ended:ended error:&startError],
          @"Warm lifecycle fixture must start.");
    TestEngine *engine = latestEngine;
    check(engine.isRunning && engine.starts == 1, @"Initial warm capture must start the engine once.");
    deliver_audio(engine.inputNode);
    deliver_audio(engine.inputNode);
    NSData *firstPCM = [first stop];
    check(firstPCM.length >= 3000 * sizeof(float), @"Warm capture must return recorded audio.");
    check(engine.isRunning && engine.inputNode.tap != nil && engine.starts == 1 && first.session == nil,
          @"Stopping with turn-off-mic OFF must keep the engine and tap warm.");

    // Idle frames are discarded and the zero-frame watchdog must not run while idle.
    deliver_audio(engine.inputNode);
    deliver_audio(engine.inputNode);
    pump_run_loop(kTFAudioNoFramesTimeoutSeconds + 0.25);
    check(completions == 0 && engine.isRunning && engine.starts == 1,
          @"Idle frames must be discarded and the watchdog must not fire while idle.");

    // Warm start reuses the engine, resets state, and excludes idle frames.
    TFAudioCapture *second = [TFAudioCapture new];
    check([second startWithDeviceUID:@"" ended:ended error:&startError],
          @"Warm start must succeed.");
    check(latestEngine == engine && engine.starts == 1,
          @"Warm start must reuse the existing engine without restarting it.");
    deliver_audio(engine.inputNode);
    NSData *secondPCM = [second stop];
    check(secondPCM.length >= 1000 * sizeof(float) && secondPCM.length <= 2000 * sizeof(float),
          @"Warm recording must reset the buffer and discard idle frames.");
    check(engine.isRunning && engine.inputNode.tap != nil && engine.starts == 1,
          @"Warm stop must keep the engine ready again.");

    // Cancel keeps the engine warm and discards later frames.
    TFAudioCapture *third = [TFAudioCapture new];
    check([third startWithDeviceUID:@"" ended:ended error:&startError],
          @"Warm restart after stop must succeed.");
    check(engine.starts == 1, @"Warm restart after stop must not restart the engine.");
    [third cancel];
    check(engine.isRunning && engine.inputNode.tap != nil && completions == 0,
          @"Cancel with turn-off-mic OFF must keep the engine warm.");
    deliver_audio(engine.inputNode);
    pump_run_loop(kTFAudioNoFramesTimeoutSeconds + 0.25);
    check(completions == 0 && engine.isRunning,
          @"Cancelled warm session must discard idle frames without firing the watchdog.");

    // Watchdog runs only while actively recording.
    TFAudioCapture *fourth = [TFAudioCapture new];
    check([fourth startWithDeviceUID:@"" ended:ended error:&startError],
          @"Warm restart after cancel must succeed.");
    check(engine.starts == 1, @"Warm restart after cancel must not restart the engine.");
    pump_run_loop(kTFAudioNoFramesTimeoutSeconds + 0.25);
    check(completions == 1 && callbackError.code == TFAudioErrorNoFrames &&
          !engine.isRunning && engine.inputNode.tap == nil,
          @"Zero-frame watchdog must fire only while actively recording and tear down the engine.");

    // Route/configuration change while idle: same device/format restarts the warm engine.
    reset_hardware();
    testTurnOffMic = NO;
    completions = 0;
    callbackError = nil;
    TFAudioCapture *warmA = [TFAudioCapture new];
    check([warmA startWithDeviceUID:@"" ended:ended error:&startError],
          @"Idle route fixture must start.");
    engine = latestEngine;
    [warmA cancel];
    check(engine.isRunning && engine.inputNode.tap != nil, @"Idle route fixture must be warm.");
    NSUInteger startsBefore = engine.starts;
    engine.running = NO;
    configuration_changed(engine);
    check(completions == 0 && engine.isRunning && engine.starts == startsBefore + 1 &&
          engine.inputNode.tap != nil,
          @"Same-route configuration change while idle must restart the warm engine cleanly.");

    // Incompatible format while idle degrades cleanly; next capture starts fresh.
    engine.inputNode.format = [[AVAudioFormat alloc] initStandardFormatWithSampleRate:44100 channels:1];
    configuration_changed(engine);
    check(completions == 0 && !engine.isRunning && engine.inputNode.tap == nil,
          @"Incompatible format while idle must tear down the warm engine without erroring a capture.");
    TFAudioCapture *freshCapture = [TFAudioCapture new];
    check([freshCapture startWithDeviceUID:@"" ended:ended error:&startError],
          @"Capture after degraded warm engine must start fresh.");
    TestEngine *freshEngine = latestEngine;
    check(freshEngine != engine && freshEngine.isRunning && freshEngine.starts == 1,
          @"Capture after degraded warm engine must create a fresh engine.");
    [freshCapture cancel];
    check(freshEngine.isRunning && freshEngine.inputNode.tap != nil,
          @"Fresh capture must become warm after cancel.");
    testDefaultDevice = testDevice + 3;
    configuration_changed(freshEngine);
    check(completions == 0 && !freshEngine.isRunning && freshEngine.inputNode.tap == nil,
          @"Default input change while idle must degrade the warm engine cleanly.");

    // Turning the preference ON releases the warm engine and tap.
    reset_hardware();
    testTurnOffMic = NO;
    TFAudioCapture *warmB = [TFAudioCapture new];
    check([warmB startWithDeviceUID:@"" ended:ended error:&startError],
          @"Pref-release fixture must start.");
    engine = latestEngine;
    [warmB cancel];
    check(engine.isRunning && engine.inputNode.tap != nil, @"Pref-release fixture must be warm.");
    testTurnOffMic = YES;
    tf_audio_preferences_changed();
    check(!engine.isRunning && engine.inputNode.tap == nil,
          @"Turning Turn off mic when not dictating ON must release the warm engine and mic.");

    // Shutdown releases the warm engine as well (quit path).
    reset_hardware();
    testTurnOffMic = NO;
    TFAudioCapture *warmC = [TFAudioCapture new];
    check([warmC startWithDeviceUID:@"" ended:ended error:&startError],
          @"Shutdown fixture must start.");
    engine = latestEngine;
    [warmC cancel];
    check(engine.isRunning && engine.inputNode.tap != nil, @"Shutdown fixture must be warm.");
    tf_audio_shutdown();
    check(!engine.isRunning && engine.inputNode.tap == nil,
          @"tf_audio_shutdown must release the warm engine and mic.");
    testTurnOffMic = YES;
    tf_audio_shutdown();
    reset_hardware();
}

static void test_other_audio_actions(void) {
    // Do Nothing leaves output untouched.
    reset_hardware();
    testOtherAudioAction = TFOtherAudioActionDoNothing;
    testOutputMute = 0;
    testOutputVolume = 0.8f;
    tf_audio_other_audio_begin();
    check(testOutputMute == 0 && fabsf(testOutputVolume - 0.8f) < 0.0001f &&
          testOutputMuteSetCalls == 0 && testOutputVolumeSetCalls == 0,
          @"Do Nothing must not change output mute or volume.");
    tf_audio_other_audio_end();
    check(testOutputMuteSetCalls == 0 && testOutputVolumeSetCalls == 0,
          @"Do Nothing end must not touch output properties.");

    // Mute and restore an unmuted output device.
    reset_hardware();
    testOtherAudioAction = TFOtherAudioActionMute;
    testOutputMute = 0;
    tf_audio_other_audio_begin();
    check(testOutputMute == 1 && testOutputMuteSetCalls == 1 &&
          fabsf(testOutputVolume - 0.8f) < 0.0001f && testOutputVolumeSetCalls == 0,
          @"Mute must mute the default output device during dictation.");
    tf_audio_other_audio_end();
    check(testOutputMute == 0 && testOutputMuteSetCalls == 2,
          @"Mute end must restore the previous unmuted state.");

    // Restore a previously muted output device.
    reset_hardware();
    testOtherAudioAction = TFOtherAudioActionMute;
    testOutputMute = 1;
    tf_audio_other_audio_begin();
    check(testOutputMute == 1, @"Mute must keep an already-muted device muted.");
    testOutputMute = 0;
    tf_audio_other_audio_end();
    check(testOutputMute == 1, @"Mute end must restore the previous muted state.");

    // Unavailable output device or unsupported property is left untouched.
    reset_hardware();
    testOtherAudioAction = TFOtherAudioActionMute;
    testDefaultOutputDevice = kAudioObjectUnknown;
    tf_audio_other_audio_begin();
    tf_audio_other_audio_end();
    check(testOutputMute == 0 && testOutputMuteSetCalls == 0,
          @"Mute must not clobber when no output device is available.");

    reset_hardware();
    testOtherAudioAction = TFOtherAudioActionMute;
    testOutputHasMute = 0;
    tf_audio_other_audio_begin();
    tf_audio_other_audio_end();
    check(testOutputMute == 0 && testOutputMuteSetCalls == 0,
          @"Mute must not clobber when the output device has no mute property.");

    // Lower Volume lowers to 20% and restores.
    reset_hardware();
    testOtherAudioAction = TFOtherAudioActionLowerVolume;
    testOutputVolume = 0.8f;
    tf_audio_other_audio_begin();
    check(fabsf(testOutputVolume - 0.16f) < 0.001f && testOutputVolumeSetCalls == 1 &&
          testOutputMuteSetCalls == 0,
          @"Lower Volume must lower the default output volume to 20%.");
    tf_audio_other_audio_end();
    check(fabsf(testOutputVolume - 0.8f) < 0.001f && testOutputVolumeSetCalls == 2,
          @"Lower Volume end must restore the previous volume.");

    // A user volume change during dictation is preserved instead of overwritten.
    reset_hardware();
    testOtherAudioAction = TFOtherAudioActionLowerVolume;
    testOutputVolume = 0.8f;
    tf_audio_other_audio_begin();
    check(fabsf(testOutputVolume - 0.16f) < 0.001f, @"Lower Volume fixture must lower output.");
    testOutputVolume = 0.55f;
    tf_audio_other_audio_end();
    check(fabsf(testOutputVolume - 0.55f) < 0.001f && testOutputVolumeSetCalls == 1,
          @"Lower Volume restore must not overwrite a user volume change during recording.");

    // Unsupported volume property or unavailable device is not clobbered.
    reset_hardware();
    testOtherAudioAction = TFOtherAudioActionLowerVolume;
    testOutputHasVolume = 0;
    testOutputVolume = 0.8f;
    tf_audio_other_audio_begin();
    tf_audio_other_audio_end();
    check(fabsf(testOutputVolume - 0.8f) < 0.0001f && testOutputVolumeSetCalls == 0,
          @"Lower Volume must not clobber when the output device has no volume property.");

    reset_hardware();
    testOtherAudioAction = TFOtherAudioActionLowerVolume;
    testDefaultOutputDevice = kAudioObjectUnknown;
    testOutputVolume = 0.8f;
    tf_audio_other_audio_begin();
    tf_audio_other_audio_end();
    check(fabsf(testOutputVolume - 0.8f) < 0.0001f && testOutputVolumeSetCalls == 0,
          @"Lower Volume must not clobber when no output device is available.");

    // Device disappearing before stop skips restore safely.
    reset_hardware();
    testOtherAudioAction = TFOtherAudioActionLowerVolume;
    testOutputVolume = 0.8f;
    tf_audio_other_audio_begin();
    check(testOutputVolumeSetCalls == 1, @"Lower Volume fixture must lower output.");
    testOutputAlive = 0;
    tf_audio_other_audio_end();
    check(testOutputVolumeSetCalls == 1 && fabsf(testOutputVolume - 0.16f) < 0.001f,
          @"Lower Volume restore must skip an unavailable output device without crashing.");

    reset_hardware();
}

int main(void) {
    @autoreleasepool {
        TFAudioCapture *capture = [TFAudioCapture new];
        __block NSError *callbackError = nil;
        __block NSUInteger completions = 0;
        NSError *startError = nil;

        // 1. Healthy running engine ignores queued same-route/same-format notification.
        reset_hardware();
        check([capture startWithDeviceUID:@"" ended:^(NSError *error) {
            callbackError = error;
            completions++;
        } error:&startError], startError.localizedDescription ?: @"Could not start fixture capture.");
        TestEngine *engine = latestEngine;

        configuration_changed(engine);
        check(completions == 0 && engine.starts == 1 && engine.isRunning,
              callbackError.localizedDescription ?: @"A queued configuration event stopped a healthy capture.");
        deliver_audio(engine.inputNode);

        // 2. Stopped engine resumes on same device/format and preserves PCM across interruption.
        engine.running = NO;
        configuration_changed(engine);
        check(completions == 0 && engine.starts == 2 && engine.isRunning && engine.inputNode.tap != nil,
              callbackError.localizedDescription ?: @"Capture did not resume on the same input format.");
        deliver_audio(engine.inputNode);
        check([capture stop].length >= 3000 * sizeof(float), @"Recovery lost audio from one side of the interruption.");

        // Queued notification arriving after stop is ignored.
        configuration_changed(engine);
        check(completions == 0 && engine.starts == 2 && !engine.isRunning,
              @"Post-stop configuration notification must be ignored.");

        // 3. Incompatible hardware format ends capture once with TFAudioErrorRouteChanged.
        reset_hardware();
        callbackError = nil;
        completions = 0;
        check([capture startWithDeviceUID:@"" ended:^(NSError *error) {
            callbackError = error;
            completions++;
        } error:&startError], startError.localizedDescription ?: @"Could not restart fixture capture.");
        engine = latestEngine;
        engine.running = NO;
        engine.inputNode.format = [[AVAudioFormat alloc] initStandardFormatWithSampleRate:44100 channels:1];
        configuration_changed(engine);
        check(completions == 1 && callbackError.code == TFAudioErrorRouteChanged && !engine.isRunning &&
              [callbackError.localizedDescription containsString:@"route or format changed"] &&
              [callbackError.localizedDescription containsString:@"Settings"],
              @"An incompatible hardware format must end capture with a route error once.");

        // 4. AUHAL bound to a different device ends capture with TFAudioErrorRouteChanged.
        reset_hardware();
        callbackError = nil;
        completions = 0;
        check([capture startWithDeviceUID:@"" ended:^(NSError *error) {
            callbackError = error;
            completions++;
        } error:&startError], startError.localizedDescription ?: @"Could not start device-rebind fixture.");
        engine = latestEngine;
        testUnitDevice = testDevice + 1;
        configuration_changed(engine);
        check(completions == 1 && callbackError.code == TFAudioErrorRouteChanged && !engine.isRunning,
              @"A rebound AUHAL device must end capture with a route error.");

        // 5. Disconnected device ends capture with TFAudioErrorDisconnected.
        reset_hardware();
        callbackError = nil;
        completions = 0;
        check([capture startWithDeviceUID:@"" ended:^(NSError *error) {
            callbackError = error;
            completions++;
        } error:&startError], startError.localizedDescription ?: @"Could not start disconnect fixture.");
        engine = latestEngine;
        testDeviceAlive = 0;
        configuration_changed(engine);
        check(completions == 1 && callbackError.code == TFAudioErrorDisconnected && !engine.isRunning &&
              [callbackError.localizedDescription containsString:@"disconnected"] &&
              [callbackError.localizedDescription containsString:@"Settings"],
              @"A disconnected microphone must end capture with a disconnect error.");

        // 6. Default input change while following default ends capture with TFAudioErrorRouteChanged.
        reset_hardware();
        callbackError = nil;
        completions = 0;
        check([capture startWithDeviceUID:@"" ended:^(NSError *error) {
            callbackError = error;
            completions++;
        } error:&startError], startError.localizedDescription ?: @"Could not start default-change fixture.");
        engine = latestEngine;
        testDefaultDevice = testDevice + 2;
        configuration_changed(engine);
        check(completions == 1 && callbackError.code == TFAudioErrorRouteChanged && !engine.isRunning &&
              [callbackError.localizedDescription containsString:@"default microphone changed"] &&
              [callbackError.localizedDescription containsString:@"Settings"],
              @"Changing default input while following default must end capture with a route error.");

        // 7. Exhausting restart limit ends capture with TFAudioErrorEngineStartFailed.
        reset_hardware();
        callbackError = nil;
        completions = 0;
        check([capture startWithDeviceUID:@"" ended:^(NSError *error) {
            callbackError = error;
            completions++;
        } error:&startError], startError.localizedDescription ?: @"Could not start restart-limit fixture.");
        engine = latestEngine;
        for (NSUInteger i = 0; i < kTFAudioMaxConfigurationRestarts; i++) {
            engine.running = NO;
            configuration_changed(engine);
            check(completions == 0 && engine.isRunning, @"Expected recovery within restart budget.");
        }
        engine.running = NO;
        configuration_changed(engine);
        check(completions == 1 && callbackError.code == TFAudioErrorEngineStartFailed && !engine.isRunning &&
              [callbackError.localizedDescription containsString:@"Could not resume microphone capture"] &&
              [callbackError.localizedDescription containsString:@"lid"] &&
              [callbackError.localizedDescription containsString:@"Settings"],
              @"Exceeding restart budget must fail with TFAudioErrorEngineStartFailed.");

        // 8. startAndReturnError returning NO with nil error still ends with TFAudioErrorEngineStartFailed.
        reset_hardware();
        callbackError = nil;
        completions = 0;
        check([capture startWithDeviceUID:@"" ended:^(NSError *error) {
            callbackError = error;
            completions++;
        } error:&startError], startError.localizedDescription ?: @"Could not start failed-restart fixture.");
        engine = latestEngine;
        engine.running = NO;
        engine.failStart = YES;
        configuration_changed(engine);
        check(completions == 1 && callbackError.code == TFAudioErrorEngineStartFailed && !engine.isRunning,
              @"Failed engine restart with nil error must fail with TFAudioErrorEngineStartFailed.");

        // 9. NSException during format query is caught and ends capture with TFAudioErrorRouteChanged.
        reset_hardware();
        callbackError = nil;
        completions = 0;
        check([capture startWithDeviceUID:@"" ended:^(NSError *error) {
            callbackError = error;
            completions++;
        } error:&startError], startError.localizedDescription ?: @"Could not start exception fixture.");
        engine = latestEngine;
        engine.inputNode.throwOnFormatQuery = YES;
        configuration_changed(engine);
        check(completions == 1 && callbackError.code == TFAudioErrorRouteChanged && !engine.isRunning,
              @"Exception querying input format must be caught and end with a route error.");

        // 10. Pending tap completion (_ending = YES) is not restarted or clobbered by configuration change.
        reset_hardware();
        callbackError = nil;
        completions = 0;
        check([capture startWithDeviceUID:@"" ended:^(NSError *error) {
            callbackError = error;
            completions++;
        } error:&startError], startError.localizedDescription ?: @"Could not start ending-race fixture.");
        engine = latestEngine;
        capture.session->_ending = YES;
        engine.running = NO;
        testDeviceAlive = 0;
        configuration_changed(engine);
        check(completions == 0 && engine.starts == 1 && !engine.isRunning,
              @"Configuration change must not restart or clobber a session that is already ending.");
        [capture cancel];

        // 11. Missing/unavailable input device and initial engine start failures have actionable messages.
        reset_hardware();
        callbackError = nil;
        completions = 0;
        testDefaultDevice = kAudioObjectUnknown;
        NSError *noDeviceError = nil;
        check(![capture startWithDeviceUID:@"" ended:^(NSError *error) {
            callbackError = error;
            completions++;
        } error:&noDeviceError] &&
              noDeviceError.code == TFAudioErrorDeviceUnavailable &&
              [noDeviceError.localizedDescription containsString:@"No input microphone"] &&
              [noDeviceError.localizedDescription containsString:@"Settings"],
              @"Missing default input must explain no input device and how to recover.");

        reset_hardware();
        NSError *selectedError = nil;
        check(![capture startWithDeviceUID:@"missing-device-uid" ended:^(NSError *error) {
            callbackError = error;
            completions++;
        } error:&selectedError] &&
              selectedError.code == TFAudioErrorDeviceUnavailable &&
              [selectedError.localizedDescription containsString:@"selected microphone is unavailable"] &&
              [selectedError.localizedDescription containsString:@"Settings"],
              @"Unavailable selected input must explain how to recover.");

        reset_hardware();
        testFailAllStarts = YES;
        NSError *startFailureError = nil;
        check(![capture startWithDeviceUID:@"" ended:^(NSError *error) {
            callbackError = error;
            completions++;
        } error:&startFailureError] &&
              startFailureError.code == TFAudioErrorEngineStartFailed &&
              [startFailureError.localizedDescription containsString:@"Could not start microphone capture"] &&
              [startFailureError.localizedDescription containsString:@"lid"] &&
              [startFailureError.localizedDescription containsString:@"Settings"],
              @"Initial engine start failure must explain likely causes and recovery.");
        testFailAllStarts = NO;

        // 12. Running engine with zero frames ends asynchronously with TFAudioErrorNoFrames.
        reset_hardware();
        callbackError = nil;
        completions = 0;
        check([capture startWithDeviceUID:@"" ended:^(NSError *error) {
            callbackError = error;
            completions++;
        } error:&startError], startError.localizedDescription ?: @"Could not start no-frames fixture.");
        engine = latestEngine;
        pump_run_loop(kTFAudioNoFramesTimeoutSeconds + 0.25);
        check(completions == 1 && callbackError.code == TFAudioErrorNoFrames && !engine.isRunning &&
              engine.inputNode.tap == nil &&
              [callbackError.localizedDescription containsString:@"No audio frames"] &&
              [callbackError.localizedDescription containsString:@"lid"] &&
              [callbackError.localizedDescription containsString:@"Settings"],
              @"Zero-frame capture must end once with a clear microphone error.");

        // 13. Silent but working capture still counts frames and must not trigger the watchdog.
        reset_hardware();
        callbackError = nil;
        completions = 0;
        check([capture startWithDeviceUID:@"" ended:^(NSError *error) {
            callbackError = error;
            completions++;
        } error:&startError], startError.localizedDescription ?: @"Could not start silent fixture.");
        engine = latestEngine;
        deliver_silence(engine.inputNode);
        pump_run_loop(kTFAudioNoFramesTimeoutSeconds + 0.25);
        check(completions == 0 && engine.isRunning,
              @"Silent frames must keep capture alive past the no-frames timeout.");
        NSData *silentPCM = [capture stop];
        check(silentPCM.length >= 1000 * sizeof(float),
              @"Silent frames must still be captured as audio samples.");
        pump_run_loop(0.05);
        check(completions == 0, @"Stopped capture must not emit a late watchdog error.");

        // 14. Stop with zero frames returns empty data and cancels the watchdog.
        reset_hardware();
        callbackError = nil;
        completions = 0;
        check([capture startWithDeviceUID:@"" ended:^(NSError *error) {
            callbackError = error;
            completions++;
        } error:&startError], startError.localizedDescription ?: @"Could not start stop-empty fixture.");
        engine = latestEngine;
        NSData *emptyPCM = [capture stop];
        check(emptyPCM.length == 0 && !engine.isRunning,
              @"Stopping before frames arrive must return empty PCM and stop the engine.");
        pump_run_loop(kTFAudioNoFramesTimeoutSeconds + 0.25);
        check(completions == 0,
              @"Watchdog must not fire after a normal stop with zero frames.");

        // 15. Cancel with zero frames discards the watchdog and releases the tap.
        reset_hardware();
        callbackError = nil;
        completions = 0;
        check([capture startWithDeviceUID:@"" ended:^(NSError *error) {
            callbackError = error;
            completions++;
        } error:&startError], startError.localizedDescription ?: @"Could not start cancel-empty fixture.");
        engine = latestEngine;
        [capture cancel];
        pump_run_loop(kTFAudioNoFramesTimeoutSeconds + 0.25);
        check(completions == 0 && !engine.isRunning && engine.inputNode.tap == nil,
              @"Cancelling with zero frames must release the tap and never fire the watchdog.");

        // 16. Optional chunk handler receives copied 16 kHz mono Float32 chunks off the audio thread
        // without changing the captured PCM returned by stop.
        reset_hardware();
        callbackError = nil;
        completions = 0;
        TFAudioCapture *chunkCapture = [TFAudioCapture new];
        dispatch_semaphore_t chunkSem = dispatch_semaphore_create(0);
        __block NSUInteger chunkCount = 0;
        __block NSUInteger chunkFrames = 0;
        __block BOOL chunkHasSpeechValue = NO;
        __block BOOL chunkRanOnMainThread = YES;
        chunkCapture.chunkHandler = ^(NSData *chunk) {
            chunkCount++;
            NSUInteger frames = chunk.length / sizeof(float);
            chunkFrames += frames;
            const float *values = (const float *)chunk.bytes;
            for (NSUInteger i = 0; i < frames; i++) {
                if (fabsf(values[i] - 0.1f) < 0.005f) {
                    chunkHasSpeechValue = YES;
                    break;
                }
            }
            chunkRanOnMainThread = [NSThread isMainThread];
            dispatch_semaphore_signal(chunkSem);
        };
        check([chunkCapture startWithDeviceUID:@"" ended:^(NSError *error) {
            callbackError = error;
            completions++;
        } error:&startError], startError.localizedDescription ?: @"Could not start chunk fixture.");
        engine = latestEngine;
        deliver_audio(engine.inputNode);
        long waitResult = dispatch_semaphore_wait(chunkSem,
            dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)));
        check(waitResult == 0 && chunkCount >= 1 && chunkFrames > 0,
              @"Chunk handler must receive converted audio chunks.");
        check(chunkHasSpeechValue,
              @"Chunk handler must receive converted 16 kHz mono Float32 samples.");
        check(!chunkRanOnMainThread,
              @"Chunk handler must be dispatched asynchronously off the real-time/main thread.");
        NSData *chunkPCM = [chunkCapture stop];
        check(chunkPCM.length >= 1000 * sizeof(float),
              @"Chunk handler must not alter captured PCM returned by stop.");
        pump_run_loop(0.05);
        check(completions == 0,
              @"Chunk capture must not emit a late capture error.");

        test_prefer_builtin_mic_routing();
        test_warm_idle_lifecycle();
        test_other_audio_actions();
        puts("Audio route, warm idle, and other-audio tests passed.");
    }
    return EXIT_SUCCESS;
}
