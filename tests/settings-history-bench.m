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
    static NSArray *langs;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSMutableArray *a = [NSMutableArray arrayWithCapacity:94];
        [a addObject:@{@"code": @"en", @"name": @"English", @"bytes": @31000000}];
        for (NSInteger i = 1; i < 94; i++) {
            [a addObject:@{
                @"code": [NSString stringWithFormat:@"xx-%03ld", (long)i],
                @"name": [NSString stringWithFormat:@"Synthetic Language %03ld", (long)i],
                @"bytes": @(28000000 + i * 100000),
            }];
        }
        langs = [a copy];
    });
    return langs;
}

NSString *tf_model_canonical_language(NSString *code) {
    return code.length > 0 ? code : @"en";
}

NSURL *tf_model_url_for_language(NSString *code) {
    if ([code isEqualToString:@"en"]) return [NSURL fileURLWithPath:@"/mock/model"];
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
    return @[
        @{ @"uid": @"builtin", @"name": @"MacBook Microphone" },
        @{ @"uid": @"usb-1", @"name": @"Studio USB Microphone" },
        @{ @"uid": @"airpods", @"name": @"AirPods Pro" },
        @{ @"uid": @"display", @"name": @"Studio Display Microphone" },
        @{ @"uid": @"headset", @"name": @"USB Headset" },
        @{ @"uid": @"virtual", @"name": @"Loopback Audio" },
    ];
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

#include <time.h>
#include <math.h>

static volatile NSUInteger gSink = 0;

static BOOL bench_is_visible(id self, SEL _cmd) { (void)self; (void)_cmd; return NO; }

static double bench_now_ms(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (double)ts.tv_sec * 1000.0 + (double)ts.tv_nsec / 1e6;
}

static int bench_cmp_double(const void *a, const void *b) {
    double x = *(const double *)a, y = *(const double *)b;
    return (x > y) - (x < y);
}

static void bench_report(const char *group, const char *name, double *times, int n) {
    qsort(times, (size_t)n, sizeof(double), bench_cmp_double);
    double median = (n % 2) ? times[n / 2] : (times[n / 2 - 1] + times[n / 2]) / 2.0;
    int p95idx = (int)ceil(0.95 * (double)n) - 1;
    if (p95idx < 0) p95idx = 0;
    if (p95idx >= n) p95idx = n - 1;
    printf("BENCH\t%s\t%s\t%d\t%.3f\t%.3f\t%.3f\t%.3f\n",
           group, name, n, median, times[p95idx], times[0], times[n - 1]);
    fflush(stdout);
}

static void bench_run(const char *group, const char *name, int n, void (^block)(void)) {
    double *times = (double *)calloc((size_t)n, sizeof(double));
    for (int i = 0; i < n; i++) {
        @autoreleasepool {
            double t0 = bench_now_ms();
            block();
            times[i] = bench_now_ms() - t0;
        }
    }
    bench_report(group, name, times, n);
    free(times);
}

static void bench_custom(const char *group, const char *name, int n, void (^block)(double *outTimes)) {
    double *times = (double *)calloc((size_t)n, sizeof(double));
    block(times);
    bench_report(group, name, times, n);
    free(times);
}

static NSString *gWorkRoot = nil;

static NSURL *bench_fixture_url(NSInteger count, NSUInteger textBytes) {
    NSString *name = [NSString stringWithFormat:@"history-%ldx%lu", (long)count, (unsigned long)textBytes];
    NSString *dir = [gWorkRoot stringByAppendingPathComponent:name];
    [[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
    return [NSURL fileURLWithPath:dir isDirectory:YES];
}

static void bench_ensure_fixture(NSURL *dir, NSInteger count, NSUInteger textBytes) {
    NSString *jsonPath = [[dir URLByAppendingPathComponent:@"history.json"] path];
    if ([[NSFileManager defaultManager] fileExistsAtPath:jsonPath]) return;
    NSMutableArray *entries = [NSMutableArray arrayWithCapacity:(NSUInteger)count];
    NSArray *apps = @[@"Notes", @"TextEdit", @"Mail", @"Slack", @"Safari", @"Terminal"];
    NSTimeInterval now = [[NSDate date] timeIntervalSince1970];
    for (NSInteger i = 0; i < count; i++) {
        NSString *prefix = [NSString stringWithFormat:
            @"Entry %03ld paragraph: The quick brown fox jumps over the lazy dog near the river café. ", (long)i];
        NSMutableString *text = [NSMutableString stringWithCapacity:textBytes + prefix.length + 32];
        while (text.length < textBytes) [text appendString:prefix];
        if (text.length > textBytes) [text deleteCharactersInRange:NSMakeRange(textBytes, text.length - textBytes)];
        [text appendFormat:@" TAIL-%03ld", (long)i];
        [entries addObject:@{
            @"id": [NSString stringWithFormat:@"entry-%03ld", (long)i],
            @"createdAt": @(now - (double)i * 60.0),
            @"text": [text copy],
            @"language": @"en",
            @"appName": apps[(NSUInteger)i % apps.count],
            @"bundleIdentifier": [NSString stringWithFormat:@"com.example.app%lu", (unsigned long)(i % apps.count)],
            @"durationMs": @(1000 + i),
        }];
    }
    NSDictionary *root = @{ @"schemaVersion": @1, @"entries": entries };
    NSError *error = nil;
    NSData *data = [NSJSONSerialization dataWithJSONObject:root
                                                   options:(NSJSONWritingPrettyPrinted | NSJSONWritingSortedKeys)
                                                     error:&error];
    if (data == nil) {
        fprintf(stderr, "fixture serialize failed: %s\n", error.localizedDescription.UTF8String);
        exit(2);
    }
    if (![data writeToURL:[dir URLByAppendingPathComponent:@"history.json"] atomically:YES]) {
        fprintf(stderr, "fixture write failed\n");
        exit(2);
    }
}

static TFSettingsController *bench_make_controller(NSURL *fixture, BOOL coldDiskLoad) {
    [[TestDefaults standardUserDefaults] reset];
    tf_history_set_storage_directory(fixture);
    if (!coldDiskLoad) (void)tf_history_entries();
    return [[TFSettingsController alloc] init];
}

static void bench_render_view(NSView *view, NSBitmapImageRep *rep) {
    [view cacheDisplayInRect:view.bounds toBitmapImageRep:rep];
}

static NSBitmapImageRep *bench_bitmap_for_view(NSView *view) {
    NSRect b = view.bounds;
    NSInteger w = MAX(1, (NSInteger)llround(b.size.width));
    NSInteger h = MAX(1, (NSInteger)llround(b.size.height));
    return [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL
                                                   pixelsWide:w
                                                   pixelsHigh:h
                                                bitsPerSample:8
                                              samplesPerPixel:4
                                                     hasAlpha:YES
                                                     isPlanar:NO
                                               colorSpaceName:NSCalibratedRGBColorSpace
                                                  bytesPerRow:0
                                                 bitsPerPixel:0];
}


static NSUInteger bench_count_views(NSView *v) {
    NSUInteger n = 1;
    for (NSView *sub in v.subviews) n += bench_count_views(sub);
    return n;
}


static void bench_breakdown_setcontent(TFSettingsController *c, TFSettingPageController *page, NSString *pageId, int iters) {
    double *tRoot = (double *)calloc((size_t)iters, sizeof(double));
    double *tDoc = (double *)calloc((size_t)iters, sizeof(double));
    double *tSetDoc = (double *)calloc((size_t)iters, sizeof(double));
    double *tAdd = (double *)calloc((size_t)iters, sizeof(double));
    double *tLayout = (double *)calloc((size_t)iters, sizeof(double));
    double *tKey = (double *)calloc((size_t)iters, sizeof(double));
    double *tTotal = (double *)calloc((size_t)iters, sizeof(double));
    for (int i = 0; i < iters; i++) {
        @autoreleasepool {
            double a0 = bench_now_ms();
            NSView *root = [c pageRootForPage:page];
            double a1 = bench_now_ms();
            TFSettingFlippedView *doc = [[TFSettingFlippedView alloc] initWithFrame:NSMakeRect(0.0, 0.0, 600.0, 400.0)];
            doc.autoresizingMask = NSViewWidthSizable;
            double a2 = bench_now_ms();
            [c.contentScrollView setDocumentView:doc];
            double a3 = bench_now_ms();
            root.translatesAutoresizingMaskIntoConstraints = NO;
            [doc addSubview:root];
            [NSLayoutConstraint activateConstraints:@[
                [root.topAnchor constraintEqualToAnchor:doc.topAnchor constant:24.0],
                [root.leadingAnchor constraintEqualToAnchor:doc.leadingAnchor constant:28.0],
                [root.trailingAnchor constraintEqualToAnchor:doc.trailingAnchor constant:-28.0],
                [root.bottomAnchor constraintLessThanOrEqualToAnchor:doc.bottomAnchor constant:-24.0],
            ]];
            double a4 = bench_now_ms();
            c.contentDocumentView = doc;
            c.currentContentRootView = root;
            [c layoutContentDocument];
            double a5 = bench_now_ms();
            [c configureKeyViewLoop];
            double a6 = bench_now_ms();
            tRoot[i] = a1 - a0;
            tDoc[i] = a2 - a1;
            tSetDoc[i] = a3 - a2;
            tAdd[i] = a4 - a3;
            tLayout[i] = a5 - a4;
            tKey[i] = a6 - a5;
            tTotal[i] = a6 - a0;
        }
    }
    NSString *prefix = [NSString stringWithFormat:@"breakdown_%@", pageId];
    bench_report("setcontent_parts", [[prefix stringByAppendingString:@"_pageRoot"] UTF8String], tRoot, iters);
    bench_report("setcontent_parts", [[prefix stringByAppendingString:@"_newDoc"] UTF8String], tDoc, iters);
    bench_report("setcontent_parts", [[prefix stringByAppendingString:@"_setDocumentView"] UTF8String], tSetDoc, iters);
    bench_report("setcontent_parts", [[prefix stringByAppendingString:@"_addSubview_constraints"] UTF8String], tAdd, iters);
    bench_report("setcontent_parts", [[prefix stringByAppendingString:@"_layoutContentDocument"] UTF8String], tLayout, iters);
    bench_report("setcontent_parts", [[prefix stringByAppendingString:@"_configureKeyViewLoop"] UTF8String], tKey, iters);
    bench_report("setcontent_parts", [[prefix stringByAppendingString:@"_total"] UTF8String], tTotal, iters);
    free(tRoot); free(tDoc); free(tSetDoc); free(tAdd); free(tLayout); free(tKey); free(tTotal);
}


static void bench_fresh_page_layout_detail(int iters) {
    double *tBuild = (double *)calloc((size_t)iters, sizeof(double));
    double *tPageLayout = (double *)calloc((size_t)iters, sizeof(double));
    double *tPageFit = (double *)calloc((size_t)iters, sizeof(double));
    double *tRootLayout = (double *)calloc((size_t)iters, sizeof(double));
    double *tRootFit = (double *)calloc((size_t)iters, sizeof(double));
    double *tDocLayout = (double *)calloc((size_t)iters, sizeof(double));
    for (int i = 0; i < iters; i++) {
        @autoreleasepool {
            double a0 = bench_now_ms();
            TFSettingSearchRegistry *r = [[TFSettingSearchRegistry alloc] init];
            TFSettingPageController *p = tf_settings_general_page(r);
            double a1 = bench_now_ms();
            [p.view setFrameSize:NSMakeSize(623.0, 696.0)];
            [p.view layoutSubtreeIfNeeded];
            double a2 = bench_now_ms();
            NSSize fit = [p.view fittingSize];
            gSink ^= (NSUInteger)llround(fit.height);
            double a3 = bench_now_ms();
            NSStackView *root = tf_settings_vstack(@[
                tf_settings_label(p.title, [NSFont systemFontOfSize:22.0 weight:NSFontWeightSemibold], [NSColor labelColor]),
                p.view,
            ], 16.0);
            for (NSView *v in root.arrangedSubviews) [v.widthAnchor constraintEqualToAnchor:root.widthAnchor].active = YES;
            TFSettingFlippedView *doc = [[TFSettingFlippedView alloc] initWithFrame:NSMakeRect(0.0, 0.0, 679.0, 640.0)];
            doc.autoresizingMask = NSViewWidthSizable;
            root.translatesAutoresizingMaskIntoConstraints = NO;
            [doc addSubview:root];
            [NSLayoutConstraint activateConstraints:@[
                [root.topAnchor constraintEqualToAnchor:doc.topAnchor constant:24.0],
                [root.leadingAnchor constraintEqualToAnchor:doc.leadingAnchor constant:28.0],
                [root.trailingAnchor constraintEqualToAnchor:doc.trailingAnchor constant:-28.0],
                [root.bottomAnchor constraintLessThanOrEqualToAnchor:doc.bottomAnchor constant:-24.0],
            ]];
            [root layoutSubtreeIfNeeded];
            double a4 = bench_now_ms();
            NSSize rfit = [root fittingSize];
            gSink ^= (NSUInteger)llround(rfit.height);
            double a5 = bench_now_ms();
            doc.frame = NSMakeRect(0.0, 0.0, 679.0, MAX(ceil(rfit.height) + 48.0, 640.0));
            [doc layoutSubtreeIfNeeded];
            double a6 = bench_now_ms();
            tBuild[i] = a1 - a0;
            tPageLayout[i] = a2 - a1;
            tPageFit[i] = a3 - a2;
            tRootLayout[i] = a4 - a3;
            tRootFit[i] = a5 - a4;
            tDocLayout[i] = a6 - a5;
        }
    }
    bench_report("fresh_general", "build_page", tBuild, iters);
    bench_report("fresh_general", "page_view_layoutSubtree", tPageLayout, iters);
    bench_report("fresh_general", "page_view_fittingSize", tPageFit, iters);
    bench_report("fresh_general", "root_wrapper_layoutSubtree", tRootLayout, iters);
    bench_report("fresh_general", "root_wrapper_fittingSize", tRootFit, iters);
    bench_report("fresh_general", "doc_layoutSubtree", tDocLayout, iters);
    free(tBuild); free(tPageLayout); free(tPageFit); free(tRootLayout); free(tRootFit); free(tDocLayout);
}

static void bench_diagnostics(int iters) {
    NSURL *emptyDir = [NSURL fileURLWithPath:[gWorkRoot stringByAppendingPathComponent:@"empty-history"] isDirectory:YES];
    [[NSFileManager defaultManager] createDirectoryAtPath:emptyDir.path withIntermediateDirectories:YES attributes:nil error:nil];
    [[NSFileManager defaultManager] removeItemAtURL:[emptyDir URLByAppendingPathComponent:@"history.json"] error:nil];
    tf_history_set_storage_directory(emptyDir);

    typedef TFSettingPageController *(^PageFactory)(TFSettingSearchRegistry *);
    NSArray *names = @[@"general", @"audio", @"history", @"cleanup", @"application"];
    NSArray *factories = @[
        ^TFSettingPageController *(TFSettingSearchRegistry *r) { return tf_settings_general_page(r); },
        ^TFSettingPageController *(TFSettingSearchRegistry *r) { return tf_settings_audio_page(r); },
        ^TFSettingPageController *(TFSettingSearchRegistry *r) { return tf_settings_history_page(r); },
        ^TFSettingPageController *(TFSettingSearchRegistry *r) { return tf_settings_cleanup_page(r); },
        ^TFSettingPageController *(TFSettingSearchRegistry *r) { return tf_settings_application_page(r); },
    ];
    for (NSUInteger i = 0; i < names.count; i++) {
        PageFactory factory = factories[i];
        NSString *name = names[i];
        bench_run("diag_page_build", [NSString stringWithFormat:@"build_%@", name].UTF8String, iters, ^{
            TFSettingSearchRegistry *r = [[TFSettingSearchRegistry alloc] init];
            TFSettingPageController *p = factory(r);
            gSink ^= bench_count_views(p.view);
        });
    }
    // Page build view counts once.
    for (NSUInteger i = 0; i < names.count; i++) {
        PageFactory factory = factories[i];
        TFSettingSearchRegistry *r = [[TFSettingSearchRegistry alloc] init];
        TFSettingPageController *p = factory(r);
        printf("INFO\tdiag_page_views\t%s\t%lu\n", [names[i] UTF8String], (unsigned long)bench_count_views(p.view));
    }

    TFSettingsController *c = bench_make_controller(emptyDir, NO);
    NSView *content = c.window.contentView;
    [content layoutSubtreeIfNeeded];
    printf("INFO\tdiag_scroll_content_size\t%.1fx%.1f\n",
           c.contentScrollView.contentSize.width, c.contentScrollView.contentSize.height);
    for (NSString *pageId in names) {
        TFSettingPageController *page = [c pageWithId:pageId];
        [c selectPageWithId:pageId];
        [content layoutSubtreeIfNeeded];
        bench_run("diag_layout", [NSString stringWithFormat:@"page_view_layoutSubtree_%@", pageId].UTF8String, iters, ^{
            [page.view layoutSubtreeIfNeeded];
        });
        bench_run("diag_layout", [NSString stringWithFormat:@"page_view_fittingSize_%@", pageId].UTF8String, iters, ^{
            NSSize s = [page.view fittingSize];
            gSink ^= (NSUInteger)llround(s.height);
        });
        bench_run("diag_layout", [NSString stringWithFormat:@"content_root_fittingSize_%@", pageId].UTF8String, iters, ^{
            NSSize s = [c.currentContentRootView fittingSize];
            gSink ^= (NSUInteger)llround(s.height);
        });
        bench_run("diag_layout", [NSString stringWithFormat:@"layoutContentDocument_%@", pageId].UTF8String, iters, ^{
            [c layoutContentDocument];
        });
        bench_run("diag_switch", [NSString stringWithFormat:@"pageRootForPage_%@", pageId].UTF8String, iters, ^{
            NSView *r = [c pageRootForPage:page];
            gSink ^= (NSUInteger)r.subviews.count;
        });
        bench_run("diag_switch", [NSString stringWithFormat:@"pageRoot_plus_setContentRoot_%@", pageId].UTF8String, iters, ^{
            NSView *r = [c pageRootForPage:page];
            [c setContentRoot:r];
        });
        NSSize fit = [page.view fittingSize];
        printf("INFO\tdiag_fit\t%s\t%.1fx%.1f\n", pageId.UTF8String, fit.width, fit.height);
    }
    // Window/controller lifecycle check: does creating a fresh controller leak windows?
    printf("INFO\twindows_before\t%lu\n", (unsigned long)NSApp.windows.count);
    for (int i = 0; i < 3; i++) {
        @autoreleasepool {
            TFSettingsController *x = bench_make_controller(emptyDir, NO);
            printf("INFO\twindows_after_create_%d\t%lu\n", i, (unsigned long)NSApp.windows.count);
            [x.window close];
        }
        printf("INFO\twindows_after_pool_%d\t%lu\n", i, (unsigned long)NSApp.windows.count);
    }

    // Breakdown of setContentRoot pieces.
    for (NSString *pageId in names) {
        TFSettingPageController *page = [c pageWithId:pageId];
        bench_breakdown_setcontent(c, page, pageId, iters);
    }
    bench_fresh_page_layout_detail(iters);
    (void)c;
}

static void bench_run_fixture(NSInteger count, NSUInteger textBytes, int iters) {
    NSURL *fixture = bench_fixture_url(count, textBytes);
    bench_ensure_fixture(fixture, count, textBytes);
    NSString *sizeLabel = [NSString stringWithFormat:@"%ldx%luKiB", (long)count, (unsigned long)(textBytes / 1024)];
    printf("\nFIXTURE\t%s\tpath=%s\n", sizeLabel.UTF8String, fixture.path.UTF8String);

    // Disk load (cold history cache each iteration).
    bench_run("history_load", [NSString stringWithFormat:@"%@_cold_json_load", sizeLabel].UTF8String, iters, ^{
        tf_history_set_storage_directory(fixture);
        NSArray *entries = tf_history_entries();
        if (entries.count != (NSUInteger)count) { fprintf(stderr, "load count mismatch %lu\n", (unsigned long)entries.count); exit(2); }
    });

    // Ensure loaded and measure pure search paths.
    tf_history_set_storage_directory(fixture);
    NSArray<TFHistoryEntry *> *entries = tf_history_entries();
    if (entries.count != (NSUInteger)count) exit(2);
    TFHistoryEntry *first = entries.firstObject;
    TFHistoryEntry *last = entries.lastObject;

    bench_run("history_search", [NSString stringWithFormat:@"%@_empty", sizeLabel].UTF8String, iters, ^{
        NSArray *r = tf_history_search(@"");
        if (r.count != (NSUInteger)count) exit(2);
    });
    bench_run("history_search", [NSString stringWithFormat:@"%@_absent_zzzz", sizeLabel].UTF8String, iters, ^{
        NSArray *r = tf_history_search(@"zzzz-not-present");
        if (r.count != 0) exit(2);
    });
    bench_run("history_search", [NSString stringWithFormat:@"%@_early_quick", sizeLabel].UTF8String, iters, ^{
        NSArray *r = tf_history_search(@"quick");
        if (r.count != (NSUInteger)count) exit(2);
    });
    bench_run("history_search", [sizeLabel stringByAppendingString:@"_tail_last"].UTF8String, iters, ^{
        NSArray *r = tf_history_search([NSString stringWithFormat:@"TAIL-%03ld", (long)(count - 1)]);
        if (r.count != 1) exit(2);
    });
    bench_run("history_search", [NSString stringWithFormat:@"%@_two_terms_quick_absent", sizeLabel].UTF8String, iters, ^{
        NSArray *r = tf_history_search(@"quick zzzz-not-present");
        if (r.count != 0) exit(2);
    });

    bench_run("history_snippet", [NSString stringWithFormat:@"%@_preview_first", sizeLabel].UTF8String, 30, ^{
        NSString *s = tf_history_preview_snippet(first.text);
        gSink ^= s.length;
    });

    // Standalone NSTextView detail text assignment + layout (matches detail view config).
    NSTextView *probe = [[NSTextView alloc] initWithFrame:NSMakeRect(0.0, 0.0, 520.0, 140.0)];
    probe.editable = NO; probe.selectable = YES; probe.richText = NO; probe.drawsBackground = NO;
    probe.font = [NSFont systemFontOfSize:13.0]; probe.textColor = [NSColor labelColor];
    probe.textContainerInset = NSMakeSize(6.0, 6.0);
    probe.verticallyResizable = YES; probe.horizontallyResizable = NO;
    probe.textContainer.containerSize = NSMakeSize(0.0, CGFLOAT_MAX);
    probe.textContainer.widthTracksTextView = YES;
    bench_run("detail_textview", [NSString stringWithFormat:@"%@_set_string_and_layout", sizeLabel].UTF8String, iters, ^{
        probe.string = first.text;
        [probe.layoutManager ensureLayoutForTextContainer:probe.textContainer];
    });

    // Settings controller cold/warm open.
    bench_run("settings_open", [NSString stringWithFormat:@"%@_cold_open_incl_json_load", sizeLabel].UTF8String, iters, ^{
        TFSettingsController *c = bench_make_controller(fixture, YES);
        if (c.pageControllers.count != 5) exit(2);
        [c.window close];
    });
    bench_run("settings_open", [NSString stringWithFormat:@"%@_warm_open_loaded", sizeLabel].UTF8String, iters, ^{
        TFSettingsController *c = bench_make_controller(fixture, NO);
        if (c.pageControllers.count != 5) exit(2);
        [c.window close];
    });

    // Long-lived controller for UI interaction measurements.
    TFSettingsController *c = bench_make_controller(fixture, NO);
    NSWindow *win = c.window;
    NSView *content = win.contentView;
    [content layoutSubtreeIfNeeded];
    printf("INFO\twindow_frame\t%.1fx%.1f\tcontent_bounds\t%.1fx%.1f\n",
           win.frame.size.width, win.frame.size.height, content.bounds.size.width, content.bounds.size.height);

    // Page switching: select target from history/general.
    NSArray<NSString *> *pages = @[@"general", @"audio", @"history", @"cleanup", @"application"];
    for (NSString *pageId in pages) {
        NSString *other = [pageId isEqualToString:@"history"] ? @"general" : @"history";
        double *selectTimes = (double *)calloc((size_t)iters, sizeof(double));
        double *layoutTimes = (double *)calloc((size_t)iters, sizeof(double));
        for (int i = 0; i < iters; i++) {
            @autoreleasepool {
                [c selectPageWithId:other];
                [content layoutSubtreeIfNeeded];
                double t0 = bench_now_ms();
                [c selectPageWithId:pageId];
                double t1 = bench_now_ms();
                [content layoutSubtreeIfNeeded];
                double t2 = bench_now_ms();
                selectTimes[i] = t1 - t0;
                layoutTimes[i] = t2 - t1;
            }
        }
        bench_report("page_switch", [NSString stringWithFormat:@"%@_select_%@", sizeLabel, pageId].UTF8String, selectTimes, iters);
        bench_report("page_switch", [NSString stringWithFormat:@"%@_extra_layout_%@", sizeLabel, pageId].UTF8String, layoutTimes, iters);
        free(selectTimes); free(layoutTimes);
    }

    // Render each page offscreen (after selecting + layout).
    for (NSString *pageId in pages) {
        [c selectPageWithId:pageId];
        [content layoutSubtreeIfNeeded];
        NSBitmapImageRep *rep = bench_bitmap_for_view(content);
        bench_render_view(content, rep); // warm
        bench_run("render_page", [NSString stringWithFormat:@"%@_cacheDisplay_%@", sizeLabel, pageId].UTF8String, iters, ^{
            bench_render_view(content, rep);
        });
    }

    // History page interactions.
    [c selectPageWithId:@"history"];
    [content layoutSubtreeIfNeeded];
    TFSettingsHistoryPage *history = (TFSettingsHistoryPage *)[c pageWithId:@"history"];
    [history.searchField setStringValue:@""];
    [history searchChanged:history.searchField];
    [content layoutSubtreeIfNeeded];
    printf("INFO\thistory_table\trows=%ld\tsubviews=%lu\tcontentRowHidden=%d\temptyHidden=%d\n",
           (long)history.historyTable.numberOfRows, (unsigned long)history.historyTable.subviews.count,
           history.contentRow.hidden, history.emptyStateView.hidden);

    bench_run("history_refresh", [NSString stringWithFormat:@"%@_refreshPage_with_layout", sizeLabel].UTF8String, iters, ^{
        [history refreshPage];
        [content layoutSubtreeIfNeeded];
    });
    bench_run("history_detail", [NSString stringWithFormat:@"%@_updateDetail_selected_first", sizeLabel].UTF8String, iters, ^{
        history.selectedEntryId = first.entryId;
        [history updateDetail];
    });
    bench_run("history_detail", [NSString stringWithFormat:@"%@_updateDetail_selected_last", sizeLabel].UTF8String, iters, ^{
        history.selectedEntryId = last.entryId;
        [history updateDetail];
    });

    // Row selection -> delegate -> detail update.
    double *selTimes = (double *)calloc((size_t)iters, sizeof(double));
    for (int i = 0; i < iters; i++) {
        @autoreleasepool {
            [history.searchField setStringValue:@""];
            [history searchChanged:history.searchField];
            [content layoutSubtreeIfNeeded];
            NSUInteger row = (i % 2 == 0) ? (NSUInteger)(count - 1) : 0;
            double t0 = bench_now_ms();
            [history.historyTable selectRowIndexes:[NSIndexSet indexSetWithIndex:row] byExtendingSelection:NO];
            [history tableViewSelectionDidChange:[NSNotification notificationWithName:NSTableViewSelectionDidChangeNotification object:history.historyTable]];
            [content layoutSubtreeIfNeeded];
            selTimes[i] = bench_now_ms() - t0;
        }
    }
    bench_report("history_select", [NSString stringWithFormat:@"%@_select_last_or_first_with_layout", sizeLabel].UTF8String, selTimes, iters);
    free(selTimes);

    // Search queries through real page action + layout.
    NSArray<NSString *> *queries = @[@"", @"quick", @"zzzz-not-present", [NSString stringWithFormat:@"TAIL-%03ld", (long)(count - 1)], @"quick zzzz-not-present"];
    NSArray<NSString *> *queryNames = @[@"clear", @"early_quick", @"absent_zzzz", @"tail_last", @"two_terms"];
    for (NSUInteger qi = 0; qi < queries.count; qi++) {
        NSString *q = queries[qi];
        NSString *qn = queryNames[qi];
        bench_run("history_search_ui", [NSString stringWithFormat:@"%@_searchChanged_%@", sizeLabel, qn].UTF8String, iters, ^{
            [history.searchField setStringValue:q];
            [history searchChanged:history.searchField];
            [content layoutSubtreeIfNeeded];
        });
    }

    // Reset search to empty for scroll/render tests.
    [history.searchField setStringValue:@""];
    [history searchChanged:history.searchField];
    [content layoutSubtreeIfNeeded];

    // Scroll top -> bottom -> top.
    double *scrollTimes = (double *)calloc((size_t)iters, sizeof(double));
    for (int i = 0; i < iters; i++) {
        @autoreleasepool {
            [history.historyTable scrollRowToVisible:0];
            [content layoutSubtreeIfNeeded];
            double t0 = bench_now_ms();
            [history.historyTable scrollRowToVisible:(NSInteger)(count - 1)];
            [content layoutSubtreeIfNeeded];
            scrollTimes[i] = bench_now_ms() - t0;
        }
    }
    bench_report("history_scroll", [NSString stringWithFormat:@"%@_row0_to_row%ld_layout", sizeLabel, (long)(count - 1)].UTF8String, scrollTimes, iters);
    free(scrollTimes);

    NSBitmapImageRep *historyRep = bench_bitmap_for_view(content);
    bench_render_view(content, historyRep);
    bench_run("render_page", [NSString stringWithFormat:@"%@_cacheDisplay_history_scrolled", sizeLabel].UTF8String, iters, ^{
        bench_render_view(content, historyRep);
    });
    printf("INFO\thistory_table_after_scroll\tsubviews=%lu\n", (unsigned long)history.historyTable.subviews.count);

    // refreshAll (all pages refresh, including history reload + detail text).
    [c selectPageWithId:@"history"];
    [content layoutSubtreeIfNeeded];
    bench_run("settings_refresh", [NSString stringWithFormat:@"%@_refreshAll_selected_history", sizeLabel].UTF8String, iters, ^{
        [c refreshAll];
        [content layoutSubtreeIfNeeded];
    });

    // General page operations.
    [c selectPageWithId:@"general"];
    [content layoutSubtreeIfNeeded];
    TFSettingPageController *general = [c pageWithId:@"general"];
    bench_run("general_page", [NSString stringWithFormat:@"%@_refreshPage_with_layout", sizeLabel].UTF8String, iters, ^{
        [general refreshPage];
        [content layoutSubtreeIfNeeded];
    });
    bench_run("general_page", [NSString stringWithFormat:@"%@_refreshPermissions_with_layout", sizeLabel].UTF8String, iters, ^{
        [general refreshPermissions];
        [content layoutSubtreeIfNeeded];
    });

    // Global Settings search per keystroke.
    NSArray<NSString *> *settingsQueries = @[@"m", @"mi", @"mic", @"microphone", @"zzzz-no-such-setting", @""];
    for (NSString *q in settingsQueries) {
        NSString *qn = q.length == 0 ? @"empty" : [q stringByReplacingOccurrencesOfString:@"-" withString:@"_"];
        bench_run("settings_search", [NSString stringWithFormat:@"%@_query_%@", sizeLabel, qn].UTF8String, iters, ^{
            [c updateSearchQuery:q];
            [content layoutSubtreeIfNeeded];
        });
    }
    printf("INFO\tsettings_search_last_entries\tcount=%lu\trows=%lu\n",
           (unsigned long)c.searchResultEntries.count, (unsigned long)c.searchResultRowViews.count);

    // Keep autoreleased objects from accumulating before next fixture.
    // Close the benchmark window so subsequent fixtures start from one window.
    [c.window close];
    (void)c;
}

int main(void) {
    @autoreleasepool {
        const char *envRoot = getenv("TF_BENCH_ROOT");
        NSString *benchRoot = envRoot != NULL && envRoot[0] != '\0'
            ? [NSString stringWithUTF8String:envRoot]
            : [NSTemporaryDirectory() stringByAppendingPathComponent:@"tinyflow-history-bench"];
        NSString *benchHome = [benchRoot stringByAppendingPathComponent:@"home"];
        setenv("CFFIXED_USER_HOME", benchHome.UTF8String, 1);
        [[NSFileManager defaultManager] createDirectoryAtPath:benchHome
                                  withIntermediateDirectories:YES attributes:nil error:nil];
        gWorkRoot = [benchRoot stringByAppendingPathComponent:@"work"];
        [[NSFileManager defaultManager] createDirectoryAtPath:gWorkRoot
                                  withIntermediateDirectories:YES attributes:nil error:nil];

        [NSApplication sharedApplication];
        Method mMakeKey = class_getInstanceMethod([NSWindow class], @selector(makeKeyAndOrderFront:));
        if (mMakeKey != NULL) method_setImplementation(mMakeKey, (IMP)test_noop_make_key);
        Method mVisible = class_getInstanceMethod([NSWindow class], @selector(isVisible));
        if (mVisible != NULL) method_setImplementation(mVisible, (IMP)bench_is_visible);
        Method mActivate = class_getInstanceMethod([NSApplication class], @selector(activate));
        if (mActivate != NULL) method_setImplementation(mActivate, (IMP)test_noop_activate);

        // Ensure no user data is touched before any framework call.
        tf_history_set_storage_directory([NSURL fileURLWithPath:[gWorkRoot stringByAppendingPathComponent:@"unused-empty"] isDirectory:YES]);

        int iters = 5;
        const char *envIters = getenv("TF_BENCH_ITERS");
        if (envIters != NULL && atoi(envIters) > 0) iters = atoi(envIters);

        printf("META\tstart\t%.3f\n", bench_now_ms());
        printf("META\tpid\t%d\n", getpid());
        printf("META\titers\t%d\n", iters);

        if (getenv("TF_BENCH_DIAG") != NULL) bench_diagnostics(iters);
        if (getenv("TF_BENCH_ONLY_DIAG") != NULL) { printf("META\tdone\t%.3f\n", bench_now_ms()); return 0; }

        // Icon / language menu microbenchmarks.
        bench_run("icon", "symbol_icloud_1call", 200, ^{
            NSImage *img = tf_settings_symbol(@"icloud.and.arrow.down", 12.0, NSFontWeightRegular, @"Download required");
            gSink ^= (NSUInteger)(img != nil);
        });
        bench_run("icon", "symbol_checkmark_1call", 200, ^{
            NSImage *img = tf_settings_symbol(@"checkmark.circle.fill", 10.0, NSFontWeightSemibold, @"check");
            gSink ^= (NSUInteger)(img != nil);
        });
        NSPopUpButton *popup = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
        bench_run("language_popup", "fill_94_items_one_call", iters, ^{
            tf_bridge_fill_languages(popup, @"en", NO);
            gSink ^= (NSUInteger)popup.numberOfItems;
        });
        bench_run("language_popup", "fill_94_items_then_select_only", 30, ^{
            // Mimic refreshLanguageControls:NO path (no menu refill).
            for (NSMenuItem *item in popup.itemArray) {
                if ([item.representedObject isEqual:@"en"]) { [popup selectItem:item]; break; }
            }
        });

        NSArray<NSNumber *> *fixtureSizes = @[@4096, @65536, @262144];
        const char *envSizes = getenv("TF_BENCH_SIZES");
        if (envSizes != NULL && envSizes[0] != '\0') {
            NSMutableArray *tmp = [NSMutableArray array];
            for (NSString *s in [[NSString stringWithUTF8String:envSizes] componentsSeparatedByString:@","]) {
                [tmp addObject:@(s.integerValue)];
            }
            fixtureSizes = tmp;
        }
        for (NSNumber *sizeNum in fixtureSizes) {
            bench_run_fixture(200, (NSUInteger)sizeNum.unsignedLongLongValue, iters);
        }

        tf_history_set_storage_directory(nil);
        printf("META\tdone\t%.3f\tsink=%lu\n", bench_now_ms(), (unsigned long)gSink);
    }
    return 0;
}
