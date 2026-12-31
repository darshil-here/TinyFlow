#import <ApplicationServices/ApplicationServices.h>
#import <AVFoundation/AVFoundation.h>
#import <AppKit/AppKit.h>
#import <ServiceManagement/ServiceManagement.h>

#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "tinyflow-ui.h"
#include "tinyflow-models.h"

/*
 * Permission-free tests for TFFnBubbleController, TFFnWaveformView,
 * tf_update_overlay_with_mode(), and tf_audio_compute_level().
 * Never touches TCC, user defaults on disk, live audio, clipboard, or focus.
 *
 * Optional: pass --snapshot <dir> to write native PNG captures of the bubble
 * in quiet-dot and active-speech states (offscreen bitmap rendering).
 */

static BOOL gTestAXReady = NO;
static BOOL gTestFnReady = NO;
static BOOL gTestReduceMotion = NO;
static BOOL gTestReduceTransparency = NO;
static BOOL gTestIncreaseContrast = NO;
static float gTestAudioLevel = 0.0f;

static float test_level_provider(void) { return gTestAudioLevel; }

@interface TestBubbleDefaults : NSObject
@property (nonatomic, strong) NSMutableDictionary<NSString *, id> *store;
+ (instancetype)standardUserDefaults;
- (nullable id)objectForKey:(NSString *)key;
- (nullable NSString *)stringForKey:(NSString *)key;
- (BOOL)boolForKey:(NSString *)key;
- (NSInteger)integerForKey:(NSString *)key;
- (void)setObject:(nullable id)value forKey:(NSString *)key;
- (void)setBool:(BOOL)value forKey:(NSString *)key;
- (void)setInteger:(NSInteger)value forKey:(NSString *)key;
@end

@implementation TestBubbleDefaults
+ (instancetype)standardUserDefaults {
    static TestBubbleDefaults *d = nil;
    if (d == nil) {
        d = [TestBubbleDefaults new];
        d.store = [NSMutableDictionary dictionary];
    }
    return d;
}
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

@interface TestBubbleSMAppService : NSObject
@property (nonatomic, assign) SMAppServiceStatus status;
+ (instancetype)mainAppService;
- (BOOL)registerAndReturnError:(NSError **)error;
- (BOOL)unregisterAndReturnError:(NSError **)error;
@end

@implementation TestBubbleSMAppService
+ (instancetype)mainAppService {
    static TestBubbleSMAppService *service = nil;
    if (service == nil) {
        service = [TestBubbleSMAppService new];
        service.status = SMAppServiceStatusNotRegistered;
    }
    return service;
}
- (BOOL)registerAndReturnError:(NSError **)error { (void)error; return NO; }
- (BOOL)unregisterAndReturnError:(NSError **)error { (void)error; return NO; }
@end

@interface TestBubbleWorkspace : NSObject
+ (instancetype)sharedWorkspace;
- (BOOL)openURL:(NSURL *)url;
- (void)activateFileViewerSelectingURLs:(NSArray<NSURL *> *)fileURLs;
- (NSNotificationCenter *)notificationCenter;
@property (nonatomic, readonly) BOOL accessibilityDisplayShouldReduceTransparency;
@property (nonatomic, readonly) BOOL accessibilityDisplayShouldIncreaseContrast;
@property (nonatomic, readonly) BOOL accessibilityDisplayShouldReduceMotion;
@end

@implementation TestBubbleWorkspace
+ (instancetype)sharedWorkspace {
    static TestBubbleWorkspace *w = nil;
    if (w == nil) w = [TestBubbleWorkspace new];
    return w;
}
- (BOOL)openURL:(NSURL *)url { (void)url; return YES; }
- (void)activateFileViewerSelectingURLs:(NSArray<NSURL *> *)fileURLs { (void)fileURLs; }
- (NSNotificationCenter *)notificationCenter { return [NSNotificationCenter defaultCenter]; }
- (BOOL)accessibilityDisplayShouldReduceTransparency { return gTestReduceTransparency; }
- (BOOL)accessibilityDisplayShouldIncreaseContrast { return gTestIncreaseContrast; }
- (BOOL)accessibilityDisplayShouldReduceMotion { return gTestReduceMotion; }
@end

NSString *tf_bundle_version_label(void) { return @"0.2.0 (2)"; }
NSString *tf_diagnostics_text(void) { return @"TinyFlow 0.2.0 (2)"; }
BOOL tf_copy_diagnostics_text(void) { return YES; }
BOOL tf_has_last_transcript(void) { return NO; }
BOOL tf_copy_last_transcript(void) { return NO; }
void tf_request_dictation_toggle(void) {}
void tf_request_fn_access(void) {}
void tf_prompt_accessibility(void) {}
BOOL tf_fn_access_ready(void) { return gTestFnReady; }
BOOL tf_fn_listen_access_granted(void) { return gTestFnReady; }
BOOL tf_toggle_shortcut_try_register(int32_t keycode, uint32_t modifiers, NSString * _Nullable * _Nullable errorMessage) {
    (void)keycode; (void)modifiers; (void)errorMessage;
    return YES;
}
BOOL tf_toggle_shortcut_registered(void) { return NO; }
NSString * _Nullable tf_toggle_shortcut_error_message(void) { return nil; }
BOOL tf_auto_paste_access_ready(void) { return gTestAXReady; }
BOOL tf_auto_paste_ax_trusted(void) { return gTestAXReady; }
void tf_input_preferences_changed(void) {}
void tf_relaunch_app(void) {}
NSInteger tf_duplicate_instance_count(void) { return 0; }
NSString *tf_setting_language(void) { return @"en"; }
NSString *tf_setting_microphone_uid(void) { return @""; }
BOOL tf_setting_prefer_builtin_mic(void) { return YES; }
BOOL tf_setting_turn_off_mic_when_not_dictating(void) { return YES; }
TFOtherAudioAction tf_setting_other_audio_action(void) { return TFOtherAudioActionDoNothing; }
uint32_t tf_setting_dictation_key(void) { return TF_DICTATION_KEY_RIGHT_OPTION; }
BOOL tf_setting_double_tap_enabled(void) { return YES; }
TFShortcutKeyFamily tf_setting_shortcut_key_family(void) { return TFShortcutKeyFamilyOption; }
TFShortcutSide tf_setting_shortcut_side(void) { return TFShortcutSideRight; }
TFShortcutMode tf_setting_shortcut_mode(void) { return TFShortcutModeHoldOrDoubleTap; }
TinyFlowToggleShortcut tf_setting_toggle_shortcut(void) { return tf_toggle_shortcut_none(); }
BOOL tf_setting_auto_paste(void) { return YES; }
BOOL tf_setting_setup_completed(void) { return NO; }
void tf_set_pref_language(NSString *code) { (void)code; }
void tf_set_pref_mic(NSString *uid) { (void)uid; }
void tf_mark_setup_done(void) {}
void tf_settings_show_window(void) {}
void tf_settings_refresh_all(void) {}
void tf_settings_refresh_permissions(void) {}
void tf_settings_refresh_language_controls(BOOL reloadMenu) { (void)reloadMenu; }
void tf_settings_refresh_live_status(void) {}

// The UI is compiled directly into this test without the model installer.
NSArray<NSDictionary<NSString *, id> *> *tf_model_languages(void) {
    return @[@{@"code": @"en", @"name": @"English", @"bytes": @0}];
}
NSString *tf_model_canonical_language(NSString *code) { (void)code; return @"en"; }
NSURL *tf_model_url_for_language(NSString *code) { (void)code; return [NSURL fileURLWithPath:@"/mock/model"]; }
void tf_model_install_language(NSString *code, void (^progress)(double), void (^completion)(NSError *)) {
    (void)code;
    (void)progress;
    completion(nil);
}
void tf_model_migrate_legacy_default(void) {}

#define NSUserDefaults TestBubbleDefaults
#define NSWorkspace TestBubbleWorkspace
#define SMAppService TestBubbleSMAppService
#import "../native/interface.m"
#undef SMAppService
#undef NSWorkspace
#undef NSUserDefaults

static void check(BOOL condition, const char *message) {
    if (!condition) {
        fprintf(stderr, "FAIL: %s\n", message);
        exit(EXIT_FAILURE);
    }
}

static void pump_runloop(NSTimeInterval seconds) {
    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:seconds];
    [[NSRunLoop mainRunLoop] runUntilDate:deadline];
}

static BOOL view_contains_text_field(NSView *view) {
    if ([view isKindOfClass:[NSTextField class]]) return YES;
    for (NSView *sub in view.subviews) {
        if (view_contains_text_field(sub)) return YES;
    }
    return NO;
}

static BOOL view_contains_visible_text_field(NSView *view) {
    if ([view isKindOfClass:[NSTextField class]] && !view.hidden) return YES;
    for (NSView *sub in view.subviews) {
        if (view_contains_visible_text_field(sub)) return YES;
    }
    return NO;
}

static CGFloat color_alpha_at(NSAttributedString *attr, NSUInteger index) {
    NSColor *c = [attr attribute:NSForegroundColorAttributeName atIndex:index effectiveRange:NULL];
    return c != nil ? c.alphaComponent : -1.0;
}

static void test_audio_level_bounds(void) {
    check(tf_audio_compute_level(NULL, 0) == 0.0f, "NULL buffer must return 0.0.");
    check(tf_audio_compute_level(NULL, 128) == 0.0f, "NULL buffer with count must return 0.0.");

    float silence[256] = {0};
    check(tf_audio_compute_level(silence, 256) == 0.0f, "Silence must return 0.0.");

    float floorNoise[256];
    for (size_t i = 0; i < 256; i++) floorNoise[i] = 0.001f; /* -60 dBFS */
    check(tf_audio_compute_level(floorNoise, 256) == 0.0f, "Below-floor noise must return 0.0.");

    float speech[512];
    for (size_t i = 0; i < 512; i++) speech[i] = 0.14f * sinf((float)i * 0.2f); /* ~-20 dBFS */
    float speechLevel = tf_audio_compute_level(speech, 512);
    check(isfinite(speechLevel) && speechLevel > 0.4f && speechLevel < 0.95f,
          "Speech-level sine must map inside (0.4, 0.95).");

    float ordinarySpeech[512];
    for (size_t i = 0; i < 512; i++) ordinarySpeech[i] = 0.045f * sinf((float)i * 0.2f); /* ~-30 dBFS */
    float ordinaryLevel = tf_audio_compute_level(ordinarySpeech, 512);
    check(isfinite(ordinaryLevel) && ordinaryLevel > 0.50f && ordinaryLevel < 0.85f,
          "Ordinary speech (~-30 dBFS) must be clearly visible without saturating.");

    float softSpeech[512];
    for (size_t i = 0; i < 512; i++) softSpeech[i] = 0.015f * sinf((float)i * 0.2f); /* ~-39.5 dBFS */
    float softLevel = tf_audio_compute_level(softSpeech, 512);
    check(isfinite(softLevel) && softLevel > 0.25f && softLevel < 0.60f,
          "Soft speech (~-39.5 dBFS) must register above dots without saturating.");

    float clipped[128];
    for (size_t i = 0; i < 128; i++) clipped[i] = (i % 2 == 0) ? 10.0f : -10.0f;
    check(tf_audio_compute_level(clipped, 128) == 1.0f, "Clipped signal must clamp to 1.0.");

    float bad[4] = { NAN, INFINITY, -INFINITY, NAN };
    check(tf_audio_compute_level(bad, 4) == 0.0f, "All non-finite samples must return 0.0.");

    float mixed[4] = { NAN, 0.25f, INFINITY, -0.25f };
    float mixedLevel = tf_audio_compute_level(mixed, 4);
    check(isfinite(mixedLevel) && mixedLevel > 0.5f && mixedLevel <= 1.0f,
          "Mixed non-finite and valid samples must ignore non-finite values.");
}

static void test_bubble_panel_properties_and_position(void) {
    gTestReduceMotion = YES;
    gTestReduceTransparency = NO;
    gTestIncreaseContrast = NO;
    gTestAudioLevel = 0.0f;

    tf_update_overlay_with_mode(TF_STARTING, @"Preparing microphone…", nil,
                                TF_OVERLAY_FN_BUBBLE, test_level_provider);
    check(gFnBubble != nil, "Fn bubble controller must initialize.");
    TFOverlayPanel *panel = gFnBubble.panel;
    check(panel.isVisible, "Bubble must be visible immediately on accepted Fn hold (Reduce Motion).");
    check(panel.alphaValue == 1.0, "Reduce Motion show must set alphaValue = 1.0 immediately.");
    check(!panel.canBecomeKeyWindow && !panel.canBecomeMainWindow,
          "Bubble panel must be nonactivating.");
    check((panel.styleMask & NSWindowStyleMaskNonactivatingPanel) != 0,
          "Bubble panel styleMask must include NSWindowStyleMaskNonactivatingPanel.");
    check(panel.ignoresMouseEvents, "Bubble panel must be click-through.");
    check(panel.level == NSStatusWindowLevel, "Bubble panel must sit above normal app windows.");
    check(!panel.hidesOnDeactivate, "Bubble panel must stay visible while another app is active.");
    check((panel.collectionBehavior & NSWindowCollectionBehaviorCanJoinAllSpaces) != 0,
          "Bubble panel must join all Spaces.");
    check((panel.collectionBehavior & NSWindowCollectionBehaviorFullScreenAuxiliary) != 0,
          "Bubble panel must work over full-screen apps.");
    check(view_contains_text_field(panel.contentView) &&
          !view_contains_visible_text_field(panel.contentView),
          "Fn bubble preview label must stay hidden when there is no live preview.");
    check(gFnBubble.bubbleWidth == kTFBubbleWidth,
          "Empty live preview must keep the compact 76pt pill width.");
    check(gFnBubble.bubbleState == TFFnBubbleStateListening,
          "Starting state must render the compact listening bubble state.");
    check([[panel accessibilityLabel] isEqualToString:@"TinyFlow listening"],
          "Listening bubble must expose its accessibility label.");
    check(gOverlay == nil || !gOverlay.panel.isVisible,
          "Generic overlay must stay hidden while Fn bubble is shown.");

    NSScreen *screen = [NSScreen mainScreen] ?: [NSScreen screens].firstObject;
    if (screen != nil) {
        NSRect vis = screen.visibleFrame;
        NSRect capsuleRect = NSMakeRect(NSMinX(panel.frame) + kTFBubbleShadowPad,
                                        NSMinY(panel.frame) + kTFBubbleShadowPad,
                                        kTFBubbleWidth,
                                        kTFBubbleHeight);
        check(fabs(NSMidX(capsuleRect) - NSMidX(vis)) <= 2.0,
              "Unanchored fallback bubble capsule must be horizontally centered on active display.");
        check(NSMaxY(capsuleRect) <= NSMaxY(vis) && NSMaxY(capsuleRect) >= NSMaxY(vis) - 32.0,
              "Unanchored fallback bubble capsule must sit near top edge of visibleFrame.");
        check(!gFnBubble.lastPlacement.hasPointer,
              "Unanchored fallback bubble must hide upward pointer.");
    }
}

static void test_bubble_placement_and_clamping(void) {
    NSRect screen = NSMakeRect(0.0, 0.0, 1440.0, 900.0);
    NSRect vis = NSMakeRect(0.0, 60.0, 1440.0, 816.0); /* menu bar 24pt at y=876..900 */

    /* Normal status item anchor near right third of menu bar. */
    NSRect iconRect = NSMakeRect(1120.0, 876.0, 26.0, 24.0);
    TFFnBubblePlacement p = tf_compute_bubble_placement(screen, vis, YES, iconRect);
    check(p.hasPointer, "Valid status item anchor must enable pointer.");
    check(fabs(NSMidX(p.capsuleRect) - NSMidX(iconRect)) <= 1.0,
          "Anchored bubble must center under status item when room allows.");
    check(fabs(p.pointerOffsetX) <= 1.0, "Centered anchored bubble must center pointer.");
    check(NSMaxY(p.capsuleRect) + kTFBubblePointerHeight <= NSMinY(iconRect) - kTFBubbleAnchorGap + 1.0,
          "Bubble pointer tip must sit just below the status item.");
    check(NSMinY(p.capsuleRect) >= NSMinY(vis) && NSMaxY(p.capsuleRect) + kTFBubblePointerHeight <= NSMaxY(vis),
          "Anchored bubble + pointer must stay within visibleFrame vertically.");

    /* Right-edge clamping: status item very close to right display edge. */
    NSRect rightIcon = NSMakeRect(1420.0, 876.0, 18.0, 24.0);
    TFFnBubblePlacement pr = tf_compute_bubble_placement(screen, vis, YES, rightIcon);
    check(pr.hasPointer, "Right-edge anchored bubble must keep pointer.");
    check(NSMaxX(pr.capsuleRect) <= NSMaxX(vis) - kTFBubbleSideMargin + 0.5,
          "Right-edge bubble must clamp inside visibleFrame.");
    check(pr.pointerOffsetX > 8.0 && pr.pointerOffsetX <= 19.0,
          "Right-edge clamped bubble must shift pointer right within flat capsule edge.");

    /* Left-edge clamping: status item near left edge. */
    NSRect leftIcon = NSMakeRect(2.0, 876.0, 18.0, 24.0);
    TFFnBubblePlacement pl = tf_compute_bubble_placement(screen, vis, YES, leftIcon);
    check(pl.hasPointer, "Left-edge anchored bubble must keep pointer.");
    check(NSMinX(pl.capsuleRect) >= NSMinX(vis) + kTFBubbleSideMargin - 0.5,
          "Left-edge bubble must clamp inside visibleFrame.");
    check(pl.pointerOffsetX < -8.0 && pl.pointerOffsetX >= -19.0,
          "Left-edge clamped bubble must shift pointer left within flat capsule edge.");

    /* Unavailable / zero-rect / off-screen full-screen fallback. */
    TFFnBubblePlacement pNil = tf_compute_bubble_placement(screen, vis, NO, NSZeroRect);
    check(!pNil.hasPointer && pNil.pointerOffsetX == 0.0, "Nil anchor must omit pointer.");
    check(fabs(NSMidX(pNil.capsuleRect) - NSMidX(vis)) <= 1.0,
          "Nil anchor fallback must center at top of visibleFrame.");
    check(fabs(NSMaxY(pNil.capsuleRect) - (NSMaxY(vis) - kTFBubbleTopFallbackMargin)) <= 1.0,
          "Nil anchor fallback must sit near top edge of visibleFrame.");

    TFFnBubblePlacement pZero = tf_compute_bubble_placement(screen, vis, YES, NSMakeRect(500.0, 880.0, 0.0, 24.0));
    check(!pZero.hasPointer, "Zero-width anchor must fall back without pointer.");

    TFFnBubblePlacement pOff = tf_compute_bubble_placement(screen, vis, YES, NSMakeRect(500.0, 960.0, 24.0, 24.0));
    check(!pOff.hasPointer, "Off-screen (full-screen hidden) anchor must fall back without pointer.");

    /* Secondary monitor with negative X origin. */
    NSRect secScreen = NSMakeRect(-1920.0, 0.0, 1920.0, 1080.0);
    NSRect secVis = NSMakeRect(-1920.0, 0.0, 1920.0, 1056.0);
    NSRect secIcon = NSMakeRect(-240.0, 1056.0, 24.0, 24.0);
    TFFnBubblePlacement ps = tf_compute_bubble_placement(secScreen, secVis, YES, secIcon);
    check(ps.hasPointer, "Secondary monitor anchor must keep pointer.");
    check(fabs(NSMidX(ps.capsuleRect) - NSMidX(secIcon)) <= 1.0,
          "Secondary monitor bubble must anchor directly underneath icon on that display.");
    check(NSMinX(ps.capsuleRect) >= NSMinX(secVis) && NSMaxX(ps.capsuleRect) <= NSMaxX(secVis),
          "Secondary monitor bubble must stay inside that display.");

    /* Path sanity check for anchored and unanchored shapes. */
    CGPathRef anchoredPath = tf_bubble_path(kTFBubbleWidth, kTFBubbleHeight, YES, 12.0);
    CGRect anchoredBounds = CGPathGetBoundingBox(anchoredPath);
    check(CGRectGetMaxY(anchoredBounds) > kTFBubbleHeight + kTFBubblePointerHeight - 1.0,
          "Anchored bubble path must include upward pointer tip.");
    CGPathRelease(anchoredPath);
}

static void test_reverse_menu_bar_motion_math(void) {
    /* Verify top-anchored downward expansion / upward shrink in AppKit bottom-up coords. */
    check(!gFnBubble.shadowHost.isFlipped, "shadowHost must use AppKit bottom-up coords (Y up).");
    CGPoint pivot = CGPointMake(kTFBubbleWidth * 0.5, kTFBubbleHeight + kTFBubblePointerHeight);
    CATransform3D tucked = tf_bubble_menu_transform(0.66, 0.45, kTFBubbleMotionSlide, pivot);

    CGPoint topBefore = pivot;
    CGPoint bottomBefore = CGPointMake(pivot.x, 0.0);
    CGPoint topAfter = CGPointApplyAffineTransform(topBefore, CATransform3DGetAffineTransform(tucked));
    CGPoint bottomAfter = CGPointApplyAffineTransform(bottomBefore, CATransform3DGetAffineTransform(tucked));

    check(topAfter.y >= topBefore.y,
          "Tucked state must anchor/tuck top edge upward toward menu bar.");
    check(bottomAfter.y > bottomBefore.y + 12.0,
          "Tucked state must pull bottom edge upward so show expands downward from menu bar.");

    CATransform3D hiding = tf_bubble_menu_transform(0.72, 0.42, kTFBubbleMotionSlide + 1.0, pivot);
    CGPoint bottomHide = CGPointApplyAffineTransform(bottomBefore, CATransform3DGetAffineTransform(hiding));
    check(bottomHide.y > bottomAfter.y,
          "Hide end state must shrink further upward into menu bar.");
}

static void test_waveform_dots_and_bars(void) {
    TFFnWaveformView *wf = gFnBubble.waveform;
    check(wf.bars.count == (NSUInteger)kTFWaveformBarCount, "Waveform must have 9 bars.");

    [wf resetToDots];
    CGFloat dotH = [wf barHeightAtIndex:0];
    check(fabs(dotH - 2.6) < 0.05, "Resting dots must be 2.6 pt tall.");
    for (NSUInteger i = 1; i < wf.bars.count; i++) {
        check(fabs([wf barHeightAtIndex:i] - dotH) < 0.05,
              "All resting dots must have equal quiet height.");
    }

    /* Normal motion dynamics: fast rise on ordinary speech, no saturation, clean decay on silence. */
    wf.reducedMotion = NO;
    [wf resetToDots];
    [wf updateWithLevel:0.45f dt:kTFBubbleTickInterval];
    CGFloat oneTickRise = [wf barHeightAtIndex:4];
    check(oneTickRise > dotH + 4.0 && oneTickRise < 19.5,
          "Ordinary speech must lift center bar noticeably within one tick without saturating.");

    for (int i = 0; i < 4; i++) {
        [wf updateWithLevel:0.45f dt:kTFBubbleTickInterval];
    }
    CGFloat steadyCenter = [wf barHeightAtIndex:4];
    CGFloat steadyOuter = [wf barHeightAtIndex:0];
    check(steadyCenter > dotH + 6.5 && steadyCenter < 19.5,
          "Sustained ordinary speech must show lively center bar without saturating at max.");
    check(steadyOuter > dotH + 1.0 && steadyOuter < steadyCenter,
          "Outer bars must remain smaller than center bar during ordinary speech.");

    /* Silence decays swiftly back to exact resting dots. */
    [wf updateWithLevel:0.0f dt:kTFBubbleTickInterval];
    CGFloat afterOneSilenceTick = [wf barHeightAtIndex:4];
    check(afterOneSilenceTick < steadyCenter - 1.5,
          "Decay on silence must drop visibly within one tick.");
    for (int i = 0; i < 16; i++) {
        [wf updateWithLevel:0.0f dt:kTFBubbleTickInterval];
    }
    check(wf.displayLevel == 0.0f && fabs([wf barHeightAtIndex:4] - dotH) < 0.05,
          "True silence must settle back to exact flat resting dots.");
    check(fabs([wf barHeightAtIndex:0] - dotH) < 0.05,
          "All bars must stay flat at true silence.");

    /* Reduce Motion tracks level directly without wave ripple. */
    wf.reducedMotion = YES;
    gTestAudioLevel = 0.85f;
    tf_update_overlay_with_mode(TF_RECORDING, @"Listening…", nil,
                                TF_OVERLAY_FN_BUBBLE, test_level_provider);
    [gFnBubble sampleLevelTick];
    CGFloat centerH = [wf barHeightAtIndex:4];
    CGFloat outerH = [wf barHeightAtIndex:0];
    check(centerH > dotH + 10.0, "Active speech must expand center bar vertically.");
    check(outerH > dotH + 2.0 && outerH < centerH,
          "Outer bars must expand less than center bar.");

    gTestAudioLevel = 0.0f;
    [gFnBubble sampleLevelTick];
    check(fabs([wf barHeightAtIndex:4] - dotH) < 0.05,
          "Returning to silence under Reduce Motion must collapse cleanly back to dots.");
}

static void test_rapid_hold_release_interruption(void) {
    gTestReduceMotion = NO;
    gTestAudioLevel = 0.55f;

    tf_update_overlay_with_mode(TF_RECORDING, @"Listening…", nil,
                                TF_OVERLAY_FN_BUBBLE, test_level_provider);
    check(gFnBubble.panel.isVisible && gFnBubble.active, "Initial hold must show bubble.");
    pump_runloop(0.04);

    /* Explicit hide starts shrinking upward, then immediate re-hold interrupts it. */
    tf_update_overlay_with_mode(TF_READY, @"", nil,
                                TF_OVERLAY_SUPPRESSED, NULL);
    check(!gFnBubble.active && gFnBubble.levelTimer == nil, "Hide must stop timer immediately.");
    tf_update_overlay_with_mode(TF_RECORDING, @"Listening…", nil,
                                TF_OVERLAY_FN_BUBBLE, test_level_provider);
    check(gFnBubble.active && gFnBubble.panel.isVisible && gFnBubble.levelTimer != nil,
          "Immediate re-hold must keep bubble active, visible, and polling audio.");

    /* Wait longer than hide duration to prove stale hide completion was ignored. */
    pump_runloop(0.22);
    check(gFnBubble.active && gFnBubble.panel.isVisible,
          "Stale hide completion must not orderOut a reopened bubble.");

    /* Final hide completes cleanly. */
    tf_update_overlay_with_mode(TF_READY, @"", nil,
                                TF_OVERLAY_SUPPRESSED, NULL);
    pump_runloop(0.22);
    check(!gFnBubble.panel.isVisible && gFnBubble.levelTimer == nil,
          "Final hide must complete cleanly.");
}

static void test_bubble_states_transcribing_done_and_errors(void) {
    gTestReduceMotion = YES;
    gTestReduceTransparency = NO;
    gTestIncreaseContrast = NO;
    gTestAudioLevel = 0.0f;

    /* Starting -> Recording stays in Listening without a second show/announcement. */
    tf_update_overlay_with_mode(TF_STARTING, @"Preparing microphone…", nil,
                                TF_OVERLAY_FN_BUBBLE, test_level_provider);
    check(gFnBubble.bubbleState == TFFnBubbleStateListening &&
          !gFnBubble.waveform.hidden && gFnBubble.glyph.spinner.hidden &&
          gFnBubble.glyph.icon.hidden,
          "Starting must show the listening waveform with glyph hidden.");
    check([[gFnBubble.panel accessibilityLabel] isEqualToString:@"TinyFlow listening"] &&
          [gFnBubble.lastAnnouncement isEqualToString:@"Listening"],
          "Starting must announce and label Listening.");
    uint64_t listeningSeq = gFnBubble.seq;
    gTestAudioLevel = 0.7f;
    tf_update_overlay_with_mode(TF_RECORDING, @"Listening…", nil,
                                TF_OVERLAY_FN_BUBBLE, test_level_provider);
    check(gFnBubble.bubbleState == TFFnBubbleStateListening &&
          gFnBubble.seq == listeningSeq && gFnBubble.pollingAudio &&
          gFnBubble.levelTimer != nil,
          "Recording must reuse the listening bubble without flicker or restarting show.");
    [gFnBubble sampleLevelTick];
    check([gFnBubble.waveform barHeightAtIndex:4] > 8.0,
          "Listening waveform must react to audio level.");

    /* Transcribing stays compact and visible with blue glyph/spinner state. */
    tf_update_overlay_with_mode(TF_TRANSCRIBING, @"Transcribing locally…", nil,
                                TF_OVERLAY_FN_BUBBLE, NULL);
    check(gFnBubble.panel.isVisible && gFnBubble.active &&
          gFnBubble.bubbleState == TFFnBubbleStateTranscribing,
          "Transcribing must keep the compact bubble visible.");
    check(gFnBubble.waveform.hidden && gFnBubble.levelTimer == nil &&
          gFnBubble.pollingAudio == NO,
          "Transcribing must hide waveform and stop audio polling.");
    check(!gFnBubble.glyph.icon.hidden && gFnBubble.glyph.spinner.hidden,
          "Reduce Motion transcribing must show a static blue glyph instead of a spinner.");
    check([[gFnBubble.panel accessibilityLabel] isEqualToString:@"TinyFlow transcribing"] &&
          [gFnBubble.lastAnnouncement isEqualToString:@"Transcribing"],
          "Transcribing must announce and label Transcribing.");
    uint64_t transcribingSeq = gFnBubble.seq;
    tf_update_overlay_with_mode(TF_TRANSCRIBING, @"Transcribing locally…", nil,
                                TF_OVERLAY_FN_BUBBLE, NULL);
    check(gFnBubble.seq == transcribingSeq &&
          gFnBubble.bubbleState == TFFnBubbleStateTranscribing &&
          gFnBubble.panel.isVisible,
          "Duplicate transcribing refresh must not flicker or restart the bubble.");

    /* Done shows a brief green checkmark for ~1.2s, then hides. */
    tf_update_overlay_with_mode(TF_DONE, @"Sent ⌘V to TextEdit.", nil,
                                TF_OVERLAY_FN_BUBBLE, NULL);
    check(gFnBubble.panel.isVisible && gFnBubble.bubbleState == TFFnBubbleStateDone,
          "Done must show the compact success state.");
    check(gFnBubble.waveform.hidden && !gFnBubble.glyph.icon.hidden &&
          gFnBubble.glyph.spinner.hidden,
          "Done must show the checkmark glyph.");
    check([[gFnBubble.panel accessibilityLabel] isEqualToString:@"TinyFlow done"] &&
          [gFnBubble.lastAnnouncement isEqualToString:@"Done"],
          "Done must announce and label Done.");
    pump_runloop(0.8);
    check(gFnBubble.panel.isVisible,
          "Done checkmark must remain visible before the ~1.2s dwell elapses.");
    /* Duplicate done refresh while visible must not extend the dwell. */
    tf_update_overlay_with_mode(TF_DONE, @"Sent ⌘V to TextEdit.", nil,
                                TF_OVERLAY_FN_BUBBLE, NULL);
    pump_runloop(0.55);
    check(!gFnBubble.panel.isVisible && gFnBubble.bubbleState == TFFnBubbleStateHidden,
          "Done checkmark must hide promptly after ~1.2s under Reduce Motion.");
    /* A stale duplicate done refresh after dismissal must not replay the checkmark. */
    tf_update_overlay_with_mode(TF_DONE, @"Sent ⌘V to TextEdit.", nil,
                                TF_OVERLAY_FN_BUBBLE, NULL);
    check(!gFnBubble.panel.isVisible,
          "Duplicate done refresh after dismissal must not replay the checkmark.");

    /* Copy fallback still wins over compact pill even if bubble mode is passed. */
    tf_update_overlay_with_mode(TF_DONE, @"Copied — press ⌘V (auto-paste is off).", nil,
                                TF_OVERLAY_FN_BUBBLE, NULL);
    check(gOverlay != nil && gOverlay.panel.isVisible &&
          [gOverlay.titleLabel.stringValue isEqualToString:@"Copied"] &&
          [gOverlay.detailLabel.stringValue isEqualToString:@"Press ⌘V (auto-paste is off)."],
          "Copy fallback must show the standard Copied overlay even when bubble mode is requested.");
    check(!gFnBubble.panel.isVisible,
          "Copy fallback standard overlay must win over the compact bubble.");
    tf_update_overlay(TF_READY, @"", nil);
    [gOverlay hideImmediately];

    /* Empty and recognition errors are surfaced through the standard overlay. */
    tf_update_overlay_with_mode(TF_EMPTY, @"No speech detected.", nil,
                                TF_OVERLAY_STANDARD, NULL);
    check(gOverlay != nil && gOverlay.panel.isVisible &&
          [gOverlay.titleLabel.stringValue isEqualToString:@"No Speech"],
          "Empty outcome must surface the standard No Speech overlay.");
    tf_update_overlay_with_mode(TF_RECOGNITION_ERROR, @"Recognition failed.", nil,
                                TF_OVERLAY_STANDARD, NULL);
    check(gOverlay.panel.isVisible &&
          [gOverlay.titleLabel.stringValue isEqualToString:@"Recognition Error"],
          "Recognition error must surface the standard error overlay.");
    tf_update_overlay(TF_READY, @"", nil);
    [gOverlay hideImmediately];

    /* Suppressed mode hides immediately and never pops the generic overlay. */
    gTestReduceMotion = YES;
    tf_update_overlay_with_mode(TF_TRANSCRIBING, @"Transcribing locally…", nil,
                                TF_OVERLAY_SUPPRESSED, NULL);
    check(!gFnBubble.panel.isVisible, "Suppressed mode must hide the bubble immediately under Reduce Motion.");
    check(gOverlay == nil || !gOverlay.panel.isVisible,
          "Suppressed mode must not show the standard overlay.");
    check(gLastStatus == TF_TRANSCRIBING,
          "Menu/settings shared state must still receive TF_TRANSCRIBING.");

    /* Normal motion: suppressed bubble shows and hides promptly; standard mode still works. */
    gTestReduceMotion = NO;
    gTestAudioLevel = 0.6f;
    tf_update_overlay_with_mode(TF_RECORDING, @"Listening…", nil,
                                TF_OVERLAY_FN_BUBBLE, test_level_provider);
    check(gFnBubble.panel.isVisible, "Fn bubble must be visible during normal-motion hold.");
    check(gFnBubble.levelTimer != nil, "Level timer must run while recording.");

    tf_update_overlay_with_mode(TF_READY, @"", nil,
                                TF_OVERLAY_SUPPRESSED, NULL);
    check(gFnBubble.levelTimer == nil, "Level timer must stop immediately on hide.");
    pump_runloop(0.22);
    check(!gFnBubble.panel.isVisible, "Fn bubble must finish hiding promptly.");
    check(gOverlay == nil || !gOverlay.panel.isVisible,
          "Generic overlay must remain hidden after normal-motion Fn hide.");

    /* Standard mode (mouse / Ctrl-Shift-Space) keeps existing generic overlay working. */
    tf_update_overlay(TF_RECORDING, @"Press ⌃⇧Space or Stop to transcribe.", nil);
    check(gOverlay != nil && gOverlay.panel.isVisible,
          "Mouse / Ctrl-Shift-Space workflow must still show standard overlay.");
    check(!gFnBubble.panel.isVisible, "Fn bubble must remain hidden in standard mode.");
    tf_update_overlay(TF_READY, @"", nil);
    [gOverlay hideImmediately];
}

static void test_reduce_motion_contrast_transparency_and_dark_mode(void) {
    /* Normal motion transcribing uses animated spinner (no Reduce Motion). */
    gTestReduceMotion = NO;
    gTestReduceTransparency = NO;
    gTestIncreaseContrast = NO;
    tf_update_overlay_with_mode(TF_TRANSCRIBING, @"Transcribing locally…", nil,
                                TF_OVERLAY_FN_BUBBLE, NULL);
    check(!gFnBubble.glyph.spinner.hidden && gFnBubble.glyph.icon.hidden,
          "Normal-motion transcribing must show the spinner.");
    check([gFnBubble.glyph.spinner animationForKey:@"tf.spin"] != nil,
          "Normal-motion transcribing spinner must rotate.");
    check(gFnBubble.blur.hidden == NO,
          "Transparency allowed keeps the HUD blur material visible.");
    check(gFnBubble.blur.appearance.name == NSAppearanceNameDarkAqua,
          "Bubble must keep its dark HUD appearance in Dark Mode.");

    /* Reduce Motion: no spinner animation, instant state swap. */
    gTestReduceMotion = YES;
    tf_update_overlay_with_mode(TF_TRANSCRIBING, @"Transcribing locally…", nil,
                                TF_OVERLAY_FN_BUBBLE, NULL);
    check(gFnBubble.glyph.spinner.hidden && !gFnBubble.glyph.icon.hidden &&
          [gFnBubble.glyph.spinner animationForKey:@"tf.spin"] == nil,
          "Reduce Motion must replace the spinner with a static glyph and no animation.");
    check(gFnBubble.panel.alphaValue == 1.0,
          "Reduce Motion must use instant bubble transitions.");

    /* Reduce Transparency + Increase Contrast. */
    gTestReduceTransparency = YES;
    gTestIncreaseContrast = YES;
    tf_update_overlay_with_mode(TF_TRANSCRIBING, @"Transcribing locally…", nil,
                                TF_OVERLAY_FN_BUBBLE, NULL);
    check(gFnBubble.blur.hidden == YES,
          "Reduce Transparency must hide the HUD blur material.");
    check(gFnBubble.scrim.fillColor.alphaComponent >= 0.99,
          "Reduce Transparency must use an opaque scrim.");
    check(gFnBubble.borderLayer.lineWidth == 1.5,
          "Increase Contrast must thicken the bubble border.");
    check(gFnBubble.glyph.spinner.lineWidth == 2.4,
          "Increase Contrast must strengthen the transcribing glyph.");
    CGFloat highContrastAlpha = CGColorGetAlpha(gFnBubble.borderLayer.strokeColor);

    gTestIncreaseContrast = NO;
    tf_update_overlay_with_mode(TF_TRANSCRIBING, @"Transcribing locally…", nil,
                                TF_OVERLAY_FN_BUBBLE, NULL);
    CGFloat normalAlpha = CGColorGetAlpha(gFnBubble.borderLayer.strokeColor);
    check(normalAlpha < highContrastAlpha,
          "Increase Contrast must strengthen the state accent border.");

    gTestReduceTransparency = NO;
    gTestReduceMotion = YES;
    tf_update_overlay(TF_READY, @"", nil);
    [gFnBubble hideImmediately];
}


static void test_copy_fallback_overlay_and_dwell(void) {
    gTestReduceMotion = YES;
    tf_update_overlay(TF_DONE, @"Copied — press ⌘V (auto-paste is off).", nil);
    check(gOverlay != nil && gOverlay.panel.isVisible,
          "Copy-fallback TF_DONE must show the standard status overlay.");
    check([gOverlay.titleLabel.stringValue isEqualToString:@"Copied"],
          "Copy-fallback overlay title must be Copied.");
    check([gOverlay.detailLabel.stringValue isEqualToString:@"Press ⌘V (auto-paste is off)."],
          "Copy-fallback overlay detail must lead with Press ⌘V and keep the reason.");
    check(gLastStatus == TF_DONE &&
          [gLastDetail isEqualToString:@"Copied — press ⌘V (auto-paste is off)."],
          "Settings/menu shared state must keep the full Copied — press ⌘V message.");
    pump_runloop(1.5);
    check(gOverlay.panel.isVisible,
          "Copy-fallback overlay must stay visible longer than the old 1.2s TF_DONE dwell.");
    pump_runloop(1.5);
    check(!gOverlay.panel.isVisible,
          "Copy-fallback overlay must dismiss after its longer dwell (~2.8s).");

    /* Successful paste TF_DONE keeps the short dwell and no Copied fallback title. */
    tf_update_overlay(TF_DONE, @"Sent ⌘V to TextEdit (insertion unverified; clipboard restored).", nil);
    check(gOverlay.panel.isVisible &&
          [gOverlay.titleLabel.stringValue isEqualToString:@"Done"] &&
          [gOverlay.detailLabel.stringValue containsString:@"Sent ⌘V"],
          "Successful auto-paste completion must keep the standard Done overlay.");
    pump_runloop(1.4);
    check(!gOverlay.panel.isVisible,
          "Successful auto-paste TF_DONE must keep the shorter 1.2s dwell.");
    tf_update_overlay(TF_READY, @"", nil);
}

static void test_live_preview_bubble_layout_unicode_and_cleanup(void) {
    gTestReduceMotion = YES;
    gTestReduceTransparency = NO;
    gTestIncreaseContrast = NO;
    gTestAudioLevel = 0.0f;

    tf_update_overlay_with_mode(TF_RECORDING, @"Listening…", nil,
                                TF_OVERLAY_FN_BUBBLE, test_level_provider);
    check(gFnBubble.active && gFnBubble.bubbleState == TFFnBubbleStateListening,
          "Recording setup must show the compact listening bubble.");
    check(gFnBubble.previewLabel.hidden && gFnBubble.bubbleWidth == kTFBubbleWidth,
          "Empty preview must stay compact and hide the preview label.");

    uint64_t seqBeforePreview = gFnBubble.seq;
    NSString *announcementBefore = gFnBubble.lastAnnouncement;
    tf_update_live_preview(@"Hello", @"world");
    check(!gFnBubble.previewLabel.hidden,
          "Live preview text must show inside the recording pill.");
    NSAttributedString *attr = gFnBubble.previewLabel.attributedStringValue;
    check([attr.string isEqualToString:@"Hello world"],
          "Live preview must combine committed and tentative partial text.");
    check(color_alpha_at(attr, 0) > color_alpha_at(attr, attr.length - 1),
          "Committed preview text must be brighter than tentative partial text.");
    check(gFnBubble.bubbleWidth > kTFBubbleWidth && gFnBubble.bubbleWidth <= kTFBubbleMaxWidth,
          "Live preview must widen the pill dynamically within the maximum width.");
    check(fabs(NSWidth(gFnBubble.lastPlacement.capsuleRect) - gFnBubble.bubbleWidth) <= 0.5,
          "Bubble placement must use the dynamic preview width.");
    check([[gFnBubble.panel accessibilityHelp] containsString:@"Hello world"],
          "Panel accessibility help must expose the live transcript.");
    check([[gFnBubble.panel accessibilityLabel] isEqualToString:@"TinyFlow listening"],
          "Panel accessibility label must keep the listening state label.");
    check(gFnBubble.seq == seqBeforePreview &&
          [gFnBubble.lastAnnouncement isEqualToString:announcementBefore],
          "Live preview updates must not replay state announcements or restart the bubble.");
    check(gFnBubble.previewLabel.alignment == NSTextAlignmentNatural,
          "Live preview label must use natural alignment for RTL text.");
    check(gFnBubble.levelTimer != nil && gFnBubble.pollingAudio,
          "Live preview must not disturb recording waveform polling.");

    /* Dynamic width placement still clamps and keeps the pointer inside the pill. */
    NSRect screen = NSMakeRect(0.0, 0.0, 1440.0, 900.0);
    NSRect vis = NSMakeRect(0.0, 60.0, 1440.0, 816.0);
    NSRect rightIcon = NSMakeRect(1420.0, 876.0, 18.0, 24.0);
    TFFnBubblePlacement wide = tf_compute_bubble_placement_for_width(screen, vis, YES, rightIcon, 320.0);
    check(fabs(NSWidth(wide.capsuleRect) - 320.0) <= 0.5,
          "Wide preview placement must use the requested width.");
    check(NSMaxX(wide.capsuleRect) <= NSMaxX(vis) - kTFBubbleSideMargin + 0.5 &&
          NSMinX(wide.capsuleRect) >= NSMinX(vis) + kTFBubbleSideMargin - 0.5,
          "Wide preview bubble must clamp inside the visible frame.");
    check(wide.hasPointer && fabs(wide.pointerOffsetX) <= 320.0 * 0.5 - kTFBubbleHeight * 0.5,
          "Wide preview pointer must stay within the flat capsule edge.");

    /* Long preview truncates from the leading side so the latest words remain visible. */
    NSString *longText = @"one two three four five six seven eight nine ten eleven twelve "
                         @"thirteen fourteen fifteen sixteen seventeen eighteen nineteen twenty latestword";
    tf_update_live_preview(longText, nil);
    attr = gFnBubble.previewLabel.attributedStringValue;
    check([attr.string hasPrefix:@"…"] && [attr.string hasSuffix:@"latestword"],
          "Long preview must truncate the oldest words and keep the latest speech visible.");
    check(ceil([attr size].width) <= kTFBubbleMaxWidth - kTFBubbleWaveformWidth - kTFBubbleTextGap - kTFBubbleTextRightPad + 1.0,
          "Truncated preview must fit inside the maximum text width.");
    check(gFnBubble.bubbleWidth <= kTFBubbleMaxWidth,
          "Truncated preview must not exceed the maximum pill width.");

    tf_update_live_preview(longText, @"tail partial");
    attr = gFnBubble.previewLabel.attributedStringValue;
    check([attr.string hasSuffix:@"tail partial"] && [attr.string hasPrefix:@"…"],
          "Truncated committed+partial preview must keep the newest partial words.");
    NSRange committedTail = [attr.string rangeOfString:@"twenty"];
    check(committedTail.location != NSNotFound &&
          color_alpha_at(attr, committedTail.location) > color_alpha_at(attr, attr.length - 1),
          "Partial tail must remain visually dimmer than committed text after truncation.");

    /* CJK, emoji (including ZWJ sequences), and RTL text remain intact and safe. */
    NSMutableString *cjk = [NSMutableString string];
    for (int i = 0; i < 12; i++) [cjk appendString:@"这是一个很长的中文测试句子"];
    [cjk appendString:@"最新词"];
    tf_update_live_preview(cjk, nil);
    attr = gFnBubble.previewLabel.attributedStringValue;
    check([attr.string hasSuffix:@"最新词"] && [attr.string hasPrefix:@"…"],
          "CJK preview truncation must keep the latest characters intact.");

    NSString *family = @"👩‍👩‍👧‍👦";
    NSString *emojiText = [NSString stringWithFormat:@"%@%@%@", longText, @" ", family];
    tf_update_live_preview(emojiText, nil);
    attr = gFnBubble.previewLabel.attributedStringValue;
    check([attr.string hasSuffix:family],
          "Emoji ZWJ sequence must not be split by preview truncation.");
    check([attr.string rangeOfString:@"\uFFFD"].location == NSNotFound,
          "Preview truncation must not introduce replacement characters.");

    NSString *arabic = @"مرحبا هذا اختبار طويل جدا للكتابة من اليمين إلى اليسار كلمة";
    NSMutableString *rtl = [NSMutableString string];
    for (int i = 0; i < 8; i++) [rtl appendFormat:@"%@ ", arabic];
    [rtl appendString:@"آخر"];
    tf_update_live_preview(rtl, nil);
    attr = gFnBubble.previewLabel.attributedStringValue;
    check([attr.string hasSuffix:@"آخر"] && [attr.string hasPrefix:@"…"],
          "RTL preview truncation must keep the latest logical words intact.");
    check(attr.length > 0 && [attr.string rangeOfString:@"كلمة"].location != NSNotFound,
          "RTL preview must preserve Arabic text.");

    /* Increase Contrast strengthens preview text; Reduce Transparency and Dark Mode still apply. */
    CGFloat normalPrimaryAlpha = color_alpha_at(gFnBubble.previewLabel.attributedStringValue, 0);
    gTestIncreaseContrast = YES;
    [gFnBubble applyAccessibility];
    CGFloat contrastPrimaryAlpha = color_alpha_at(gFnBubble.previewLabel.attributedStringValue, 0);
    check(contrastPrimaryAlpha >= normalPrimaryAlpha && gFnBubble.borderLayer.lineWidth == 1.5,
          "Increase Contrast must strengthen preview text and border.");
    gTestReduceTransparency = YES;
    [gFnBubble applyAccessibility];
    check(gFnBubble.blur.hidden && gFnBubble.scrim.fillColor.alphaComponent >= 0.99,
          "Reduce Transparency must keep the opaque preview bubble background.");
    check(gFnBubble.blur.appearance.name == NSAppearanceNameDarkAqua,
          "Preview bubble must keep its dark HUD appearance in Dark Mode.");
    gTestIncreaseContrast = NO;
    gTestReduceTransparency = NO;
    [gFnBubble applyAccessibility];

    /* Stop clears preview immediately; copy-fallback standard overlay still wins. */
    tf_update_overlay_with_mode(TF_TRANSCRIBING, @"Transcribing locally…", nil,
                                TF_OVERLAY_FN_BUBBLE, NULL);
    check(gFnBubble.previewLabel.hidden && gFnBubble.bubbleWidth == kTFBubbleWidth &&
          gFnBubble.previewDisplay == nil &&
          ![[gFnBubble.panel accessibilityHelp] containsString:@"Live transcript"],
          "Transcribing state must clear live preview text and collapse the pill.");
    check(gFnBubble.waveform.hidden && gFnBubble.bubbleState == TFFnBubbleStateTranscribing,
          "Transcribing must keep the existing compact glyph state.");

    tf_update_overlay_with_mode(TF_RECORDING, @"Listening…", nil,
                                TF_OVERLAY_FN_BUBBLE, test_level_provider);
    tf_update_live_preview(@"Stale preview", nil);
    check(!gFnBubble.previewLabel.hidden, "Preview must show again while recording.");
    tf_update_overlay_with_mode(TF_DONE, @"Copied — press ⌘V (auto-paste is off).", nil,
                                TF_OVERLAY_FN_BUBBLE, NULL);
    check(gOverlay != nil && gOverlay.panel.isVisible &&
          [gOverlay.titleLabel.stringValue isEqualToString:@"Copied"],
          "Copy fallback standard overlay must still win over the preview pill.");
    check(!gFnBubble.panel.isVisible && gFnBubble.previewDisplay == nil &&
          gFnBubble.previewLabel.hidden,
          "Copy fallback must clear and hide the compact preview pill.");
    tf_update_overlay(TF_READY, @"", nil);
    [gOverlay hideImmediately];

    tf_update_overlay_with_mode(TF_RECORDING, @"Listening…", nil,
                                TF_OVERLAY_FN_BUBBLE, test_level_provider);
    check(gFnBubble.previewLabel.hidden && gFnBubble.bubbleWidth == kTFBubbleWidth,
          "Next dictation must not show stale preview from the previous session.");
    tf_update_overlay(TF_READY, @"", nil);
    [gFnBubble hideImmediately];
}

static void save_bubble_snapshot(NSString *outDir) {
    NSFileManager *fm = [NSFileManager defaultManager];
    [fm createDirectoryAtPath:outDir withIntermediateDirectories:YES attributes:nil error:nil];

    gTestReduceMotion = YES;
    gTestReduceTransparency = YES;
    gTestIncreaseContrast = NO;
    NSView *capsule = gFnBubble.shadowHost;
    NSRect bounds = capsule.bounds;

    /* Render quiet-dot and active-speech states side by side on neutral backdrop. */
    NSSize canvasSize = NSMakeSize(280.0, 120.0);
    NSBitmapImageRep *rep = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL
                                                                    pixelsWide:(NSInteger)canvasSize.width * 2
                                                                    pixelsHigh:(NSInteger)canvasSize.height * 2
                                                                 bitsPerSample:8
                                                               samplesPerPixel:4
                                                                      hasAlpha:YES
                                                                      isPlanar:NO
                                                                colorSpaceName:NSCalibratedRGBColorSpace
                                                                   bytesPerRow:0
                                                                  bitsPerPixel:0];
    rep.size = canvasSize;
    NSGraphicsContext *ctx = [NSGraphicsContext graphicsContextWithBitmapImageRep:rep];
    [NSGraphicsContext saveGraphicsState];
    [NSGraphicsContext setCurrentContext:ctx];

    /* Soft two-tone backdrop (light top half, muted dark bottom strip) to prove contrast. */
    [[NSColor colorWithCalibratedWhite:0.93 alpha:1.0] setFill];
    NSRectFill(NSMakeRect(0.0, 60.0, canvasSize.width, 60.0));
    [[NSColor colorWithCalibratedWhite:0.16 alpha:1.0] setFill];
    NSRectFill(NSMakeRect(0.0, 0.0, canvasSize.width, 60.0));

    NSDictionary *labelAttrsLight = @{
        NSFontAttributeName: [NSFont systemFontOfSize:10.0 weight:NSFontWeightMedium],
        NSForegroundColorAttributeName: [NSColor colorWithCalibratedWhite:0.30 alpha:1.0],
    };
    [@"Quiet (anchored)" drawAtPoint:NSMakePoint(32.0, 102.0) withAttributes:labelAttrsLight];
    [@"Speech (anchored)" drawAtPoint:NSMakePoint(160.0, 102.0) withAttributes:labelAttrsLight];

    NSGraphicsContext *saved = ctx;
    [gFnBubble applyBubbleShapeWithPointer:YES offsetX:0.0];
    [gFnBubble.waveform resetToDots];
    [gFnBubble applyAccessibility];
    [capsule layoutSubtreeIfNeeded];
    [gFnBubble.surface displayIfNeeded];
    [gFnBubble.scrim displayIfNeeded];
    [CATransaction flush];

    /* Draw resting capsule on light top left */
    CGContextRef cg = saved.CGContext;
    CGContextSaveGState(cg);
    CGContextTranslateCTM(cg, 34.0, 64.0);
    [gFnBubble.shadowHost.layer.sublayers[0] renderInContext:cg];
    CGContextRestoreGState(cg);

    /* Draw resting capsule on dark bottom left */
    CGContextSaveGState(cg);
    CGContextTranslateCTM(cg, 34.0, 14.0);
    [gFnBubble.shadowHost.layer.sublayers[0] renderInContext:cg];
    CGContextRestoreGState(cg);

    /* Draw active-speech capsule on light top right */
    gFnBubble.waveform.displayLevel = 0.52f;
    gFnBubble.waveform.reducedMotion = NO;
    gFnBubble.waveform.phase = 0.25;
    [gFnBubble.waveform applyBarLayout];
    [CATransaction flush];
    CGContextSaveGState(cg);
    CGContextTranslateCTM(cg, 164.0, 64.0);
    [gFnBubble.shadowHost.layer.sublayers[0] renderInContext:cg];
    CGContextRestoreGState(cg);

    /* Draw active-speech capsule on dark bottom right */
    CGContextSaveGState(cg);
    CGContextTranslateCTM(cg, 164.0, 14.0);
    [gFnBubble.shadowHost.layer.sublayers[0] renderInContext:cg];
    CGContextRestoreGState(cg);

    (void)bounds;
    [NSGraphicsContext restoreGraphicsState];

    NSData *png = [rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
    NSString *outPath = [outDir stringByAppendingPathComponent:@"fn-bubble-preview.png"];
    [png writeToFile:outPath atomically:YES];
    printf("Saved bubble preview PNG: %s\n", outPath.UTF8String);
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        test_audio_level_bounds();
        test_bubble_panel_properties_and_position();
        test_bubble_placement_and_clamping();
        test_reverse_menu_bar_motion_math();
        test_waveform_dots_and_bars();
        test_rapid_hold_release_interruption();
        test_bubble_states_transcribing_done_and_errors();
        test_reduce_motion_contrast_transparency_and_dark_mode();
        test_live_preview_bubble_layout_unicode_and_cleanup();

        if (argc >= 3 && strcmp(argv[1], "--snapshot") == 0) {
            save_bubble_snapshot([NSString stringWithUTF8String:argv[2]]);
        }

        test_copy_fallback_overlay_and_dwell();
        puts("Fn bubble UI, waveform, Reduce Motion, and audio level tests passed.");
    }
    return EXIT_SUCCESS;
}
