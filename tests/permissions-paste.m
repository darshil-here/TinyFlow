#import <ApplicationServices/ApplicationServices.h>
#import <AVFoundation/AVFoundation.h>
#import <Carbon/Carbon.h>
#import <Cocoa/Cocoa.h>

#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>

#include "tinyflow-ui.h"
#include "tinyflow-history.h"
#include "../native/paste.h"

/*
 * Permission-free tests for native/macos.m + native/paste.m covering:
 * - tf_auto_paste_access_ready() (CGPreflightPostEventAccess, distinct from AXIsProcessTrusted)
 * - tf_prompt_accessibility() (CGRequestPostEventAccess + mismatch message + AX prompt)
 * - Same-focus auto-paste dispatch via CGEventPost(kCGSessionEventTap, ...) when
 *   authorized vs denied / fallback cases (AX-only mismatch, post-only without AX,
 *   pref OFF, self frontmost, active app changed, IsSecureEventInputEnabled,
 *   secure text field, focus changed, focus race before post, post-access race,
 *   clipboard restore vs external change vs macOS 15.4+ prompt-safe skip)
 * - Fn hold-to-talk fallback when Input Monitoring is denied vs granted
 *
 * Uses in-memory pasteboard, fake AX elements, fake workspace, and recorded
 * CGEventPost events. Never accesses real TCC, clipboard, audio, or other apps.
 */

static BOOL gTestPostEventAccess = NO;
static BOOL gTestPostEventRequestResult = NO;
static NSUInteger gTestPostEventRequestCalls = 0;
static NSUInteger gTestPostEventPreflightCalls = 0;
static NSUInteger gTestFailPostEventOnPreflightCall = 0;

static BOOL gTestAXTrusted = NO;
static BOOL gTestAXPromptSeen = NO;
static NSUInteger gTestAXTrustedPromptCalls = 0;

static BOOL gTestSecureEventInput = NO;

static BOOL gTestAutoPastePref = YES;
static BOOL gTestCleanupEnabled = YES;
static BOOL gTestHistoryKeepRecordings = NO;
static NSInteger gTestHistoryRetentionDays = 7;
static NSUInteger gTestHistoryApplyRetentionCalls = 0;
static NSMutableArray<NSDictionary<NSString *, id> *> *gTestHistorySaves = nil;
static uint32_t gTestDictationKey = TF_DICTATION_KEY_RIGHT_OPTION;
static BOOL gTestDoubleTapEnabled = YES;
static TFShortcutKeyFamily gTestShortcutFamily = TFShortcutKeyFamilyOption;
static TFShortcutSide gTestShortcutSide = TFShortcutSideRight;
static TFShortcutMode gTestShortcutMode = TFShortcutModeHoldOrDoubleTap;
static TinyFlowToggleShortcut gTestToggleShortcut = { -1, 0 };
static uint32_t gTestTapTriggerKey = TF_DICTATION_KEY_RIGHT_OPTION;
static BOOL gTestTapDoubleTapEnabled = YES;
static BOOL gTestFnAccessGranted = NO;
static BOOL gTestFnTapActive = NO;
static BOOL gTestFnRequestResult = NO;
static NSUInteger gTestFnRequestCalls = 0;
static NSUInteger gTestFnSetEnabledCalls = 0;
static NSUInteger gTestFnRetryCalls = 0;
static int gTestLastFnSetEnabled = -1;

static NSString *gTestOpenedURL = nil;
static NSUInteger gTestOpenedURLCalls = 0;
static NSUInteger gTestShowSettingsCalls = 0;
static NSUInteger gTestOverlayCalls = 0;
static uint32_t gTestLastOverlayStatus = TF_READY;
static uint32_t gTestLastOverlayMode = TF_OVERLAY_SUPPRESSED;
static NSString *gTestLastOverlayDetail = nil;

static CFStringRef gTestFocusOnCheck1 = NULL;
static CFStringRef gTestFocusOnCheck2 = NULL;
static NSUInteger gTestFocusQueryCount = 0;
static BOOL gTestFocusIsSecure = NO;
static AXError gTestFocusError = kAXErrorSuccess;

typedef struct RecordedKeyEvent {
    CGEventTapLocation tap;
    CGEventSourceStateID sourceState;
    CGKeyCode keycode;
    CGEventFlags flags;
    BOOL keyDown;
} RecordedKeyEvent;

static RecordedKeyEvent gPostedEvents[8];
static NSUInteger gPostedEventCount = 0;

@interface TestRunningApp : NSObject
@property (nonatomic, assign) pid_t processIdentifier;
@property (nonatomic, copy) NSString *localizedName;
@property (nonatomic, copy) NSString *bundleIdentifier;
@property (nonatomic, assign, getter=isTerminated) BOOL terminated;
@end

@implementation TestRunningApp
@end

static TestRunningApp *gTestFrontApp = nil;

@interface TestPasteboard : NSObject
@property (nonatomic, strong) NSMutableArray<NSPasteboardItem *> *items;
@property (nonatomic, assign) NSInteger changeCount;
@property (nonatomic, assign) NSInteger accessBehavior;
+ (instancetype)generalPasteboard;
- (NSArray<NSPasteboardItem *> *)pasteboardItems;
- (NSInteger)clearContents;
- (BOOL)writeObjects:(NSArray<id<NSPasteboardWriting>> *)objects;
- (BOOL)setString:(NSString *)string forType:(NSPasteboardType)dataType;
- (NSString *)stringForType:(NSPasteboardType)dataType;
@end

static TestPasteboard *gTestPasteboard = nil;

@implementation TestPasteboard
+ (instancetype)generalPasteboard {
    if (gTestPasteboard == nil) {
        gTestPasteboard = [TestPasteboard new];
        gTestPasteboard.items = [NSMutableArray array];
    }
    return gTestPasteboard;
}
- (NSArray<NSPasteboardItem *> *)pasteboardItems { return [self.items copy]; }
- (NSInteger)clearContents {
    [self.items removeAllObjects];
    self.changeCount++;
    return self.changeCount;
}
- (BOOL)writeObjects:(NSArray<id<NSPasteboardWriting>> *)objects {
    for (id obj in objects) {
        if ([obj isKindOfClass:[NSPasteboardItem class]]) {
            [self.items addObject:(NSPasteboardItem *)obj];
        }
    }
    self.changeCount++;
    return YES;
}
- (BOOL)setString:(NSString *)string forType:(NSPasteboardType)dataType {
    NSPasteboardItem *item = [NSPasteboardItem new];
    BOOL ok = [item setString:string forType:dataType];
    if (ok) {
        [self.items addObject:item];
        self.changeCount++;
    }
    return ok;
}
- (NSString *)stringForType:(NSPasteboardType)dataType {
    for (NSPasteboardItem *item in self.items) {
        NSString *s = [item stringForType:dataType];
        if (s != nil) return s;
    }
    return nil;
}
@end

@interface TestWorkspace : NSObject
+ (instancetype)sharedWorkspace;
- (NSRunningApplication *)frontmostApplication;
- (BOOL)openURL:(NSURL *)url;
- (void)activateFileViewerSelectingURLs:(NSArray<NSURL *> *)fileURLs;
- (void)openApplicationAtURL:(NSURL *)applicationURL
               configuration:(NSWorkspaceOpenConfiguration *)configuration
           completionHandler:(void (^)(NSRunningApplication *app, NSError *error))completionHandler;
- (NSNotificationCenter *)notificationCenter;
@end

@implementation TestWorkspace
+ (instancetype)sharedWorkspace {
    static TestWorkspace *ws = nil;
    if (ws == nil) ws = [TestWorkspace new];
    return ws;
}
- (NSRunningApplication *)frontmostApplication {
    return (NSRunningApplication *)gTestFrontApp;
}
- (BOOL)openURL:(NSURL *)url {
    gTestOpenedURLCalls++;
    gTestOpenedURL = url.absoluteString;
    return YES;
}
- (void)activateFileViewerSelectingURLs:(NSArray<NSURL *> *)fileURLs {
    (void)fileURLs;
}
- (void)openApplicationAtURL:(NSURL *)applicationURL
               configuration:(NSWorkspaceOpenConfiguration *)configuration
           completionHandler:(void (^)(NSRunningApplication *app, NSError *error))completionHandler {
    (void)applicationURL; (void)configuration; (void)completionHandler;
}
- (NSNotificationCenter *)notificationCenter {
    return [NSWorkspace sharedWorkspace].notificationCenter;
}
@end

static bool test_preflight_post_event_access(void) {
    gTestPostEventPreflightCalls++;
    if (gTestFailPostEventOnPreflightCall > 0 &&
        gTestPostEventPreflightCalls >= gTestFailPostEventOnPreflightCall) {
        return false;
    }
    return gTestPostEventAccess ? true : false;
}

static bool test_request_post_event_access(void) {
    gTestPostEventRequestCalls++;
    gTestPostEventAccess = gTestPostEventRequestResult;
    return gTestPostEventRequestResult ? true : false;
}

static Boolean test_is_secure_event_input_enabled(void) {
    return gTestSecureEventInput ? true : false;
}

/* Fake CoreGraphics keyboard event objects backed by CFMutableDictionary so real CFRelease frees them. */
static CGEventSourceRef test_event_source_create(CGEventSourceStateID stateID) {
    CFMutableDictionaryRef d = CFDictionaryCreateMutable(NULL, 0, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
    CFDictionarySetValue(d, CFSTR("sourceState"), (__bridge const void *)@((int)stateID));
    return (CGEventSourceRef)d;
}
static CGEventRef test_keyboard_event_create(CGEventSourceRef source, CGKeyCode keycode, bool keyDown) {
    CFMutableDictionaryRef d = CFDictionaryCreateMutable(NULL, 0, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
    NSNumber *st = @(0);
    if (source != NULL) {
        NSNumber *found = (__bridge NSNumber *)CFDictionaryGetValue((CFDictionaryRef)source, CFSTR("sourceState"));
        if (found != nil) st = found;
    }
    CFDictionarySetValue(d, CFSTR("sourceState"), (__bridge const void *)st);
    CFDictionarySetValue(d, CFSTR("keycode"), (__bridge const void *)@(keycode));
    CFDictionarySetValue(d, CFSTR("keyDown"), (__bridge const void *)@(keyDown ? YES : NO));
    CFDictionarySetValue(d, CFSTR("flags"), (__bridge const void *)@((uint64_t)0));
    return (CGEventRef)d;
}
static void test_event_set_flags(CGEventRef event, CGEventFlags flags) {
    CFMutableDictionaryRef d = (CFMutableDictionaryRef)event;
    CFDictionarySetValue(d, CFSTR("flags"), (__bridge const void *)@((uint64_t)flags));
}
static void test_event_post(CGEventTapLocation tap, CGEventRef event) {
    if (gPostedEventCount >= 8) return;
    CFDictionaryRef d = (CFDictionaryRef)event;
    NSNumber *st = (__bridge NSNumber *)CFDictionaryGetValue(d, CFSTR("sourceState"));
    NSNumber *kc = (__bridge NSNumber *)CFDictionaryGetValue(d, CFSTR("keycode"));
    NSNumber *kd = (__bridge NSNumber *)CFDictionaryGetValue(d, CFSTR("keyDown"));
    NSNumber *fl = (__bridge NSNumber *)CFDictionaryGetValue(d, CFSTR("flags"));
    gPostedEvents[gPostedEventCount++] = (RecordedKeyEvent){
        .tap = tap,
        .sourceState = (CGEventSourceStateID)st.intValue,
        .keycode = (CGKeyCode)kc.unsignedShortValue,
        .flags = (CGEventFlags)fl.unsignedLongLongValue,
        .keyDown = kd.boolValue,
    };
}

static Boolean test_ax_trusted_with_options(CFDictionaryRef options) {
    gTestAXTrustedPromptCalls++;
    NSDictionary *dict = (__bridge NSDictionary *)options;
    gTestAXPromptSeen = [dict[(__bridge id)kAXTrustedCheckOptionPrompt] boolValue];
    return gTestAXTrusted ? true : false;
}

static AXUIElementRef test_ax_create_app(pid_t pid) {
    (void)pid;
    return (AXUIElementRef)CFStringCreateCopy(NULL, CFSTR("test-ax-app"));
}
static AXError test_ax_set_timeout(AXUIElementRef element, float timeout) {
    (void)element; (void)timeout;
    return kAXErrorSuccess;
}
static AXError test_ax_copy_attr(AXUIElementRef element, CFStringRef attr, CFTypeRef *value) {
    (void)element;
    if (CFStringCompare(attr, kAXFocusedUIElementAttribute, 0) == kCFCompareEqualTo) {
        gTestFocusQueryCount++;
        if (gTestFocusError != kAXErrorSuccess) {
            *value = NULL;
            return gTestFocusError;
        }
        CFStringRef chosen = (gTestFocusQueryCount == 1) ? gTestFocusOnCheck1 : gTestFocusOnCheck2;
        if (chosen == NULL) {
            *value = NULL;
            return kAXErrorNoValue;
        }
        *value = CFRetain(chosen);
        return kAXErrorSuccess;
    }
    if (CFStringCompare(attr, kAXSubroleAttribute, 0) == kCFCompareEqualTo) {
        if (gTestFocusIsSecure) {
            *value = CFRetain(kAXSecureTextFieldSubrole);
            return kAXErrorSuccess;
        }
        *value = NULL;
        return kAXErrorNoValue;
    }
    *value = NULL;
    return kAXErrorAttributeUnsupported;
}

/* Blood / UI / Fn / ASR contract stubs. */
uint32_t tf_dispatch(uint32_t state, uint32_t event) { (void)event; return state; }
NSArray<NSDictionary<NSString *, NSString *> *> *tf_microphone_options(void) { return @[]; }
static NSUInteger gTestPreloadCalls = 0;
int32_t tf_asr_transcribe_pcm(const char *m, const char *l, const char *c, const float *s, size_t n, uint8_t *o, size_t cap) {
    (void)m; (void)l; (void)c; (void)s; (void)n; (void)o; (void)cap;
    return 0;
}
int32_t tf_asr_preload(const char *model_path) {
    (void)model_path;
    gTestPreloadCalls++;
    return 0;
}
tf_asr_stream *tf_asr_stream_start(const char *m, const char *l, const char *c,
                                   TFAsrStreamUpdate u, int32_t *e) {
    (void)m; (void)l; (void)c; (void)u;
    if (e != NULL) *e = -3;
    return NULL;
}
int32_t tf_asr_stream_push(tf_asr_stream *s, const float *p, size_t n) {
    (void)s; (void)p; (void)n;
    return -1;
}
int32_t tf_asr_stream_finish(tf_asr_stream *s) { (void)s; return -1; }
void tf_asr_stream_free(tf_asr_stream *s) { (void)s; }
void tf_update_live_preview(NSString *committed, NSString *partial) {
    (void)committed; (void)partial;
}
NSString *tf_setting_language(void) { return @"en"; }
NSString *tf_model_canonical_language(NSString *code) { return code ?: @"en"; }
NSURL *tf_model_url_for_language(NSString *code) { (void)code; return nil; }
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
BOOL tf_setting_sound_effects(void) { return NO; }
BOOL tf_setting_cleanup_enabled(void) { return gTestCleanupEnabled; }
TFSoundStyle tf_setting_sound_style(void) { return TFSoundStyleClassicKeys; }
double tf_setting_sound_volume(void) { return 0.5; }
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
void tf_show_settings(void) { gTestShowSettingsCalls++; }
void tf_show_setup(void) {}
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
    (void)anchor; (void)level_provider;
    gTestOverlayCalls++;
    gTestLastOverlayStatus = status;
    gTestLastOverlayMode = mode;
    gTestLastOverlayDetail = detail ?: @"";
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
int tf_fn_tap_request_access(void) {
    gTestFnRequestCalls++;
    if (gTestFnRequestResult) {
        gTestFnAccessGranted = YES;
    }
    return gTestFnRequestResult ? 1 : 0;
}
int tf_fn_tap_set_enabled(int enabled) {
    gTestFnSetEnabledCalls++;
    gTestLastFnSetEnabled = enabled;
    gTestFnTapActive = (enabled && gTestFnAccessGranted);
    return gTestFnTapActive ? 1 : 0;
}
int tf_fn_tap_retry(void) {
    gTestFnRetryCalls++;
    gTestFnTapActive = (gTestDictationKey != TF_DICTATION_KEY_OFF && gTestFnAccessGranted);
    return gTestFnTapActive ? 1 : 0;
}
void tf_fn_tap_reset_gesture(void) {}
void tf_fn_tap_shutdown(void) {}

@implementation TFAudioCapture
@synthesize chunkHandler = _chunkHandler;
- (BOOL)startWithDeviceUID:(NSString *)u ended:(TFAudioEnded)e error:(NSError **)err {
    (void)u; (void)e; (void)err;
    return NO;
}
- (NSData *)stop { return [NSData data]; }
- (void)cancel {}
- (float)currentLevel { return 0.0f; }
@end

static int gTestRegisterHotKeyCalls = 0;
static int gTestUnregisterHotKeyCalls = 0;
static UInt32 gTestLastHotKeyCode = 0;
static UInt32 gTestLastHotKeyMods = 0;
static UInt32 gTestLastHotKeyID = 0;
static OSStatus gTestRegisterHotKeyStatus = noErr;
static int32_t gTestFailRegisterKeycode = -1;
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
    if (gTestRegisterHotKeyStatus != noErr &&
        (gTestFailRegisterKeycode < 0 || (int32_t)keycode == gTestFailRegisterKeycode)) {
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

#define InstallEventHandler test_install_event_handler
#define RemoveEventHandler test_remove_event_handler
#define RegisterEventHotKey test_register_event_hotkey
#define UnregisterEventHotKey test_unregister_event_hotkey

#define NSPasteboard TestPasteboard
#define NSWorkspace TestWorkspace
#define CGPreflightPostEventAccess() test_preflight_post_event_access()
#define CGRequestPostEventAccess() test_request_post_event_access()
#define IsSecureEventInputEnabled() test_is_secure_event_input_enabled()
#define AXIsProcessTrusted() (gTestAXTrusted)
#define AXIsProcessTrustedWithOptions(opts) test_ax_trusted_with_options(opts)
#define AXUIElementCreateApplication(pid) test_ax_create_app(pid)
#define AXUIElementSetMessagingTimeout(el, t) test_ax_set_timeout(el, t)
#define AXUIElementCopyAttributeValue(el, attr, val) test_ax_copy_attr(el, attr, val)
#define AXUIElementGetTypeID() CFStringGetTypeID()
#define CGEventSourceCreate(s) test_event_source_create(s)
#define CGEventCreateKeyboardEvent(src, kc, down) test_keyboard_event_create(src, kc, down)
#define CGEventSetFlags(ev, fl) test_event_set_flags(ev, fl)
#define CGEventPost(tap, ev) test_event_post(tap, ev)
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wnullability-completeness"
#import "../native/macos.m"
#pragma clang diagnostic pop
#undef CGEventPost
#undef CGEventSetFlags
#undef CGEventCreateKeyboardEvent
#undef CGEventSourceCreate
#undef AXUIElementGetTypeID
#undef AXUIElementCopyAttributeValue
#undef AXUIElementSetMessagingTimeout
#undef AXUIElementCreateApplication
#undef AXIsProcessTrustedWithOptions
#undef AXIsProcessTrusted
#undef IsSecureEventInputEnabled
#undef CGRequestPostEventAccess
#undef CGPreflightPostEventAccess
#undef NSWorkspace
#undef NSPasteboard
#undef UnregisterEventHotKey
#undef RegisterEventHotKey
#undef RemoveEventHandler
#undef InstallEventHandler
#import "../native/cleanup.m"

static void check(BOOL condition, const char *message) {
    if (!condition) {
        fprintf(stderr, "FAIL: %s\n", message);
        exit(EXIT_FAILURE);
    }
}

static TestRunningApp *make_app(pid_t pid, NSString *name) {
    TestRunningApp *app = [TestRunningApp new];
    app.processIdentifier = pid;
    app.localizedName = name;
    app.terminated = NO;
    return app;
}

static void reset_env(void) {
    gTestPostEventAccess = NO;
    gTestPostEventRequestResult = NO;
    gTestPostEventRequestCalls = 0;
    gTestPostEventPreflightCalls = 0;
    gTestFailPostEventOnPreflightCall = 0;

    gTestAXTrusted = NO;
    gTestAXPromptSeen = NO;
    gTestAXTrustedPromptCalls = 0;
    gTestSecureEventInput = NO;

    gTestAutoPastePref = YES;
    gTestCleanupEnabled = YES;
    gTestDictationKey = TF_DICTATION_KEY_RIGHT_OPTION;
    gTestDoubleTapEnabled = YES;
    gTestShortcutFamily = TFShortcutKeyFamilyOption;
    gTestShortcutSide = TFShortcutSideRight;
    gTestShortcutMode = TFShortcutModeHoldOrDoubleTap;
    gTestToggleShortcut = tf_toggle_shortcut_none();
    gTestTapTriggerKey = TF_DICTATION_KEY_RIGHT_OPTION;
    gTestTapDoubleTapEnabled = YES;
    gTestFnAccessGranted = NO;
    gTestFnTapActive = NO;
    gTestFnRequestResult = NO;
    gTestFnRequestCalls = 0;
    gTestFnSetEnabledCalls = 0;
    gTestFnRetryCalls = 0;
    gTestLastFnSetEnabled = -1;
    gTestRegisterHotKeyCalls = 0;
    gTestUnregisterHotKeyCalls = 0;
    gTestLastHotKeyCode = 0;
    gTestLastHotKeyMods = 0;
    gTestLastHotKeyID = 0;
    gTestRegisterHotKeyStatus = noErr;
    gTestFailRegisterKeycode = -1;
    gTestToggleHotKeyActive = NO;
    gTestCancelHotKeyActive = NO;
    tf_unregister_all_hotkeys();
    gHotKeyErrorDetail = nil;
    gHotKeyRegistered = NO;
    gToggleShortcut = tf_toggle_shortcut_none();
    gTestOpenedURL = nil;
    gTestOpenedURLCalls = 0;
    gTestShowSettingsCalls = 0;
    gTestOverlayCalls = 0;
    gTestLastOverlayStatus = TF_READY;
    gTestLastOverlayMode = TF_OVERLAY_SUPPRESSED;
    gTestLastOverlayDetail = nil;
    gTestPreloadCalls = 0;

    gTestFocusOnCheck1 = CFSTR("ax-field-1");
    gTestFocusOnCheck2 = CFSTR("ax-field-1");
    gTestFocusQueryCount = 0;
    gTestFocusIsSecure = NO;
    gTestFocusError = kAXErrorSuccess;
    gPostedEventCount = 0;

    gTestPasteboard = [TestPasteboard new];
    gTestPasteboard.items = [NSMutableArray array];
    gTestPasteboard.changeCount = 10;
    if (@available(macOS 15.4, *)) {
        gTestPasteboard.accessBehavior = NSPasteboardAccessBehaviorAlwaysAllow;
    }

    gTestHistoryKeepRecordings = NO;
    gTestHistoryRetentionDays = 7;
    gTestHistoryApplyRetentionCalls = 0;
    gTestHistorySaves = [NSMutableArray array];
    gTestFrontApp = make_app(99999, @"TextEdit");
    gReadyDelivery = nil;
    gLastTranscript = nil;
    gLastOutcomeDetail = nil;
    gLastDeliveryCopyFallback = NO;
    gStatus = TF_DONE;
    gStatusItem = [[NSStatusBar systemStatusBar] statusItemWithLength:NSVariableStatusItemLength];
    tf_cancel_pending_paste_restore();
}

static void seed_delivery(TestRunningApp *target, CFStringRef startFocus, NSString *text) {
    TFCaptureContext *ctx = [[TFCaptureContext alloc] init];
    ctx.targetApp = (NSRunningApplication *)target;
    ctx.focusedAXElement = (startFocus != NULL) ? (__bridge id)startFocus : nil;
    ctx.language = @"en";
    ctx.pendingTranscript = text;
    gReadyDelivery = ctx;
}

static void assert_session_cmd_v_posted(const char *label) {
    check(gPostedEventCount == 2, label);
    check(gPostedEvents[0].tap == kCGSessionEventTap &&
          gPostedEvents[0].sourceState == kCGEventSourceStatePrivate &&
          gPostedEvents[0].keycode == kVK_ANSI_V &&
          gPostedEvents[0].flags == kCGEventFlagMaskCommand &&
          gPostedEvents[0].keyDown == YES, label);
    check(gPostedEvents[1].tap == kCGSessionEventTap &&
          gPostedEvents[1].sourceState == kCGEventSourceStatePrivate &&
          gPostedEvents[1].keycode == kVK_ANSI_V &&
          gPostedEvents[1].flags == kCGEventFlagMaskCommand &&
          gPostedEvents[1].keyDown == NO, label);
}

static void test_permission_readiness_and_prompts(void) {
    /* Both denied -> not ready, prompt requests post-event access and opens Accessibility. */
    reset_env();
    gTestPostEventAccess = NO;
    gTestAXTrusted = NO;
    check(tf_auto_paste_access_ready() == NO,
          "tf_auto_paste_access_ready must be NO when post-event access is denied.");
    tf_prompt_accessibility();
    check(gTestPostEventRequestCalls == 1,
          "tf_prompt_accessibility must call CGRequestPostEventAccess when denied.");
    check(gTestAXTrustedPromptCalls == 0,
          "tf_prompt_accessibility must stop before AX prompt when post-event request is denied.");
    check(gTestOpenedURLCalls == 1 && [gTestOpenedURL containsString:@"Privacy_Accessibility"],
          "tf_prompt_accessibility must open Privacy_Accessibility when post-event access is denied.");

    /* Mismatch: AX trusted YES, post-event access NO -> still NOT ready, guides re-add. */
    reset_env();
    gTestPostEventAccess = NO;
    gTestAXTrusted = YES;
    gTestPostEventRequestResult = NO;
    check(tf_auto_paste_access_ready() == NO,
          "tf_auto_paste_access_ready must reflect post-event access even when AXIsProcessTrusted is YES.");
    tf_prompt_accessibility();
    check(gTestPostEventRequestCalls == 1,
          "Mismatch case must request post-event access.");
    check(gTestOpenedURLCalls == 1 && [gTestOpenedURL containsString:@"Privacy_Accessibility"],
          "Mismatch case must open Privacy_Accessibility.");
    check([gLastOutcomeDetail containsString:@"re-add"],
          "Mismatch prompt message must tell user to remove and re-add TinyFlow.");

    /* Post-event granted, AX read denied -> ready is YES, requests AX trust for focus checks without opening Settings. */
    reset_env();
    gTestPostEventAccess = YES;
    gTestAXTrusted = NO;
    check(tf_auto_paste_access_ready() == YES,
          "tf_auto_paste_access_ready must be YES when CGPreflightPostEventAccess is YES.");
    tf_prompt_accessibility();
    check(gTestPostEventRequestCalls == 0,
          "Must not call CGRequestPostEventAccess when already granted.");
    check(gTestAXTrustedPromptCalls == 1 && gTestAXPromptSeen == YES,
          "Must prompt AX trust for focus checks when post-event is granted but AX is not.");
    check(gTestOpenedURLCalls == 0,
          "Must not open System Settings when post-event access is already granted.");

    /* Both granted -> ready YES, no prompts, no Settings. */
    reset_env();
    gTestPostEventAccess = YES;
    gTestAXTrusted = YES;
    check(tf_auto_paste_access_ready() == YES, "tf_auto_paste_access_ready must be YES when both granted.");
    tf_prompt_accessibility();
    check(gTestPostEventRequestCalls == 0 && gTestAXTrustedPromptCalls == 0 && gTestOpenedURLCalls == 0,
          "Must not prompt or open Settings when both post-event and AX are granted.");
}

static void test_same_focus_authorized_paste_and_restore(void) {
    TestRunningApp *textEdit = make_app(99999, @"TextEdit");

    /* Full authorization: posts Cmd+V via kCGSessionEventTap with private source state, then restores clipboard. */
    reset_env();
    gTestPostEventAccess = YES;
    gTestAXTrusted = YES;
    gTestAutoPastePref = YES;
    [gTestPasteboard setString:@"PRIOR" forType:NSPasteboardTypeString];
    gTestFrontApp = textEdit;
    seed_delivery(textEdit, CFSTR("ax-field-1"), @"Hello world");

    tf_deliver_transcript();
    assert_session_cmd_v_posted("Authorized same-focus delivery must post Cmd+V to kCGSessionEventTap with private source.");
    check([[gTestPasteboard stringForType:NSPasteboardTypeString] isEqualToString:@"Hello world"],
          "Transcript must be written to pasteboard before posting Cmd+V.");
    check(gTestLastOverlayMode == TF_OVERLAY_FN_BUBBLE && gTestLastOverlayStatus == TF_DONE &&
          ![gTestLastOverlayDetail hasPrefix:@"Copied — press ⌘V"],
          "Successful auto-paste TF_DONE must use the compact done bubble, not the Copied fallback overlay.");
    check(!gLastDeliveryCopyFallback,
          "Successful auto-paste must not mark delivery as copy fallback.");

    [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:kPasteRestoreDelay + 0.12]];
    check([[gTestPasteboard stringForType:NSPasteboardTypeString] isEqualToString:@"PRIOR"],
          "Prior clipboard must be restored after auto-paste when unchanged.");

    /* Post-event granted WITHOUT AX read access still posts Cmd+V when same target app is frontmost. */
    reset_env();
    gTestPostEventAccess = YES;
    gTestAXTrusted = NO;
    gTestAutoPastePref = YES;
    gTestFrontApp = textEdit;
    seed_delivery(textEdit, NULL, @"post only");
    tf_deliver_transcript();
    assert_session_cmd_v_posted("Post-event grant without AX read must still post Cmd+V to matching frontmost app.");

    /* External clipboard change before restore timer fires preserves newer clipboard. */
    reset_env();
    gTestPostEventAccess = YES;
    gTestAXTrusted = YES;
    gTestAutoPastePref = YES;
    [gTestPasteboard setString:@"PRIOR" forType:NSPasteboardTypeString];
    seed_delivery(textEdit, CFSTR("ax-field-1"), @"second");
    tf_deliver_transcript();
    assert_session_cmd_v_posted("Second authorized delivery must post Cmd+V.");
    [gTestPasteboard clearContents];
    [gTestPasteboard setString:@"USER_NEW" forType:NSPasteboardTypeString];
    [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:kPasteRestoreDelay + 0.12]];
    check([[gTestPasteboard stringForType:NSPasteboardTypeString] isEqualToString:@"USER_NEW"],
          "Newer user clipboard content must not be overwritten by delayed restore.");

    /* macOS 15.4+ non-AlwaysAllow pasteboard skips snapshot/restore and keeps transcript on clipboard. */
    if (@available(macOS 15.4, *)) {
        reset_env();
        gTestPostEventAccess = YES;
        gTestAXTrusted = YES;
        gTestAutoPastePref = YES;
        gTestPasteboard.accessBehavior = NSPasteboardAccessBehaviorAsk;
        seed_delivery(textEdit, CFSTR("ax-field-1"), @"Kept on clipboard");
        tf_deliver_transcript();
        assert_session_cmd_v_posted("Prompt-safe pasteboard mode must still post Cmd+V when authorized.");
        check([gLastOutcomeDetail containsString:@"clipboard"],
              "Outcome should report clipboard retention when restore is skipped.");
        [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:kPasteRestoreDelay + 0.12]];
        check([[gTestPasteboard stringForType:NSPasteboardTypeString] isEqualToString:@"Kept on clipboard"],
              "Transcript stays on clipboard when snapshot/restore is skipped.");
    }
}

static void test_paste_denied_and_focus_fallbacks(void) {
    TestRunningApp *textEdit = make_app(99999, @"TextEdit");
    TestRunningApp *otherApp = make_app(88888, @"Safari");
    TestRunningApp *selfApp = make_app([[NSProcessInfo processInfo] processIdentifier], @"TinyFlow");

    /* 1. Post-event denied + AX denied -> copies to clipboard, no Cmd+V, mentions Accessibility. */
    reset_env();
    gTestPostEventAccess = NO;
    gTestAXTrusted = NO;
    gTestAutoPastePref = YES;
    gTestFrontApp = textEdit;
    seed_delivery(textEdit, CFSTR("ax-field-1"), @"Needs access");
    tf_deliver_transcript();
    check(gPostedEventCount == 0, "Denied post-event access must not post Cmd+V.");
    check([[gTestPasteboard stringForType:NSPasteboardTypeString] isEqualToString:@"Needs access"],
          "Denied post-event access must copy transcript to clipboard.");
    check([gLastOutcomeDetail containsString:@"Accessibility"],
          "Denied post-event outcome must mention Accessibility.");
    check([gLastOutcomeDetail hasPrefix:@"Copied — press ⌘V"],
          "Denied post-event outcome must lead with Copied — press ⌘V.");
    check(gTestLastOverlayMode == TF_OVERLAY_STANDARD && gTestLastOverlayStatus == TF_DONE &&
          [gTestLastOverlayDetail hasPrefix:@"Copied — press ⌘V"],
          "Copy-fallback delivery must surface the standard TF_DONE Copied overlay.");

    /* 2. Mismatch: AX trusted YES, post-event denied -> no Cmd+V, mentions re-add. */
    reset_env();
    gTestPostEventAccess = NO;
    gTestAXTrusted = YES;
    gTestAutoPastePref = YES;
    gTestFrontApp = textEdit;
    seed_delivery(textEdit, CFSTR("ax-field-1"), @"Mismatch");
    tf_deliver_transcript();
    check(gPostedEventCount == 0, "Post-event mismatch must not post Cmd+V.");
    check([[gTestPasteboard stringForType:NSPasteboardTypeString] isEqualToString:@"Mismatch"],
          "Post-event mismatch must copy transcript to clipboard.");
    check([gLastOutcomeDetail containsString:@"re-add"] &&
          [gLastOutcomeDetail hasPrefix:@"Copied — press ⌘V"],
          "Post-event mismatch outcome must lead with Copied — press ⌘V and instruct remove and re-add.");

    /* 3. Pref explicitly OFF with both permissions granted -> copies to clipboard, no Cmd+V. */
    reset_env();
    gTestPostEventAccess = YES;
    gTestAXTrusted = YES;
    gTestAutoPastePref = NO;
    gTestFrontApp = textEdit;
    seed_delivery(textEdit, CFSTR("ax-field-1"), @"Pref off");
    tf_deliver_transcript();
    check(gPostedEventCount == 0, "Auto-paste OFF must not post Cmd+V.");
    check([[gTestPasteboard stringForType:NSPasteboardTypeString] isEqualToString:@"Pref off"],
          "Auto-paste OFF must copy transcript to clipboard.");
    check([gLastOutcomeDetail isEqualToString:@"Copied — press ⌘V (auto-paste is off)."],
          "Auto-paste OFF outcome must lead with Copied — press ⌘V and explain auto-paste is off.");

    /* 4. Self app frontmost -> copies to clipboard, no Cmd+V. */
    reset_env();
    gTestPostEventAccess = YES;
    gTestAXTrusted = YES;
    gTestAutoPastePref = YES;
    gTestFrontApp = selfApp;
    seed_delivery(textEdit, CFSTR("ax-field-1"), @"Self active");
    tf_deliver_transcript();
    check(gPostedEventCount == 0, "Self frontmost must not post Cmd+V.");
    check([[gTestPasteboard stringForType:NSPasteboardTypeString] isEqualToString:@"Self active"],
          "Self frontmost must copy transcript to clipboard.");
    check([gLastOutcomeDetail hasPrefix:@"Copied — press ⌘V"],
          "Self frontmost outcome must lead with Copied — press ⌘V.");

    /* 5. Active app changed -> copies to clipboard, no Cmd+V. */
    reset_env();
    gTestPostEventAccess = YES;
    gTestAXTrusted = YES;
    gTestAutoPastePref = YES;
    gTestFrontApp = otherApp;
    seed_delivery(textEdit, CFSTR("ax-field-1"), @"App switched");
    tf_deliver_transcript();
    check(gPostedEventCount == 0, "App change must not post Cmd+V.");
    check([[gTestPasteboard stringForType:NSPasteboardTypeString] isEqualToString:@"App switched"],
          "App change must copy transcript to clipboard.");

    /* 6. IsSecureEventInputEnabled() -> copies to clipboard, no Cmd+V. */
    reset_env();
    gTestPostEventAccess = YES;
    gTestAXTrusted = YES;
    gTestAutoPastePref = YES;
    gTestSecureEventInput = YES;
    gTestFrontApp = textEdit;
    seed_delivery(textEdit, CFSTR("ax-field-1"), @"Secure input");
    tf_deliver_transcript();
    check(gPostedEventCount == 0, "Secure event input must not post Cmd+V.");
    check([[gTestPasteboard stringForType:NSPasteboardTypeString] isEqualToString:@"Secure input"],
          "Secure event input must copy transcript to clipboard.");
    check([gLastOutcomeDetail hasPrefix:@"Copied — press ⌘V"] &&
          [gLastOutcomeDetail containsString:@"secure input"],
          "Secure event input outcome must lead with Copied — press ⌘V and explain secure input.");

    /* 7. Secure text field -> copies to clipboard, no Cmd+V. */
    reset_env();
    gTestPostEventAccess = YES;
    gTestAXTrusted = YES;
    gTestAutoPastePref = YES;
    gTestFrontApp = textEdit;
    gTestFocusIsSecure = YES;
    seed_delivery(textEdit, CFSTR("ax-field-1"), @"Secret field");
    tf_deliver_transcript();
    check(gPostedEventCount == 0, "Secure text field must not post Cmd+V.");
    check([[gTestPasteboard stringForType:NSPasteboardTypeString] isEqualToString:@"Secret field"],
          "Secure text field must copy transcript to clipboard.");

    /* 8. Focused field changed -> copies to clipboard, no Cmd+V. */
    reset_env();
    gTestPostEventAccess = YES;
    gTestAXTrusted = YES;
    gTestAutoPastePref = YES;
    gTestFrontApp = textEdit;
    gTestFocusOnCheck1 = CFSTR("ax-field-2");
    gTestFocusOnCheck2 = CFSTR("ax-field-2");
    seed_delivery(textEdit, CFSTR("ax-field-1"), @"Field switched");
    tf_deliver_transcript();
    check(gPostedEventCount == 0, "Focused field change must not post Cmd+V.");
    check([[gTestPasteboard stringForType:NSPasteboardTypeString] isEqualToString:@"Field switched"],
          "Focused field change must copy transcript to clipboard.");

    /* 9. Focus changes right between check 1 and post -> cancels paste, keeps non-transient clipboard. */
    reset_env();
    gTestPostEventAccess = YES;
    gTestAXTrusted = YES;
    gTestAutoPastePref = YES;
    gTestFrontApp = textEdit;
    gTestFocusOnCheck1 = CFSTR("ax-field-1");
    gTestFocusOnCheck2 = CFSTR("ax-field-moved");
    seed_delivery(textEdit, CFSTR("ax-field-1"), @"Raced focus");
    tf_deliver_transcript();
    check(gPostedEventCount == 0, "Focus race before post must not post Cmd+V.");
    check([[gTestPasteboard stringForType:NSPasteboardTypeString] isEqualToString:@"Raced focus"],
          "Focus race before post must leave transcript on clipboard.");
    check([gLastOutcomeDetail hasPrefix:@"Copied — press ⌘V"],
          "Focus race fallback outcome must lead with Copied — press ⌘V.");
    check(gTestLastOverlayMode == TF_OVERLAY_STANDARD && gTestLastOverlayStatus == TF_DONE,
          "Focus race copy fallback must surface the standard Copied overlay.");
    check([gTestPasteboard.items.firstObject dataForType:kTFTransientPasteboardType] == nil,
          "Fallback clipboard write after focus race must not remain transient.");

    /* 10. Post-event access revoked right before CGEventPost -> cancels paste, keeps non-transient clipboard. */
    reset_env();
    gTestPostEventAccess = YES;
    gTestAXTrusted = YES;
    gTestAutoPastePref = YES;
    gTestFrontApp = textEdit;
    gTestFailPostEventOnPreflightCall = 3;
    seed_delivery(textEdit, CFSTR("ax-field-1"), @"Revoked midflight");
    tf_deliver_transcript();
    check(gPostedEventCount == 0, "Revoked post-event access right before post must not call CGEventPost.");
    check([[gTestPasteboard stringForType:NSPasteboardTypeString] isEqualToString:@"Revoked midflight"],
          "Revoked post-event access must keep transcript on clipboard.");
    check([gLastOutcomeDetail isEqualToString:@"Copied — press ⌘V (could not post paste event)."],
          "Failed paste event outcome must lead with Copied — press ⌘V and explain the post failure.");
    check([gTestPasteboard.items.firstObject dataForType:kTFTransientPasteboardType] == nil,
          "Fallback clipboard write after revoked access must not remain transient.");
}

static void test_copy_last_and_restore_on_quit(void) {
    TestRunningApp *textEdit = make_app(99999, @"TextEdit");
    TFAppDelegate *delegate = [TFAppDelegate new];
    NSNotification *terminateNote = [NSNotification notificationWithName:NSApplicationWillTerminateNotification object:nil];

    /* Copy Last copies cached transcript, reports Copied — press ⌘V., and cancels pending restore. */
    reset_env();
    gTestPostEventAccess = YES;
    gTestAXTrusted = YES;
    gTestAutoPastePref = YES;
    [gTestPasteboard setString:@"PRIOR" forType:NSPasteboardTypeString];
    gTestFrontApp = textEdit;
    seed_delivery(textEdit, CFSTR("ax-field-1"), @"Last transcript");
    tf_deliver_transcript();
    assert_session_cmd_v_posted("Setup delivery for Copy Last must post Cmd+V.");
    check(gPendingRestoreActive, "Auto-paste must schedule a pending clipboard restore.");
    check(tf_has_last_transcript(), "Delivered transcript must be available for Copy Last.");
    [delegate copyLastTranscript:nil];
    check([[gTestPasteboard stringForType:NSPasteboardTypeString] isEqualToString:@"Last transcript"],
          "Copy Last must write the last transcript to the clipboard.");
    check([gLastOutcomeDetail isEqualToString:@"Copied — press ⌘V."],
          "Copy Last outcome must report Copied — press ⌘V.");
    check(!gPendingRestoreActive && gPendingRestoreItems == nil,
          "Copy Last must cancel any pending auto-paste clipboard restore.");
    [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:kPasteRestoreDelay + 0.12]];
    check([[gTestPasteboard stringForType:NSPasteboardTypeString] isEqualToString:@"Last transcript"],
          "Delayed auto-paste restore must not overwrite Copy Last content.");

    /* Copy Last with no transcript does nothing and leaves clipboard intact. */
    reset_env();
    [gTestPasteboard setString:@"KEEP" forType:NSPasteboardTypeString];
    gLastTranscript = nil;
    check(!tf_has_last_transcript(), "Copy Last availability must be false without a cached transcript.");
    [delegate copyLastTranscript:nil];
    check([[gTestPasteboard stringForType:NSPasteboardTypeString] isEqualToString:@"KEEP"],
          "Copy Last without a transcript must not change the clipboard.");

    /* Quit restores previous clipboard when TinyFlow still owns the pasteboard. */
    reset_env();
    gTestPostEventAccess = YES;
    gTestAXTrusted = YES;
    gTestAutoPastePref = YES;
    [gTestPasteboard setString:@"PRIOR" forType:NSPasteboardTypeString];
    gTestFrontApp = textEdit;
    seed_delivery(textEdit, CFSTR("ax-field-1"), @"Quit restore");
    tf_deliver_transcript();
    check(gPendingRestoreActive && [[gTestPasteboard stringForType:NSPasteboardTypeString] isEqualToString:@"Quit restore"],
          "Setup for quit restore must have pending TinyFlow-owned clipboard.");
    [delegate applicationWillTerminate:terminateNote];
    check([[gTestPasteboard stringForType:NSPasteboardTypeString] isEqualToString:@"PRIOR"],
          "Quit must restore the previous clipboard when TinyFlow still owns it.");
    check(!gPendingRestoreActive && gPendingRestoreItems == nil && gPendingRestoreComplete,
          "Quit restore must clear pending restore state.");
    NSInteger countAfterQuit = gTestPasteboard.changeCount;
    [delegate applicationWillTerminate:terminateNote];
    check(gTestPasteboard.changeCount == countAfterQuit &&
          [[gTestPasteboard stringForType:NSPasteboardTypeString] isEqualToString:@"PRIOR"],
          "Quit restore cleanup must be idempotent.");
    [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:kPasteRestoreDelay + 0.12]];
    check([[gTestPasteboard stringForType:NSPasteboardTypeString] isEqualToString:@"PRIOR"],
          "Cancelled delayed restore must not run after quit cleanup.");

    /* Quit preserves a newer clipboard changed by another app after TinyFlow wrote the transcript. */
    reset_env();
    gTestPostEventAccess = YES;
    gTestAXTrusted = YES;
    gTestAutoPastePref = YES;
    [gTestPasteboard setString:@"PRIOR" forType:NSPasteboardTypeString];
    gTestFrontApp = textEdit;
    seed_delivery(textEdit, CFSTR("ax-field-1"), @"newer clipboard");
    tf_deliver_transcript();
    check(gPendingRestoreActive, "Setup for newer clipboard must schedule pending restore.");
    [gTestPasteboard clearContents];
    [gTestPasteboard setString:@"USER_NEW" forType:NSPasteboardTypeString];
    [delegate applicationWillTerminate:terminateNote];
    check([[gTestPasteboard stringForType:NSPasteboardTypeString] isEqualToString:@"USER_NEW"],
          "Quit must not overwrite a clipboard changed by another app.");
    check(!gPendingRestoreActive && gPendingRestoreItems == nil,
          "Quit must clear pending restore even when newer clipboard is preserved.");

    /* Quit handles an empty saved clipboard by restoring it to empty. */
    reset_env();
    gTestPostEventAccess = YES;
    gTestAXTrusted = YES;
    gTestAutoPastePref = YES;
    gTestFrontApp = textEdit;
    seed_delivery(textEdit, CFSTR("ax-field-1"), @"empty prior");
    tf_deliver_transcript();
    check(gPendingRestoreActive && gPendingRestoreItems.count == 0,
          "Setup for empty clipboard restore must snapshot zero items.");
    [delegate applicationWillTerminate:terminateNote];
    check([gTestPasteboard stringForType:NSPasteboardTypeString] == nil &&
          gTestPasteboard.items.count == 0,
          "Quit must restore an empty saved clipboard.");
    check(!gPendingRestoreActive && gPendingRestoreItems == nil,
          "Quit must clear pending state after empty clipboard restore.");
}

static void test_fn_fallback_and_explicit_request(void) {
    /* Denied Input Monitoring: never prompts on preference sync; default Right Option configured. */
    reset_env();
    gTestDictationKey = TF_DICTATION_KEY_RIGHT_OPTION;
    gTestDoubleTapEnabled = YES;
    gTestShortcutFamily = TFShortcutKeyFamilyOption;
    gTestShortcutSide = TFShortcutSideRight;
    gTestShortcutMode = TFShortcutModeHoldOrDoubleTap;
    gTestToggleShortcut = tf_toggle_shortcut_none();
    gTestFnAccessGranted = NO;
    gTestFnTapActive = NO;

    check(tf_fn_access_ready() == NO, "Modifier readiness must be NO when tap is inactive.");
    tf_sync_toggle_hotkey_from_pref();
    check(gTestRegisterHotKeyCalls == 0 && !gHotKeyRegistered,
          "No Carbon toggle shortcut may be registered by default.");
    tf_input_preferences_changed();
    check(gTestFnSetEnabledCalls == 1 && gTestLastFnSetEnabled == 1,
          "Preference sync should attempt quiet tap setup when a dictation key is enabled.");
    check(gTestShortcutFamily == TFShortcutKeyFamilyOption &&
          gTestShortcutSide == TFShortcutSideRight &&
          gTestShortcutMode == TFShortcutModeHoldOrDoubleTap,
          "Preference sync should configure Option + Right + Hold or double-tap.");
    check(gTestFnRequestCalls == 0,
          "Preference sync must never call tf_fn_tap_request_access implicitly.");
    check([tf_shortcut_hint() isEqualToString:@""],
          "No active shortcut hint when Input Monitoring is missing and no toggle combo is configured.");
    NSString *idleDetail = tf_status_detail(TF_READY);
    check([idleDetail containsString:@"Input Monitoring"] && [idleDetail containsString:@"Right Option"] &&
          [idleDetail containsString:@"menu"],
          "Idle status must explain missing Input Monitoring for Right Option and offer the menu.");

    /* Explicit Input Monitoring request denied opens Privacy_ListenEvent. */
    gTestFnRequestResult = NO;
    tf_request_fn_access();
    check(gTestFnRequestCalls == 1, "Explicit tf_request_fn_access must request access.");
    check(gTestOpenedURLCalls == 1 && [gTestOpenedURL containsString:@"Privacy_ListenEvent"],
          "Denied access request must open Privacy_ListenEvent.");

    /* Explicit request granted activates tap quietly without opening System Settings. */
    reset_env();
    gTestFnAccessGranted = NO;
    gTestFnRequestResult = YES;
    tf_request_fn_access();
    check(gTestFnRequestCalls == 1, "Explicit request must invoke tf_fn_tap_request_access when not yet granted.");
    check(tf_fn_access_ready() == YES, "Readiness must turn YES once granted and tap active.");
    check(gTestOpenedURLCalls == 0, "Granted access must not open System Settings.");
    check([tf_shortcut_hint() containsString:@"Right Option"] &&
          [tf_shortcut_hint() containsString:@"double-tap"],
          "Shortcut hint should advertise Right Option hold and double-tap once tap is active.");

    /* Preflight granted but live tap stays inactive -> retries quietly via tf_fn_tap_retry without re-prompting. */
    reset_env();
    gTestFnAccessGranted = YES;
    gTestFnTapActive = NO;
    gTestFnRequestCalls = 0;
    tf_request_fn_access();
    check(gTestFnRequestCalls == 0,
          "Must not call tf_fn_tap_request_access when listen preflight is already granted.");
    check(gTestFnRetryCalls == 1,
          "Must retry quiet tap setup via tf_fn_tap_retry when listen preflight is granted but tap is inactive.");
    check(gTestOpenedURLCalls == 0,
          "Must not open System Settings when listen preflight is already granted.");

    /* Custom key and Off reconfigure the tap live. */
    reset_env();
    gTestDictationKey = TF_DICTATION_KEY_LEFT_OPTION;
    gTestDoubleTapEnabled = NO;
    gTestShortcutFamily = TFShortcutKeyFamilyOption;
    gTestShortcutSide = TFShortcutSideLeft;
    gTestShortcutMode = TFShortcutModeHold;
    gTestFnAccessGranted = YES;
    tf_input_preferences_changed();
    check(gTestShortcutFamily == TFShortcutKeyFamilyOption &&
          gTestShortcutSide == TFShortcutSideLeft &&
          gTestShortcutMode == TFShortcutModeHold,
          "Custom shortcut family, side, and mode must be pushed to the tap.");
    check(tf_fn_access_ready() == YES, "Custom key tap becomes active when access is granted.");
    check([tf_shortcut_hint() containsString:@"Hold Left Option"] &&
          ![tf_shortcut_hint() containsString:@"double-tap"],
          "Hint must reflect custom key and Hold mode.");

    /* Double-tap Either Command hint and live tap config. */
    gTestDictationKey = TF_DICTATION_KEY_RIGHT_COMMAND;
    gTestDoubleTapEnabled = YES;
    gTestShortcutFamily = TFShortcutKeyFamilyCommand;
    gTestShortcutSide = TFShortcutSideEither;
    gTestShortcutMode = TFShortcutModeDoubleTap;
    tf_input_preferences_changed();
    check(gTestShortcutFamily == TFShortcutKeyFamilyCommand &&
          gTestShortcutSide == TFShortcutSideEither &&
          gTestShortcutMode == TFShortcutModeDoubleTap,
          "Either Command Double-tap config must be pushed live to the tap.");
    check([tf_shortcut_hint() isEqualToString:@"Double-tap Either Command"],
          "Hint must describe Double-tap Either Command accurately.");
    check([tf_status_detail(TF_RECORDING) containsString:@"Double-tap Either Command"],
          "Recording status must describe double-tap stop for Either Command.");

    gTestDictationKey = TF_DICTATION_KEY_OFF;
    gTestShortcutFamily = TFShortcutKeyFamilyOff;
    gTestShortcutSide = TFShortcutSideEither;
    gTestShortcutMode = TFShortcutModeHoldOrDoubleTap;
    tf_input_preferences_changed();
    check(gTestLastFnSetEnabled == 0 && tf_fn_tap_status() == TF_FN_TAP_DISABLED &&
          tf_fn_access_ready() == NO,
          "Off must disable the modifier tap and its Input Monitoring requirement.");
    check([tf_shortcut_hint() isEqualToString:@""], "Off with no combo produces no shortcut hint.");
    check([tf_status_detail(TF_READY) containsString:@"No shortcut is set"],
          "Off with no combo must show a clear no-shortcut hint.");

    /* Hold-only, Double-tap-only, Fn, and Either hints reflect family/side/mode. */
    reset_env();
    gTestFnAccessGranted = YES;
    gTestFnTapActive = YES;
    gTestShortcutFamily = TFShortcutKeyFamilyControl;
    gTestShortcutSide = TFShortcutSideLeft;
    gTestShortcutMode = TFShortcutModeHold;
    tf_input_preferences_changed();
    check([tf_shortcut_hint() isEqualToString:@"Hold Left Control"],
          "Hold mode hint must not mention double-tap.");
    check([tf_status_detail(TF_RECORDING) containsString:@"Esc"] &&
          ![tf_status_detail(TF_RECORDING) containsString:@"Double-tap"],
          "Hold-mode recording status must not mention double-tap.");
    gTestShortcutFamily = TFShortcutKeyFamilyShift;
    gTestShortcutSide = TFShortcutSideEither;
    gTestShortcutMode = TFShortcutModeDoubleTap;
    tf_input_preferences_changed();
    check([tf_shortcut_hint() isEqualToString:@"Double-tap Either Shift"],
          "Double-tap mode hint must describe Either Shift.");
    gTestShortcutFamily = TFShortcutKeyFamilyFn;
    gTestShortcutSide = TFShortcutSideEither;
    gTestShortcutMode = TFShortcutModeHoldOrDoubleTap;
    tf_input_preferences_changed();
    check([tf_shortcut_hint() isEqualToString:@"Hold or double-tap Fn (Globe)"],
          "Fn hint must describe Fn (Globe) without a side.");
}

static void test_toggle_shortcut_registration_and_conflict(void) {
    reset_env();
    gTestFnAccessGranted = YES;
    gTestFnTapActive = YES;
    NSString *error = nil;
    check(tf_toggle_shortcut_try_register(kVK_Space, (uint32_t)(controlKey | shiftKey), &error) == YES,
          "Registering Control+Shift+Space must succeed with mocked Carbon.");
    check(error == nil && gHotKeyRegistered && gTestToggleHotKeyActive,
          "Successful registration must mark the toggle hotkey active.");
    check(gToggleShortcut.keycode == kVK_Space &&
          gToggleShortcut.modifiers == (uint32_t)(controlKey | shiftKey),
          "Registered toggle shortcut must be tracked.");
    check(gTestLastHotKeyCode == (UInt32)kVK_Space &&
          gTestLastHotKeyMods == (uint32_t)(controlKey | shiftKey) &&
          gTestLastHotKeyID == 1,
          "Carbon registration must use the recorded keycode, modifiers, and toggle ID.");
    check([tf_shortcut_hint() containsString:@"⌃⇧Space"] &&
          [tf_shortcut_hint() containsString:@"Right Option"],
          "Hint must combine active modifier shortcut and configured toggle combo.");

    /* Conflict/failure must revert to the previous registered combo. */
    gTestRegisterHotKeyStatus = eventHotKeyExistsErr;
    gTestFailRegisterKeycode = kVK_ANSI_K;
    int registersBefore = gTestRegisterHotKeyCalls;
    error = nil;
    check(tf_toggle_shortcut_try_register(kVK_ANSI_K, (uint32_t)cmdKey, &error) == NO,
          "Conflict must fail registration.");
    check(error.length > 0 && [error containsString:@"unavailable"],
          "Conflict must return clear feedback.");
    check(gHotKeyRegistered && gTestToggleHotKeyActive &&
          gToggleShortcut.keycode == kVK_Space &&
          gToggleShortcut.modifiers == (uint32_t)(controlKey | shiftKey),
          "Conflict must revert to the previous registered combo.");
    check(gTestRegisterHotKeyCalls >= registersBefore + 2,
          "Conflict path must attempt new registration and restore the previous one.");

    /* Invalid combos never reach Carbon. */
    gTestRegisterHotKeyStatus = noErr;
    gTestFailRegisterKeycode = -1;
    int registersBeforeInvalid = gTestRegisterHotKeyCalls;
    error = nil;
    check(tf_toggle_shortcut_try_register(kVK_ANSI_A, 0, &error) == NO,
          "Bare letter must be rejected.");
    check(error.length > 0 && gTestRegisterHotKeyCalls == registersBeforeInvalid,
          "Invalid combo must not call RegisterEventHotKey.");

    /* Clear unregisters and marks off. */
    error = nil;
    check(tf_toggle_shortcut_try_register(-1, 0, &error) == YES,
          "Clearing toggle shortcut must succeed.");
    check(!gHotKeyRegistered && !gTestToggleHotKeyActive && tf_toggle_shortcut_is_none(gToggleShortcut),
          "Clearing must unregister and clear tracked shortcut.");
}

static void test_escape_hotkey_registration_lifecycle(void) {
    reset_env();
    tf_sync_escape_hotkey_for_active(NO);
    check(!gTestCancelHotKeyActive && gTestRegisterHotKeyCalls == 0,
          "Inactive state must not register the Escape hotkey.");
    tf_sync_escape_hotkey_for_active(YES);
    check(gTestCancelHotKeyActive && gTestLastHotKeyCode == (UInt32)kVK_Escape &&
          gTestLastHotKeyMods == 0 && gTestLastHotKeyID == 2,
          "Active recording state must register bare Escape with cancel ID.");
    int registersAfterFirst = gTestRegisterHotKeyCalls;
    tf_sync_escape_hotkey_for_active(YES);
    check(gTestRegisterHotKeyCalls == registersAfterFirst,
          "Escape registration must be idempotent while active.");
    tf_sync_escape_hotkey_for_active(NO);
    check(!gTestCancelHotKeyActive && gTestUnregisterHotKeyCalls >= 1,
          "Leaving recording must unregister the temporary Escape hotkey.");
}

static void test_menu_prompts_version_and_diagnostics(void) {
    reset_env();
    gStatusItem = [[NSStatusBar systemStatusBar] statusItemWithLength:NSVariableStatusItemLength];
    gMenu = tf_build_menu(nil, nil);
    gStatusItem.menu = gMenu;

    /* 1. Menu contains only the concise real actions (no disabled boilerplate or diagnostics submenu). */
    NSMutableArray<NSString *> *titles = [NSMutableArray array];
    for (NSMenuItem *item in gMenu.itemArray) {
        if (item.isSeparatorItem) {
            continue;
        }
        check(item.submenu == nil, "Open menu must not contain a diagnostics submenu.");
        check(item.action != nil, "Open menu must not contain inert disabled boilerplate rows.");
        [titles addObject:item.title];
    }
    NSArray<NSString *> *expectedTitles = @[
        @"Start Dictation",
        @"Copy Last Transcript",
        @"Settings…",
        @"Quit TinyFlow",
    ];
    check([titles isEqualToArray:expectedTitles],
          "Open menu must expose only Start/Stop, Copy Last Transcript, Settings, and Quit TinyFlow.");

    /* 2. Menu bar icon button stays steady with no glyph/dot/title/tint/completion tooltip across all states. */
    uint32_t allStates[] = {
        TF_READY, TF_STARTING, TF_RECORDING, TF_TRANSCRIBING,
        TF_MICROPHONE_ERROR, TF_EMPTY, TF_RECOGNITION_ERROR, TF_DONE, TF_HOTKEY_ERROR
    };
    gTestDictationKey = TF_DICTATION_KEY_RIGHT_OPTION;
    gTestFnAccessGranted = NO;
    gTestFnTapActive = NO;
    gTestAutoPastePref = YES;
    gTestPostEventAccess = NO;
    gTestAXTrusted = NO;
    for (size_t i = 0; i < sizeof(allStates) / sizeof(allStates[0]); i++) {
        gStatus = allStates[i];
        tf_refresh_menu();
        NSStatusBarButton *btn = gStatusItem.button;
        check(btn.contentTintColor == nil, "Menu bar icon must not apply status tint in any state.");
        check(btn.toolTip == nil, "Menu bar icon must not show status or completion tooltip in any state.");
        if (btn.image != nil) {
            check(!btn.image.isTemplate, "Menu bar icon must preserve shaded artwork (template=NO).");
            check(btn.title.length == 0, "Menu bar icon with image must not show title text.");
        }
    }

    /* 3. Toggle action title/enabled and Copy Last Transcript reflect real state. */
    gStatus = TF_READY;
    gLastTranscript = nil;
    tf_refresh_menu();
    check([gToggleItem.title isEqualToString:@"Start Dictation"] && gToggleItem.enabled,
          "Ready state must enable Start Dictation.");
    check(!gCopyLastItem.enabled, "Copy Last Transcript must be disabled when empty.");

    gStatus = TF_RECORDING;
    gLastTranscript = @"Sample";
    tf_refresh_menu();
    check([gToggleItem.title isEqualToString:@"Stop Dictation"] && gToggleItem.enabled,
          "Recording state must enable Stop Dictation.");
    check(gCopyLastItem.enabled, "Copy Last Transcript must enable when transcript exists.");

    gStatus = TF_TRANSCRIBING;
    tf_refresh_menu();
    check([gToggleItem.title isEqualToString:@"Transcribing…"] && !gToggleItem.enabled,
          "Transcribing state must disable toggle item.");

    /* 4. Unverified insertion wording after posting Cmd+V. */
    TestRunningApp *textEdit = make_app(99999, @"TextEdit");
    gTestFrontApp = textEdit;
    gStatus = TF_DONE;
    gTestPostEventAccess = YES;
    gTestAXTrusted = YES;
    gTestAutoPastePref = YES;
    seed_delivery(textEdit, CFSTR("ax-field-1"), @"SECRET_PHRASE_SHOULD_NOT_DIAG");
    tf_deliver_transcript();
    check([gLastOutcomeDetail containsString:@"unverified"] ||
          [gLastOutcomeDetail containsString:@"Sending ⌘V"],
          "Post outcome must not claim verified insertion.");

    /* 5. Build identity label & diagnostics remain available for Settings/Setup. */
    check(tf_bundle_version_label().length > 0,
          "Bundle version label must remain available for Settings.");
    TinyFlowToggleShortcut diagCombo = { kVK_Space, (uint32_t)(controlKey | shiftKey) };
    NSString *diag = tf_format_diagnostics(@"0.2.0 (2)",
                                           @"/tmp/TinyFlow.app",
                                           4242,
                                           AVAuthorizationStatusAuthorized,
                                           TFShortcutKeyFamilyOption,
                                           TFShortcutSideRight,
                                           TFShortcutModeHoldOrDoubleTap,
                                           YES, NO,
                                           YES, NO, YES,
                                           diagCombo,
                                           YES,
                                           0);
    check([diag containsString:@"0.2.0 (2)"] &&
          [diag containsString:@"4242"] &&
          [diag containsString:@"/tmp/TinyFlow.app"] &&
          [diag containsString:@"Dictation Shortcut: Hold or double-tap Right Option"] &&
          [diag containsString:@"Family: Option"] &&
          [diag containsString:@"Side: Right"] &&
          [diag containsString:@"Mode: Hold or double-tap"] &&
          [diag containsString:@"Pref: ON"] &&
          [diag containsString:@"Listen preflight: Allowed"] &&
          [diag containsString:@"Event tap: Inactive"] &&
          [diag containsString:@"Toggle Shortcut (⌃⇧Space): Registered"] &&
          [diag containsString:@"Post-event preflight: Denied"] &&
          [diag containsString:@"Accessibility trust: Trusted"] &&
          [diag containsString:@"Duplicate Instances: None"] &&
          ![diag containsString:@"SECRET_PHRASE_SHOULD_NOT_DIAG"],
          "Diagnostics must include version, PID, app path, shortcut family/side/mode, split flags, and zero user text.");
    NSString *dupDiag = tf_format_diagnostics(@"0.2.0 (2)",
                                              @"/tmp/TinyFlow.app",
                                              4242,
                                              AVAuthorizationStatusAuthorized,
                                              TFShortcutKeyFamilyCommand,
                                              TFShortcutSideEither,
                                              TFShortcutModeDoubleTap,
                                              YES, NO,
                                              YES, NO, YES,
                                              diagCombo,
                                              YES,
                                              2);
    check([dupDiag containsString:@"Dictation Shortcut: Double-tap Either Command"] &&
          [dupDiag containsString:@"Family: Command"] &&
          [dupDiag containsString:@"Side: Either"] &&
          [dupDiag containsString:@"Mode: Double-tap"],
          "Diagnostics must describe Double-tap Either Command accurately.");
    check([dupDiag containsString:@"Duplicate Instances: 2 other copy"] &&
          [dupDiag containsString:@"quit duplicates"],
          "Diagnostics must warn when duplicate TinyFlow instances are running.");

    /* 6. Multi-representation PNG loader produces bounded 22pt image with 1x and @2x reps. */
    NSString *tmpBundleDir = [NSTemporaryDirectory() stringByAppendingPathComponent:
        [NSString stringWithFormat:@"tf-icon-test-%@", [NSUUID UUID].UUIDString]];
    NSString *resDir = [tmpBundleDir stringByAppendingPathComponent:@"Contents/Resources"];
    NSFileManager *fm = [NSFileManager defaultManager];
    [fm createDirectoryAtPath:resDir withIntermediateDirectories:YES attributes:nil error:nil];
    NSData *svg1x = nil;
    int dims[2] = { 22, 44 };
    NSString *names[2] = { @"TinyFlowMenuBarIcon.png", @"TinyFlowMenuBarIcon@2x.png" };
    for (int i = 0; i < 2; i++) {
        NSBitmapImageRep *rep = [[NSBitmapImageRep alloc]
            initWithBitmapDataPlanes:NULL
                          pixelsWide:dims[i]
                          pixelsHigh:dims[i]
                       bitsPerSample:8
                     samplesPerPixel:4
                            hasAlpha:YES
                            isPlanar:NO
                      colorSpaceName:NSDeviceRGBColorSpace
                         bytesPerRow:0
                        bitsPerPixel:0];
        NSData *png = [rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
        [png writeToFile:[resDir stringByAppendingPathComponent:names[i]] atomically:YES];
        if (i == 0) svg1x = png;
    }
    check(svg1x.length > 0, "Synthetic 22x22 PNG must be written.");
    NSBundle *testBundle = [NSBundle bundleWithPath:tmpBundleDir];
    NSImage *loaded = tf_load_menu_bar_image_from_bundle(testBundle);
    check(loaded != nil, "Menu bar image loader must load 1x/@2x PNGs from bundle.");
    check(!loaded.isTemplate, "Loaded menu bar image must keep template=NO.");
    check(loaded.size.width == 22.0 && loaded.size.height == 22.0,
          "Loaded menu bar image must have 22x22 pt logical size.");
    check(loaded.representations.count == 2,
          "Loaded menu bar image must contain both 1x and @2x representations.");
    [fm removeItemAtPath:tmpBundleDir error:nil];
}

static void test_capture_start_failure_does_not_preload(void) {
    reset_env();
    TFCaptureContext *ctx = [[TFCaptureContext alloc] init];
    ctx.generation = gCaptureGeneration;
    ctx.language = @"en";
    ctx.modelURL = [NSURL fileURLWithPath:@"/mock/model"];
    tf_begin_recording(ctx);
    check(gTestPreloadCalls == 0, "Failed capture start must not request preload.");
}

static void test_reopen_and_duplicate_instances(void) {
    reset_env();
    TFAppDelegate *delegate = [TFAppDelegate new];
    gTestShowSettingsCalls = 0;
    BOOL reopened = [delegate applicationShouldHandleReopen:[NSApplication sharedApplication] hasVisibleWindows:NO];
    check(reopened == YES && gTestShowSettingsCalls == 1,
          "Reopening the running app must open TinyFlow Settings.");
    gAppDidFinishLaunching = NO;
    gTestShowSettingsCalls = 0;
    BOOL openedEarly = [delegate applicationOpenUntitledFile:[NSApplication sharedApplication]];
    check(openedEarly == NO && gTestShowSettingsCalls == 0,
          "Launch-time open-untitled-file must not interrupt menu-bar-only normal launch.");
    gAppDidFinishLaunching = YES;
    BOOL opened = [delegate applicationOpenUntitledFile:[NSApplication sharedApplication]];
    check(opened == YES && gTestShowSettingsCalls == 1,
          "Finder/Spotlight open-untitled-file request must open TinyFlow Settings.");
    gAppDidFinishLaunching = NO;

    NSString *bundleId = @"io.github.darshil-here.TinyFlow";
    TestRunningApp *selfApp = make_app(1001, @"TinyFlow");
    selfApp.bundleIdentifier = bundleId;
    TestRunningApp *otherCopy = make_app(1002, @"TinyFlow");
    otherCopy.bundleIdentifier = bundleId;
    TestRunningApp *terminatedCopy = make_app(1003, @"TinyFlow");
    terminatedCopy.bundleIdentifier = bundleId;
    terminatedCopy.terminated = YES;
    TestRunningApp *otherApp = make_app(1004, @"TextEdit");
    otherApp.bundleIdentifier = @"com.apple.TextEdit";
    NSArray<NSRunningApplication *> *apps = (NSArray<NSRunningApplication *> *)@[
        selfApp, otherCopy, terminatedCopy, otherApp,
    ];
    check(tf_count_other_instances(apps, bundleId, 1001) == 1,
          "Duplicate instance detection must count only other live copies with the same bundle id.");
    check(tf_count_other_instances(apps, @"", 1001) == 0,
          "Duplicate instance detection must stay off when bundle id is unavailable.");
    check(tf_count_other_instances(apps, bundleId, 1002) == 1,
          "Duplicate instance detection must exclude the current process, not a fixed pid.");
}

static void test_cleanup_toggle_delivery(void) {
    TestRunningApp *textEdit = make_app(99999, @"TextEdit");

    /* Cleanup ON applies before clipboard fallback delivery and Copy Last history. */
    reset_env();
    gTestPostEventAccess = NO;
    gTestAXTrusted = NO;
    gTestAutoPastePref = YES;
    gTestFrontApp = textEdit;
    gTestCleanupEnabled = YES;
    seed_delivery(textEdit, CFSTR("ax-field-1"), @"um 1000 example dot com");
    tf_deliver_transcript();
    check([[gTestPasteboard stringForType:NSPasteboardTypeString] isEqualToString:@"1,000 example.com"],
          "Cleanup ON must apply before clipboard fallback delivery.");
    check([gLastTranscript isEqualToString:@"1,000 example.com"],
          "Cleanup ON must apply before Copy Last history.");

    /* Cleanup ON also applies before an authorized Cmd+V paste. */
    reset_env();
    gTestPostEventAccess = YES;
    gTestAXTrusted = YES;
    gTestAutoPastePref = YES;
    gTestFrontApp = textEdit;
    gTestCleanupEnabled = YES;
    seed_delivery(textEdit, CFSTR("ax-field-1"), @"um hello hello 1000 example dot com");
    tf_deliver_transcript();
    assert_session_cmd_v_posted("Cleanup ON authorized paste must post Cmd+V.");
    check([[gTestPasteboard stringForType:NSPasteboardTypeString] isEqualToString:@"Hello 1,000 example.com"],
          "Cleanup ON must apply before pasteboard write and Cmd+V.");
    check([gLastTranscript isEqualToString:@"Hello 1,000 example.com"],
          "Cleanup ON must apply before authorized paste history.");

    /* Cleanup OFF delivers the transcript verbatim. */
    reset_env();
    gTestPostEventAccess = NO;
    gTestAXTrusted = NO;
    gTestAutoPastePref = YES;
    gTestFrontApp = textEdit;
    gTestCleanupEnabled = NO;
    seed_delivery(textEdit, CFSTR("ax-field-1"), @"  um 1000 example dot com  ");
    tf_deliver_transcript();
    check([[gTestPasteboard stringForType:NSPasteboardTypeString] isEqualToString:@"  um 1000 example dot com  "],
          "Cleanup OFF must deliver the transcript verbatim.");
    check([gLastTranscript isEqualToString:@"  um 1000 example dot com  "],
          "Cleanup OFF must keep Copy Last verbatim.");
}

static void test_history_delivery_and_termination_hooks(void) {
    reset_env();
    gTestAutoPastePref = NO;
    gTestHistoryKeepRecordings = YES;
    gTestHistoryRetentionDays = 7;
    TestRunningApp *target = make_app(2001, @"TextEdit");
    target.bundleIdentifier = @"com.apple.TextEdit";
    seed_delivery(target, NULL, @"History copy fallback");
    TFCaptureContext *ctx = gReadyDelivery;
    ctx.durationMs = 1500;
    NSData *pcm = [NSData dataWithBytes:(float[]){ 0.1f, 0.2f, 0.3f } length:sizeof(float) * 3];
    ctx.recordedPCM = pcm;
    tf_deliver_transcript();
    check(gLastDeliveryCopyFallback, "Copy-fallback delivery setup must use clipboard fallback.");
    check(gTestHistorySaves.count == 1,
          "Copy-fallback delivery must save a local history entry.");
    NSDictionary<NSString *, id> *save = gTestHistorySaves.firstObject;
    check([save[@"text"] isEqualToString:@"History copy fallback"] &&
          [save[@"language"] isEqualToString:@"en"] &&
          [save[@"appName"] isEqualToString:@"TextEdit"] &&
          [save[@"bundleIdentifier"] isEqualToString:@"com.apple.TextEdit"] &&
          [save[@"durationMs"] integerValue] == 1500,
          "History save must include transcript, language, app metadata, and duration.");
    check([save[@"pcm"] isEqualToData:pcm],
          "Delivered dictation with keep recordings ON must save captured PCM.");

    reset_env();
    TFCaptureContext *practice = [[TFCaptureContext alloc] init];
    practice.language = @"en";
    practice.pendingTranscript = @"Practice transcript";
    practice.recordedPCM = pcm;
    __block NSString *practiceReceived = nil;
    practice.practiceReceiver = ^(NSString *transcript) {
        practiceReceived = transcript;
    };
    gReadyDelivery = practice;
    tf_deliver_transcript();
    check([practiceReceived isEqualToString:@"Practice transcript"] &&
          gTestHistorySaves.count == 0,
          "Practice transcripts must not be saved to history.");

    reset_env();
    TFAppDelegate *delegate = [TFAppDelegate new];
    gTestHistoryApplyRetentionCalls = 0;
    [delegate applicationWillTerminate:[NSNotification notificationWithName:NSApplicationWillTerminateNotification
                                                                       object:nil]];
    check(gTestHistoryApplyRetentionCalls == 1,
          "App termination must apply history retention cleanup.");
}

int main(void) {
    @autoreleasepool {
        test_permission_readiness_and_prompts();
        test_same_focus_authorized_paste_and_restore();
        test_paste_denied_and_focus_fallbacks();
        test_copy_last_and_restore_on_quit();
        test_fn_fallback_and_explicit_request();
        test_toggle_shortcut_registration_and_conflict();
        test_escape_hotkey_registration_lifecycle();
        test_menu_prompts_version_and_diagnostics();
        test_reopen_and_duplicate_instances();
        test_capture_start_failure_does_not_preload();
        test_cleanup_toggle_delivery();
        test_history_delivery_and_termination_hooks();
        puts("Permissions readiness, same-focus paste dispatch, and configurable shortcut tests passed.");
    }
    return EXIT_SUCCESS;
}
