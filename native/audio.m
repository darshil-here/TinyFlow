/*
 * TinyFlow CoreAudio / AVAudioEngine microphone capture.
 *
 * Build flags: -fobjc-arc -framework Foundation -framework AVFoundation
 *              -framework AudioToolbox -framework CoreAudio
 *
 * Threading:
 *   - TFAudioCapture and tf_microphone_options() run on the main thread.
 *   - App-local device binding uses AudioUnitSetProperty(CurrentDevice) on the
 *     engine's input AUHAL unit; system default input is never mutated.
 *   - Audio is converted to native-endian 16 kHz mono Float32 in memory only
 *     (no temporary WAV files), strictly capped at 120 seconds.
 */

#if !__has_feature(objc_arc)
#error "native/audio.m must be compiled with -fobjc-arc"
#endif

#import "tinyflow-ui.h"

#import <AVFoundation/AVFoundation.h>
#import <AudioToolbox/AudioToolbox.h>
#import <CoreAudio/CoreAudio.h>
#import <Foundation/Foundation.h>

#include <math.h>
#include <os/lock.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

NS_ASSUME_NONNULL_BEGIN

static NSString *const kTFAudioErrorDomain = @"com.tinyflow.audio";

enum {
    TFAudioErrorBusy              = 1,
    TFAudioErrorDeviceUnavailable = 2,
    TFAudioErrorDeviceBindFailed  = 3,
    TFAudioErrorInvalidFormat     = 4,
    TFAudioErrorConverterFailed   = 5,
    TFAudioErrorEngineStartFailed = 6,
    TFAudioErrorDisconnected      = 7,
    TFAudioErrorRouteChanged      = 8,
    TFAudioErrorConversionFailed  = 9,
    TFAudioErrorNoFrames          = 10,
};

#ifndef TF_AUDIO_NO_FRAMES_TIMEOUT_SECONDS
#define TF_AUDIO_NO_FRAMES_TIMEOUT_SECONDS 2.0
#endif
static const NSTimeInterval kTFAudioNoFramesTimeoutSeconds = TF_AUDIO_NO_FRAMES_TIMEOUT_SECONDS;
static const double kTFAudioSampleRate = 16000.0;
static const float kTFAudioLevelFloorDb = -52.0f;
static const float kTFAudioLevelSpanDb = 38.0f;
static const size_t kTFAudioMaxSeconds = 120u;
static const size_t kTFAudioMaxSamples = 16000u * kTFAudioMaxSeconds;
static const size_t kTFAudioMaxBytes = kTFAudioMaxSamples * sizeof(float);
static const size_t kTFAudioInitialBytes = 16000u * 4u * sizeof(float);
static const AVAudioFrameCount kTFAudioTapBufferFrames = 1024u;
static const AVAudioFrameCount kTFAudioConverterPaddingFrames = 128u;
static const AVAudioFrameCount kTFAudioFlushBufferFrames = 2048u;
static const NSUInteger kTFAudioMaxConfigurationRestarts = 2;

static NSError *tf_audio_error(NSInteger code, NSString *description) {
    return [NSError errorWithDomain:kTFAudioErrorDomain
                               code:code
                           userInfo:@{ NSLocalizedDescriptionKey: description ?: @"Audio capture error." }];
}

static BOOL tf_audio_set_error(NSError * _Nullable * _Nullable outError, NSInteger code, NSString *description) {
    if (outError != NULL) {
        *outError = tf_audio_error(code, description);
    }
    return NO;
}

static NSString *tf_audio_no_frames_message(void) {
    return @"No audio frames arrived from the microphone. The microphone may be disconnected, the Mac lid may be closed, or no input device is available. Check the connection, reopen the lid, choose another input in Settings, and try again.";
}

static NSString *tf_audio_disconnected_message(void) {
    return @"Microphone was disconnected during recording. Check the connection, choose another input in Settings, and try again.";
}

static NSString *tf_audio_route_changed_message(void) {
    return @"The microphone route or format changed during recording. Check the input device or choose another input in Settings, and try again.";
}

static NSString *tf_audio_engine_start_message(void) {
    return @"Could not start microphone capture. The microphone may be disconnected, the Mac lid may be closed, or the input device may be unavailable. Check the connection, reopen the lid, choose another input in Settings, and try again.";
}

static NSString *tf_audio_resume_message(void) {
    return @"Could not resume microphone capture. The microphone may be disconnected, the Mac lid may be closed, or the input device may be unavailable. Check the connection, reopen the lid, choose another input in Settings, and try again.";
}

#pragma mark - CoreAudio Read-Only Enumeration & Resolution

static BOOL tf_audio_device_u32_property(AudioDeviceID deviceID,
                                         AudioObjectPropertySelector selector,
                                         AudioObjectPropertyScope scope,
                                         UInt32 *outValue) {
    if (deviceID == kAudioObjectUnknown || outValue == NULL) {
        return NO;
    }
    AudioObjectPropertyAddress addr = {
        selector,
        scope,
        kAudioObjectPropertyElementMain
    };
    if (!AudioObjectHasProperty(deviceID, &addr)) {
        return NO;
    }
    UInt32 value = 0;
    UInt32 size = sizeof(value);
    OSStatus status = AudioObjectGetPropertyData(deviceID, &addr, 0, NULL, &size, &value);
    if (status != noErr || size != sizeof(value)) {
        return NO;
    }
    *outValue = value;
    return YES;
}

static BOOL tf_audio_device_is_alive(AudioDeviceID deviceID) {
    UInt32 alive = 0;
    if (!tf_audio_device_u32_property(deviceID,
                                      kAudioDevicePropertyDeviceIsAlive,
                                      kAudioObjectPropertyScopeGlobal,
                                      &alive)) {
        return NO;
    }
    return alive != 0;
}

static BOOL tf_audio_device_is_hidden(AudioDeviceID deviceID) {
    UInt32 hidden = 0;
    if (!tf_audio_device_u32_property(deviceID,
                                      kAudioDevicePropertyIsHidden,
                                      kAudioObjectPropertyScopeGlobal,
                                      &hidden)) {
        return NO;
    }
    return hidden != 0;
}

static UInt32 tf_audio_device_input_channel_count(AudioDeviceID deviceID) {
    if (deviceID == kAudioObjectUnknown) {
        return 0;
    }
    AudioObjectPropertyAddress addr = {
        kAudioDevicePropertyStreamConfiguration,
        kAudioDevicePropertyScopeInput,
        kAudioObjectPropertyElementMain
    };
    if (!AudioObjectHasProperty(deviceID, &addr)) {
        return 0;
    }
    UInt32 size = 0;
    if (AudioObjectGetPropertyDataSize(deviceID, &addr, 0, NULL, &size) != noErr ||
        size < sizeof(AudioBufferList)) {
        return 0;
    }
    AudioBufferList *list = (AudioBufferList *)malloc(size);
    if (list == NULL) {
        return 0;
    }
    UInt32 channels = 0;
    if (AudioObjectGetPropertyData(deviceID, &addr, 0, NULL, &size, list) == noErr) {
        for (UInt32 i = 0; i < list->mNumberBuffers; ++i) {
            channels += list->mBuffers[i].mNumberChannels;
        }
    }
    free(list);
    return channels;
}

static NSString * _Nullable tf_audio_device_string_property(AudioDeviceID deviceID,
                                                            AudioObjectPropertySelector selector) {
    if (deviceID == kAudioObjectUnknown) {
        return nil;
    }
    AudioObjectPropertyAddress addr = {
        selector,
        kAudioObjectPropertyScopeGlobal,
        kAudioObjectPropertyElementMain
    };
    if (!AudioObjectHasProperty(deviceID, &addr)) {
        return nil;
    }
    CFStringRef value = NULL;
    UInt32 size = sizeof(value);
    OSStatus status = AudioObjectGetPropertyData(deviceID, &addr, 0, NULL, &size, &value);
    if (status != noErr || value == NULL) {
        return nil;
    }
    return CFBridgingRelease(value);
}

static NSString * _Nullable tf_audio_device_uid(AudioDeviceID deviceID) {
    return tf_audio_device_string_property(deviceID, kAudioDevicePropertyDeviceUID);
}

static NSString *tf_audio_device_name(AudioDeviceID deviceID) {
    NSString *name = tf_audio_device_string_property(deviceID, kAudioObjectPropertyName);
    if (name.length == 0) {
        name = tf_audio_device_string_property(deviceID, kAudioDevicePropertyDeviceNameCFString);
    }
    return name.length > 0 ? name : @"Microphone";
}

static AudioDeviceID tf_audio_default_input_device(void) {
    AudioObjectPropertyAddress addr = {
        kAudioHardwarePropertyDefaultInputDevice,
        kAudioObjectPropertyScopeGlobal,
        kAudioObjectPropertyElementMain
    };
    AudioDeviceID deviceID = kAudioObjectUnknown;
    UInt32 size = sizeof(deviceID);
    OSStatus status = AudioObjectGetPropertyData(kAudioObjectSystemObject, &addr, 0, NULL, &size, &deviceID);
    if (status != noErr || size != sizeof(deviceID)) {
        return kAudioObjectUnknown;
    }
    return deviceID;
}

static AudioDeviceID tf_audio_device_for_uid(NSString *uid) {
    if (uid.length == 0) {
        return kAudioObjectUnknown;
    }
    AudioObjectPropertyAddress addr = {
        kAudioHardwarePropertyTranslateUIDToDevice,
        kAudioObjectPropertyScopeGlobal,
        kAudioObjectPropertyElementMain
    };
    CFStringRef cfUID = (__bridge CFStringRef)uid;
    AudioDeviceID deviceID = kAudioObjectUnknown;
    UInt32 size = sizeof(deviceID);
    OSStatus status = AudioObjectGetPropertyData(kAudioObjectSystemObject,
                                                 &addr,
                                                 sizeof(cfUID),
                                                 &cfUID,
                                                 &size,
                                                 &deviceID);
    if (status != noErr || size != sizeof(deviceID)) {
        return kAudioObjectUnknown;
    }
    return deviceID;
}

static AudioDeviceID tf_audio_resolve_device(NSString *deviceUID,
                                             BOOL *outFollowedDefault,
                                             NSError * _Nullable * _Nullable outError) {
    BOOL followDefault = (deviceUID == nil || deviceUID.length == 0);
    if (outFollowedDefault != NULL) {
        *outFollowedDefault = followDefault;
    }

    AudioDeviceID deviceID = followDefault
        ? tf_audio_default_input_device()
        : tf_audio_device_for_uid(deviceUID);

    if (deviceID == kAudioObjectUnknown) {
        tf_audio_set_error(outError,
                           TFAudioErrorDeviceUnavailable,
                           followDefault
                               ? @"No input microphone is available. Check that a microphone is connected, reopen the lid if the Mac was closed, choose another input in Settings, and try again."
                               : @"The selected microphone is unavailable. Check that it is connected, choose another input in Settings, and try again.");
        return kAudioObjectUnknown;
    }
    if (!tf_audio_device_is_alive(deviceID)) {
        tf_audio_set_error(outError,
                           TFAudioErrorDeviceUnavailable,
                           followDefault
                               ? @"The default microphone is disconnected. Check the connection, choose another input in Settings, and try again."
                               : @"The selected microphone is disconnected. Check the connection, choose another input in Settings, and try again.");
        return kAudioObjectUnknown;
    }
    if (tf_audio_device_input_channel_count(deviceID) == 0) {
        tf_audio_set_error(outError,
                           TFAudioErrorDeviceUnavailable,
                           followDefault
                               ? @"The default audio device has no microphone input. Choose another input in Settings, and try again."
                               : @"The selected audio device has no microphone input. Choose another input in Settings, and try again.");
        return kAudioObjectUnknown;
    }
    return deviceID;
}

NSArray<NSDictionary<NSString *, NSString *> *> *tf_microphone_options(void) {
    @autoreleasepool {
        AudioObjectPropertyAddress addr = {
            kAudioHardwarePropertyDevices,
            kAudioObjectPropertyScopeGlobal,
            kAudioObjectPropertyElementMain
        };
        UInt32 size = 0;
        if (AudioObjectGetPropertyDataSize(kAudioObjectSystemObject, &addr, 0, NULL, &size) != noErr ||
            size < sizeof(AudioDeviceID)) {
            return @[];
        }
        UInt32 count = size / sizeof(AudioDeviceID);
        AudioDeviceID *devices = (AudioDeviceID *)calloc(count, sizeof(AudioDeviceID));
        if (devices == NULL) {
            return @[];
        }
        NSMutableArray<NSDictionary<NSString *, NSString *> *> *options = [NSMutableArray array];
        if (AudioObjectGetPropertyData(kAudioObjectSystemObject, &addr, 0, NULL, &size, devices) == noErr) {
            UInt32 returnedCount = size / sizeof(AudioDeviceID);
            for (UInt32 i = 0; i < returnedCount; ++i) {
                AudioDeviceID deviceID = devices[i];
                if (!tf_audio_device_is_alive(deviceID) || tf_audio_device_is_hidden(deviceID)) {
                    continue;
                }
                if (tf_audio_device_input_channel_count(deviceID) == 0) {
                    continue;
                }
                NSString *uid = tf_audio_device_uid(deviceID);
                if (uid.length == 0) {
                    continue;
                }
                NSString *name = tf_audio_device_name(deviceID);
                [options addObject:@{ @"uid": uid, @"name": name }];
            }
        }
        free(devices);

        [options sortUsingComparator:^NSComparisonResult(NSDictionary<NSString *, NSString *> *a,
                                                         NSDictionary<NSString *, NSString *> *b) {
            NSComparisonResult byName = [a[@"name"] localizedCaseInsensitiveCompare:b[@"name"]];
            if (byName != NSOrderedSame) {
                return byName;
            }
            return [a[@"uid"] compare:b[@"uid"]];
        }];
        return [options copy];
    }
}

#pragma mark - PCM Normalization & Bounded Append

static BOOL tf_audio_formats_compatible(AVAudioFormat *a, AVAudioFormat *b) {
    if (a == nil || b == nil) {
        return NO;
    }
    return a.sampleRate == b.sampleRate &&
           a.channelCount == b.channelCount &&
           a.commonFormat == b.commonFormat &&
           a.isInterleaved == b.isInterleaved;
}

static AudioDeviceID tf_audio_unit_device(AudioUnit unit) {
    if (unit == NULL) {
        return kAudioObjectUnknown;
    }
    AudioDeviceID device = kAudioObjectUnknown;
    UInt32 size = sizeof(device);
    OSStatus status = AudioUnitGetProperty(unit, kAudioOutputUnitProperty_CurrentDevice,
                                           kAudioUnitScope_Global, 0, &device, &size);
    return (status == noErr && size == sizeof(device)) ? device : kAudioObjectUnknown;
}

float tf_audio_compute_level(const float * _Nullable samples, size_t sample_count) {
    if (samples == NULL || sample_count == 0) {
        return 0.0f;
    }
    double sumSq = 0.0;
    size_t validCount = 0;
    for (size_t i = 0; i < sample_count; ++i) {
        float s = samples[i];
        if (!isfinite(s)) {
            continue;
        }
        if (s > 1.0f) {
            s = 1.0f;
        } else if (s < -1.0f) {
            s = -1.0f;
        }
        sumSq += (double)s * (double)s;
        validCount++;
    }
    if (validCount == 0) {
        return 0.0f;
    }
    float rms = (float)sqrt(sumSq / (double)validCount);
    if (!isfinite(rms) || rms <= 1e-6f) {
        return 0.0f;
    }
    float db = 20.0f * log10f(rms);
    float norm = (db - kTFAudioLevelFloorDb) / kTFAudioLevelSpanDb;
    if (!isfinite(norm) || norm <= 0.0f) {
        return 0.0f;
    }
    if (norm >= 1.0f) {
        return 1.0f;
    }
    return norm;
}

static size_t tf_audio_append_f32_bounded(NSMutableData *dst,
                                          const float *src,
                                          size_t count,
                                          BOOL *outLimitReached) {
    if (outLimitReached != NULL) {
        *outLimitReached = NO;
    }
    if (dst == nil || src == NULL || count == 0) {
        return 0;
    }
    size_t currentBytes = dst.length;
    if (currentBytes >= kTFAudioMaxBytes) {
        if (outLimitReached != NULL) {
            *outLimitReached = YES;
        }
        return 0;
    }
    size_t remainingSamples = (kTFAudioMaxBytes - currentBytes) / sizeof(float);
    size_t toCopy = count <= remainingSamples ? count : remainingSamples;
    if (toCopy == 0) {
        if (outLimitReached != NULL) {
            *outLimitReached = YES;
        }
        return 0;
    }
    size_t copyBytes = toCopy * sizeof(float);
    dst.length = currentBytes + copyBytes;
    float *outPtr = (float *)((uint8_t *)dst.mutableBytes + currentBytes);
    for (size_t i = 0; i < toCopy; ++i) {
        float s = src[i];
        if (!isfinite(s)) {
            s = 0.0f;
        } else if (s > 1.0f) {
            s = 1.0f;
        } else if (s < -1.0f) {
            s = -1.0f;
        }
        outPtr[i] = s;
    }
    if (toCopy < count || dst.length >= kTFAudioMaxBytes) {
        if (outLimitReached != NULL) {
            *outLimitReached = YES;
        }
    }
    return toCopy;
}

#pragma mark - Per-Capture Session

@interface _TFAudioSession : NSObject {
@public
    os_unfair_lock _lock;
    BOOL _active;
    BOOL _tapInstalled;
    BOOL _ending;
    AudioDeviceID _boundDeviceID;
    BOOL _followsDefault;
    BOOL _observingAlive;
    BOOL _observingDefault;
    NSUInteger _configurationRestarts;
    NSUInteger _capturedFrames;
    NSUInteger _watchdogToken;
    float _currentLevel;
}

@property (nonatomic, strong, nullable) AVAudioEngine *engine;
@property (nonatomic, strong, nullable) AVAudioFormat *inputFormat;
@property (nonatomic, strong, nullable) AVAudioFormat *targetFormat;
@property (nonatomic, strong, nullable) AVAudioConverter *converter;
@property (nonatomic, strong, nullable) NSMutableData *pcmData;
@property (nonatomic, copy, nullable) TFAudioEnded endedBlock;
@property (nonatomic, copy, nullable) TFAudioChunkHandler chunkHandler;
@property (nonatomic, strong, nullable) dispatch_queue_t chunkQueue;
@property (nonatomic, copy, nullable) AudioObjectPropertyListenerBlock aliveListener;
@property (nonatomic, copy, nullable) AudioObjectPropertyListenerBlock defaultListener;
@property (nonatomic, strong, nullable) id configObserver;

- (BOOL)isActiveLocked;
- (BOOL)isCapturingLocked;
- (float)currentLevelLocked;
- (void)handleEngineConfigurationChange;
- (void)handleTapBuffer:(AVAudioPCMBuffer *)buffer;
- (void)flushConverterLocked;
- (void)startNoFramesWatchdog;
- (void)teardownHardware;
- (void)finishAsyncWithError:(NSError * _Nullable)error;
- (NSData *)stopAndTakeData;
- (void)cancelAndDiscard;

@end

@implementation _TFAudioSession

- (instancetype)initWithEngine:(AVAudioEngine *)engine
                      deviceID:(AudioDeviceID)deviceID
                 followsDefault:(BOOL)followsDefault
                   inputFormat:(AVAudioFormat *)inputFormat
                  targetFormat:(AVAudioFormat *)targetFormat
                     converter:(AVAudioConverter *)converter
                         ended:(TFAudioEnded)ended {
    self = [super init];
    if (self != nil) {
        _lock = OS_UNFAIR_LOCK_INIT;
        _active = YES;
        _boundDeviceID = deviceID;
        _followsDefault = followsDefault;
        _engine = engine;
        _inputFormat = inputFormat;
        _targetFormat = targetFormat;
        _converter = converter;
        _pcmData = [[NSMutableData alloc] initWithCapacity:kTFAudioInitialBytes];
        _endedBlock = [ended copy];
        _chunkQueue = dispatch_queue_create("com.tinyflow.audio.chunks", DISPATCH_QUEUE_SERIAL);
    }
    return self;
}

- (BOOL)isActiveLocked {
    os_unfair_lock_lock(&_lock);
    BOOL active = _active;
    os_unfair_lock_unlock(&_lock);
    return active;
}

- (BOOL)isCapturingLocked {
    os_unfair_lock_lock(&_lock);
    BOOL capturing = _active && !_ending;
    os_unfair_lock_unlock(&_lock);
    return capturing;
}

- (float)currentLevelLocked {
    os_unfair_lock_lock(&_lock);
    float level = (_active && !_ending) ? _currentLevel : 0.0f;
    os_unfair_lock_unlock(&_lock);
    return (isfinite(level) && level > 0.0f) ? (level < 1.0f ? level : 1.0f) : 0.0f;
}

- (void)handleEngineConfigurationChange {
    if (![self isCapturingLocked]) {
        return;
    }

    if (!tf_audio_device_is_alive(_boundDeviceID)) {
        if ([self isCapturingLocked]) {
            [self finishAsyncWithError:tf_audio_error(TFAudioErrorDisconnected, tf_audio_disconnected_message())];
        }
        return;
    }
    if (_followsDefault && tf_audio_default_input_device() != _boundDeviceID) {
        if ([self isCapturingLocked]) {
            [self finishAsyncWithError:tf_audio_error(TFAudioErrorRouteChanged,
                                                      @"The default microphone changed during recording. Try again, or choose a fixed input in Settings.")];
        }
        return;
    }

    AVAudioEngine *engine = _engine;
    if (engine == nil) {
        return;
    }

    AudioDeviceID currentDevice = kAudioObjectUnknown;
    AVAudioFormat *hardwareFormat = nil;
    @try {
        AVAudioInputNode *input = engine.inputNode;
        currentDevice = tf_audio_unit_device(input.audioUnit);
        hardwareFormat = [input inputFormatForBus:0];
    } @catch (NSException *exception) {
        if ([self isCapturingLocked]) {
            NSString *detail = exception.reason.length > 0
                ? exception.reason
                : tf_audio_route_changed_message();
            [self finishAsyncWithError:tf_audio_error(TFAudioErrorRouteChanged, detail)];
        }
        return;
    }

    if (currentDevice != _boundDeviceID ||
        hardwareFormat.sampleRate != _inputFormat.sampleRate ||
        hardwareFormat.channelCount != _inputFormat.channelCount) {
        if ([self isCapturingLocked]) {
            [self finishAsyncWithError:tf_audio_error(TFAudioErrorRouteChanged, tf_audio_route_changed_message())];
        }
        return;
    }

    // A queued notification may arrive after the engine is already running on this route.
    if (engine.isRunning || ![self isCapturingLocked]) {
        return;
    }
    // With the same device and format, the tap and converter can keep using the existing buffers.
    if (_configurationRestarts < kTFAudioMaxConfigurationRestarts) {
        _configurationRestarts++;
        NSError *restartError = nil;
        @try {
            if ([engine startAndReturnError:&restartError]) {
                return;
            }
        } @catch (NSException *exception) {
            NSString *detail = exception.reason.length > 0
                ? exception.reason
                : tf_audio_resume_message();
            restartError = tf_audio_error(TFAudioErrorEngineStartFailed, detail);
        }
        if ([self isCapturingLocked]) {
            [self finishAsyncWithError:restartError ?: tf_audio_error(TFAudioErrorEngineStartFailed, tf_audio_resume_message())];
        }
        return;
    }
    if ([self isCapturingLocked]) {
        [self finishAsyncWithError:tf_audio_error(TFAudioErrorEngineStartFailed, tf_audio_resume_message())];
    }
}

- (void)handleTapBuffer:(AVAudioPCMBuffer *)buffer {
    if (buffer == nil || buffer.frameLength == 0) {
        return;
    }

    NSError *asyncError = nil;
    BOOL shouldEnd = NO;

    os_unfair_lock_lock(&_lock);
    if (!_active || _ending || _converter == nil || _targetFormat == nil || _pcmData == nil) {
        os_unfair_lock_unlock(&_lock);
        return;
    }

    if (!tf_audio_formats_compatible(buffer.format, _inputFormat)) {
        _ending = YES;
        shouldEnd = YES;
        asyncError = tf_audio_error(TFAudioErrorRouteChanged, tf_audio_route_changed_message());
        os_unfair_lock_unlock(&_lock);
        [self scheduleEndWithError:asyncError];
        return;
    }

    double ratio = kTFAudioSampleRate / buffer.format.sampleRate;
    AVAudioFrameCount outCapacity = (AVAudioFrameCount)ceil((double)buffer.frameLength * ratio) +
                                    kTFAudioConverterPaddingFrames;
    AVAudioPCMBuffer *converted = [[AVAudioPCMBuffer alloc] initWithPCMFormat:_targetFormat
                                                                frameCapacity:outCapacity];
    if (converted == nil) {
        _ending = YES;
        shouldEnd = YES;
        asyncError = tf_audio_error(TFAudioErrorConversionFailed,
                                    @"Out of memory converting microphone audio.");
        os_unfair_lock_unlock(&_lock);
        [self scheduleEndWithError:asyncError];
        return;
    }

    __block BOOL supplied = NO;
    NSError *convError = nil;
    AVAudioConverterOutputStatus status = AVAudioConverterOutputStatus_InputRanDry;
    BOOL limitReached = NO;
    TFAudioChunkHandler handler = _chunkHandler;
    NSMutableArray<NSData *> *chunkCopies = (handler != nil) ? [NSMutableArray array] : nil;

    for (int iter = 0; iter < 8; ++iter) {
        converted.frameLength = 0;
        convError = nil;
        status = [_converter convertToBuffer:converted
                                       error:&convError
                          withInputFromBlock:^AVAudioBuffer * _Nullable(AVAudioPacketCount inNumberOfPackets,
                                                                        AVAudioConverterInputStatus *outStatus) {
            (void)inNumberOfPackets;
            if (!supplied) {
                supplied = YES;
                *outStatus = AVAudioConverterInputStatus_HaveData;
                return buffer;
            }
            *outStatus = AVAudioConverterInputStatus_NoDataNow;
            return nil;
        }];

        if (status == AVAudioConverterOutputStatus_Error || convError != nil) {
            _ending = YES;
            shouldEnd = YES;
            NSString *detail = convError.localizedDescription.length > 0
                ? convError.localizedDescription
                : @"Audio conversion failed during recording.";
            asyncError = tf_audio_error(TFAudioErrorConversionFailed, detail);
            break;
        }

        if (converted.frameLength > 0 && converted.floatChannelData != NULL) {
            const float *mono = converted.floatChannelData[0];
            size_t frameCount = (size_t)converted.frameLength;
            _currentLevel = tf_audio_compute_level(mono, frameCount);
            size_t appended = tf_audio_append_f32_bounded(_pcmData, mono, frameCount, &limitReached);
            _capturedFrames += (NSUInteger)appended;
            if (handler != nil && chunkCopies != nil && appended > 0) {
                NSData *copy = [NSData dataWithBytes:mono length:appended * sizeof(float)];
                if (copy != nil) {
                    [chunkCopies addObject:copy];
                }
            }
            if (limitReached) {
                _currentLevel = 0.0f;
                _ending = YES;
                shouldEnd = YES;
                asyncError = nil;
                break;
            }
        }

        if (status != AVAudioConverterOutputStatus_HaveData || converted.frameLength == 0) {
            break;
        }
    }

    os_unfair_lock_unlock(&_lock);

    if (handler != nil && chunkCopies.count > 0) {
        dispatch_queue_t queue = self.chunkQueue;
        if (queue == nil) {
            queue = dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0);
        }
        for (NSData *chunk in chunkCopies) {
            dispatch_async(queue, ^{
                handler(chunk);
            });
        }
    }

    if (shouldEnd) {
        [self scheduleEndWithError:asyncError];
    }
}

- (void)scheduleEndWithError:(NSError * _Nullable)error {
    dispatch_async(dispatch_get_main_queue(), ^{
        [self finishAsyncWithError:error];
    });
}

- (void)flushConverterLocked {
    if (_converter == nil || _targetFormat == nil || _pcmData == nil) {
        return;
    }
    if (_pcmData.length >= kTFAudioMaxBytes) {
        return;
    }
    AVAudioPCMBuffer *tail = [[AVAudioPCMBuffer alloc] initWithPCMFormat:_targetFormat
                                                           frameCapacity:kTFAudioFlushBufferFrames];
    if (tail == nil) {
        return;
    }
    BOOL limitReached = NO;
    for (int iter = 0; iter < 4 && !limitReached; ++iter) {
        tail.frameLength = 0;
        NSError *convError = nil;
        AVAudioConverterOutputStatus status =
            [_converter convertToBuffer:tail
                                  error:&convError
                     withInputFromBlock:^AVAudioBuffer * _Nullable(AVAudioPacketCount inNumberOfPackets,
                                                                   AVAudioConverterInputStatus *outStatus) {
                (void)inNumberOfPackets;
                *outStatus = AVAudioConverterInputStatus_EndOfStream;
                return nil;
            }];
        if (tail.frameLength > 0 && tail.floatChannelData != NULL) {
            size_t appended = tf_audio_append_f32_bounded(_pcmData,
                                                          tail.floatChannelData[0],
                                                          (size_t)tail.frameLength,
                                                          &limitReached);
            _capturedFrames += (NSUInteger)appended;
        }
        if (status != AVAudioConverterOutputStatus_HaveData || tail.frameLength == 0 || convError != nil) {
            break;
        }
    }
}

- (void)startNoFramesWatchdog {
    os_unfair_lock_lock(&_lock);
    NSUInteger token = ++_watchdogToken;
    os_unfair_lock_unlock(&_lock);

    __weak _TFAudioSession *weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
                                 (int64_t)(kTFAudioNoFramesTimeoutSeconds * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        _TFAudioSession *strongSelf = weakSelf;
        if (strongSelf == nil) {
            return;
        }
        os_unfair_lock_lock(&strongSelf->_lock);
        BOOL shouldFail = (token == strongSelf->_watchdogToken &&
                           strongSelf->_active &&
                           !strongSelf->_ending &&
                           strongSelf->_capturedFrames == 0);
        os_unfair_lock_unlock(&strongSelf->_lock);
        if (!shouldFail) {
            return;
        }
        [strongSelf finishAsyncWithError:tf_audio_error(TFAudioErrorNoFrames, tf_audio_no_frames_message())];
    });
}

- (void)teardownHardware {
    if (_configObserver != nil) {
        [[NSNotificationCenter defaultCenter] removeObserver:_configObserver];
        _configObserver = nil;
    }
    if (_observingAlive && _aliveListener != nil && _boundDeviceID != kAudioObjectUnknown) {
        AudioObjectPropertyAddress addr = {
            kAudioDevicePropertyDeviceIsAlive,
            kAudioObjectPropertyScopeGlobal,
            kAudioObjectPropertyElementMain
        };
        AudioObjectRemovePropertyListenerBlock(_boundDeviceID, &addr, dispatch_get_main_queue(), _aliveListener);
        _observingAlive = NO;
        _aliveListener = nil;
    }
    if (_observingDefault && _defaultListener != nil) {
        AudioObjectPropertyAddress addr = {
            kAudioHardwarePropertyDefaultInputDevice,
            kAudioObjectPropertyScopeGlobal,
            kAudioObjectPropertyElementMain
        };
        AudioObjectRemovePropertyListenerBlock(kAudioObjectSystemObject, &addr, dispatch_get_main_queue(), _defaultListener);
        _observingDefault = NO;
        _defaultListener = nil;
    }

    AVAudioEngine *engine = _engine;
    _engine = nil;
    if (engine != nil) {
        @try {
            if (_tapInstalled) {
                [engine.inputNode removeTapOnBus:0];
                _tapInstalled = NO;
            }
            if (engine.isRunning) {
                [engine stop];
            }
            [engine reset];
        } @catch (NSException *exception) {
            (void)exception;
            _tapInstalled = NO;
        }
    }
}

- (void)finishAsyncWithError:(NSError * _Nullable)error {
    TFAudioEnded ended = nil;
    os_unfair_lock_lock(&_lock);
    if (!_active) {
        os_unfair_lock_unlock(&_lock);
        return;
    }
    _active = NO;
    _ending = YES;
    _watchdogToken++;
    _currentLevel = 0.0f;
    ended = _endedBlock;
    _endedBlock = nil;
    _chunkHandler = nil;
    os_unfair_lock_unlock(&_lock);

    [self teardownHardware];

    if (error == nil) {
        os_unfair_lock_lock(&_lock);
        [self flushConverterLocked];
        _converter = nil;
        os_unfair_lock_unlock(&_lock);
    }

    if (ended != nil) {
        ended(error);
    }
}

- (NSData *)stopAndTakeData {
    os_unfair_lock_lock(&_lock);
    BOOL wasActive = _active;
    _active = NO;
    _ending = YES;
    _watchdogToken++;
    _currentLevel = 0.0f;
    _endedBlock = nil;
    _chunkHandler = nil;
    os_unfair_lock_unlock(&_lock);

    [self teardownHardware];

    NSMutableData *taken = nil;
    os_unfair_lock_lock(&_lock);
    if (wasActive) {
        [self flushConverterLocked];
    }
    taken = _pcmData;
    _pcmData = nil;
    _converter = nil;
    os_unfair_lock_unlock(&_lock);

    return taken != nil ? taken : [NSData data];
}

- (void)cancelAndDiscard {
    os_unfair_lock_lock(&_lock);
    _active = NO;
    _ending = YES;
    _watchdogToken++;
    _currentLevel = 0.0f;
    _endedBlock = nil;
    _chunkHandler = nil;
    os_unfair_lock_unlock(&_lock);

    [self teardownHardware];

    os_unfair_lock_lock(&_lock);
    _pcmData = nil;
    _converter = nil;
    os_unfair_lock_unlock(&_lock);
}

@end

#pragma mark - TFAudioCapture

@interface TFAudioCapture ()
@property (nonatomic, strong, nullable) _TFAudioSession *session;
@end

@implementation TFAudioCapture

- (void)dealloc {
    if (_session != nil) {
        [_session cancelAndDiscard];
        _session = nil;
    }
}

- (BOOL)startWithDeviceUID:(NSString *)deviceUID
                    ended:(TFAudioEnded)ended
                    error:(NSError * _Nullable * _Nullable)error {
    if (self.session != nil) {
        if ([self.session isActiveLocked]) {
            return tf_audio_set_error(error,
                                      TFAudioErrorBusy,
                                      @"Microphone capture is already active.");
        }
        [self.session cancelAndDiscard];
        self.session = nil;
    }

    BOOL followDefault = NO;
    AudioDeviceID deviceID = tf_audio_resolve_device(deviceUID, &followDefault, error);
    if (deviceID == kAudioObjectUnknown) {
        return NO;
    }

    AVAudioEngine *engine = [[AVAudioEngine alloc] init];
    AVAudioInputNode *inputNode = nil;
    AudioUnit audioUnit = NULL;
    @try {
        inputNode = engine.inputNode;
        audioUnit = inputNode.audioUnit;
    } @catch (NSException *exception) {
        return tf_audio_set_error(error,
                                  TFAudioErrorDeviceBindFailed,
                                  exception.reason.length > 0
                                      ? exception.reason
                                      : @"Could not initialize audio input.");
    }
    if (inputNode == nil || audioUnit == NULL) {
        return tf_audio_set_error(error,
                                  TFAudioErrorDeviceBindFailed,
                                  @"Could not access the audio input unit.");
    }

    if (tf_audio_unit_device(audioUnit) != deviceID) {
        OSStatus bindStatus = AudioUnitSetProperty(audioUnit,
                                                   kAudioOutputUnitProperty_CurrentDevice,
                                                   kAudioUnitScope_Global,
                                                   0,
                                                   &deviceID,
                                                   sizeof(deviceID));
        if (bindStatus != noErr) {
            return tf_audio_set_error(error,
                                      TFAudioErrorDeviceBindFailed,
                                      [NSString stringWithFormat:@"Could not bind microphone (OSStatus %d).", (int)bindStatus]);
        }
    }

    if (tf_audio_unit_device(audioUnit) != deviceID) {
        return tf_audio_set_error(error,
                                  TFAudioErrorDeviceBindFailed,
                                  @"Could not verify app-local microphone binding.");
    }

    AVAudioFormat *hwFormat = [inputNode inputFormatForBus:0];
    AVAudioFormat *busOutFormat = [inputNode outputFormatForBus:0];
    if (hwFormat == nil || hwFormat.sampleRate <= 0.0 || hwFormat.channelCount == 0) {
        return tf_audio_set_error(error,
                                  TFAudioErrorInvalidFormat,
                                  @"The selected microphone reported an invalid audio format.");
    }

    AVAudioFormat *tapFormat = nil;
    if (busOutFormat != nil &&
        busOutFormat.sampleRate == hwFormat.sampleRate &&
        busOutFormat.channelCount == hwFormat.channelCount) {
        tapFormat = busOutFormat;
    } else {
        tapFormat = [[AVAudioFormat alloc] initWithCommonFormat:AVAudioPCMFormatFloat32
                                                     sampleRate:hwFormat.sampleRate
                                                       channels:hwFormat.channelCount
                                                    interleaved:NO];
    }
    if (tapFormat == nil || tapFormat.sampleRate <= 0.0 || tapFormat.channelCount == 0) {
        return tf_audio_set_error(error,
                                  TFAudioErrorInvalidFormat,
                                  @"Could not determine microphone tap format.");
    }

    AVAudioFormat *targetFormat = [[AVAudioFormat alloc] initWithCommonFormat:AVAudioPCMFormatFloat32
                                                                   sampleRate:kTFAudioSampleRate
                                                                     channels:1
                                                                  interleaved:NO];
    AVAudioConverter *converter = [[AVAudioConverter alloc] initFromFormat:tapFormat
                                                                  toFormat:targetFormat];
    if (targetFormat == nil || converter == nil) {
        return tf_audio_set_error(error,
                                  TFAudioErrorConverterFailed,
                                  @"Could not configure microphone audio resampling.");
    }

    _TFAudioSession *session = [[_TFAudioSession alloc] initWithEngine:engine
                                                              deviceID:deviceID
                                                         followsDefault:followDefault
                                                           inputFormat:tapFormat
                                                          targetFormat:targetFormat
                                                             converter:converter
                                                                 ended:ended];
    session.chunkHandler = self.chunkHandler;
    __weak _TFAudioSession *weakSession = session;

    session.configObserver = [[NSNotificationCenter defaultCenter]
        addObserverForName:AVAudioEngineConfigurationChangeNotification
                    object:engine
                     queue:nil
                usingBlock:^(NSNotification *note) {
                    (void)note;
                    // Restart or teardown only after leaving the engine's notification callback.
                    dispatch_async(dispatch_get_main_queue(), ^{
                        [weakSession handleEngineConfigurationChange];
                    });
                }];

    AudioObjectPropertyAddress aliveAddr = {
        kAudioDevicePropertyDeviceIsAlive,
        kAudioObjectPropertyScopeGlobal,
        kAudioObjectPropertyElementMain
    };
    session.aliveListener = ^(UInt32 inNumberAddresses, const AudioObjectPropertyAddress *inAddresses) {
        (void)inNumberAddresses;
        (void)inAddresses;
        _TFAudioSession *strongSession = weakSession;
        if (strongSession == nil || ![strongSession isCapturingLocked]) {
            return;
        }
        if (!tf_audio_device_is_alive(strongSession->_boundDeviceID)) {
            [strongSession finishAsyncWithError:
                tf_audio_error(TFAudioErrorDisconnected, tf_audio_disconnected_message())];
        }
    };
    if (AudioObjectAddPropertyListenerBlock(deviceID,
                                            &aliveAddr,
                                            dispatch_get_main_queue(),
                                            session.aliveListener) == noErr) {
        session->_observingAlive = YES;
    } else {
        session.aliveListener = nil;
    }

    if (followDefault) {
        AudioObjectPropertyAddress defaultAddr = {
            kAudioHardwarePropertyDefaultInputDevice,
            kAudioObjectPropertyScopeGlobal,
            kAudioObjectPropertyElementMain
        };
        AudioDeviceID initialDefault = deviceID;
        session.defaultListener = ^(UInt32 inNumberAddresses, const AudioObjectPropertyAddress *inAddresses) {
            (void)inNumberAddresses;
            (void)inAddresses;
            _TFAudioSession *strongSession = weakSession;
            if (strongSession == nil || ![strongSession isCapturingLocked]) {
                return;
            }
            AudioDeviceID currentDefault = tf_audio_default_input_device();
            if (currentDefault != initialDefault) {
                [strongSession finishAsyncWithError:
                    tf_audio_error(TFAudioErrorRouteChanged,
                                   @"The default microphone changed during recording. Try again, or choose a fixed input in Settings.")];
            }
        };
        if (AudioObjectAddPropertyListenerBlock(kAudioObjectSystemObject,
                                                &defaultAddr,
                                                dispatch_get_main_queue(),
                                                session.defaultListener) == noErr) {
            session->_observingDefault = YES;
        } else {
            session.defaultListener = nil;
        }
    }

    @try {
        [inputNode installTapOnBus:0
                        bufferSize:kTFAudioTapBufferFrames
                            format:tapFormat
                             block:^(AVAudioPCMBuffer *buffer, AVAudioTime *when) {
            (void)when;
            [session handleTapBuffer:buffer];
        }];
        session->_tapInstalled = YES;
    } @catch (NSException *exception) {
        [session cancelAndDiscard];
        return tf_audio_set_error(error,
                                  TFAudioErrorInvalidFormat,
                                  exception.reason.length > 0
                                      ? exception.reason
                                      : @"Could not install microphone input tap.");
    }

    NSError *startError = nil;
    BOOL started = NO;
    @try {
        [engine prepare];
        started = [engine startAndReturnError:&startError];
    } @catch (NSException *exception) {
        startError = tf_audio_error(TFAudioErrorEngineStartFailed,
                                    exception.reason.length > 0
                                        ? exception.reason
                                        : tf_audio_engine_start_message());
        started = NO;
    }
    if (!started) {
        [session cancelAndDiscard];
        if (error != NULL) {
            *error = startError ?: tf_audio_error(TFAudioErrorEngineStartFailed,
                                                  tf_audio_engine_start_message());
        }
        return NO;
    }

    self.session = session;
    [session startNoFramesWatchdog];
    return YES;
}

- (NSData *)stop {
    _TFAudioSession *session = self.session;
    self.session = nil;
    if (session == nil) {
        return [NSData data];
    }
    return [session stopAndTakeData];
}

- (void)cancel {
    _TFAudioSession *session = self.session;
    self.session = nil;
    if (session != nil) {
        [session cancelAndDiscard];
    }
}

- (float)currentLevel {
    _TFAudioSession *session = self.session;
    if (session == nil) {
        return 0.0f;
    }
    return [session currentLevelLocked];
}

@end

NS_ASSUME_NONNULL_END
