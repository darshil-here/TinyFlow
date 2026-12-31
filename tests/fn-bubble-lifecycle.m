#import <ApplicationServices/ApplicationServices.h>
#import <AVFoundation/AVFoundation.h>
#import <Carbon/Carbon.h>
#import <Cocoa/Cocoa.h>

#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "tinyflow-ui.h"
#include "tinyflow-history.h"
#include "../native/paste.h"

/*
 * Permission-free tests for native/macos.m Fn bubble lifecycle & timing:
 * - Accidental-tap delay (0.135s) does not show bubble or start capture
 * - Accepted Fn hold shows TF_OVERLAY_FN_BUBBLE immediately with level provider
 * - Release during TF_STARTING hides bubble promptly & keeps generic overlay off
 * - Release during TF_RECORDING hides bubble promptly, transcribes & delivers
 *   transcript normally, and keeps generic overlay suppressed at TF_TRANSCRIBING,
 *   TF_DONE, and subsequent tf_refresh_menu() calls (e.g. clipboard restore)
 * - Chord cancellation hides bubble promptly
 * - Mic permission denied / capture failure hides bubble promptly without flicker
 * - Tap shutdown / becoming inactive cancels active Fn hold and hides bubble
 * - Subsequent mouse / Ctrl-Shift-Space toggle restores TF_OVERLAY_STANDARD
 *
 * Uses mocked audio capture, mocked dispatch/ASR, mocked workspace/pasteboard.
 * Never touches TCC, real microphone, real clipboard, or desktop focus.
 */

static AVAuthorizationStatus gTestMicStatus = AVAuthorizationStatusAuthorized;
static BOOL gTestStartShouldSucceed = YES;
static float gTestCaptureLevel = 0.0f;
static BOOL gTestFnAccessGranted = YES;
static BOOL gTestFnTapActive = YES;
static uint32_t gTestDictationKey = TF_DICTATION_KEY_RIGHT_OPTION;
static BOOL gTestDoubleTapEnabled = YES;
static TFShortcutKeyFamily gTestShortcutFamily = TFShortcutKeyFamilyOption;
static TFShortcutSide gTestShortcutSide = TFShortcutSideRight;
static TFShortcutMode gTestShortcutMode = TFShortcutModeHoldOrDoubleTap;
static TinyFlowToggleShortcut gTestToggleShortcut = { -1, 0 };
static uint32_t gTestTapTriggerKey = TF_DICTATION_KEY_RIGHT_OPTION;
static BOOL gTestTapDoubleTapEnabled = YES;
static NSUInteger gTestResetGestureCalls = 0;
static BOOL gTestAutoPastePref = NO;
static BOOL gTestModelInstalled = YES;
static NSString *gTestModelPath = nil;
static NSUInteger gShowSetupCalls = 0;
static BOOL gTestDeferMicRequest = NO;
static void (^gTestPendingMicHandler)(BOOL granted) = nil;
static NSUInteger gTestPreloadCalls = 0;
static NSString *gTestPreloadPath = nil;
static dispatch_semaphore_t gTestPreloadGate = nil;
static BOOL gTestSoundEffects = NO;
static BOOL gTestCleanupEnabled = YES;
static TFSoundStyle gTestSoundStyle = TFSoundStyleClassicKeys;
static double gTestSoundVolume = 0.5;
static NSUInteger gTestSoundPlayCalls = 0;
static NSUInteger gTestSoundStopCalls = 0;
static NSString *gTestLastSoundName = nil;
static float gTestLastSoundVolume = -1.0f;
static BOOL gTestHistoryKeepRecordings = NO;
static NSInteger gTestHistoryRetentionDays = 7;
static NSUInteger gTestHistoryApplyRetentionCalls = 0;
static NSMutableArray<NSDictionary<NSString *, id> *> *gTestHistorySaves = nil;

static int gTestStreamDummy = 1;
static NSUInteger gTestStreamStartCalls = 0;
static NSUInteger gTestStreamPushCalls = 0;
static NSUInteger gTestStreamPushFrames = 0;
static float gTestStreamFirstSample = 0.0f;
static NSUInteger gTestStreamFinishCalls = 0;
static NSUInteger gTestStreamFreeCalls = 0;
static NSString *gTestStreamLastModel = nil;
static NSString *gTestStreamLastLanguage = nil;
static NSString *gTestStreamLastContext = nil;
static TFAsrStreamUpdate gTestStreamUpdate = nil;
static BOOL gTestStreamStartShouldFail = NO;
static int gTestAsrSeqCounter = 0;
static int gTestStreamFinishSeq = 0;
static int gTestStreamFreeSeq = 0;
static int gTestPcmSeq = 0;
static NSUInteger gTestPcmTranscribeCalls = 0;
static NSUInteger gTestPcmSampleCount = 0;
static NSString *gTestPcmTranscript = nil;
static NSUInteger gTestPreviewUpdateCalls = 0;
static NSString *gTestPreviewLastCommitted = nil;
static NSString *gTestPreviewLastPartial = nil;
static NSMutableArray<NSString *> *gTestPreviewHistory = nil;

static NSUInteger gOverlayCallCount = 0;
static uint32_t gLastOverlayStatus = TF_READY;
static uint32_t gLastOverlayMode = TF_OVERLAY_STANDARD;
static NSString *gLastOverlayDetail = @"";
static TFAudioLevelProvider gLastOverlayLevelProvider = NULL;
static BOOL gSawFnBubbleDuringSession = NO;
static BOOL gSawStandardOverlayDuringSession = NO;
static NSUInteger gStartCaptureCalls = 0;
static NSUInteger gFinishCaptureCalls = 0;
static NSUInteger gCancelCaptureCalls = 0;
static NSUInteger gDeliverCalls = 0;
static NSUInteger gTestStopSampleCount = 1600;
static NSUInteger gTestStopCalls = 0;
static NSUInteger gTestCancelCalls = 0;
static TFAudioEnded gTestEndedHandler = nil;

static uint32_t test_dispatch_impl(uint32_t state, uint32_t event) {
    switch (event) {
        case TF_HOLD_START:
        case TF_TOGGLE:
            if (state == TF_RECORDING && event == TF_TOGGLE) {
                tf_show_status(TF_TRANSCRIBING);
                tf_finish_capture();
                return TF_TRANSCRIBING;
            }
            if (state != TF_STARTING && state != TF_RECORDING && state != TF_TRANSCRIBING) {
                tf_show_status(TF_STARTING);
                tf_start_capture();
                return TF_STARTING;
            }
            return state;
        case TF_CAPTURE_STARTED:
            if (state == TF_STARTING) {
                tf_show_status(TF_RECORDING);
                return TF_RECORDING;
            }
            return state;
        case TF_CAPTURE_FAILED:
            if (state == TF_STARTING || state == TF_RECORDING || state == TF_TRANSCRIBING) {
                tf_show_status(TF_MICROPHONE_ERROR);
                return TF_MICROPHONE_ERROR;
            }
            return state;
        case TF_HOLD_END:
            if (state == TF_STARTING) {
                tf_cancel_capture();
                tf_show_status(TF_READY);
                return TF_READY;
            }
            if (state == TF_RECORDING) {
                tf_show_status(TF_TRANSCRIBING);
                tf_finish_capture();
                return TF_TRANSCRIBING;
            }
            return state;
        case TF_CANCEL:
            if (state == TF_STARTING || state == TF_RECORDING) {
                tf_cancel_capture();
                tf_show_status(TF_READY);
                return TF_READY;
            }
            return state;
        case TF_TRANSCRIPT_READY:
            if (state == TF_TRANSCRIBING) {
                tf_deliver_transcript();
                tf_show_status(TF_DONE);
                return TF_DONE;
            }
            return state;
        default:
            return state;
    }
}

@interface TestBubbleCaptureDevice : NSObject
+ (AVAuthorizationStatus)authorizationStatusForMediaType:(AVMediaType)mediaType;
+ (void)requestAccessForMediaType:(AVMediaType)mediaType completionHandler:(void (^)(BOOL granted))handler;
@end

@implementation TestBubbleCaptureDevice
+ (AVAuthorizationStatus)authorizationStatusForMediaType:(AVMediaType)mediaType {
    (void)mediaType;
    return gTestMicStatus;
}
+ (void)requestAccessForMediaType:(AVMediaType)mediaType completionHandler:(void (^)(BOOL granted))handler {
    (void)mediaType;
    if (gTestDeferMicRequest) {
        gTestPendingMicHandler = handler;
        return;
    }
    if (handler != nil) handler(NO);
}
@end

@interface TestBubblePasteboard : NSObject
@property (nonatomic, assign) NSInteger changeCount;
@property (nonatomic, assign) NSInteger accessBehavior;
@property (nonatomic, copy, nullable) NSString *lastString;
+ (instancetype)generalPasteboard;
- (NSArray<NSPasteboardItem *> *)pasteboardItems;
- (NSInteger)clearContents;
- (BOOL)writeObjects:(NSArray<id<NSPasteboardWriting>> *)objects;
- (BOOL)setString:(NSString *)string forType:(NSPasteboardType)dataType;
@end

static TestBubblePasteboard *gTestPB = nil;
@implementation TestBubblePasteboard
+ (instancetype)generalPasteboard {
    if (gTestPB == nil) gTestPB = [TestBubblePasteboard new];
    return gTestPB;
}
- (NSArray<NSPasteboardItem *> *)pasteboardItems { return @[]; }
- (NSInteger)clearContents { self.changeCount++; self.lastString = nil; return self.changeCount; }
- (BOOL)writeObjects:(NSArray<id<NSPasteboardWriting>> *)objects { (void)objects; self.changeCount++; return YES; }
- (BOOL)setString:(NSString *)string forType:(NSPasteboardType)dataType {
    (void)dataType;
    self.lastString = string;
    self.changeCount++;
    return YES;
}
@end

@interface TestBubbleAppWorkspace : NSObject
+ (instancetype)sharedWorkspace;
- (NSRunningApplication *)frontmostApplication;
- (BOOL)openURL:(NSURL *)url;
- (void)activateFileViewerSelectingURLs:(NSArray<NSURL *> *)fileURLs;
- (void)openApplicationAtURL:(NSURL *)applicationURL
               configuration:(NSWorkspaceOpenConfiguration *)configuration
           completionHandler:(void (^)(NSRunningApplication *app, NSError *error))completionHandler;
- (NSNotificationCenter *)notificationCenter;
@end

@implementation TestBubbleAppWorkspace
+ (instancetype)sharedWorkspace {
    static TestBubbleAppWorkspace *w = nil;
    if (w == nil) w = [TestBubbleAppWorkspace new];
    return w;
}
- (NSRunningApplication *)frontmostApplication { return nil; }
- (BOOL)openURL:(NSURL *)url { (void)url; return YES; }
- (void)activateFileViewerSelectingURLs:(NSArray<NSURL *> *)fileURLs { (void)fileURLs; }
- (void)openApplicationAtURL:(NSURL *)applicationURL
               configuration:(NSWorkspaceOpenConfiguration *)configuration
           completionHandler:(void (^)(NSRunningApplication *app, NSError *error))completionHandler {
    (void)applicationURL; (void)configuration; (void)completionHandler;
}
- (NSNotificationCenter *)notificationCenter { return [NSNotificationCenter defaultCenter]; }
@end

uint32_t tf_dispatch(uint32_t state, uint32_t event) {
    if (event == TF_HOLD_START || event == TF_TOGGLE) gStartCaptureCalls++;
    if (event == TF_HOLD_END) gFinishCaptureCalls++;
    if (event == TF_CANCEL) gCancelCaptureCalls++;
    if (event == TF_TRANSCRIPT_READY) gDeliverCalls++;
    return test_dispatch_impl(state, event);
}
NSArray<NSDictionary<NSString *, NSString *> *> *tf_microphone_options(void) { return @[]; }
int32_t tf_asr_transcribe_pcm(const char *m, const char *l, const char *c, const float *s, size_t n, uint8_t *o, size_t cap) {
    (void)m; (void)c; (void)s;
    gTestPcmTranscribeCalls++;
    gTestPcmSeq = ++gTestAsrSeqCounter;
    gTestPcmSampleCount = n;
    (void)l;
    if (o != NULL && cap > 0) o[0] = '\0';
    if (gTestPcmTranscript.length == 0) return 0;
    NSData *data = [gTestPcmTranscript dataUsingEncoding:NSUTF8StringEncoding];
    if (data.length > cap) return -8;
    memcpy(o, data.bytes, data.length);
    if (data.length < cap) o[data.length] = '\0';
    return (int32_t)data.length;
}
int32_t tf_asr_preload(const char *model_path) {
    if (gTestPreloadGate != nil) {
        dispatch_semaphore_wait(gTestPreloadGate, DISPATCH_TIME_FOREVER);
    }
    gTestPreloadCalls++;
    gTestPreloadPath = model_path != NULL ? [NSString stringWithUTF8String:model_path] : nil;
    return 0;
}
tf_asr_stream *tf_asr_stream_start(const char *model_path, const char *language, const char *context,
                                   TFAsrStreamUpdate on_update, int32_t *out_error) {
    gTestStreamStartCalls++;
    gTestStreamLastModel = model_path != NULL ? [NSString stringWithUTF8String:model_path] : nil;
    gTestStreamLastLanguage = language != NULL ? [NSString stringWithUTF8String:language] : nil;
    gTestStreamLastContext = context != NULL ? [NSString stringWithUTF8String:context] : nil;
    if (gTestStreamStartShouldFail) {
        if (out_error != NULL) *out_error = -3;
        return NULL;
    }
    if (out_error != NULL) *out_error = 0;
    gTestStreamUpdate = [on_update copy];
    return (tf_asr_stream *)&gTestStreamDummy;
}
int32_t tf_asr_stream_push(tf_asr_stream *stream, const float *samples, size_t sample_count) {
    (void)stream;
    gTestStreamPushCalls++;
    gTestStreamPushFrames += sample_count;
    if (samples != NULL && sample_count > 0 && gTestStreamPushCalls == 1) {
        gTestStreamFirstSample = samples[0];
    }
    return 0;
}
int32_t tf_asr_stream_finish(tf_asr_stream *stream) {
    (void)stream;
    gTestStreamFinishCalls++;
    gTestStreamFinishSeq = ++gTestAsrSeqCounter;
    return 0;
}
void tf_asr_stream_free(tf_asr_stream *stream) {
    (void)stream;
    gTestStreamFreeCalls++;
    gTestStreamFreeSeq = ++gTestAsrSeqCounter;
}
void tf_update_live_preview(NSString *committed, NSString *partial) {
    gTestPreviewUpdateCalls++;
    gTestPreviewLastCommitted = [committed copy] ?: @"";
    gTestPreviewLastPartial = [partial copy] ?: @"";
    if (gTestPreviewHistory != nil) {
        [gTestPreviewHistory addObject:[NSString stringWithFormat:@"%@|%@",
                                        gTestPreviewLastCommitted, gTestPreviewLastPartial]];
    }
}
NSString *tf_setting_language(void) { return @"en"; }
NSString *tf_model_canonical_language(NSString *code) { return code ?: @"en"; }
NSURL *tf_model_url_for_language(NSString *code) {
    (void)code;
    return gTestModelInstalled ? [NSURL fileURLWithPath:gTestModelPath] : nil;
}
NSString *tf_setting_microphone_uid(void) { return @""; }
void tf_audio_release_warm_idle(void) {}
void tf_audio_preferences_changed(void) {}
void tf_audio_other_audio_begin(void) {}
void tf_audio_other_audio_end(void) {}
void tf_audio_shutdown(void) {}
uint32_t tf_setting_dictation_key(void) { return gTestDictationKey; }
BOOL tf_setting_double_tap_enabled(void) { return gTestDoubleTapEnabled; }
TFShortcutKeyFamily tf_setting_shortcut_key_family(void) { return gTestShortcutFamily; }
TFShortcutSide tf_setting_shortcut_side(void) { return gTestShortcutSide; }
TFShortcutMode tf_setting_shortcut_mode(void) { return gTestShortcutMode; }
TinyFlowToggleShortcut tf_setting_toggle_shortcut(void) { return gTestToggleShortcut; }
BOOL tf_setting_auto_paste(void) { return gTestAutoPastePref; }
BOOL tf_setting_sound_effects(void) { return gTestSoundEffects; }
BOOL tf_setting_cleanup_enabled(void) { return gTestCleanupEnabled; }
TFSoundStyle tf_setting_sound_style(void) { return gTestSoundStyle; }
double tf_setting_sound_volume(void) { return gTestSoundVolume; }
BOOL tf_setting_history_keep_recordings(void) { return gTestHistoryKeepRecordings; }
NSInteger tf_setting_history_retention_days(void) { return gTestHistoryRetentionDays; }
void tf_history_apply_retention(void) { gTestHistoryApplyRetentionCalls++; }
TFHistoryEntry * _Nullable tf_history_save_dictation(NSString *text,
                                                     NSString *language,
                                                     NSString * _Nullable appName,
                                                     NSString * _Nullable bundleIdentifier,
                                                     NSInteger durationMs,
                                                     NSData * _Nullable pcmData) {
    if (gTestHistorySaves == nil) gTestHistorySaves = [NSMutableArray array];
    NSMutableDictionary<NSString *, id> *record = [NSMutableDictionary dictionary];
    record[@"text"] = text ?: @"";
    record[@"language"] = language ?: @"";
    record[@"durationMs"] = @(durationMs);
    if (appName != nil) record[@"appName"] = appName;
    if (bundleIdentifier != nil) record[@"bundleIdentifier"] = bundleIdentifier;
    if (pcmData != nil) record[@"pcm"] = pcmData;
    [gTestHistorySaves addObject:record];
    return nil;
}
void tf_show_settings(void) {}
void tf_show_setup(void) { gShowSetupCalls++; }
void tf_show_setup_if_needed(void) {}
TFPracticeReceiver tf_capture_practice_receiver(void) { return nil; }
void tf_update_overlay(uint32_t status, NSString *detail, NSStatusBarButton *anchor) {
    tf_update_overlay_with_mode(status, detail, anchor, TF_OVERLAY_STANDARD, NULL);
}
void tf_update_overlay_with_mode(uint32_t status,
                                 NSString *detail,
                                 NSStatusBarButton *anchor,
                                 uint32_t mode,
                                 TFAudioLevelProvider level_provider) {
    (void)anchor;
    gOverlayCallCount++;
    gLastOverlayStatus = status;
    gLastOverlayMode = mode;
    gLastOverlayDetail = detail ?: @"";
    gLastOverlayLevelProvider = level_provider;
    if (mode == TF_OVERLAY_FN_BUBBLE) gSawFnBubbleDuringSession = YES;
    if (mode == TF_OVERLAY_STANDARD) gSawStandardOverlayDuringSession = YES;
}
NSView *tf_agent_settings_view(void) { return [NSView new]; }
NSString *tf_agent_context(NSRunningApplication *application) { (void)application; return @""; }
NSNotificationName const TFShowDockIconPreferenceDidChangeNotification = @"TFShowDockIconPreferenceDidChangeNotification";
BOOL tf_setting_show_dock_icon(void) { return YES; }
void tf_settings_migrate_preferences(void) {}
NSApplicationActivationPolicy tf_activation_policy_for_dock_icon(BOOL showDockIcon) {
    return showDockIcon ? NSApplicationActivationPolicyRegular : NSApplicationActivationPolicyAccessory;
}

void tf_fn_tap_configure(TFFnActionCallback a, TFFnStatusCallback s) { (void)a; (void)s; }
void tf_fn_tap_set_trigger(uint32_t key, int double_tap) {
    gTestTapTriggerKey = key;
    gTestTapDoubleTapEnabled = (double_tap != 0);
}
void tf_fn_tap_set_shortcut(int family, int side, int mode) {
    gTestShortcutFamily = (TFShortcutKeyFamily)family;
    gTestShortcutSide = (TFShortcutSide)side;
    gTestShortcutMode = (TFShortcutMode)mode;
}
int tf_fn_tap_is_active(void) { return gTestFnTapActive ? 1 : 0; }
uint32_t tf_fn_tap_status(void) {
    if (gTestDictationKey == TF_DICTATION_KEY_OFF) return TF_FN_TAP_DISABLED;
    if (gTestFnTapActive) return TF_FN_TAP_ACTIVE;
    return gTestFnAccessGranted ? TF_FN_TAP_UNAVAILABLE : TF_FN_TAP_PERMISSION_DENIED;
}
int tf_fn_tap_access_granted(void) { return gTestFnAccessGranted ? 1 : 0; }
int tf_fn_tap_request_access(void) { return gTestFnAccessGranted ? 1 : 0; }
int tf_fn_tap_set_enabled(int enabled) { gTestFnTapActive = (enabled && gTestFnAccessGranted); return gTestFnTapActive ? 1 : 0; }
int tf_fn_tap_retry(void) { gTestFnTapActive = (gTestDictationKey != TF_DICTATION_KEY_OFF && gTestFnAccessGranted); return gTestFnTapActive ? 1 : 0; }
void tf_fn_tap_reset_gesture(void) { gTestResetGestureCalls++; }
void tf_fn_tap_shutdown(void) { gTestFnTapActive = NO; }

@implementation TFAudioCapture
@synthesize chunkHandler = _chunkHandler;
- (BOOL)startWithDeviceUID:(NSString *)u ended:(TFAudioEnded)e error:(NSError **)err {
    (void)u;
    if (!gTestStartShouldSucceed) {
        gTestEndedHandler = nil;
        if (err != NULL) {
            *err = [NSError errorWithDomain:@"test" code:1 userInfo:@{ NSLocalizedDescriptionKey: @"Test mic failure" }];
        }
        return NO;
    }
    gTestEndedHandler = [e copy];
    return YES;
}
- (NSData *)stop {
    gTestStopCalls++;
    gTestEndedHandler = nil;
    if (gTestStopSampleCount == 0) {
        return [NSData data];
    }
    NSMutableData *data = [NSMutableData dataWithLength:gTestStopSampleCount * sizeof(float)];
    float *samples = (float *)data.mutableBytes;
    for (NSUInteger i = 0; i < gTestStopSampleCount; i++) {
        samples[i] = 0.1f;
    }
    return data;
}
- (void)cancel {
    gTestCancelCalls++;
    gTestEndedHandler = nil;
}
- (float)currentLevel { return gTestCaptureLevel; }
@end

static int gTestRegisterHotKeyCalls = 0;
static int gTestUnregisterHotKeyCalls = 0;
static UInt32 gTestLastHotKeyCode = 0;
static UInt32 gTestLastHotKeyMods = 0;
static UInt32 gTestLastHotKeyID = 0;
static OSStatus gTestRegisterHotKeyStatus = noErr;
static BOOL gTestToggleHotKeyActive = NO;
static BOOL gTestCancelHotKeyActive = NO;

static OSStatus test_install_event_handler(EventTargetRef target, EventHandlerUPP handler,
                                           ItemCount numTypes, const EventTypeSpec *types,
                                           void *userData, EventHandlerRef *outRef) {
    (void)target; (void)handler; (void)numTypes; (void)types; (void)userData;
    if (outRef != NULL) *outRef = (EventHandlerRef)(uintptr_t)0x2;
    return noErr;
}
static OSStatus test_remove_event_handler(EventHandlerRef handler) { (void)handler; return noErr; }
static OSStatus test_register_event_hotkey(UInt32 keycode, UInt32 modifiers, EventHotKeyID hkID,
                                           EventTargetRef target, OptionBits options,
                                           EventHotKeyRef *outRef) {
    (void)target; (void)options;
    gTestRegisterHotKeyCalls++;
    gTestLastHotKeyCode = keycode;
    gTestLastHotKeyMods = modifiers;
    gTestLastHotKeyID = hkID.id;
    if (gTestRegisterHotKeyStatus != noErr) {
        if (outRef != NULL) *outRef = NULL;
        return gTestRegisterHotKeyStatus;
    }
    if (hkID.id == 1) gTestToggleHotKeyActive = YES;
    if (hkID.id == 2) gTestCancelHotKeyActive = YES;
    if (outRef != NULL) *outRef = (EventHotKeyRef)(uintptr_t)(hkID.id + 0x100);
    return noErr;
}
static OSStatus test_unregister_event_hotkey(EventHotKeyRef ref) {
    gTestUnregisterHotKeyCalls++;
    uintptr_t raw = (uintptr_t)ref;
    if (raw == 0x101) gTestToggleHotKeyActive = NO;
    if (raw == 0x102) gTestCancelHotKeyActive = NO;
    return noErr;
}

@interface TestBubbleSound : NSObject {
    NSString *_mockName;
}
@property (nonatomic, assign) float volume;
+ (nullable instancetype)soundNamed:(NSString *)name;
- (BOOL)play;
- (void)stop;
@end

@implementation TestBubbleSound
+ (nullable instancetype)soundNamed:(NSString *)name {
    TestBubbleSound *s = [[TestBubbleSound alloc] init];
    s->_mockName = [name copy];
    return s;
}
- (BOOL)play {
    gTestSoundPlayCalls++;
    gTestLastSoundName = [_mockName copy];
    gTestLastSoundVolume = self.volume;
    return YES;
}
- (void)stop {
    gTestSoundStopCalls++;
}
@end

#define InstallEventHandler test_install_event_handler
#define RemoveEventHandler test_remove_event_handler
#define RegisterEventHotKey test_register_event_hotkey
#define UnregisterEventHotKey test_unregister_event_hotkey

#define AVCaptureDevice TestBubbleCaptureDevice
#define NSPasteboard TestBubblePasteboard
#define NSWorkspace TestBubbleAppWorkspace
#define NSSound TestBubbleSound
#define CGPreflightPostEventAccess() false
#define AXIsProcessTrusted() false
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wnullability-completeness"
#import "../native/macos.m"
#pragma clang diagnostic pop
#undef AXIsProcessTrusted
#undef CGPreflightPostEventAccess
#undef UnregisterEventHotKey
#undef RegisterEventHotKey
#undef RemoveEventHandler
#undef InstallEventHandler
#undef NSSound
#undef NSWorkspace
#undef NSPasteboard
#undef AVCaptureDevice
#import "../native/cleanup.m"

static void check(BOOL condition, const char *message) {
    if (!condition) {
        fprintf(stderr, "FAIL: %s\n", message);
        exit(EXIT_FAILURE);
    }
}

static void pump(NSTimeInterval seconds) {
    [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:seconds]];
}

static BOOL wait_until(NSTimeInterval timeout, BOOL (^predicate)(void)) {
    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:timeout];
    while (!predicate() && [deadline timeIntervalSinceNow] > 0.0) {
        [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
    }
    return predicate();
}

static void reset_state(void) {
    gCaptureGeneration++;
    gState = TF_READY;
    gStatus = TF_READY;
    gHoldOwnedCapture = NO;
    gFnSessionSuppressesOverlay = NO;
    tf_cancel_pending_fn_hold();
    if (gActiveCapture != nil) {
        gActiveCapture.preview.cancelled = YES;
        TFCapturePreview *oldPreview = gActiveCapture.preview;
        if (gAsrQueue != nil && oldPreview != nil) {
            dispatch_sync(gAsrQueue, ^{
                [oldPreview discardOnAsrQueue];
            });
        }
        gActiveCapture = nil;
    }
    gReadyDelivery = nil;
    gLastTranscript = nil;
    gLastOutcomeDetail = nil;
    gLastDeliveryCopyFallback = NO;
    gTestHistoryKeepRecordings = NO;
    gTestHistoryRetentionDays = 7;
    gTestHistoryApplyRetentionCalls = 0;
    gTestHistorySaves = [NSMutableArray array];
    tf_cancel_pending_paste_restore();
    gTestMicStatus = AVAuthorizationStatusAuthorized;
    gTestStartShouldSucceed = YES;
    gTestCaptureLevel = 0.0f;
    gTestFnAccessGranted = YES;
    gTestFnTapActive = YES;
    gTestDictationKey = TF_DICTATION_KEY_RIGHT_OPTION;
    gTestDoubleTapEnabled = YES;
    gTestShortcutFamily = TFShortcutKeyFamilyOption;
    gTestShortcutSide = TFShortcutSideRight;
    gTestShortcutMode = TFShortcutModeHoldOrDoubleTap;
    gTestToggleShortcut = tf_toggle_shortcut_none();
    gTestTapTriggerKey = TF_DICTATION_KEY_RIGHT_OPTION;
    gTestTapDoubleTapEnabled = YES;
    gTestResetGestureCalls = 0;
    gTestRegisterHotKeyCalls = 0;
    gTestUnregisterHotKeyCalls = 0;
    gTestLastHotKeyCode = 0;
    gTestLastHotKeyMods = 0;
    gTestLastHotKeyID = 0;
    gTestRegisterHotKeyStatus = noErr;
    gTestToggleHotKeyActive = NO;
    gTestCancelHotKeyActive = NO;
    tf_unregister_all_hotkeys();
    gHotKeyErrorDetail = nil;
    gHotKeyRegistered = NO;
    gToggleShortcut = tf_toggle_shortcut_none();
    gTestAutoPastePref = NO;
    gTestModelInstalled = YES;
    gShowSetupCalls = 0;
    gTestDeferMicRequest = NO;
    gTestPendingMicHandler = nil;
    gTestPreloadGate = nil;
    if (gAsrQueue != nil) {
        dispatch_sync(gAsrQueue, ^{});
    }
    gTestPreloadCalls = 0;
    gTestPreloadPath = nil;
    gOverlayCallCount = 0;
    gLastOverlayStatus = TF_READY;
    gLastOverlayMode = TF_OVERLAY_STANDARD;
    gLastOverlayDetail = @"";
    gLastOverlayLevelProvider = NULL;
    gSawFnBubbleDuringSession = NO;
    gSawStandardOverlayDuringSession = NO;
    gStartCaptureCalls = 0;
    gFinishCaptureCalls = 0;
    gCancelCaptureCalls = 0;
    gDeliverCalls = 0;
    gTestStopSampleCount = 1600;
    gTestStopCalls = 0;
    gTestCancelCalls = 0;
    gTestEndedHandler = nil;
    gTestSoundEffects = NO;
    gTestCleanupEnabled = YES;
    gTestSoundStyle = TFSoundStyleClassicKeys;
    gTestSoundVolume = 0.5;
    gTestSoundPlayCalls = 0;
    gTestSoundStopCalls = 0;
    gTestLastSoundName = nil;
    gTestLastSoundVolume = -1.0f;
    gTestStreamStartCalls = 0;
    gTestStreamPushCalls = 0;
    gTestStreamPushFrames = 0;
    gTestStreamFirstSample = 0.0f;
    gTestStreamFinishCalls = 0;
    gTestStreamFreeCalls = 0;
    gTestStreamLastModel = nil;
    gTestStreamLastLanguage = nil;
    gTestStreamLastContext = nil;
    gTestStreamUpdate = nil;
    gTestStreamStartShouldFail = NO;
    gTestAsrSeqCounter = 0;
    gTestStreamFinishSeq = 0;
    gTestStreamFreeSeq = 0;
    gTestPcmSeq = 0;
    gTestPcmTranscribeCalls = 0;
    gTestPcmSampleCount = 0;
    gTestPcmTranscript = nil;
    gTestPreviewUpdateCalls = 0;
    gTestPreviewLastCommitted = nil;
    gTestPreviewLastPartial = nil;
    gTestPreviewHistory = [NSMutableArray array];
    gStatusItem = [[NSStatusBar systemStatusBar] statusItemWithLength:NSVariableStatusItemLength];
    gToggleItem = [[NSMenuItem alloc] initWithTitle:@"" action:nil keyEquivalent:@""];
    gCopyLastItem = [[NSMenuItem alloc] initWithTitle:@"" action:nil keyEquivalent:@""];
}

static void test_mode_selection_matrix(void) {
    check(tf_overlay_mode_for_state(TF_STARTING, 1, 1, 0) == TF_OVERLAY_FN_BUBBLE,
          "Fn hold starting with mic available must select compact bubble.");
    check(tf_overlay_mode_for_state(TF_RECORDING, 1, 1, 0) == TF_OVERLAY_FN_BUBBLE,
          "Fn hold recording with mic available must select compact bubble.");
    check(tf_overlay_mode_for_state(TF_STARTING, 0, 0, 0) == TF_OVERLAY_FN_BUBBLE,
          "Ctrl-Shift-Space / menu starting with mic available must select compact bubble.");
    check(tf_overlay_mode_for_state(TF_RECORDING, 0, 0, 0) == TF_OVERLAY_FN_BUBBLE,
          "Ctrl-Shift-Space / menu recording with mic available must select compact bubble.");
    check(tf_overlay_mode_for_state(TF_STARTING, 1, 1, 1) == TF_OVERLAY_SUPPRESSED,
          "Fn hold starting with mic blocked must suppress bubble flicker.");
    check(tf_overlay_mode_for_state(TF_STARTING, 0, 0, 1) == TF_OVERLAY_SUPPRESSED,
          "Toggle starting with mic blocked must suppress bubble flicker.");
    check(tf_overlay_mode_for_state(TF_TRANSCRIBING, 0, 1, 0) == TF_OVERLAY_FN_BUBBLE,
          "Fn release transcribing must keep the compact bubble visible while recognition runs.");
    check(tf_overlay_mode_for_state(TF_TRANSCRIBING, 0, 0, 0) == TF_OVERLAY_FN_BUBBLE,
          "Mouse / Ctrl-Shift-Space transcribing must keep the compact bubble visible.");
    gLastDeliveryCopyFallback = NO;
    check(tf_overlay_mode_for_state(TF_DONE, 0, 1, 0) == TF_OVERLAY_FN_BUBBLE,
          "Successful Fn completion TF_DONE must show the compact done checkmark.");
    check(tf_overlay_mode_for_state(TF_DONE, 0, 0, 0) == TF_OVERLAY_FN_BUBBLE,
          "Successful mouse / toggle completion TF_DONE must show the compact done checkmark.");
    gLastDeliveryCopyFallback = YES;
    check(tf_overlay_mode_for_state(TF_DONE, 0, 1, 0) == TF_OVERLAY_STANDARD,
          "Copy-fallback Fn completion TF_DONE must show standard Copied overlay.");
    check(tf_overlay_mode_for_state(TF_DONE, 0, 0, 0) == TF_OVERLAY_STANDARD,
          "Copy-fallback mouse / toggle completion must show standard Copied overlay.");
    gLastDeliveryCopyFallback = NO;
    check(tf_overlay_mode_for_state(TF_EMPTY, 0, 1, 0) == TF_OVERLAY_STANDARD,
          "Fn completion TF_EMPTY must visibly surface standard No Speech status.");
    check(tf_overlay_mode_for_state(TF_EMPTY, 0, 0, 0) == TF_OVERLAY_STANDARD,
          "Mouse / Ctrl-Shift-Space empty must visibly surface standard No Speech status.");
    check(tf_overlay_mode_for_state(TF_RECOGNITION_ERROR, 0, 1, 0) == TF_OVERLAY_STANDARD,
          "Fn completion TF_RECOGNITION_ERROR must visibly surface standard error status.");
    check(tf_overlay_mode_for_state(TF_RECOGNITION_ERROR, 0, 0, 0) == TF_OVERLAY_STANDARD,
          "Mouse / Ctrl-Shift-Space recognition error must visibly surface standard error status.");
    check(tf_overlay_mode_for_state(TF_MICROPHONE_ERROR, 0, 1, 0) == TF_OVERLAY_STANDARD,
          "Mic error must still surface standard error status.");
    check(tf_overlay_mode_for_state(TF_HOTKEY_ERROR, 0, 0, 0) == TF_OVERLAY_STANDARD,
          "Hotkey error must still surface standard error status.");
    check(tf_overlay_mode_for_state(TF_READY, 0, 0, 0) == TF_OVERLAY_SUPPRESSED,
          "Ready state must suppress overlays.");
}

static void test_accidental_tap_delay(void) {
    reset_state();
    tf_fn_action_callback(TF_FN_ACTION_HOLD_START);
    pump(0.05);
    check(gState == TF_READY && !gSawFnBubbleDuringSession && gStartCaptureCalls == 0,
          "Short Fn tap before 0.135s must not show bubble or start capture.");
    tf_fn_action_callback(TF_FN_ACTION_HOLD_END);
    pump(0.14);
    check(gState == TF_READY && !gSawFnBubbleDuringSession && gStartCaptureCalls == 0,
          "Released short Fn tap must stay idle after delay passes.");
}

static void test_hold_release_transcribe_deliver_and_suppress(void) {
    reset_state();
    gTestCaptureLevel = 0.72f;
    tf_fn_action_callback(TF_FN_ACTION_HOLD_START);
    check(wait_until(1.0, ^BOOL { return gState == TF_RECORDING; }),
          "Accepted Fn hold must reach TF_RECORDING.");
    check(gSawFnBubbleDuringSession, "Accepted Fn hold must show Fn bubble.");
    check(gLastOverlayMode == TF_OVERLAY_FN_BUBBLE, "Active Fn hold must remain in Fn bubble mode.");
    check(gLastOverlayLevelProvider != NULL && fabsf(gLastOverlayLevelProvider() - 0.72f) < 0.001f,
          "Fn bubble level provider must report live TFAudioCapture level.");
    check(!gSawStandardOverlayDuringSession, "Standard overlay must not appear during Fn hold.");

    /* Release Fn: bubble stays visible in compact transcribing state while recognition runs. */
    tf_fn_action_callback(TF_FN_ACTION_HOLD_END);
    check(wait_until(1.0, ^BOOL { return gState == TF_TRANSCRIBING; }),
          "Fn release during recording must enter TF_TRANSCRIBING.");
    check(gLastOverlayMode == TF_OVERLAY_FN_BUBBLE && gLastOverlayStatus == TF_TRANSCRIBING,
          "Fn release must keep the compact bubble visible in transcribing state.");
    check(gLastOverlayLevelProvider == NULL,
          "Transcribing bubble must not poll live audio level.");

    /* Simulate recognized transcript delivery (clipboard fallback since auto-paste pref=NO). */
    TFCaptureContext *ctx = [[TFCaptureContext alloc] init];
    ctx.language = @"en";
    ctx.pendingTranscript = @"Hello TinyFlow";
    gReadyDelivery = ctx;
    gState = tf_dispatch(gState, TF_TRANSCRIPT_READY);
    check(gState == TF_DONE, "Transcript ready must move Fn session to TF_DONE.");
    check(gDeliverCalls == 1, "Transcript delivery must still run after Fn release.");
    check([[TestBubblePasteboard generalPasteboard].lastString isEqualToString:@"Hello TinyFlow"],
          "Recognized text must still be delivered normally after Fn release.");
    check(gLastOverlayMode == TF_OVERLAY_STANDARD && gLastOverlayStatus == TF_DONE &&
          [gLastOverlayDetail hasPrefix:@"Copied — press ⌘V"],
          "Copy-fallback at TF_DONE must show standard Copied overlay with ⌘V guidance.");
    check(gSawStandardOverlayDuringSession,
          "Copy-fallback completion must visibly surface the standard overlay.");

    /* Subsequent menu/clipboard-restore refresh keeps the copy-fallback overlay visible. */
    tf_refresh_menu();
    check(gLastOverlayMode == TF_OVERLAY_STANDARD && gLastOverlayStatus == TF_DONE &&
          [gLastOverlayDetail hasPrefix:@"Copied — press ⌘V"],
          "Subsequent menu refresh after copy-fallback must keep the standard Copied overlay.");

    /* Next Mouse / Ctrl-Shift-Space toggle still uses compact bubble while recording. */
    gSawStandardOverlayDuringSession = NO;
    tf_request_dictation_toggle();
    check(wait_until(1.0, ^BOOL { return gState == TF_RECORDING && gLastOverlayMode == TF_OVERLAY_FN_BUBBLE; }),
          "Mouse / Ctrl-Shift-Space toggle must show compact bubble while recording.");
    check(!gSawStandardOverlayDuringSession,
          "Normal Ctrl-Shift-Space / menu toggle must never show legacy standard overlay.");
    check(gLastOverlayLevelProvider != NULL,
          "Toggle recording bubble must wire live audio level provider.");
    tf_request_dictation_toggle();
    check(wait_until(1.0, ^BOOL { return gState == TF_TRANSCRIBING && gLastOverlayMode == TF_OVERLAY_FN_BUBBLE; }),
          "Stopping Ctrl-Shift-Space / menu toggle must keep compact transcribing bubble visible.");
    check(!gSawStandardOverlayDuringSession,
          "Transcribing after toggle stop must not show legacy standard overlay.");
    TFCaptureContext *ctx2 = [[TFCaptureContext alloc] init];
    ctx2.language = @"en";
    ctx2.pendingTranscript = @"Toggle transcript";
    gReadyDelivery = ctx2;
    gState = tf_dispatch(gState, TF_TRANSCRIPT_READY);
    check(gState == TF_DONE && gLastOverlayMode == TF_OVERLAY_STANDARD &&
          [gLastOverlayDetail hasPrefix:@"Copied — press ⌘V"],
          "Copy-fallback done after toggle must show standard Copied overlay.");
}

static void test_cancel_failure_and_tap_shutdown(void) {
    /* Chord cancel during active hold hides bubble promptly and returns to Ready. */
    reset_state();
    tf_fn_action_callback(TF_FN_ACTION_HOLD_START);
    check(wait_until(1.0, ^BOOL { return gState == TF_RECORDING && gLastOverlayMode == TF_OVERLAY_FN_BUBBLE; }),
          "Setup for chord cancel test must be recording with Fn bubble.");
    tf_fn_action_callback(TF_FN_ACTION_CANCEL);
    check(wait_until(1.0, ^BOOL { return gState == TF_READY && gLastOverlayMode == TF_OVERLAY_SUPPRESSED; }),
          "Chord cancellation must cancel capture and hide Fn bubble promptly.");

    /* Capture start failure hides bubble promptly. */
    reset_state();
    gTestStartShouldSucceed = NO;
    tf_fn_action_callback(TF_FN_ACTION_HOLD_START);
    check(wait_until(1.0, ^BOOL { return gState == TF_MICROPHONE_ERROR; }),
          "Capture failure must move to TF_MICROPHONE_ERROR.");
    check(!gHoldOwnedCapture, "Capture failure must clear gHoldOwnedCapture.");
    check(gLastOverlayMode != TF_OVERLAY_FN_BUBBLE, "Capture failure must hide Fn bubble.");

    /* Permission already denied must never flash the Fn bubble. */
    reset_state();
    gTestMicStatus = AVAuthorizationStatusDenied;
    tf_fn_action_callback(TF_FN_ACTION_HOLD_START);
    check(wait_until(1.0, ^BOOL { return gState == TF_MICROPHONE_ERROR; }),
          "Denied mic must move to TF_MICROPHONE_ERROR.");
    check(!gSawFnBubbleDuringSession, "Already-denied mic must never flash Fn bubble.");

    /* Tap shutdown / inactive status cancels active hold and hides bubble promptly. */
    reset_state();
    tf_fn_action_callback(TF_FN_ACTION_HOLD_START);
    check(wait_until(1.0, ^BOOL { return gState == TF_RECORDING && gLastOverlayMode == TF_OVERLAY_FN_BUBBLE; }),
          "Setup for tap shutdown test must be recording with Fn bubble.");
    gTestFnTapActive = NO;
    tf_fn_status_callback();
    check(wait_until(1.0, ^BOOL { return gState == TF_READY && !gHoldOwnedCapture && gLastOverlayMode == TF_OVERLAY_SUPPRESSED; }),
          "Tap shutdown/inactive must cancel Fn hold and hide bubble promptly.");
}

static void test_missing_model_blocks_dictation(void) {
    reset_state();
    gTestModelInstalled = NO;

    tf_request_dictation_toggle();
    check(wait_until(1.0, ^BOOL { return gShowSetupCalls == 1; }),
          "Menu/hotkey toggle without a speech model must show onboarding.");
    check(gState == TF_READY && gStartCaptureCalls == 0 && gLastOverlayStatus == TF_RECOGNITION_ERROR &&
          gLastOverlayMode == TF_OVERLAY_STANDARD &&
          [gLastErrorDetail containsString:@"Download a speech model before dictating"],
          "Missing model must block toggle capture and surface a clear standard error.");

    tf_fn_action_callback(TF_FN_ACTION_HOLD_START);
    check(wait_until(1.0, ^BOOL { return gShowSetupCalls == 2; }),
          "Fn hold-to-talk without a speech model must show onboarding.");
    pump(0.05);
    check(gState == TF_READY && gStartCaptureCalls == 0 && !gHoldOwnedCapture &&
          [gLastErrorDetail containsString:@"Download a speech model before dictating"],
          "Missing model must block Fn hold capture and keep the session idle.");
}


static void test_escape_cancel_and_toggle_actions(void) {
    /* Esc idle is ignored and does not register a global Esc hotkey. */
    reset_state();
    tf_perform_escape_cancel();
    check(gState == TF_READY && gCancelCaptureCalls == 0,
          "Escape while idle must not cancel or change state.");
    check(!gTestCancelHotKeyActive && gTestRegisterHotKeyCalls == 0,
          "Escape hotkey must not be registered while idle.");

    /* Esc during Starting cancels capture and returns to Ready. */
    reset_state();
    gState = TF_STARTING;
    gStatus = TF_STARTING;
    tf_sync_escape_hotkey();
    check(gTestCancelHotKeyActive && gTestLastHotKeyCode == kVK_Escape && gTestLastHotKeyMods == 0,
          "Starting state must register a temporary bare Escape hotkey.");
    tf_perform_escape_cancel();
    check(gState == TF_READY && gCancelCaptureCalls == 1,
          "Escape during Starting must cancel capture and return to Ready.");
    check(!gTestCancelHotKeyActive, "Escape hotkey must unregister after cancel.");

    /* Esc during hold recording cancels; subsequent trigger release does not finish. */
    reset_state();
    tf_fn_action_callback(TF_FN_ACTION_HOLD_START);
    check(wait_until(1.0, ^BOOL { return gState == TF_RECORDING; }),
          "Hold must reach Recording before Escape cancel test.");
    check(gTestCancelHotKeyActive, "Recording state must register temporary Escape hotkey.");
    NSUInteger finishBefore = gFinishCaptureCalls;
    tf_perform_escape_cancel();
    check(gState == TF_READY && gCancelCaptureCalls == 1 && gTestResetGestureCalls >= 1,
          "Escape during Recording must cancel capture and reset gesture.");
    tf_fn_action_callback(TF_FN_ACTION_HOLD_END);
    pump(0.1);
    check(gState == TF_READY && gFinishCaptureCalls == finishBefore && gDeliverCalls == 0,
          "Modifier release after Escape cancel must not finish or transcribe.");
    check(!gTestCancelHotKeyActive, "Escape hotkey unregisters when returning to Ready.");

    /* Esc cancels menu/toggle-started recording too. */
    reset_state();
    tf_request_dictation_toggle();
    check(wait_until(1.0, ^BOOL { return gState == TF_RECORDING; }),
          "Menu toggle must reach Recording.");
    tf_perform_escape_cancel();
    check(gState == TF_READY && gCancelCaptureCalls == 1 && !gHoldOwnedCapture,
          "Escape must cancel menu-started recording.");

    /* Tap Escape action cancels recording and is ignored while idle. */
    reset_state();
    tf_fn_action_callback(TF_FN_ACTION_ESCAPE);
    pump(0.05);
    check(gState == TF_READY && gCancelCaptureCalls == 0,
          "Escape tap action while idle must be ignored.");
    tf_fn_action_callback(TF_FN_ACTION_HOLD_START);
    check(wait_until(1.0, ^BOOL { return gState == TF_RECORDING; }),
          "Hold must reach Recording before tap Escape action.");
    tf_fn_action_callback(TF_FN_ACTION_ESCAPE);
    check(wait_until(1.0, ^BOOL { return gState == TF_READY && gCancelCaptureCalls == 1; }),
          "Escape tap action during Recording must cancel.");

    /* Double-tap toggle action starts and stops dictation. */
    reset_state();
    tf_fn_action_callback(TF_FN_ACTION_TOGGLE);
    check(wait_until(1.0, ^BOOL { return gState == TF_RECORDING; }),
          "Double-tap TOGGLE action must start dictation from idle.");
    tf_fn_action_callback(TF_FN_ACTION_TOGGLE);
    check(wait_until(1.0, ^BOOL { return gState == TF_TRANSCRIBING; }),
          "Double-tap TOGGLE action must stop/transcribe while recording.");

    /* Missing model blocks double-tap toggle too. */
    reset_state();
    gTestModelInstalled = NO;
    tf_fn_action_callback(TF_FN_ACTION_TOGGLE);
    check(wait_until(1.0, ^BOOL { return gShowSetupCalls == 1; }),
          "Double-tap toggle without model must show onboarding.");
    check(gState == TF_READY && gStartCaptureCalls == 0,
          "Missing model must block double-tap capture.");
}

static void test_preload_after_capture_start(void) {
    /* Successful capture start requests preload asynchronously without blocking recording. */
    reset_state();
    gTestPreloadGate = dispatch_semaphore_create(0);
    tf_fn_action_callback(TF_FN_ACTION_HOLD_START);
    check(wait_until(1.0, ^BOOL { return gState == TF_RECORDING; }),
          "Capture must reach TF_RECORDING while preload is still blocked.");
    check(gTestPreloadCalls == 0, "Blocked preload must not run synchronously before capture start returns.");
    dispatch_semaphore_signal(gTestPreloadGate);
    check(wait_until(1.0, ^BOOL { return gTestPreloadCalls == 1; }),
          "Successful capture start must dispatch tf_asr_preload asynchronously.");
    check([gTestPreloadPath isEqualToString:gTestModelPath],
          "Preload must use the selected capture model path.");
    gTestPreloadGate = nil;

    /* Capture start failure must not request preload. */
    reset_state();
    gTestStartShouldSucceed = NO;
    tf_fn_action_callback(TF_FN_ACTION_HOLD_START);
    check(wait_until(1.0, ^BOOL { return gState == TF_MICROPHONE_ERROR; }),
          "Capture failure must move to TF_MICROPHONE_ERROR.");
    pump(0.05);
    check(gTestPreloadCalls == 0, "Failed capture start must not request preload.");

    /* Missing model blocks capture and must not request preload. */
    reset_state();
    gTestModelInstalled = NO;
    tf_request_dictation_toggle();
    check(wait_until(1.0, ^BOOL { return gShowSetupCalls == 1; }),
          "Missing model must show onboarding.");
    pump(0.05);
    check(gTestPreloadCalls == 0, "Missing model must not request preload.");

    /* Cancelled permission prompt before capture start must not request preload. */
    reset_state();
    gTestMicStatus = AVAuthorizationStatusNotDetermined;
    gTestDeferMicRequest = YES;
    tf_request_dictation_toggle();
    check(wait_until(1.0, ^BOOL { return gTestPendingMicHandler != nil; }),
          "Permission prompt must be requested before capture start.");
    tf_cancel_capture();
    void (^handler)(BOOL) = gTestPendingMicHandler;
    gTestPendingMicHandler = nil;
    handler(YES);
    pump(0.05);
    check(gTestPreloadCalls == 0, "Cancelled permission prompt must not request preload.");
}

static void test_empty_pcm_failure_recovery_and_async_cancel(void) {
    /* Empty PCM on stop is a microphone failure, not "No speech". */
    reset_state();
    gTestStopSampleCount = 0;
    tf_fn_action_callback(TF_FN_ACTION_HOLD_START);
    check(wait_until(1.0, ^BOOL { return gState == TF_RECORDING; }),
          "Hold must reach Recording before empty-PCM stop test.");
    check(gTestCancelHotKeyActive, "Recording must hold the temporary Escape hotkey.");
    tf_fn_action_callback(TF_FN_ACTION_HOLD_END);
    check(wait_until(1.0, ^BOOL { return gState == TF_MICROPHONE_ERROR; }),
          "Stopping with empty PCM must move to TF_MICROPHONE_ERROR.");
    check(gState != TF_EMPTY && ![gLastErrorDetail containsString:@"No speech"],
          "Empty PCM must not be classified as No Speech.");
    check([gLastErrorDetail containsString:@"No audio frames"] &&
          [gLastErrorDetail containsString:@"microphone"] &&
          [gLastErrorDetail containsString:@"lid"] &&
          [gLastErrorDetail containsString:@"Settings"],
          "Empty PCM failure must show a clear microphone recovery message.");
    check(gLastOverlayMode == TF_OVERLAY_STANDARD && gLastOverlayStatus == TF_MICROPHONE_ERROR,
          "Empty PCM failure must hide the Fn bubble and show the standard error status.");
    check(!gTestCancelHotKeyActive, "Empty PCM failure must unregister the Escape cancel hotkey.");
    check(gTestStopCalls == 1 && gActiveCapture == nil && !gHoldOwnedCapture,
          "Empty PCM failure must release the active capture and hold ownership.");

    /* Next dictation attempt works normally after the failure. */
    gTestStopSampleCount = 1600;
    tf_fn_action_callback(TF_FN_ACTION_HOLD_START);
    check(wait_until(1.0, ^BOOL { return gState == TF_RECORDING; }),
          "Recovery after empty-PCM failure must start a new recording.");
    check(gActiveCapture != nil && gLastOverlayMode == TF_OVERLAY_FN_BUBBLE,
          "Recovery recording must have an active capture and Fn bubble.");
    tf_perform_escape_cancel();
    check(wait_until(1.0, ^BOOL { return gState == TF_READY && !gTestCancelHotKeyActive; }),
          "Cancel after recovery must return to Ready and release the Escape hotkey.");

    /* Async capture failure during Recording cancels capture, unregisters Esc, and recovers. */
    reset_state();
    tf_fn_action_callback(TF_FN_ACTION_HOLD_START);
    check(wait_until(1.0, ^BOOL { return gState == TF_RECORDING; }),
          "Hold must reach Recording before async capture failure test.");
    check(gTestEndedHandler != nil && gTestCancelHotKeyActive,
          "Recording mock must expose an ended handler and active Escape hotkey.");
    NSString *asyncMessage = @"Microphone was disconnected during recording. Check the connection, choose another input in Settings, and try again.";
    NSError *asyncError = [NSError errorWithDomain:@"com.tinyflow.audio"
                                              code:7
                                          userInfo:@{ NSLocalizedDescriptionKey: asyncMessage }];
    TFAudioEnded handler = gTestEndedHandler;
    gTestEndedHandler = nil;
    handler(asyncError);
    check(wait_until(1.0, ^BOOL { return gState == TF_MICROPHONE_ERROR; }),
          "Async capture failure during Recording must move to TF_MICROPHONE_ERROR.");
    check(gTestCancelCalls >= 1 && gActiveCapture == nil && !gHoldOwnedCapture,
          "Async capture failure must cancel/discard the active capture.");
    check(!gTestCancelHotKeyActive, "Async capture failure must stop the Escape cancel hotkey.");
    check(gLastOverlayMode == TF_OVERLAY_STANDARD && gLastOverlayStatus == TF_MICROPHONE_ERROR,
          "Async capture failure must hide the Fn bubble and show the error status.");
    check([gLastErrorDetail isEqualToString:asyncMessage],
          "Async capture failure must preserve the audio error message.");

    tf_fn_action_callback(TF_FN_ACTION_HOLD_START);
    check(wait_until(1.0, ^BOOL { return gState == TF_RECORDING; }),
          "Next dictation after async capture failure must reach Recording.");
    tf_perform_escape_cancel();
    check(wait_until(1.0, ^BOOL { return gState == TF_READY && !gTestCancelHotKeyActive; }),
          "Cancel after async failure recovery must return to Ready.");
}

static void test_sound_feedback_cues_and_dedupe(void) {
    check(tf_sound_cue_for_transition(TF_READY, TF_STARTING) == TFSoundCueStart,
          "Idle -> Starting must map to the start cue.");
    check(tf_sound_cue_for_transition(TF_STARTING, TF_RECORDING) == TFSoundCueNone,
          "Starting -> Recording must not replay a cue.");
    check(tf_sound_cue_for_transition(TF_RECORDING, TF_TRANSCRIBING) == TFSoundCueStop,
          "Recording -> Transcribing must map to stop/finish cue.");
    check(tf_sound_cue_for_transition(TF_TRANSCRIBING, TF_DONE) == TFSoundCueNone,
          "Transcribing -> Done must not double-play stop/finish cue.");
    check(tf_sound_cue_for_transition(TF_STARTING, TF_READY) == TFSoundCueCancel &&
          tf_sound_cue_for_transition(TF_RECORDING, TF_READY) == TFSoundCueCancel,
          "Cancel/early release back to Ready must map to cancel cue.");
    check(tf_sound_cue_for_transition(TF_STARTING, TF_MICROPHONE_ERROR) == TFSoundCueError &&
          tf_sound_cue_for_transition(TF_TRANSCRIBING, TF_EMPTY) == TFSoundCueError &&
          tf_sound_cue_for_transition(TF_TRANSCRIBING, TF_RECOGNITION_ERROR) == TFSoundCueError &&
          tf_sound_cue_for_transition(TF_READY, TF_HOTKEY_ERROR) == TFSoundCueError,
          "Error and empty outcomes must map to the error cue.");
    check(tf_sound_cue_for_transition(TF_READY, TF_READY) == TFSoundCueNone &&
          tf_sound_cue_for_transition(TF_MICROPHONE_ERROR, TF_MICROPHONE_ERROR) == TFSoundCueNone,
          "Duplicate same-status transitions must not replay a cue.");
    check([tf_sound_name_for_cue(TFSoundCueStart, TFSoundStyleClassicKeys) isEqualToString:@"Tink"] &&
          [tf_sound_name_for_cue(TFSoundCueStop, TFSoundStyleClassicKeys) isEqualToString:@"Pop"] &&
          [tf_sound_name_for_cue(TFSoundCueCancel, TFSoundStyleClassicKeys) isEqualToString:@"Bottle"] &&
          [tf_sound_name_for_cue(TFSoundCueError, TFSoundStyleClassicKeys) isEqualToString:@"Basso"] &&
          tf_sound_name_for_cue(TFSoundCueNone, TFSoundStyleClassicKeys) == nil,
          "Classic keys cue names must map deterministically to subtle system sounds.");
    check([tf_sound_name_for_cue(TFSoundCueStart, TFSoundStyleSoft) isEqualToString:@"Purr"] &&
          [tf_sound_name_for_cue(TFSoundCueStop, TFSoundStyleSoft) isEqualToString:@"Glass"] &&
          [tf_sound_name_for_cue(TFSoundCueCancel, TFSoundStyleSoft) isEqualToString:@"Ping"] &&
          [tf_sound_name_for_cue(TFSoundCueError, TFSoundStyleSoft) isEqualToString:@"Sosumi"] &&
          tf_sound_name_for_cue(TFSoundCueNone, TFSoundStyleSoft) == nil,
          "Soft style cue names must map deterministically to distinct system sounds.");
    check(![[tf_sound_name_for_cue(TFSoundCueStart, TFSoundStyleClassicKeys) lowercaseString]
            isEqualToString:[tf_sound_name_for_cue(TFSoundCueStart, TFSoundStyleSoft) lowercaseString]],
          "Soft style must use different sounds from Classic keys.");

    /* Default OFF: no sounds during a normal dictation cycle. */
    reset_state();
    check(gTestSoundEffects == NO, "Sound effects must default OFF in tests.");
    tf_fn_action_callback(TF_FN_ACTION_HOLD_START);
    check(wait_until(1.0, ^BOOL { return gState == TF_RECORDING; }),
          "Sound-disabled setup must reach recording.");
    tf_fn_action_callback(TF_FN_ACTION_HOLD_END);
    check(wait_until(1.0, ^BOOL { return gState == TF_TRANSCRIBING; }),
          "Sound-disabled setup must reach transcribing.");
    check(gTestSoundPlayCalls == 0,
          "Disabled sound effects must not play any sound.");

    /* Enabled: start and stop/finish cues, deduped on repeated refreshes. */
    reset_state();
    gTestSoundEffects = YES;
    tf_fn_action_callback(TF_FN_ACTION_HOLD_START);
    check(wait_until(1.0, ^BOOL { return gState == TF_RECORDING; }),
          "Sound-enabled setup must reach recording.");
    check(gTestSoundPlayCalls == 1 && [gTestLastSoundName isEqualToString:@"Tink"] &&
          fabsf(gTestLastSoundVolume - 0.5f) < 0.0001f,
          "Starting dictation must play the start cue once at the default 50% volume.");
    tf_show_status(TF_RECORDING);
    tf_refresh_menu();
    tf_refresh_menu();
    check(gTestSoundPlayCalls == 1,
          "Duplicate status refreshes must not replay the start sound.");
    tf_fn_action_callback(TF_FN_ACTION_HOLD_END);
    check(wait_until(1.0, ^BOOL { return gState == TF_TRANSCRIBING; }),
          "Sound-enabled setup must reach transcribing.");
    check(gTestSoundPlayCalls == 2 && [gTestLastSoundName isEqualToString:@"Pop"] &&
          fabsf(gTestLastSoundVolume - 0.5f) < 0.0001f,
          "Stopping to transcribe must play the stop/finish cue once at 50% volume.");
    TFCaptureContext *ctx = [[TFCaptureContext alloc] init];
    ctx.language = @"en";
    ctx.pendingTranscript = @"Sound test";
    gReadyDelivery = ctx;
    gState = tf_dispatch(gState, TF_TRANSCRIPT_READY);
    check(gState == TF_DONE && gTestSoundPlayCalls == 2,
          "Finishing to Done must not double-play the stop/finish cue.");

    /* Cancel cue (Esc) and error cue (mic failure). */
    reset_state();
    gTestSoundEffects = YES;
    tf_fn_action_callback(TF_FN_ACTION_HOLD_START);
    check(wait_until(1.0, ^BOOL { return gState == TF_RECORDING; }),
          "Cancel sound setup must reach recording.");
    tf_perform_escape_cancel();
    check(gState == TF_READY && gTestSoundPlayCalls == 2 &&
          [gTestLastSoundName isEqualToString:@"Bottle"],
          "Cancelling dictation must play the cancel cue once.");

    reset_state();
    gTestSoundEffects = YES;
    gTestStartShouldSucceed = NO;
    tf_fn_action_callback(TF_FN_ACTION_HOLD_START);
    check(wait_until(1.0, ^BOOL { return gState == TF_MICROPHONE_ERROR; }),
          "Error sound setup must reach microphone error.");
    check(gTestSoundPlayCalls == 2 && [gTestLastSoundName isEqualToString:@"Basso"],
          "Dictation failure must play the error cue once after start.");
    tf_show_status(TF_MICROPHONE_ERROR);
    tf_refresh_menu();
    check(gTestSoundPlayCalls == 2,
          "Duplicate error status refreshes must not replay the error sound.");

    /* Soft style and custom volume apply immediately. */
    reset_state();
    gTestSoundEffects = YES;
    gTestSoundStyle = TFSoundStyleSoft;
    gTestSoundVolume = 0.25;
    tf_fn_action_callback(TF_FN_ACTION_HOLD_START);
    check(wait_until(1.0, ^BOOL { return gState == TF_RECORDING; }),
          "Soft style setup must reach recording.");
    check(gTestSoundPlayCalls == 1 && [gTestLastSoundName isEqualToString:@"Purr"] &&
          fabsf(gTestLastSoundVolume - 0.25f) < 0.0001f,
          "Soft style start cue must use the Soft sound and apply the configured volume.");
    tf_fn_action_callback(TF_FN_ACTION_HOLD_END);
    check(wait_until(1.0, ^BOOL { return gState == TF_TRANSCRIBING; }),
          "Soft style setup must reach transcribing.");
    check(gTestSoundPlayCalls == 2 && [gTestLastSoundName isEqualToString:@"Glass"] &&
          fabsf(gTestLastSoundVolume - 0.25f) < 0.0001f,
          "Soft style stop cue must use the Soft sound and apply the configured volume.");

    /* Non-dictation refreshes never play sounds. */
    reset_state();
    gTestSoundEffects = YES;
    tf_show_status(TF_READY);
    tf_refresh_menu();
    check(gTestSoundPlayCalls == 0,
          "Idle launch/menu/settings refreshes must not play sounds.");
}

static void test_live_preview_chunk_forwarding_and_throttle(void) {
    reset_state();
    tf_fn_action_callback(TF_FN_ACTION_HOLD_START);
    check(wait_until(1.0, ^BOOL { return gState == TF_RECORDING && gTestStreamStartCalls == 1; }),
          "Live preview setup must reach recording and start one stream.");
    check([gTestStreamLastModel isEqualToString:gTestModelPath] &&
          [gTestStreamLastLanguage isEqualToString:@"en"],
          "Live stream must start with the capture model path and language.");
    TFAudioCapture *capture = gActiveCapture.capture;
    check(capture != nil && capture.chunkHandler != nil,
          "Capture must install a live chunk handler before start.");

    float samples[4] = { 0.25f, -0.5f, 0.125f, 0.0f };
    NSData *chunk = [NSData dataWithBytes:samples length:sizeof(samples)];
    capture.chunkHandler(chunk);
    check(wait_until(1.0, ^BOOL { return gTestStreamPushCalls == 1; }),
          "Audio chunks must be forwarded to the live stream on gAsrQueue.");
    check(gTestStreamPushFrames == 4 && fabsf(gTestStreamFirstSample - 0.25f) < 0.0001f,
          "Forwarded chunk must preserve sample count and values.");

    NSUInteger previewCallsBefore = gTestPreviewUpdateCalls;
    dispatch_sync(gAsrQueue, ^{
        for (int i = 1; i <= 5; i++) {
            if (gTestStreamUpdate != nil) {
                gTestStreamUpdate([NSString stringWithFormat:@"c%d", i],
                                  [NSString stringWithFormat:@"p%d", i]);
            }
        }
    });
    pump(0.01);
    check(gTestPreviewUpdateCalls == previewCallsBefore + 1 &&
          [gTestPreviewLastCommitted isEqualToString:@"c1"] &&
          [gTestPreviewLastPartial isEqualToString:@"p1"],
          "Rapid live updates must dispatch the first immediately and coalesce the rest.");
    pump(0.14);
    check(gTestPreviewUpdateCalls == previewCallsBefore + 2 &&
          [gTestPreviewLastCommitted isEqualToString:@"c5"] &&
          [gTestPreviewLastPartial isEqualToString:@"p5"],
          "Throttled preview must deliver one trailing update with the latest text.");

    NSUInteger pushesBeforeCancel = gTestStreamPushCalls;
    [gTestPreviewHistory removeAllObjects];
    tf_perform_escape_cancel();
    check(wait_until(1.0, ^BOOL { return gState == TF_READY && gTestStreamFreeCalls == 1; }),
          "Cancel must free the live stream.");
    check(gTestStreamFinishCalls == 0,
          "Cancel must discard the live stream without finishing it.");
    check([gTestPreviewLastCommitted isEqualToString:@""] &&
          [gTestPreviewLastPartial isEqualToString:@""],
          "Cancel must clear the live preview.");

    capture.chunkHandler(chunk);
    dispatch_sync(gAsrQueue, ^{
        if (gTestStreamUpdate != nil) gTestStreamUpdate(@"LATE", @"chunk");
    });
    pump(0.05);
    check(gTestStreamPushCalls == pushesBeforeCancel,
          "Late chunks after cancel must be ignored.");
    check(![gTestPreviewHistory containsObject:@"LATE|chunk"],
          "Late stream updates after cancel must be ignored.");
}

static void test_live_preview_generation_guard(void) {
    reset_state();
    tf_fn_action_callback(TF_FN_ACTION_HOLD_START);
    check(wait_until(1.0, ^BOOL { return gState == TF_RECORDING && gTestStreamStartCalls == 1; }),
          "Generation guard setup must reach recording.");
    [gTestPreviewHistory removeAllObjects];

    dispatch_sync(gAsrQueue, ^{
        if (gTestStreamUpdate != nil) gTestStreamUpdate(@"STALE", @"preview");
    });
    tf_perform_escape_cancel();
    pump(0.05);
    check(![gTestPreviewHistory containsObject:@"STALE|preview"],
          "Queued preview from a cancelled generation must never appear on screen.");
    check([gTestPreviewLastCommitted isEqualToString:@""],
          "Cancelled generation preview must be cleared.");
    check(wait_until(1.0, ^BOOL { return gTestStreamFreeCalls == 1; }),
          "Cancelled stream must be freed.");

    tf_fn_action_callback(TF_FN_ACTION_HOLD_START);
    check(wait_until(1.0, ^BOOL { return gState == TF_RECORDING && gTestStreamStartCalls == 2; }),
          "Next dictation must start a fresh live stream.");
    dispatch_sync(gAsrQueue, ^{
        if (gTestStreamUpdate != nil) gTestStreamUpdate(@"NEW", @"preview");
    });
    check(wait_until(1.0, ^BOOL { return [gTestPreviewLastCommitted isEqualToString:@"NEW"]; }),
          "New generation preview must appear after the previous cancellation.");
    tf_perform_escape_cancel();
    check(wait_until(1.0, ^BOOL { return gState == TF_READY; }),
          "Generation guard cleanup cancel must return to Ready.");
}

static void test_live_preview_finish_cleanup_and_final_pcm(void) {
    reset_state();
    gTestPcmTranscript = @"Final from full context";
    tf_fn_action_callback(TF_FN_ACTION_HOLD_START);
    check(wait_until(1.0, ^BOOL { return gState == TF_RECORDING && gTestStreamStartCalls == 1; }),
          "Finish cleanup setup must reach recording.");
    TFAudioCapture *capture = gActiveCapture.capture;
    float samples[2] = { 0.1f, 0.2f };
    NSData *chunk = [NSData dataWithBytes:samples length:sizeof(samples)];
    capture.chunkHandler(chunk);
    check(wait_until(1.0, ^BOOL { return gTestStreamPushCalls == 1; }),
          "Preview chunk must reach the stream before stop.");
    dispatch_sync(gAsrQueue, ^{
        if (gTestStreamUpdate != nil) gTestStreamUpdate(@"Preview", @"tentative");
    });
    check(wait_until(1.0, ^BOOL { return [gTestPreviewLastCommitted isEqualToString:@"Preview"]; }),
          "Preview must be visible before stop.");
    NSUInteger pushesBeforeStop = gTestStreamPushCalls;

    tf_fn_action_callback(TF_FN_ACTION_HOLD_END);
    check(wait_until(2.0, ^BOOL { return gState == TF_DONE && gTestPcmTranscribeCalls == 1; }),
          "Stop must transcribe final PCM and reach Done.");
    check(gTestStreamFinishCalls == 1 && gTestStreamFreeCalls == 1,
          "Stop must finish and free the live stream exactly once.");
    check(gTestStreamFinishSeq > 0 && gTestStreamFinishSeq < gTestStreamFreeSeq &&
          gTestStreamFreeSeq < gTestPcmSeq,
          "Live stream must finish/free on gAsrQueue before final full-context transcription.");
    check(gTestPcmSampleCount == gTestStopSampleCount,
          "Final transcription must use the full captured PCM buffer.");
    check([gTestPreviewLastCommitted isEqualToString:@""] &&
          [gTestPreviewLastPartial isEqualToString:@""],
          "Stop must clear the live preview before Transcribing/Done.");
    check([[TestBubblePasteboard generalPasteboard].lastString isEqualToString:@"Final from full context"],
          "Delivered transcript must still come from tf_asr_transcribe_pcm, not the live preview.");
    check(gLastOverlayMode == TF_OVERLAY_STANDARD &&
          [gLastOverlayDetail hasPrefix:@"Copied — press ⌘V"],
          "Copy fallback standard overlay must win after live preview stop.");

    capture.chunkHandler(chunk);
    pump(0.05);
    check(gTestStreamPushCalls == pushesBeforeStop,
          "Late chunks after stop must be ignored.");
}

static void test_cleanup_delivery_hook(void) {
    /* Cleanup ON: final transcript is cleaned before copy/paste/history; live preview stays raw. */
    reset_state();
    gTestCleanupEnabled = YES;
    gTestPcmTranscript = @"um hello hello 1000 example dot com";
    tf_fn_action_callback(TF_FN_ACTION_HOLD_START);
    check(wait_until(1.0, ^BOOL { return gState == TF_RECORDING && gTestStreamStartCalls == 1; }),
          "Cleanup hook setup must reach recording with a live stream.");
    dispatch_sync(gAsrQueue, ^{
        if (gTestStreamUpdate != nil) gTestStreamUpdate(@"um hello", @"uhh");
    });
    check(wait_until(1.0, ^BOOL { return [gTestPreviewLastCommitted isEqualToString:@"um hello"]; }),
          "Live preview must remain raw before final cleanup.");
    tf_fn_action_callback(TF_FN_ACTION_HOLD_END);
    check(wait_until(2.0, ^BOOL { return gState == TF_DONE && gTestPcmTranscribeCalls == 1; }),
          "Cleanup hook setup must finish final transcription.");
    check([[TestBubblePasteboard generalPasteboard].lastString isEqualToString:@"Hello 1,000 example.com"],
          "Cleanup ON must clean final transcript before clipboard/paste delivery.");
    check([gLastTranscript isEqualToString:@"Hello 1,000 example.com"],
          "Cleanup ON must clean final transcript before Copy Last history.");

    /* Cleanup OFF: verbatim delivery including fillers, repeats, and raw number/link words. */
    reset_state();
    gTestCleanupEnabled = NO;
    gTestPcmTranscript = @"um hello hello 1000 example dot com";
    tf_fn_action_callback(TF_FN_ACTION_HOLD_START);
    check(wait_until(1.0, ^BOOL { return gState == TF_RECORDING; }),
          "Cleanup OFF setup must reach recording.");
    tf_fn_action_callback(TF_FN_ACTION_HOLD_END);
    check(wait_until(2.0, ^BOOL { return gState == TF_DONE && gTestPcmTranscribeCalls == 1; }),
          "Cleanup OFF setup must finish final transcription.");
    check([[TestBubblePasteboard generalPasteboard].lastString isEqualToString:@"um hello hello 1000 example dot com"],
          "Cleanup OFF must deliver the transcript verbatim.");
    check([gLastTranscript isEqualToString:@"um hello hello 1000 example dot com"],
          "Cleanup OFF must keep Copy Last verbatim.");

    /* Practice delivery receives cleaned text when ON and verbatim text when OFF. */
    reset_state();
    gTestCleanupEnabled = YES;
    __block NSString *practiceText = nil;
    TFCaptureContext *ctx = [[TFCaptureContext alloc] init];
    ctx.language = @"en";
    ctx.pendingTranscript = @"um twenty five percent example dot com";
    ctx.practiceReceiver = ^(NSString *transcript) { practiceText = [transcript copy]; };
    gReadyDelivery = ctx;
    tf_deliver_transcript();
    check([practiceText isEqualToString:@"25% example.com"],
          "Practice delivery must receive the cleaned transcript when Cleanup is ON.");
    check(gLastTranscript == nil, "Practice delivery must not update Copy Last transcript.");

    reset_state();
    gTestCleanupEnabled = NO;
    practiceText = nil;
    TFCaptureContext *ctx2 = [[TFCaptureContext alloc] init];
    ctx2.language = @"en";
    ctx2.pendingTranscript = @"um twenty five percent example dot com";
    ctx2.practiceReceiver = ^(NSString *transcript) { practiceText = [transcript copy]; };
    gReadyDelivery = ctx2;
    tf_deliver_transcript();
    check([practiceText isEqualToString:@"um twenty five percent example dot com"],
          "Practice delivery must receive verbatim text when Cleanup is OFF.");
}

static void test_history_delivery_hooks(void) {
    reset_state();
    gTestPcmTranscript = @"History hook transcript";
    gTestAutoPastePref = NO;
    gTestHistoryKeepRecordings = YES;
    gTestHistoryRetentionDays = 7;
    tf_fn_action_callback(TF_FN_ACTION_HOLD_START);
    check(wait_until(1.0, ^BOOL { return gState == TF_RECORDING; }),
          "History hook setup must reach recording.");
    tf_fn_action_callback(TF_FN_ACTION_HOLD_END);
    check(wait_until(2.0, ^BOOL { return gState == TF_DONE; }),
          "History hook stop must deliver transcript.");
    check(gTestHistorySaves.count == 1,
          "Delivered non-practice dictation must save a history entry.");
    NSDictionary<NSString *, id> *save = gTestHistorySaves.firstObject;
    check([save[@"text"] isEqualToString:@"History hook transcript"] &&
          [save[@"language"] isEqualToString:@"en"] &&
          [save[@"durationMs"] integerValue] == 100,
          "History save must include transcript, language, and duration.");
    check([save[@"pcm"] length] == gTestStopSampleCount * sizeof(float),
          "Keep recordings ON must pass captured PCM to history save.");

    reset_state();
    gTestPcmTranscript = @"No recording transcript";
    gTestAutoPastePref = NO;
    gTestHistoryKeepRecordings = NO;
    tf_fn_action_callback(TF_FN_ACTION_HOLD_START);
    check(wait_until(1.0, ^BOOL { return gState == TF_RECORDING; }),
          "Keep recordings OFF setup must reach recording.");
    tf_fn_action_callback(TF_FN_ACTION_HOLD_END);
    check(wait_until(2.0, ^BOOL { return gState == TF_DONE; }),
          "Keep recordings OFF stop must deliver transcript.");
    check(gTestHistorySaves.count == 1 && gTestHistorySaves.firstObject[@"pcm"] == nil,
          "Keep recordings OFF must not pass PCM to history save.");

    reset_state();
    gTestPcmTranscript = @"Retention off transcript";
    gTestAutoPastePref = NO;
    gTestHistoryKeepRecordings = YES;
    gTestHistoryRetentionDays = 0;
    tf_fn_action_callback(TF_FN_ACTION_HOLD_START);
    check(wait_until(1.0, ^BOOL { return gState == TF_RECORDING; }),
          "Retention Off setup must reach recording.");
    tf_fn_action_callback(TF_FN_ACTION_HOLD_END);
    check(wait_until(2.0, ^BOOL { return gState == TF_DONE; }),
          "Retention Off stop must deliver transcript.");
    check(gTestHistorySaves.count == 1 && gTestHistorySaves.firstObject[@"pcm"] == nil,
          "Retention Off must not retain captured PCM for history.");

    reset_state();
    TFCaptureContext *practiceCtx = [[TFCaptureContext alloc] init];
    practiceCtx.language = @"en";
    practiceCtx.pendingTranscript = @"Practice transcript";
    practiceCtx.recordedPCM = [NSData dataWithBytes:"x" length:4];
    __block NSString *practiceReceived = nil;
    practiceCtx.practiceReceiver = ^(NSString *transcript) {
        practiceReceived = transcript;
    };
    gReadyDelivery = practiceCtx;
    tf_deliver_transcript();
    check([practiceReceived isEqualToString:@"Practice transcript"] && gTestHistorySaves.count == 0,
          "Practice transcripts must never be saved to history.");

    reset_state();
    gTestPcmTranscript = @"Cancelled transcript";
    tf_fn_action_callback(TF_FN_ACTION_HOLD_START);
    check(wait_until(1.0, ^BOOL { return gState == TF_RECORDING; }),
          "Cancel setup must reach recording.");
    tf_fn_action_callback(TF_FN_ACTION_CANCEL);
    check(wait_until(1.0, ^BOOL { return gState == TF_READY; }),
          "Cancel must return to Ready.");
    pump(0.05);
    check(gTestHistorySaves.count == 0,
          "Cancelled dictation must not save history.");
}

int main(void) {
    @autoreleasepool {
        gTestModelPath = [NSTemporaryDirectory() stringByAppendingPathComponent:
            [NSString stringWithFormat:@"tf-mock-model-%@.bin", [NSUUID UUID].UUIDString]];
        [[NSData dataWithBytes:"x" length:1] writeToFile:gTestModelPath atomically:YES];
        [NSApplication sharedApplication];
        test_mode_selection_matrix();
        test_accidental_tap_delay();
        test_hold_release_transcribe_deliver_and_suppress();
        test_cancel_failure_and_tap_shutdown();
        test_missing_model_blocks_dictation();
        test_escape_cancel_and_toggle_actions();
        test_preload_after_capture_start();
        test_empty_pcm_failure_recovery_and_async_cancel();
        test_sound_feedback_cues_and_dedupe();
        test_live_preview_chunk_forwarding_and_throttle();
        test_live_preview_generation_guard();
        test_live_preview_finish_cleanup_and_final_pcm();
        test_cleanup_delivery_hook();
        test_history_delivery_hooks();
        puts("Modifier bubble lifecycle, timing, Escape cancel, suppression, and fallback tests passed.");
    }
    return EXIT_SUCCESS;
}
