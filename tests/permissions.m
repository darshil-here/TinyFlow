#import <ApplicationServices/ApplicationServices.h>
#import <AVFoundation/AVFoundation.h>
#import <AppKit/AppKit.h>
#import <Carbon/Carbon.h>
#import <ServiceManagement/ServiceManagement.h>

#include <stdio.h>
#include <stdlib.h>
#import <objc/runtime.h>

#include "tinyflow-ui.h"
#include "tinyflow-models.h"

/*
 * Permission-free tests for native/interface.m covering:
 * - Defaults ON independent of real readiness (tf_fn_access_ready, tf_auto_paste_access_ready)
 * - Explicit saved Off preservation even when permissions are granted
 * - Guided Setup navigation, dismissal, existing profiles, and practice isolation
 * - Explicit language installs, shared progress, and retry
 * - Separate user-triggered actions (Mic / Fn / Accessibility), Finder reveal,
 *   and explicit toggles requesting permission only when turning ON while missing
 *
 * Uses in-memory NSUserDefaults, mocked AV/AX/Fn probes, suppressed window
 * presentation, and intercepted workspace calls. Never touches TCC, user
 * defaults on disk, audio, clipboard, System Settings, or desktop focus.
 */

static BOOL gTestAXReady = NO;
static BOOL gTestAXTrusted = NO;
static BOOL gTestFnReady = NO;
static BOOL gTestFnListenGranted = NO;
static AVAuthorizationStatus gTestMicStatus = AVAuthorizationStatusNotDetermined;
static BOOL gTestMicRequestGrant = NO;

static NSUInteger gPromptAXCalls = 0;
static NSUInteger gRequestFnCalls = 0;
static NSUInteger gRequestMicCalls = 0;
static BOOL gTestToggleRegisterSucceeds = YES;
static BOOL gTestToggleRegistered = NO;
static int32_t gTestLastToggleKeycode = -999;
static uint32_t gTestLastToggleModifiers = 0;
static NSUInteger gTestToggleRegisterCalls = 0;
static NSString *gTestToggleError = nil;
static NSUInteger gInputPrefsChangedCalls = 0;
static NSUInteger gOpenedURLCount = 0;
static NSString *gLastOpenedURL = nil;
static NSUInteger gRevealCalls = 0;
static NSArray<NSURL *> *gLastRevealedURLs = nil;
static NSUInteger gRelaunchCalls = 0;
static NSUInteger gWindowShowCalls = 0;
static BOOL gTestSetupVisible = NO;
static BOOL gTestSettingsVisible = NO;
static BOOL gModelInstalled = NO;
static BOOL gEnInstalled = YES;
static NSUInteger gMigrateCalls = 0;
static NSUInteger gInstallCalls = 0;
static BOOL gTestHasLastTranscript = NO;
static BOOL gTestCopyLastResult = YES;
static NSUInteger gTestCopyLastCalls = 0;
static NSInteger gTestDuplicateInstances = 0;
static SMAppServiceStatus gTestLaunchAtLoginStatus = SMAppServiceStatusNotRegistered;
static BOOL gTestLaunchAtLoginRegisterResult = YES;
static BOOL gTestLaunchAtLoginUnregisterResult = YES;
static NSError *gTestLaunchAtLoginError = nil;
static NSUInteger gTestLaunchAtLoginRegisterCalls = 0;
static NSUInteger gTestLaunchAtLoginUnregisterCalls = 0;
static NSString *gInstallCode = nil;
static NSUInteger gTestApplyDockIconCalls = 0;
static const NSInteger kTFPermissionPollMaxTicks = 20;
static void (^gInstallProgress)(double) = nil;
static void (^gInstallCompletion)(NSError *) = nil;

@interface TestDefaults : NSObject
@property (nonatomic, strong) NSMutableDictionary<NSString *, id> *store;
+ (instancetype)standardUserDefaults;
- (void)reset;
- (nullable id)objectForKey:(NSString *)key;
- (nullable NSString *)stringForKey:(NSString *)key;
- (nullable NSDictionary *)dictionaryForKey:(NSString *)key;
- (BOOL)boolForKey:(NSString *)key;
- (NSInteger)integerForKey:(NSString *)key;
- (void)setObject:(nullable id)value forKey:(NSString *)key;
- (void)setBool:(BOOL)value forKey:(NSString *)key;
- (void)setInteger:(NSInteger)value forKey:(NSString *)key;
- (void)removeObjectForKey:(NSString *)key;
@end

static TestDefaults *gTestDefaults = nil;

@implementation TestDefaults
+ (instancetype)standardUserDefaults {
    if (gTestDefaults == nil) {
        gTestDefaults = [[TestDefaults alloc] init];
        gTestDefaults.store = [NSMutableDictionary dictionary];
    }
    return gTestDefaults;
}
- (void)reset { [self.store removeAllObjects]; }
- (nullable id)objectForKey:(NSString *)key { return self.store[key]; }
- (nullable NSString *)stringForKey:(NSString *)key {
    id v = self.store[key];
    return [v isKindOfClass:[NSString class]] ? (NSString *)v : nil;
}
- (nullable NSDictionary *)dictionaryForKey:(NSString *)key {
    id v = self.store[key];
    return [v isKindOfClass:[NSDictionary class]] ? (NSDictionary *)v : nil;
}
- (BOOL)boolForKey:(NSString *)key {
    id v = self.store[key];
    return [v respondsToSelector:@selector(boolValue)] ? [v boolValue] : NO;
}
- (NSInteger)integerForKey:(NSString *)key {
    id v = self.store[key];
    return [v respondsToSelector:@selector(integerValue)] ? [v integerValue] : 0;
}
- (void)setObject:(nullable id)value forKey:(NSString *)key {
    if (value == nil) [self.store removeObjectForKey:key];
    else self.store[key] = value;
}
- (void)setBool:(BOOL)value forKey:(NSString *)key { self.store[key] = @(value); }
- (void)setInteger:(NSInteger)value forKey:(NSString *)key { self.store[key] = @(value); }
- (void)removeObjectForKey:(NSString *)key { [self.store removeObjectForKey:key]; }
@end

@interface TestCaptureDevice : NSObject
+ (AVAuthorizationStatus)authorizationStatusForMediaType:(AVMediaType)mediaType;
+ (void)requestAccessForMediaType:(AVMediaType)mediaType completionHandler:(void (^)(BOOL granted))handler;
@end

@implementation TestCaptureDevice
+ (AVAuthorizationStatus)authorizationStatusForMediaType:(AVMediaType)mediaType {
    (void)mediaType;
    return gTestMicStatus;
}
+ (void)requestAccessForMediaType:(AVMediaType)mediaType completionHandler:(void (^)(BOOL granted))handler {
    (void)mediaType;
    gRequestMicCalls++;
    if (gTestMicRequestGrant) gTestMicStatus = AVAuthorizationStatusAuthorized;
    if (handler != nil) handler(gTestMicRequestGrant);
}
@end

@interface TestSMAppService : NSObject
@property (nonatomic, assign) SMAppServiceStatus status;
+ (instancetype)mainAppService;
- (BOOL)registerAndReturnError:(NSError **)error;
- (BOOL)unregisterAndReturnError:(NSError **)error;
@end

@implementation TestSMAppService
+ (instancetype)mainAppService {
    static TestSMAppService *service = nil;
    if (service == nil) {
        service = [TestSMAppService new];
        service.status = SMAppServiceStatusNotRegistered;
    }
    return service;
}
- (BOOL)registerAndReturnError:(NSError **)error {
    gTestLaunchAtLoginRegisterCalls++;
    if (!gTestLaunchAtLoginRegisterResult) {
        if (error != NULL) *error = gTestLaunchAtLoginError;
        return NO;
    }
    if (self.status != SMAppServiceStatusRequiresApproval) {
        self.status = SMAppServiceStatusEnabled;
    }
    gTestLaunchAtLoginStatus = self.status;
    return YES;
}
- (BOOL)unregisterAndReturnError:(NSError **)error {
    gTestLaunchAtLoginUnregisterCalls++;
    if (!gTestLaunchAtLoginUnregisterResult) {
        if (error != NULL) *error = gTestLaunchAtLoginError;
        return NO;
    }
    self.status = SMAppServiceStatusNotRegistered;
    gTestLaunchAtLoginStatus = self.status;
    return YES;
}
@end

@interface TestWorkspaceProxy : NSObject
+ (instancetype)sharedWorkspace;
- (BOOL)openURL:(NSURL *)url;
- (void)activateFileViewerSelectingURLs:(NSArray<NSURL *> *)fileURLs;
- (nullable NSURL *)URLForApplicationWithBundleIdentifier:(NSString *)bundleIdentifier;
- (NSNotificationCenter *)notificationCenter;
@property (nonatomic, readonly) BOOL accessibilityDisplayShouldReduceTransparency;
@property (nonatomic, readonly) BOOL accessibilityDisplayShouldIncreaseContrast;
@property (nonatomic, readonly) BOOL accessibilityDisplayShouldReduceMotion;
@end

@implementation TestWorkspaceProxy
+ (instancetype)sharedWorkspace {
    static TestWorkspaceProxy *proxy = nil;
    if (proxy == nil) proxy = [TestWorkspaceProxy new];
    return proxy;
}
- (BOOL)openURL:(NSURL *)url {
    gOpenedURLCount++;
    gLastOpenedURL = url.absoluteString;
    return YES;
}
- (void)activateFileViewerSelectingURLs:(NSArray<NSURL *> *)fileURLs {
    gRevealCalls++;
    gLastRevealedURLs = [fileURLs copy];
}
- (nullable NSURL *)URLForApplicationWithBundleIdentifier:(NSString *)bundleIdentifier {
    (void)bundleIdentifier;
    return nil;
}
- (NSNotificationCenter *)notificationCenter {
    return [NSWorkspace sharedWorkspace].notificationCenter;
}
- (BOOL)accessibilityDisplayShouldReduceTransparency {
    return [NSWorkspace sharedWorkspace].accessibilityDisplayShouldReduceTransparency;
}
- (BOOL)accessibilityDisplayShouldIncreaseContrast {
    return [NSWorkspace sharedWorkspace].accessibilityDisplayShouldIncreaseContrast;
}
- (BOOL)accessibilityDisplayShouldReduceMotion {
    return [NSWorkspace sharedWorkspace].accessibilityDisplayShouldReduceMotion;
}
@end

NSArray<NSDictionary<NSString *, id> *> *tf_model_languages(void) {
    return @[
        @{@"code": @"en", @"name": @"English", @"bytes": @10000000},
        @{@"code": @"zh-Hant", @"name": @"Chinese (Traditional)", @"bytes": @42000000},
    ];
}

NSString *tf_model_canonical_language(NSString *code) {
    return [code caseInsensitiveCompare:@"zh-Hant"] == NSOrderedSame && code != nil ? @"zh-Hant" : @"en";
}

NSURL *tf_model_url_for_language(NSString *code) {
    if ([code isEqualToString:@"en"] && gEnInstalled) {
        return [NSURL fileURLWithPath:@"/mock/model"];
    }
    if (gModelInstalled && [code isEqualToString:@"zh-Hant"]) {
        return [NSURL fileURLWithPath:@"/mock/model"];
    }
    return nil;
}

void tf_model_install_language(NSString *code, void (^progress)(double), void (^completion)(NSError *)) {
    gInstallCalls++;
    gInstallCode = [code copy];
    gInstallProgress = [progress copy];
    gInstallCompletion = [completion copy];
}

void tf_model_migrate_legacy_default(void) {
    gMigrateCalls++;
}

int32_t tf_asr_transcribe_pcm(const char *model_path, const char *language,
                              const char *context, const float *samples,
                              size_t sample_count, uint8_t *out, size_t capacity) {
    (void)model_path; (void)language; (void)context; (void)samples;
    (void)sample_count; (void)out; (void)capacity;
    return 0;
}

/* Contract stubs satisfied here instead of linking native/macos.m. */
NSArray<NSDictionary<NSString *, NSString *> *> *tf_microphone_options(void) { return @[]; }
NSString *tf_bundle_version_label(void) { return @"0.2.0 (2)"; }
NSString *tf_diagnostics_text(void) { return @"TinyFlow 0.2.0 (2)"; }
BOOL tf_copy_diagnostics_text(void) { return YES; }
BOOL tf_has_last_transcript(void) { return gTestHasLastTranscript; }
BOOL tf_copy_last_transcript(void) {
    gTestCopyLastCalls++;
    return gTestHasLastTranscript && gTestCopyLastResult;
}
void tf_request_dictation_toggle(void) {}
void tf_request_fn_access(void) { gRequestFnCalls++; }
BOOL tf_fn_access_ready(void) { return gTestFnReady; }
BOOL tf_fn_listen_access_granted(void) { return gTestFnListenGranted; }
BOOL tf_toggle_shortcut_try_register(int32_t keycode, uint32_t modifiers, NSString * _Nullable * _Nullable errorMessage) {
    gTestToggleRegisterCalls++;
    gTestLastToggleKeycode = keycode;
    gTestLastToggleModifiers = modifiers;
    if (!gTestToggleRegisterSucceeds) {
        if (errorMessage != NULL) {
            *errorMessage = gTestToggleError.length > 0 ? gTestToggleError : @"Shortcut unavailable or already in use.";
        }
        return NO;
    }
    gTestToggleRegistered = (keycode >= 0);
    gTestToggleError = nil;
    return YES;
}
BOOL tf_toggle_shortcut_registered(void) { return gTestToggleRegistered; }
NSString * _Nullable tf_toggle_shortcut_error_message(void) { return gTestToggleError; }
BOOL tf_auto_paste_access_ready(void) { return gTestAXReady; }
BOOL tf_auto_paste_ax_trusted(void) { return gTestAXTrusted; }
void tf_prompt_accessibility(void) { gPromptAXCalls++; }
void tf_input_preferences_changed(void) { gInputPrefsChangedCalls++; }
void tf_relaunch_app(void) { gRelaunchCalls++; }
NSInteger tf_duplicate_instance_count(void) { return gTestDuplicateInstances; }
void tf_apply_dock_icon_preference(void) { gTestApplyDockIconCalls++; }

/* Prevent headless test from popping windows or activating the app. */
static void test_noop_make_key(id self, SEL _cmd, id sender) {
    (void)self; (void)_cmd; (void)sender;
    gWindowShowCalls++;
}
static void test_noop_activate(id self, SEL _cmd) {
    (void)self; (void)_cmd;
}

#define NSUserDefaults TestDefaults
#define AVCaptureDevice TestCaptureDevice
#define NSWorkspace TestWorkspaceProxy
#define SMAppService TestSMAppService
#import "../native/settings_prefs.m"
#import "../native/history.m"
#import "../native/settings_ui.m"
#import "../native/agents.m"
#import "../native/settings_general.m"
#import "../native/settings_audio.m"
#import "../native/settings_history.m"
#import "../native/settings_cleanup.m"
#import "../native/updates.m"
#import "../native/settings_application.m"
#import "../native/settings_integrations.m"
#import "../native/settings.m"
#import "../native/interface.m"
#undef SMAppService
#undef NSWorkspace
#undef AVCaptureDevice
#undef NSUserDefaults

static BOOL test_setup_is_visible(NSWindow *window, SEL command) {
    (void)command;
    return (window == gSetup.window && gTestSetupVisible) ||
           (window == gSettings.window && gTestSettingsVisible);
}

static void check(BOOL condition, const char *message) {
    if (!condition) {
        fprintf(stderr, "FAIL: %s\n", message);
        exit(EXIT_FAILURE);
    }
}

static void reset_env(void) {
    [[TestDefaults standardUserDefaults] reset];
    gTestAXReady = NO;
    gTestAXTrusted = NO;
    gTestFnReady = NO;
    gTestFnListenGranted = NO;
    gTestMicStatus = AVAuthorizationStatusNotDetermined;
    gTestMicRequestGrant = NO;
    gPromptAXCalls = 0;
    gRequestFnCalls = 0;
    gRequestMicCalls = 0;
    gTestToggleRegisterSucceeds = YES;
    gTestToggleRegistered = NO;
    gTestLastToggleKeycode = -999;
    gTestLastToggleModifiers = 0;
    gTestToggleRegisterCalls = 0;
    gTestToggleError = nil;
    gInputPrefsChangedCalls = 0;
    gOpenedURLCount = 0;
    gLastOpenedURL = nil;
    gRevealCalls = 0;
    gLastRevealedURLs = nil;
    gRelaunchCalls = 0;
    gWindowShowCalls = 0;
    gTestSetupVisible = NO;
    gTestSettingsVisible = NO;
    gModelInstalled = NO;
    gEnInstalled = YES;
    gMigrateCalls = 0;
    gInstallCalls = 0;
    gTestHasLastTranscript = NO;
    gTestCopyLastResult = YES;
    gTestCopyLastCalls = 0;
    gTestDuplicateInstances = 0;
    gTestLaunchAtLoginStatus = SMAppServiceStatusNotRegistered;
    gTestLaunchAtLoginRegisterResult = YES;
    gTestLaunchAtLoginUnregisterResult = YES;
    gTestLaunchAtLoginError = nil;
    gTestLaunchAtLoginRegisterCalls = 0;
    gTestLaunchAtLoginUnregisterCalls = 0;
    [TestSMAppService mainAppService].status = SMAppServiceStatusNotRegistered;
    gInstallCode = nil;
    gInstallProgress = nil;
    gInstallCompletion = nil;
    gTestApplyDockIconCalls = 0;
    gLanguageCandidate = nil;
    gLanguageDownloading = NO;
    gLanguageProgress = -1;
    gLanguageError = nil;
    gLastStatus = TF_READY;
    gLastDetail = @"";
    gSetupAcceptingPractice = NO;
    gSettings = nil;
    gSetup = nil;
}

static void test_defaults_independent_of_readiness(void) {
    reset_env();
    check(tf_setting_dictation_key() == TF_DICTATION_KEY_RIGHT_OPTION,
          "Dictation key must default to Right Option when unset.");
    check(tf_setting_double_tap_enabled() == YES,
          "Double-tap must default ON when unset.");
    check(tf_toggle_shortcut_is_none(tf_setting_toggle_shortcut()),
          "Optional toggle shortcut must default to unset.");
    check(tf_setting_auto_paste() == YES, "Auto-paste preference must default ON when unset and denied.");
    check(tf_setting_sound_effects() == NO, "Sound effects preference must default OFF when unset.");
    check(tf_fn_access_ready() == NO, "Modifier readiness remains NO when denied.");
    check(tf_auto_paste_access_ready() == NO, "Auto-paste readiness remains NO when denied.");

    /* Legacy com.tinyflow.fnEnabled must be ignored for the new default. */
    TestDefaults *d = [TestDefaults standardUserDefaults];
    [d setBool:NO forKey:@"com.tinyflow.fnEnabled"];
    check(tf_setting_dictation_key() == TF_DICTATION_KEY_RIGHT_OPTION,
          "Legacy fnEnabled=NO must not change the Right Option default.");
    [d setBool:YES forKey:@"com.tinyflow.fnEnabled"];
    check(tf_setting_dictation_key() == TF_DICTATION_KEY_RIGHT_OPTION,
          "Legacy fnEnabled=YES must not change the Right Option default.");
    [d removeObjectForKey:@"com.tinyflow.fnEnabled"];

    gTestAXReady = YES;
    gTestFnReady = YES;
    check(tf_setting_dictation_key() == TF_DICTATION_KEY_RIGHT_OPTION,
          "Dictation key stays Right Option when unset and granted.");
    check(tf_setting_double_tap_enabled() == YES,
          "Double-tap stays ON when unset and granted.");
    check(tf_setting_auto_paste() == YES, "Auto-paste preference stays ON when unset and granted.");
}

static void test_explicit_saved_off_preserved(void) {
    reset_env();
    TestDefaults *d = [TestDefaults standardUserDefaults];

    [d setObject:@"off" forKey:@"com.tinyflow.dictationKey"];
    [d setBool:NO forKey:@"com.tinyflow.doubleTapEnabled"];
    [d setObject:@"49:4608" forKey:@"com.tinyflow.toggleShortcut"];
    [d setBool:NO forKey:@"com.tinyflow.autoPaste"];
    gTestAXReady = YES;
    gTestFnReady = YES;

    check(tf_setting_auto_paste() == NO, "Saved autoPaste=NO must stay OFF even when ready.");
    check(tf_setting_dictation_key() == TF_DICTATION_KEY_OFF,
          "Saved dictationKey=off must stay OFF even when ready.");
    check(tf_setting_double_tap_enabled() == NO,
          "Saved doubleTap=NO must stay OFF even when ready.");
    TinyFlowToggleShortcut saved = tf_setting_toggle_shortcut();
    check(!tf_toggle_shortcut_is_none(saved) && saved.keycode == kVK_Space &&
          saved.modifiers == (uint32_t)(controlKey | shiftKey),
          "Saved toggle shortcut must decode from com.tinyflow.toggleShortcut.");

    [d setBool:YES forKey:@"com.tinyflow.autoPaste"];
    [d setObject:@"rightOption" forKey:@"com.tinyflow.dictationKey"];
    [d setBool:YES forKey:@"com.tinyflow.doubleTapEnabled"];
    [d removeObjectForKey:@"com.tinyflow.toggleShortcut"];
    gTestAXReady = NO;
    gTestFnReady = NO;

    check(tf_setting_auto_paste() == YES, "Saved autoPaste=YES must stay ON even when denied.");
    check(tf_setting_dictation_key() == TF_DICTATION_KEY_RIGHT_OPTION,
          "Saved Right Option must stay ON even when denied.");
    check(tf_setting_double_tap_enabled() == YES,
          "Saved doubleTap=YES must stay ON even when denied.");
    check(tf_toggle_shortcut_is_none(tf_setting_toggle_shortcut()),
          "Cleared toggle shortcut stays unset.");

    tf_set_pref_auto_paste(NO);
    check(tf_setting_auto_paste() == NO, "tf_set_pref_auto_paste(NO) must persist OFF.");
    check(gInputPrefsChangedCalls == 1, "tf_set_pref_auto_paste must notify tf_input_preferences_changed.");

    tf_set_pref_dictation_key(TF_DICTATION_KEY_OFF);
    check(tf_setting_dictation_key() == TF_DICTATION_KEY_OFF,
          "tf_set_pref_dictation_key(Off) must persist OFF.");
    check(gInputPrefsChangedCalls == 2,
          "tf_set_pref_dictation_key must notify tf_input_preferences_changed.");

    tf_set_pref_double_tap(NO);
    check(tf_setting_double_tap_enabled() == NO,
          "tf_set_pref_double_tap(NO) must persist OFF.");
    check(gInputPrefsChangedCalls == 3,
          "tf_set_pref_double_tap must notify tf_input_preferences_changed.");

    TinyFlowToggleShortcut combo = { kVK_F5, 0 };
    tf_set_pref_toggle_shortcut(combo);
    check(tf_toggle_shortcut_equal(tf_setting_toggle_shortcut(), combo),
          "tf_set_pref_toggle_shortcut must persist combo.");
    check(gInputPrefsChangedCalls == 4,
          "tf_set_pref_toggle_shortcut must notify tf_input_preferences_changed.");
    tf_set_pref_toggle_shortcut(tf_toggle_shortcut_none());
    check(tf_toggle_shortcut_is_none(tf_setting_toggle_shortcut()),
          "tf_set_pref_toggle_shortcut(none) must clear persisted combo.");
    check([d objectForKey:@"com.tinyflow.toggleShortcut"] == nil,
          "Clearing toggle shortcut must remove the defaults key.");

    [d setBool:YES forKey:@"com.tinyflow.soundEffects"];
    check(tf_setting_sound_effects() == YES,
          "Saved com.tinyflow.soundEffects=YES must persist ON.");
    [d setBool:NO forKey:@"com.tinyflow.soundEffects"];
    check(tf_setting_sound_effects() == NO,
          "Saved com.tinyflow.soundEffects=NO must persist OFF.");
    tf_set_pref_sound_effects(YES);
    check(tf_setting_sound_effects() == YES && [d boolForKey:@"com.tinyflow.soundEffects"],
          "tf_set_pref_sound_effects(YES) must persist ON under com.tinyflow.soundEffects.");
    tf_set_pref_sound_effects(NO);
    check(tf_setting_sound_effects() == NO,
          "tf_set_pref_sound_effects(NO) must persist OFF.");
}

static void test_guided_setup_and_reentry(void) {
    reset_env();
    TestDefaults *defaults = [TestDefaults standardUserDefaults];
    tf_show_setup_if_needed();
    check(gSetup != nil && gWindowShowCalls > 0 && gSetup.step == TFSetupMicrophone,
          "Existing installed model starts setup at the microphone step.");
    check(gSetup.progressIndicator != nil && !gSetup.progressIndicator.indeterminate &&
          gSetup.progressIndicator.minValue == 0.0 &&
          gSetup.progressIndicator.maxValue == (double)TFSetupStepCount &&
          gSetup.progressIndicator.doubleValue == 2.0,
          "Guided setup exposes a six-step determinate progress indicator.");
    check(gSetup.backButton.enabled && !gSetup.skipButton.hidden && gSetup.skipButton.enabled &&
          gSetup.nextButton.enabled,
          "Microphone step can return to the model step and offers Skip and Next.");
    check(gPromptAXCalls == 0 && gRequestFnCalls == 0 && gRequestMicCalls == 0 && gOpenedURLCount == 0,
          "First launch must not request permissions.");
    check(gInstallCalls == 0, "Opening setup must not download a model.");
    check(gMigrateCalls == 1, "Launch checks for a legacy bundled model before deciding onboarding.");

    [gSetup nextStep:nil];
    check(gSetup.step == TFSetupPractice && gSetup.progressIndicator.doubleValue == 3.0 &&
          gSetup.backButton.enabled && [gSetup.stepHeading.stringValue isEqualToString:@"Try dictation"] &&
          gSetup.nextButton.enabled && [gSetup.nextButton.title isEqualToString:@"Skip Practice"] &&
          !gSetup.toggleButton.enabled,
          "Continue advances to isolated practice as step 3 before optional permission steps.");
    [gSetup nextStep:nil];
    check(gSetup.step == TFSetupAutoPaste && gSetup.progressIndicator.doubleValue == 4.0 &&
          [gSetup.stepHeading.stringValue isEqualToString:@"Set up Auto-Paste"] &&
          !gSetup.pasteButton.hidden && [gSetup.nextButton.title isEqualToString:@"Continue without Auto-Paste"],
          "Practice skip advances to the optional Auto-Paste step as step 4.");
    [gSetup nextStep:nil];
    check(gSetup.step == TFSetupFn && gSetup.progressIndicator.doubleValue == 5.0 &&
          gSetup.backButton.enabled && [gSetup.fnStatus.stringValue containsString:@"required"] &&
          [gSetup.fnStatus.stringValue containsString:@"Right Option"] &&
          [gSetup.fnInstructions.stringValue containsString:@"Hold Right Option"] &&
          [gSetup.fnInstructions.stringValue containsString:@"Double-tap Right Option"] &&
          [gSetup.nextButton.title isEqualToString:@"Continue without Right Option"],
          "Auto-Paste skip advances to optional shortcut setup as step 5 with missing Input Monitoring details.");
    [gSetup previousStep:nil];
    check(gSetup.step == TFSetupAutoPaste && gSetup.progressIndicator.doubleValue == 4.0,
          "Back returns to the prior setup step and progress.");
    [gSetup finishSetup:nil];
    check([defaults boolForKey:@"com.tinyflow.setupCompleted"], "Skip records dismissal.");
    gSetup = nil;
    gWindowShowCalls = 0;
    tf_show_setup_if_needed();
    check(gSetup == nil && gWindowShowCalls == 0, "Dismissed setup must not reopen on launch.");

    [defaults setObject:@"off" forKey:@"com.tinyflow.dictationKey"];
    [defaults setBool:NO forKey:@"com.tinyflow.autoPaste"];
    tf_show_setup();
    check(gSetup != nil && gSetup.step == TFSetupMicrophone,
          "Existing users can reopen setup explicitly.");
    [gSetup nextStep:nil];
    check(gSetup.step == TFSetupPractice && gSetup.progressIndicator.doubleValue == 3.0 &&
          !gSetup.toggleButton.enabled,
          "Practice is step 3 and should direct users back if microphone access is missing.");
    [gSetup nextStep:nil];
    check(gSetup.step == TFSetupAutoPaste && gSetup.progressIndicator.doubleValue == 4.0 &&
          gSetup.pasteButton.hidden && gSetup.pasteRepairToggle.hidden && gSetup.pasteRepair.hidden,
          "Saved Auto-Paste Off must hide the permission prompt on step 4.");
    [gSetup nextStep:nil];
    check(gSetup.step == TFSetupFn && gSetup.progressIndicator.doubleValue == 5.0 &&
          gSetup.fnButton.hidden && gSetup.fnRepairToggle.hidden && gSetup.fnRepair.hidden &&
          [gSetup.fnStatus.stringValue containsString:@"off"] &&
          [gSetup.stepHeading.stringValue isEqualToString:@"Set up dictation key"],
          "Saved dictation key Off must hide the permission prompt and show off on step 5.");
    [gSetup nextStep:nil];
    check(gSetup.step == TFSetupFinish && gSetup.progressIndicator.doubleValue == 6.0 &&
          gSetup.skipButton.hidden && gSetup.finishShortcut.hidden &&
          [gSetup.finishStatus.stringValue containsString:@"needs microphone access"],
          "Final step completes progress and does not suggest shortcuts when the microphone is blocked.");
    check(gPromptAXCalls == 0 && gRequestFnCalls == 0 && gRequestMicCalls == 0 &&
          tf_setting_dictation_key() == TF_DICTATION_KEY_OFF && !tf_setting_auto_paste(),
          "Navigation preserves saved choices and never requests permission.");

    reset_env();
    [[TestDefaults standardUserDefaults] setBool:YES forKey:@"com.tinyflow.setupCompleted"];
    tf_show_setup_if_needed();
    check(gSetup == nil && gWindowShowCalls == 0,
          "Profiles that finished an earlier setup do not reopen when permissions are missing.");
}

static void test_isolated_practice_and_finish(void) {
    reset_env();
    gTestMicStatus = AVAuthorizationStatusAuthorized;
    tf_show_setup();
    gTestSetupVisible = YES;

    check(gSetup.step == TFSetupMicrophone && gSetup.progressIndicator.doubleValue == 2.0,
          "Installed model starts setup at microphone, step 2.");
    TFPracticeReceiver beforePractice = tf_capture_practice_receiver();
    check(beforePractice != nil, "Captures begun on setup steps remain isolated.");
    [gSetup nextStep:nil];
    check(gSetup.step == TFSetupPractice && gSetup.progressIndicator.doubleValue == 3.0 &&
          gSetup.toggleButton.enabled && gSetup.nextButton.enabled &&
          [gSetup.nextButton.title isEqualToString:@"Skip Practice"],
          "Practice is step 3 and works with only the model and microphone, before optional permissions.");
    beforePractice(@"Stale transcript");
    check(gSetup.practiceView.string.length == 0, "A capture from another step must not complete practice.");

    TFPracticeReceiver receiver = tf_capture_practice_receiver();
    check(receiver != nil, "Practice must capture an isolated transcript receiver.");
    gLastStatus = TF_RECORDING;
    [gSetup refreshLiveStatus];
    check([gSetup.practiceStatus.stringValue containsString:@"microphone is working"] && !gSetup.nextButton.enabled,
          "Recording confirms microphone operation and holds the current step.");
    gLastStatus = TF_DONE;
    receiver(@"  A successful practice  ");
    check([gSetup.practiceView.string isEqualToString:@"A successful practice"] && gSetup.practiceSucceeded &&
          [gSetup.practiceStatus.stringValue containsString:@"Transcript received"] &&
          [gSetup.practiceStatus.stringValue containsString:@"Auto-Paste"] &&
          [gSetup.nextButton.title isEqualToString:@"Set up Auto-Paste"],
          "Successful isolated transcript completes practice and clearly offers Auto-Paste next.");
    [gSetup nextStep:nil];
    check(gSetup.step == TFSetupAutoPaste && gSetup.progressIndicator.doubleValue == 4.0 &&
          [gSetup.pasteIntro.stringValue containsString:@"practice transcript came through"] &&
          [gSetup.pasteIntro.stringValue containsString:@"Enable Auto-Paste"],
          "Auto-Paste step follows successful practice and acknowledges the practice transcript.");
    [gSetup nextStep:nil];
    check(gSetup.step == TFSetupFn && gSetup.progressIndicator.doubleValue == 5.0,
          "Auto-Paste advances to optional shortcut setup.");
    [gSetup nextStep:nil];
    check(gSetup.step == TFSetupFinish && gSetup.progressIndicator.doubleValue == 6.0 &&
          ![gSetup.finishShortcut.stringValue containsString:@"⌃⇧Space"] &&
          ![gSetup.finishShortcut.stringValue containsString:@"Fn"] &&
          [gSetup.finishShortcut.stringValue containsString:@"Right Option"] &&
          [gSetup.finishShortcut.stringValue containsString:@"Settings"] &&
          [gSetup.finishOutput.stringValue containsString:@"Copy Last Transcript"],
          "Final instructions describe Right Option, no hard-coded Ctrl+Shift+Space, and manual paste when blocked.");
    [[TestDefaults standardUserDefaults] setObject:@"49:4608" forKey:@"com.tinyflow.toggleShortcut"];
    gTestToggleRegistered = YES;
    [gSetup refreshPermissions];
    check([gSetup.finishShortcut.stringValue containsString:@"⌃⇧Space"] &&
          ![gSetup.finishShortcut.stringValue containsString:@"Fn"],
          "Final instructions describe the configured toggle combo when the modifier shortcut is blocked.");
    [[TestDefaults standardUserDefaults] removeObjectForKey:@"com.tinyflow.toggleShortcut"];
    gTestToggleRegistered = NO;
    gTestFnReady = YES;
    gTestAXReady = YES;
    [gSetup refreshPermissions];
    check([gSetup.finishShortcut.stringValue containsString:@"hold Right Option"] &&
          [gSetup.finishShortcut.stringValue containsString:@"double-tap Right Option"] &&
          [gSetup.finishOutput.stringValue containsString:@"appears at the cursor"],
          "Final instructions describe Right Option hold/double-tap and Auto-Paste when both are ready.");
    [gSetup finishSetup:nil];
    receiver(@"Too late");
    check(tf_capture_practice_receiver() == nil && [gSetup.practiceView.string isEqualToString:@"A successful practice"],
          "Closing setup discards delayed results and releases the routing for real dictation.");
}

static void test_onboarding_model_step_mandatory(void) {
    reset_env();
    gEnInstalled = NO;
    TestDefaults *defaults = [TestDefaults standardUserDefaults];
    tf_show_setup_if_needed();
    check(gSetup != nil && gWindowShowCalls > 0 && gSetup.step == TFSetupModel,
          "Missing model opens onboarding at the mandatory speech-model step.");
    check(gSetup.progressIndicator.doubleValue == 1.0 &&
          gSetup.progressIndicator.maxValue == (double)TFSetupStepCount,
          "Model onboarding is step 1 of the setup progress.");
    check([gSetup.stepHeading.stringValue isEqualToString:@"Download the speech model"],
          "Model step heading explains the requirement.");
    check(!gSetup.backButton.enabled && !gSetup.skipButton.enabled &&
          !gSetup.nextButton.enabled && [gSetup.nextButton.title isEqualToString:@"Continue"],
          "Model step cannot go back, skip, or continue before install.");
    check(!gSetup.languageDownloadButton.hidden &&
          [gSetup.languageDownloadButton.title isEqualToString:@"Download"] &&
          gSetup.languageProgressIndicator.hidden,
          "Missing model shows Download and hides progress until started.");
    check([gSetup.languageStatusLabel.stringValue containsString:@"English"] &&
          [gSetup.languageStatusLabel.stringValue containsString:@"Download size"],
          "Model step shows the model name and size.");
    check([gSetup.languagePopup.titleOfSelectedItem containsString:@"English"],
          "New users default to the en-ru-uk English selection.");
    check(gPromptAXCalls == 0 && gRequestFnCalls == 0 && gRequestMicCalls == 0,
          "Model step never requests permissions.");

    [gSetup nextStep:nil];
    check(gSetup.step == TFSetupModel, "Next cannot advance while the model is missing.");
    [gSetup finishSetup:nil];
    check(![defaults boolForKey:@"com.tinyflow.setupCompleted"],
          "Skip cannot bypass the mandatory model requirement.");

    [gSetup downloadLanguage:gSetup.languageDownloadButton];
    check(gInstallCalls == 1 && [gInstallCode isEqualToString:@"en"] &&
          !gSetup.languageProgressIndicator.hidden &&
          !gSetup.languagePopup.enabled,
          "Download starts through the shared installer state.");
    gInstallProgress(0.5);
    check(fabs(gSetup.languageProgressIndicator.doubleValue - 0.5) < 0.001 &&
          [gSetup.languageStatusLabel.stringValue containsString:@"50%"] &&
          !gSetup.nextButton.enabled,
          "Download shows determinate progress and percentage while Continue stays disabled.");
    gInstallCompletion([NSError errorWithDomain:@"Test" code:1 userInfo:nil]);
    check([gSetup.languageDownloadButton.title isEqualToString:@"Retry Download"] &&
          [gSetup.languageStatusLabel.stringValue containsString:@"Download failed"] &&
          gSetup.languageProgressIndicator.hidden && gSetup.languagePopup.enabled &&
          !gSetup.nextButton.enabled,
          "Failed download offers Retry and keeps the step mandatory.");
    [gSetup downloadLanguage:gSetup.languageDownloadButton];
    check(gInstallCalls == 2 && [gInstallCode isEqualToString:@"en"],
          "Retry starts the model download again.");
    gEnInstalled = YES;
    gInstallCompletion(nil);
    check(tf_model_url_for_language(@"en") != nil &&
          gSetup.nextButton.enabled && [gSetup.nextButton.title isEqualToString:@"Continue"] &&
          gSetup.languageDownloadButton.hidden &&
          [gSetup.languageStatusLabel.stringValue containsString:@"Using English"],
          "Installed model enables Continue and hides Download.");
    [gSetup nextStep:nil];
    check(gSetup.step == TFSetupMicrophone && gSetup.progressIndicator.doubleValue == 2.0 &&
          gSetup.skipButton.enabled,
          "Continue advances to the existing microphone setup flow after install.");

    reset_env();
    [[TestDefaults standardUserDefaults] setBool:YES forKey:@"com.tinyflow.setupCompleted"];
    gEnInstalled = NO;
    tf_show_setup_if_needed();
    check(gSetup != nil && gSetup.step == TFSetupModel,
          "Completed setup reopens onboarding when the active model is missing.");
    reset_env();
    [[TestDefaults standardUserDefaults] setBool:YES forKey:@"com.tinyflow.setupCompleted"];
    gWindowShowCalls = 0;
    tf_show_setup_if_needed();
    check(gSetup == nil && gWindowShowCalls == 0,
          "Installed model with completed setup does not reopen onboarding.");
}

static void test_language_download_keeps_active_language(void) {
    reset_env();
    tf_show_setup();
    tf_show_settings();
    TFSettingsGeneralPage *general = (TFSettingsGeneralPage *)[gSettings pageWithId:@"general"];
    check(general != nil, "General settings page must exist.");
    check(gInstallCalls == 0 && [tf_setting_language() isEqualToString:@"en"], "Launch keeps the default language.");
    check(general.languagePopup.numberOfItems == 2 &&
          [general.languagePopup itemTitleAtIndex:0].length > 0 &&
          [general.languagePopup itemTitleAtIndex:1].length > 0,
          "Language pickers list every model variant.");
    [general.languagePopup selectItemWithTitle:@"Chinese (Traditional)"];
    [general languageChanged:general.languagePopup];
    check(gInstallCalls == 0 && [tf_setting_language() isEqualToString:@"en"],
          "Browsing a language never downloads or activates it.");
    check(!general.languageAccessoryRow.hidden && !general.languageDownloadButton.hidden &&
          !gSetup.languageDownloadButton.hidden &&
          general.languagePopup.selectedItem.image != nil &&
          [general.languageStatusLabel.stringValue containsString:@"Not downloaded"] &&
          [gSetup.languageStatusLabel.stringValue containsString:@"Download size"] &&
          [gSetup.languagePopup.titleOfSelectedItem containsString:@"download"],
          "Both pickers mirror the pending selection and offer an explicit download with size.");
    check(gPromptAXCalls == 0 && gRequestFnCalls == 0 && gRequestMicCalls == 0,
          "Language selection never requests permissions.");

    [general downloadLanguage:general.languageDownloadButton];
    check(gInstallCalls == 1 && [gInstallCode isEqualToString:@"zh-Hant"] && !gSetup.languagePopup.enabled &&
          !general.languagePopup.enabled && general.languageProgressIndicator.indeterminate &&
          gSetup.languageProgressIndicator.indeterminate, "Download starts only on action and coordinates both windows.");
    gInstallProgress(0.5);
    check([gSetup.languageStatusLabel.stringValue containsString:@"50%"] &&
          [general.languageStatusLabel.stringValue containsString:@"50%"],
          "Determinate progress is visible in both pickers.");
    gInstallCompletion([NSError errorWithDomain:@"Test" code:1 userInfo:nil]);
    check([tf_setting_language() isEqualToString:@"en"] &&
          [general.languageDownloadButton.title isEqualToString:@"Retry Download"] &&
          [gSetup.languageDownloadButton.title isEqualToString:@"Retry Download"] &&
          general.languageProgressIndicator.hidden && gSetup.languageProgressIndicator.hidden &&
          general.languagePopup.enabled && gSetup.languagePopup.enabled,
          "An install failure preserves the current language and offers retry in both windows.");

    [gSetup downloadLanguage:gSetup.languageDownloadButton];
    check(gInstallCalls == 2 && [gInstallCode isEqualToString:@"zh-Hant"],
          "Retry starts a second install.");
    gModelInstalled = YES;
    gInstallCompletion(nil);
    check([tf_setting_language() isEqualToString:@"zh-Hant"] &&
          [general.languagePopup.titleOfSelectedItem isEqualToString:@"Chinese (Traditional)"] &&
          [gSetup.languagePopup.titleOfSelectedItem containsString:@"installed"] &&
          !general.languageAccessoryRow.hidden && general.languageDownloadButton.hidden &&
          [general.languageStatusLabel.stringValue containsString:@"Installed"] &&
          gSetup.languageDownloadButton.hidden,
          "A successful install activates the requested script in both pickers.");

    [general.languagePopup selectItemWithTitle:@"English"];
    [general languageChanged:general.languagePopup];
    check(gInstallCalls == 2 && [tf_setting_language() isEqualToString:@"en"] &&
          general.languagePopup.selectedItem.image == nil &&
          general.languageDownloadButton.hidden &&
          [general.languageStatusLabel.stringValue containsString:@"Installed"],
          "Installed English has no qualifier or download icon and switches immediately without another download.");
}

static void test_actions_finder_reveal_and_explicit_toggles(void) {
    id dummySender = [NSObject new];
    reset_env();
    gTestMicStatus = AVAuthorizationStatusNotDetermined;
    gTestAXReady = NO;
    gTestFnReady = NO;

    /* Settings shows default Option + Right + Hold or double-tap controls, collapsed disclosure, missing buttons, and Finder helper. */
    tf_show_settings();
    check(gSettings != nil, "Settings controller should initialize.");
    TFSettingsGeneralPage *general = (TFSettingsGeneralPage *)[gSettings pageWithId:@"general"];
    check(general != nil, "General settings page should initialize.");
    check([general.shortcutKeyPopup isKindOfClass:[NSPopUpButton class]] &&
          [general.shortcutKeyPopup.titleOfSelectedItem containsString:@"Option"],
          "Settings dictation key selector must default to Option even when denied.");
    check([[general.shortcutKeyPopup accessibilityLabel] isEqualToString:@"Dictation key"],
          "Dictation key selector must expose an accessibility label.");
    check([general.shortcutSidePopup.titleOfSelectedItem isEqualToString:@"Right"],
          "Settings shortcut side selector must default to Right.");
    check([general.shortcutModePopup isKindOfClass:[NSPopUpButton class]] &&
          [general.shortcutModePopup.titleOfSelectedItem containsString:@"Hold or double-tap"],
          "Settings shortcut mode selector must default to Hold or double-tap even when denied.");
    check([[general.shortcutModePopup accessibilityLabel] isEqualToString:@"Activation"],
          "Shortcut mode selector must expose an accessibility label.");
    check([general.autoPasteSwitch isKindOfClass:[NSSwitch class]] &&
          general.autoPasteSwitch.state == NSControlStateValueOn,
          "Settings Auto-Paste NSSwitch must default ON even when denied.");
    check([[general.shortcutKeycaps accessibilityLabel] isEqualToString:@"No toggle shortcut set"],
          "Optional toggle shortcut must start unset.");
    check(general.toggleShortcutClearButton.hidden,
          "Clear button must be hidden when no toggle shortcut is set.");
    check(!general.permissionsExpanded && general.permissionsDetailView.hidden,
          "Permission details start collapsed.");
    check([general.permissionsSummaryLabel.stringValue isEqualToString:@"3 permissions required"],
          "Collapsed summary counts missing enabled permissions.");
    check(!general.permissionsFixButton.hidden,
          "Collapsed missing permission summary must expose a visible Fix button.");
    check([general.permissionsDisclosureButton.accessibilityValue containsString:@"Collapsed"],
          "Disclosure exposes collapsed state to VoiceOver.");

    [general togglePermissionsDisclosure:nil];
    check(general.permissionsExpanded && !general.permissionsDetailView.hidden &&
          [general.permissionsDisclosureButton.accessibilityValue containsString:@"Expanded"],
          "Disclosure expands permission rows and updates VoiceOver state.");
    check(general.micBtn.hidden == NO && general.fnBtn.hidden == NO && general.axBtn.hidden == NO,
          "All three missing permission buttons must be visible when expanded.");
    check(general.appHelperView.hidden == NO,
          "Running app helper view must be visible when an enabled permission is missing.");

    /* Separate explicit actions call only their own helper. */
    [general requestMicAccess:dummySender];
    check(gRequestMicCalls == 1 && gRequestFnCalls == 0 && gPromptAXCalls == 0,
          "Mic Allow must only request Microphone access.");
    [general requestFnAccess:dummySender];
    check(gRequestFnCalls == 1 && gPromptAXCalls == 0,
          "Input Monitoring Allow must only request Input Monitoring access.");
    [general requestAccessibility:dummySender];
    check(gPromptAXCalls == 1,
          "Accessibility Allow must only prompt Accessibility.");

    /* Finder reveal selects the running bundle URL. */
    [general revealAppInFinder:dummySender];
    check(gRevealCalls == 1 && gLastRevealedURLs.count == 1,
          "Reveal in Finder must invoke activateFileViewerSelectingURLs with running app URL.");

    /* Explicit toggles: turning OFF does not prompt; turning ON while missing requests permission. */
    gPromptAXCalls = 0;
    gRequestFnCalls = 0;
    general.autoPasteSwitch.state = NSControlStateValueOff;
    [general autoPasteToggled:general.autoPasteSwitch];
    check(tf_setting_auto_paste() == NO && gPromptAXCalls == 0,
          "Turning Auto-Paste OFF must save NO without prompting.");

    [general.shortcutKeyPopup selectItemWithTitle:@"Off"];
    [general shortcutKeyChanged:general.shortcutKeyPopup];
    check(tf_setting_dictation_key() == TF_DICTATION_KEY_OFF && gRequestFnCalls == 0,
          "Selecting Off must save OFF without prompting.");
    check(general.appHelperView.hidden == YES,
          "App helper view should hide when dictation key and Auto-Paste are off.");

    [general.shortcutModePopup selectItemWithTitle:@"Hold"];
    [general shortcutModeChanged:general.shortcutModePopup];
    check(tf_setting_double_tap_enabled() == NO && gRequestFnCalls == 0,
          "Selecting Hold must save double-tap OFF without prompting.");
    [general.shortcutModePopup selectItemWithTitle:@"Hold or double-tap"];
    [general shortcutModeChanged:general.shortcutModePopup];
    check(tf_setting_double_tap_enabled() == YES,
          "Selecting Hold or double-tap must persist double-tap ON.");

    [general.shortcutSidePopup selectItemWithTitle:@"Left"];
    [general shortcutSideChanged:general.shortcutSidePopup];
    [general.shortcutKeyPopup selectItemWithTitle:@"Option (⌥)"];
    [general shortcutKeyChanged:general.shortcutKeyPopup];
    check(tf_setting_dictation_key() == TF_DICTATION_KEY_LEFT_OPTION && gRequestFnCalls == 1,
          "Selecting Left Option must save it and request Input Monitoring when missing.");

    general.autoPasteSwitch.state = NSControlStateValueOn;
    [general autoPasteToggled:general.autoPasteSwitch];
    check(tf_setting_auto_paste() == YES && gPromptAXCalls == 1,
          "Turning Auto-Paste ON while missing must save YES and prompt Accessibility.");

    [general.shortcutSidePopup selectItemWithTitle:@"Right"];
    [general shortcutSideChanged:general.shortcutSidePopup];
    [general.shortcutKeyPopup selectItemWithTitle:@"Fn (Globe)"];
    [general shortcutKeyChanged:general.shortcutKeyPopup];
    check(tf_setting_dictation_key() == TF_DICTATION_KEY_FN && gRequestFnCalls == 2,
          "Selecting Fn must save it and request Input Monitoring when missing.");
    [general.shortcutKeyPopup selectItemWithTitle:@"Option (⌥)"];
    [general shortcutKeyChanged:general.shortcutKeyPopup];
    check(tf_setting_dictation_key() == TF_DICTATION_KEY_RIGHT_OPTION && gRequestFnCalls == 3,
          "Selecting Right Option while missing must save it and request Input Monitoring.");

    /* Optional toggle shortcut recording: Esc cancel, validation, save/display/clear, conflict revert. */
    gTestToggleRegisterCalls = 0;
    [general toggleShortcutRecordClicked:nil];
    check(general.recordingToggleShortcut &&
          [general.shortcutKeycaps.accessibilityLabel containsString:@"Recording"],
          "Record must enter recording mode.");
    [general handleToggleShortcutKeyCode:kVK_Escape carbonModifiers:0];
    check(!general.recordingToggleShortcut && tf_toggle_shortcut_is_none(tf_setting_toggle_shortcut()) &&
          [general.toggleShortcutFeedbackLabel.stringValue containsString:@"cancelled"],
          "Esc while recording cancels without setting a combo.");

    [general toggleShortcutRecordClicked:nil];
    [general handleToggleShortcutKeyCode:kVK_ANSI_A carbonModifiers:0];
    check(general.recordingToggleShortcut && tf_toggle_shortcut_is_none(tf_setting_toggle_shortcut()) &&
          [general.toggleShortcutFeedbackLabel.stringValue containsString:@"⌃⌥⇧⌘"],
          "Bare letter must be rejected with clear inline feedback.");
    [general handleToggleShortcutKeyCode:kVK_Escape carbonModifiers:0];

    [general toggleShortcutRecordClicked:nil];
    [general handleToggleShortcutKeyCode:kVK_Space carbonModifiers:(uint32_t)(controlKey | shiftKey)];
    check(!general.recordingToggleShortcut && gTestToggleRegisterCalls == 1 &&
          gTestLastToggleKeycode == kVK_Space &&
          gTestLastToggleModifiers == (uint32_t)(controlKey | shiftKey),
          "Recording Control+Shift+Space must register through the Carbon helper.");
    TinyFlowToggleShortcut recorded = tf_setting_toggle_shortcut();
    check(recorded.keycode == kVK_Space &&
          recorded.modifiers == (uint32_t)(controlKey | shiftKey),
          "Recorded toggle combo must persist in NSUserDefaults.");
    check([general.shortcutKeycaps.accessibilityLabel containsString:@"Control Shift Space"] &&
          !general.toggleShortcutClearButton.hidden,
          "Saved combo must show keycaps/accessibility and reveal Clear.");
    check([general.toggleShortcutFeedbackLabel.stringValue containsString:@"⌃⇧Space"],
          "Saving combo must show inline feedback.");
    [gSettings refreshAll];
    check([general.shortcutKeycaps.accessibilityLabel containsString:@"Control Shift Space"],
          "Refresh must preserve recorded combo display.");

    [general toggleShortcutRecordClicked:nil];
    [general handleToggleShortcutKeyCode:kVK_Escape carbonModifiers:0];
    check(tf_toggle_shortcut_equal(tf_setting_toggle_shortcut(), recorded),
          "Esc while recording must preserve an existing combo.");

    gTestToggleRegisterSucceeds = NO;
    gTestToggleError = @"Shortcut ⌘K unavailable or already in use (OSStatus -9878).";
    [general toggleShortcutRecordClicked:nil];
    [general handleToggleShortcutKeyCode:kVK_ANSI_K carbonModifiers:cmdKey];
    check(!general.recordingToggleShortcut,
          "Conflict ends recording mode.");
    check(tf_toggle_shortcut_equal(tf_setting_toggle_shortcut(), recorded),
          "Conflict must revert preference to the previous combo.");
    check([general.shortcutKeycaps.accessibilityLabel containsString:@"Control Shift Space"] &&
          [general.toggleShortcutFeedbackLabel.stringValue containsString:@"unavailable"],
          "Conflict must revert display and show clear inline feedback.");
    gTestToggleRegisterSucceeds = YES;
    gTestToggleError = nil;

    [general toggleShortcutClearClicked:nil];
    check(tf_toggle_shortcut_is_none(tf_setting_toggle_shortcut()) &&
          gTestLastToggleKeycode == -1 && gTestLastToggleModifiers == 0,
          "Clear must unregister and clear the preference.");
    check([general.shortcutKeycaps.accessibilityLabel containsString:@"No toggle shortcut set"] &&
          general.toggleShortcutClearButton.hidden,
          "Clear must update keycaps and hide Clear.");
    check([general.toggleShortcutFeedbackLabel.stringValue containsString:@"cleared"],
          "Clear must show inline feedback.");

    /* When ready and saved OFF, switches remain OFF and buttons/helper hide. */
    gTestAXReady = YES;
    gTestAXTrusted = YES;
    gTestFnReady = YES;
    gTestFnListenGranted = YES;
    gTestMicStatus = AVAuthorizationStatusAuthorized;
    tf_set_pref_auto_paste(NO);
    tf_set_pref_dictation_key(TF_DICTATION_KEY_OFF);
    [gSettings refreshAll];
    check(general.autoPasteSwitch.state == NSControlStateValueOff && general.axBtn.hidden == YES,
          "Ready AX with saved NO keeps switch OFF and hides Allow button.");
    check([general.shortcutKeyPopup.titleOfSelectedItem isEqualToString:@"Off"] &&
          general.fnBtn.hidden == YES,
          "Ready modifier key Off keeps selector Off and hides Allow button.");
    check(general.micBtn.hidden == YES && general.appHelperView.hidden == YES &&
          general.permissionsFixButton.hidden == YES &&
          [general.permissionsSummaryLabel.stringValue isEqualToString:@"All permissions granted"],
          "When all three permissions are genuinely granted (even with shortcuts OFF), summary says All permissions granted.");

    gTestFnReady = NO;
    gTestFnListenGranted = NO;
    gTestAXReady = NO;
    gTestAXTrusted = NO;
    [gSettings refreshPermissions];
    check(general.micBtn.hidden == YES && general.appHelperView.hidden == YES &&
          general.permissionsFixButton.hidden == YES &&
          [general.permissionsSummaryLabel.stringValue isEqualToString:@"Ready"],
          "Authorized mic with optional services off and ungranted must not say All permissions granted.");

    /* Granular state distinctions: Input Monitoring listener inactive vs blocked; post-only vs mismatch vs full ready. */
    tf_set_pref_dictation_key(TF_DICTATION_KEY_RIGHT_OPTION);
    tf_set_pref_auto_paste(YES);
    gTestFnListenGranted = YES;
    gTestFnReady = NO;
    gTestAXReady = NO;
    gTestAXTrusted = YES;
    [gSettings refreshPermissions];
    check([general.fnStatus.stringValue isEqualToString:@"Listener inactive"] &&
          [general.fnBtn.title isEqualToString:@"Retry"] && !general.fnBtn.hidden &&
          [general.fnStatus.toolTip containsString:@"Right Option"],
          "Input Monitoring preflight allowed with inactive tap must show Listener inactive, Retry, and configured key.");
    check([general.axStatus.stringValue isEqualToString:@"Event post blocked"] &&
          [general.axBtn.title isEqualToString:@"Repair…"] && !general.axBtn.hidden,
          "AX trusted with post-event denied must show Event post blocked and Repair.");
    check(!general.appHelperView.hidden && !general.permissionsFixButton.hidden &&
          [general.permissionsSummaryLabel.stringValue isEqualToString:@"2 permissions required"],
          "Helper view and Fix button must stay visible on mismatch or listener failure.");

    gTestFnReady = YES;
    gTestAXReady = YES;
    gTestAXTrusted = NO;
    [gSettings refreshPermissions];
    check(general.fnBtn.hidden == YES && [general.fnStatus.stringValue isEqualToString:@"Ready"],
          "Active modifier listener must hide Input Monitoring repair button.");
    check([general.axStatus.stringValue isEqualToString:@"Focus check off"] &&
          [general.axBtn.title isEqualToString:@"Focus Check…"] && !general.axBtn.hidden &&
          [general.permissionsSummaryLabel.stringValue isEqualToString:@"Accessibility permission required"] &&
          !general.permissionsFixButton.hidden,
          "Single missing Accessibility must name it in summary and show Fix.");

    gTestAXTrusted = YES;
    [gSettings refreshPermissions];
    check(general.axBtn.hidden == YES && general.appHelperView.hidden == YES &&
          general.permissionsFixButton.hidden == YES &&
          [general.permissionsSummaryLabel.stringValue isEqualToString:@"All permissions granted"],
          "Fully granted Mic, Input Monitoring, and Auto-Paste must show All permissions granted and hide Fix.");

    /* Explicit Relaunch action delegates to tf_relaunch_app(). */
    [general relaunchApp:dummySender];
    check(gRelaunchCalls == 1, "Settings Restart button must invoke tf_relaunch_app.");

    /* Setup separate explicit actions and denied mic opening Microphone privacy pane. */
    reset_env();
    gTestMicStatus = AVAuthorizationStatusDenied;
    gTestFnReady = NO;
    gTestAXReady = NO;
    tf_show_setup();
    check(gSetup != nil, "Setup controller should initialize.");
    [gSetup requestMicAccess:dummySender];
    check(gOpenedURLCount == 1 && [gLastOpenedURL containsString:@"Privacy_Microphone"],
          "Denied mic action in Setup must open Privacy_Microphone URL.");
    [gSetup requestFnAccess:dummySender];
    check(gRequestFnCalls == 1, "Setup Input Monitoring Allow must invoke tf_request_fn_access.");
    [gSetup requestAccessibility:dummySender];
    check(gPromptAXCalls == 1, "Setup Accessibility Allow must invoke tf_prompt_accessibility.");
    [gSetup revealAppInFinder:dummySender];
    check(gRevealCalls == 1 && gLastRevealedURLs.count == 1,
          "Setup Reveal in Finder must invoke activateFileViewerSelectingURLs.");
    [gSetup relaunchApp:dummySender];
    check(gRelaunchCalls == 1, "Setup Restart button must invoke tf_relaunch_app.");
}

static void test_settings_redesign_states_menu_and_polling(void) {
    reset_env();
    gTestMicStatus = AVAuthorizationStatusAuthorized;
    gTestFnReady = YES;
    gTestFnListenGranted = YES;
    gTestAXReady = YES;
    gTestAXTrusted = YES;
    tf_show_settings();

    // Sidebar pages only for real features.
    NSArray<TFSettingPageController *> *pages = gSettings.pageControllers;
    check(pages.count == 6, "Settings sidebar must have 6 pages.");
    NSArray<NSString *> *titles = @[@"General", @"Audio", @"History", @"Cleanup", @"Application", @"Integrations"];
    for (NSUInteger i = 0; i < pages.count; i++) {
        check([pages[i].title isEqualToString:titles[i]],
              "Settings sidebar pages must be General, Audio, History, Cleanup, Application, Integrations.");
        check(![pages[i].title isEqualToString:@"Vocabulary"],
              "Settings must not expose a Vocabulary page.");
    }

    TFSettingsGeneralPage *general = (TFSettingsGeneralPage *)[gSettings pageWithId:@"general"];
    check(general != nil, "General page must be available.");

    // Keycaps accessibility and keyboard navigation loop.
    check([general.shortcutKeycaps.accessibilityLabel isEqualToString:@"No toggle shortcut set"],
          "Unset toggle shortcut keycaps must expose accessible label.");
    check(gSettings.window.initialFirstResponder == gSettings.searchField &&
          gSettings.searchField.nextKeyView == gSettings.pageTable &&
          gSettings.pageTable.nextKeyView == gSettings.footerMenuButton &&
          gSettings.footerMenuButton.nextKeyView != nil,
          "Settings window must configure a closed key-view loop starting at Search.");

    // Idle state: no Ready copy, Start Dictation with disabled Copy Last beside it.
    check([general.toggleButton.title isEqualToString:@"Start Dictation"] && general.toggleButton.enabled &&
          general.liveStatusLabel.hidden,
          "Idle Settings dictation row must show Start Dictation with no idle status copy.");
    check([general.lastCopyButton.title isEqualToString:@"Copy Last"] &&
          [general.lastCopyButton.accessibilityLabel isEqualToString:@"Copy last transcript"] &&
          !general.lastCopyButton.enabled,
          "Copy Last button must sit beside Start Dictation, be labelled, and stay disabled without a transcript.");

    gTestHasLastTranscript = YES;
    [gSettings refreshLiveStatus];
    check(general.lastCopyButton.enabled, "Copy Last must enable when a last transcript exists.");
    [general copyLastTranscriptClicked:nil];
    check(gTestCopyLastCalls == 1 && !general.liveStatusLabel.hidden &&
          [general.liveStatusLabel.stringValue isEqualToString:@"Copied — press ⌘V."],
          "Copy Last button must copy the last transcript and show Copied — press ⌘V.");
    gTestHasLastTranscript = NO;
    gTestCopyLastCalls = 0;
    [general refreshDictationControls];
    check(!general.lastCopyButton.enabled, "Copy Last disables again when no transcript is cached.");

    // Listening / Transcribing / Error states (no duplicated error text).
    gLastStatus = TF_RECORDING;
    gLastDetail = @"";
    [gSettings refreshLiveStatus];
    check([general.toggleButton.title isEqualToString:@"Stop Dictation"] && general.toggleButton.enabled &&
          !general.liveStatusLabel.hidden && [general.liveStatusLabel.stringValue containsString:@"Listening"],
          "Recording state switches button to Stop Dictation and shows Listening.");

    gLastStatus = TF_TRANSCRIBING;
    gLastDetail = @"";
    [gSettings refreshLiveStatus];
    check([general.toggleButton.title isEqualToString:@"Transcribing…"] && !general.toggleButton.enabled &&
          general.liveStatusLabel.hidden,
          "Transcribing state disables button and does not duplicate Transcribing text.");

    gLastStatus = TF_MICROPHONE_ERROR;
    gLastDetail = @"Microphone disconnected";
    [gSettings refreshLiveStatus];
    check([general.toggleButton.title isEqualToString:@"Start Dictation"] && general.toggleButton.enabled &&
          [general.liveStatusLabel.stringValue isEqualToString:@"Microphone disconnected"],
          "Error state shows detail once without repeating generic error title.");

    gLastStatus = TF_DONE;
    gLastDetail = @"Copied — press ⌘V (auto-paste is off).";
    [gSettings refreshLiveStatus];
    check([general.liveStatusLabel.stringValue isEqualToString:@"Copied — press ⌘V (auto-paste is off)."],
          "Settings live status must surface the copy-fallback Copied — press ⌘V message.");

    // Ellipsis menu items include guided setup, manual refresh, diagnostics, reveal, privacy panes, restart, About.
    NSMenu *more = [gSettings buildMoreMenu];
    NSMutableArray<NSString *> *menuTitles = [NSMutableArray array];
    for (NSMenuItem *mi in more.itemArray) {
        if (!mi.isSeparatorItem) [menuTitles addObject:mi.title];
    }
    check([menuTitles containsObject:@"Guided Setup…"] &&
          [menuTitles containsObject:@"Refresh Status"] &&
          [menuTitles containsObject:@"Copy Diagnostics"] &&
          [menuTitles containsObject:@"Reveal Running App in Finder"] &&
          [menuTitles containsObject:@"Open Microphone Settings…"] &&
          [menuTitles containsObject:@"Open Input Monitoring Settings…"] &&
          [menuTitles containsObject:@"Open Accessibility Settings…"] &&
          [menuTitles containsObject:@"Restart TinyFlow"] &&
          [menuTitles containsObject:@"About TinyFlow"],
          "More ellipsis menu must expose Guided Setup, all secondary actions, and About.");

    // Bounded quiet permission polling: inactive when all ready & collapsed, active when pending, stops when exhausted.
    gTestSettingsVisible = YES;
    [gSettings refreshPermissions];
    check(general.permissionPollTimer == nil, "No polling timer when visible, collapsed, and all permissions ready.");

    gTestMicStatus = AVAuthorizationStatusDenied;
    [general resetPermissionPollBudget];
    [gSettings refreshPermissions];
    check(general.permissionPollTimer != nil && general.permissionPollRemaining == kTFPermissionPollMaxTicks,
          "Quiet poll timer starts with bounded budget when an enabled permission is missing.");
    check([general.permissionsSummaryLabel.stringValue isEqualToString:@"Microphone permission required"] &&
          !general.permissionsFixButton.hidden,
          "Single missing Microphone must name it in summary and show Fix.");
    // Clicking Fix when a single permission is missing expands details and invokes that service's action.
    [general setPermissionsExpanded:NO animated:NO];
    [general fixPermissionsClicked:general.permissionsFixButton];
    check(general.permissionsExpanded && gOpenedURLCount == 1 &&
          [gLastOpenedURL containsString:@"Privacy_Microphone"],
          "Fix for single denied Microphone expands disclosure and opens Microphone settings.");

    NSUInteger promptsBefore = gPromptAXCalls + gRequestFnCalls + gRequestMicCalls;
    for (NSInteger i = 0; i < kTFPermissionPollMaxTicks; i++) {
        [general permissionPollTick];
    }
    check(general.permissionPollTimer == nil && general.permissionPollRemaining == 0 &&
          (gPromptAXCalls + gRequestFnCalls + gRequestMicCalls) == promptsBefore,
          "Quiet poll timer stops at budget exhaustion and never prompts for permissions.");

    // Expanding disclosure resets budget and polls; closing window stops timer immediately.
    [general setPermissionsExpanded:YES animated:NO];
    check(general.permissionPollTimer != nil, "Expanding permission disclosure restarts bounded quiet polling.");
    gTestMicStatus = AVAuthorizationStatusAuthorized;
    [general permissionPollTick];
    check([general.permissionsSummaryLabel.stringValue isEqualToString:@"All permissions granted"],
          "Quiet poll tick picks up newly granted permission automatically.");
    [gSettings windowWillClose:[NSNotification notificationWithName:NSWindowWillCloseNotification object:gSettings.window]];
    check(general.permissionPollTimer == nil, "Closing Settings window stops polling timer immediately.");
}

static void collect_text_values(NSView *view, NSMutableArray<NSString *> *out, BOOL includeHidden) {
    if (!includeHidden && view.hidden) return;
    if ([view isKindOfClass:[NSTextField class]]) {
        NSString *s = ((NSTextField *)view).stringValue;
        if (s.length > 0) [out addObject:s];
    } else if ([view isKindOfClass:[NSButton class]]) {
        NSString *t = ((NSButton *)view).title;
        if (t.length > 0) [out addObject:t];
    }
    for (NSView *sub in view.subviews) {
        collect_text_values(sub, out, includeHidden);
    }
}

static void test_setup_fn_and_paste_cleanup(void) {
    reset_env();
    gTestMicStatus = AVAuthorizationStatusAuthorized;
    gTestFnReady = NO;
    gTestFnListenGranted = NO;
    gTestAXReady = NO;
    gTestAXTrusted = NO;
    NSString *appPath = tf_running_app_path();

    tf_show_setup();
    [gSetup nextStep:nil];
    check(gSetup.step == TFSetupPractice, "Microphone advances to practice before permissions.");
    [gSetup nextStep:nil];
    check(gSetup.step == TFSetupAutoPaste, "Practice skip advances to Auto-Paste.");
    [gSetup nextStep:nil];
    check(gSetup.step == TFSetupFn, "Should navigate to dictation-key setup page.");
    check([gSetup.stepHeading.stringValue isEqualToString:@"Set up Right Option"],
          "Setup heading must name the configured Right Option shortcut.");

    /* Missing Input Monitoring: fallback prose and full path absent; repair hidden by default; primary + skip + continue visible. */
    NSMutableArray<NSString *> *fnAllText = [NSMutableArray array];
    collect_text_values(gSetup.pages[TFSetupFn], fnAllText, YES);
    NSString *fnJoined = [fnAllText componentsJoinedByString:@"\n"];
    check(![fnJoined containsString:@"⌃⇧Space"] && ![fnJoined containsString:@"menu bar"],
          "Dictation-key page must not include hard-coded fallback shortcut prose.");
    check([fnJoined containsString:@"Right Option"] && [fnJoined containsString:@"Double-tap"],
          "Dictation-key page must describe Right Option hold and double-tap.");
    check(appPath.length == 0 || ![fnJoined containsString:appPath],
          "Dictation-key page must not expose full running app path.");
    check(!gSetup.fnButton.hidden && [gSetup.fnButton.title isEqualToString:@"Allow Right Option Shortcut…"],
          "Missing Input Monitoring must keep primary Allow Right Option Shortcut action visible.");
    check(!gSetup.fnRepairToggle.hidden && gSetup.fnRepairToggle.state == NSControlStateValueOff &&
          [gSetup.fnRepairToggle.accessibilityValue isEqualToString:@"Collapsed"] &&
          gSetup.fnRepair.hidden,
          "Missing Input Monitoring must collapse troubleshooting disclosure and hide repair block by default.");
    check(!gSetup.skipButton.hidden && gSetup.nextButton.enabled &&
          [gSetup.nextButton.title isEqualToString:@"Continue without Right Option"],
          "Missing Input Monitoring must keep skip and Continue without Right Option working.");

    /* Primary action and disclosure recovery on dictation-key page. */
    [gSetup.fnButton performClick:nil];
    check(gRequestFnCalls == 1, "Primary Allow Right Option Shortcut button must invoke tf_request_fn_access.");
    [gSetup toggleFnRepair:gSetup.fnRepairToggle];
    check(gSetup.fnRepairExpanded && !gSetup.fnRepair.hidden &&
          gSetup.fnRepairToggle.state == NSControlStateValueOn &&
          [gSetup.fnRepairToggle.accessibilityValue isEqualToString:@"Expanded"],
          "Expanding Input Monitoring troubleshooting disclosure must reveal repair controls.");
    id dummySender = [NSObject new];
    [gSetup openInputMonitoring:dummySender];
    check(gOpenedURLCount == 1 && [gLastOpenedURL containsString:@"Privacy_ListenEvent"],
          "Input Monitoring recovery Open System Settings must open Input Monitoring pane.");
    [gSetup revealAppInFinder:dummySender];
    check(gRevealCalls == 1 && gLastRevealedURLs.count == 1,
          "Input Monitoring recovery Reveal in Finder must select running app.");

    /* Preflight allowed but listener inactive: Retry button and collapsed disclosure remain available. */
    gTestFnListenGranted = YES;
    gTestFnReady = NO;
    [gSetup toggleFnRepair:gSetup.fnRepairToggle];
    [gSetup refreshPermissions];
    check(!gSetup.fnButton.hidden && [gSetup.fnButton.title isEqualToString:@"Retry Right Option Shortcut"] &&
          !gSetup.fnRepairToggle.hidden && gSetup.fnRepair.hidden,
          "Inactive listener must show Retry button and keep troubleshooting collapsed by default.");

    /* Granted Input Monitoring: collapses and hides primary button, toggle, and repair block. */
    [gSetup toggleFnRepair:gSetup.fnRepairToggle];
    gTestFnReady = YES;
    [gSetup refreshPermissions];
    check(gSetup.fnButton.hidden && gSetup.fnRepairToggle.hidden && gSetup.fnRepair.hidden &&
          !gSetup.fnRepairExpanded && [gSetup.nextButton.title isEqualToString:@"Continue to Finish"],
          "Granted Input Monitoring must hide primary action and repair disclosure and reset expanded state.");

    /* Return to Auto-Paste page (missing). */
    [gSetup previousStep:nil];
    check(gSetup.step == TFSetupAutoPaste, "Should navigate to Auto-Paste setup page.");
    NSMutableArray<NSString *> *pasteAllText = [NSMutableArray array];
    collect_text_values(gSetup.pages[TFSetupAutoPaste], pasteAllText, YES);
    NSString *pasteJoined = [pasteAllText componentsJoinedByString:@"\n"];
    check(![pasteJoined containsString:@"Copy Last Transcript"] && ![pasteJoined containsString:@"menu bar"],
          "Auto-Paste page must not include Copy Last Transcript fallback prose.");
    check(appPath.length == 0 || ![pasteJoined containsString:appPath],
          "Auto-Paste page must not expose full running app path.");
    check(!gSetup.pasteButton.hidden && [gSetup.pasteButton.title isEqualToString:@"Allow Auto-Paste…"],
          "Missing Auto-Paste must keep primary Allow Auto-Paste action visible.");
    check(!gSetup.pasteRepairToggle.hidden && gSetup.pasteRepairToggle.state == NSControlStateValueOff &&
          [gSetup.pasteRepairToggle.accessibilityValue isEqualToString:@"Collapsed"] &&
          gSetup.pasteRepair.hidden,
          "Missing Auto-Paste must collapse troubleshooting disclosure and hide repair block by default.");
    check(!gSetup.skipButton.hidden && gSetup.nextButton.enabled &&
          [gSetup.nextButton.title isEqualToString:@"Continue without Auto-Paste"],
          "Missing Auto-Paste must keep skip and Continue without Auto-Paste working.");

    /* Primary action and disclosure recovery on Auto-Paste page. */
    [gSetup.pasteButton performClick:nil];
    check(gPromptAXCalls == 1, "Primary Allow Auto-Paste button must invoke tf_prompt_accessibility.");
    [gSetup togglePasteRepair:gSetup.pasteRepairToggle];
    check(gSetup.pasteRepairExpanded && !gSetup.pasteRepair.hidden &&
          gSetup.pasteRepairToggle.state == NSControlStateValueOn &&
          [gSetup.pasteRepairToggle.accessibilityValue isEqualToString:@"Expanded"],
          "Expanding Auto-Paste troubleshooting disclosure must reveal repair controls.");
    [gSetup openAccessibility:dummySender];
    check(gOpenedURLCount == 2 && [gLastOpenedURL containsString:@"Privacy_Accessibility"],
          "Auto-Paste recovery Open System Settings must open Accessibility pane.");

    /* Post ready, AX focus checks off: Allow Focus Checks + collapsed disclosure available. */
    [gSetup togglePasteRepair:gSetup.pasteRepairToggle];
    gTestAXReady = YES;
    gTestAXTrusted = NO;
    [gSetup refreshPermissions];
    check(!gSetup.pasteButton.hidden && [gSetup.pasteButton.title isEqualToString:@"Allow Focus Checks…"] &&
          !gSetup.pasteRepairToggle.hidden && gSetup.pasteRepair.hidden,
          "Focus-check-missing state must show Allow Focus Checks and keep repair collapsed by default.");

    /* Both granted: collapses and hides primary action, toggle, and repair block. */
    [gSetup togglePasteRepair:gSetup.pasteRepairToggle];
    gTestAXTrusted = YES;
    [gSetup refreshPermissions];
    check(gSetup.pasteButton.hidden && gSetup.pasteRepairToggle.hidden && gSetup.pasteRepair.hidden &&
          !gSetup.pasteRepairExpanded && [gSetup.nextButton.title isEqualToString:@"Set up Shortcut"],
          "Granted Auto-Paste must hide primary action and repair disclosure and reset expanded state.");

    /* Layout sanity: expanded missing pages fit inside default setup window height (380pt). */
    gTestFnReady = NO;
    gTestFnListenGranted = NO;
    gTestAXReady = NO;
    gTestAXTrusted = NO;
    [gSetup refreshPermissions];
    [gSetup showStep:TFSetupFn];
    [gSetup toggleFnRepair:gSetup.fnRepairToggle];
    [gSetup.window.contentView layoutSubtreeIfNeeded];
    check([gSetup.pages[TFSetupFn] fittingSize].height <= 226.0,
          "Expanded dictation-key page must fit comfortably inside setup window without clipping.");
    [gSetup showStep:TFSetupAutoPaste];
    [gSetup togglePasteRepair:gSetup.pasteRepairToggle];
    [gSetup.window.contentView layoutSubtreeIfNeeded];
    check([gSetup.pages[TFSetupAutoPaste] fittingSize].height <= 226.0,
          "Expanded Auto-Paste page must fit comfortably inside setup window without clipping.");

    /* Closing and reopening setup resets disclosures to collapsed; disabled toggles hide controls. */
    [gSetup finishSetup:nil];
    tf_set_pref_dictation_key(TF_DICTATION_KEY_OFF);
    tf_set_pref_auto_paste(NO);
    tf_show_setup();
    check(!gSetup.fnRepairExpanded && !gSetup.pasteRepairExpanded,
          "Reopening setup must reset repair disclosures to collapsed.");
    [gSetup nextStep:nil];
    check(gSetup.step == TFSetupPractice, "Reopened setup advances to practice first.");
    [gSetup nextStep:nil];
    check(gSetup.step == TFSetupAutoPaste &&
          gSetup.pasteButton.hidden && gSetup.pasteRepairToggle.hidden && gSetup.pasteRepair.hidden,
          "Disabled Auto-Paste hides primary button, toggle, and repair block.");
    [gSetup nextStep:nil];
    check(gSetup.step == TFSetupFn &&
          gSetup.fnButton.hidden && gSetup.fnRepairToggle.hidden && gSetup.fnRepair.hidden &&
          [gSetup.fnStatus.stringValue containsString:@"off"] &&
          [gSetup.stepHeading.stringValue isEqualToString:@"Set up dictation key"],
          "Disabled dictation key hides primary button, toggle, and repair block and shows off.");
}

static void test_launch_at_login_and_duplicate_warning(void) {
    reset_env();
    check(tf_setting_launch_at_login() == NO, "Launch at Login preference must default off.");
    tf_show_settings();
    TFSettingsApplicationPage *app = (TFSettingsApplicationPage *)[gSettings pageWithId:@"application"];
    TFSettingsGeneralPage *general = (TFSettingsGeneralPage *)[gSettings pageWithId:@"general"];
    check(app != nil && general != nil, "Application and General pages must exist.");
    check([app.launchAtLoginSwitch isKindOfClass:[NSSwitch class]] &&
          app.launchAtLoginSwitch.state == NSControlStateValueOff,
          "Settings Launch at Login NSSwitch must default off.");
    check([[app.launchAtLoginSwitch accessibilityLabel] isEqualToString:@"Launch at Login"] &&
          app.launchAtLoginSwitch.toolTip.length > 0,
          "Launch at Login switch must expose an accessibility label and tooltip.");
    check(app.launchAtLoginFeedbackLabel.hidden && general.duplicateWarningLabel.hidden,
          "Launch at Login feedback and duplicate warning start hidden.");
    check(gTestLaunchAtLoginRegisterCalls == 0 && gTestLaunchAtLoginUnregisterCalls == 0,
          "Opening Settings must not register or unregister login items.");

    app.launchAtLoginSwitch.state = NSControlStateValueOn;
    [app launchAtLoginToggled:app.launchAtLoginSwitch];
    check(gTestLaunchAtLoginRegisterCalls == 1 &&
          gTestLaunchAtLoginStatus == SMAppServiceStatusEnabled &&
          tf_setting_launch_at_login() == YES &&
          app.launchAtLoginSwitch.state == NSControlStateValueOn &&
          !app.launchAtLoginFeedbackLabel.hidden &&
          [app.launchAtLoginFeedbackLabel.stringValue containsString:@"launch at login"],
          "Enabling Launch at Login registers the main app and persists the preference.");

    app.launchAtLoginSwitch.state = NSControlStateValueOff;
    [app launchAtLoginToggled:app.launchAtLoginSwitch];
    check(gTestLaunchAtLoginUnregisterCalls == 1 &&
          gTestLaunchAtLoginStatus == SMAppServiceStatusNotRegistered &&
          tf_setting_launch_at_login() == NO &&
          app.launchAtLoginSwitch.state == NSControlStateValueOff &&
          [app.launchAtLoginFeedbackLabel.stringValue containsString:@"no longer"],
          "Disabling Launch at Login unregisters the main app and persists the preference.");

    gTestLaunchAtLoginRegisterResult = NO;
    gTestLaunchAtLoginError = [NSError errorWithDomain:@"Test" code:1
                                             userInfo:@{NSLocalizedDescriptionKey: @"Service unavailable"}];
    app.launchAtLoginSwitch.state = NSControlStateValueOn;
    [app launchAtLoginToggled:app.launchAtLoginSwitch];
    check(gTestLaunchAtLoginRegisterCalls == 2 &&
          gTestLaunchAtLoginStatus == SMAppServiceStatusNotRegistered &&
          tf_setting_launch_at_login() == NO &&
          app.launchAtLoginSwitch.state == NSControlStateValueOff &&
          !app.launchAtLoginFeedbackLabel.hidden &&
          [app.launchAtLoginFeedbackLabel.stringValue containsString:@"Could not enable Launch at Login"] &&
          [app.launchAtLoginFeedbackLabel.stringValue containsString:@"Service unavailable"],
          "Failed enable must revert the switch and show clear inline feedback.");
    gTestLaunchAtLoginRegisterResult = YES;
    gTestLaunchAtLoginError = nil;

    app.launchAtLoginSwitch.state = NSControlStateValueOn;
    [app launchAtLoginToggled:app.launchAtLoginSwitch];
    check(tf_setting_launch_at_login() == YES &&
          app.launchAtLoginSwitch.state == NSControlStateValueOn,
          "Retry after failure enables Launch at Login.");
    gTestLaunchAtLoginUnregisterResult = NO;
    gTestLaunchAtLoginError = [NSError errorWithDomain:@"Test" code:2
                                             userInfo:@{NSLocalizedDescriptionKey: @"Operation not permitted"}];
    app.launchAtLoginSwitch.state = NSControlStateValueOff;
    [app launchAtLoginToggled:app.launchAtLoginSwitch];
    check(gTestLaunchAtLoginStatus == SMAppServiceStatusEnabled &&
          tf_setting_launch_at_login() == YES &&
          app.launchAtLoginSwitch.state == NSControlStateValueOn &&
          [app.launchAtLoginFeedbackLabel.stringValue containsString:@"Could not disable Launch at Login"] &&
          [app.launchAtLoginFeedbackLabel.stringValue containsString:@"Operation not permitted"],
          "Failed disable must revert the switch on and show clear inline feedback.");
    gTestLaunchAtLoginUnregisterResult = YES;
    gTestLaunchAtLoginError = nil;

    reset_env();
    [TestSMAppService mainAppService].status = SMAppServiceStatusRequiresApproval;
    tf_show_settings();
    app = (TFSettingsApplicationPage *)[gSettings pageWithId:@"application"];
    check(app.launchAtLoginSwitch.state == NSControlStateValueOff &&
          tf_setting_launch_at_login() == NO &&
          !app.launchAtLoginFeedbackLabel.hidden &&
          [app.launchAtLoginFeedbackLabel.stringValue containsString:@"Approve TinyFlow"] &&
          [app.launchAtLoginFeedbackLabel.stringValue containsString:@"Login Items"],
          "Requires Approval status must be reflected on load with inline guidance.");

    app.launchAtLoginSwitch.state = NSControlStateValueOn;
    [app launchAtLoginToggled:app.launchAtLoginSwitch];
    check(gTestLaunchAtLoginRegisterCalls == 1 &&
          app.launchAtLoginSwitch.state == NSControlStateValueOff &&
          tf_setting_launch_at_login() == NO &&
          [app.launchAtLoginFeedbackLabel.stringValue containsString:@"Approve TinyFlow"],
          "Registration that still requires approval must revert the switch and explain the approval step.");

    reset_env();
    [TestSMAppService mainAppService].status = SMAppServiceStatusEnabled;
    tf_show_settings();
    app = (TFSettingsApplicationPage *)[gSettings pageWithId:@"application"];
    check(app.launchAtLoginSwitch.state == NSControlStateValueOn &&
          tf_setting_launch_at_login() == YES &&
          app.launchAtLoginFeedbackLabel.hidden,
          "Existing Enabled login item status must be reflected on load.");

    reset_env();
    tf_show_settings();
    general = (TFSettingsGeneralPage *)[gSettings pageWithId:@"general"];
    check(general.duplicateWarningLabel.hidden, "Single running instance must not show duplicate warning.");
    gTestDuplicateInstances = 1;
    [gSettings refreshAll];
    check(!general.duplicateWarningLabel.hidden &&
          [general.duplicateWarningLabel.stringValue containsString:@"Another TinyFlow is running"] &&
          [general.duplicateWarningLabel.stringValue containsString:@"Quit duplicate copies"],
          "Settings must warn when another TinyFlow instance is running.");
    gTestDuplicateInstances = 2;
    [gSettings refreshAll];
    check(!general.duplicateWarningLabel.hidden &&
          [general.duplicateWarningLabel.stringValue containsString:@"2 other TinyFlow copies"] &&
          [general.duplicateWarningLabel.stringValue containsString:@"double shortcuts"],
          "Settings duplicate warning must report multiple other copies.");
    gTestDuplicateInstances = 0;
    [gSettings refreshAll];
    check(general.duplicateWarningLabel.hidden,
          "Duplicate warning hides again when no other copies are running.");
}

static void test_sound_effects_setting_ui(void) {
    reset_env();
    tf_show_settings();
    TFSettingsApplicationPage *app = (TFSettingsApplicationPage *)[gSettings pageWithId:@"application"];
    TFSettingsGeneralPage *general = (TFSettingsGeneralPage *)[gSettings pageWithId:@"general"];
    check(app.soundEffectsSwitch != nil &&
          [app.soundEffectsSwitch isKindOfClass:[NSSwitch class]],
          "Settings must expose a Sound effects NSSwitch.");
    check(app.soundEffectsSwitch.state == NSControlStateValueOff &&
          tf_setting_sound_effects() == NO,
          "Sound effects switch must default OFF.");
    check([[app.soundEffectsSwitch accessibilityLabel] isEqualToString:@"Sound effects"] &&
          app.soundEffectsSwitch.toolTip.length > 0,
          "Sound effects switch must expose an accessibility label and tooltip.");

    NSMutableArray<NSString *> *allText = [NSMutableArray array];
    collect_text_values(general.view, allText, YES);
    collect_text_values(app.view, allText, YES);
    NSString *joined = [allText componentsJoinedByString:@"\n"];
    check([joined containsString:@"Sounds"],
          "Sounds row must live in the Application page.");

    NSUInteger promptsBefore = gPromptAXCalls + gRequestFnCalls + gRequestMicCalls;
    NSUInteger installsBefore = gInstallCalls;
    app.soundEffectsSwitch.state = NSControlStateValueOn;
    [app soundEffectsToggled:app.soundEffectsSwitch];
    check(tf_setting_sound_effects() == YES &&
          [[TestDefaults standardUserDefaults] boolForKey:@"com.tinyflow.soundEffects"] &&
          app.soundEffectsSwitch.state == NSControlStateValueOn,
          "Toggling Sound effects ON must persist and keep the switch ON.");
    check(gPromptAXCalls + gRequestFnCalls + gRequestMicCalls == promptsBefore &&
          gInstallCalls == installsBefore,
          "Toggling Sound effects must not trigger permissions, downloads, or dictation.");

    app.soundEffectsSwitch.state = NSControlStateValueOff;
    [app soundEffectsToggled:app.soundEffectsSwitch];
    check(tf_setting_sound_effects() == NO &&
          ![[TestDefaults standardUserDefaults] boolForKey:@"com.tinyflow.soundEffects"] &&
          app.soundEffectsSwitch.state == NSControlStateValueOff,
          "Toggling Sound effects OFF must persist and keep the switch OFF.");

    tf_set_pref_sound_effects(YES);
    check(app.soundEffectsSwitch.state == NSControlStateValueOn,
          "Programmatic sound preference change must sync the Settings switch ON.");
    tf_set_pref_sound_effects(NO);
    check(app.soundEffectsSwitch.state == NSControlStateValueOff,
          "Programmatic sound preference change must sync the Settings switch OFF.");
}

static void test_setup_shortcut_mode_copy(void) {
    reset_env();
    gTestMicStatus = AVAuthorizationStatusAuthorized;
    gTestFnReady = YES;
    gTestFnListenGranted = YES;
    tf_set_pref_shortcut_key_family(TFShortcutKeyFamilyCommand);
    tf_set_pref_shortcut_side(TFShortcutSideEither);
    tf_set_pref_shortcut_mode(TFShortcutModeDoubleTap);
    tf_show_setup();
    [gSetup nextStep:nil];
    [gSetup nextStep:nil];
    [gSetup nextStep:nil];
    check(gSetup.step == TFSetupFn &&
          [gSetup.stepHeading.stringValue isEqualToString:@"Set up Either Command"],
          "Setup heading must describe Either Command.");
    check([gSetup.fnInstructions.stringValue containsString:@"Double-tap Either Command"] &&
          ![gSetup.fnInstructions.stringValue containsString:@"Hold Either Command"],
          "Double-tap setup instructions must not mention hold.");
    [gSetup nextStep:nil];
    check(gSetup.step == TFSetupFinish &&
          [gSetup.finishShortcut.stringValue containsString:@"double-tap Either Command"] &&
          ![gSetup.finishShortcut.stringValue containsString:@"hold Either Command"],
          "Finish instructions must describe Double-tap Either Command.");

    tf_set_pref_shortcut_key_family(TFShortcutKeyFamilyOption);
    tf_set_pref_shortcut_side(TFShortcutSideLeft);
    tf_set_pref_shortcut_mode(TFShortcutModeHold);
    [gSetup previousStep:nil];
    [gSetup refreshPermissions];
    check(gSetup.step == TFSetupFn &&
          [gSetup.stepHeading.stringValue isEqualToString:@"Set up Left Option"] &&
          [gSetup.fnInstructions.stringValue containsString:@"Hold Left Option"] &&
          ![gSetup.fnInstructions.stringValue containsString:@"Double-tap"],
          "Hold-only setup instructions must not mention double-tap.");
    [gSetup nextStep:nil];
    [gSetup refreshPermissions];
    check([gSetup.finishShortcut.stringValue containsString:@"hold Left Option"] &&
          ![gSetup.finishShortcut.stringValue containsString:@"double-tap Left Option"],
          "Hold-only finish instructions must not mention double-tap.");
}

int main(void) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        Method mMakeKey = class_getInstanceMethod([NSWindow class], @selector(makeKeyAndOrderFront:));
        if (mMakeKey != NULL) method_setImplementation(mMakeKey, (IMP)test_noop_make_key);
        Method mVisible = class_getInstanceMethod([NSWindow class], @selector(isVisible));
        if (mVisible != NULL) method_setImplementation(mVisible, (IMP)test_setup_is_visible);
        Method mActivate = class_getInstanceMethod([NSApplication class], @selector(activate));
        if (mActivate != NULL) method_setImplementation(mActivate, (IMP)test_noop_activate);

        NSString *historyRoot = [NSTemporaryDirectory() stringByAppendingPathComponent:
            [NSString stringWithFormat:@"tinyflow-permissions-history-%@", [NSUUID UUID].UUIDString]];
        [[NSFileManager defaultManager] createDirectoryAtPath:historyRoot
                                  withIntermediateDirectories:YES
                                                   attributes:nil
                                                        error:nil];
        tf_history_set_storage_directory([NSURL fileURLWithPath:historyRoot isDirectory:YES]);

        test_defaults_independent_of_readiness();
        test_explicit_saved_off_preserved();
        test_guided_setup_and_reentry();
        test_onboarding_model_step_mandatory();
        test_setup_fn_and_paste_cleanup();
        test_isolated_practice_and_finish();
        test_setup_shortcut_mode_copy();
        test_language_download_keeps_active_language();
        test_actions_finder_reveal_and_explicit_toggles();
        test_settings_redesign_states_menu_and_polling();
        test_launch_at_login_and_duplicate_warning();
        test_sound_effects_setting_ui();

        tf_history_set_storage_directory(nil);
        [[NSFileManager defaultManager] removeItemAtPath:historyRoot error:nil];
        puts("Permissions, guided setup, isolated practice, language picker, and Settings redesign tests passed.");
    }
    return EXIT_SUCCESS;
}
