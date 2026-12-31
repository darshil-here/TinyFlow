#import <AVFoundation/AVFoundation.h>
#import <AudioToolbox/AudioToolbox.h>
#import <CoreAudio/CoreAudio.h>

#include <stdio.h>
#include <stdlib.h>

static const AudioDeviceID testDevice = 42;

static AudioDeviceID testDefaultDevice = 42;
static AudioDeviceID testUnitDevice = 42;
static UInt32 testDeviceAlive = 1;
static BOOL testFailAllStarts = NO;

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
    testFailAllStarts = NO;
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

        puts("Audio configuration notification and zero-frame tests passed.");
    }
    return EXIT_SUCCESS;
}
