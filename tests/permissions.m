#import <ApplicationServices/ApplicationServices.h>
#import <AVFoundation/AVFoundation.h>
#import <AppKit/AppKit.h>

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
static NSString *gInstallCode = nil;
static void (^gInstallProgress)(double) = nil;
static void (^gInstallCompletion)(NSError *) = nil;

@interface TestDefaults : NSObject
@property (nonatomic, strong) NSMutableDictionary<NSString *, id> *store;
+ (instancetype)standardUserDefaults;
- (void)reset;
- (nullable id)objectForKey:(NSString *)key;
- (nullable NSString *)stringForKey:(NSString *)key;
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

@interface TestWorkspaceProxy : NSObject
+ (instancetype)sharedWorkspace;
- (BOOL)openURL:(NSURL *)url;
- (void)activateFileViewerSelectingURLs:(NSArray<NSURL *> *)fileURLs;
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

/* Contract stubs satisfied here instead of linking native/macos.m. */
NSArray<NSDictionary<NSString *, NSString *> *> *tf_microphone_options(void) { return @[]; }
NSString *tf_bundle_version_label(void) { return @"0.2.0 (2)"; }
NSString *tf_diagnostics_text(void) { return @"TinyFlow 0.2.0 (2)"; }
BOOL tf_copy_diagnostics_text(void) { return YES; }
void tf_request_dictation_toggle(void) {}
void tf_request_fn_access(void) { gRequestFnCalls++; }
BOOL tf_fn_access_ready(void) { return gTestFnReady; }
BOOL tf_fn_listen_access_granted(void) { return gTestFnListenGranted; }
BOOL tf_auto_paste_access_ready(void) { return gTestAXReady; }
BOOL tf_auto_paste_ax_trusted(void) { return gTestAXTrusted; }
void tf_prompt_accessibility(void) { gPromptAXCalls++; }
void tf_input_preferences_changed(void) { gInputPrefsChangedCalls++; }
void tf_relaunch_app(void) { gRelaunchCalls++; }
NSView *tf_vocabulary_settings_view(void) { return [[NSView alloc] initWithFrame:NSZeroRect]; }
NSView *tf_agent_settings_view(void) { return [[NSView alloc] initWithFrame:NSZeroRect]; }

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
#import "../native/interface.m"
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
    gInstallCode = nil;
    gInstallProgress = nil;
    gInstallCompletion = nil;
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
    check(tf_setting_fn_enabled() == YES, "Fn preference must default ON when unset and denied.");
    check(tf_setting_auto_paste() == YES, "Auto-paste preference must default ON when unset and denied.");
    check(tf_fn_access_ready() == NO, "Fn readiness remains NO when denied.");
    check(tf_auto_paste_access_ready() == NO, "Auto-paste readiness remains NO when denied.");

    gTestAXReady = YES;
    gTestFnReady = YES;
    check(tf_setting_fn_enabled() == YES, "Fn preference stays ON when unset and granted.");
    check(tf_setting_auto_paste() == YES, "Auto-paste preference stays ON when unset and granted.");
}

static void test_explicit_saved_off_preserved(void) {
    reset_env();
    TestDefaults *d = [TestDefaults standardUserDefaults];

    [d setBool:NO forKey:kTFPrefAutoPaste];
    [d setBool:NO forKey:kTFPrefFnEnabled];
    gTestAXReady = YES;
    gTestFnReady = YES;

    check(tf_setting_auto_paste() == NO, "Saved autoPaste=NO must stay OFF even when ready.");
    check(tf_setting_fn_enabled() == NO, "Saved fnEnabled=NO must stay OFF even when ready.");

    [d setBool:YES forKey:kTFPrefAutoPaste];
    [d setBool:YES forKey:kTFPrefFnEnabled];
    gTestAXReady = NO;
    gTestFnReady = NO;

    check(tf_setting_auto_paste() == YES, "Saved autoPaste=YES must stay ON even when denied.");
    check(tf_setting_fn_enabled() == YES, "Saved fnEnabled=YES must stay ON even when denied.");

    tf_set_pref_auto_paste(NO);
    check(tf_setting_auto_paste() == NO, "tf_set_pref_auto_paste(NO) must persist OFF.");
    check(gInputPrefsChangedCalls == 1, "tf_set_pref_auto_paste must notify tf_input_preferences_changed.");

    tf_set_pref_fn(NO);
    check(tf_setting_fn_enabled() == NO, "tf_set_pref_fn(NO) must persist OFF.");
    check(gInputPrefsChangedCalls == 2, "tf_set_pref_fn must notify tf_input_preferences_changed.");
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
    check(gSetup.step == TFSetupFn && gSetup.progressIndicator.doubleValue == 3.0 &&
          gSetup.backButton.enabled && [gSetup.fnStatus.stringValue containsString:@"required"],
          "Continue advances progress, enables Back, and shows missing Fn permission.");
    [gSetup previousStep:nil];
    check(gSetup.step == TFSetupMicrophone && gSetup.progressIndicator.doubleValue == 2.0,
          "Back returns to the prior setup step and progress.");
    [gSetup finishSetup:nil];
    check([defaults boolForKey:kTFPrefSetupCompleted], "Skip records dismissal.");
    gSetup = nil;
    gWindowShowCalls = 0;
    tf_show_setup_if_needed();
    check(gSetup == nil && gWindowShowCalls == 0, "Dismissed setup must not reopen on launch.");

    [defaults setBool:NO forKey:kTFPrefFnEnabled];
    [defaults setBool:NO forKey:kTFPrefAutoPaste];
    tf_show_setup();
    check(gSetup != nil && gSetup.step == TFSetupMicrophone,
          "Existing users can reopen setup explicitly.");
    [gSetup nextStep:nil];
    check(gSetup.fnButton.hidden, "Saved Fn Off must hide the permission prompt.");
    [gSetup nextStep:nil];
    check(gSetup.pasteButton.hidden, "Saved Auto-Paste Off must hide the permission prompt.");
    [gSetup nextStep:nil];
    check(gSetup.step == TFSetupPractice && gSetup.progressIndicator.doubleValue == 5.0 &&
          !gSetup.toggleButton.enabled,
          "Practice should direct users back if microphone access is missing.");
    [gSetup nextStep:nil];
    check(gSetup.step == TFSetupFinish && gSetup.progressIndicator.doubleValue == 6.0 &&
          gSetup.skipButton.hidden && gSetup.finishShortcut.hidden &&
          [gSetup.finishStatus.stringValue containsString:@"needs microphone access"],
          "Final step completes progress and does not suggest shortcuts when the microphone is blocked.");
    check(gPromptAXCalls == 0 && gRequestFnCalls == 0 && gRequestMicCalls == 0 &&
          !tf_setting_fn_enabled() && !tf_setting_auto_paste(),
          "Navigation preserves saved choices and never requests permission.");

    reset_env();
    [[TestDefaults standardUserDefaults] setBool:YES forKey:kTFPrefSetupCompleted];
    tf_show_setup_if_needed();
    check(gSetup == nil && gWindowShowCalls == 0,
          "Profiles that finished an earlier setup do not reopen when permissions are missing.");
}

static void test_isolated_practice_and_finish(void) {
    reset_env();
    gTestMicStatus = AVAuthorizationStatusAuthorized;
    tf_show_setup();
    gTestSetupVisible = YES;

    TFPracticeReceiver beforePractice = tf_capture_practice_receiver();
    check(beforePractice != nil, "Captures begun on setup steps remain isolated.");
    [gSetup nextStep:nil];
    [gSetup nextStep:nil];
    [gSetup nextStep:nil];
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
    check([gSetup.practiceView.string isEqualToString:@"A successful practice"] && gSetup.practiceSucceeded,
          "Successful isolated transcript completes practice.");
    [gSetup nextStep:nil];
    check(gSetup.step == TFSetupFinish && [gSetup.finishShortcut.stringValue containsString:@"⌃⇧Space"] &&
          ![gSetup.finishShortcut.stringValue containsString:@"Fn"] &&
          [gSetup.finishOutput.stringValue containsString:@"Copy Last Transcript"],
          "Final instructions offer shortcuts and manual paste when Fn and Auto-Paste are blocked.");
    gTestFnReady = YES;
    gTestAXReady = YES;
    [gSetup refreshPermissions];
    check([gSetup.finishShortcut.stringValue containsString:@"hold Fn"] &&
          [gSetup.finishOutput.stringValue containsString:@"appears at the cursor"],
          "Final instructions describe Hold Fn and Auto-Paste when both are ready.");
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
    check(![defaults boolForKey:kTFPrefSetupCompleted],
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
    [[TestDefaults standardUserDefaults] setBool:YES forKey:kTFPrefSetupCompleted];
    gEnInstalled = NO;
    tf_show_setup_if_needed();
    check(gSetup != nil && gSetup.step == TFSetupModel,
          "Completed setup reopens onboarding when the active model is missing.");
    reset_env();
    [[TestDefaults standardUserDefaults] setBool:YES forKey:kTFPrefSetupCompleted];
    gWindowShowCalls = 0;
    tf_show_setup_if_needed();
    check(gSetup == nil && gWindowShowCalls == 0,
          "Installed model with completed setup does not reopen onboarding.");
}

static void test_language_download_keeps_active_language(void) {
    reset_env();
    tf_show_setup();
    tf_show_settings();
    check(gInstallCalls == 0 && [tf_setting_language() isEqualToString:@"en"], "Launch keeps the default language.");
    check(gSettings.languagePopup.numberOfItems == 2 &&
          [gSettings.languagePopup itemTitleAtIndex:0].length > 0 &&
          [gSettings.languagePopup itemTitleAtIndex:1].length > 0,
          "Language pickers list every model variant.");
    [gSettings.languagePopup selectItemWithTitle:@"Chinese (Traditional)"];
    [gSettings languageChanged:gSettings.languagePopup];
    check(gInstallCalls == 0 && [tf_setting_language() isEqualToString:@"en"],
          "Browsing a language never downloads or activates it.");
    check(!gSettings.languageAccessoryRow.hidden && !gSettings.languageDownloadButton.hidden &&
          !gSetup.languageDownloadButton.hidden &&
          gSettings.languagePopup.selectedItem.image != nil &&
          [gSettings.languageStatusLabel.stringValue containsString:@"Not downloaded"] &&
          [gSetup.languageStatusLabel.stringValue containsString:@"Download size"] &&
          [gSetup.languagePopup.titleOfSelectedItem containsString:@"download"],
          "Both pickers mirror the pending selection and offer an explicit download with size.");
    check(gPromptAXCalls == 0 && gRequestFnCalls == 0 && gRequestMicCalls == 0,
          "Language selection never requests permissions.");

    [gSettings downloadLanguage:gSettings.languageDownloadButton];
    check(gInstallCalls == 1 && [gInstallCode isEqualToString:@"zh-Hant"] && !gSetup.languagePopup.enabled &&
          !gSettings.languagePopup.enabled && gSettings.languageProgressIndicator.indeterminate &&
          gSetup.languageProgressIndicator.indeterminate, "Download starts only on action and coordinates both windows.");
    gInstallProgress(0.5);
    check([gSetup.languageStatusLabel.stringValue containsString:@"50%"] &&
          [gSettings.languageStatusLabel.stringValue containsString:@"50%"],
          "Determinate progress is visible in both pickers.");
    gInstallCompletion([NSError errorWithDomain:@"Test" code:1 userInfo:nil]);
    check([tf_setting_language() isEqualToString:@"en"] &&
          [gSettings.languageDownloadButton.title isEqualToString:@"Retry Download"] &&
          [gSetup.languageDownloadButton.title isEqualToString:@"Retry Download"] &&
          gSettings.languageProgressIndicator.hidden && gSetup.languageProgressIndicator.hidden &&
          gSettings.languagePopup.enabled && gSetup.languagePopup.enabled,
          "An install failure preserves the current language and offers retry in both windows.");

    [gSetup downloadLanguage:gSetup.languageDownloadButton];
    check(gInstallCalls == 2 && [gInstallCode isEqualToString:@"zh-Hant"],
          "Retry starts a second install.");
    gModelInstalled = YES;
    gInstallCompletion(nil);
    check([tf_setting_language() isEqualToString:@"zh-Hant"] &&
          [gSettings.languagePopup.titleOfSelectedItem isEqualToString:@"Chinese (Traditional)"] &&
          [gSetup.languagePopup.titleOfSelectedItem containsString:@"installed"] &&
          gSettings.languageAccessoryRow.hidden && gSettings.languageDownloadButton.hidden &&
          gSetup.languageDownloadButton.hidden,
          "A successful install activates the requested script in both pickers.");

    [gSettings.languagePopup selectItemWithTitle:@"English"];
    [gSettings languageChanged:gSettings.languagePopup];
    check(gInstallCalls == 2 && [tf_setting_language() isEqualToString:@"en"] &&
          gSettings.languagePopup.selectedItem.image == nil &&
          gSettings.languageAccessoryRow.hidden,
          "Installed English has no qualifier or download icon and switches immediately without another download.");
}

static void test_actions_finder_reveal_and_explicit_toggles(void) {
    id dummySender = [NSObject new];
    reset_env();
    gTestMicStatus = AVAuthorizationStatusNotDetermined;
    gTestAXReady = NO;
    gTestFnReady = NO;

    /* Settings shows default-ON NSSwitch controls, collapsed disclosure summary, missing buttons, and Finder helper view. */
    tf_show_settings();
    check(gSettings != nil, "Settings controller should initialize.");
    check([gSettings.fnSwitch isKindOfClass:[NSSwitch class]] &&
          gSettings.fnSwitch.state == NSControlStateValueOn,
          "Settings Fn NSSwitch must default ON even when denied.");
    check([gSettings.autoPasteSwitch isKindOfClass:[NSSwitch class]] &&
          gSettings.autoPasteSwitch.state == NSControlStateValueOn,
          "Settings Auto-Paste NSSwitch must default ON even when denied.");
    check(!gSettings.permissionsExpanded && gSettings.permissionsDetailView.hidden,
          "Permission details start collapsed.");
    check([gSettings.permissionsSummaryLabel.stringValue isEqualToString:@"3 permissions required"],
          "Collapsed summary counts missing enabled permissions.");
    check(!gSettings.permissionsFixButton.hidden,
          "Collapsed missing permission summary must expose a visible Fix button.");
    check([gSettings.permissionsDisclosureButton.accessibilityValue containsString:@"Collapsed"],
          "Disclosure exposes collapsed state to VoiceOver.");

    [gSettings togglePermissionsDisclosure:nil];
    check(gSettings.permissionsExpanded && !gSettings.permissionsDetailView.hidden &&
          [gSettings.permissionsDisclosureButton.accessibilityValue containsString:@"Expanded"],
          "Disclosure expands permission rows and updates VoiceOver state.");
    check(gSettings.micBtn.hidden == NO && gSettings.fnBtn.hidden == NO && gSettings.axBtn.hidden == NO,
          "All three missing permission buttons must be visible when expanded.");
    check(gSettings.appHelperView.hidden == NO,
          "Running app helper view must be visible when an enabled permission is missing.");

    /* Separate explicit actions call only their own helper. */
    [gSettings requestMicAccess:dummySender];
    check(gRequestMicCalls == 1 && gRequestFnCalls == 0 && gPromptAXCalls == 0,
          "Mic Allow must only request Microphone access.");
    [gSettings requestFnAccess:dummySender];
    check(gRequestFnCalls == 1 && gPromptAXCalls == 0,
          "Fn Allow must only request Input Monitoring access.");
    [gSettings requestAccessibility:dummySender];
    check(gPromptAXCalls == 1,
          "Accessibility Allow must only prompt Accessibility.");

    /* Finder reveal selects the running bundle URL. */
    [gSettings revealAppInFinder:dummySender];
    check(gRevealCalls == 1 && gLastRevealedURLs.count == 1,
          "Reveal in Finder must invoke activateFileViewerSelectingURLs with running app URL.");

    /* Explicit toggles: turning OFF does not prompt; turning ON while missing requests permission. */
    gPromptAXCalls = 0;
    gRequestFnCalls = 0;
    gSettings.autoPasteSwitch.state = NSControlStateValueOff;
    [gSettings autoPasteToggled:gSettings.autoPasteSwitch];
    check(tf_setting_auto_paste() == NO && gPromptAXCalls == 0,
          "Turning Auto-Paste OFF must save NO without prompting.");

    gSettings.fnSwitch.state = NSControlStateValueOff;
    [gSettings fnToggled:gSettings.fnSwitch];
    check(tf_setting_fn_enabled() == NO && gRequestFnCalls == 0,
          "Turning Fn OFF must save NO without prompting.");
    check(gSettings.appHelperView.hidden == YES,
          "App helper view should hide when both Fn and Auto-Paste are off.");

    gSettings.autoPasteSwitch.state = NSControlStateValueOn;
    [gSettings autoPasteToggled:gSettings.autoPasteSwitch];
    check(tf_setting_auto_paste() == YES && gPromptAXCalls == 1,
          "Turning Auto-Paste ON while missing must save YES and prompt Accessibility.");

    gSettings.fnSwitch.state = NSControlStateValueOn;
    [gSettings fnToggled:gSettings.fnSwitch];
    check(tf_setting_fn_enabled() == YES && gRequestFnCalls == 1,
          "Turning Fn ON while missing must save YES and request Fn access.");

    /* When ready and saved OFF, switches remain OFF and buttons/helper hide. */
    gTestAXReady = YES;
    gTestAXTrusted = YES;
    gTestFnReady = YES;
    gTestFnListenGranted = YES;
    gTestMicStatus = AVAuthorizationStatusAuthorized;
    tf_set_pref_auto_paste(NO);
    tf_set_pref_fn(NO);
    [gSettings refreshAll];
    check(gSettings.autoPasteSwitch.state == NSControlStateValueOff && gSettings.axBtn.hidden == YES,
          "Ready AX with saved NO keeps switch OFF and hides Allow button.");
    check(gSettings.fnSwitch.state == NSControlStateValueOff && gSettings.fnBtn.hidden == YES,
          "Ready Fn with saved NO keeps switch OFF and hides Allow button.");
    check(gSettings.micBtn.hidden == YES && gSettings.appHelperView.hidden == YES &&
          gSettings.permissionsFixButton.hidden == YES &&
          [gSettings.permissionsSummaryLabel.stringValue isEqualToString:@"All permissions granted"],
          "When all three permissions are genuinely granted (even with toggles OFF), summary says All permissions granted.");

    gTestFnReady = NO;
    gTestFnListenGranted = NO;
    gTestAXReady = NO;
    gTestAXTrusted = NO;
    [gSettings refreshPermissions];
    check(gSettings.micBtn.hidden == YES && gSettings.appHelperView.hidden == YES &&
          gSettings.permissionsFixButton.hidden == YES &&
          [gSettings.permissionsSummaryLabel.stringValue isEqualToString:@"Ready"],
          "Authorized mic with optional services off and ungranted must not say All permissions granted.");

    /* Granular state distinctions: Fn listener inactive vs blocked; post-only vs mismatch vs full ready. */
    tf_set_pref_fn(YES);
    tf_set_pref_auto_paste(YES);
    gTestFnListenGranted = YES;
    gTestFnReady = NO;
    gTestAXReady = NO;
    gTestAXTrusted = YES;
    [gSettings refreshPermissions];
    check([gSettings.fnStatus.stringValue isEqualToString:@"Listener inactive"] &&
          [gSettings.fnBtn.title isEqualToString:@"Retry"] && !gSettings.fnBtn.hidden,
          "Fn preflight allowed with inactive tap must show Listener inactive and Retry.");
    check([gSettings.axStatus.stringValue isEqualToString:@"Event post blocked"] &&
          [gSettings.axBtn.title isEqualToString:@"Repair…"] && !gSettings.axBtn.hidden,
          "AX trusted with post-event denied must show Event post blocked and Repair.");
    check(!gSettings.appHelperView.hidden && !gSettings.permissionsFixButton.hidden &&
          [gSettings.permissionsSummaryLabel.stringValue isEqualToString:@"2 permissions required"],
          "Helper view and Fix button must stay visible on mismatch or listener failure.");

    gTestFnReady = YES;
    gTestAXReady = YES;
    gTestAXTrusted = NO;
    [gSettings refreshPermissions];
    check(gSettings.fnBtn.hidden == YES && [gSettings.fnStatus.stringValue isEqualToString:@"Ready"],
          "Active Fn listener must hide Fn repair button.");
    check([gSettings.axStatus.stringValue isEqualToString:@"Focus check off"] &&
          [gSettings.axBtn.title isEqualToString:@"Focus Check…"] && !gSettings.axBtn.hidden &&
          [gSettings.permissionsSummaryLabel.stringValue isEqualToString:@"Accessibility permission required"] &&
          !gSettings.permissionsFixButton.hidden,
          "Single missing Accessibility must name it in summary and show Fix.");

    gTestAXTrusted = YES;
    [gSettings refreshPermissions];
    check(gSettings.axBtn.hidden == YES && gSettings.appHelperView.hidden == YES &&
          gSettings.permissionsFixButton.hidden == YES &&
          [gSettings.permissionsSummaryLabel.stringValue isEqualToString:@"All permissions granted"],
          "Fully granted Mic, Fn, and Auto-Paste must show All permissions granted and hide Fix.");

    /* Explicit Relaunch action delegates to tf_relaunch_app(). */
    [gSettings relaunchApp:dummySender];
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
    check(gRequestFnCalls == 1, "Setup Fn Allow must invoke tf_request_fn_access.");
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

    // Toolbar tab labels & icons.
    NSArray<NSToolbarItem *> *items = gSettings.window.toolbar.items;
    check(items.count == 3, "Settings toolbar must have 3 tabs.");
    check([items[0].label isEqualToString:@"Dictation"] &&
          [items[1].label isEqualToString:@"Vocabulary"] &&
          [items[2].label isEqualToString:@"Integrations"],
          "Toolbar tabs must be labelled Dictation, Vocabulary, Integrations.");

    // Keycaps accessibility and keyboard navigation loop.
    check([gSettings.shortcutKeycaps.accessibilityLabel containsString:@"Control Shift Space"],
          "Shortcut keycaps must expose accessible label.");
    check(gSettings.window.initialFirstResponder == gSettings.languagePopup &&
          gSettings.languagePopup.nextKeyView != nil &&
          gSettings.moreButton.nextKeyView == gSettings.languagePopup,
          "Settings window must configure a closed key-view loop.");

    // Idle state: no Ready copy, single centered Start Dictation button.
    check([gSettings.toggleButton.title isEqualToString:@"Start Dictation"] && gSettings.toggleButton.enabled &&
          gSettings.liveStatusLabel.hidden,
          "Idle Settings dictation row must show Start Dictation with no idle status copy.");

    // Listening / Transcribing / Error states (no duplicated error text).
    gLastStatus = TF_RECORDING;
    gLastDetail = @"";
    [gSettings refreshLiveStatus];
    check([gSettings.toggleButton.title isEqualToString:@"Stop Dictation"] && gSettings.toggleButton.enabled &&
          !gSettings.liveStatusLabel.hidden && [gSettings.liveStatusLabel.stringValue containsString:@"Listening"],
          "Recording state switches button to Stop Dictation and shows Listening.");

    gLastStatus = TF_TRANSCRIBING;
    gLastDetail = @"";
    [gSettings refreshLiveStatus];
    check([gSettings.toggleButton.title isEqualToString:@"Transcribing…"] && !gSettings.toggleButton.enabled &&
          gSettings.liveStatusLabel.hidden,
          "Transcribing state disables button and does not duplicate Transcribing text.");

    gLastStatus = TF_MICROPHONE_ERROR;
    gLastDetail = @"Microphone disconnected";
    [gSettings refreshLiveStatus];
    check([gSettings.toggleButton.title isEqualToString:@"Start Dictation"] && gSettings.toggleButton.enabled &&
          [gSettings.liveStatusLabel.stringValue isEqualToString:@"Microphone disconnected"],
          "Error state shows detail once without repeating generic error title.");

    // Ellipsis menu items include guided setup, manual refresh, diagnostics, reveal, privacy panes, restart, About.
    NSMenu *more = [gSettings buildMoreMenu];
    NSMutableArray<NSString *> *titles = [NSMutableArray array];
    for (NSMenuItem *mi in more.itemArray) {
        if (!mi.isSeparatorItem) [titles addObject:mi.title];
    }
    check([titles containsObject:@"Guided Setup…"] &&
          [titles containsObject:@"Refresh Status"] &&
          [titles containsObject:@"Copy Diagnostics"] &&
          [titles containsObject:@"Reveal Running App in Finder"] &&
          [titles containsObject:@"Open Microphone Settings…"] &&
          [titles containsObject:@"Open Input Monitoring Settings…"] &&
          [titles containsObject:@"Open Accessibility Settings…"] &&
          [titles containsObject:@"Restart TinyFlow"] &&
          [titles containsObject:@"About TinyFlow"],
          "More ellipsis menu must expose Guided Setup, all secondary actions, and About.");

    // Bounded quiet permission polling: inactive when all ready & collapsed, active when pending, stops when exhausted.
    gTestSettingsVisible = YES;
    [gSettings refreshPermissions];
    check(gSettings.permissionPollTimer == nil, "No polling timer when visible, collapsed, and all permissions ready.");

    gTestMicStatus = AVAuthorizationStatusDenied;
    [gSettings resetPermissionPollBudget];
    [gSettings refreshPermissions];
    check(gSettings.permissionPollTimer != nil && gSettings.permissionPollRemaining == kTFPermissionPollMaxTicks,
          "Quiet poll timer starts with bounded budget when an enabled permission is missing.");
    check([gSettings.permissionsSummaryLabel.stringValue isEqualToString:@"Microphone permission required"] &&
          !gSettings.permissionsFixButton.hidden,
          "Single missing Microphone must name it in summary and show Fix.");
    // Clicking Fix when a single permission is missing expands details and invokes that service's action.
    [gSettings setPermissionsExpanded:NO animated:NO];
    [gSettings fixPermissionsClicked:gSettings.permissionsFixButton];
    check(gSettings.permissionsExpanded && gOpenedURLCount == 1 &&
          [gLastOpenedURL containsString:@"Privacy_Microphone"],
          "Fix for single denied Microphone expands disclosure and opens Microphone settings.");

    NSUInteger promptsBefore = gPromptAXCalls + gRequestFnCalls + gRequestMicCalls;
    for (NSInteger i = 0; i < kTFPermissionPollMaxTicks; i++) {
        [gSettings permissionPollTick];
    }
    check(gSettings.permissionPollTimer == nil && gSettings.permissionPollRemaining == 0 &&
          (gPromptAXCalls + gRequestFnCalls + gRequestMicCalls) == promptsBefore,
          "Quiet poll timer stops at budget exhaustion and never prompts for permissions.");

    // Expanding disclosure resets budget and polls; closing window stops timer immediately.
    [gSettings setPermissionsExpanded:YES animated:NO];
    check(gSettings.permissionPollTimer != nil, "Expanding permission disclosure restarts bounded quiet polling.");
    gTestMicStatus = AVAuthorizationStatusAuthorized;
    [gSettings permissionPollTick];
    check([gSettings.permissionsSummaryLabel.stringValue isEqualToString:@"All permissions granted"],
          "Quiet poll tick picks up newly granted permission automatically.");
    [gSettings windowWillClose:[NSNotification notificationWithName:NSWindowWillCloseNotification object:gSettings.window]];
    check(gSettings.permissionPollTimer == nil, "Closing Settings window stops polling timer immediately.");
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
    check(gSetup.step == TFSetupFn, "Should navigate to Fn setup page.");

    /* Missing Fn: fallback prose and full path absent; repair hidden by default; primary + skip + continue visible. */
    NSMutableArray<NSString *> *fnAllText = [NSMutableArray array];
    collect_text_values(gSetup.pages[TFSetupFn], fnAllText, YES);
    NSString *fnJoined = [fnAllText componentsJoinedByString:@"\n"];
    check(![fnJoined containsString:@"⌃⇧Space"] && ![fnJoined containsString:@"menu bar"],
          "Fn page must not include fallback shortcut prose.");
    check(appPath.length == 0 || ![fnJoined containsString:appPath],
          "Fn page must not expose full running app path.");
    check(!gSetup.fnButton.hidden && [gSetup.fnButton.title isEqualToString:@"Allow Fn Shortcut…"],
          "Missing Fn must keep primary Allow Fn Shortcut action visible.");
    check(!gSetup.fnRepairToggle.hidden && gSetup.fnRepairToggle.state == NSControlStateValueOff &&
          [gSetup.fnRepairToggle.accessibilityValue isEqualToString:@"Collapsed"] &&
          gSetup.fnRepair.hidden,
          "Missing Fn must collapse troubleshooting disclosure and hide repair block by default.");
    check(!gSetup.skipButton.hidden && gSetup.nextButton.enabled &&
          [gSetup.nextButton.title isEqualToString:@"Continue without Fn"],
          "Missing Fn must keep skip and Continue without Fn working.");

    /* Primary action and disclosure recovery on Fn page. */
    [gSetup.fnButton performClick:nil];
    check(gRequestFnCalls == 1, "Primary Allow Fn Shortcut button must invoke tf_request_fn_access.");
    [gSetup toggleFnRepair:gSetup.fnRepairToggle];
    check(gSetup.fnRepairExpanded && !gSetup.fnRepair.hidden &&
          gSetup.fnRepairToggle.state == NSControlStateValueOn &&
          [gSetup.fnRepairToggle.accessibilityValue isEqualToString:@"Expanded"],
          "Expanding Fn troubleshooting disclosure must reveal repair controls.");
    id dummySender = [NSObject new];
    [gSetup openInputMonitoring:dummySender];
    check(gOpenedURLCount == 1 && [gLastOpenedURL containsString:@"Privacy_ListenEvent"],
          "Fn recovery Open System Settings must open Input Monitoring pane.");
    [gSetup revealAppInFinder:dummySender];
    check(gRevealCalls == 1 && gLastRevealedURLs.count == 1,
          "Fn recovery Reveal in Finder must select running app.");

    /* Preflight allowed but listener inactive: Retry button and collapsed disclosure remain available. */
    gTestFnListenGranted = YES;
    gTestFnReady = NO;
    [gSetup toggleFnRepair:gSetup.fnRepairToggle];
    [gSetup refreshPermissions];
    check(!gSetup.fnButton.hidden && [gSetup.fnButton.title isEqualToString:@"Retry Fn Shortcut"] &&
          !gSetup.fnRepairToggle.hidden && gSetup.fnRepair.hidden,
          "Inactive Fn listener must show Retry button and keep troubleshooting collapsed by default.");

    /* Granted Fn: collapses and hides primary button, toggle, and repair block. */
    [gSetup toggleFnRepair:gSetup.fnRepairToggle];
    gTestFnReady = YES;
    [gSetup refreshPermissions];
    check(gSetup.fnButton.hidden && gSetup.fnRepairToggle.hidden && gSetup.fnRepair.hidden &&
          !gSetup.fnRepairExpanded && [gSetup.nextButton.title isEqualToString:@"Continue"],
          "Granted Fn must hide primary action and repair disclosure and reset expanded state.");

    /* Advance to Auto-Paste page (missing). */
    [gSetup nextStep:nil];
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
          !gSetup.pasteRepairExpanded && [gSetup.nextButton.title isEqualToString:@"Continue"],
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
          "Expanded Fn page must fit comfortably inside setup window without clipping.");
    [gSetup showStep:TFSetupAutoPaste];
    [gSetup togglePasteRepair:gSetup.pasteRepairToggle];
    [gSetup.window.contentView layoutSubtreeIfNeeded];
    check([gSetup.pages[TFSetupAutoPaste] fittingSize].height <= 226.0,
          "Expanded Auto-Paste page must fit comfortably inside setup window without clipping.");

    /* Closing and reopening setup resets disclosures to collapsed; disabled toggles hide controls. */
    [gSetup finishSetup:nil];
    tf_set_pref_fn(NO);
    tf_set_pref_auto_paste(NO);
    tf_show_setup();
    check(!gSetup.fnRepairExpanded && !gSetup.pasteRepairExpanded,
          "Reopening setup must reset repair disclosures to collapsed.");
    [gSetup nextStep:nil];
    check(gSetup.fnButton.hidden && gSetup.fnRepairToggle.hidden && gSetup.fnRepair.hidden,
          "Disabled Fn hides primary button, toggle, and repair block.");
    [gSetup nextStep:nil];
    check(gSetup.pasteButton.hidden && gSetup.pasteRepairToggle.hidden && gSetup.pasteRepair.hidden,
          "Disabled Auto-Paste hides primary button, toggle, and repair block.");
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

        test_defaults_independent_of_readiness();
        test_explicit_saved_off_preserved();
        test_guided_setup_and_reentry();
        test_onboarding_model_step_mandatory();
        test_setup_fn_and_paste_cleanup();
        test_isolated_practice_and_finish();
        test_language_download_keeps_active_language();
        test_actions_finder_reveal_and_explicit_toggles();
        test_settings_redesign_states_menu_and_polling();

        puts("Permissions, guided setup, isolated practice, language picker, and Settings redesign tests passed.");
    }
    return EXIT_SUCCESS;
}
