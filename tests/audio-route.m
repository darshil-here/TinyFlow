#import <AVFoundation/AVFoundation.h>
#import <AudioToolbox/AudioToolbox.h>
#import <CoreAudio/CoreAudio.h>

#include <stdio.h>
#include <stdlib.h>

static const AudioDeviceID testDevice = 42;

static AudioDeviceID testDefaultDevice = 42;
static AudioDeviceID testUnitDevice = 42;
static UInt32 testDeviceAlive = 1;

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
    if (self.failStart) {
        if (error != NULL) *error = nil;
        return NO;
    }
    self.running = YES;
    return YES;
}
@end

static OSStatus test_get_property(const AudioObjectPropertyAddress *address, void *out) {
    switch (address->mSelector) {
        case kAudioHardwarePropertyDefaultInputDevice:
            *(AudioDeviceID *)out = testDefaultDevice;
            return noErr;
        case kAudioDevicePropertyDeviceIsAlive:
            *(UInt32 *)out = testDeviceAlive;
            return noErr;
        case kAudioDevicePropertyStreamConfiguration: {
            AudioBufferList *buffers = out;
            buffers->mNumberBuffers = 1;
            buffers->mBuffers[0].mNumberChannels = 1;
            return noErr;
        }
        default:
            return kAudioHardwareUnknownPropertyError;
    }
}

static void reset_hardware(void) {
    testDefaultDevice = testDevice;
    testUnitDevice = testDevice;
    testDeviceAlive = 1;
}

// Exercise the real capture and notification handlers without accessing a microphone.
#define AVAudioEngine TestEngine
#define AVAudioInputNode TestInput
#define AudioObjectHasProperty(...) YES
#define AudioObjectGetPropertyData(id, address, size, qualifier, outSize, out) test_get_property(address, out)
#define AudioObjectGetPropertyDataSize(id, address, size, qualifier, out) (*(out) = sizeof(AudioBufferList), noErr)
#define AudioObjectAddPropertyListenerBlock(...) noErr
#define AudioObjectRemovePropertyListenerBlock(...) noErr
#define AudioUnitSetProperty(...) noErr
#define AudioUnitGetProperty(unit, property, scope, element, out, size) (*(AudioDeviceID *)(out) = testUnitDevice, noErr)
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

static void deliver_audio(TestInput *input) {
    AVAudioPCMBuffer *buffer = [[AVAudioPCMBuffer alloc] initWithPCMFormat:input.format frameCapacity:4800];
    buffer.frameLength = 4800;
    for (AVAudioFrameCount i = 0; i < buffer.frameLength; i++) {
        buffer.floatChannelData[0][i] = 0.1f;
    }
    input.tap(buffer, [AVAudioTime timeWithSampleTime:0 atRate:input.format.sampleRate]);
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
        check(completions == 1 && callbackError.code == TFAudioErrorRouteChanged && !engine.isRunning,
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
        check(completions == 1 && callbackError.code == TFAudioErrorDisconnected && !engine.isRunning,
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
        check(completions == 1 && callbackError.code == TFAudioErrorRouteChanged && !engine.isRunning,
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
        check(completions == 1 && callbackError.code == TFAudioErrorEngineStartFailed && !engine.isRunning,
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

        puts("Audio configuration notification tests passed.");
    }
    return EXIT_SUCCESS;
}
