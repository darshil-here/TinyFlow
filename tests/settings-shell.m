#import <ApplicationServices/ApplicationServices.h>
#import <AVFoundation/AVFoundation.h>
#import <AppKit/AppKit.h>
#import <Carbon/Carbon.h>
#import <ServiceManagement/ServiceManagement.h>

#include <stdio.h>
#include <stdlib.h>
#include <time.h>
#import <objc/runtime.h>

#include "tinyflow-ui.h"
#include "tinyflow-models.h"

/*
 * Permission-free tests for the redesigned Settings shell:
 * - Sidebar pages, keyboard loop, Cmd+K search focus
 * - Cross-page search registry, grouped results, navigation/flash, clear
 * - Static English interface language row (no dropdown)
 * - Dock icon default/toggle, preference notification, activation policy helper
 * - Existing General/Audio/History/Cleanup/Application controls
 * - Vocabulary absent from pages, search, and menus
 */

static BOOL gTestAXReady = NO;
static BOOL gTestAXTrusted = NO;
static BOOL gTestFnReady = NO;
static BOOL gTestFnListenGranted = NO;
static AVAuthorizationStatus gTestMicStatus = AVAuthorizationStatusAuthorized;
static BOOL gTestMicRequestGrant = NO;
static NSUInteger gPromptAXCalls = 0;
static NSUInteger gRequestFnCalls = 0;
static NSUInteger gRequestMicCalls = 0;
static NSUInteger gInputPrefsChangedCalls = 0;
static NSUInteger gRelaunchCalls = 0;
static NSUInteger gWindowShowCalls = 0;
static BOOL gTestSettingsVisible = NO;
static BOOL gTestModelInstalled = NO;
static NSUInteger gInstallCalls = 0;
static BOOL gTestHasLastTranscript = NO;
static NSUInteger gTestCopyLastCalls = 0;
static NSUInteger gTestApplyDockIconCalls = 0;
static BOOL gTestToggleRegisterSucceeds = YES;
static BOOL gTestToggleRegistered = NO;
static NSUInteger gTestToggleRegisterCalls = 0;
static NSString *gTestToggleError = nil;
static SMAppServiceStatus gTestLaunchAtLoginStatus = SMAppServiceStatusNotRegistered;
static BOOL gTestLaunchAtLoginRegisterResult = YES;
static BOOL gTestLaunchAtLoginUnregisterResult = YES;
static NSUInteger gTestLaunchAtLoginRegisterCalls = 0;
static NSUInteger gTestLaunchAtLoginUnregisterCalls = 0;
static NSString *gTestLastOpenedURL = nil;
static NSInteger gTestLanguageCount = 2;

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
        if (error != NULL) *error = [NSError errorWithDomain:@"Test" code:1
                                                   userInfo:@{NSLocalizedDescriptionKey: @"Service unavailable"}];
        return NO;
    }
    if (self.status != SMAppServiceStatusRequiresApproval) self.status = SMAppServiceStatusEnabled;
    gTestLaunchAtLoginStatus = self.status;
    return YES;
}
- (BOOL)unregisterAndReturnError:(NSError **)error {
    gTestLaunchAtLoginUnregisterCalls++;
    if (!gTestLaunchAtLoginUnregisterResult) {
        if (error != NULL) *error = [NSError errorWithDomain:@"Test" code:2
                                                   userInfo:@{NSLocalizedDescriptionKey: @"Operation not permitted"}];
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
    gTestLastOpenedURL = url.absoluteString;
    return YES;
}
- (void)activateFileViewerSelectingURLs:(NSArray<NSURL *> *)fileURLs { (void)fileURLs; }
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
    if (gTestLanguageCount <= 2) {
        return @[
            @{@"code": @"en", @"name": @"English", @"bytes": @10000000},
            @{@"code": @"zh-Hant", @"name": @"Chinese (Traditional)", @"bytes": @42000000},
        ];
    }
    NSMutableArray<NSDictionary<NSString *, id> *> *languages =
        [NSMutableArray arrayWithCapacity:(NSUInteger)gTestLanguageCount];
    [languages addObject:@{@"code": @"en", @"name": @"English", @"bytes": @10000000}];
    for (NSInteger i = 1; i < gTestLanguageCount; i++) {
        [languages addObject:@{
            @"code": [NSString stringWithFormat:@"xx-%03ld", (long)i],
            @"name": [NSString stringWithFormat:@"Synthetic Language %03ld", (long)i],
            @"bytes": @(10000000 + i * 100000),
        }];
    }
    return [languages copy];
}

NSString *tf_model_canonical_language(NSString *code) {
    return [code caseInsensitiveCompare:@"zh-Hant"] == NSOrderedSame && code != nil ? @"zh-Hant" : @"en";
}

NSURL *tf_model_url_for_language(NSString *code) {
    if ([code isEqualToString:@"en"]) return [NSURL fileURLWithPath:@"/mock/model"];
    if (gTestModelInstalled && [code isEqualToString:@"zh-Hant"]) return [NSURL fileURLWithPath:@"/mock/model"];
    return nil;
}

void tf_model_install_language(NSString *code, void (^progress)(double), void (^completion)(NSError *)) {
    (void)code;
    (void)progress;
    gInstallCalls++;
    if (completion != nil) completion(nil);
}

void tf_model_migrate_legacy_default(void) {}

int32_t tf_asr_transcribe_pcm(const char *model_path, const char *language,
                              const char *context, const float *samples,
                              size_t sample_count, uint8_t *out, size_t capacity) {
    (void)model_path; (void)language; (void)context; (void)samples;
    (void)sample_count; (void)out; (void)capacity;
    return 0;
}

NSArray<NSDictionary<NSString *, NSString *> *> *tf_microphone_options(void) {
    return @[@{ @"uid": @"builtin", @"name": @"MacBook Microphone" }];
}

NSString *tf_bundle_version_label(void) { return @"0.2.0 (6)"; }
NSString *tf_diagnostics_text(void) { return @"TinyFlow 0.2.0 (6)"; }
BOOL tf_copy_diagnostics_text(void) { return YES; }
BOOL tf_has_last_transcript(void) { return gTestHasLastTranscript; }
BOOL tf_copy_last_transcript(void) {
    gTestCopyLastCalls++;
    return gTestHasLastTranscript;
}
void tf_request_dictation_toggle(void) {}
void tf_request_fn_access(void) { gRequestFnCalls++; }
BOOL tf_fn_access_ready(void) { return gTestFnReady; }
BOOL tf_fn_listen_access_granted(void) { return gTestFnListenGranted; }
BOOL tf_toggle_shortcut_try_register(int32_t keycode, uint32_t modifiers, NSString * _Nullable * _Nullable errorMessage) {
    gTestToggleRegisterCalls++;
    (void)modifiers;
    if (!gTestToggleRegisterSucceeds) {
        if (errorMessage != NULL) *errorMessage = gTestToggleError ?: @"Shortcut unavailable.";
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
NSInteger tf_duplicate_instance_count(void) { return 0; }
void tf_apply_dock_icon_preference(void) { gTestApplyDockIconCalls++; }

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
#import "../native/settings_general.m"
#import "../native/settings_audio.m"
#import "../native/settings_history.m"
#import "../native/settings_cleanup.m"
#import "../native/updates.m"
#import "../native/settings_application.m"
#import "../native/settings.m"
#import "../native/interface.m"
#undef SMAppService
#undef NSWorkspace
#undef AVCaptureDevice
#undef NSUserDefaults

static void check(BOOL condition, const char *message) {
    if (!condition) {
        fprintf(stderr, "FAIL: %s\n", message);
        exit(EXIT_FAILURE);
    }
}

static BOOL test_settings_is_visible(NSWindow *window, SEL command) {
    (void)command;
    return (window == gSettings.window && gTestSettingsVisible);
}

static void reset_env(void) {
    [[TestDefaults standardUserDefaults] reset];
    tf_history_clear_all();
    gTestAXReady = NO;
    gTestAXTrusted = NO;
    gTestFnReady = NO;
    gTestFnListenGranted = NO;
    gTestMicStatus = AVAuthorizationStatusAuthorized;
    gTestMicRequestGrant = NO;
    gPromptAXCalls = 0;
    gRequestFnCalls = 0;
    gRequestMicCalls = 0;
    gInputPrefsChangedCalls = 0;
    gRelaunchCalls = 0;
    gWindowShowCalls = 0;
    gTestSettingsVisible = NO;
    gTestModelInstalled = NO;
    gInstallCalls = 0;
    gTestHasLastTranscript = NO;
    gTestCopyLastCalls = 0;
    gTestApplyDockIconCalls = 0;
    gTestToggleRegisterSucceeds = YES;
    gTestToggleRegistered = NO;
    gTestToggleRegisterCalls = 0;
    gTestToggleError = nil;
    gTestLaunchAtLoginStatus = SMAppServiceStatusNotRegistered;
    gTestLaunchAtLoginRegisterResult = YES;
    gTestLaunchAtLoginUnregisterResult = YES;
    gTestLaunchAtLoginRegisterCalls = 0;
    gTestLaunchAtLoginUnregisterCalls = 0;
    gTestLastOpenedURL = nil;
    gTestLanguageCount = 2;
    [TestSMAppService mainAppService].status = SMAppServiceStatusNotRegistered;
    gLanguageCandidate = nil;
    gLanguageDownloading = NO;
    gLanguageProgress = -1;
    gLanguageError = nil;
    gSettings = nil;
}

static void collect_text_values(NSView *view, NSMutableArray<NSString *> *out) {
    if ([view isKindOfClass:[NSTextField class]]) {
        NSString *s = ((NSTextField *)view).stringValue;
        if (s.length > 0) [out addObject:s];
    } else if ([view isKindOfClass:[NSButton class]]) {
        NSString *t = ((NSButton *)view).title;
        if (t.length > 0) [out addObject:t];
    }
    for (NSView *sub in view.subviews) collect_text_values(sub, out);
}

static BOOL view_tree_contains(NSView *root, NSView *target) {
    if (root == target) return YES;
    for (NSView *sub in root.subviews) {
        if (view_tree_contains(sub, target)) return YES;
    }
    return NO;
}

static BOOL view_tree_contains_class(NSView *root, Class cls) {
    if ([root isKindOfClass:cls]) return YES;
    for (NSView *sub in root.subviews) {
        if (view_tree_contains_class(sub, cls)) return YES;
    }
    return NO;
}

static TFSettingSearchEntry *find_entry(TFSettingSearchRegistry *registry, NSString *pageId, NSString *title) {
    for (TFSettingSearchEntry *entry in [registry entries]) {
        if ([entry.pageId isEqualToString:pageId] && [entry.title isEqualToString:title]) return entry;
    }
    return nil;
}

static void test_shell_pages_search_and_static_english(void) {
    reset_env();
    tf_show_settings();
    check(gSettings != nil, "Settings controller must initialize.");
    NSRect contentRect = [gSettings.window contentRectForFrameRect:gSettings.window.frame];
    check(NSWidth(contentRect) == 900.0 && NSHeight(contentRect) == 640.0,
          "Settings window must start at 900x640.");
    check((gSettings.window.styleMask & NSWindowStyleMaskResizable) != 0 &&
          gSettings.window.minSize.width == 760.0 && gSettings.window.minSize.height == 520.0,
          "Settings window must be resizable with a reasonable minimum size.");

    NSArray<TFSettingPageController *> *pages = gSettings.pageControllers;
    check(pages.count == 5, "Settings sidebar must have 5 pages.");
    NSArray<NSString *> *titles = @[@"General", @"Audio", @"History", @"Cleanup", @"Application"];
    for (NSUInteger i = 0; i < pages.count; i++) {
        check([pages[i].title isEqualToString:titles[i]], "Sidebar pages must be in the expected order.");
        check(![pages[i].title isEqualToString:@"Vocabulary"], "Settings must not contain a Vocabulary page.");
    }
    check(gSettings.pageTable.numberOfRows == 5, "Sidebar table must show all five pages.");
    check([gSettings.selectedPageId isEqualToString:@"general"], "General page must be selected by default.");
    check(gSettings.window.initialFirstResponder == gSettings.searchField &&
          gSettings.searchField.nextKeyView == gSettings.pageTable &&
          gSettings.pageTable.nextKeyView == gSettings.footerMenuButton,
          "Keyboard loop must start at Search and traverse sidebar controls.");

    // Closed keyboard loop.
    NSView *cursor = gSettings.searchField;
    BOOL looped = NO;
    for (NSUInteger i = 0; i < 100; i++) {
        cursor = cursor.nextKeyView;
        if (cursor == nil) break;
        if (cursor == gSettings.searchField) { looped = YES; break; }
    }
    check(looped, "Settings key-view loop must close back to Search.");

    // Cmd+K focuses search.
    [gSettings.window makeFirstResponder:gSettings.pageTable];
    NSEvent *cmdK = [NSEvent keyEventWithType:NSEventTypeKeyDown
                                     location:NSZeroPoint
                                modifierFlags:NSEventModifierFlagCommand
                                    timestamp:0
                                 windowNumber:gSettings.window.windowNumber
                                      context:nil
                                   characters:@"k"
                  charactersIgnoringModifiers:@"k"
                                   isARepeat:NO
                                     keyCode:kVK_ANSI_K];
    check([gSettings.window performKeyEquivalent:cmdK] &&
          (gSettings.window.firstResponder == gSettings.searchField ||
           [gSettings.searchField currentEditor] != nil),
          "Cmd+K must focus the Settings search field.");

    // Search across all pages with grouped results and navigation/flash.
    check(gSettings.registry.entries.count >= 20,
          "Search registry must contain rows from all settings pages.");
    for (NSString *pageId in @[@"general", @"audio", @"history", @"cleanup", @"application"]) {
        check([[gSettings.registry entriesForPageId:pageId] count] > 0,
              "Every sidebar page must register searchable rows.");
    }

    [gSettings updateSearchQuery:@"dock"];
    check(gSettings.searchResultEntries.count >= 1, "Search for dock must find results.");
    TFSettingSearchEntry *dockEntry = nil;
    for (TFSettingSearchEntry *entry in gSettings.searchResultEntries) {
        if ([entry.title isEqualToString:@"Show Dock icon"]) dockEntry = entry;
    }
    check(dockEntry != nil && [dockEntry.pageId isEqualToString:@"application"] &&
          dockEntry.rowView != nil,
          "Search for dock must find the Show Dock icon row on the Application page.");
    check(gSettings.searchResultRowViews.count == gSettings.searchResultEntries.count,
          "Search results must build one clickable row per entry.");
    check(gSettings.searchEmptyStateView == nil, "Nonempty search must not show the empty state.");

    NSView *targetRow = dockEntry.rowView;
    [gSettings activateSearchEntry:dockEntry];
    check([gSettings.selectedPageId isEqualToString:@"application"] &&
          [gSettings.searchQuery isEqualToString:@""] &&
          gSettings.searchField.stringValue.length == 0 &&
          gSettings.lastHighlightedRowView == targetRow &&
          gSettings.pageTable.selectedRow == 4,
          "Activating a result must navigate to its page, clear search, select the sidebar row, and flash the row.");

    [gSettings updateSearchQuery:@"microphone"];
    NSMutableSet<NSString *> *microphonePages = [NSMutableSet set];
    for (TFSettingSearchEntry *entry in gSettings.searchResultEntries) {
        [microphonePages addObject:entry.pageId];
    }
    check([microphonePages containsObject:@"audio"] && [microphonePages containsObject:@"general"],
          "Search must match rows across pages (Audio microphone and General permissions).");
    [gSettings updateSearchQuery:@"zzzz-no-such-setting"];
    check(gSettings.searchResultEntries.count == 0 && gSettings.searchEmptyStateView != nil,
          "Empty search must show the empty-state card.");
    [gSettings updateSearchQuery:@""];
    check([gSettings.selectedPageId isEqualToString:@"application"] &&
          view_tree_contains(gSettings.currentContentRootView, [gSettings pageWithId:@"application"].view),
          "Clearing search must return to the selected page.");

    // Static English interface language row (no dropdown).
    TFSettingsApplicationPage *app = (TFSettingsApplicationPage *)[gSettings pageWithId:@"application"];
    check(app != nil && [app.interfaceLanguageValueLabel.stringValue isEqualToString:@"English"],
          "Application page must show static English interface language.");
    [gSettings updateSearchQuery:@"interface language"];
    TFSettingSearchEntry *languageEntry = nil;
    for (TFSettingSearchEntry *entry in gSettings.searchResultEntries) {
        if ([entry.title isEqualToString:@"Interface language"]) languageEntry = entry;
    }
    check(languageEntry != nil && [languageEntry.pageId isEqualToString:@"application"],
          "Interface language row must be searchable.");
    check(!view_tree_contains_class(languageEntry.rowView, [NSPopUpButton class]),
          "Interface language row must be a static value, not a dropdown.");
    [gSettings updateSearchQuery:@""];

    // Vocabulary must be absent from all pages, search, and menus.
    NSMutableArray<NSString *> *allText = [NSMutableArray array];
    for (TFSettingPageController *page in gSettings.pageControllers) collect_text_values(page.view, allText);
    collect_text_values(gSettings.window.contentView, allText);
    for (NSString *text in allText) {
        check([text rangeOfString:@"vocabulary" options:NSCaseInsensitiveSearch].location == NSNotFound,
              "Vocabulary must not appear in Settings UI text.");
    }
    for (TFSettingSearchEntry *entry in gSettings.registry.entries) {
        check([entry.title rangeOfString:@"vocabulary" options:NSCaseInsensitiveSearch].location == NSNotFound &&
              [entry.subtitle rangeOfString:@"vocabulary" options:NSCaseInsensitiveSearch].location == NSNotFound,
              "Vocabulary must not appear in search results.");
    }
    for (NSMenuItem *item in [gSettings buildMoreMenu].itemArray) {
        check([item.title rangeOfString:@"vocabulary" options:NSCaseInsensitiveSearch].location == NSNotFound,
              "Vocabulary must not appear in the Settings menu.");
    }
}

static void test_dock_icon_and_pages(void) {
    reset_env();
    tf_show_settings();
    TFSettingsGeneralPage *general = (TFSettingsGeneralPage *)[gSettings pageWithId:@"general"];
    TFSettingsAudioPage *audio = (TFSettingsAudioPage *)[gSettings pageWithId:@"audio"];
    TFSettingsHistoryPage *history = (TFSettingsHistoryPage *)[gSettings pageWithId:@"history"];
    TFSettingsCleanupPage *cleanup = (TFSettingsCleanupPage *)[gSettings pageWithId:@"cleanup"];
    TFSettingsApplicationPage *app = (TFSettingsApplicationPage *)[gSettings pageWithId:@"application"];

    // Dock icon default ON and live toggle.
    check(tf_setting_show_dock_icon() == YES, "Show Dock icon must default ON.");
    check(app.showDockIconSwitch.state == NSControlStateValueOn,
          "Show Dock icon switch must reflect default ON.");
    app.showDockIconSwitch.state = NSControlStateValueOff;
    [app showDockIconToggled:app.showDockIconSwitch];
    check(tf_setting_show_dock_icon() == NO && gTestApplyDockIconCalls == 1 &&
          app.showDockIconSwitch.state == NSControlStateValueOff,
          "Turning Show Dock icon OFF must persist and apply live.");
    app.showDockIconSwitch.state = NSControlStateValueOn;
    [app showDockIconToggled:app.showDockIconSwitch];
    check(tf_setting_show_dock_icon() == YES && gTestApplyDockIconCalls == 2 &&
          app.showDockIconSwitch.state == NSControlStateValueOn,
          "Turning Show Dock icon ON must persist and apply live.");

    __block NSUInteger dockNotifications = 0;
    id observer = [[NSNotificationCenter defaultCenter]
        addObserverForName:TFShowDockIconPreferenceDidChangeNotification
                    object:nil
                     queue:nil
                usingBlock:^(NSNotification *note) {
                    (void)note;
                    dockNotifications++;
                }];
    tf_set_pref_show_dock_icon(NO);
    tf_set_pref_show_dock_icon(YES);
    check(dockNotifications == 2, "Dock preference changes must post change notifications.");
    [[NSNotificationCenter defaultCenter] removeObserver:observer];
    check(tf_activation_policy_for_dock_icon(YES) == NSApplicationActivationPolicyRegular &&
          tf_activation_policy_for_dock_icon(NO) == NSApplicationActivationPolicyAccessory,
          "Activation policy helper must map Dock ON/OFF to Regular/Accessory.");

    // General page defaults and controls.
    check(general.languagePopup.numberOfItems == 2, "General language picker must list model variants.");
    check([general.languageStatusLabel.stringValue containsString:@"Installed"],
          "General speech model row must show installed status/size.");
    check([general.shortcutKeyPopup.titleOfSelectedItem containsString:@"Option"] &&
          [general.shortcutSidePopup.titleOfSelectedItem isEqualToString:@"Right"] &&
          [general.shortcutModePopup.titleOfSelectedItem isEqualToString:@"Hold or double-tap"],
          "General shortcut controls must show Option + Right + Hold or double-tap defaults.");
    check(general.shortcutSidePopup.enabled && general.shortcutModePopup.enabled,
          "Side and mode controls must be enabled for Option.");
    check([general.dictationKeycaps.accessibilityLabel isEqualToString:@"Hold or double-tap Right Option"] &&
          general.dictationKeycaps.arrangedSubviews.count == 2,
          "General shortcut preview must describe Hold or double-tap Right Option with keycaps.");
    check(general.autoPasteSwitch.state == NSControlStateValueOn,
          "General Auto-paste switch must default ON.");
    check([general.shortcutKeycaps.accessibilityLabel isEqualToString:@"No toggle shortcut set"] &&
          general.toggleShortcutClearButton.hidden,
          "General toggle shortcut must default unset.");
    check(!general.lastCopyButton.enabled, "Copy Last must be disabled with no transcript.");
    gTestHasLastTranscript = YES;
    [general refreshLiveStatus];
    check(general.lastCopyButton.enabled, "Copy Last must enable when a transcript exists.");
    [general.shortcutKeyPopup selectItemWithTitle:@"Off"];
    [general shortcutKeyChanged:general.shortcutKeyPopup];
    check(tf_setting_dictation_key() == TF_DICTATION_KEY_OFF &&
          tf_setting_shortcut_key_family() == TFShortcutKeyFamilyOff,
          "General key selector must wire to new and legacy shortcut prefs.");
    [general.shortcutModePopup selectItemWithTitle:@"Hold"];
    [general shortcutModeChanged:general.shortcutModePopup];
    check(tf_setting_double_tap_enabled() == NO &&
          tf_setting_shortcut_mode() == TFShortcutModeHold,
          "General activation selector must wire to shortcut mode prefs.");
    check([general.dictationKeycaps.accessibilityLabel isEqualToString:@"Dictation shortcut is off"] &&
          general.dictationKeycaps.arrangedSubviews.count == 1,
          "Off family must show Off preview and off accessibility label.");
    check(!general.shortcutSidePopup.enabled && !general.shortcutModePopup.enabled &&
          [general.shortcutSidePopup.titleOfSelectedItem isEqualToString:@"Either"],
          "Off family must disable side/mode and show Either.");

    /* Every family/side/mode combination updates prefs, legacy coherence, and preview. */
    NSUInteger inputChangesBefore = gInputPrefsChangedCalls;
    [general.shortcutKeyPopup selectItemWithTitle:@"Command (⌘)"];
    [general shortcutKeyChanged:general.shortcutKeyPopup];
    [general.shortcutSidePopup selectItemWithTitle:@"Either"];
    [general shortcutSideChanged:general.shortcutSidePopup];
    [general.shortcutModePopup selectItemWithTitle:@"Double-tap"];
    [general shortcutModeChanged:general.shortcutModePopup];
    check(tf_setting_shortcut_key_family() == TFShortcutKeyFamilyCommand &&
          tf_setting_shortcut_side() == TFShortcutSideEither &&
          tf_setting_shortcut_mode() == TFShortcutModeDoubleTap &&
          tf_setting_dictation_key() == TF_DICTATION_KEY_RIGHT_COMMAND &&
          tf_setting_double_tap_enabled() == YES,
          "Command + Either + Double-tap must persist and stay legacy-coherent.");
    check(gInputPrefsChangedCalls >= inputChangesBefore + 3,
          "General shortcut control changes must notify input preferences live.");
    check([general.dictationKeycaps.accessibilityLabel isEqualToString:@"Double-tap Either Command"] &&
          general.shortcutSidePopup.enabled && general.shortcutModePopup.enabled,
          "General preview must describe Double-tap Either Command.");

    [general.shortcutKeyPopup selectItemWithTitle:@"Fn (Globe)"];
    [general shortcutKeyChanged:general.shortcutKeyPopup];
    check(tf_setting_shortcut_key_family() == TFShortcutKeyFamilyFn &&
          tf_setting_shortcut_side() == TFShortcutSideEither &&
          tf_setting_dictation_key() == TF_DICTATION_KEY_FN,
          "Fn must force Either side and stay legacy-coherent.");
    check(!general.shortcutSidePopup.enabled &&
          [general.shortcutSidePopup.titleOfSelectedItem isEqualToString:@"Either"] &&
          general.shortcutModePopup.enabled &&
          [general.dictationKeycaps.accessibilityLabel isEqualToString:@"Double-tap Fn (Globe)"],
          "Fn must disable side as Either and show accurate preview.");

    [general.shortcutKeyPopup selectItemWithTitle:@"Control (⌃)"];
    [general shortcutKeyChanged:general.shortcutKeyPopup];
    [general.shortcutSidePopup selectItemWithTitle:@"Left"];
    [general shortcutSideChanged:general.shortcutSidePopup];
    [general.shortcutModePopup selectItemWithTitle:@"Hold"];
    [general shortcutModeChanged:general.shortcutModePopup];
    check(tf_setting_shortcut_key_family() == TFShortcutKeyFamilyControl &&
          tf_setting_shortcut_side() == TFShortcutSideLeft &&
          tf_setting_shortcut_mode() == TFShortcutModeHold &&
          [general.dictationKeycaps.accessibilityLabel isEqualToString:@"Hold Left Control"],
          "Control + Left + Hold must persist and preview accurately.");

    [general.shortcutKeyPopup selectItemWithTitle:@"Shift (⇧)"];
    [general shortcutKeyChanged:general.shortcutKeyPopup];
    [general.shortcutSidePopup selectItemWithTitle:@"Either"];
    [general shortcutSideChanged:general.shortcutSidePopup];
    [general.shortcutModePopup selectItemWithTitle:@"Hold or double-tap"];
    [general shortcutModeChanged:general.shortcutModePopup];
    check(tf_setting_shortcut_key_family() == TFShortcutKeyFamilyShift &&
          tf_setting_shortcut_side() == TFShortcutSideEither &&
          tf_setting_shortcut_mode() == TFShortcutModeHoldOrDoubleTap &&
          [general.dictationKeycaps.accessibilityLabel isEqualToString:@"Hold or double-tap Either Shift"],
          "Shift + Either + Hold or double-tap must persist and preview accurately.");

    [general.shortcutKeyPopup selectItemWithTitle:@"Option (⌥)"];
    [general shortcutKeyChanged:general.shortcutKeyPopup];
    [general.shortcutSidePopup selectItemWithTitle:@"Right"];
    [general shortcutSideChanged:general.shortcutSidePopup];
    [general.shortcutModePopup selectItemWithTitle:@"Hold or double-tap"];
    [general shortcutModeChanged:general.shortcutModePopup];
    check(tf_setting_shortcut_key_family() == TFShortcutKeyFamilyOption &&
          tf_setting_shortcut_side() == TFShortcutSideRight &&
          tf_setting_shortcut_mode() == TFShortcutModeHoldOrDoubleTap &&
          [general.dictationKeycaps.accessibilityLabel isEqualToString:@"Hold or double-tap Right Option"],
          "Returning to default Option + Right + Hold or double-tap must restore preview.");

    // Audio page.
    check(audio.microphonePopup.numberOfItems >= 2 &&
          [audio.microphonePopup.titleOfSelectedItem isEqualToString:@"System Default"],
          "Audio microphone picker must list System Default and devices.");
    check(audio.turnOffMicSwitch.state == NSControlStateValueOn &&
          audio.preferBuiltinMicSwitch.state == NSControlStateValueOn &&
          [audio.otherAudioActionPopup.titleOfSelectedItem isEqualToString:@"Do Nothing"],
          "Audio page controls must reflect new defaults.");
    check([audio.microphonePopup.accessibilityLabel isEqualToString:@"Microphone"] &&
          [audio.turnOffMicSwitch.accessibilityLabel isEqualToString:@"Turn off mic when not dictating"] &&
          [audio.preferBuiltinMicSwitch.accessibilityLabel isEqualToString:@"Use the Mac's microphone instead of Bluetooth"] &&
          [audio.otherAudioActionPopup.accessibilityLabel isEqualToString:@"While dictating"],
          "Audio controls must expose accessible labels matching their rows.");
    check(find_entry(gSettings.registry, @"audio", @"Microphone") != nil &&
          find_entry(gSettings.registry, @"audio", @"Turn off mic when not dictating") != nil &&
          find_entry(gSettings.registry, @"audio", @"Use the Mac's microphone instead of Bluetooth") != nil &&
          find_entry(gSettings.registry, @"audio", @"While dictating") != nil,
          "Audio rows must be searchable with the requested labels.");
    check([audio.otherAudioActionPopup.itemTitles isEqualToArray:@[@"Do Nothing", @"Mute", @"Lower Volume"]],
          "While dictating popup must offer Do Nothing, Mute, and Lower Volume.");
    check([audio.turnOffMicSwitch.toolTip containsString:@"microphone indicator"] &&
          [audio.preferBuiltinMicSwitch.toolTip containsString:@"Bluetooth"],
          "Audio switch tooltips must explain warm-idle mic indicator and Bluetooth preference.");

    NSUInteger audioPrefChanges = gInputPrefsChangedCalls;
    [audio.microphonePopup selectItemWithTitle:@"MacBook Microphone"];
    [audio microphoneChanged:audio.microphonePopup];
    check([tf_setting_microphone_uid() isEqualToString:@"builtin"] &&
          gInputPrefsChangedCalls == audioPrefChanges + 1,
          "Audio microphone selection must persist the device UID and apply live.");
    audio.turnOffMicSwitch.state = NSControlStateValueOff;
    [audio turnOffMicToggled:audio.turnOffMicSwitch];
    check(tf_setting_turn_off_mic_when_not_dictating() == NO &&
          gInputPrefsChangedCalls == audioPrefChanges + 2,
          "Audio turn-off mic switch must persist and notify live.");
    audio.preferBuiltinMicSwitch.state = NSControlStateValueOff;
    [audio preferBuiltinMicToggled:audio.preferBuiltinMicSwitch];
    check(tf_setting_prefer_builtin_mic() == NO &&
          gInputPrefsChangedCalls == audioPrefChanges + 3,
          "Audio built-in mic switch must persist and notify live.");
    [audio refreshPage];
    check(audio.preferBuiltinMicSwitch.state == NSControlStateValueOff &&
          audio.turnOffMicSwitch.state == NSControlStateValueOff,
          "Audio page refresh must reflect persisted switch values.");
    [audio.otherAudioActionPopup selectItemWithTitle:@"Mute"];
    [audio otherAudioActionChanged:audio.otherAudioActionPopup];
    check(tf_setting_other_audio_action() == TFOtherAudioActionMute &&
          gInputPrefsChangedCalls == audioPrefChanges + 4,
          "Audio other-audio popup must persist Mute and notify live.");
    [audio.otherAudioActionPopup selectItemWithTitle:@"Lower Volume"];
    [audio otherAudioActionChanged:audio.otherAudioActionPopup];
    check(tf_setting_other_audio_action() == TFOtherAudioActionLowerVolume &&
          gInputPrefsChangedCalls == audioPrefChanges + 5,
          "Audio other-audio popup must persist Lower Volume and notify live.");

    // History page.
    check([history.retentionPopup.titleOfSelectedItem isEqualToString:@"7 days"] &&
          history.keepRecordingsSwitch.state == NSControlStateValueOff,
          "History page must reflect default retention 7 days and keep recordings OFF.");
    check(history.emptyStateLabel.stringValue.length > 0,
          "History page must show an empty state.");
    [history.retentionPopup selectItemWithTitle:@"30 days"];
    [history retentionChanged:history.retentionPopup];
    check(tf_setting_history_retention_days() == 30,
          "History retention popup must persist 30 days.");
    history.keepRecordingsSwitch.state = NSControlStateValueOn;
    [history keepRecordingsToggled:history.keepRecordingsSwitch];
    check(tf_setting_history_keep_recordings() == YES,
          "History keep recordings switch must persist.");
    [history clearHistoryClicked:nil];
    check(!history.clearStatusLabel.hidden, "History Clear button must show status feedback.");

    // Cleanup page.
    check(cleanup.cleanupEnabledSwitch.state == NSControlStateValueOn,
          "Cleanup master toggle must default ON.");
    check([cleanup.cleanupEnabledSwitch.accessibilityLabel isEqualToString:@"Clean up what I say"],
          "Cleanup switch must expose its accessibility label.");
    TFSettingSearchEntry *cleanupEntry = find_entry(gSettings.registry, @"cleanup", @"Clean up what I say");
    check(cleanupEntry != nil &&
          [cleanupEntry.subtitle isEqualToString:@"Removes ums and repeats, and writes numbers, emails, and links as text"],
          "Cleanup row must register the requested title and subtitle for search.");
    NSMutableArray<NSString *> *cleanupTexts = [NSMutableArray array];
    collect_text_values(cleanup.view, cleanupTexts);
    NSString *cleanupJoined = [cleanupTexts componentsJoinedByString:@"\n"];
    check([cleanupJoined containsString:@"Clean up what I say"] &&
          [cleanupJoined containsString:@"Removes ums and repeats, and writes numbers, emails, and links as text"] &&
          [cleanupJoined containsString:@"john dot doe at example dot com"] &&
          [cleanupJoined containsString:@"fifty percent of 1000"],
          "Cleanup page must show the requested row and concrete examples.");
    check(![cleanupJoined containsString:@"Cleanup options will appear here"] &&
          ![cleanupJoined containsString:@"Enable Cleanup"],
          "Cleanup page must not show placeholder text or the old toggle label.");
    cleanup.cleanupEnabledSwitch.state = NSControlStateValueOff;
    [cleanup cleanupToggled:cleanup.cleanupEnabledSwitch];
    check(tf_setting_cleanup_enabled() == NO,
          "Cleanup master toggle must persist OFF.");
    [cleanup refreshPage];
    check(cleanup.cleanupEnabledSwitch.state == NSControlStateValueOff,
          "Cleanup page refresh must reflect persisted OFF state.");
    cleanup.cleanupEnabledSwitch.state = NSControlStateValueOn;
    [cleanup cleanupToggled:cleanup.cleanupEnabledSwitch];
    check(tf_setting_cleanup_enabled() == YES,
          "Cleanup master toggle must persist ON.");

    // Application page.
    check(app.launchAtLoginSwitch.state == NSControlStateValueOff &&
          app.showDockIconSwitch.state == NSControlStateValueOn &&
          app.soundEffectsSwitch.state == NSControlStateValueOff &&
          [app.interfaceLanguageValueLabel.stringValue isEqualToString:@"English"] &&
          [app.updateChannelPopup.titleOfSelectedItem isEqualToString:@"Stable"],
          "Application page must reflect startup, sound, English-only language, and Stable defaults.");
    check(app.soundStylePopup != nil &&
          [app.soundStylePopup.titleOfSelectedItem isEqualToString:@"Classic keys"] &&
          app.soundStylePopup.numberOfItems == 2 &&
          app.soundVolumeSlider != nil &&
          app.soundVolumeSlider.minValue == 0.0 &&
          app.soundVolumeSlider.maxValue == 100.0 &&
          app.soundVolumeSlider.doubleValue == 50.0 &&
          [app.soundVolumeValueLabel.stringValue isEqualToString:@"50%"] &&
          [app.soundSummaryButton.title isEqualToString:@"Off"],
          "Application Sounds summary and popover controls must reflect defaults.");
    check(app.soundPopover != nil && app.soundPopover.contentViewController != nil &&
          [[app.soundEffectsSwitch accessibilityLabel] isEqualToString:@"Sound effects"] &&
          [[app.soundStylePopup accessibilityLabel] isEqualToString:@"Sound style"] &&
          [[app.soundVolumeSlider accessibilityLabel] isEqualToString:@"Sound volume"] &&
          [[app.soundVolumeValueLabel accessibilityLabel] isEqualToString:@"Sound volume value"] &&
          [app.soundSummaryButton.accessibilityLabel containsString:@"Sounds"] &&
          app.soundEffectsSwitch.toolTip.length > 0 &&
          app.soundSummaryButton.toolTip.length > 0,
          "Sound popover controls must expose accessibility labels and tooltips.");

    app.soundEffectsSwitch.state = NSControlStateValueOn;
    [app soundEffectsToggled:app.soundEffectsSwitch];
    check(tf_setting_sound_effects() == YES &&
          [app.soundSummaryButton.title isEqualToString:@"On · Classic keys · 50%"] &&
          [app.soundSummaryButton.accessibilityLabel containsString:@"On · Classic keys · 50%"],
          "Application Sounds switch must persist and update the summary.");
    [app.soundStylePopup selectItemWithTitle:@"Soft"];
    [app soundStyleChanged:app.soundStylePopup];
    check(tf_setting_sound_style() == TFSoundStyleSoft &&
          [app.soundSummaryButton.title isEqualToString:@"On · Soft · 50%"],
          "Application sound style popup must persist and update the summary.");
    app.soundVolumeSlider.doubleValue = 75.0;
    [app soundVolumeChanged:app.soundVolumeSlider];
    check(fabs(tf_setting_sound_volume() - 0.75) < 0.0001 &&
          [app.soundVolumeValueLabel.stringValue isEqualToString:@"75%"] &&
          [app.soundSummaryButton.title isEqualToString:@"On · Soft · 75%"],
          "Application volume slider must persist and update the live value and summary.");
    app.soundEffectsSwitch.state = NSControlStateValueOff;
    [app soundEffectsToggled:app.soundEffectsSwitch];
    check(tf_setting_sound_effects() == NO &&
          [app.soundSummaryButton.title isEqualToString:@"Off"] &&
          tf_setting_sound_style() == TFSoundStyleSoft &&
          fabs(tf_setting_sound_volume() - 0.75) < 0.0001,
          "Turning Sounds off must show Off while keeping style and volume preferences.");

    tf_set_pref_sound_effects(YES);
    tf_set_pref_sound_style(TFSoundStyleClassicKeys);
    tf_set_pref_sound_volume(0.5);
    [app refreshPage];
    check(app.soundEffectsSwitch.state == NSControlStateValueOn &&
          [app.soundStylePopup.titleOfSelectedItem isEqualToString:@"Classic keys"] &&
          app.soundVolumeSlider.doubleValue == 50.0 &&
          [app.soundVolumeValueLabel.stringValue isEqualToString:@"50%"] &&
          [app.soundSummaryButton.title isEqualToString:@"On · Classic keys · 50%"],
          "Refreshing the Application page must sync sound controls and summary from preferences.");
    [app.updateChannelPopup selectItemWithTitle:@"Beta"];
    [app updateChannelChanged:app.updateChannelPopup];
    check(tf_setting_update_channel() == TFUpdateChannelBeta,
          "Application update channel popup must persist Beta.");
    app.launchAtLoginSwitch.state = NSControlStateValueOn;
    [app launchAtLoginToggled:app.launchAtLoginSwitch];
    check(gTestLaunchAtLoginRegisterCalls == 1 && tf_setting_launch_at_login() == YES,
          "Application Launch at Login must register and persist.");

    check([gSettings pageWithId:@"integrations"] == nil,
          "Settings must not expose an Integrations page.");
}

static void test_update_check_ui(void) {
    reset_env();
    tf_show_settings();
    TFSettingsApplicationPage *app = (TFSettingsApplicationPage *)[gSettings pageWithId:@"application"];
    check(app.checkForUpdatesButton != nil &&
          [app.checkForUpdatesButton.title isEqualToString:@"Check for Updates…"] &&
          app.checkForUpdatesButton.enabled &&
          [[app.checkForUpdatesButton accessibilityLabel] isEqualToString:@"Check for Updates"],
          "Application page must expose a manual Check for Updates button.");
    check([app.updateStatusLabel.stringValue isEqualToString:@"Not checked yet."] &&
          app.updateReleaseButton.hidden &&
          [[app.updateStatusLabel accessibilityLabel] isEqualToString:@"Update check result"],
          "Update result must start idle with the release button hidden.");
    TFSettingSearchEntry *checkEntry = find_entry(gSettings.registry, @"application", @"Check for Updates");
    check(checkEntry != nil, "Check for Updates row must be searchable.");

    __block NSUInteger checkerCalls = 0;
    __block NSString *capturedVersion = nil;
    __block TFUpdateChannel capturedChannel = TFUpdateChannelStable;
    __block TFUpdateCheckCompletion capturedCompletion = nil;
    app.updateChecker = ^(NSString *currentVersion, TFUpdateChannel channel, TFUpdateCheckCompletion completion) {
        checkerCalls++;
        capturedVersion = [currentVersion copy];
        capturedChannel = channel;
        capturedCompletion = [completion copy];
    };

    [app checkForUpdates:app.checkForUpdatesButton];
    check(checkerCalls == 1 && capturedCompletion != nil &&
          capturedVersion.length > 0 && capturedChannel == TFUpdateChannelStable &&
          app.updateCheckInProgress &&
          !app.checkForUpdatesButton.enabled &&
          [app.checkForUpdatesButton.title isEqualToString:@"Checking…"] &&
          [app.updateStatusLabel.stringValue isEqualToString:@"Checking for updates…"] &&
          app.updateReleaseButton.hidden,
          "Checking for updates must show progress and pass the Stable channel.");
    [app checkForUpdates:app.checkForUpdatesButton];
    check(checkerCalls == 1, "Repeated clicks while checking must be ignored.");

    NSString *updateJSON = @"[{\"tag_name\":\"v9.9.9\",\"name\":\"TinyFlow 9.9.9\",\"html_url\":\"https://github.com/darshil-here/TinyFlow/releases/tag/v9.9.9\",\"prerelease\":false,\"draft\":false}]";
    TFUpdateCheckResult *available = tf_update_evaluate([updateJSON dataUsingEncoding:NSUTF8StringEncoding],
                                                        capturedVersion,
                                                        capturedChannel,
                                                        nil);
    check(available.status == TFUpdateCheckStatusUpdateAvailable,
          "Mock update feed must report an available update.");
    capturedCompletion(available);
    check(!app.updateCheckInProgress &&
          app.checkForUpdatesButton.enabled &&
          [app.checkForUpdatesButton.title isEqualToString:@"Check for Updates…"] &&
          [app.updateStatusLabel.stringValue containsString:@"Update available"] &&
          [app.updateStatusLabel.stringValue containsString:@"v9.9.9"] &&
          !app.updateReleaseButton.hidden &&
          app.pendingReleaseURL != nil &&
          [app.pendingReleaseURL.absoluteString isEqualToString:@"https://github.com/darshil-here/TinyFlow/releases/tag/v9.9.9"],
          "Update-available completion must show the version and release button.");
    [app openReleasePage:app.updateReleaseButton];
    check([gTestLastOpenedURL isEqualToString:@"https://github.com/darshil-here/TinyFlow/releases/tag/v9.9.9"],
          "Open Release Page must open the release URL without installing anything.");

    [app.updateChannelPopup selectItemWithTitle:@"Beta"];
    [app updateChannelChanged:app.updateChannelPopup];
    check(tf_setting_update_channel() == TFUpdateChannelBeta &&
          [app.updateStatusLabel.stringValue isEqualToString:@"Not checked yet."] &&
          app.updateReleaseButton.hidden,
          "Changing update channel must clear stale results.");
    capturedCompletion = nil;
    [app checkForUpdates:app.checkForUpdatesButton];
    check(checkerCalls == 2 && capturedChannel == TFUpdateChannelBeta,
          "Checking after selecting Beta must pass the Beta channel.");

    NSString *upToDateJSON = @"[{\"tag_name\":\"v1.0.0\",\"html_url\":\"https://github.com/darshil-here/TinyFlow/releases/tag/v1.0.0\",\"prerelease\":false,\"draft\":false}]";
    TFUpdateCheckResult *upToDate = tf_update_evaluate([upToDateJSON dataUsingEncoding:NSUTF8StringEncoding],
                                                       @"1.0.0",
                                                       TFUpdateChannelBeta,
                                                       nil);
    check(upToDate.status == TFUpdateCheckStatusUpToDate,
          "Mock feed must report up to date when current version matches.");
    capturedCompletion(upToDate);
    check([app.updateStatusLabel.stringValue containsString:@"Up to date"] &&
          app.updateReleaseButton.hidden &&
          app.checkForUpdatesButton.enabled,
          "Up-to-date completion must show a clear inline result without an update button.");

    capturedCompletion = nil;
    [app checkForUpdates:app.checkForUpdatesButton];
    NSError *offlineError = [NSError errorWithDomain:NSURLErrorDomain
                                                code:NSURLErrorNotConnectedToInternet
                                            userInfo:@{NSLocalizedDescriptionKey: @"The Internet connection appears to be offline."}];
    capturedCompletion(tf_update_network_error_result(@"1.0.0", offlineError));
    check([app.updateStatusLabel.stringValue containsString:@"offline"] &&
          app.updateReleaseButton.hidden &&
          app.checkForUpdatesButton.enabled &&
          [app.checkForUpdatesButton.title isEqualToString:@"Check for Updates…"],
          "Network errors must show a clear offline result and re-enable the button.");

    capturedCompletion = nil;
    [app checkForUpdates:app.checkForUpdatesButton];
    NSData *badJSON = [@"not-json" dataUsingEncoding:NSUTF8StringEncoding];
    TFUpdateCheckResult *apiError = tf_update_evaluate(badJSON, @"1.0.0", TFUpdateChannelBeta, nil);
    check(apiError.status == TFUpdateCheckStatusError,
          "Invalid release JSON must evaluate to an error.");
    capturedCompletion(apiError);
    check([app.updateStatusLabel.stringValue containsString:@"Couldn't check for updates"] &&
          app.updateReleaseButton.hidden &&
          app.checkForUpdatesButton.enabled,
          "API/JSON errors must show a clear inline error result.");
}

static void test_history_page_ui(void) {
    reset_env();
    tf_show_settings();
    TFSettingsHistoryPage *history = (TFSettingsHistoryPage *)[gSettings pageWithId:@"history"];
    check(history != nil, "History page must be available.");

    history.searchField.stringValue = @"";
    [history searchChanged:history.searchField];
    check([history.retentionButton.title isEqualToString:@"Retention: 7 days"] &&
          [history.retentionButton.accessibilityLabel containsString:@"History retention options"],
          "History toolbar must show the current retention and accessible label.");
    check(history.retentionPopover.contentViewController != nil &&
          history.retentionPopup.numberOfItems == 6,
          "History Retention button must own a popover with all retention choices.");
    NSArray<NSString *> *retentionTitles = @[@"Off", @"1 day", @"7 days", @"30 days", @"90 days", @"Forever"];
    for (NSUInteger i = 0; i < retentionTitles.count; i++) {
        check([[history.retentionPopup itemTitleAtIndex:i] isEqualToString:retentionTitles[i]],
              "History retention popup must list Off/1/7/30/90/Forever.");
    }
    check([history.retentionPopup.titleOfSelectedItem isEqualToString:@"7 days"] &&
          history.keepRecordingsSwitch.state == NSControlStateValueOff,
          "History options must reflect default retention and recordings OFF.");
    check([history.searchField.accessibilityLabel isEqualToString:@"Search history"] &&
          [history.historyTable.accessibilityLabel isEqualToString:@"Dictation history"],
          "History search and list must expose accessibility labels.");
    check(history.detailTextView.selectable && !history.detailTextView.editable &&
          [history.detailTextView.accessibilityLabel isEqualToString:@"Dictation transcript"],
          "History detail transcript must be selectable and accessible.");
    check(!history.emptyStateView.hidden && history.contentRow.hidden &&
          [history.emptyStateLabel.stringValue containsString:@"No history yet"],
          "Empty history must show the empty state and hide the list/detail.");
    check(history.transcriptCopyButton.enabled == NO && history.deleteButton.enabled == NO &&
          history.transcribeButton.hidden,
          "Detail actions must be disabled with no selection.");

    // Turn Keep recordings ON through the real control.
    history.keepRecordingsSwitch.state = NSControlStateValueOn;
    [history keepRecordingsToggled:history.keepRecordingsSwitch];
    check(tf_setting_history_keep_recordings() == YES && !history.clearStatusLabel.hidden,
          "Keep recordings switch must persist and show inline status.");

    NSData *pcm = [NSData dataWithBytes:(float[]){ 0.1f, 0.2f, 0.3f } length:sizeof(float) * 3];
    TFHistoryEntry *cafe = tf_history_save_dictation(@"Café dictation", @"en", @"Notes", nil, 1500, pcm);
    TFHistoryEntry *second = tf_history_save_dictation(@"Second dictation", @"en", @"TextEdit", nil, 900, nil);
    check(cafe != nil && second != nil, "History UI setup saves must succeed.");
    history.selectedEntryId = nil;
    [history refreshPage];
    check(history.filteredEntries.count == 2 && [history.historyTable numberOfRows] == 2,
          "History list must show saved dictations.");
    check(history.contentRow.hidden == NO && history.emptyStateView.hidden,
          "Nonempty history must show the list/detail and hide the empty state.");
    check([history.selectedEntryId isEqualToString:second.entryId],
          "History must select the newest dictation.");
    check([history.detailTextView.string isEqualToString:@"Second dictation"],
          "History detail must show the selected dictation's full text.");
    check([history.detailMetaLabel.stringValue containsString:@"TextEdit"] &&
          [history.detailSecondaryMetaLabel.stringValue containsString:@"No recording"],
          "History detail must show app and recording metadata.");
    check(history.transcriptCopyButton.enabled && history.deleteButton.enabled &&
          [history.transcriptCopyButton.accessibilityLabel isEqualToString:@"Copy transcript"] &&
          [history.deleteButton.accessibilityLabel isEqualToString:@"Delete dictation"],
          "History detail must expose enabled Copy/Delete actions with labels.");
    check(history.transcribeButton.hidden,
          "Transcribe Again must be hidden for entries without a recording.");

    // Case/diacritic-insensitive search and app search.
    history.searchField.stringValue = @"cafe";
    [history searchChanged:history.searchField];
    check(history.filteredEntries.count == 1 &&
          [history.detailTextView.string isEqualToString:@"Café dictation"] &&
          history.transcribeButton.hidden == NO &&
          [history.transcribeButton.accessibilityLabel isEqualToString:@"Transcribe again from saved recording"],
          "History search must match diacritics and show Transcribe Again when a recording exists.");
    history.searchField.stringValue = @"TEXTEDIT";
    [history searchChanged:history.searchField];
    check(history.filteredEntries.count == 1 &&
          [history.detailTextView.string isEqualToString:@"Second dictation"],
          "History search must match app names case-insensitively.");
    history.searchField.stringValue = @"no-such-dictation";
    [history searchChanged:history.searchField];
    check(history.filteredEntries.count == 0 && history.contentRow.hidden &&
          !history.emptyStateView.hidden &&
          [history.emptyStateLabel.stringValue containsString:@"No dictations match"],
          "History search with no matches must show a search empty state.");
    history.searchField.stringValue = @"";
    [history searchChanged:history.searchField];
    check(history.filteredEntries.count == 2, "Clearing history search must show all entries.");

    // Select the older entry with a recording and delete it.
    [history.historyTable selectRowIndexes:[NSIndexSet indexSetWithIndex:1] byExtendingSelection:NO];
    [history tableViewSelectionDidChange:[NSNotification notificationWithName:NSTableViewSelectionDidChangeNotification
                                                                       object:history.historyTable]];
    check([history.selectedEntryId isEqualToString:cafe.entryId] &&
          [history.detailTextView.string isEqualToString:@"Café dictation"],
          "Clicking a history row must select it and update the detail pane.");
    NSURL *cafeRecording = tf_history_recording_url(cafe);
    check(cafeRecording != nil, "Saved recording must exist before delete.");
    [history deleteSelected:nil];
    [history refreshPage];
    check(tf_history_entries().count == 1 && !history.clearStatusLabel.hidden &&
          [history.detailStatusLabel.stringValue isEqualToString:@"Dictation deleted."],
          "Delete must remove the selected dictation and show status.");
    check(![[NSFileManager defaultManager] fileExistsAtPath:cafeRecording.path],
          "Deleting a history entry must delete its recording.");

    // Keep recordings OFF deletes recordings immediately and hides Transcribe Again.
    TFHistoryEntry *withRec = tf_history_save_dictation(@"Recorded again", @"en", @"Notes", nil, 1000, pcm);
    history.selectedEntryId = withRec.entryId;
    [history refreshPage];
    NSURL *recURL = tf_history_recording_url(withRec);
    check(recURL != nil && history.transcribeButton.hidden == NO,
          "New recorded dictation must show Transcribe Again.");
    history.keepRecordingsSwitch.state = NSControlStateValueOff;
    [history keepRecordingsToggled:history.keepRecordingsSwitch];
    [history refreshPage];
    check(tf_setting_history_keep_recordings() == NO &&
          ![[NSFileManager defaultManager] fileExistsAtPath:recURL.path] &&
          history.transcribeButton.hidden &&
          [history.clearStatusLabel.stringValue containsString:@"Saved recordings were deleted"],
          "Turning Keep recordings OFF must delete recordings and refresh detail.");

    // Retention Off clears entries and disables history; changing retention refreshes.
    [history.retentionPopup selectItemWithTitle:@"Off"];
    [history retentionChanged:history.retentionPopup];
    [history refreshPage];
    check(tf_setting_history_retention_days() == 0 && tf_history_entries().count == 0 &&
          [history.retentionButton.title isEqualToString:@"Retention: Off"] &&
          [history.emptyStateLabel.stringValue containsString:@"History is off"] &&
          [history.clearStatusLabel.stringValue containsString:@"History is off"],
          "Retention Off must clear history and update the UI.");
    [history.retentionPopup selectItemWithTitle:@"30 days"];
    [history retentionChanged:history.retentionPopup];
    check(tf_setting_history_retention_days() == 30 &&
          [history.retentionButton.title isEqualToString:@"Retention: 30 days"],
          "Changing retention must persist and update the Retention button.");

    // Clear History requires confirmation and shows inline status.
    tf_set_pref_history_keep_recordings(YES);
    TFHistoryEntry *clearMe = tf_history_save_dictation(@"Clear me", @"en", @"Notes", nil, 1000, pcm);
    NSURL *clearRecording = tf_history_recording_url(clearMe);
    check(clearMe != nil && clearRecording != nil, "Clear confirmation setup must store a recording.");
    [history refreshPage];
    [history clearHistoryClicked:nil];
    check(!history.confirmClearView.hidden &&
          [history.clearStatusLabel.stringValue containsString:@"Confirm"],
          "Clear History must ask for confirmation before deleting.");
    check(tf_history_entries().count == 1, "First Clear click must not delete history yet.");
    [history cancelClearClicked:nil];
    check(history.confirmClearView.hidden &&
          [history.clearStatusLabel.stringValue isEqualToString:@"Clear canceled."],
          "Cancel must dismiss the Clear History confirmation.");
    [history clearHistoryClicked:nil];
    [history confirmClearClicked:nil];
    check(history.confirmClearView.hidden && tf_history_entries().count == 0 &&
          [history.clearStatusLabel.stringValue isEqualToString:@"History cleared."] &&
          ![[NSFileManager defaultManager] fileExistsAtPath:clearRecording.path],
          "Confirmed Clear History must delete entries, recordings, and show inline status.");
    check(history.contentRow.hidden && !history.emptyStateView.hidden,
          "Cleared history must return to the empty state.");
}


static void test_layout_hugs_content_and_popover_sizes(void) {
    reset_env();
    tf_show_settings();
    NSRect frame = gSettings.window.frame;
    frame.size = NSMakeSize(900.0, 640.0);
    [gSettings.window setFrame:frame display:NO];
    for (NSString *pageId in @[@"general", @"audio", @"history", @"cleanup", @"application"]) {
        [gSettings selectPageWithId:pageId];
        [gSettings.window.contentView layoutSubtreeIfNeeded];
        TFSettingPageController *page = [gSettings pageWithId:pageId];
        NSSize fit = [page.view fittingSize];
        if ([pageId isEqualToString:@"general"]) {
            check(fit.height > 500.0 && fit.height < 800.0,
                  "General page must hug its cards instead of stretching to the window.");
        } else if ([pageId isEqualToString:@"audio"]) {
            check(fit.height > 200.0 && fit.height < 380.0,
                  "Audio page must hug its cards instead of leaving a large empty gap.");
        } else if ([pageId isEqualToString:@"history"]) {
            check(fit.height > 60.0 && fit.height < 220.0,
                  "History empty state must hug its toolbar and empty card.");
        } else if ([pageId isEqualToString:@"cleanup"]) {
            check(fit.height > 100.0 && fit.height < 300.0,
                  "Cleanup page must hug its cards instead of stretching.");
        } else if ([pageId isEqualToString:@"application"]) {
            check(fit.height > 300.0 && fit.height < 540.0,
                  "Application page must hug its cards instead of stretching.");
        }
    }
    TFSettingsHistoryPage *history = (TFSettingsHistoryPage *)[gSettings pageWithId:@"history"];
    [history updateRetentionPopoverSize];
    NSSize popoverSize = history.retentionPopover.contentSize;
    check(popoverSize.width == 440.0 && popoverSize.height >= 180.0 && popoverSize.height <= 420.0,
          "History Retention popover must size itself to fit its wrapped rows and status.");
}

static NSUInteger count_constraints_in_tree(NSView *view) {
    NSUInteger count = view.constraints.count;
    for (NSView *sub in view.subviews) count += count_constraints_in_tree(sub);
    return count;
}

static double test_monotonic_ms(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (double)ts.tv_sec * 1000.0 + (double)ts.tv_nsec / 1e6;
}

static double measure_switch_ms(NSString *pageId, NSString *fromPageId, int iterations) {
    NSView *content = gSettings.window.contentView;
    double *samples = (double *)calloc((size_t)iterations, sizeof(double));
    for (int i = 0; i < iterations; i++) {
        @autoreleasepool {
            [gSettings selectPageWithId:fromPageId];
            [content layoutSubtreeIfNeeded];
            double start = test_monotonic_ms();
            [gSettings selectPageWithId:pageId];
            [content layoutSubtreeIfNeeded];
            samples[i] = test_monotonic_ms() - start;
        }
    }
    double *sorted = (double *)calloc((size_t)iterations, sizeof(double));
    for (int i = 0; i < iterations; i++) sorted[i] = samples[i];
    for (int i = 0; i < iterations; i++) {
        for (int j = i + 1; j < iterations; j++) {
            if (sorted[j] < sorted[i]) {
                double tmp = sorted[i];
                sorted[i] = sorted[j];
                sorted[j] = tmp;
            }
        }
    }
    double median = sorted[iterations / 2];
    free(sorted);
    free(samples);
    return median;
}

static void test_layout_reuses_stable_roots_and_refreshes_state(void) {
    reset_env();
    gTestLanguageCount = 94;
    tf_show_settings();
    NSWindow *window = gSettings.window;
    NSRect frame = window.frame;
    frame.size = NSMakeSize(900.0, 640.0);
    [window setFrame:frame display:NO];
    NSView *content = window.contentView;
    [content layoutSubtreeIfNeeded];

    [gSettings selectPageWithId:@"general"];
    [content layoutSubtreeIfNeeded];
    NSView *document = gSettings.contentDocumentView;
    NSView *generalRoot = gSettings.currentContentRootView;
    TFSettingsGeneralPage *general = (TFSettingsGeneralPage *)[gSettings pageWithId:@"general"];
    NSView *generalPageView = general.view;
    check(document != nil && generalRoot != nil && generalPageView != nil,
          "General page must have a stable document and root view.");
    check(general.languagePopup.numberOfItems == 94,
          "Synthetic benchmark fixture must populate 94 language choices.");
    NSUInteger generalConstraints = count_constraints_in_tree(generalRoot);

    // Switching away keeps the cached page root attached and hidden.
    [gSettings selectPageWithId:@"history"];
    [content layoutSubtreeIfNeeded];
    NSUInteger documentConstraints = document.constraints.count;
    check(gSettings.contentDocumentView == document,
          "Page switches must reuse the document view instead of rebuilding it.");
    check(generalRoot.superview == document && generalRoot.hidden,
          "Cached General root must stay attached and hidden while another page is shown.");
    check(gSettings.currentContentRootView != generalRoot &&
          !gSettings.currentContentRootView.hidden &&
          view_tree_contains(gSettings.currentContentRootView, [gSettings pageWithId:@"history"].view),
          "Current page root must be the only visible page root.");

    // Repeated switches reuse the same root, constraints, and page view.
    NSUInteger subviewCount = document.subviews.count;
    for (int i = 0; i < 3; i++) {
        [gSettings selectPageWithId:@"general"];
        [content layoutSubtreeIfNeeded];
        [gSettings selectPageWithId:@"history"];
        [content layoutSubtreeIfNeeded];
    }
    [gSettings selectPageWithId:@"general"];
    [content layoutSubtreeIfNeeded];
    check(gSettings.currentContentRootView == generalRoot && !generalRoot.hidden &&
          view_tree_contains(generalRoot, generalPageView) && generalPageView.window == window,
          "Switching back to General must reuse the same attached root and page view.");
    check(document.subviews.count == subviewCount &&
          count_constraints_in_tree(generalRoot) == generalConstraints &&
          document.constraints.count == documentConstraints,
          "Repeated page switches must not accumulate subviews or constraints.");

    // State changes made while hidden must be reflected when returning.
    CGFloat collapsedHeight = document.frame.size.height;
    [gSettings selectPageWithId:@"history"];
    [content layoutSubtreeIfNeeded];
    [general setPermissionsExpanded:YES animated:NO];
    [gSettings selectPageWithId:@"general"];
    [content layoutSubtreeIfNeeded];
    CGFloat expandedHeight = document.frame.size.height;
    NSSize expandedFit = [generalRoot fittingSize];
    check(general.permissionsExpanded && !general.permissionsDetailView.hidden &&
          expandedHeight > collapsedHeight + 20.0 &&
          fabs(expandedHeight - (expandedFit.height + 48.0)) < 1.5,
          "Expanding permissions while hidden must refresh the document height on return.");
    [general setPermissionsExpanded:NO animated:NO];
    [gSettings selectPageWithId:@"history"];
    [content layoutSubtreeIfNeeded];
    [gSettings selectPageWithId:@"general"];
    [content layoutSubtreeIfNeeded];
    check(fabs(document.frame.size.height - collapsedHeight) < 1.5,
          "Collapsing permissions must restore the original document height.");

    // Width changes must relayout the stable root and document.
    frame.size = NSMakeSize(760.0, 640.0);
    [window setFrame:frame display:NO];
    [gSettings selectPageWithId:@"general"];
    [content layoutSubtreeIfNeeded];
    CGFloat resizedWidth = document.frame.size.width;
    check(resizedWidth < 600.0 &&
          fabs(generalRoot.frame.size.width - (resizedWidth - 56.0)) < 1.5 &&
          fabs(generalPageView.frame.size.width - (resizedWidth - 56.0)) < 1.5,
          "Window resize must update cached page root widths without stale constraints.");
    check(document.frame.size.height >= [generalRoot fittingSize].height + 47.0,
          "Resized document must still fit the reflowed General content.");

    // Search results are transient roots; clearing search removes them cleanly.
    NSUInteger rootsBeforeSearch = document.subviews.count;
    NSUInteger constraintsBeforeSearch = document.constraints.count;
    [gSettings updateSearchQuery:@"microphone"];
    [content layoutSubtreeIfNeeded];
    NSView *searchRoot = gSettings.currentContentRootView;
    check(searchRoot != nil && searchRoot != generalRoot && searchRoot.superview == document &&
          generalRoot.hidden,
          "Search results must be shown as a transient visible root.");
    [gSettings updateSearchQuery:@""];
    [content layoutSubtreeIfNeeded];
    check(gSettings.currentContentRootView == generalRoot && !generalRoot.hidden &&
          !view_tree_contains(document, searchRoot) &&
          document.subviews.count == rootsBeforeSearch &&
          document.constraints.count == constraintsBeforeSearch,
          "Clearing search must remove transient roots and restore the cached page root.");

    // Measured actual page switch (selection + layout) with 94 synthetic languages.
    double median = measure_switch_ms(@"general", @"history", 9);
    printf("INFO\tsettings_layout_switch_general_median_ms\t%.2f\n", median);
    check(median < 30.0,
          "Warm General page switch including layout must avoid rebuilding the full layout.");
}

static void run_settings_layout_benchmark(void) {
    reset_env();
    gTestLanguageCount = 94;
    tf_show_settings();
    NSWindow *window = gSettings.window;
    NSRect frame = window.frame;
    frame.size = NSMakeSize(900.0, 640.0);
    [window setFrame:frame display:NO];
    NSView *content = window.contentView;
    [content layoutSubtreeIfNeeded];
    [gSettings selectPageWithId:@"general"];
    [content layoutSubtreeIfNeeded];
    NSArray<NSString *> *pages = @[@"general", @"audio", @"history", @"cleanup", @"application"];
    for (NSString *pageId in pages) {
        NSString *other = [pageId isEqualToString:@"history"] ? @"general" : @"history";
        double first = measure_switch_ms(pageId, other, 1);
        double median = measure_switch_ms(pageId, other, 9);
        printf("BENCH\tsettings_layout\tselect_plus_layout_%s\tfirst_ms=%.2f\tmedian_ms=%.2f\n",
               pageId.UTF8String, first, median);
    }
    printf("INFO\tsettings_layout_doc\t%.1fx%.1f\n",
           gSettings.contentDocumentView.frame.size.width,
           gSettings.contentDocumentView.frame.size.height);
}

int main(void) {
    @autoreleasepool {
        if (getenv("TF_SETTINGS_LAYOUT_BENCH") != NULL) {
            [NSApplication sharedApplication];
            Method benchMakeKey = class_getInstanceMethod([NSWindow class], @selector(makeKeyAndOrderFront:));
            if (benchMakeKey != NULL) method_setImplementation(benchMakeKey, (IMP)test_noop_make_key);
            Method benchVisible = class_getInstanceMethod([NSWindow class], @selector(isVisible));
            if (benchVisible != NULL) method_setImplementation(benchVisible, (IMP)test_settings_is_visible);
            Method benchActivate = class_getInstanceMethod([NSApplication class], @selector(activate));
            if (benchActivate != NULL) method_setImplementation(benchActivate, (IMP)test_noop_activate);
            NSString *historyRoot = [NSTemporaryDirectory() stringByAppendingPathComponent:
                [NSString stringWithFormat:@"tinyflow-settings-bench-%@", [NSUUID UUID].UUIDString]];
            [[NSFileManager defaultManager] createDirectoryAtPath:historyRoot
                                      withIntermediateDirectories:YES
                                                       attributes:nil
                                                            error:nil];
            tf_history_set_storage_directory([NSURL fileURLWithPath:historyRoot isDirectory:YES]);
            run_settings_layout_benchmark();
            tf_history_set_storage_directory(nil);
            [[NSFileManager defaultManager] removeItemAtPath:historyRoot error:nil];
            return EXIT_SUCCESS;
        }
        [NSApplication sharedApplication];
        Method mMakeKey = class_getInstanceMethod([NSWindow class], @selector(makeKeyAndOrderFront:));
        if (mMakeKey != NULL) method_setImplementation(mMakeKey, (IMP)test_noop_make_key);
        Method mVisible = class_getInstanceMethod([NSWindow class], @selector(isVisible));
        if (mVisible != NULL) method_setImplementation(mVisible, (IMP)test_settings_is_visible);
        Method mActivate = class_getInstanceMethod([NSApplication class], @selector(activate));
        if (mActivate != NULL) method_setImplementation(mActivate, (IMP)test_noop_activate);

        NSString *historyRoot = [NSTemporaryDirectory() stringByAppendingPathComponent:
            [NSString stringWithFormat:@"tinyflow-settings-history-%@", [NSUUID UUID].UUIDString]];
        [[NSFileManager defaultManager] createDirectoryAtPath:historyRoot
                                  withIntermediateDirectories:YES
                                                   attributes:nil
                                                        error:nil];
        tf_history_set_storage_directory([NSURL fileURLWithPath:historyRoot isDirectory:YES]);
        test_shell_pages_search_and_static_english();
        test_dock_icon_and_pages();
        test_layout_hugs_content_and_popover_sizes();
        test_layout_reuses_stable_roots_and_refreshes_state();
        test_update_check_ui();
        test_history_page_ui();
        tf_history_set_storage_directory(nil);
        [[NSFileManager defaultManager] removeItemAtPath:historyRoot error:nil];
        puts("Settings shell, sidebar, search, static English, dock icon, and page controls tests passed.");
    }
    return EXIT_SUCCESS;
}
