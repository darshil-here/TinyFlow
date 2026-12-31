#import <ApplicationServices/ApplicationServices.h>
#import <AVFoundation/AVFoundation.h>
#import <Carbon/Carbon.h>
#import <Cocoa/Cocoa.h>

#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>

#include "tinyflow-ui.h"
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
static BOOL gTestFnPref = YES;
static BOOL gTestAutoPastePref = NO;
static BOOL gTestModelInstalled = YES;
static NSUInteger gShowSetupCalls = 0;

static NSUInteger gOverlayCallCount = 0;
static uint32_t gLastOverlayStatus = TF_READY;
static uint32_t gLastOverlayMode = TF_OVERLAY_STANDARD;
static TFAudioLevelProvider gLastOverlayLevelProvider = NULL;
static BOOL gSawFnBubbleDuringSession = NO;
static BOOL gSawStandardOverlayDuringSession = NO;
static NSUInteger gStartCaptureCalls = 0;
static NSUInteger gFinishCaptureCalls = 0;
static NSUInteger gCancelCaptureCalls = 0;
static NSUInteger gDeliverCalls = 0;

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
            if (state == TF_STARTING || state == TF_RECORDING) {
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
    (void)m; (void)l; (void)c; (void)s; (void)n; (void)o; (void)cap;
    return 0;
}
NSString *tf_setting_language(void) { return @"en"; }
NSString *tf_model_canonical_language(NSString *code) { return code ?: @"en"; }
NSURL *tf_model_url_for_language(NSString *code) {
    (void)code;
    return gTestModelInstalled ? [NSURL fileURLWithPath:@"/mock/model"] : nil;
}
NSString *tf_setting_microphone_uid(void) { return @""; }
BOOL tf_setting_fn_enabled(void) { return gTestFnPref; }
BOOL tf_setting_auto_paste(void) { return gTestAutoPastePref; }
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
    (void)detail; (void)anchor;
    gOverlayCallCount++;
    gLastOverlayStatus = status;
    gLastOverlayMode = mode;
    gLastOverlayLevelProvider = level_provider;
    if (mode == TF_OVERLAY_FN_BUBBLE) gSawFnBubbleDuringSession = YES;
    if (mode == TF_OVERLAY_STANDARD) gSawStandardOverlayDuringSession = YES;
}
void tf_show_vocabulary(void) {}
NSView *tf_vocabulary_settings_view(void) { return [NSView new]; }
NSView *tf_agent_settings_view(void) { return [NSView new]; }
NSString *tf_vocabulary_context(NSString *language) { (void)language; return @""; }
NSString *tf_vocabulary_apply(NSString *text, NSString *language) { (void)language; return text; }
void tf_vocabulary_record_transcript(NSString *text, NSString *language) { (void)text; (void)language; }
NSString *tf_agent_context(NSRunningApplication *application) { (void)application; return @""; }

void tf_fn_tap_configure(TFFnActionCallback a, TFFnStatusCallback s) { (void)a; (void)s; }
int tf_fn_tap_is_active(void) { return gTestFnTapActive ? 1 : 0; }
uint32_t tf_fn_tap_status(void) {
    if (!gTestFnPref) return TF_FN_TAP_DISABLED;
    if (gTestFnTapActive) return TF_FN_TAP_ACTIVE;
    return gTestFnAccessGranted ? TF_FN_TAP_UNAVAILABLE : TF_FN_TAP_PERMISSION_DENIED;
}
int tf_fn_tap_access_granted(void) { return gTestFnAccessGranted ? 1 : 0; }
int tf_fn_tap_request_access(void) { return gTestFnAccessGranted ? 1 : 0; }
int tf_fn_tap_set_enabled(int enabled) { gTestFnTapActive = (enabled && gTestFnAccessGranted); return gTestFnTapActive ? 1 : 0; }
int tf_fn_tap_retry(void) { gTestFnTapActive = (gTestFnPref && gTestFnAccessGranted); return gTestFnTapActive ? 1 : 0; }
void tf_fn_tap_reset_gesture(void) {}
void tf_fn_tap_shutdown(void) { gTestFnTapActive = NO; }

@implementation TFAudioCapture
- (BOOL)startWithDeviceUID:(NSString *)u ended:(TFAudioEnded)e error:(NSError **)err {
    (void)u; (void)e;
    if (!gTestStartShouldSucceed) {
        if (err != NULL) {
            *err = [NSError errorWithDomain:@"test" code:1 userInfo:@{ NSLocalizedDescriptionKey: @"Test mic failure" }];
        }
        return NO;
    }
    return YES;
}
- (NSData *)stop { return [NSData data]; }
- (void)cancel {}
- (float)currentLevel { return gTestCaptureLevel; }
@end

#define AVCaptureDevice TestBubbleCaptureDevice
#define NSPasteboard TestBubblePasteboard
#define NSWorkspace TestBubbleAppWorkspace
#define CGPreflightPostEventAccess() false
#define AXIsProcessTrusted() false
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wnullability-completeness"
#import "../native/macos.m"
#pragma clang diagnostic pop
#undef AXIsProcessTrusted
#undef CGPreflightPostEventAccess
#undef NSWorkspace
#undef NSPasteboard
#undef AVCaptureDevice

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
    gActiveCapture = nil;
    gReadyDelivery = nil;
    gLastTranscript = nil;
    gTestMicStatus = AVAuthorizationStatusAuthorized;
    gTestStartShouldSucceed = YES;
    gTestCaptureLevel = 0.0f;
    gTestFnAccessGranted = YES;
    gTestFnTapActive = YES;
    gTestFnPref = YES;
    gTestAutoPastePref = NO;
    gTestModelInstalled = YES;
    gShowSetupCalls = 0;
    gOverlayCallCount = 0;
    gLastOverlayStatus = TF_READY;
    gLastOverlayMode = TF_OVERLAY_STANDARD;
    gLastOverlayLevelProvider = NULL;
    gSawFnBubbleDuringSession = NO;
    gSawStandardOverlayDuringSession = NO;
    gStartCaptureCalls = 0;
    gFinishCaptureCalls = 0;
    gCancelCaptureCalls = 0;
    gDeliverCalls = 0;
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
    check(tf_overlay_mode_for_state(TF_TRANSCRIBING, 0, 1, 0) == TF_OVERLAY_SUPPRESSED,
          "Fn release transcribing must suppress old generic overlay.");
    check(tf_overlay_mode_for_state(TF_DONE, 0, 1, 0) == TF_OVERLAY_SUPPRESSED,
          "Fn completion TF_DONE must suppress old generic overlay.");
    check(tf_overlay_mode_for_state(TF_EMPTY, 0, 1, 0) == TF_OVERLAY_SUPPRESSED,
          "Fn completion TF_EMPTY must suppress old generic overlay.");
    check(tf_overlay_mode_for_state(TF_RECOGNITION_ERROR, 0, 1, 0) == TF_OVERLAY_SUPPRESSED,
          "Fn completion TF_RECOGNITION_ERROR must suppress old generic overlay.");
    check(tf_overlay_mode_for_state(TF_TRANSCRIBING, 0, 0, 0) == TF_OVERLAY_SUPPRESSED,
          "Mouse / Ctrl-Shift-Space transcribing must suppress old generic overlay.");
    check(tf_overlay_mode_for_state(TF_DONE, 0, 0, 0) == TF_OVERLAY_SUPPRESSED,
          "Mouse / Ctrl-Shift-Space completion must suppress old generic overlay.");
    check(tf_overlay_mode_for_state(TF_EMPTY, 0, 0, 0) == TF_OVERLAY_SUPPRESSED,
          "Mouse / Ctrl-Shift-Space empty must suppress old generic overlay.");
    check(tf_overlay_mode_for_state(TF_RECOGNITION_ERROR, 0, 0, 0) == TF_OVERLAY_SUPPRESSED,
          "Mouse / Ctrl-Shift-Space recognition error must suppress old generic overlay.");
    check(tf_overlay_mode_for_state(TF_MICROPHONE_ERROR, 0, 1, 0) == TF_OVERLAY_STANDARD,
          "Mic error must still surface standard error status.");
    check(tf_overlay_mode_for_state(TF_HOTKEY_ERROR, 0, 0, 0) == TF_OVERLAY_STANDARD,
          "Hotkey error must still surface standard error status.");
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

    /* Release Fn: bubble hides immediately, transcription & delivery proceed, no generic overlay. */
    tf_fn_action_callback(TF_FN_ACTION_HOLD_END);
    check(wait_until(1.0, ^BOOL { return gState == TF_TRANSCRIBING; }),
          "Fn release during recording must enter TF_TRANSCRIBING.");
    check(gLastOverlayMode == TF_OVERLAY_SUPPRESSED,
          "Fn release must suppress generic overlay immediately at TF_TRANSCRIBING.");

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
    check(gLastOverlayMode == TF_OVERLAY_SUPPRESSED,
          "Generic overlay must stay suppressed at TF_DONE.");

    /* Subsequent menu/clipboard-restore refresh must NOT resurrect the generic overlay. */
    tf_refresh_menu();
    check(gLastOverlayMode == TF_OVERLAY_SUPPRESSED && !gSawStandardOverlayDuringSession,
          "Subsequent menu refresh after Fn completion must not show generic overlay.");

    /* Next Mouse / Ctrl-Shift-Space toggle also uses compact bubble and never legacy standard banner. */
    tf_request_dictation_toggle();
    check(wait_until(1.0, ^BOOL { return gState == TF_RECORDING && gLastOverlayMode == TF_OVERLAY_FN_BUBBLE; }),
          "Mouse / Ctrl-Shift-Space toggle must show compact bubble while recording.");
    check(!gSawStandardOverlayDuringSession,
          "Normal Ctrl-Shift-Space / menu toggle must never show legacy standard overlay.");
    check(gLastOverlayLevelProvider != NULL,
          "Toggle recording bubble must wire live audio level provider.");
    tf_request_dictation_toggle();
    check(wait_until(1.0, ^BOOL { return gState == TF_TRANSCRIBING && gLastOverlayMode == TF_OVERLAY_SUPPRESSED; }),
          "Stopping Ctrl-Shift-Space / menu toggle must hide compact bubble immediately.");
    check(!gSawStandardOverlayDuringSession,
          "Transcribing after toggle stop must not show legacy standard overlay.");
    TFCaptureContext *ctx2 = [[TFCaptureContext alloc] init];
    ctx2.language = @"en";
    ctx2.pendingTranscript = @"Toggle transcript";
    gReadyDelivery = ctx2;
    gState = tf_dispatch(gState, TF_TRANSCRIPT_READY);
    check(gState == TF_DONE && gLastOverlayMode == TF_OVERLAY_SUPPRESSED && !gSawStandardOverlayDuringSession,
          "Done after toggle must stay suppressed with zero legacy banner.");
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
          [gLastErrorDetail containsString:@"Download a speech model before dictating"],
          "Missing model must block toggle capture and report a clear error.");

    tf_fn_action_callback(TF_FN_ACTION_HOLD_START);
    check(wait_until(1.0, ^BOOL { return gShowSetupCalls == 2; }),
          "Fn hold-to-talk without a speech model must show onboarding.");
    pump(0.05);
    check(gState == TF_READY && gStartCaptureCalls == 0 && !gHoldOwnedCapture &&
          [gLastErrorDetail containsString:@"Download a speech model before dictating"],
          "Missing model must block Fn hold capture and keep the session idle.");
}

int main(void) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        test_mode_selection_matrix();
        test_accidental_tap_delay();
        test_hold_release_transcribe_deliver_and_suppress();
        test_cancel_failure_and_tap_shutdown();
        test_missing_model_blocks_dictation();
        puts("Fn bubble lifecycle, timing, suppression, and fallback tests passed.");
    }
    return EXIT_SUCCESS;
}
