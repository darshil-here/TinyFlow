#import <AVFoundation/AVFoundation.h>
#import <AppKit/AppKit.h>
#import <Carbon/Carbon.h>
#import <QuartzCore/QuartzCore.h>
#import <ServiceManagement/ServiceManagement.h>

#include "../include/tinyflow-ui.h"
#include "../include/tinyflow-models.h"

#if !__has_feature(objc_arc)
#error "native/interface.m must be compiled with -fobjc-arc"
#endif

NS_ASSUME_NONNULL_BEGIN

#pragma mark - Constants & Shared Helpers

static NSString * const kTFPrefLanguage                     = @"com.tinyflow.language";
static NSString * const kTFPrefMicrophoneUID                = @"com.tinyflow.microphoneUID";
static NSString * const kTFPrefDictationKey                 = @"com.tinyflow.dictationKey";
static NSString * const kTFPrefDoubleTapEnabled             = @"com.tinyflow.doubleTapEnabled";
static NSString * const kTFPrefToggleShortcut               = @"com.tinyflow.toggleShortcut";
static NSString * const kTFPrefAutoPaste                    = @"com.tinyflow.autoPaste";
static NSString * const kTFPrefLaunchAtLogin                = @"com.tinyflow.launchAtLogin";
static NSString * const kTFPrefSoundEffects                 = @"com.tinyflow.soundEffects";
static NSString * const kTFPrefSetupCompleted               = @"com.tinyflow.setupCompleted";

static NSString * const kTFTabDictation       = @"dictation";
static NSString * const kTFTabVocabulary      = @"vocabulary";
static NSString * const kTFTabAgents          = @"agents";
static NSString * const kTFCopyFallbackPrefix = @"Copied — press ⌘V";
static const NSTimeInterval kTFCopyFallbackOverlayDwell = 2.8;

static NSString *tf_language_badge(NSString *code) {
    // The HUD shows the language while Settings spells out each script variant.
    return [[code componentsSeparatedByString:@"-"].firstObject uppercaseString];
}

static NSString *tf_status_title(uint32_t status) {
    switch (status) {
        case TF_STARTING:          return @"Starting…";
        case TF_RECORDING:         return @"Listening";
        case TF_TRANSCRIBING:      return @"Transcribing";
        case TF_MICROPHONE_ERROR:  return @"Microphone Error";
        case TF_EMPTY:             return @"No Speech";
        case TF_RECOGNITION_ERROR: return @"Recognition Error";
        case TF_DONE:              return @"Done";
        case TF_HOTKEY_ERROR:      return @"Shortcut Error";
        default:                   return @"Ready";
    }
}

static BOOL tf_mic_denied(AVAuthorizationStatus s) {
    return s == AVAuthorizationStatusDenied || s == AVAuthorizationStatusRestricted;
}

static void tf_open_mic_privacy(void) {
    NSURL *url = [NSURL URLWithString:@"x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone"];
    if (url != nil) [[NSWorkspace sharedWorkspace] openURL:url];
}

static void tf_open_input_monitoring_privacy(void) {
    NSURL *url = [NSURL URLWithString:@"x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent"];
    if (url != nil) [[NSWorkspace sharedWorkspace] openURL:url];
}

static void tf_open_accessibility_privacy(void) {
    NSURL *url = [NSURL URLWithString:@"x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"];
    if (url != nil) [[NSWorkspace sharedWorkspace] openURL:url];
}

static NSURL *tf_running_app_url(void) {
    NSURL *url = [[NSBundle mainBundle] bundleURL];
    if (url == nil) {
        NSString *arg0 = [[NSProcessInfo processInfo] arguments].firstObject;
        if (arg0.length > 0) url = [NSURL fileURLWithPath:arg0];
    }
    return (url.URLByStandardizingPath != nil) ? url.URLByStandardizingPath : url;
}

static NSString *tf_running_app_path(void) {
    NSString *path = tf_running_app_url().path;
    return (path.length > 0) ? path : @"TinyFlow.app";
}

static void tf_reveal_running_app_in_finder(void) {
    NSURL *url = tf_running_app_url();
    if (url == nil) return;
    [[NSWorkspace sharedWorkspace] activateFileViewerSelectingURLs:@[url]];
}

static NSTextField *tf_path_label(NSString *path) {
    NSTextField *l = [NSTextField labelWithString:path];
    l.translatesAutoresizingMaskIntoConstraints = NO;
    l.font = [NSFont monospacedSystemFontOfSize:[NSFont smallSystemFontSize] weight:NSFontWeightRegular];
    l.textColor = [NSColor secondaryLabelColor];
    l.lineBreakMode = NSLineBreakByTruncatingMiddle;
    l.selectable = YES;
    l.toolTip = path;
    [l setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
    return l;
}

static NSImage * _Nullable tf_symbol(NSString *name, CGFloat pt, NSFontWeight weight, NSString * _Nullable desc) {
    NSImage *img = [NSImage imageWithSystemSymbolName:name accessibilityDescription:desc];
    if (img == nil) return nil;
    return [img imageWithSymbolConfiguration:[NSImageSymbolConfiguration configurationWithPointSize:pt weight:weight]];
}

static NSTextField *tf_label(NSString *text, NSFont *font, NSColor *color) {
    NSTextField *l = [NSTextField labelWithString:text];
    l.translatesAutoresizingMaskIntoConstraints = NO;
    l.font = font;
    l.textColor = color;
    l.lineBreakMode = NSLineBreakByTruncatingTail;
    return l;
}

static NSTextField *tf_caption(NSString *text) {
    NSTextField *l = [NSTextField wrappingLabelWithString:text];
    l.translatesAutoresizingMaskIntoConstraints = NO;
    l.font = [NSFont systemFontOfSize:[NSFont smallSystemFontSize]];
    l.textColor = [NSColor secondaryLabelColor];
    return l;
}

static NSBox *tf_separator(void) {
    NSBox *b = [[NSBox alloc] initWithFrame:NSZeroRect];
    b.translatesAutoresizingMaskIntoConstraints = NO;
    b.boxType = NSBoxSeparator;
    return b;
}

static NSStackView *tf_hstack(NSArray<NSView *> *views, CGFloat spacing) {
    NSStackView *s = [NSStackView stackViewWithViews:views];
    s.translatesAutoresizingMaskIntoConstraints = NO;
    s.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    s.alignment = NSLayoutAttributeCenterY;
    s.spacing = spacing;
    return s;
}

static NSStackView *tf_vstack(NSArray<NSView *> *views, CGFloat spacing) {
    NSStackView *s = [NSStackView stackViewWithViews:views];
    s.translatesAutoresizingMaskIntoConstraints = NO;
    s.orientation = NSUserInterfaceLayoutOrientationVertical;
    s.alignment = NSLayoutAttributeLeading;
    s.spacing = spacing;
    return s;
}

static NSImageView *tf_dot_view(CGFloat pt) {
    NSImageView *v = [[NSImageView alloc] initWithFrame:NSZeroRect];
    v.translatesAutoresizingMaskIntoConstraints = NO;
    v.imageAlignment = NSImageAlignCenter;
    [v.widthAnchor constraintEqualToConstant:pt + 4.0].active = YES;
    [v.heightAnchor constraintEqualToConstant:pt + 4.0].active = YES;
    return v;
}

static void tf_set_dot(NSImageView *v, NSString *symbol, NSColor *tint, CGFloat pt, NSString *desc) {
    v.image = tf_symbol(symbol, pt, NSFontWeightSemibold, desc);
    v.contentTintColor = tint;
}

static void tf_pin_edges(NSView *child, NSView *parent, NSEdgeInsets insets) {
    child.translatesAutoresizingMaskIntoConstraints = NO;
    [parent addSubview:child];
    [NSLayoutConstraint activateConstraints:@[
        [child.topAnchor constraintEqualToAnchor:parent.topAnchor constant:insets.top],
        [child.leadingAnchor constraintEqualToAnchor:parent.leadingAnchor constant:insets.left],
        [child.trailingAnchor constraintEqualToAnchor:parent.trailingAnchor constant:-insets.right],
        [child.bottomAnchor constraintEqualToAnchor:parent.bottomAnchor constant:-insets.bottom],
    ]];
}

static NSDictionary<NSString *, id> * _Nullable tf_language_entry(NSString *code) {
    for (NSDictionary<NSString *, id> *entry in tf_model_languages()) {
        if ([entry[@"code"] isEqualToString:code]) return entry;
    }
    return nil;
}

static void tf_fill_languages_with_options(NSPopUpButton *popup, NSString *selected, BOOL showInstalledQualifier) {
    [popup removeAllItems];
    NSArray *languages = [tf_model_languages() sortedArrayUsingComparator:^NSComparisonResult(NSDictionary *left, NSDictionary *right) {
        return [left[@"name"] localizedStandardCompare:right[@"name"]];
    }];
    for (NSDictionary<NSString *, id> *entry in languages) {
        NSString *code = entry[@"code"];
        BOOL installed = tf_model_url_for_language(code) != nil;
        NSString *title = nil;
        if (installed) {
            title = showInstalledQualifier
                ? [NSString stringWithFormat:@"%@ (installed)", entry[@"name"]]
                : entry[@"name"];
        } else {
            title = showInstalledQualifier
                ? [NSString stringWithFormat:@"%@ (download)", entry[@"name"]]
                : entry[@"name"];
        }
        if ([popup itemWithTitle:title] != nil) title = [NSString stringWithFormat:@"%@ · %@", title, code];
        [popup addItemWithTitle:title];
        popup.lastItem.representedObject = code;
        if (!showInstalledQualifier && !installed) {
            popup.lastItem.image = tf_symbol(@"icloud.and.arrow.down", 12.0, NSFontWeightRegular, @"Download required");
            popup.lastItem.toolTip = @"Download required";
        }
        if ([code isEqualToString:selected]) [popup selectItem:popup.lastItem];
    }
}

static void tf_fill_languages(NSPopUpButton *popup, NSString *selected) {
    tf_fill_languages_with_options(popup, selected, YES);
}

static void tf_fill_microphones(NSPopUpButton *popup, NSString *selectedUID) {
    [popup removeAllItems];
    [popup addItemWithTitle:@"System Default"];
    popup.lastItem.representedObject = @"";
    NSInteger match = (selectedUID.length == 0) ? 0 : -1;

    NSArray<NSDictionary<NSString *, NSString *> *> *devices = tf_microphone_options();
    if (devices.count > 0) {
        [popup.menu addItem:[NSMenuItem separatorItem]];
        for (NSDictionary<NSString *, NSString *> *d in devices) {
            NSString *uid = d[@"uid"];
            if (uid.length == 0) continue;
            NSString *name = d[@"name"];
            [popup addItemWithTitle:(name.length > 0 ? name : uid)];
            popup.lastItem.representedObject = uid;
            if ([uid isEqualToString:selectedUID]) match = popup.numberOfItems - 1;
        }
    }
    if (selectedUID.length > 0 && match < 0) {
        [popup.menu addItem:[NSMenuItem separatorItem]];
        [popup addItemWithTitle:@"Saved Microphone (Unavailable)"];
        popup.lastItem.representedObject = selectedUID;
        popup.lastItem.toolTip = selectedUID;
        match = popup.numberOfItems - 1;
    }
    [popup selectItemAtIndex:(match >= 0 ? match : 0)];
}

static NSString *tf_popup_value(NSPopUpButton *popup) {
    id obj = popup.selectedItem.representedObject;
    return [obj isKindOfClass:[NSString class]] ? (NSString *)obj : @"";
}

static NSString *tf_dictation_key_name_string(uint32_t key) {
    return [NSString stringWithUTF8String:tf_dictation_key_name(key)] ?: @"Off";
}

static NSString *tf_dictation_key_popup_title(uint32_t key) {
    switch (key) {
        case TF_DICTATION_KEY_RIGHT_OPTION: return @"Right Option (⌥)";
        case TF_DICTATION_KEY_LEFT_OPTION: return @"Left Option (⌥)";
        case TF_DICTATION_KEY_FN: return @"Fn (Globe)";
        case TF_DICTATION_KEY_RIGHT_COMMAND: return @"Right Command (⌘)";
        case TF_DICTATION_KEY_RIGHT_CONTROL: return @"Right Control (⌃)";
        case TF_DICTATION_KEY_RIGHT_SHIFT: return @"Right Shift (⇧)";
        case TF_DICTATION_KEY_OFF:
        default: return @"Off";
    }
}

static uint32_t tf_carbon_modifiers_from_cocoa(NSEventModifierFlags flags) {
    uint32_t mods = 0;
    if ((flags & NSEventModifierFlagControl) != 0) mods |= controlKey;
    if ((flags & NSEventModifierFlagOption) != 0) mods |= optionKey;
    if ((flags & NSEventModifierFlagShift) != 0) mods |= shiftKey;
    if ((flags & NSEventModifierFlagCommand) != 0) mods |= cmdKey;
    return mods;
}

static void tf_style_toggle(NSButton *btn, uint32_t status) {
    if (status == TF_RECORDING) {
        btn.title = @"Stop Dictation";
        btn.enabled = YES;
        btn.image = tf_symbol(@"stop.fill", 12.0, NSFontWeightSemibold, @"Stop");
        btn.contentTintColor = [NSColor systemRedColor];
    } else if (status == TF_STARTING) {
        btn.title = @"Starting…";
        btn.enabled = NO;
        btn.image = tf_symbol(@"mic.badge.plus", 12.0, NSFontWeightSemibold, @"Starting");
        btn.contentTintColor = nil;
    } else if (status == TF_TRANSCRIBING) {
        btn.title = @"Transcribing…";
        btn.enabled = NO;
        btn.image = tf_symbol(@"ellipsis.circle", 12.0, NSFontWeightSemibold, @"Transcribing");
        btn.contentTintColor = [NSColor systemBlueColor];
    } else {
        btn.title = @"Start Dictation";
        btn.enabled = YES;
        btn.image = tf_symbol(@"mic.fill", 12.0, NSFontWeightSemibold, @"Start");
        btn.contentTintColor = nil;
    }
    btn.imagePosition = NSImageLeading;
    [btn setAccessibilityLabel:btn.title];
}

static void tf_set_pref_language(NSString *code);
static void tf_set_pref_mic(NSString *uid);
static void tf_set_pref_dictation_key(uint32_t key);
static void tf_set_pref_double_tap(BOOL enabled);
static void tf_set_pref_toggle_shortcut(TinyFlowToggleShortcut shortcut);
static void tf_set_pref_auto_paste(BOOL enabled);
static void tf_set_pref_launch_at_login(BOOL enabled);
static void tf_set_pref_sound_effects(BOOL enabled);
static void tf_mark_setup_done(void);
static void tf_sync_permissions(void);
static void tf_sync_language_controls(BOOL reloadMenu);

#pragma mark - Shared State

@class TFSettingsController;
@class TFSetupController;
@class TFOverlayController;
@class TFFnBubbleController;

static TFSettingsController *gSettings = nil;
static TFSetupController *gSetup = nil;
static TFOverlayController *gOverlay = nil;
static TFFnBubbleController *gFnBubble = nil;
static uint32_t gLastStatus = TF_READY;
static NSString *gLastDetail = @"";
static NSString *gLivePreviewCommitted = @"";
static NSString *gLivePreviewPartial = @"";
static uint64_t gSetupSessionToken = 0;
static uint64_t gSetupCaptureToken = 0;
static BOOL gSetupAcceptingPractice = NO;
static NSString * _Nullable gLanguageCandidate;
static BOOL gLanguageDownloading;
static double gLanguageProgress;
static NSError * _Nullable gLanguageError;

static NSString *tf_language_display_name(NSDictionary<NSString *, id> * _Nullable entry, NSString *fallback) {
    NSString *name = [entry[@"name"] isKindOfClass:NSString.class] ? entry[@"name"] : fallback;
    NSString *pack = [entry[@"pack"] isKindOfClass:NSString.class] ? entry[@"pack"] : @"";
    if (pack.length > 0 && ![name containsString:pack]) {
        return [NSString stringWithFormat:@"%@ (%@)", name, pack];
    }
    return name;
}

static NSString *tf_selected_model_code(void) {
    return gLanguageCandidate ?: tf_setting_language();
}

static BOOL tf_selected_model_ready(void) {
    return tf_model_url_for_language(tf_selected_model_code()) != nil;
}

#pragma mark - Helper Views

@interface TFFlippedView : NSView
@end
@implementation TFFlippedView
- (BOOL)isFlipped { return YES; }
@end

static NSView *tf_embed_scroll_view(NSView * _Nullable embedded, NSString *fallback) {
    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSZeroRect];
    scroll.translatesAutoresizingMaskIntoConstraints = NO;
    scroll.drawsBackground = NO;
    scroll.borderType = NSNoBorder;
    scroll.hasVerticalScroller = YES;
    scroll.autohidesScrollers = YES;

    TFFlippedView *doc = [[TFFlippedView alloc] initWithFrame:NSZeroRect];
    doc.translatesAutoresizingMaskIntoConstraints = NO;
    scroll.documentView = doc;

    NSView *content = (embedded != nil) ? embedded : tf_caption(fallback);
    BOOL addFallbackHeight = (embedded != nil && embedded.constraints.count == 0 && embedded.frame.size.height > 0.0);
    CGFloat minH = addFallbackHeight ? embedded.frame.size.height : 0.0;
    content.translatesAutoresizingMaskIntoConstraints = NO;
    [doc addSubview:content];

    NSMutableArray<NSLayoutConstraint *> *c = [NSMutableArray arrayWithObjects:
        [doc.widthAnchor constraintEqualToAnchor:scroll.contentView.widthAnchor],
        [content.topAnchor constraintEqualToAnchor:doc.topAnchor constant:16.0],
        [content.leadingAnchor constraintEqualToAnchor:doc.leadingAnchor constant:20.0],
        [content.trailingAnchor constraintEqualToAnchor:doc.trailingAnchor constant:-20.0],
        [doc.bottomAnchor constraintGreaterThanOrEqualToAnchor:content.bottomAnchor constant:16.0],
        nil];
    if (addFallbackHeight) {
        NSLayoutConstraint *h = [content.heightAnchor constraintGreaterThanOrEqualToConstant:minH];
        h.priority = NSLayoutPriorityDefaultLow;
        [c addObject:h];
    }
    [NSLayoutConstraint activateConstraints:c];
    return scroll;
}

@interface TFPlaceholderTextView : NSTextView
@property (nonatomic, copy) NSString *placeholderText;
@end

@implementation TFPlaceholderTextView

- (void)drawRect:(NSRect)dirtyRect {
    [super drawRect:dirtyRect];
    if (self.string.length == 0 && self.placeholderText.length > 0) {
        NSDictionary *attrs = @{
            NSFontAttributeName: (self.font != nil) ? self.font : [NSFont systemFontOfSize:13.0],
            NSForegroundColorAttributeName: [NSColor placeholderTextColor],
        };
        NSSize inset = self.textContainerInset;
        CGFloat pad = self.textContainer.lineFragmentPadding;
        NSRect r = NSMakeRect(inset.width + pad, inset.height,
                              MAX(0.0, NSWidth(self.bounds) - (inset.width + pad) * 2.0),
                              MAX(0.0, NSHeight(self.bounds) - inset.height * 2.0));
        [self.placeholderText drawInRect:r withAttributes:attrs];
    }
}

- (void)setString:(NSString *)string { [super setString:string]; [self setNeedsDisplay:YES]; }
- (void)didChangeText { [super didChangeText]; [self setNeedsDisplay:YES]; }

@end

#pragma mark - Overlay Status Panel

@interface TFOverlayPanel : NSPanel
@end
@implementation TFOverlayPanel
- (BOOL)canBecomeKeyWindow { return NO; }
- (BOOL)canBecomeMainWindow { return NO; }
@end

@interface TFOverlayIndicatorView : NSView
@property (nonatomic, strong) NSMutableArray<CALayer *> *bars;
@property (nonatomic, strong) CAShapeLayer *spinner;
@property (nonatomic, strong) NSImageView *icon;
@end

@implementation TFOverlayIndicatorView

- (instancetype)initWithFrame:(NSRect)frame {
    self = [super initWithFrame:frame];
    if (self == nil) return nil;
    self.wantsLayer = YES;
    _bars = [NSMutableArray arrayWithCapacity:3];
    for (NSInteger i = 0; i < 3; i++) {
        CALayer *bar = [CALayer layer];
        bar.cornerRadius = 1.5;
        bar.backgroundColor = [NSColor systemRedColor].CGColor;
        [self.layer addSublayer:bar];
        [_bars addObject:bar];
    }
    _spinner = [CAShapeLayer layer];
    _spinner.fillColor = [NSColor clearColor].CGColor;
    _spinner.strokeColor = [NSColor systemBlueColor].CGColor;
    _spinner.lineWidth = 2.0;
    _spinner.lineCap = kCALineCapRound;
    _spinner.strokeStart = 0.08;
    _spinner.strokeEnd = 0.78;
    [self.layer addSublayer:_spinner];

    _icon = [[NSImageView alloc] initWithFrame:NSZeroRect];
    _icon.translatesAutoresizingMaskIntoConstraints = NO;
    _icon.imageScaling = NSImageScaleProportionallyUpOrDown;
    [self addSubview:_icon];
    [NSLayoutConstraint activateConstraints:@[
        [_icon.centerXAnchor constraintEqualToAnchor:self.centerXAnchor],
        [_icon.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
        [_icon.widthAnchor constraintEqualToConstant:16.0],
        [_icon.heightAnchor constraintEqualToConstant:16.0],
    ]];
    return self;
}

- (void)layout {
    [super layout];
    CGFloat w = NSWidth(self.bounds), h = NSHeight(self.bounds);
    CGFloat heights[3] = { 8.0, 14.0, 10.0 };
    CGFloat startX = (w - (3.0 * 3.0 + 2.0 * 2.5)) * 0.5;
    for (NSInteger i = 0; i < 3; i++) {
        CALayer *bar = self.bars[(NSUInteger)i];
        bar.bounds = CGRectMake(0.0, 0.0, 3.0, heights[i]);
        bar.position = CGPointMake(startX + (CGFloat)i * 5.5 + 1.5, h * 0.5);
    }
    self.spinner.frame = CGRectMake((w - 15.0) * 0.5, (h - 15.0) * 0.5, 15.0, 15.0);
    CGPathRef p = CGPathCreateWithEllipseInRect(CGRectInset(self.spinner.bounds, 1.0, 1.0), NULL);
    self.spinner.path = p;
    CGPathRelease(p);
}

- (void)stopAnimations {
    for (CALayer *bar in self.bars) {
        [bar removeAllAnimations];
        bar.transform = CATransform3DIdentity;
    }
    [self.spinner removeAllAnimations];
    self.spinner.transform = CATransform3DIdentity;
}

- (void)updateForStatus:(uint32_t)status reducedMotion:(BOOL)rm {
    [self stopAnimations];
    BOOL showBars = (status == TF_RECORDING);
    BOOL showSpin = (status == TF_TRANSCRIBING && !rm);
    for (CALayer *bar in self.bars) bar.hidden = !showBars;
    self.spinner.hidden = !showSpin;
    self.icon.hidden = (showBars || showSpin);

    if (showBars) {
        if (!rm) {
            CGFloat durs[3] = { 0.58, 0.46, 0.64 }, offs[3] = { 0.0, 0.14, 0.28 }, mins[3] = { 0.48, 0.40, 0.52 };
            for (NSInteger i = 0; i < 3; i++) {
                CABasicAnimation *a = [CABasicAnimation animationWithKeyPath:@"transform.scale.y"];
                a.fromValue = @(mins[i]);
                a.toValue = @(1.0);
                a.duration = durs[i];
                a.autoreverses = YES;
                a.repeatCount = HUGE_VALF;
                a.beginTime = CACurrentMediaTime() + offs[i];
                a.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
                [self.bars[(NSUInteger)i] addAnimation:a forKey:@"tf.wave"];
            }
        }
        return;
    }
    if (showSpin) {
        CABasicAnimation *a = [CABasicAnimation animationWithKeyPath:@"transform.rotation.z"];
        a.fromValue = @(0.0);
        a.toValue = @(-M_PI * 2.0);
        a.duration = 0.85;
        a.repeatCount = HUGE_VALF;
        a.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionLinear];
        [self.spinner addAnimation:a forKey:@"tf.spin"];
        return;
    }

    NSString *sym = @"mic";
    NSColor *tint = [NSColor labelColor];
    switch (status) {
        case TF_STARTING:          sym = @"mic.badge.plus"; tint = [NSColor secondaryLabelColor]; break;
        case TF_TRANSCRIBING:      sym = @"ellipsis.circle.fill"; tint = [NSColor systemBlueColor]; break;
        case TF_DONE:              sym = @"checkmark.circle.fill"; tint = [NSColor systemGreenColor]; break;
        case TF_EMPTY:             sym = @"waveform.slash"; tint = [NSColor secondaryLabelColor]; break;
        case TF_MICROPHONE_ERROR:  sym = @"mic.slash.fill"; tint = [NSColor systemOrangeColor]; break;
        case TF_RECOGNITION_ERROR: sym = @"exclamationmark.triangle.fill"; tint = [NSColor systemOrangeColor]; break;
        case TF_HOTKEY_ERROR:      sym = @"keyboard.badge.ellipsis"; tint = [NSColor systemOrangeColor]; break;
        default: break;
    }
    self.icon.image = tf_symbol(sym, 14.0, NSFontWeightSemibold, tf_status_title(status));
    self.icon.contentTintColor = tint;
}

@end

@interface TFOverlayController : NSObject
@property (nonatomic, strong) TFOverlayPanel *panel;
@property (nonatomic, strong) NSVisualEffectView *blur;
@property (nonatomic, strong) NSView *surface;
@property (nonatomic, strong) TFOverlayIndicatorView *indicator;
@property (nonatomic, strong) NSTextField *titleLabel;
@property (nonatomic, strong) NSTextField *detailLabel;
@property (nonatomic, strong) NSTextField *badgeLabel;
@property (nonatomic, assign) uint64_t seq;
@property (nonatomic, assign) uint32_t status;
@property (nonatomic, copy) NSString *lastAnnouncement;
@property (nonatomic, weak, nullable) NSStatusBarButton *anchor;
@property (nonatomic, strong, nullable) id axObserver;
@end

@implementation TFOverlayController

- (instancetype)init {
    self = [super init];
    if (self == nil) return nil;
    _status = TF_READY;
    _lastAnnouncement = @"";

    NSRect frame = NSMakeRect(0.0, 0.0, 210.0, 44.0);
    _panel = [[TFOverlayPanel alloc] initWithContentRect:frame
                                               styleMask:(NSWindowStyleMaskBorderless | NSWindowStyleMaskNonactivatingPanel)
                                                 backing:NSBackingStoreBuffered
                                                   defer:YES];
    _panel.level = NSStatusWindowLevel;
    _panel.collectionBehavior = (NSWindowCollectionBehaviorCanJoinAllSpaces |
                                 NSWindowCollectionBehaviorFullScreenAuxiliary |
                                 NSWindowCollectionBehaviorTransient |
                                 NSWindowCollectionBehaviorIgnoresCycle);
    _panel.ignoresMouseEvents = YES;
    _panel.opaque = NO;
    _panel.backgroundColor = [NSColor clearColor];
    _panel.hasShadow = YES;
    _panel.hidesOnDeactivate = NO;
    _panel.animationBehavior = NSWindowAnimationBehaviorNone;
    [_panel setAccessibilityRole:NSAccessibilityPopoverRole];
    [_panel setAccessibilityLabel:@"TinyFlow dictation status"];

    _surface = [[NSView alloc] initWithFrame:frame];
    _surface.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    _surface.wantsLayer = YES;
    _surface.layer.masksToBounds = YES;
    _surface.layer.cornerRadius = 20.0;
    _surface.layer.cornerCurve = kCACornerCurveContinuous;
    _panel.contentView = _surface;

    _blur = [[NSVisualEffectView alloc] initWithFrame:frame];
    _blur.blendingMode = NSVisualEffectBlendingModeBehindWindow;
    _blur.material = NSVisualEffectMaterialPopover;
    _blur.state = NSVisualEffectStateActive;
    tf_pin_edges(_blur, _surface, NSEdgeInsetsZero);

    _indicator = [[TFOverlayIndicatorView alloc] initWithFrame:NSMakeRect(0.0, 0.0, 20.0, 20.0)];
    _indicator.translatesAutoresizingMaskIntoConstraints = NO;
    [_indicator.widthAnchor constraintEqualToConstant:20.0].active = YES;
    [_indicator.heightAnchor constraintEqualToConstant:20.0].active = YES;

    _titleLabel = tf_label(@"Ready", [NSFont systemFontOfSize:13.0 weight:NSFontWeightSemibold], [NSColor labelColor]);
    [_titleLabel setContentCompressionResistancePriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationHorizontal];
    _detailLabel = tf_label(@"", [NSFont systemFontOfSize:11.0], [NSColor secondaryLabelColor]);

    _badgeLabel = tf_label(@"EN", [NSFont monospacedSystemFontOfSize:10.0 weight:NSFontWeightSemibold], [NSColor secondaryLabelColor]);
    _badgeLabel.wantsLayer = YES;
    _badgeLabel.alignment = NSTextAlignmentCenter;
    _badgeLabel.layer.cornerRadius = 4.0;
    _badgeLabel.layer.borderWidth = 0.75;
    [_badgeLabel setContentCompressionResistancePriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationHorizontal];
    [_badgeLabel.widthAnchor constraintGreaterThanOrEqualToConstant:24.0].active = YES;
    [_badgeLabel.heightAnchor constraintEqualToConstant:16.0].active = YES;

    NSStackView *row = tf_hstack(@[_indicator, tf_vstack(@[_titleLabel, _detailLabel], 1.0), _badgeLabel], 9.0);
    tf_pin_edges(row, _surface, NSEdgeInsetsMake(9.0, 13.0, 9.0, 13.0));
    [_surface.widthAnchor constraintGreaterThanOrEqualToConstant:156.0].active = YES;
    [_surface.widthAnchor constraintLessThanOrEqualToConstant:340.0].active = YES;

    [self applyAccessibility];
    __weak TFOverlayController *weakSelf = self;
    _axObserver = [[[NSWorkspace sharedWorkspace] notificationCenter]
        addObserverForName:NSWorkspaceAccessibilityDisplayOptionsDidChangeNotification
                    object:nil
                     queue:[NSOperationQueue mainQueue]
                usingBlock:^(NSNotification * _Nonnull note) {
                    (void)note;
                    [weakSelf applyAccessibility];
                }];
    return self;
}

- (void)dealloc {
    if (_axObserver != nil) [[[NSWorkspace sharedWorkspace] notificationCenter] removeObserver:_axObserver];
}

- (void)applyAccessibility {
    NSWorkspace *ws = [NSWorkspace sharedWorkspace];
    BOOL rt = ws.accessibilityDisplayShouldReduceTransparency;
    BOOL ic = ws.accessibilityDisplayShouldIncreaseContrast;
    BOOL rm = ws.accessibilityDisplayShouldReduceMotion;

    self.blur.hidden = rt;
    self.surface.layer.backgroundColor = rt ? [NSColor windowBackgroundColor].CGColor : [NSColor clearColor].CGColor;
    NSColor *border = (self.status == TF_RECORDING)
        ? [[NSColor systemRedColor] colorWithAlphaComponent:(ic ? 0.85 : 0.35)]
        : (self.status == TF_TRANSCRIBING)
        ? [[NSColor systemBlueColor] colorWithAlphaComponent:(ic ? 0.85 : 0.35)]
        : ic ? [[NSColor labelColor] colorWithAlphaComponent:0.55]
        : [[NSColor separatorColor] colorWithAlphaComponent:0.7];
    self.surface.layer.borderWidth = ic ? 1.5 : 0.75;
    self.surface.layer.borderColor = border.CGColor;
    self.badgeLabel.layer.borderColor = [[NSColor separatorColor] colorWithAlphaComponent:(ic ? 0.85 : 0.65)].CGColor;
    self.badgeLabel.textColor = ic ? [NSColor labelColor] : [NSColor secondaryLabelColor];
    self.detailLabel.textColor = ic ? [NSColor labelColor] : [NSColor secondaryLabelColor];
    self.titleLabel.textColor = (self.status == TF_RECORDING) ? [NSColor systemRedColor]
                              : (self.status == TF_TRANSCRIBING) ? [NSColor systemBlueColor]
                              : [NSColor labelColor];
    [self.indicator updateForStatus:self.status reducedMotion:rm];
}

- (void)positionForAnchor:(NSStatusBarButton * _Nullable)anchor {
    [self.surface layoutSubtreeIfNeeded];
    NSSize fit = [self.surface fittingSize];
    CGFloat w = MIN(340.0, MAX(156.0, ceil(fit.width)));
    CGFloat h = MAX(38.0, ceil(fit.height));
    self.surface.layer.cornerRadius = MIN(20.0, h * 0.5);

    NSScreen *screen = (anchor.window.screen != nil) ? anchor.window.screen : nil;
    if (screen == nil) {
        NSPoint mouse = [NSEvent mouseLocation];
        for (NSScreen *s in [NSScreen screens]) {
            if (NSPointInRect(mouse, s.frame)) { screen = s; break; }
        }
    }
    if (screen == nil) screen = ([NSScreen mainScreen] != nil) ? [NSScreen mainScreen] : [NSScreen screens].firstObject;
    if (screen == nil) { [self.panel setFrame:NSMakeRect(0.0, 0.0, w, h) display:NO]; return; }

    NSRect vis = screen.visibleFrame;
    CGFloat x = NSMidX(vis) - w * 0.5;
    CGFloat y = NSMaxY(vis) - h - 14.0;
    if (anchor != nil && anchor.window != nil) {
        NSRect br = [anchor.window convertRectToScreen:[anchor convertRect:anchor.bounds toView:nil]];
        if (NSWidth(br) > 0.0 && NSHeight(br) > 0.0) {
            x = NSMidX(br) - w * 0.5;
            y = NSMinY(br) - h - 8.0;
        }
    }
    CGFloat minX = NSMinX(vis) + 12.0, maxX = NSMaxX(vis) - w - 12.0;
    x = (maxX >= minX) ? MIN(MAX(x, minX), maxX) : NSMinX(vis);
    CGFloat minY = NSMinY(vis) + 12.0, maxY = NSMaxY(vis) - h - 6.0;
    if (maxY >= minY) y = MIN(MAX(y, minY), maxY);
    [self.panel setFrame:NSMakeRect(round(x), round(y), w, h) display:YES];
}

- (void)hideSeq:(uint64_t)seq {
    if (seq != self.seq || !self.panel.isVisible) return;
    if ([NSWorkspace sharedWorkspace].accessibilityDisplayShouldReduceMotion) {
        [self.indicator stopAnimations];
        [self.panel orderOut:nil];
        self.panel.alphaValue = 1.0;
        return;
    }
    [NSAnimationContext runAnimationGroup:^(NSAnimationContext * _Nonnull ctx) {
        ctx.duration = 0.12;
        ctx.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut];
        ctx.allowsImplicitAnimation = YES;
        self.panel.animator.alphaValue = 0.0;
    } completionHandler:^{
        if (seq == self.seq) {
            [self.indicator stopAnimations];
            [self.panel orderOut:nil];
            self.panel.alphaValue = 1.0;
        }
    }];
}

- (void)hideImmediately {
    self.seq++;
    [self.indicator stopAnimations];
    if (self.panel.isVisible) {
        [self.panel orderOut:nil];
    }
    self.panel.alphaValue = 1.0;
}

- (void)update:(uint32_t)status detail:(NSString *)detail anchor:(NSStatusBarButton * _Nullable)anchor {
    uint64_t seq = ++self.seq;
    BOOL changed = (status != self.status);
    self.status = status;
    if (anchor != nil) self.anchor = anchor;

    if (status == TF_READY) {
        self.lastAnnouncement = @"";
        [self hideSeq:seq];
        return;
    }

    NSString *title = tf_status_title(status);
    NSString *shown = detail;
    BOOL copyFallback = (status == TF_DONE && [detail hasPrefix:kTFCopyFallbackPrefix]);
    if (copyFallback) {
        title = @"Copied";
        NSString *suffix = [detail substringFromIndex:kTFCopyFallbackPrefix.length];
        shown = [@"Press ⌘V" stringByAppendingString:suffix];
    } else if (shown.length == 0) {
        if (status == TF_RECORDING) {
            uint32_t key = tf_setting_dictation_key();
            if (key != TF_DICTATION_KEY_OFF) {
                shown = [NSString stringWithFormat:@"Release %@ or press Esc to cancel", tf_dictation_key_name_string(key)];
            } else {
                TinyFlowToggleShortcut shortcut = tf_setting_toggle_shortcut();
                shown = tf_toggle_shortcut_is_none(shortcut)
                    ? @"Press Esc to cancel"
                    : [NSString stringWithFormat:@"Press %@ or Esc to cancel", tf_toggle_shortcut_display(shortcut)];
            }
        }
        else if (status == TF_TRANSCRIBING) shown = @"On-device recognition";
    }
    self.titleLabel.stringValue = title;
    self.detailLabel.stringValue = shown;
    self.detailLabel.hidden = (shown.length == 0);
    BOOL showBadge = (status == TF_STARTING || status == TF_RECORDING || status == TF_TRANSCRIBING);
    self.badgeLabel.hidden = !showBadge;
    if (showBadge) self.badgeLabel.stringValue = tf_language_badge(tf_setting_language());

    [self applyAccessibility];
    [self positionForAnchor:(anchor != nil) ? anchor : self.anchor];

    BOOL rm = [NSWorkspace sharedWorkspace].accessibilityDisplayShouldReduceMotion;
    if (!self.panel.isVisible) {
        self.panel.alphaValue = rm ? 1.0 : 0.0;
        [self.panel orderFrontRegardless];
    }
    if (!rm && self.panel.alphaValue < 1.0) {
        [NSAnimationContext runAnimationGroup:^(NSAnimationContext * _Nonnull ctx) {
            ctx.duration = 0.14;
            ctx.allowsImplicitAnimation = YES;
            self.panel.animator.alphaValue = 1.0;
        } completionHandler:nil];
    }

    if (changed) {
        NSString *msg = (shown.length > 0) ? [NSString stringWithFormat:@"%@. %@", title, shown] : title;
        if (![msg isEqualToString:self.lastAnnouncement]) {
            self.lastAnnouncement = msg;
            NSAccessibilityPostNotificationWithUserInfo(NSApp, NSAccessibilityAnnouncementRequestedNotification, @{
                NSAccessibilityAnnouncementKey: msg,
                NSAccessibilityPriorityKey: @(NSAccessibilityPriorityHigh),
            });
        }
    }

    NSTimeInterval delay = (status == TF_DONE)
                         ? (copyFallback ? kTFCopyFallbackOverlayDwell : 1.2)
                         : (status == TF_EMPTY) ? 1.4
                         : (status == TF_MICROPHONE_ERROR || status == TF_RECOGNITION_ERROR || status == TF_HOTKEY_ERROR) ? 2.8 : 0.0;
    if (delay > 0.0) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [self hideSeq:seq];
        });
    }
}

@end

#pragma mark - Compact Fn-Held Dictation Bubble

static const CGFloat kTFBubbleWidth = 76.0;
static const CGFloat kTFBubbleMaxWidth = 400.0;
static const CGFloat kTFBubbleHeight = 28.0;
static const CGFloat kTFBubblePointerHeight = 5.0;
static const CGFloat kTFBubblePointerHalfWidth = 5.5;
static const CGFloat kTFBubbleShadowPad = 12.0;
static const CGFloat kTFBubbleAnchorGap = 4.0;
static const CGFloat kTFBubbleTopFallbackMargin = 6.0;
static const CGFloat kTFBubbleSideMargin = 12.0;
static const CGFloat kTFBubbleBottomMargin = 8.0;
static const CGFloat kTFBubbleMotionSlide = 4.0;
static const CGFloat kTFBubbleWaveformWidth = 56.0;
static const CGFloat kTFBubbleTextGap = 4.0;
static const CGFloat kTFBubbleTextRightPad = 12.0;
static const NSTimeInterval kTFBubbleShowDuration = 0.16;
static const NSTimeInterval kTFBubbleHideDuration = 0.09;
static const NSTimeInterval kTFBubbleTickInterval = 0.025;
static const NSTimeInterval kTFBubbleDoneDwell = 1.2;
static const NSInteger kTFWaveformBarCount = 9;
static const NSUInteger kTFPreviewTailComposedLimit = 240;

typedef struct {
    NSRect panelFrame;
    NSRect capsuleRect;
    BOOL hasPointer;
    CGFloat pointerOffsetX;
    CGPoint pivot;
} TFFnBubblePlacement;

static TFFnBubblePlacement tf_compute_bubble_placement_for_width(NSRect screenFrame,
                                                                 NSRect visibleFrame,
                                                                 BOOL hasAnchorRect,
                                                                 NSRect anchorRect,
                                                                 CGFloat width) {
    TFFnBubblePlacement p;
    CGFloat w = width > 0.0 ? width : kTFBubbleWidth;
    CGFloat h = kTFBubbleHeight;
    CGFloat ptrH = kTFBubblePointerHeight;
    CGFloat pw = w + kTFBubbleShadowPad * 2.0;
    CGFloat ph = h + ptrH + kTFBubbleShadowPad * 2.0;

    BOOL validAnchor = (hasAnchorRect &&
                        NSWidth(anchorRect) > 0.0 &&
                        NSHeight(anchorRect) > 0.0 &&
                        NSIntersectsRect(anchorRect, screenFrame));

    CGFloat capsuleX = NSMidX(visibleFrame) - w * 0.5;
    CGFloat capsuleY = NSMaxY(visibleFrame) - h - kTFBubbleTopFallbackMargin;
    if (validAnchor) {
        capsuleX = NSMidX(anchorRect) - w * 0.5;
        capsuleY = NSMinY(anchorRect) - kTFBubbleAnchorGap - ptrH - h;
    }

    CGFloat minX = NSMinX(visibleFrame) + kTFBubbleSideMargin;
    CGFloat maxX = NSMaxX(visibleFrame) - w - kTFBubbleSideMargin;
    capsuleX = (maxX >= minX) ? MIN(MAX(capsuleX, minX), maxX) : NSMinX(visibleFrame);

    CGFloat minY = NSMinY(visibleFrame) + kTFBubbleBottomMargin;
    CGFloat maxY = NSMaxY(visibleFrame) - h - (validAnchor ? (ptrH + 2.0) : kTFBubbleTopFallbackMargin);
    if (maxY >= minY) {
        capsuleY = MIN(MAX(capsuleY, minY), maxY);
    }

    capsuleX = round(capsuleX);
    capsuleY = round(capsuleY);

    CGFloat ptrOffset = 0.0;
    if (validAnchor) {
        CGFloat maxOffset = w * 0.5 - (h * 0.5) - kTFBubblePointerHalfWidth;
        CGFloat rawOffset = NSMidX(anchorRect) - (capsuleX + w * 0.5);
        ptrOffset = MIN(MAX(rawOffset, -maxOffset), maxOffset);
    }

    p.capsuleRect = NSMakeRect(capsuleX, capsuleY, w, h);
    p.panelFrame = NSMakeRect(capsuleX - kTFBubbleShadowPad,
                              capsuleY - kTFBubbleShadowPad,
                              pw,
                              ph);
    p.hasPointer = validAnchor;
    p.pointerOffsetX = ptrOffset;
    p.pivot = CGPointMake(w * 0.5 + ptrOffset, h + (validAnchor ? ptrH : 0.0));
    return p;
}

static TFFnBubblePlacement tf_compute_bubble_placement(NSRect screenFrame,
                                                       NSRect visibleFrame,
                                                       BOOL hasAnchorRect,
                                                       NSRect anchorRect) {
    return tf_compute_bubble_placement_for_width(screenFrame, visibleFrame,
                                                 hasAnchorRect, anchorRect, kTFBubbleWidth);
}

static CGPathRef tf_bubble_path(CGFloat w, CGFloat h, BOOL hasPointer, CGFloat pointerOffsetX) {
    CGFloat r = h * 0.5;
    if (!hasPointer) {
        return CGPathCreateWithRoundedRect(CGRectMake(0.0, 0.0, w, h), r, r, NULL);
    }
    CGFloat maxOffset = w * 0.5 - r - kTFBubblePointerHalfWidth;
    CGFloat clampedOffset = MIN(MAX(pointerOffsetX, -maxOffset), maxOffset);
    CGFloat px = w * 0.5 + clampedOffset;
    CGFloat ptrTop = h + kTFBubblePointerHeight;
    CGFloat hw = kTFBubblePointerHalfWidth;

    CGMutablePathRef path = CGPathCreateMutable();
    CGPathMoveToPoint(path, NULL, r, 0.0);
    CGPathAddLineToPoint(path, NULL, w - r, 0.0);
    CGPathAddArc(path, NULL, w - r, r, r, -M_PI_2, M_PI_2, false);
    CGPathAddLineToPoint(path, NULL, px + hw, h);
    CGPathAddQuadCurveToPoint(path, NULL, px + hw * 0.45, h + 1.0, px + 1.1, ptrTop - 0.9);
    CGPathAddQuadCurveToPoint(path, NULL, px, ptrTop + 0.2, px - 1.1, ptrTop - 0.9);
    CGPathAddQuadCurveToPoint(path, NULL, px - hw * 0.45, h + 1.0, px - hw, h);
    CGPathAddLineToPoint(path, NULL, r, h);
    CGPathAddArc(path, NULL, r, r, r, M_PI_2, -M_PI_2, false);
    CGPathCloseSubpath(path);
    return path;
}

static CATransform3D tf_bubble_menu_transform(CGFloat sx, CGFloat sy, CGFloat ty, CGPoint pivot) {
    CATransform3D t = CATransform3DIdentity;
    t = CATransform3DTranslate(t, pivot.x, pivot.y + ty, 0.0);
    t = CATransform3DScale(t, sx, sy, 1.0);
    t = CATransform3DTranslate(t, -pivot.x, -pivot.y, 0.0);
    return t;
}

static float tf_clamp_level(float raw) {
    if (!isfinite(raw) || raw <= 0.0f) return 0.0f;
    if (raw >= 1.0f) return 1.0f;
    return raw;
}

static float tf_speech_visual_gain(float level) {
    float c = tf_clamp_level(level);
    if (c <= 0.0f) return 0.0f;
    return powf(c, 0.72f);
}

typedef NS_ENUM(NSInteger, TFFnBubbleState) {
    TFFnBubbleStateHidden = 0,
    TFFnBubbleStateListening,
    TFFnBubbleStateTranscribing,
    TFFnBubbleStateDone,
};

static TFFnBubbleState tf_bubble_state_for_status(uint32_t status) {
    switch (status) {
        case TF_STARTING:
        case TF_RECORDING:
            return TFFnBubbleStateListening;
        case TF_TRANSCRIBING:
            return TFFnBubbleStateTranscribing;
        case TF_DONE:
            return TFFnBubbleStateDone;
        default:
            return TFFnBubbleStateHidden;
    }
}

static NSString *tf_bubble_panel_accessibility_label(TFFnBubbleState state) {
    switch (state) {
        case TFFnBubbleStateListening:    return @"TinyFlow listening";
        case TFFnBubbleStateTranscribing: return @"TinyFlow transcribing";
        case TFFnBubbleStateDone:         return @"TinyFlow done";
        default:                          return @"TinyFlow dictation status";
    }
}

static NSString *tf_bubble_announcement_text(TFFnBubbleState state) {
    switch (state) {
        case TFFnBubbleStateListening:    return @"Listening";
        case TFFnBubbleStateTranscribing: return @"Transcribing";
        case TFFnBubbleStateDone:         return @"Done";
        default:                          return @"";
    }
}

static NSString *tf_preview_single_line(NSString * _Nullable text) {
    if (text.length == 0) return @"";
    NSString *s = [text stringByReplacingOccurrencesOfString:@"\r\n" withString:@" "];
    s = [s stringByReplacingOccurrencesOfString:@"\n" withString:@" "];
    s = [s stringByReplacingOccurrencesOfString:@"\r" withString:@" "];
    s = [s stringByReplacingOccurrencesOfString:@"\t" withString:@" "];
    return s;
}

static NSString *tf_preview_tail_composed(NSString * _Nullable text, NSUInteger maxComposed) {
    if (text.length == 0 || maxComposed == 0) return @"";
    if (text.length <= maxComposed) return text;
    NSUInteger count = 0;
    NSUInteger idx = text.length;
    while (idx > 0 && count < maxComposed) {
        NSRange r = [text rangeOfComposedCharacterSequenceAtIndex:idx - 1];
        if (r.length == 0) break;
        idx = r.location;
        count++;
    }
    return [text substringFromIndex:idx];
}

static void tf_preview_segments(NSString * _Nullable committed,
                                NSString * _Nullable partial,
                                NSString * _Nullable * _Nullable outCommitted,
                                NSString * _Nullable * _Nullable outPartial,
                                BOOL * _Nullable outNeedsSpace) {
    NSString *c = tf_preview_tail_composed(tf_preview_single_line(committed), kTFPreviewTailComposedLimit);
    NSString *p = tf_preview_tail_composed(tf_preview_single_line(partial), kTFPreviewTailComposedLimit);
    BOOL needsSpace = NO;
    if (c.length > 0 && p.length > 0) {
        NSCharacterSet *ws = [NSCharacterSet whitespaceAndNewlineCharacterSet];
        unichar lastC = [c characterAtIndex:c.length - 1];
        unichar firstP = [p characterAtIndex:0];
        if (![ws characterIsMember:lastC] && ![ws characterIsMember:firstP]) {
            needsSpace = YES;
        }
    }
    if (outCommitted != NULL) *outCommitted = c;
    if (outPartial != NULL) *outPartial = p;
    if (outNeedsSpace != NULL) *outNeedsSpace = needsSpace;
}

static NSString *tf_preview_plain_text(NSString * _Nullable committed, NSString * _Nullable partial) {
    NSString *c = nil;
    NSString *p = nil;
    BOOL needsSpace = NO;
    tf_preview_segments(committed, partial, &c, &p, &needsSpace);
    if (c.length == 0) return p ?: @"";
    if (p.length == 0) return c;
    if (needsSpace) {
        return [NSString stringWithFormat:@"%@ %@", c, p];
    }
    return [c stringByAppendingString:p];
}

static NSAttributedString *tf_build_preview_attributed(NSString * _Nullable committed,
                                                       NSString * _Nullable partial,
                                                       CGFloat maxWidth,
                                                       NSFont *font,
                                                       BOOL increaseContrast,
                                                       CGFloat * _Nullable outWidth) {
    NSString *c = nil;
    NSString *p = nil;
    BOOL needsSpace = NO;
    tf_preview_segments(committed, partial, &c, &p, &needsSpace);
    if (c.length == 0 && p.length == 0) {
        if (outWidth != NULL) *outWidth = 0.0;
        return [[NSAttributedString alloc] initWithString:@""];
    }

    NSColor *primary = [NSColor colorWithCalibratedWhite:1.0 alpha:(increaseContrast ? 1.0 : 0.96)];
    NSColor *secondary = [NSColor colorWithCalibratedWhite:1.0 alpha:(increaseContrast ? 0.86 : 0.58)];
    NSDictionary<NSAttributedStringKey, id> *primaryAttrs = @{
        NSFontAttributeName: font,
        NSForegroundColorAttributeName: primary,
    };
    NSDictionary<NSAttributedStringKey, id> *secondaryAttrs = @{
        NSFontAttributeName: font,
        NSForegroundColorAttributeName: secondary,
    };

    NSMutableAttributedString *attr = [[NSMutableAttributedString alloc] init];
    if (c.length > 0) {
        [attr appendAttributedString:[[NSAttributedString alloc] initWithString:c attributes:primaryAttrs]];
    }
    if (needsSpace) {
        [attr appendAttributedString:[[NSAttributedString alloc] initWithString:@" " attributes:primaryAttrs]];
    }
    if (p.length > 0) {
        [attr appendAttributedString:[[NSAttributedString alloc] initWithString:p attributes:secondaryAttrs]];
    }
    if (attr.length == 0) {
        if (outWidth != NULL) *outWidth = 0.0;
        return [[NSAttributedString alloc] initWithString:@""];
    }

    CGFloat fullWidth = ceil([attr size].width);
    if (maxWidth <= 0.0 || fullWidth <= maxWidth) {
        if (outWidth != NULL) *outWidth = fullWidth;
        return [attr copy];
    }

    NSAttributedString *ellipsis = [[NSAttributedString alloc] initWithString:@"…" attributes:secondaryAttrs];
    CGFloat ellipsisWidth = ceil([ellipsis size].width);
    if (ellipsisWidth > maxWidth) {
        if (outWidth != NULL) *outWidth = 0.0;
        return [[NSAttributedString alloc] initWithString:@""];
    }

    NSString *base = attr.string;
    NSMutableArray<NSNumber *> *boundaries = [NSMutableArray array];
    NSUInteger idx = 0;
    while (idx < base.length) {
        [boundaries addObject:@(idx)];
        NSRange r = [base rangeOfComposedCharacterSequenceAtIndex:idx];
        if (r.length == 0) break;
        idx = NSMaxRange(r);
    }
    [boundaries addObject:@(base.length)];

    NSUInteger lo = 0;
    NSUInteger hi = boundaries.count - 1;
    NSUInteger chosen = boundaries.count - 1;
    while (lo <= hi) {
        NSUInteger mid = lo + (hi - lo) / 2;
        NSUInteger cut = boundaries[mid].unsignedIntegerValue;
        NSMutableAttributedString *candidate = [[NSMutableAttributedString alloc] initWithAttributedString:ellipsis];
        if (cut < attr.length) {
            NSAttributedString *suffix = [attr attributedSubstringFromRange:NSMakeRange(cut, attr.length - cut)];
            [candidate appendAttributedString:suffix];
        }
        CGFloat w = ceil([candidate size].width);
        if (w <= maxWidth) {
            chosen = mid;
            if (mid == 0) break;
            hi = mid - 1;
        } else {
            lo = mid + 1;
        }
    }

    NSUInteger cut = boundaries[chosen].unsignedIntegerValue;
    NSCharacterSet *ws = [NSCharacterSet whitespaceAndNewlineCharacterSet];
    while (cut < attr.length) {
        NSRange r = [base rangeOfComposedCharacterSequenceAtIndex:cut];
        if (r.length == 0 || NSMaxRange(r) > attr.length) break;
        NSString *piece = [base substringWithRange:r];
        if ([piece stringByTrimmingCharactersInSet:ws].length == 0) {
            cut = NSMaxRange(r);
        } else {
            break;
        }
    }

    NSMutableAttributedString *result = nil;
    for (;;) {
        result = [[NSMutableAttributedString alloc] initWithAttributedString:ellipsis];
        if (cut < attr.length) {
            NSAttributedString *suffix = [attr attributedSubstringFromRange:NSMakeRange(cut, attr.length - cut)];
            [result appendAttributedString:suffix];
        }
        if (ceil([result size].width) <= maxWidth || cut >= attr.length) {
            break;
        }
        NSRange r = [base rangeOfComposedCharacterSequenceAtIndex:cut];
        if (r.length == 0) break;
        cut = NSMaxRange(r);
    }
    if (outWidth != NULL) *outWidth = ceil([result size].width);
    return [result copy];
}

@interface TFFnScrimView : NSView
@property (nonatomic, strong) NSColor *fillColor;
@end

@implementation TFFnScrimView
- (BOOL)wantsUpdateLayer { return YES; }
- (void)updateLayer {
    self.layer.backgroundColor = (self.fillColor != nil) ? self.fillColor.CGColor : [NSColor clearColor].CGColor;
}
- (void)setFillColor:(NSColor *)fillColor {
    _fillColor = fillColor;
    [self setNeedsDisplay:YES];
}
@end

@interface TFFnWaveformView : NSView
@property (nonatomic, strong) NSMutableArray<CALayer *> *bars;
@property (nonatomic, assign) float displayLevel;
@property (nonatomic, assign) double phase;
@property (nonatomic, assign) BOOL increaseContrast;
@property (nonatomic, assign) BOOL reducedMotion;
@property (nonatomic, assign) BOOL listeningAccent;
- (void)resetToDots;
- (void)updateWithLevel:(float)rawLevel dt:(double)dt;
- (CGFloat)barHeightAtIndex:(NSUInteger)index;
@end

@implementation TFFnWaveformView

- (instancetype)initWithFrame:(NSRect)frame {
    self = [super initWithFrame:frame];
    if (self == nil) return nil;
    /* Layer-hosting view: AppKit leaves manually managed bar sublayers intact. */
    self.layer = [CALayer layer];
    self.wantsLayer = YES;
    self.layer.masksToBounds = NO;
    _bars = [NSMutableArray arrayWithCapacity:kTFWaveformBarCount];
    for (NSInteger i = 0; i < kTFWaveformBarCount; i++) {
        CALayer *bar = [CALayer layer];
        bar.cornerRadius = 1.3;
        bar.backgroundColor = [NSColor colorWithCalibratedWhite:0.94 alpha:0.42].CGColor;
        [self.layer addSublayer:bar];
        [_bars addObject:bar];
    }
    [self applyBarLayout];
    return self;
}

- (void)layout {
    [super layout];
    [self applyBarLayout];
}

- (void)applyBarLayout {
    static const CGFloat kBarWidth = 2.6;
    static const CGFloat kBarGap = 3.2;
    static const CGFloat kDotHeight = 2.6;
    static const CGFloat kMaxBarHeight = 20.0;
    static const float kWeights[9] = { 0.38f, 0.60f, 0.82f, 0.95f, 1.00f, 0.95f, 0.82f, 0.60f, 0.38f };

    CGFloat w = NSWidth(self.bounds);
    CGFloat h = NSHeight(self.bounds);
    CGFloat totalW = (CGFloat)kTFWaveformBarCount * kBarWidth + (CGFloat)(kTFWaveformBarCount - 1) * kBarGap;
    CGFloat startX = (w - totalW) * 0.5;
    float level = tf_clamp_level(self.displayLevel);
    float gained = tf_speech_visual_gain(level);

    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    CGFloat baseAlpha = self.increaseContrast ? 0.68 : 0.42;
    CGFloat activeAlpha = MIN(1.0, baseAlpha + (self.increaseContrast ? 0.32 : 0.54) * (CGFloat)gained);
    NSColor *barColor = self.listeningAccent
        ? [NSColor colorWithCalibratedRed:1.0 green:0.62 blue:0.58 alpha:activeAlpha]
        : [NSColor colorWithCalibratedWhite:0.95 alpha:activeAlpha];
    CGColorRef color = barColor.CGColor;
    for (NSInteger i = 0; i < kTFWaveformBarCount; i++) {
        float wave = self.reducedMotion
            ? 1.0f
            : (0.74f + 0.26f * (float)cos(self.phase * 9.5 + fabs((double)i - 4.0) * 0.95));
        float mag = gained * kWeights[i] * wave;
        if (mag > 1.0f) mag = 1.0f;
        CGFloat barH = kDotHeight + (kMaxBarHeight - kDotHeight) * (CGFloat)mag;
        CALayer *bar = self.bars[(NSUInteger)i];
        bar.bounds = CGRectMake(0.0, 0.0, kBarWidth, barH);
        bar.position = CGPointMake(startX + (CGFloat)i * (kBarWidth + kBarGap) + kBarWidth * 0.5, h * 0.5);
        bar.cornerRadius = kBarWidth * 0.5;
        bar.backgroundColor = color;
    }
    [CATransaction commit];
}

- (void)resetToDots {
    self.displayLevel = 0.0f;
    self.phase = 0.0;
    [self applyBarLayout];
}

- (void)updateWithLevel:(float)rawLevel dt:(double)dt {
    float target = tf_clamp_level(rawLevel);
    if (self.reducedMotion) {
        self.displayLevel = target;
        if (target == 0.0f) self.phase = 0.0;
    } else {
        float alpha = (target > self.displayLevel) ? 0.62f : 0.32f;
        self.displayLevel += (target - self.displayLevel) * alpha;
        if (target == 0.0f && self.displayLevel < 0.01f) {
            self.displayLevel = 0.0f;
            self.phase = 0.0;
        } else if (self.displayLevel > 0.0f && dt > 0.0) {
            self.phase += dt;
        }
    }
    [self applyBarLayout];
}

- (CGFloat)barHeightAtIndex:(NSUInteger)index {
    if (index >= self.bars.count) return 0.0;
    return self.bars[index].bounds.size.height;
}

@end

@interface TFFnBubbleGlyphView : NSView
@property (nonatomic, strong) CAShapeLayer *spinner;
@property (nonatomic, strong) NSImageView *icon;
@property (nonatomic, assign) TFFnBubbleState state;
@property (nonatomic, assign) BOOL increaseContrast;
@property (nonatomic, assign) BOOL reducedMotion;
@property (nonatomic, assign) BOOL applied;
- (void)stopAnimations;
- (void)updateForState:(TFFnBubbleState)state
         reducedMotion:(BOOL)rm
      increaseContrast:(BOOL)ic;
@end

@implementation TFFnBubbleGlyphView

- (instancetype)initWithFrame:(NSRect)frame {
    self = [super initWithFrame:frame];
    if (self == nil) return nil;
    self.wantsLayer = YES;
    _state = TFFnBubbleStateHidden;
    _spinner = [CAShapeLayer layer];
    _spinner.fillColor = [NSColor clearColor].CGColor;
    _spinner.strokeColor = [NSColor systemBlueColor].CGColor;
    _spinner.lineWidth = 2.0;
    _spinner.lineCap = kCALineCapRound;
    _spinner.strokeStart = 0.08;
    _spinner.strokeEnd = 0.78;
    _spinner.hidden = YES;
    [self.layer addSublayer:_spinner];

    _icon = [[NSImageView alloc] initWithFrame:NSZeroRect];
    _icon.translatesAutoresizingMaskIntoConstraints = NO;
    _icon.imageScaling = NSImageScaleProportionallyUpOrDown;
    _icon.hidden = YES;
    [self addSubview:_icon];
    [NSLayoutConstraint activateConstraints:@[
        [_icon.centerXAnchor constraintEqualToAnchor:self.centerXAnchor],
        [_icon.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
        [_icon.widthAnchor constraintEqualToConstant:16.0],
        [_icon.heightAnchor constraintEqualToConstant:16.0],
    ]];
    return self;
}

- (void)layout {
    [super layout];
    CGFloat w = NSWidth(self.bounds), h = NSHeight(self.bounds);
    self.spinner.frame = CGRectMake((w - 15.0) * 0.5, (h - 15.0) * 0.5, 15.0, 15.0);
    CGPathRef p = CGPathCreateWithEllipseInRect(CGRectInset(self.spinner.bounds, 1.0, 1.0), NULL);
    self.spinner.path = p;
    CGPathRelease(p);
}

- (void)stopAnimations {
    [self.spinner removeAllAnimations];
    self.spinner.transform = CATransform3DIdentity;
}

- (void)updateForState:(TFFnBubbleState)state
         reducedMotion:(BOOL)rm
      increaseContrast:(BOOL)ic {
    if (self.applied && self.state == state &&
        self.reducedMotion == rm && self.increaseContrast == ic) {
        return;
    }
    self.applied = YES;
    self.state = state;
    self.reducedMotion = rm;
    self.increaseContrast = ic;
    [self stopAnimations];

    BOOL showSpinner = (state == TFFnBubbleStateTranscribing && !rm);
    BOOL showIcon = (state == TFFnBubbleStateDone) ||
                    (state == TFFnBubbleStateTranscribing && rm);
    self.spinner.hidden = !showSpinner;
    self.icon.hidden = !showIcon;

    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    if (state == TFFnBubbleStateTranscribing) {
        self.spinner.strokeColor = [NSColor systemBlueColor].CGColor;
        self.spinner.lineWidth = ic ? 2.4 : 2.0;
        if (showIcon) {
            self.icon.image = tf_symbol(@"ellipsis.circle.fill", 16.0, NSFontWeightSemibold, @"Transcribing");
            self.icon.contentTintColor = [NSColor systemBlueColor];
        }
    } else if (state == TFFnBubbleStateDone) {
        self.icon.image = tf_symbol(@"checkmark.circle.fill", 16.0, NSFontWeightSemibold, @"Done");
        self.icon.contentTintColor = [NSColor systemGreenColor];
    } else {
        self.icon.image = nil;
    }
    [CATransaction commit];
    [self setNeedsLayout:YES];

    if (showSpinner) {
        CABasicAnimation *a = [CABasicAnimation animationWithKeyPath:@"transform.rotation.z"];
        a.fromValue = @(0.0);
        a.toValue = @(-M_PI * 2.0);
        a.duration = 0.85;
        a.repeatCount = HUGE_VALF;
        a.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionLinear];
        [self.spinner addAnimation:a forKey:@"tf.spin"];
    }
}

@end

@interface TFFnBubbleController : NSObject
@property (nonatomic, strong) TFOverlayPanel *panel;
@property (nonatomic, strong) NSView *shadowHost;
@property (nonatomic, strong) NSView *surface;
@property (nonatomic, strong) CAShapeLayer *surfaceMask;
@property (nonatomic, strong) CAShapeLayer *borderLayer;
@property (nonatomic, strong) NSVisualEffectView *blur;
@property (nonatomic, strong) TFFnScrimView *scrim;
@property (nonatomic, strong) TFFnWaveformView *waveform;
@property (nonatomic, strong) TFFnBubbleGlyphView *glyph;
@property (nonatomic, strong) NSTextField *previewLabel;
@property (nonatomic, copy) NSString *previewCommitted;
@property (nonatomic, copy) NSString *previewPartial;
@property (nonatomic, strong, nullable) NSAttributedString *previewDisplay;
@property (nonatomic, assign) CGFloat bubbleWidth;
@property (nonatomic, strong, nullable) NSTimer *levelTimer;
@property (nonatomic, strong, nullable) NSTimer *doneTimer;
@property (nonatomic, assign) TFAudioLevelProvider _Nullable levelProvider;
@property (nonatomic, weak, nullable) NSStatusBarButton *anchor;
@property (nonatomic, assign) TFFnBubblePlacement lastPlacement;
@property (nonatomic, assign) TFFnBubbleState bubbleState;
@property (nonatomic, copy) NSString *lastAnnouncement;
@property (nonatomic, assign) BOOL active;
@property (nonatomic, assign) BOOL pollingAudio;
@property (nonatomic, assign) BOOL doneCompleted;
@property (nonatomic, assign) uint64_t seq;
@property (nonatomic, strong, nullable) id axObserver;
- (void)showStatus:(uint32_t)status
            anchor:(NSStatusBarButton * _Nullable)anchor
     levelProvider:(TFAudioLevelProvider _Nullable)provider;
- (void)updatePreviewCommitted:(NSString * _Nullable)committed partial:(NSString * _Nullable)partial;
- (void)layoutBubbleContent;
- (void)clearPreviewState;
- (void)rebuildPreviewDisplay;
- (void)hidePromptly;
- (void)hideImmediately;
- (void)sampleLevelTick;
@end

@implementation TFFnBubbleController

- (instancetype)init {
    self = [super init];
    if (self == nil) return nil;

    CGFloat hostH = kTFBubbleHeight + kTFBubblePointerHeight;
    NSRect panelFrame = NSMakeRect(0.0, 0.0,
                                   kTFBubbleWidth + kTFBubbleShadowPad * 2.0,
                                   hostH + kTFBubbleShadowPad * 2.0);
    _bubbleState = TFFnBubbleStateHidden;
    _lastAnnouncement = @"";
    _bubbleWidth = kTFBubbleWidth;
    _previewCommitted = @"";
    _previewPartial = @"";
    _panel = [[TFOverlayPanel alloc] initWithContentRect:panelFrame
                                               styleMask:(NSWindowStyleMaskBorderless | NSWindowStyleMaskNonactivatingPanel)
                                                 backing:NSBackingStoreBuffered
                                                   defer:YES];
    _panel.level = NSStatusWindowLevel;
    _panel.collectionBehavior = (NSWindowCollectionBehaviorCanJoinAllSpaces |
                                 NSWindowCollectionBehaviorFullScreenAuxiliary |
                                 NSWindowCollectionBehaviorTransient |
                                 NSWindowCollectionBehaviorIgnoresCycle);
    _panel.ignoresMouseEvents = YES;
    _panel.opaque = NO;
    _panel.backgroundColor = [NSColor clearColor];
    _panel.hasShadow = NO;
    _panel.hidesOnDeactivate = NO;
    _panel.animationBehavior = NSWindowAnimationBehaviorNone;
    [_panel setAccessibilityRole:NSAccessibilityPopoverRole];
    [_panel setAccessibilityLabel:@"TinyFlow dictation status"];

    NSView *container = [[NSView alloc] initWithFrame:panelFrame];
    container.wantsLayer = YES;
    _panel.contentView = container;

    NSRect hostFrame = NSMakeRect(kTFBubbleShadowPad, kTFBubbleShadowPad, kTFBubbleWidth, hostH);
    _shadowHost = [[NSView alloc] initWithFrame:hostFrame];
    _shadowHost.wantsLayer = YES;
    _shadowHost.layer.masksToBounds = NO;
    _shadowHost.layer.shadowColor = [NSColor blackColor].CGColor;
    _shadowHost.layer.shadowOpacity = 0.24f;
    _shadowHost.layer.shadowRadius = 7.0;
    _shadowHost.layer.shadowOffset = CGSizeMake(0.0, -2.0);
    [container addSubview:_shadowHost];

    _surface = [[NSView alloc] initWithFrame:NSMakeRect(0.0, 0.0, kTFBubbleWidth, hostH)];
    _surface.wantsLayer = YES;
    _surface.layer.masksToBounds = YES;
    _surfaceMask = [CAShapeLayer layer];
    _surface.layer.mask = _surfaceMask;
    [_shadowHost addSubview:_surface];

    _blur = [[NSVisualEffectView alloc] initWithFrame:_surface.bounds];
    _blur.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    _blur.blendingMode = NSVisualEffectBlendingModeBehindWindow;
    _blur.material = NSVisualEffectMaterialHUDWindow;
    _blur.state = NSVisualEffectStateActive;
    _blur.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
    [_surface addSubview:_blur];

    _scrim = [[TFFnScrimView alloc] initWithFrame:_surface.bounds];
    _scrim.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    _scrim.wantsLayer = YES;
    [_surface addSubview:_scrim];

    _waveform = [[TFFnWaveformView alloc] initWithFrame:NSMakeRect(0.0, 0.0, kTFBubbleWidth, kTFBubbleHeight)];
    [_surface addSubview:_waveform];

    _glyph = [[TFFnBubbleGlyphView alloc] initWithFrame:NSMakeRect(0.0, 0.0, kTFBubbleWidth, kTFBubbleHeight)];
    [_surface addSubview:_glyph];

    _previewLabel = [[NSTextField alloc] initWithFrame:NSZeroRect];
    _previewLabel.editable = NO;
    _previewLabel.selectable = NO;
    _previewLabel.bezeled = NO;
    _previewLabel.drawsBackground = NO;
    _previewLabel.bordered = NO;
    _previewLabel.lineBreakMode = NSLineBreakByClipping;
    _previewLabel.maximumNumberOfLines = 1;
    _previewLabel.alignment = NSTextAlignmentNatural;
    _previewLabel.hidden = YES;
    [_previewLabel setContentCompressionResistancePriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationHorizontal];
    [_surface addSubview:_previewLabel];

    _borderLayer = [CAShapeLayer layer];
    _borderLayer.fillColor = [NSColor clearColor].CGColor;
    [_surface.layer addSublayer:_borderLayer];

    _lastPlacement = tf_compute_bubble_placement(NSMakeRect(0.0, 0.0, 1440.0, 900.0),
                                                 NSMakeRect(0.0, 0.0, 1440.0, 875.0),
                                                 NO,
                                                 NSZeroRect);
    [self layoutBubbleContent];
    [self applyBubbleShapeWithPointer:_lastPlacement.hasPointer offsetX:_lastPlacement.pointerOffsetX];

    [self applyAccessibility];
    __weak TFFnBubbleController *weakSelf = self;
    _axObserver = [[[NSWorkspace sharedWorkspace] notificationCenter]
        addObserverForName:NSWorkspaceAccessibilityDisplayOptionsDidChangeNotification
                    object:nil
                     queue:[NSOperationQueue mainQueue]
                usingBlock:^(NSNotification * _Nonnull note) {
                    (void)note;
                    [weakSelf applyAccessibility];
                }];
    return self;
}

- (void)dealloc {
    [self stopLevelTimer];
    [self invalidateDoneTimer];
    if (_axObserver != nil) [[[NSWorkspace sharedWorkspace] notificationCenter] removeObserver:_axObserver];
}

- (void)applyBubbleShapeWithPointer:(BOOL)hasPointer offsetX:(CGFloat)offsetX {
    CGPathRef shapePath = tf_bubble_path(self.bubbleWidth, kTFBubbleHeight, hasPointer, offsetX);
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    self.shadowHost.layer.shadowPath = shapePath;
    self.surfaceMask.path = shapePath;
    self.borderLayer.path = shapePath;
    [CATransaction commit];
    CGPathRelease(shapePath);
}

- (void)layoutBubbleContent {
    CGFloat w = self.bubbleWidth > 0.0 ? self.bubbleWidth : kTFBubbleWidth;
    CGFloat hostH = kTFBubbleHeight + kTFBubblePointerHeight;
    self.shadowHost.frame = NSMakeRect(kTFBubbleShadowPad, kTFBubbleShadowPad, w, hostH);
    self.surface.frame = NSMakeRect(0.0, 0.0, w, hostH);
    self.blur.frame = self.surface.bounds;
    self.scrim.frame = self.surface.bounds;

    BOOL showPreview = (self.bubbleState == TFFnBubbleStateListening &&
                        self.previewDisplay != nil &&
                        self.previewDisplay.length > 0);
    if (showPreview) {
        self.waveform.frame = NSMakeRect(0.0, 0.0, kTFBubbleWaveformWidth, kTFBubbleHeight);
        NSSize textSize = self.previewDisplay.size;
        CGFloat textW = MIN(ceil(textSize.width), MAX(0.0, w - kTFBubbleWaveformWidth - kTFBubbleTextGap - kTFBubbleTextRightPad));
        CGFloat textH = ceil(textSize.height);
        CGFloat textX = kTFBubbleWaveformWidth + kTFBubbleTextGap;
        self.previewLabel.frame = NSMakeRect(textX, floor((kTFBubbleHeight - textH) * 0.5), textW, textH);
        self.previewLabel.hidden = NO;
    } else {
        self.waveform.frame = NSMakeRect(0.0, 0.0, w, kTFBubbleHeight);
        self.previewLabel.frame = NSZeroRect;
        self.previewLabel.hidden = YES;
    }
    self.glyph.frame = NSMakeRect(0.0, 0.0, w, kTFBubbleHeight);
    [self.waveform applyBarLayout];
}

- (void)clearPreviewState {
    self.previewCommitted = @"";
    self.previewPartial = @"";
    self.previewDisplay = nil;
    self.bubbleWidth = kTFBubbleWidth;
    self.previewLabel.attributedStringValue = [[NSAttributedString alloc] initWithString:@""];
    self.previewLabel.hidden = YES;
    [self layoutBubbleContent];
    [self applyBubbleShapeWithPointer:self.lastPlacement.hasPointer offsetX:self.lastPlacement.pointerOffsetX];
}

- (void)rebuildPreviewDisplay {
    BOOL ic = [NSWorkspace sharedWorkspace].accessibilityDisplayShouldIncreaseContrast;
    NSFont *font = [NSFont systemFontOfSize:12.0 weight:NSFontWeightMedium];
    CGFloat maxTextW = kTFBubbleMaxWidth - kTFBubbleWaveformWidth - kTFBubbleTextGap - kTFBubbleTextRightPad;
    CGFloat textW = 0.0;
    NSAttributedString *attr = tf_build_preview_attributed(self.previewCommitted, self.previewPartial,
                                                           maxTextW, font, ic, &textW);
    self.previewDisplay = attr;
    if (attr.length == 0) {
        self.bubbleWidth = kTFBubbleWidth;
        self.previewLabel.attributedStringValue = [[NSAttributedString alloc] initWithString:@""];
    } else {
        CGFloat w = kTFBubbleWaveformWidth + kTFBubbleTextGap + ceil(textW) + kTFBubbleTextRightPad;
        if (w < kTFBubbleWidth) w = kTFBubbleWidth;
        if (w > kTFBubbleMaxWidth) w = kTFBubbleMaxWidth;
        self.bubbleWidth = ceil(w);
        self.previewLabel.attributedStringValue = attr;
    }
    [self layoutBubbleContent];
    [self applyBubbleShapeWithPointer:self.lastPlacement.hasPointer offsetX:self.lastPlacement.pointerOffsetX];
    [self positionForAnchor:self.anchor];
    [self applyAccessibility];
}

- (void)updatePreviewCommitted:(NSString * _Nullable)committed partial:(NSString * _Nullable)partial {
    NSString *c = committed ?: @"";
    NSString *p = partial ?: @"";
    if ([self.previewCommitted isEqualToString:c] && [self.previewPartial isEqualToString:p]) {
        return;
    }
    self.previewCommitted = c;
    self.previewPartial = p;
    if (!self.active || self.bubbleState != TFFnBubbleStateListening) {
        self.previewDisplay = nil;
        [self layoutBubbleContent];
        [self applyAccessibility];
        return;
    }
    [self rebuildPreviewDisplay];
}

- (void)applyAccessibility {
    NSWorkspace *ws = [NSWorkspace sharedWorkspace];
    BOOL rt = ws.accessibilityDisplayShouldReduceTransparency;
    BOOL ic = ws.accessibilityDisplayShouldIncreaseContrast;
    BOOL rm = ws.accessibilityDisplayShouldReduceMotion;

    self.blur.hidden = rt;
    self.scrim.fillColor = rt
        ? [NSColor colorWithCalibratedWhite:0.10 alpha:1.0]
        : [NSColor colorWithCalibratedWhite:0.05 alpha:(ic ? 0.48 : 0.30)];
    self.borderLayer.lineWidth = ic ? 1.5 : 1.0;
    NSColor *accent = nil;
    switch (self.bubbleState) {
        case TFFnBubbleStateListening:    accent = [NSColor systemRedColor]; break;
        case TFFnBubbleStateTranscribing: accent = [NSColor systemBlueColor]; break;
        case TFFnBubbleStateDone:         accent = [NSColor systemGreenColor]; break;
        default:                          accent = nil; break;
    }
    self.borderLayer.strokeColor = (accent != nil)
        ? [accent colorWithAlphaComponent:(ic ? 0.85 : 0.42)].CGColor
        : [NSColor colorWithCalibratedWhite:1.0 alpha:(ic ? 0.48 : 0.16)].CGColor;
    self.waveform.increaseContrast = ic;
    self.waveform.reducedMotion = rm;
    self.waveform.listeningAccent = (self.bubbleState == TFFnBubbleStateListening);
    [self.waveform applyBarLayout];
    [self.glyph updateForState:self.bubbleState reducedMotion:rm increaseContrast:ic];
    if (self.bubbleState == TFFnBubbleStateListening &&
        (self.previewCommitted.length > 0 || self.previewPartial.length > 0)) {
        CGFloat textW = 0.0;
        NSAttributedString *attr = tf_build_preview_attributed(
            self.previewCommitted,
            self.previewPartial,
            kTFBubbleMaxWidth - kTFBubbleWaveformWidth - kTFBubbleTextGap - kTFBubbleTextRightPad,
            [NSFont systemFontOfSize:12.0 weight:NSFontWeightMedium],
            ic,
            &textW
        );
        self.previewDisplay = attr;
        self.previewLabel.attributedStringValue = attr;
    }
    [self.panel setAccessibilityLabel:tf_bubble_panel_accessibility_label(self.bubbleState)];
    NSString *description = @"";
    if (self.bubbleState == TFFnBubbleStateListening) {
        NSString *plain = tf_preview_plain_text(self.previewCommitted, self.previewPartial);
        if (plain.length > 0) {
            description = [NSString stringWithFormat:@"Live transcript: %@", plain];
        }
    }
    [self.panel setAccessibilityHelp:description];
}

- (void)positionForAnchor:(NSStatusBarButton * _Nullable)anchor {
    BOOL hasAnchorRect = NO;
    NSRect anchorRect = NSZeroRect;
    NSScreen *screen = nil;

    if (anchor != nil && anchor.window != nil &&
        anchor.window.isVisible && anchor.window.alphaValue > 0.01 &&
        !anchor.isHiddenOrHasHiddenAncestor) {
        NSRect br = [anchor.window convertRectToScreen:[anchor convertRect:anchor.bounds toView:nil]];
        if (NSWidth(br) > 0.0 && NSHeight(br) > 0.0) {
            hasAnchorRect = YES;
            anchorRect = br;
            screen = anchor.window.screen;
        }
    }

    if (screen == nil) {
        NSPoint mouse = [NSEvent mouseLocation];
        for (NSScreen *s in [NSScreen screens]) {
            if (NSPointInRect(mouse, s.frame)) {
                screen = s;
                break;
            }
        }
    }
    if (screen == nil) {
        screen = [NSScreen mainScreen] ?: [NSScreen screens].firstObject;
    }

    if (screen == nil) {
        TFFnBubblePlacement p = tf_compute_bubble_placement_for_width(NSMakeRect(0.0, 0.0, 1440.0, 900.0),
                                                                      NSMakeRect(0.0, 0.0, 1440.0, 875.0),
                                                                      NO,
                                                                      NSZeroRect,
                                                                      self.bubbleWidth);
        self.lastPlacement = p;
        [self applyBubbleShapeWithPointer:NO offsetX:0.0];
        [self.panel setFrame:p.panelFrame display:NO];
        return;
    }

    TFFnBubblePlacement p = tf_compute_bubble_placement_for_width(screen.frame,
                                                                  screen.visibleFrame,
                                                                  hasAnchorRect,
                                                                  anchorRect,
                                                                  self.bubbleWidth);
    self.lastPlacement = p;
    [self applyBubbleShapeWithPointer:p.hasPointer offsetX:p.pointerOffsetX];
    [self.panel setFrame:p.panelFrame display:YES];
}

- (void)stopLevelTimer {
    if (self.levelTimer != nil) {
        [self.levelTimer invalidate];
        self.levelTimer = nil;
    }
}

- (void)startLevelTimerIfNeeded {
    if (!self.active || !self.pollingAudio || self.levelTimer != nil) {
        return;
    }
    __weak TFFnBubbleController *weakSelf = self;
    NSTimer *timer = [NSTimer timerWithTimeInterval:kTFBubbleTickInterval
                                            repeats:YES
                                              block:^(NSTimer * _Nonnull t) {
        (void)t;
        [weakSelf sampleLevelTick];
    }];
    [[NSRunLoop mainRunLoop] addTimer:timer forMode:NSRunLoopCommonModes];
    self.levelTimer = timer;
}

- (void)sampleLevelTick {
    if (!self.active || !self.pollingAudio) {
        [self.waveform resetToDots];
        return;
    }
    float level = (self.levelProvider != NULL) ? tf_clamp_level(self.levelProvider()) : 0.0f;
    [self.waveform updateWithLevel:level dt:kTFBubbleTickInterval];
}

- (void)invalidateDoneTimer {
    if (self.doneTimer != nil) {
        [self.doneTimer invalidate];
        self.doneTimer = nil;
    }
}

- (void)scheduleDoneHide {
    [self invalidateDoneTimer];
    __weak TFFnBubbleController *weakSelf = self;
    NSTimer *timer = [NSTimer timerWithTimeInterval:kTFBubbleDoneDwell
                                            repeats:NO
                                              block:^(NSTimer * _Nonnull t) {
        (void)t;
        TFFnBubbleController *s = weakSelf;
        if (s == nil) return;
        if (!s.active || s.bubbleState != TFFnBubbleStateDone) return;
        s.doneTimer = nil;
        s.doneCompleted = YES;
        [s hidePromptly];
    }];
    [[NSRunLoop mainRunLoop] addTimer:timer forMode:NSRunLoopCommonModes];
    self.doneTimer = timer;
}

- (void)announceStateIfNeeded:(TFFnBubbleState)state {
    NSString *msg = tf_bubble_announcement_text(state);
    if (msg.length == 0) return;
    if ([self.lastAnnouncement isEqualToString:msg]) return;
    self.lastAnnouncement = msg;
    NSAccessibilityPostNotificationWithUserInfo(NSApp, NSAccessibilityAnnouncementRequestedNotification, @{
        NSAccessibilityAnnouncementKey: msg,
        NSAccessibilityPriorityKey: @(NSAccessibilityPriorityHigh),
    });
}

- (void)showStatus:(uint32_t)status
            anchor:(NSStatusBarButton * _Nullable)anchor
     levelProvider:(TFAudioLevelProvider _Nullable)provider {
    TFFnBubbleState newState = tf_bubble_state_for_status(status);
    if (newState == TFFnBubbleStateHidden) {
        [self hidePromptly];
        return;
    }
    if (status == TF_DONE && self.doneCompleted) {
        return;
    }
    if (status != TF_DONE) {
        self.doneCompleted = NO;
    }

    BOOL listening = (newState == TFFnBubbleStateListening);
    BOOL sameVisibleState = (self.active && self.panel.isVisible && self.bubbleState == newState);
    if (!sameVisibleState || !listening) {
        [self clearPreviewState];
    }
    if (sameVisibleState) {
        if (anchor != nil) self.anchor = anchor;
        self.pollingAudio = listening && (status == TF_RECORDING);
        self.levelProvider = listening ? provider : NULL;
        if (listening && self.pollingAudio) {
            [self startLevelTimerIfNeeded];
        } else if (listening) {
            [self stopLevelTimer];
            [self.waveform resetToDots];
        } else {
            [self stopLevelTimer];
        }
        [self applyAccessibility];
        [self positionForAnchor:(anchor != nil) ? anchor : self.anchor];
        BOOL rm = [NSWorkspace sharedWorkspace].accessibilityDisplayShouldReduceMotion;
        if (rm && (self.panel.alphaValue < 1.0 ||
                   !CATransform3DIsIdentity(self.shadowHost.layer.transform))) {
            [self.shadowHost.layer removeAnimationForKey:@"tf.bubble.scale"];
            self.shadowHost.layer.transform = CATransform3DIdentity;
            self.panel.alphaValue = 1.0;
        }
        return;
    }

    uint64_t seq = ++self.seq;
    [self invalidateDoneTimer];
    BOOL wasActive = self.active;
    self.active = YES;
    self.bubbleState = newState;
    self.pollingAudio = listening && (status == TF_RECORDING);
    self.levelProvider = listening ? provider : NULL;
    if (anchor != nil) self.anchor = anchor;

    self.waveform.hidden = !listening;
    if (listening) {
        [self.waveform resetToDots];
        if (self.pollingAudio) {
            [self startLevelTimerIfNeeded];
        } else {
            [self stopLevelTimer];
        }
    } else {
        [self stopLevelTimer];
        [self.waveform resetToDots];
    }

    [self layoutBubbleContent];
    [self applyAccessibility];
    [self positionForAnchor:(anchor != nil) ? anchor : self.anchor];

    BOOL rm = [NSWorkspace sharedWorkspace].accessibilityDisplayShouldReduceMotion;
    CGPoint pivot = self.lastPlacement.pivot;
    BOOL wasHiding = (!wasActive && self.panel.isVisible);
    if (!wasActive || !self.panel.isVisible) {
        CATransform3D startTransform = tf_bubble_menu_transform(0.66, 0.45, kTFBubbleMotionSlide, pivot);
        CGFloat startAlpha = 0.0;
        if (wasHiding) {
            CALayer *pres = self.shadowHost.layer.presentationLayer;
            startTransform = (pres != nil) ? pres.transform : self.shadowHost.layer.transform;
            startAlpha = self.panel.alphaValue;
        }
        [self.shadowHost.layer removeAnimationForKey:@"tf.bubble.scale"];
        [self.shadowHost.layer removeAnimationForKey:@"tf.bubble.opacity"];
        if (rm) {
            self.shadowHost.layer.transform = CATransform3DIdentity;
            self.panel.alphaValue = 1.0;
            [self.panel orderFrontRegardless];
        } else {
            self.shadowHost.layer.transform = startTransform;
            self.panel.alphaValue = startAlpha;
            [self.panel orderFrontRegardless];

            CABasicAnimation *scaleAnim = [CABasicAnimation animationWithKeyPath:@"transform"];
            scaleAnim.fromValue = [NSValue valueWithCATransform3D:startTransform];
            scaleAnim.toValue = [NSValue valueWithCATransform3D:CATransform3DIdentity];
            scaleAnim.duration = kTFBubbleShowDuration;
            scaleAnim.timingFunction = [CAMediaTimingFunction functionWithControlPoints:0.22f :1.0f :0.36f :1.0f];
            self.shadowHost.layer.transform = CATransform3DIdentity;
            [self.shadowHost.layer addAnimation:scaleAnim forKey:@"tf.bubble.scale"];

            [NSAnimationContext runAnimationGroup:^(NSAnimationContext * _Nonnull ctx) {
                ctx.duration = kTFBubbleShowDuration;
                ctx.timingFunction = [CAMediaTimingFunction functionWithControlPoints:0.22f :1.0f :0.36f :1.0f];
                ctx.allowsImplicitAnimation = YES;
                self.panel.animator.alphaValue = 1.0;
            } completionHandler:nil];
        }
        [self announceStateIfNeeded:newState];
    } else {
        if (self.panel.alphaValue < 1.0 || !CATransform3DIsIdentity(self.shadowHost.layer.transform)) {
            if (seq == self.seq) {
                [self.shadowHost.layer removeAnimationForKey:@"tf.bubble.scale"];
                self.shadowHost.layer.transform = CATransform3DIdentity;
                self.panel.alphaValue = 1.0;
            }
        }
        [self announceStateIfNeeded:newState];
    }

    if (newState == TFFnBubbleStateDone) {
        [self scheduleDoneHide];
    }
}

- (void)hideImmediately {
    self.seq++;
    self.active = NO;
    self.pollingAudio = NO;
    self.levelProvider = NULL;
    self.bubbleState = TFFnBubbleStateHidden;
    self.lastAnnouncement = @"";
    self.doneCompleted = NO;
    [self stopLevelTimer];
    [self invalidateDoneTimer];
    [self clearPreviewState];
    [self.shadowHost.layer removeAnimationForKey:@"tf.bubble.scale"];
    self.shadowHost.layer.transform = CATransform3DIdentity;
    [self.waveform resetToDots];
    [self applyAccessibility];
    if (self.panel.isVisible) {
        [self.panel orderOut:nil];
    }
    self.panel.alphaValue = 1.0;
}

- (void)hidePromptly {
    if (!self.active && !self.panel.isVisible) {
        [self stopLevelTimer];
        [self invalidateDoneTimer];
        if (self.previewCommitted.length > 0 || self.previewPartial.length > 0 ||
            self.previewDisplay.length > 0) {
            [self clearPreviewState];
        }
        return;
    }
    uint64_t seq = ++self.seq;
    self.active = NO;
    self.pollingAudio = NO;
    self.levelProvider = NULL;
    self.bubbleState = TFFnBubbleStateHidden;
    self.lastAnnouncement = @"";
    [self stopLevelTimer];
    [self invalidateDoneTimer];
    [self clearPreviewState];
    [self applyAccessibility];

    if (!self.panel.isVisible || [NSWorkspace sharedWorkspace].accessibilityDisplayShouldReduceMotion) {
        [self.shadowHost.layer removeAnimationForKey:@"tf.bubble.scale"];
        self.shadowHost.layer.transform = CATransform3DIdentity;
        [self.waveform resetToDots];
        if (self.panel.isVisible) {
            [self.panel orderOut:nil];
        }
        self.panel.alphaValue = 1.0;
        return;
    }

    CALayer *pres = self.shadowHost.layer.presentationLayer;
    CATransform3D fromTransform = (pres != nil) ? pres.transform : self.shadowHost.layer.transform;
    CATransform3D endTransform = tf_bubble_menu_transform(0.72, 0.42, kTFBubbleMotionSlide + 1.0, self.lastPlacement.pivot);
    CABasicAnimation *scaleAnim = [CABasicAnimation animationWithKeyPath:@"transform"];
    scaleAnim.fromValue = [NSValue valueWithCATransform3D:fromTransform];
    scaleAnim.toValue = [NSValue valueWithCATransform3D:endTransform];
    scaleAnim.duration = kTFBubbleHideDuration;
    scaleAnim.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseIn];
    self.shadowHost.layer.transform = endTransform;
    [self.shadowHost.layer addAnimation:scaleAnim forKey:@"tf.bubble.scale"];

    [NSAnimationContext runAnimationGroup:^(NSAnimationContext * _Nonnull ctx) {
        ctx.duration = kTFBubbleHideDuration;
        ctx.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseIn];
        ctx.allowsImplicitAnimation = YES;
        self.panel.animator.alphaValue = 0.0;
    } completionHandler:^{
        if (seq == self.seq) {
            [self.shadowHost.layer removeAnimationForKey:@"tf.bubble.scale"];
            self.shadowHost.layer.transform = CATransform3DIdentity;
            [self.waveform resetToDots];
            [self.panel orderOut:nil];
            self.panel.alphaValue = 1.0;
        }
    }];
}

@end

#pragma mark - Shared Window Controller Base

@interface TFManagedWindowController : NSWindowController <NSWindowDelegate, NSMenuDelegate>
@property (nonatomic, strong) NSPopUpButton *languagePopup;
@property (nonatomic, strong) NSButton *languageDownloadButton;
@property (nonatomic, strong) NSTextField *languageStatusLabel;
@property (nonatomic, strong) NSProgressIndicator *languageProgressIndicator;
- (void)refreshLanguageControls:(BOOL)reloadMenu;
@property (nonatomic, strong) NSPopUpButton *microphonePopup;
@property (nonatomic, strong) NSButton *toggleButton;
@property (nonatomic, strong) NSArray<id> *observers;
@end

@implementation TFManagedWindowController

- (void)installSharedObservers {
    NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
    __weak TFManagedWindowController *weakSelf = self;
    id active = [nc addObserverForName:NSApplicationDidBecomeActiveNotification object:nil queue:[NSOperationQueue mainQueue]
                            usingBlock:^(NSNotification * _Nonnull n) {
                                (void)n;
                                TFManagedWindowController *s = weakSelf;
                                if (s == nil) return;
                                if (s.isWindowLoaded && s.window.isVisible) tf_input_preferences_changed();
                                [s handleAppDidBecomeActive];
                                [s refreshPermissions];
                            }];
    id conn = [nc addObserverForName:AVCaptureDeviceWasConnectedNotification object:nil queue:[NSOperationQueue mainQueue]
                          usingBlock:^(NSNotification * _Nonnull n) { (void)n; [weakSelf refreshMicrophones]; }];
    id disc = [nc addObserverForName:AVCaptureDeviceWasDisconnectedNotification object:nil queue:[NSOperationQueue mainQueue]
                          usingBlock:^(NSNotification * _Nonnull n) { (void)n; [weakSelf refreshMicrophones]; }];
    self.observers = @[active, conn, disc];
}

- (void)dealloc {
    NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
    for (id obs in self.observers) [nc removeObserver:obs];
}

- (NSView *)makeLanguagePicker {
    self.languagePopup = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
    self.languagePopup.translatesAutoresizingMaskIntoConstraints = NO;
    self.languagePopup.target = self;
    self.languagePopup.action = @selector(languageChanged:);
    self.languagePopup.cell.lineBreakMode = NSLineBreakByTruncatingTail;
    [self.languagePopup setAccessibilityLabel:@"Recognition language"];
    [self.languagePopup.widthAnchor constraintLessThanOrEqualToConstant:270.0].active = YES;

    self.languageDownloadButton = [NSButton buttonWithTitle:@"Download" target:self action:@selector(downloadLanguage:)];
    [self.languageDownloadButton setAccessibilityLabel:@"Download language model"];
    self.languageStatusLabel = tf_caption(@"");
    self.languageStatusLabel.maximumNumberOfLines = 2;
    self.languageProgressIndicator = [[NSProgressIndicator alloc] initWithFrame:NSZeroRect];
    self.languageProgressIndicator.controlSize = NSControlSizeSmall;
    self.languageProgressIndicator.minValue = 0.0;
    self.languageProgressIndicator.maxValue = 1.0;
    self.languageProgressIndicator.displayedWhenStopped = YES;
    [self.languageProgressIndicator setAccessibilityLabel:@"Language model download progress"];
    [self.languageProgressIndicator.widthAnchor constraintEqualToConstant:180.0].active = YES;

    NSStackView *row = tf_hstack(@[self.languagePopup, self.languageDownloadButton], 8.0);
    NSStackView *picker = tf_vstack(@[row, self.languageStatusLabel, self.languageProgressIndicator], 4.0);
    [self.languageStatusLabel.widthAnchor constraintEqualToAnchor:picker.widthAnchor].active = YES;
    return picker;
}

- (void)refreshLanguageControls:(BOOL)reloadMenu {
    NSString *active = tf_setting_language();
    NSString *selected = gLanguageCandidate ?: active;
    if (reloadMenu) tf_fill_languages(self.languagePopup, selected);

    NSDictionary<NSString *, id> *entry = tf_language_entry(selected);
    BOOL needsDownload = entry != nil && tf_model_url_for_language(selected) == nil;
    self.languagePopup.enabled = !gLanguageDownloading;
    self.languageDownloadButton.hidden = !needsDownload || gLanguageDownloading;
    self.languageDownloadButton.title = gLanguageError == nil ? @"Download" : @"Retry Download";

    NSProgressIndicator *indicator = self.languageProgressIndicator;
    indicator.hidden = !gLanguageDownloading;
    if (gLanguageDownloading) {
        indicator.indeterminate = gLanguageProgress < 0;
        if (indicator.indeterminate) [indicator startAnimation:nil];
        else indicator.doubleValue = gLanguageProgress;
    } else {
        [indicator stopAnimation:nil];
    }

    NSString *selectedName = tf_language_display_name(entry, selected);
    NSString *activeName = tf_language_display_name(tf_language_entry(active), active);
    NSString *detail = @"";
    if (gLanguageDownloading) {
        detail = gLanguageProgress < 0
            ? [NSString stringWithFormat:@"Preparing %@…", selectedName]
            : [NSString stringWithFormat:@"Downloading %@ (%.0f%%)…", selectedName, gLanguageProgress * 100.0];
    } else if (needsDownload) {
        NSString *size = [NSByteCountFormatter stringFromByteCount:[entry[@"bytes"] longLongValue]
                                                      countStyle:NSByteCountFormatterCountStyleFile];
        detail = gLanguageError == nil
            ? [NSString stringWithFormat:@"%@ · Download size: %@.", selectedName, size]
            : [NSString stringWithFormat:@"Download failed for %@. Retry (%@).", selectedName, size];
    } else if (tf_model_url_for_language(selected) != nil) {
        detail = [NSString stringWithFormat:@"Using %@.", selectedName];
    } else if (![active isEqualToString:selected]) {
        detail = tf_model_url_for_language(active) != nil
            ? [NSString stringWithFormat:@"Using %@.", activeName]
            : [NSString stringWithFormat:@"%@ needs a model.", activeName];
    }
    self.languageStatusLabel.stringValue = detail;
    self.languageStatusLabel.toolTip = gLanguageError.localizedDescription;
    self.languageStatusLabel.textColor = gLanguageError == nil ? NSColor.secondaryLabelColor : NSColor.systemOrangeColor;
}

- (NSPopUpButton *)makeMicrophonePopup {
    NSPopUpButton *p = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
    p.translatesAutoresizingMaskIntoConstraints = NO;
    p.target = self;
    p.action = @selector(microphoneChanged:);
    p.menu.delegate = self;
    [p setAccessibilityLabel:@"Input microphone"];
    return p;
}

- (void)refreshMicrophones { tf_fill_microphones(self.microphonePopup, tf_setting_microphone_uid()); }
- (void)handleAppDidBecomeActive {}
- (void)refreshPermissions {}
- (void)refreshLiveStatus {}
- (void)refreshAll {
    [self refreshLanguageControls:YES];
    [self refreshMicrophones];
    [self refreshPermissions];
    [self refreshLiveStatus];
}

- (void)languageChanged:(NSPopUpButton *)sender {
    NSString *code = tf_popup_value(sender);
    if (gLanguageDownloading || tf_language_entry(code) == nil) return;
    gLanguageError = nil;
    if (tf_model_url_for_language(code) != nil) {
        gLanguageCandidate = nil;
        tf_set_pref_language(code);
    } else {
        gLanguageCandidate = code;
        tf_sync_language_controls(YES);
    }
}

- (void)downloadLanguage:(id)sender {
    (void)sender;
    NSString *code = gLanguageCandidate ?: tf_setting_language();
    if (gLanguageDownloading || tf_language_entry(code) == nil) return;
    gLanguageError = nil;
    gLanguageCandidate = code;
    gLanguageDownloading = YES;
    gLanguageProgress = -1;
    tf_sync_language_controls(NO);
    tf_model_install_language(code, ^(double progress) {
        gLanguageProgress = progress;
        tf_sync_language_controls(NO);
    }, ^(NSError *error) {
        gLanguageDownloading = NO;
        gLanguageError = error;
        if (error == nil && tf_model_url_for_language(code) == nil) {
            gLanguageError = [NSError errorWithDomain:@"TinyFlow.Language" code:1
                                             userInfo:@{NSLocalizedDescriptionKey: @"TinyFlow could not find the installed model."}];
        }
        if (gLanguageError != nil) {
            tf_sync_language_controls(YES);
            return;
        }
        gLanguageCandidate = nil;
        tf_set_pref_language(code);
    });
}
- (void)microphoneChanged:(NSPopUpButton *)sender { tf_set_pref_mic(tf_popup_value(sender)); }
- (void)toggleDictation:(id)sender { (void)sender; tf_request_dictation_toggle(); }
- (void)openMicSettings:(id)sender { (void)sender; tf_open_mic_privacy(); }
- (void)requestMicAccess:(id)sender {
    (void)sender;
    AVAuthorizationStatus status = [AVCaptureDevice authorizationStatusForMediaType:AVMediaTypeAudio];
    if (status == AVAuthorizationStatusNotDetermined) {
        [AVCaptureDevice requestAccessForMediaType:AVMediaTypeAudio completionHandler:^(BOOL granted) {
            (void)granted;
            dispatch_async(dispatch_get_main_queue(), ^{
                tf_sync_permissions();
            });
        }];
    } else if (tf_mic_denied(status)) {
        tf_open_mic_privacy();
    } else {
        [self refreshPermissions];
    }
}
- (void)revealAppInFinder:(id)sender { (void)sender; tf_reveal_running_app_in_finder(); }
- (void)relaunchApp:(id)sender { (void)sender; tf_relaunch_app(); }
- (void)requestAccessibility:(id)sender { (void)sender; tf_prompt_accessibility(); [self refreshPermissions]; }
- (void)requestFnAccess:(id)sender { (void)sender; tf_request_fn_access(); [self refreshPermissions]; }
- (void)menuNeedsUpdate:(NSMenu *)menu { if (menu == self.microphonePopup.menu) [self refreshMicrophones]; }
- (void)windowDidBecomeKey:(NSNotification *)n { (void)n; [self refreshMicrophones]; [self refreshPermissions]; }

@end

#pragma mark - Settings Supporting Views

@interface TFSettingsGroupBox : NSView
@end

@implementation TFSettingsGroupBox

- (instancetype)initWithFrame:(NSRect)frame {
    self = [super initWithFrame:frame];
    if (self == nil) return nil;
    self.translatesAutoresizingMaskIntoConstraints = NO;
    self.wantsLayer = YES;
    self.layer.cornerRadius = 10.0;
    self.layer.cornerCurve = kCACornerCurveContinuous;
    self.layer.borderWidth = 1.0;
    return self;
}

- (BOOL)wantsUpdateLayer { return YES; }

- (void)updateLayer {
    NSAppearance *appearance = self.effectiveAppearance;
    [appearance performAsCurrentDrawingAppearance:^{
        BOOL isDark = ([appearance bestMatchFromAppearancesWithNames:@[NSAppearanceNameAqua, NSAppearanceNameDarkAqua]] == NSAppearanceNameDarkAqua);
        BOOL highContrast = [NSWorkspace sharedWorkspace].accessibilityDisplayShouldIncreaseContrast;
        if (isDark) {
            self.layer.backgroundColor = [NSColor colorWithCalibratedWhite:1.0 alpha:(highContrast ? 0.08 : 0.048)].CGColor;
            self.layer.borderColor = [NSColor colorWithCalibratedWhite:1.0 alpha:(highContrast ? 0.28 : 0.095)].CGColor;
        } else {
            self.layer.backgroundColor = [NSColor colorWithCalibratedWhite:1.0 alpha:(highContrast ? 0.92 : 0.58)].CGColor;
            self.layer.borderColor = [NSColor colorWithCalibratedWhite:0.0 alpha:(highContrast ? 0.24 : 0.075)].CGColor;
        }
    }];
}

- (void)viewDidChangeEffectiveAppearance {
    [super viewDidChangeEffectiveAppearance];
    [self setNeedsDisplay:YES];
}

@end

@interface TFSettingsDivider : NSView
@end

@implementation TFSettingsDivider

- (instancetype)initWithFrame:(NSRect)frame {
    self = [super initWithFrame:frame];
    if (self == nil) return nil;
    self.translatesAutoresizingMaskIntoConstraints = NO;
    self.wantsLayer = YES;
    [self.heightAnchor constraintEqualToConstant:1.0].active = YES;
    return self;
}

- (BOOL)wantsUpdateLayer { return YES; }

- (void)updateLayer {
    NSAppearance *appearance = self.effectiveAppearance;
    [appearance performAsCurrentDrawingAppearance:^{
        BOOL isDark = ([appearance bestMatchFromAppearancesWithNames:@[NSAppearanceNameAqua, NSAppearanceNameDarkAqua]] == NSAppearanceNameDarkAqua);
        BOOL highContrast = [NSWorkspace sharedWorkspace].accessibilityDisplayShouldIncreaseContrast;
        self.layer.backgroundColor = isDark
            ? [NSColor colorWithCalibratedWhite:1.0 alpha:(highContrast ? 0.22 : 0.08)].CGColor
            : [NSColor colorWithCalibratedWhite:0.0 alpha:(highContrast ? 0.18 : 0.065)].CGColor;
    }];
}

- (void)viewDidChangeEffectiveAppearance {
    [super viewDidChangeEffectiveAppearance];
    [self setNeedsDisplay:YES];
}

@end

@interface TFKeycapView : NSView
@property (nonatomic, strong) NSTextField *textLabel;
@end

@implementation TFKeycapView

- (instancetype)initWithTitle:(NSString *)title {
    self = [super initWithFrame:NSZeroRect];
    if (self == nil) return nil;
    self.translatesAutoresizingMaskIntoConstraints = NO;
    self.wantsLayer = YES;
    self.layer.cornerRadius = 5.0;
    self.layer.cornerCurve = kCACornerCurveContinuous;
    self.layer.borderWidth = 1.0;

    _textLabel = tf_label(title, [NSFont systemFontOfSize:11.0 weight:NSFontWeightMedium], [NSColor labelColor]);
    _textLabel.alignment = NSTextAlignmentCenter;
    [_textLabel setContentCompressionResistancePriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationHorizontal];
    [_textLabel setContentHuggingPriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationHorizontal];
    [self addSubview:_textLabel];

    CGFloat padX = (title.length <= 1) ? 5.5 : 7.0;
    [NSLayoutConstraint activateConstraints:@[
        [_textLabel.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:padX],
        [_textLabel.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-padX],
        [_textLabel.topAnchor constraintEqualToAnchor:self.topAnchor constant:2.5],
        [_textLabel.bottomAnchor constraintEqualToAnchor:self.bottomAnchor constant:-2.5],
        [self.widthAnchor constraintGreaterThanOrEqualToConstant:22.0],
        [self.heightAnchor constraintEqualToConstant:21.0],
    ]];
    return self;
}

- (BOOL)wantsUpdateLayer { return YES; }

- (void)updateLayer {
    NSAppearance *appearance = self.effectiveAppearance;
    [appearance performAsCurrentDrawingAppearance:^{
        BOOL isDark = ([appearance bestMatchFromAppearancesWithNames:@[NSAppearanceNameAqua, NSAppearanceNameDarkAqua]] == NSAppearanceNameDarkAqua);
        BOOL highContrast = [NSWorkspace sharedWorkspace].accessibilityDisplayShouldIncreaseContrast;
        if (isDark) {
            self.layer.backgroundColor = [NSColor colorWithCalibratedWhite:1.0 alpha:0.09].CGColor;
            self.layer.borderColor = [NSColor colorWithCalibratedWhite:1.0 alpha:(highContrast ? 0.34 : 0.16)].CGColor;
        } else {
            self.layer.backgroundColor = [NSColor colorWithCalibratedWhite:1.0 alpha:0.95].CGColor;
            self.layer.borderColor = [NSColor colorWithCalibratedWhite:0.0 alpha:(highContrast ? 0.30 : 0.16)].CGColor;
        }
    }];
}

- (void)viewDidChangeEffectiveAppearance {
    [super viewDidChangeEffectiveAppearance];
    [self setNeedsDisplay:YES];
}

@end

static NSView *tf_settings_row(NSView *leading, NSView *trailing, CGFloat minHeight) {
    NSView *row = [[NSView alloc] initWithFrame:NSZeroRect];
    row.translatesAutoresizingMaskIntoConstraints = NO;
    leading.translatesAutoresizingMaskIntoConstraints = NO;
    trailing.translatesAutoresizingMaskIntoConstraints = NO;
    [row addSubview:leading];
    [row addSubview:trailing];
    [NSLayoutConstraint activateConstraints:@[
        [row.heightAnchor constraintGreaterThanOrEqualToConstant:minHeight],
        [leading.leadingAnchor constraintEqualToAnchor:row.leadingAnchor constant:14.0],
        [leading.centerYAnchor constraintEqualToAnchor:row.centerYAnchor],
        [trailing.trailingAnchor constraintEqualToAnchor:row.trailingAnchor constant:-14.0],
        [trailing.centerYAnchor constraintEqualToAnchor:row.centerYAnchor],
        [trailing.leadingAnchor constraintGreaterThanOrEqualToAnchor:leading.trailingAnchor constant:12.0],
        [leading.topAnchor constraintGreaterThanOrEqualToAnchor:row.topAnchor constant:7.0],
        [row.bottomAnchor constraintGreaterThanOrEqualToAnchor:leading.bottomAnchor constant:7.0],
        [trailing.topAnchor constraintGreaterThanOrEqualToAnchor:row.topAnchor constant:6.0],
        [row.bottomAnchor constraintGreaterThanOrEqualToAnchor:trailing.bottomAnchor constant:6.0],
    ]];
    return row;
}

static NSView *tf_settings_divider_row(void) {
    NSView *wrap = [[NSView alloc] initWithFrame:NSZeroRect];
    wrap.translatesAutoresizingMaskIntoConstraints = NO;
    TFSettingsDivider *line = [[TFSettingsDivider alloc] initWithFrame:NSZeroRect];
    [wrap addSubview:line];
    [NSLayoutConstraint activateConstraints:@[
        [line.leadingAnchor constraintEqualToAnchor:wrap.leadingAnchor constant:14.0],
        [line.trailingAnchor constraintEqualToAnchor:wrap.trailingAnchor constant:-14.0],
        [line.topAnchor constraintEqualToAnchor:wrap.topAnchor],
        [line.bottomAnchor constraintEqualToAnchor:wrap.bottomAnchor],
    ]];
    return wrap;
}

static NSView *tf_settings_group_with_rows(NSArray<NSView *> *rows) {
    TFSettingsGroupBox *box = [[TFSettingsGroupBox alloc] initWithFrame:NSZeroRect];
    NSStackView *stack = [[NSStackView alloc] initWithFrame:NSZeroRect];
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    stack.orientation = NSUserInterfaceLayoutOrientationVertical;
    stack.alignment = NSLayoutAttributeLeading;
    stack.spacing = 0.0;
    for (NSUInteger i = 0; i < rows.count; i++) {
        if (i > 0) {
            NSView *div = tf_settings_divider_row();
            [stack addArrangedSubview:div];
            [div.widthAnchor constraintEqualToAnchor:stack.widthAnchor].active = YES;
        }
        NSView *row = rows[i];
        [stack addArrangedSubview:row];
        [row.widthAnchor constraintEqualToAnchor:stack.widthAnchor].active = YES;
    }
    tf_pin_edges(stack, box, NSEdgeInsetsZero);
    return box;
}

#pragma mark - Settings Window Controller

static const CGFloat kTFSettingsWidth = 504.0;
static const NSTimeInterval kTFPermissionPollInterval = 1.5;
static const NSInteger kTFPermissionPollMaxTicks = 20;

@interface TFSettingsController : TFManagedWindowController <NSToolbarDelegate>
@property (nonatomic, strong) NSTabView *tabView;
@property (nonatomic, strong) NSView *dictationRoot;
@property (nonatomic, strong) NSView *languageAccessoryRow;
@property (nonatomic, strong) NSPopUpButton *dictationKeyPopup;
@property (nonatomic, strong) NSSwitch *doubleTapSwitch;
@property (nonatomic, strong) NSSwitch *autoPasteSwitch;
@property (nonatomic, strong) NSSwitch *soundEffectsSwitch;
@property (nonatomic, strong) NSSwitch *launchAtLoginSwitch;
@property (nonatomic, strong) NSStackView *shortcutKeycaps;
@property (nonatomic, strong) NSButton *toggleShortcutRecordButton;
@property (nonatomic, strong) NSButton *toggleShortcutClearButton;
@property (nonatomic, strong) NSButton *lastCopyButton;
@property (nonatomic, strong) NSTextField *toggleShortcutFeedbackLabel;
@property (nonatomic, strong) NSView *toggleShortcutFeedbackRow;
@property (nonatomic, strong) NSTextField *launchAtLoginFeedbackLabel;
@property (nonatomic, strong) NSView *launchAtLoginFeedbackRow;
@property (nonatomic, strong) NSTextField *duplicateWarningLabel;
@property (nonatomic, assign) BOOL recordingToggleShortcut;
@property (nonatomic, strong, nullable) id shortcutMonitor;
@property (nonatomic, strong) NSTextField *liveStatusLabel;
@property (nonatomic, assign) uint64_t transientStatusSeq;
@property (nonatomic, assign) BOOL showingTransientStatus;
@property (nonatomic, strong) NSImageView *permissionsSummaryDot;
@property (nonatomic, strong) NSTextField *permissionsSummaryLabel;
@property (nonatomic, strong) NSButton *permissionsFixButton;
@property (nonatomic, strong) NSButton *permissionsDisclosureButton;
@property (nonatomic, strong) NSView *permissionsDetailView;
@property (nonatomic, assign) BOOL permissionsExpanded;
@property (nonatomic, assign) NSInteger singleMissingPermissionKind;
@property (nonatomic, strong) NSImageView *micDot, *axDot, *fnDot;
@property (nonatomic, strong) NSTextField *micStatus, *axStatus, *fnStatus;
@property (nonatomic, strong) NSButton *micBtn, *axBtn, *fnBtn;
@property (nonatomic, strong) NSView *appHelperView;
@property (nonatomic, strong) NSTextField *appPathLabel;
@property (nonatomic, strong) NSButton *revealBtn;
@property (nonatomic, strong) NSButton *relaunchBtn;
@property (nonatomic, strong) NSButton *setupBtn;
@property (nonatomic, strong) NSButton *moreButton;
@property (nonatomic, strong) NSView *vocabHost, *agentsHost;
@property (nonatomic, assign) BOOL vocabLoaded, agentsLoaded;
@property (nonatomic, strong, nullable) NSTimer *permissionPollTimer;
@property (nonatomic, assign) NSInteger permissionPollRemaining;
@property (nonatomic, assign) BOOL suspendWindowResize;
- (void)togglePermissionsDisclosure:(id _Nullable)sender;
- (void)setPermissionsExpanded:(BOOL)expanded animated:(BOOL)animated;
- (NSMenu *)buildMoreMenu;
- (void)resetPermissionPollBudget;
- (void)stopPermissionPolling;
- (void)permissionPollTick;
- (void)refreshDictationControls;
- (void)copyLastTranscriptClicked:(id _Nullable)sender;
- (void)setToggleShortcutFeedback:(NSString *)text color:(NSColor *)color;
- (void)setLaunchAtLoginFeedback:(NSString *)text color:(NSColor *)color;
- (void)refreshLaunchAtLogin;
- (void)refreshDuplicateWarning;
- (void)launchAtLoginToggled:(NSSwitch *)sender;
- (void)updateToggleShortcutDisplay;
- (void)removeShortcutMonitor;
- (void)finishToggleShortcutRecordingWithFeedback:(NSString *)feedback color:(NSColor *)color;
- (void)dictationKeyChanged:(NSPopUpButton *)sender;
- (void)doubleTapToggled:(NSSwitch *)sender;
- (void)soundEffectsToggled:(NSSwitch *)sender;
- (void)toggleShortcutRecordClicked:(id _Nullable)sender;
- (void)toggleShortcutClearClicked:(id _Nullable)sender;
- (BOOL)handleToggleShortcutKeyCode:(int32_t)keycode carbonModifiers:(uint32_t)modifiers;
@end

@implementation TFSettingsController

- (instancetype)init {
    NSWindow *w = [[NSWindow alloc] initWithContentRect:NSMakeRect(0.0, 0.0, kTFSettingsWidth, 340.0)
                                              styleMask:(NSWindowStyleMaskTitled | NSWindowStyleMaskClosable |
                                                         NSWindowStyleMaskMiniaturizable | NSWindowStyleMaskResizable)
                                                backing:NSBackingStoreBuffered
                                                  defer:YES];
    w.title = @"TinyFlow Settings";
    w.minSize = NSMakeSize(460.0, 310.0);
    w.releasedWhenClosed = NO;
    w.toolbarStyle = NSWindowToolbarStylePreference;
    w.autorecalculatesKeyViewLoop = NO;

    self = [super initWithWindow:w];
    if (self == nil) return nil;
    w.delegate = self;
    _permissionsExpanded = NO;
    _permissionPollRemaining = kTFPermissionPollMaxTicks;
    _suspendWindowResize = YES;
    [self buildUI];
    [self installSharedObservers];
    [self refreshAll];
    _suspendWindowResize = NO;
    [self updateWindowHeightAnimated:NO];
    return self;
}

- (void)dealloc {
    [self stopPermissionPolling];
    if (self.shortcutMonitor != nil) {
        [NSEvent removeMonitor:self.shortcutMonitor];
        self.shortcutMonitor = nil;
    }
}

- (NSView *)permRowLabel:(NSString *)name
                     dot:(NSImageView * _Nonnull * _Nonnull)dot
                  status:(NSTextField * _Nonnull * _Nonnull)status
                  button:(NSButton * _Nonnull * _Nonnull)btn
                   title:(NSString *)title
                  action:(SEL)action {
    *dot = tf_dot_view(10.0);
    NSTextField *nameLabel = tf_label(name, [NSFont systemFontOfSize:12.5], [NSColor labelColor]);
    [nameLabel setContentCompressionResistancePriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationHorizontal];
    NSView *leading = tf_hstack(@[*dot, nameLabel], 7.0);

    *status = tf_label(@"", [NSFont systemFontOfSize:12.0], [NSColor secondaryLabelColor]);
    [*status setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
    *btn = [NSButton buttonWithTitle:title target:self action:action];
    (*btn).translatesAutoresizingMaskIntoConstraints = NO;
    (*btn).controlSize = NSControlSizeSmall;
    (*btn).bezelStyle = NSBezelStyleRounded;
    [*btn setContentHuggingPriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationHorizontal];
    NSView *trailing = tf_hstack(@[*status, *btn], 8.0);
    return tf_settings_row(leading, trailing, 34.0);
}

- (void)buildUI {
    NSToolbar *tb = [[NSToolbar alloc] initWithIdentifier:@"com.tinyflow.settings.toolbar"];
    tb.delegate = self;
    tb.allowsUserCustomization = NO;
    tb.autosavesConfiguration = NO;
    tb.displayMode = NSToolbarDisplayModeIconAndLabel;
    tb.selectedItemIdentifier = kTFTabDictation;
    self.window.toolbar = tb;

    _tabView = [[NSTabView alloc] initWithFrame:NSZeroRect];
    _tabView.tabViewType = NSNoTabsNoBorder;

    NSTabViewItem *t1 = [[NSTabViewItem alloc] initWithIdentifier:kTFTabDictation];
    t1.label = @"Dictation";
    t1.view = [self buildDictationTab];
    [_tabView addTabViewItem:t1];

    _vocabHost = [[NSView alloc] initWithFrame:NSZeroRect];
    NSTabViewItem *t2 = [[NSTabViewItem alloc] initWithIdentifier:kTFTabVocabulary];
    t2.label = @"Vocabulary";
    t2.view = _vocabHost;
    [_tabView addTabViewItem:t2];

    _agentsHost = [[NSView alloc] initWithFrame:NSZeroRect];
    NSTabViewItem *t3 = [[NSTabViewItem alloc] initWithIdentifier:kTFTabAgents];
    t3.label = @"Integrations";
    t3.view = _agentsHost;
    [_tabView addTabViewItem:t3];

    tf_pin_edges(_tabView, self.window.contentView, NSEdgeInsetsZero);
    [_tabView selectTabViewItemWithIdentifier:kTFTabDictation];
    [self configureKeyViewLoop];
}

- (NSView *)buildDictationTab {
    NSFont *rowFont = [NSFont systemFontOfSize:13.0];

    // Device & Language group
    self.languagePopup = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
    self.languagePopup.translatesAutoresizingMaskIntoConstraints = NO;
    self.languagePopup.target = self;
    self.languagePopup.action = @selector(languageChanged:);
    self.languagePopup.cell.lineBreakMode = NSLineBreakByTruncatingTail;
    [self.languagePopup setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
    [self.languagePopup setAccessibilityLabel:@"Recognition language"];
    [self.languagePopup.widthAnchor constraintEqualToConstant:268.0].active = YES;

    self.languageDownloadButton = [NSButton buttonWithTitle:@"Download" target:self action:@selector(downloadLanguage:)];
    self.languageDownloadButton.translatesAutoresizingMaskIntoConstraints = NO;
    self.languageDownloadButton.controlSize = NSControlSizeSmall;
    self.languageDownloadButton.bezelStyle = NSBezelStyleRounded;
    [self.languageDownloadButton setContentHuggingPriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationHorizontal];
    [self.languageDownloadButton setAccessibilityLabel:@"Download language model"];

    self.languageStatusLabel = tf_label(@"", [NSFont systemFontOfSize:11.5], [NSColor secondaryLabelColor]);
    self.languageStatusLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    [self.languageStatusLabel setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];

    self.languageProgressIndicator = [[NSProgressIndicator alloc] initWithFrame:NSZeroRect];
    self.languageProgressIndicator.translatesAutoresizingMaskIntoConstraints = NO;
    self.languageProgressIndicator.controlSize = NSControlSizeSmall;
    self.languageProgressIndicator.minValue = 0.0;
    self.languageProgressIndicator.maxValue = 1.0;
    self.languageProgressIndicator.displayedWhenStopped = YES;
    [self.languageProgressIndicator setAccessibilityLabel:@"Language model download progress"];
    [self.languageProgressIndicator.widthAnchor constraintEqualToConstant:110.0].active = YES;

    NSStackView *langAccessoryTrailing = tf_hstack(@[self.languageProgressIndicator, self.languageDownloadButton], 8.0);
    _languageAccessoryRow = tf_settings_row(self.languageStatusLabel, langAccessoryTrailing, 30.0);
    _languageAccessoryRow.hidden = YES;

    self.microphonePopup = [self makeMicrophonePopup];
    self.microphonePopup.cell.lineBreakMode = NSLineBreakByTruncatingTail;
    [self.microphonePopup setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
    [self.microphonePopup.widthAnchor constraintEqualToConstant:268.0].active = YES;

    self.toggleButton = [NSButton buttonWithTitle:@"Start Dictation" target:self action:@selector(toggleDictation:)];
    self.toggleButton.translatesAutoresizingMaskIntoConstraints = NO;
    self.toggleButton.bezelStyle = NSBezelStyleRounded;
    [self.toggleButton setContentHuggingPriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationHorizontal];

    self.lastCopyButton = [NSButton buttonWithTitle:@"Copy Last" target:self action:@selector(copyLastTranscriptClicked:)];
    self.lastCopyButton.translatesAutoresizingMaskIntoConstraints = NO;
    self.lastCopyButton.bezelStyle = NSBezelStyleRounded;
    self.lastCopyButton.enabled = NO;
    self.lastCopyButton.toolTip = @"Copy the last transcript to the clipboard.";
    [self.lastCopyButton setAccessibilityLabel:@"Copy last transcript"];
    [self.lastCopyButton setContentHuggingPriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationHorizontal];

    _liveStatusLabel = tf_label(@"", [NSFont systemFontOfSize:11.5], [NSColor secondaryLabelColor]);
    _liveStatusLabel.alignment = NSTextAlignmentCenter;
    _liveStatusLabel.hidden = YES;
    [_liveStatusLabel setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];

    NSStackView *dictationButtons = tf_hstack(@[self.toggleButton, self.lastCopyButton], 8.0);
    NSStackView *dictationStack = tf_vstack(@[dictationButtons, _liveStatusLabel], 5.0);
    dictationStack.alignment = NSLayoutAttributeCenterX;
    NSView *dictationRow = [[NSView alloc] initWithFrame:NSZeroRect];
    dictationRow.translatesAutoresizingMaskIntoConstraints = NO;
    [dictationRow addSubview:dictationStack];
    [NSLayoutConstraint activateConstraints:@[
        [dictationRow.heightAnchor constraintGreaterThanOrEqualToConstant:40.0],
        [dictationStack.centerXAnchor constraintEqualToAnchor:dictationRow.centerXAnchor],
        [dictationStack.topAnchor constraintEqualToAnchor:dictationRow.topAnchor constant:7.0],
        [dictationStack.bottomAnchor constraintEqualToAnchor:dictationRow.bottomAnchor constant:-7.0],
        [dictationStack.leadingAnchor constraintGreaterThanOrEqualToAnchor:dictationRow.leadingAnchor constant:14.0],
        [dictationStack.trailingAnchor constraintLessThanOrEqualToAnchor:dictationRow.trailingAnchor constant:-14.0],
    ]];

    NSView *langRow = tf_settings_row(tf_label(@"Language", rowFont, [NSColor labelColor]), self.languagePopup, 36.0);
    NSView *micDeviceRow = tf_settings_row(tf_label(@"Microphone", rowFont, [NSColor labelColor]), self.microphonePopup, 36.0);

    TFSettingsGroupBox *deviceGroup = [[TFSettingsGroupBox alloc] initWithFrame:NSZeroRect];
    NSStackView *deviceStack = [[NSStackView alloc] initWithFrame:NSZeroRect];
    deviceStack.translatesAutoresizingMaskIntoConstraints = NO;
    deviceStack.orientation = NSUserInterfaceLayoutOrientationVertical;
    deviceStack.alignment = NSLayoutAttributeLeading;
    deviceStack.spacing = 0.0;
    NSView *divLangAcc = tf_settings_divider_row();
    divLangAcc.hidden = YES;
    // Keep divider bound to accessory visibility via a wrapper with clean collapse.
    NSStackView *langAccWrap = tf_vstack(@[divLangAcc, _languageAccessoryRow], 0.0);
    [divLangAcc.widthAnchor constraintEqualToAnchor:langAccWrap.widthAnchor].active = YES;
    [_languageAccessoryRow.widthAnchor constraintEqualToAnchor:langAccWrap.widthAnchor].active = YES;
    langAccWrap.hidden = YES;
    divLangAcc.hidden = NO;
    _languageAccessoryRow.hidden = NO;
    _languageAccessoryRow = langAccWrap;

    NSView *d1 = tf_settings_divider_row();
    NSView *d2 = tf_settings_divider_row();
    for (NSView *v in @[langRow, langAccWrap, d1, micDeviceRow, d2, dictationRow]) {
        [deviceStack addArrangedSubview:v];
        [v.widthAnchor constraintEqualToAnchor:deviceStack.widthAnchor].active = YES;
    }
    tf_pin_edges(deviceStack, deviceGroup, NSEdgeInsetsZero);

    // Controls group (dictation key, double-tap, optional Carbon toggle combo, auto-paste)
    self.dictationKeyPopup = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
    self.dictationKeyPopup.translatesAutoresizingMaskIntoConstraints = NO;
    self.dictationKeyPopup.target = self;
    self.dictationKeyPopup.action = @selector(dictationKeyChanged:);
    self.dictationKeyPopup.cell.lineBreakMode = NSLineBreakByTruncatingTail;
    [self.dictationKeyPopup setAccessibilityLabel:@"Dictation key"];
    self.dictationKeyPopup.toolTip = @"Key to hold or double-tap for dictation.";
    [self.dictationKeyPopup.widthAnchor constraintEqualToConstant:190.0].active = YES;
    const uint32_t keyOptions[] = {
        TF_DICTATION_KEY_RIGHT_OPTION,
        TF_DICTATION_KEY_LEFT_OPTION,
        TF_DICTATION_KEY_FN,
        TF_DICTATION_KEY_RIGHT_COMMAND,
        TF_DICTATION_KEY_RIGHT_CONTROL,
        TF_DICTATION_KEY_RIGHT_SHIFT,
        TF_DICTATION_KEY_OFF,
    };
    for (size_t i = 0; i < sizeof(keyOptions) / sizeof(keyOptions[0]); i++) {
        uint32_t key = keyOptions[i];
        [self.dictationKeyPopup addItemWithTitle:tf_dictation_key_popup_title(key)];
        self.dictationKeyPopup.lastItem.representedObject =
            [NSString stringWithUTF8String:tf_dictation_key_pref_value(key)];
    }

    _doubleTapSwitch = [[NSSwitch alloc] initWithFrame:NSZeroRect];
    _doubleTapSwitch.translatesAutoresizingMaskIntoConstraints = NO;
    _doubleTapSwitch.target = self;
    _doubleTapSwitch.action = @selector(doubleTapToggled:);
    _doubleTapSwitch.toolTip = @"Double-tap the dictation key to start or stop dictation.";
    [_doubleTapSwitch setAccessibilityLabel:@"Double-tap to toggle dictation"];

    _autoPasteSwitch = [[NSSwitch alloc] initWithFrame:NSZeroRect];
    _autoPasteSwitch.translatesAutoresizingMaskIntoConstraints = NO;
    _autoPasteSwitch.target = self;
    _autoPasteSwitch.action = @selector(autoPasteToggled:);
    _autoPasteSwitch.toolTip = @"Paste transcripts into the active field.";
    [_autoPasteSwitch setAccessibilityLabel:@"Auto-paste into active app"];

    _soundEffectsSwitch = [[NSSwitch alloc] initWithFrame:NSZeroRect];
    _soundEffectsSwitch.translatesAutoresizingMaskIntoConstraints = NO;
    _soundEffectsSwitch.target = self;
    _soundEffectsSwitch.action = @selector(soundEffectsToggled:);
    _soundEffectsSwitch.toolTip = @"Play subtle sounds when dictation starts, stops, cancels, or fails.";
    [_soundEffectsSwitch setAccessibilityLabel:@"Sound effects"];

    _launchAtLoginSwitch = [[NSSwitch alloc] initWithFrame:NSZeroRect];
    _launchAtLoginSwitch.translatesAutoresizingMaskIntoConstraints = NO;
    _launchAtLoginSwitch.target = self;
    _launchAtLoginSwitch.action = @selector(launchAtLoginToggled:);
    _launchAtLoginSwitch.toolTip = @"Launch TinyFlow automatically when you log in.";
    [_launchAtLoginSwitch setAccessibilityLabel:@"Launch at Login"];

    _shortcutKeycaps = [[NSStackView alloc] initWithFrame:NSZeroRect];
    _shortcutKeycaps.translatesAutoresizingMaskIntoConstraints = NO;
    _shortcutKeycaps.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    _shortcutKeycaps.alignment = NSLayoutAttributeCenterY;
    _shortcutKeycaps.spacing = 3.0;
    [_shortcutKeycaps setAccessibilityElement:YES];
    [_shortcutKeycaps setAccessibilityRole:NSAccessibilityStaticTextRole];

    _toggleShortcutRecordButton = [NSButton buttonWithTitle:@"Record…" target:self action:@selector(toggleShortcutRecordClicked:)];
    _toggleShortcutRecordButton.translatesAutoresizingMaskIntoConstraints = NO;
    _toggleShortcutRecordButton.controlSize = NSControlSizeSmall;
    _toggleShortcutRecordButton.bezelStyle = NSBezelStyleRounded;
    _toggleShortcutRecordButton.toolTip = @"Record an optional global start/stop shortcut.";
    [_toggleShortcutRecordButton setAccessibilityLabel:@"Record toggle shortcut"];
    [_toggleShortcutRecordButton setContentHuggingPriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationHorizontal];

    _toggleShortcutClearButton = [NSButton buttonWithTitle:@"Clear" target:self action:@selector(toggleShortcutClearClicked:)];
    _toggleShortcutClearButton.translatesAutoresizingMaskIntoConstraints = NO;
    _toggleShortcutClearButton.controlSize = NSControlSizeSmall;
    _toggleShortcutClearButton.bezelStyle = NSBezelStyleRounded;
    _toggleShortcutClearButton.hidden = YES;
    [_toggleShortcutClearButton setAccessibilityLabel:@"Clear toggle shortcut"];
    [_toggleShortcutClearButton setContentHuggingPriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationHorizontal];

    NSView *shortcutTrailing = tf_hstack(@[_shortcutKeycaps, _toggleShortcutRecordButton, _toggleShortcutClearButton], 6.0);
    NSView *controlsGroup = tf_settings_group_with_rows(@[
        tf_settings_row(tf_label(@"Dictation key", rowFont, [NSColor labelColor]), self.dictationKeyPopup, 34.0),
        tf_settings_row(tf_label(@"Double-tap to toggle", rowFont, [NSColor labelColor]), _doubleTapSwitch, 34.0),
        tf_settings_row(tf_label(@"Toggle shortcut", rowFont, [NSColor labelColor]), shortcutTrailing, 34.0),
        tf_settings_row(tf_label(@"Auto-paste", rowFont, [NSColor labelColor]), _autoPasteSwitch, 34.0),
        tf_settings_row(tf_label(@"Sound effects", rowFont, [NSColor labelColor]), _soundEffectsSwitch, 34.0),
        tf_settings_row(tf_label(@"Launch at Login", rowFont, [NSColor labelColor]), _launchAtLoginSwitch, 34.0),
    ]);

    _toggleShortcutFeedbackLabel = tf_caption(@"");
    _toggleShortcutFeedbackLabel.hidden = YES;
    [_toggleShortcutFeedbackLabel setAccessibilityLabel:@"Toggle shortcut status"];
    _toggleShortcutFeedbackRow = [[NSView alloc] initWithFrame:NSZeroRect];
    _toggleShortcutFeedbackRow.translatesAutoresizingMaskIntoConstraints = NO;
    _toggleShortcutFeedbackRow.hidden = YES;
    tf_pin_edges(_toggleShortcutFeedbackLabel, _toggleShortcutFeedbackRow, NSEdgeInsetsMake(0.0, 2.0, 0.0, 2.0));

    _launchAtLoginFeedbackLabel = tf_caption(@"");
    _launchAtLoginFeedbackLabel.hidden = YES;
    [_launchAtLoginFeedbackLabel setAccessibilityLabel:@"Launch at Login status"];
    _launchAtLoginFeedbackRow = [[NSView alloc] initWithFrame:NSZeroRect];
    _launchAtLoginFeedbackRow.translatesAutoresizingMaskIntoConstraints = NO;
    _launchAtLoginFeedbackRow.hidden = YES;
    tf_pin_edges(_launchAtLoginFeedbackLabel, _launchAtLoginFeedbackRow, NSEdgeInsetsMake(0.0, 2.0, 0.0, 2.0));

    _duplicateWarningLabel = tf_caption(@"");
    _duplicateWarningLabel.hidden = YES;
    _duplicateWarningLabel.textColor = [NSColor systemOrangeColor];
    [_duplicateWarningLabel setAccessibilityLabel:@"Duplicate TinyFlow warning"];

    // Permissions group (compact summary + Fix button + real disclosure to per-service actions & repair)
    _permissionsSummaryDot = tf_dot_view(10.0);
    _permissionsSummaryLabel = tf_label(@"All permissions granted", [NSFont systemFontOfSize:12.5], [NSColor labelColor]);
    [_permissionsSummaryLabel setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
    NSView *permSummaryLeading = tf_hstack(@[_permissionsSummaryDot, _permissionsSummaryLabel], 7.0);

    _permissionsFixButton = [NSButton buttonWithTitle:@"Fix" target:self action:@selector(fixPermissionsClicked:)];
    _permissionsFixButton.translatesAutoresizingMaskIntoConstraints = NO;
    _permissionsFixButton.controlSize = NSControlSizeSmall;
    _permissionsFixButton.bezelStyle = NSBezelStyleRounded;
    _permissionsFixButton.hidden = YES;
    [_permissionsFixButton setContentHuggingPriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationHorizontal];
    [_permissionsFixButton setAccessibilityLabel:@"Fix missing permissions"];

    _permissionsDisclosureButton = [[NSButton alloc] initWithFrame:NSZeroRect];
    _permissionsDisclosureButton.translatesAutoresizingMaskIntoConstraints = NO;
    _permissionsDisclosureButton.bezelStyle = NSBezelStyleDisclosure;
    _permissionsDisclosureButton.buttonType = NSButtonTypeOnOff;
    _permissionsDisclosureButton.title = @"";
    _permissionsDisclosureButton.target = self;
    _permissionsDisclosureButton.action = @selector(togglePermissionsDisclosure:);
    [_permissionsDisclosureButton setAccessibilityLabel:@"Permission details"];
    [_permissionsDisclosureButton setAccessibilityValue:@"Collapsed"];
    NSView *permSummaryTrailing = tf_hstack(@[_permissionsFixButton, _permissionsDisclosureButton], 6.0);
    NSView *permSummaryRow = tf_settings_row(permSummaryLeading, permSummaryTrailing, 34.0);
    NSClickGestureRecognizer *rowClick = [[NSClickGestureRecognizer alloc] initWithTarget:self action:@selector(togglePermissionsDisclosure:)];
    [permSummaryRow addGestureRecognizer:rowClick];

    NSImageView *md = nil, *ad = nil, *fd = nil;
    NSTextField *ms = nil, *as = nil, *fs = nil;
    NSButton *mb = nil, *ab = nil, *fb = nil;
    NSView *micRow = [self permRowLabel:@"Microphone" dot:&md status:&ms button:&mb title:@"Allow…" action:@selector(requestMicAccess:)];
    NSView *fnRow  = [self permRowLabel:@"Input Monitoring" dot:&fd status:&fs button:&fb title:@"Repair…" action:@selector(requestFnAccess:)];
    NSView *axRow  = [self permRowLabel:@"Accessibility" dot:&ad status:&as button:&ab title:@"Repair…" action:@selector(requestAccessibility:)];
    _micDot = md; _micStatus = ms; _micBtn = mb;
    _fnDot  = fd; _fnStatus  = fs; _fnBtn  = fb;
    _axDot  = ad; _axStatus  = as; _axBtn  = ab;

    NSString *appPath = tf_running_app_path();
    _appPathLabel = tf_path_label(appPath);
    _revealBtn = [NSButton buttonWithTitle:@"Reveal" target:self action:@selector(revealAppInFinder:)];
    _revealBtn.translatesAutoresizingMaskIntoConstraints = NO;
    _revealBtn.controlSize = NSControlSizeSmall;
    _revealBtn.bezelStyle = NSBezelStyleRounded;
    [_revealBtn setContentHuggingPriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationHorizontal];
    [_revealBtn setAccessibilityLabel:@"Reveal TinyFlow in Finder"];
    _relaunchBtn = [NSButton buttonWithTitle:@"Restart" target:self action:@selector(relaunchApp:)];
    _relaunchBtn.translatesAutoresizingMaskIntoConstraints = NO;
    _relaunchBtn.controlSize = NSControlSizeSmall;
    _relaunchBtn.bezelStyle = NSBezelStyleRounded;
    [_relaunchBtn setContentHuggingPriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationHorizontal];
    [_relaunchBtn setAccessibilityLabel:@"Restart TinyFlow"];

    NSView *helperContent = tf_vstack(@[
        tf_caption(@"If already on for an older build, remove old TinyFlow entries, add this app (+), then restart."),
        tf_hstack(@[_appPathLabel, _revealBtn, _relaunchBtn], 6.0),
    ], 5.0);
    for (NSView *sv in ((NSStackView *)helperContent).arrangedSubviews) {
        [sv.widthAnchor constraintEqualToAnchor:helperContent.widthAnchor].active = YES;
    }
    NSView *helperPad = [[NSView alloc] initWithFrame:NSZeroRect];
    helperPad.translatesAutoresizingMaskIntoConstraints = NO;
    tf_pin_edges(helperContent, helperPad, NSEdgeInsetsMake(9.0, 14.0, 10.0, 14.0));
    NSView *helperDiv = tf_settings_divider_row();
    _appHelperView = tf_vstack(@[helperDiv, helperPad], 0.0);
    [helperDiv.widthAnchor constraintEqualToAnchor:_appHelperView.widthAnchor].active = YES;
    [helperPad.widthAnchor constraintEqualToAnchor:_appHelperView.widthAnchor].active = YES;
    _appHelperView.hidden = YES;

    NSView *permTopDiv = tf_settings_divider_row();
    NSView *pDiv1 = tf_settings_divider_row();
    NSView *pDiv2 = tf_settings_divider_row();
    _permissionsDetailView = tf_vstack(@[permTopDiv, micRow, pDiv1, fnRow, pDiv2, axRow, _appHelperView], 0.0);
    for (NSView *v in ((NSStackView *)_permissionsDetailView).arrangedSubviews) {
        [v.widthAnchor constraintEqualToAnchor:_permissionsDetailView.widthAnchor].active = YES;
    }
    _permissionsDetailView.hidden = YES;

    TFSettingsGroupBox *permGroup = [[TFSettingsGroupBox alloc] initWithFrame:NSZeroRect];
    NSStackView *permStack = tf_vstack(@[permSummaryRow, _permissionsDetailView], 0.0);
    [permSummaryRow.widthAnchor constraintEqualToAnchor:permStack.widthAnchor].active = YES;
    [_permissionsDetailView.widthAnchor constraintEqualToAnchor:permStack.widthAnchor].active = YES;
    tf_pin_edges(permStack, permGroup, NSEdgeInsetsZero);

    // Compact footer: Practice entry + native ellipsis menu button (Setup & version/build inside menus/About)
    _setupBtn = [NSButton buttonWithTitle:@"Practice" target:self action:@selector(openSetup:)];
    _setupBtn.translatesAutoresizingMaskIntoConstraints = NO;
    _setupBtn.controlSize = NSControlSizeSmall;
    _setupBtn.bezelStyle = NSBezelStyleRounded;
    [_setupBtn setAccessibilityLabel:@"Practice dictation"];

    _moreButton = [[NSButton alloc] initWithFrame:NSZeroRect];
    _moreButton.translatesAutoresizingMaskIntoConstraints = NO;
    _moreButton.bezelStyle = NSBezelStyleRounded;
    _moreButton.controlSize = NSControlSizeSmall;
    _moreButton.bordered = NO;
    _moreButton.image = tf_symbol(@"ellipsis.circle", 16.0, NSFontWeightRegular, @"More options");
    _moreButton.imagePosition = NSImageOnly;
    _moreButton.contentTintColor = [NSColor secondaryLabelColor];
    _moreButton.target = self;
    _moreButton.action = @selector(showDiagnosticsMenu:);
    _moreButton.toolTip = @"Diagnostics, permissions, and About TinyFlow";
    [_moreButton setAccessibilityLabel:@"More options"];
    [_moreButton.widthAnchor constraintEqualToConstant:24.0].active = YES;
    [_moreButton.heightAnchor constraintEqualToConstant:24.0].active = YES;

    NSView *footerSpacer = [[NSView alloc] initWithFrame:NSZeroRect];
    footerSpacer.translatesAutoresizingMaskIntoConstraints = NO;
    [footerSpacer setContentHuggingPriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
    NSView *footer = tf_hstack(@[_setupBtn, footerSpacer, _moreButton], 8.0);

    NSStackView *stack = tf_vstack(@[deviceGroup, controlsGroup, _toggleShortcutFeedbackRow, _launchAtLoginFeedbackRow, permGroup, _duplicateWarningLabel, footer], 10.0);
    for (NSView *v in stack.arrangedSubviews) {
        [v.widthAnchor constraintEqualToAnchor:stack.widthAnchor].active = YES;
    }
    [stack setCustomSpacing:4.0 afterView:controlsGroup];
    [stack setCustomSpacing:4.0 afterView:_toggleShortcutFeedbackRow];
    [stack setCustomSpacing:4.0 afterView:_launchAtLoginFeedbackRow];
    [stack setCustomSpacing:8.0 afterView:permGroup];
    [stack setCustomSpacing:8.0 afterView:_duplicateWarningLabel];

    NSView *container = [[NSView alloc] initWithFrame:NSZeroRect];
    container.translatesAutoresizingMaskIntoConstraints = NO;
    [container addSubview:stack];
    [NSLayoutConstraint activateConstraints:@[
        [stack.topAnchor constraintEqualToAnchor:container.topAnchor constant:14.0],
        [stack.leadingAnchor constraintEqualToAnchor:container.leadingAnchor constant:18.0],
        [stack.trailingAnchor constraintEqualToAnchor:container.trailingAnchor constant:-18.0],
        [stack.bottomAnchor constraintEqualToAnchor:container.bottomAnchor constant:-12.0],
    ]];
    _dictationRoot = container;
    return container;
}

- (void)configureKeyViewLoop {
    NSArray<NSView *> *ordered = @[
        self.languagePopup,
        self.languageDownloadButton,
        self.microphonePopup,
        self.toggleButton,
        self.lastCopyButton,
        self.dictationKeyPopup,
        self.doubleTapSwitch,
        self.toggleShortcutRecordButton,
        self.toggleShortcutClearButton,
        self.autoPasteSwitch,
        self.soundEffectsSwitch,
        self.launchAtLoginSwitch,
        self.permissionsFixButton,
        self.permissionsDisclosureButton,
        self.micBtn,
        self.fnBtn,
        self.axBtn,
        self.revealBtn,
        self.relaunchBtn,
        self.setupBtn,
        self.moreButton,
    ];
    for (NSUInteger i = 0; i < ordered.count; i++) {
        ordered[i].nextKeyView = ordered[(i + 1) % ordered.count];
    }
    self.window.initialFirstResponder = self.languagePopup;
}

- (void)updateWindowHeightAnimated:(BOOL)animated {
    if (self.suspendWindowResize || !self.isWindowLoaded) return;
    if (![self.tabView.selectedTabViewItem.identifier isEqualToString:kTFTabDictation]) return;
    [self.dictationRoot layoutSubtreeIfNeeded];
    NSSize fit = [self.dictationRoot fittingSize];
    CGFloat targetContentH = MAX(200.0, ceil(fit.height));
    NSRect contentRect = self.window.contentLayoutRect;
    if (fabs(NSHeight(contentRect) - targetContentH) < 1.0) return;

    NSRect frame = self.window.frame;
    CGFloat chromeH = NSHeight(frame) - NSHeight(contentRect);
    CGFloat newFrameH = targetContentH + chromeH;
    frame.origin.y += NSHeight(frame) - newFrameH;
    frame.size.height = newFrameH;
    BOOL shouldAnimate = animated && self.window.isVisible && ![NSWorkspace sharedWorkspace].accessibilityDisplayShouldReduceMotion;
    [self.window setFrame:frame display:YES animate:shouldAnimate];
}

- (void)ensureTabLoaded:(NSString *)identifier {
    if ([identifier isEqualToString:kTFTabVocabulary] && !self.vocabLoaded) {
        self.vocabLoaded = YES;
        tf_pin_edges(tf_embed_scroll_view(tf_vocabulary_settings_view(), @"Vocabulary settings are unavailable."),
                     self.vocabHost, NSEdgeInsetsZero);
    } else if ([identifier isEqualToString:kTFTabAgents] && !self.agentsLoaded) {
        self.agentsLoaded = YES;
        tf_pin_edges(tf_embed_scroll_view(tf_agent_settings_view(), @"Integrations settings are unavailable."),
                     self.agentsHost, NSEdgeInsetsZero);
    }
}

- (void)refreshLanguageControls:(BOOL)reloadMenu {
    NSString *active = tf_setting_language();
    NSString *selected = gLanguageCandidate ?: active;
    if (reloadMenu) tf_fill_languages_with_options(self.languagePopup, selected, NO);
    self.languagePopup.toolTip = self.languagePopup.titleOfSelectedItem;

    NSDictionary<NSString *, id> *entry = tf_language_entry(selected);
    BOOL needsDownload = (entry != nil && tf_model_url_for_language(selected) == nil);
    BOOL showAccessory = (needsDownload || gLanguageDownloading);
    self.languagePopup.enabled = !gLanguageDownloading;
    self.languageAccessoryRow.hidden = !showAccessory;
    self.languageDownloadButton.hidden = (!needsDownload || gLanguageDownloading);
    self.languageDownloadButton.title = (gLanguageError == nil) ? @"Download" : @"Retry Download";

    NSProgressIndicator *indicator = self.languageProgressIndicator;
    indicator.hidden = !gLanguageDownloading;
    if (gLanguageDownloading) {
        BOOL isIndeterminate = (gLanguageProgress < 0);
        indicator.indeterminate = isIndeterminate;
        if (isIndeterminate) {
            [indicator startAnimation:nil];
        } else {
            [indicator stopAnimation:nil];
            indicator.doubleValue = gLanguageProgress;
        }
    } else {
        [indicator stopAnimation:nil];
    }

    if (gLanguageDownloading) {
        NSString *name = entry[@"name"] ?: selected;
        self.languageStatusLabel.stringValue = (gLanguageProgress < 0)
            ? [NSString stringWithFormat:@"Preparing %@…", name]
            : [NSString stringWithFormat:@"Downloading %@ (%.0f%%)…", name, gLanguageProgress * 100.0];
        self.languageStatusLabel.textColor = [NSColor secondaryLabelColor];
        self.languageStatusLabel.toolTip = nil;
    } else if (needsDownload) {
        NSString *size = [NSByteCountFormatter stringFromByteCount:[entry[@"bytes"] longLongValue]
                                                      countStyle:NSByteCountFormatterCountStyleFile];
        self.languageStatusLabel.stringValue = (gLanguageError == nil)
            ? [NSString stringWithFormat:@"Not downloaded · %@", size]
            : [NSString stringWithFormat:@"Download failed · %@", size];
        self.languageStatusLabel.textColor = (gLanguageError == nil) ? [NSColor secondaryLabelColor] : [NSColor systemOrangeColor];
        self.languageStatusLabel.toolTip = gLanguageError.localizedDescription;
    } else {
        self.languageStatusLabel.stringValue = @"";
        self.languageStatusLabel.toolTip = nil;
    }
    [self updateWindowHeightAnimated:NO];
}

- (void)refreshMicrophones {
    [super refreshMicrophones];
    self.microphonePopup.toolTip = self.microphonePopup.titleOfSelectedItem;
}

- (void)refreshAll {
    BOOL prev = self.suspendWindowResize;
    self.suspendWindowResize = YES;
    [super refreshAll];
    [self refreshDictationControls];
    self.autoPasteSwitch.state = tf_setting_auto_paste() ? NSControlStateValueOn : NSControlStateValueOff;
    [self refreshLaunchAtLogin];
    [self refreshDuplicateWarning];
    self.suspendWindowResize = prev;
    [self updateWindowHeightAnimated:NO];
}

- (void)refreshDictationControls {
    uint32_t key = tf_setting_dictation_key();
    NSString *pref = [NSString stringWithUTF8String:tf_dictation_key_pref_value(key)];
    for (NSMenuItem *item in self.dictationKeyPopup.itemArray) {
        if ([item.representedObject isEqual:pref]) {
            [self.dictationKeyPopup selectItem:item];
            break;
        }
    }
    self.dictationKeyPopup.toolTip = self.dictationKeyPopup.titleOfSelectedItem;
    self.lastCopyButton.enabled = tf_has_last_transcript();
    self.doubleTapSwitch.state = tf_setting_double_tap_enabled() ? NSControlStateValueOn : NSControlStateValueOff;
    self.soundEffectsSwitch.state = tf_setting_sound_effects() ? NSControlStateValueOn : NSControlStateValueOff;
    [self updateToggleShortcutDisplay];
    if (!self.recordingToggleShortcut) {
        NSString *err = tf_toggle_shortcut_error_message();
        if (err.length > 0 &&
            !tf_toggle_shortcut_is_none(tf_setting_toggle_shortcut()) &&
            self.toggleShortcutFeedbackRow.hidden) {
            [self setToggleShortcutFeedback:err color:[NSColor systemOrangeColor]];
        }
    }
}

- (void)setToggleShortcutFeedback:(NSString *)text color:(NSColor *)color {
    NSString *shown = text ?: @"";
    self.toggleShortcutFeedbackLabel.stringValue = shown;
    self.toggleShortcutFeedbackLabel.textColor = color ?: [NSColor secondaryLabelColor];
    BOOL show = (shown.length > 0);
    self.toggleShortcutFeedbackLabel.hidden = !show;
    self.toggleShortcutFeedbackRow.hidden = !show;
    [self updateWindowHeightAnimated:NO];
}

- (void)setLaunchAtLoginFeedback:(NSString *)text color:(NSColor *)color {
    NSString *shown = text ?: @"";
    self.launchAtLoginFeedbackLabel.stringValue = shown;
    self.launchAtLoginFeedbackLabel.textColor = color ?: [NSColor secondaryLabelColor];
    BOOL show = (shown.length > 0);
    self.launchAtLoginFeedbackLabel.hidden = !show;
    self.launchAtLoginFeedbackRow.hidden = !show;
    [self updateWindowHeightAnimated:NO];
}

- (void)refreshLaunchAtLogin {
    SMAppService *service = [SMAppService mainAppService];
    SMAppServiceStatus status = service.status;
    BOOL enabled = (status == SMAppServiceStatusEnabled);
    self.launchAtLoginSwitch.state = enabled ? NSControlStateValueOn : NSControlStateValueOff;
    if (tf_setting_launch_at_login() != enabled) tf_set_pref_launch_at_login(enabled);
    if (status == SMAppServiceStatusRequiresApproval) {
        [self setLaunchAtLoginFeedback:@"Approve TinyFlow in System Settings → General → Login Items."
                                 color:[NSColor systemOrangeColor]];
    } else if (status == SMAppServiceStatusNotFound) {
        [self setLaunchAtLoginFeedback:@"Launch at Login is unavailable for this copy of TinyFlow."
                                 color:[NSColor systemOrangeColor]];
    } else {
        [self setLaunchAtLoginFeedback:@"" color:[NSColor secondaryLabelColor]];
    }
}

- (void)refreshDuplicateWarning {
    NSInteger duplicates = tf_duplicate_instance_count();
    if (duplicates > 0) {
        self.duplicateWarningLabel.stringValue = (duplicates == 1)
            ? @"Another TinyFlow is running. Quit duplicate copies to avoid double shortcuts and paste."
            : [NSString stringWithFormat:@"%ld other TinyFlow copies are running. Quit duplicates to avoid double shortcuts and paste.",
               (long)duplicates];
        self.duplicateWarningLabel.hidden = NO;
    } else {
        self.duplicateWarningLabel.stringValue = @"";
        self.duplicateWarningLabel.hidden = YES;
    }
    [self updateWindowHeightAnimated:NO];
}

- (void)updateToggleShortcutDisplay {
    TinyFlowToggleShortcut shortcut = tf_setting_toggle_shortcut();
    BOOL none = tf_toggle_shortcut_is_none(shortcut);
    for (NSView *view in [self.shortcutKeycaps.arrangedSubviews copy]) {
        [self.shortcutKeycaps removeArrangedSubview:view];
        [view removeFromSuperview];
    }
    NSArray<NSString *> *titles = tf_toggle_shortcut_keycap_titles(shortcut);
    if (titles.count == 0) {
        [self.shortcutKeycaps addArrangedSubview:[[TFKeycapView alloc] initWithTitle:@"Not set"]];
    } else {
        for (NSString *title in titles) {
            [self.shortcutKeycaps addArrangedSubview:[[TFKeycapView alloc] initWithTitle:title]];
        }
    }
    if (self.recordingToggleShortcut) {
        [self.shortcutKeycaps setAccessibilityLabel:@"Recording toggle shortcut"];
        self.shortcutKeycaps.toolTip = @"Press a shortcut with ⌃⌥⇧⌘ or a function key. Press Esc to cancel.";
        self.toggleShortcutRecordButton.title = @"Press keys…";
        self.toggleShortcutClearButton.hidden = YES;
    } else if (none) {
        [self.shortcutKeycaps setAccessibilityLabel:@"No toggle shortcut set"];
        self.shortcutKeycaps.toolTip = @"No global toggle shortcut is set.";
        self.toggleShortcutRecordButton.title = @"Record…";
        self.toggleShortcutClearButton.hidden = YES;
    } else {
        [self.shortcutKeycaps setAccessibilityLabel:
            [NSString stringWithFormat:@"%@ to toggle dictation", tf_toggle_shortcut_accessibility_label(shortcut)]];
        self.shortcutKeycaps.toolTip =
            [NSString stringWithFormat:@"Press %@ to start or stop dictation.", tf_toggle_shortcut_display(shortcut)];
        self.toggleShortcutRecordButton.title = @"Record…";
        self.toggleShortcutClearButton.hidden = NO;
    }
}

- (void)removeShortcutMonitor {
    if (self.shortcutMonitor != nil) {
        [NSEvent removeMonitor:self.shortcutMonitor];
        self.shortcutMonitor = nil;
    }
}

- (void)finishToggleShortcutRecordingWithFeedback:(NSString *)feedback color:(NSColor *)color {
    self.recordingToggleShortcut = NO;
    [self removeShortcutMonitor];
    [self updateToggleShortcutDisplay];
    [self setToggleShortcutFeedback:feedback color:color];
}

- (BOOL)hasPendingEnabledPermission {
    AVAuthorizationStatus mic = [AVCaptureDevice authorizationStatusForMediaType:AVMediaTypeAudio];
    BOOL micReady = (mic == AVAuthorizationStatusAuthorized);
    BOOL modifierOn = (tf_setting_dictation_key() != TF_DICTATION_KEY_OFF);
    BOOL fnReady = tf_fn_access_ready();
    BOOL axOn = tf_setting_auto_paste();
    BOOL axFullReady = (tf_auto_paste_access_ready() && tf_auto_paste_ax_trusted());
    return !micReady || (modifierOn && !fnReady) || (axOn && !axFullReady);
}

- (void)resetPermissionPollBudget {
    self.permissionPollRemaining = kTFPermissionPollMaxTicks;
}

- (void)stopPermissionPolling {
    if (self.permissionPollTimer != nil) {
        [self.permissionPollTimer invalidate];
        self.permissionPollTimer = nil;
    }
}

- (void)schedulePermissionPollingIfNeeded {
    BOOL shouldPoll = (self.isWindowLoaded &&
                       self.window.isVisible &&
                       self.permissionPollRemaining > 0 &&
                       ([self hasPendingEnabledPermission] || self.permissionsExpanded));
    if (!shouldPoll) {
        [self stopPermissionPolling];
        return;
    }
    if (self.permissionPollTimer != nil) return;
    __weak TFSettingsController *weakSelf = self;
    NSTimer *timer = [NSTimer timerWithTimeInterval:kTFPermissionPollInterval
                                            repeats:YES
                                              block:^(NSTimer * _Nonnull t) {
        (void)t;
        [weakSelf permissionPollTick];
    }];
    [[NSRunLoop mainRunLoop] addTimer:timer forMode:NSRunLoopCommonModes];
    self.permissionPollTimer = timer;
}

- (void)permissionPollTick {
    if (!self.isWindowLoaded || !self.window.isVisible || self.permissionPollRemaining <= 0) {
        [self stopPermissionPolling];
        return;
    }
    self.permissionPollRemaining--;
    [self refreshPermissions];
    if (self.permissionPollRemaining <= 0) {
        [self stopPermissionPolling];
    }
}

- (void)handleAppDidBecomeActive {
    [self resetPermissionPollBudget];
    [self refreshLaunchAtLogin];
    [self refreshDuplicateWarning];
}

- (void)windowDidBecomeKey:(NSNotification *)n {
    [super windowDidBecomeKey:n];
    [self resetPermissionPollBudget];
    [self schedulePermissionPollingIfNeeded];
}

- (void)windowWillClose:(NSNotification *)n {
    (void)n;
    [self stopPermissionPolling];
    if (self.recordingToggleShortcut) {
        self.recordingToggleShortcut = NO;
    }
    [self removeShortcutMonitor];
}

- (void)setPermissionsExpanded:(BOOL)expanded animated:(BOOL)animated {
    _permissionsExpanded = expanded;
    self.permissionsDisclosureButton.state = expanded ? NSControlStateValueOn : NSControlStateValueOff;
    [self.permissionsDisclosureButton setAccessibilityValue:(expanded ? @"Expanded" : @"Collapsed")];
    self.permissionsDetailView.hidden = !expanded;
    if (expanded) {
        [self resetPermissionPollBudget];
        [self refreshPermissions];
    } else {
        [self schedulePermissionPollingIfNeeded];
    }
    [self updateWindowHeightAnimated:animated];
}

- (void)togglePermissionsDisclosure:(id _Nullable)sender {
    (void)sender;
    [self setPermissionsExpanded:!self.permissionsExpanded animated:YES];
}

- (void)refreshPermissions {
    AVAuthorizationStatus mic = [AVCaptureDevice authorizationStatusForMediaType:AVMediaTypeAudio];
    BOOL denied = tf_mic_denied(mic);
    BOOL micReady = (mic == AVAuthorizationStatusAuthorized);
    NSString *mt = micReady ? @"Allowed"
                 : (mic == AVAuthorizationStatusNotDetermined) ? @"Not allowed"
                 : (mic == AVAuthorizationStatusDenied) ? @"Denied"
                 : @"Restricted";
    tf_set_dot(self.micDot,
               micReady ? @"checkmark.circle.fill" : denied ? @"exclamationmark.triangle.fill" : @"circle.dashed",
               micReady ? [NSColor systemGreenColor] : denied ? [NSColor systemOrangeColor] : [NSColor secondaryLabelColor],
               10.0, mt);
    self.micStatus.stringValue = mt;
    self.micBtn.title = denied ? @"Open Settings…" : @"Allow…";
    self.micBtn.hidden = micReady;

    BOOL fnReady = tf_fn_access_ready();
    BOOL fnListenGranted = tf_fn_listen_access_granted();
    uint32_t dictationKey = tf_setting_dictation_key();
    BOOL fnOn = (dictationKey != TF_DICTATION_KEY_OFF);
    NSString *keyName = tf_dictation_key_name_string(dictationKey);
    NSString *ft = !fnOn ? @"Off"
                 : fnReady ? @"Ready"
                 : fnListenGranted ? @"Listener inactive"
                 : @"Blocked";
    tf_set_dot(self.fnDot,
               fnReady ? @"checkmark.circle.fill" : fnOn ? @"exclamationmark.circle.fill" : @"circle.dashed",
               fnReady ? [NSColor systemGreenColor] : fnOn ? [NSColor systemOrangeColor] : [NSColor secondaryLabelColor],
               10.0, ft);
    self.fnStatus.stringValue = ft;
    self.fnStatus.toolTip = fnOn
        ? [NSString stringWithFormat:@"Input Monitoring is required for %@.", keyName]
        : @"Input Monitoring is not required while the dictation key is Off.";
    self.fnBtn.title = fnListenGranted ? @"Retry" : @"Repair…";
    self.fnBtn.hidden = (fnReady || !fnOn);
    [self.fnBtn setAccessibilityLabel:fnOn
        ? [NSString stringWithFormat:@"Repair Input Monitoring for %@", keyName]
        : @"Repair Input Monitoring"];

    BOOL postReady = tf_auto_paste_access_ready();
    BOOL axTrusted = tf_auto_paste_ax_trusted();
    BOOL axOn = tf_setting_auto_paste();
    BOOL axFullReady = (postReady && axTrusted);
    NSString *at = !axOn ? @"Off"
                 : axFullReady ? @"Ready"
                 : postReady ? @"Focus check off"
                 : axTrusted ? @"Event post blocked"
                 : @"Blocked";
    tf_set_dot(self.axDot,
               axFullReady ? @"checkmark.circle.fill" : postReady ? @"exclamationmark.circle.fill" : axOn ? @"exclamationmark.circle.fill" : @"circle.dashed",
               axFullReady ? [NSColor systemGreenColor] : axOn ? [NSColor systemOrangeColor] : [NSColor secondaryLabelColor],
               10.0, at);
    self.axStatus.stringValue = at;
    self.axBtn.title = postReady ? @"Focus Check…" : @"Repair…";
    self.axBtn.hidden = (axFullReady || !axOn);

    NSInteger attentionCount = 0;
    BOOL anyWarning = NO;
    NSInteger singleKind = 0; // 1 = mic, 2 = fn, 3 = ax
    NSString *singleName = nil;
    if (!micReady) {
        attentionCount++;
        singleKind = 1;
        singleName = @"Microphone";
        if (denied) anyWarning = YES;
    }
    if (fnOn && !fnReady) {
        attentionCount++;
        singleKind = 2;
        singleName = @"Input Monitoring";
        anyWarning = YES;
    }
    if (axOn && !axFullReady) {
        attentionCount++;
        singleKind = 3;
        singleName = @"Accessibility";
        anyWarning = YES;
    }
    self.singleMissingPermissionKind = (attentionCount == 1) ? singleKind : 0;

    BOOL allThreeGranted = (micReady && fnReady && axFullReady);
    NSString *summary = nil;
    if (attentionCount == 0) {
        summary = allThreeGranted ? @"All permissions granted" : @"Ready";
    } else if (attentionCount == 1) {
        summary = [NSString stringWithFormat:@"%@ permission required", singleName];
    } else {
        summary = [NSString stringWithFormat:@"%ld permissions required", (long)attentionCount];
    }
    tf_set_dot(self.permissionsSummaryDot,
               attentionCount == 0 ? @"checkmark.circle.fill" : anyWarning ? @"exclamationmark.triangle.fill" : @"circle.dashed",
               attentionCount == 0 ? [NSColor systemGreenColor] : anyWarning ? [NSColor systemOrangeColor] : [NSColor secondaryLabelColor],
               10.0, summary);
    self.permissionsSummaryLabel.stringValue = summary;
    self.permissionsSummaryLabel.textColor = (attentionCount == 0) ? [NSColor labelColor] : (anyWarning ? [NSColor systemOrangeColor] : [NSColor labelColor]);
    self.permissionsFixButton.hidden = (attentionCount == 0);
    if (attentionCount == 1) {
        [self.permissionsFixButton setAccessibilityLabel:[NSString stringWithFormat:@"Fix %@ permission", singleName]];
    } else {
        [self.permissionsFixButton setAccessibilityLabel:@"Fix missing permissions"];
    }
    [self.permissionsDisclosureButton setAccessibilityValue:[NSString stringWithFormat:@"%@, %@", summary, self.permissionsExpanded ? @"Expanded" : @"Collapsed"]];

    NSString *path = tf_running_app_path();
    self.appPathLabel.stringValue = path;
    self.appPathLabel.toolTip = path;
    self.appHelperView.hidden = !((fnOn && !fnReady) || (axOn && !axFullReady));
    self.permissionsDetailView.hidden = !self.permissionsExpanded;
    [self updateWindowHeightAnimated:NO];
    [self schedulePermissionPollingIfNeeded];
}

- (void)fixPermissionsClicked:(id _Nullable)sender {
    NSInteger kind = self.singleMissingPermissionKind;
    if (!self.permissionsExpanded) {
        [self setPermissionsExpanded:YES animated:YES];
    }
    if (kind == 1) {
        [self requestMicAccess:sender];
    } else if (kind == 2) {
        [self requestFnAccess:sender];
    } else if (kind == 3) {
        [self requestAccessibility:sender];
    }
}

- (void)refreshLiveStatus {
    self.lastCopyButton.enabled = tf_has_last_transcript();
    tf_style_toggle(self.toggleButton, gLastStatus);
    if (gLastStatus == TF_READY) {
        if (!self.showingTransientStatus) {
            self.liveStatusLabel.stringValue = @"";
            self.liveStatusLabel.toolTip = nil;
            self.liveStatusLabel.hidden = YES;
        }
        return;
    }
    self.showingTransientStatus = NO;
    NSString *text = @"";
    NSColor *color = [NSColor secondaryLabelColor];
    if (gLastStatus == TF_STARTING) {
        // Button already shows "Starting…"; only surface extra detail when present.
        text = gLastDetail;
    } else if (gLastStatus == TF_RECORDING) {
        text = (gLastDetail.length > 0) ? gLastDetail : @"Listening…";
        color = [NSColor systemRedColor];
    } else if (gLastStatus == TF_TRANSCRIBING) {
        // Button already shows "Transcribing…"; only surface extra detail when present.
        text = gLastDetail;
        color = [NSColor systemBlueColor];
    } else if (gLastStatus == TF_EMPTY) {
        text = (gLastDetail.length > 0) ? gLastDetail : @"No speech detected";
    } else if (gLastStatus == TF_DONE) {
        text = (gLastDetail.length > 0) ? gLastDetail : @"Done";
        color = [NSColor systemGreenColor];
    } else if (gLastStatus == TF_MICROPHONE_ERROR || gLastStatus == TF_RECOGNITION_ERROR || gLastStatus == TF_HOTKEY_ERROR) {
        // Show the specific error detail once without repeating the generic title.
        text = (gLastDetail.length > 0) ? gLastDetail : tf_status_title(gLastStatus);
        color = [NSColor systemOrangeColor];
    }
    self.liveStatusLabel.stringValue = text;
    self.liveStatusLabel.textColor = color;
    self.liveStatusLabel.toolTip = (text.length > 0) ? text : nil;
    self.liveStatusLabel.hidden = (text.length == 0);
}

- (void)copyLastTranscriptClicked:(id _Nullable)sender {
    (void)sender;
    if (!tf_has_last_transcript()) {
        [self refreshDictationControls];
        return;
    }
    BOOL ok = tf_copy_last_transcript();
    [self refreshDictationControls];
    if (ok) {
        [self showTransientStatus:@"Copied — press ⌘V." color:[NSColor systemGreenColor]];
    } else {
        [self showTransientStatus:@"Copy failed — could not copy last transcript." color:[NSColor systemOrangeColor]];
    }
}

- (void)showTransientStatus:(NSString *)text color:(NSColor *)color {
    uint64_t seq = ++self.transientStatusSeq;
    self.showingTransientStatus = YES;
    self.liveStatusLabel.stringValue = text;
    self.liveStatusLabel.textColor = color;
    self.liveStatusLabel.toolTip = text;
    self.liveStatusLabel.hidden = NO;
    __weak TFSettingsController *weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        TFSettingsController *s = weakSelf;
        if (s == nil || s.transientStatusSeq != seq) return;
        s.showingTransientStatus = NO;
        [s refreshLiveStatus];
    });
}

- (void)dictationKeyChanged:(NSPopUpButton *)sender {
    uint32_t key = tf_dictation_key_from_pref(tf_popup_value(sender).UTF8String);
    tf_set_pref_dictation_key(key);
    if (key != TF_DICTATION_KEY_OFF && !tf_fn_access_ready()) {
        tf_request_fn_access();
        [self resetPermissionPollBudget];
        [self refreshPermissions];
    }
}

- (void)doubleTapToggled:(NSSwitch *)sender {
    BOOL on = (sender.state == NSControlStateValueOn);
    tf_set_pref_double_tap(on);
}

- (void)soundEffectsToggled:(NSSwitch *)sender {
    BOOL on = (sender.state == NSControlStateValueOn);
    tf_set_pref_sound_effects(on);
}

- (void)toggleShortcutRecordClicked:(id _Nullable)sender {
    (void)sender;
    if (self.recordingToggleShortcut) {
        [self finishToggleShortcutRecordingWithFeedback:@"Recording cancelled."
                                                    color:[NSColor secondaryLabelColor]];
        return;
    }
    self.recordingToggleShortcut = YES;
    [self updateToggleShortcutDisplay];
    [self setToggleShortcutFeedback:@"Press a shortcut with ⌃⌥⇧⌘ or a function key. Press Esc to cancel."
                                color:[NSColor secondaryLabelColor]];
    __weak TFSettingsController *weakSelf = self;
    self.shortcutMonitor = [NSEvent addLocalMonitorForEventsMatchingMask:(NSEventMaskKeyDown | NSEventMaskFlagsChanged)
                                                                  handler:^NSEvent * _Nullable(NSEvent *event) {
        TFSettingsController *s = weakSelf;
        if (s == nil || !s.recordingToggleShortcut) {
            return event;
        }
        if (event.type == NSEventTypeKeyDown) {
            uint32_t mods = tf_carbon_modifiers_from_cocoa(event.modifierFlags);
            [s handleToggleShortcutKeyCode:(int32_t)event.keyCode carbonModifiers:mods];
            return nil;
        }
        return nil;
    }];
}

- (void)toggleShortcutClearClicked:(id _Nullable)sender {
    (void)sender;
    if (self.recordingToggleShortcut) {
        self.recordingToggleShortcut = NO;
        [self removeShortcutMonitor];
    }
    NSString *error = nil;
    if (!tf_toggle_shortcut_try_register(-1, 0, &error)) {
        [self updateToggleShortcutDisplay];
        [self setToggleShortcutFeedback:(error.length > 0 ? error : @"Could not clear toggle shortcut.")
                                    color:[NSColor systemOrangeColor]];
        return;
    }
    tf_set_pref_toggle_shortcut(tf_toggle_shortcut_none());
    [self updateToggleShortcutDisplay];
    [self setToggleShortcutFeedback:@"Toggle shortcut cleared." color:[NSColor secondaryLabelColor]];
}

- (BOOL)handleToggleShortcutKeyCode:(int32_t)keycode carbonModifiers:(uint32_t)modifiers {
    if (!self.recordingToggleShortcut) {
        return NO;
    }
    if (keycode == kVK_Escape) {
        [self finishToggleShortcutRecordingWithFeedback:@"Recording cancelled."
                                                    color:[NSColor secondaryLabelColor]];
        return YES;
    }
    TinyFlowToggleShortcut candidate = { keycode, modifiers };
    if (!tf_toggle_shortcut_is_valid(candidate)) {
        [self setToggleShortcutFeedback:@"Add ⌃⌥⇧⌘ or use a function key."
                                    color:[NSColor systemOrangeColor]];
        return YES;
    }
    TinyFlowToggleShortcut previous = tf_setting_toggle_shortcut();
    NSString *error = nil;
    if (!tf_toggle_shortcut_try_register(candidate.keycode, candidate.modifiers, &error)) {
        tf_set_pref_toggle_shortcut(previous);
        NSString *message = error.length > 0 ? error : @"Shortcut unavailable. Choose another.";
        [self finishToggleShortcutRecordingWithFeedback:message color:[NSColor systemOrangeColor]];
        return YES;
    }
    tf_set_pref_toggle_shortcut(candidate);
    [self finishToggleShortcutRecordingWithFeedback:
        [NSString stringWithFormat:@"Toggle shortcut set to %@.", tf_toggle_shortcut_display(candidate)]
                                                color:[NSColor secondaryLabelColor]];
    return YES;
}

- (void)autoPasteToggled:(NSSwitch *)sender {
    BOOL on = (sender.state == NSControlStateValueOn);
    tf_set_pref_auto_paste(on);
    if (on && !tf_auto_paste_access_ready()) {
        tf_prompt_accessibility();
        [self resetPermissionPollBudget];
        [self refreshPermissions];
    }
}

- (void)launchAtLoginToggled:(NSSwitch *)sender {
    BOOL desired = (sender.state == NSControlStateValueOn);
    SMAppService *service = [SMAppService mainAppService];
    NSError *error = nil;
    BOOL ok = desired
        ? [service registerAndReturnError:&error]
        : [service unregisterAndReturnError:&error];
    SMAppServiceStatus status = service.status;
    BOOL actuallyEnabled = (status == SMAppServiceStatusEnabled);
    if (!ok || desired != actuallyEnabled) {
        self.launchAtLoginSwitch.state = actuallyEnabled ? NSControlStateValueOn : NSControlStateValueOff;
        tf_set_pref_launch_at_login(actuallyEnabled);
        NSString *message = nil;
        if (error != nil) {
            message = [NSString stringWithFormat:@"Could not %@ Launch at Login: %@",
                       desired ? @"enable" : @"disable", error.localizedDescription];
        } else if (desired && status == SMAppServiceStatusRequiresApproval) {
            message = @"Approve TinyFlow in System Settings → General → Login Items.";
        } else if (desired && status == SMAppServiceStatusNotFound) {
            message = @"Launch at Login is unavailable for this copy of TinyFlow.";
        } else {
            message = [NSString stringWithFormat:@"Could not %@ Launch at Login. Try again.",
                       desired ? @"enable" : @"disable"];
        }
        [self setLaunchAtLoginFeedback:message color:[NSColor systemOrangeColor]];
        return;
    }
    tf_set_pref_launch_at_login(desired);
    self.launchAtLoginSwitch.state = actuallyEnabled ? NSControlStateValueOn : NSControlStateValueOff;
    [self setLaunchAtLoginFeedback:(desired ? @"TinyFlow will launch at login." : @"TinyFlow will no longer launch at login.")
                             color:[NSColor secondaryLabelColor]];
}

- (void)refreshClicked:(id)sender {
    (void)sender;
    tf_input_preferences_changed();
    [self resetPermissionPollBudget];
    [self refreshMicrophones];
    [self refreshPermissions];
}

- (void)openSetup:(id)sender { (void)sender; tf_show_setup(); }

- (NSMenu *)buildMoreMenu {
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@"More"];
    menu.autoenablesItems = NO;

    NSMenuItem *setupItem = [[NSMenuItem alloc] initWithTitle:@"Guided Setup…" action:@selector(openSetup:) keyEquivalent:@""];
    setupItem.target = self;
    [menu addItem:setupItem];

    NSMenuItem *refreshItem = [[NSMenuItem alloc] initWithTitle:@"Refresh Status" action:@selector(refreshClicked:) keyEquivalent:@""];
    refreshItem.target = self;
    [menu addItem:refreshItem];

    NSMenuItem *copyItem = [[NSMenuItem alloc] initWithTitle:@"Copy Diagnostics" action:@selector(copyDiagnostics:) keyEquivalent:@""];
    copyItem.target = self;
    [menu addItem:copyItem];

    NSMenuItem *revealItem = [[NSMenuItem alloc] initWithTitle:@"Reveal Running App in Finder" action:@selector(revealAppInFinder:) keyEquivalent:@""];
    revealItem.target = self;
    [menu addItem:revealItem];

    [menu addItem:[NSMenuItem separatorItem]];

    NSMenuItem *micItem = [[NSMenuItem alloc] initWithTitle:@"Open Microphone Settings…" action:@selector(openMicSettings:) keyEquivalent:@""];
    micItem.target = self;
    [menu addItem:micItem];

    NSMenuItem *listenItem = [[NSMenuItem alloc] initWithTitle:@"Open Input Monitoring Settings…" action:@selector(openInputMonitoring:) keyEquivalent:@""];
    listenItem.target = self;
    [menu addItem:listenItem];

    NSMenuItem *axItem = [[NSMenuItem alloc] initWithTitle:@"Open Accessibility Settings…" action:@selector(openAccessibility:) keyEquivalent:@""];
    axItem.target = self;
    [menu addItem:axItem];

    [menu addItem:[NSMenuItem separatorItem]];

    NSMenuItem *relaunchItem = [[NSMenuItem alloc] initWithTitle:@"Restart TinyFlow" action:@selector(relaunchApp:) keyEquivalent:@""];
    relaunchItem.target = self;
    [menu addItem:relaunchItem];

    NSMenuItem *aboutItem = [[NSMenuItem alloc] initWithTitle:@"About TinyFlow" action:@selector(showAbout:) keyEquivalent:@""];
    aboutItem.target = self;
    [menu addItem:aboutItem];

    return menu;
}

- (void)showDiagnosticsMenu:(NSButton *)sender {
    NSMenu *menu = [self buildMoreMenu];
    [menu popUpMenuPositioningItem:nil atLocation:NSMakePoint(0.0, NSHeight(sender.bounds)) inView:sender];
}

- (void)copyDiagnostics:(id)sender {
    (void)sender;
    BOOL ok = tf_copy_diagnostics_text();
    [self showTransientStatus:(ok ? @"Copied diagnostics" : @"Copy failed")
                        color:(ok ? [NSColor secondaryLabelColor] : [NSColor systemOrangeColor])];
}

- (void)openInputMonitoring:(id)sender { (void)sender; tf_open_input_monitoring_privacy(); }
- (void)openAccessibility:(id)sender { (void)sender; tf_open_accessibility_privacy(); }

- (void)showAbout:(id)sender {
    (void)sender;
    NSString *credits = [NSString stringWithFormat:@"%@\n", tf_diagnostics_text()];
    NSAttributedString *attr = [[NSAttributedString alloc]
        initWithString:credits
            attributes:@{
                NSFontAttributeName: [NSFont monospacedSystemFontOfSize:11.0 weight:NSFontWeightRegular],
                NSForegroundColorAttributeName: [NSColor secondaryLabelColor],
            }];
    [NSApp activate];
    [NSApp orderFrontStandardAboutPanelWithOptions:@{
        NSAboutPanelOptionCredits: attr,
    }];
}

- (void)toolbarItemSelected:(NSToolbarItem *)sender {
    [self ensureTabLoaded:sender.itemIdentifier];
    [self.tabView selectTabViewItemWithIdentifier:sender.itemIdentifier];
    self.window.toolbar.selectedItemIdentifier = sender.itemIdentifier;
    if ([sender.itemIdentifier isEqualToString:kTFTabDictation]) {
        [self updateWindowHeightAnimated:YES];
    }
}

- (NSArray<NSToolbarItemIdentifier> *)toolbarAllowedItemIdentifiers:(NSToolbar *)tb { (void)tb; return @[kTFTabDictation, kTFTabVocabulary, kTFTabAgents]; }
- (NSArray<NSToolbarItemIdentifier> *)toolbarDefaultItemIdentifiers:(NSToolbar *)tb { (void)tb; return @[kTFTabDictation, kTFTabVocabulary, kTFTabAgents]; }
- (NSArray<NSToolbarItemIdentifier> *)toolbarSelectableItemIdentifiers:(NSToolbar *)tb { (void)tb; return @[kTFTabDictation, kTFTabVocabulary, kTFTabAgents]; }

- (NSToolbarItem * _Nullable)toolbar:(NSToolbar *)tb itemForItemIdentifier:(NSToolbarItemIdentifier)ident willBeInsertedIntoToolbar:(BOOL)flag {
    (void)tb; (void)flag;
    NSToolbarItem *item = [[NSToolbarItem alloc] initWithItemIdentifier:ident];
    item.target = self;
    item.action = @selector(toolbarItemSelected:);
    if ([ident isEqualToString:kTFTabDictation]) {
        item.label = @"Dictation";
        item.image = [NSImage imageWithSystemSymbolName:@"waveform" accessibilityDescription:@"Dictation"];
    } else if ([ident isEqualToString:kTFTabVocabulary]) {
        item.label = @"Vocabulary";
        item.image = [NSImage imageWithSystemSymbolName:@"text.book.closed" accessibilityDescription:@"Vocabulary"];
    } else if ([ident isEqualToString:kTFTabAgents]) {
        item.label = @"Integrations";
        item.image = [NSImage imageWithSystemSymbolName:@"bolt.horizontal" accessibilityDescription:@"Integrations"];
    } else {
        return nil;
    }
    return item;
}

@end

#pragma mark - Guided Setup and Practice

typedef NS_ENUM(NSInteger, TFSetupStep) {
    TFSetupModel,
    TFSetupMicrophone,
    TFSetupPractice,
    TFSetupAutoPaste,
    TFSetupFn,
    TFSetupFinish,
    TFSetupStepCount,
};

@interface TFSetupController : TFManagedWindowController
@property (nonatomic, assign) TFSetupStep step;
@property (nonatomic, assign) BOOL practiceSucceeded;
@property (nonatomic, assign) uint64_t practiceCapture;
@property (nonatomic, strong) NSView *stepHost;
@property (nonatomic, strong) NSArray<NSView *> *pages;
@property (nonatomic, strong) NSTextField *stepLabel, *stepHeading;
@property (nonatomic, strong) NSProgressIndicator *progressIndicator;
@property (nonatomic, strong) NSButton *backButton, *nextButton, *skipButton;
@property (nonatomic, strong) NSTextField *micStatus, *fnStatus, *fnInstructions, *pasteIntro, *pasteStatus;
@property (nonatomic, strong) NSButton *micButton, *fnButton, *pasteButton;
@property (nonatomic, strong) NSView *micRepair, *fnRepair, *pasteRepair;
@property (nonatomic, strong) NSButton *fnRepairToggle, *pasteRepairToggle;
@property (nonatomic, assign) BOOL fnRepairExpanded, pasteRepairExpanded;
@property (nonatomic, strong) NSTextField *practiceStatus, *practiceHelp;
@property (nonatomic, strong) TFPlaceholderTextView *practiceView;
@property (nonatomic, strong) NSTextField *finishStatus, *finishShortcut, *finishOutput;
- (void)beginSetup;
- (void)appendPracticeTranscript:(NSString *)transcript;
@end

@implementation TFSetupController

- (instancetype)init {
    NSWindow *w = [[NSWindow alloc] initWithContentRect:NSMakeRect(0.0, 0.0, 520.0, 380.0)
                                              styleMask:(NSWindowStyleMaskTitled | NSWindowStyleMaskClosable)
                                                backing:NSBackingStoreBuffered defer:YES];
    w.title = @"TinyFlow Setup";
    w.releasedWhenClosed = NO;

    self = [super initWithWindow:w];
    if (self == nil) return nil;
    w.delegate = self;
    [self buildUI];
    [self installSharedObservers];
    return self;
}

- (NSButton *)button:(NSString *)title action:(SEL)action {
    NSButton *button = [NSButton buttonWithTitle:title target:self action:action];
    [button setContentHuggingPriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationHorizontal];
    return button;
}

- (NSView *)pageWithViews:(NSArray<NSView *> *)views {
    NSStackView *page = tf_vstack(views, 10.0);
    for (NSView *view in views) {
        if (![view isKindOfClass:NSButton.class]) {
            [view.widthAnchor constraintEqualToAnchor:page.widthAnchor].active = YES;
        }
    }
    return page;
}

- (NSButton *)repairToggleWithAction:(SEL)action label:(NSString *)label {
    NSButton *toggle = [NSButton buttonWithTitle:@"Troubleshooting" target:self action:action];
    toggle.translatesAutoresizingMaskIntoConstraints = NO;
    toggle.bordered = NO;
    toggle.buttonType = NSButtonTypeToggle;
    toggle.imagePosition = NSImageLeading;
    toggle.font = [NSFont systemFontOfSize:[NSFont smallSystemFontSize]];
    toggle.contentTintColor = [NSColor secondaryLabelColor];
    toggle.image = tf_symbol(@"chevron.right", 10.0, NSFontWeightSemibold, nil);
    toggle.state = NSControlStateValueOff;
    [toggle setContentHuggingPriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationHorizontal];
    [toggle setAccessibilityLabel:label];
    [toggle setAccessibilityValue:@"Collapsed"];
    return toggle;
}

- (NSView *)repairHelp:(NSString *)text openSettings:(SEL _Nullable)action includePath:(BOOL)includePath {
    NSButton *reveal = [self button:@"Reveal TinyFlow in Finder" action:@selector(revealAppInFinder:)];
    NSView *actions = action == NULL ? reveal : tf_hstack(@[
        [self button:@"Open System Settings…" action:action], reveal,
    ], 8.0);
    NSArray<NSView *> *rows = includePath
        ? @[tf_caption(text), tf_path_label(tf_running_app_path()), actions]
        : @[tf_caption(text), actions];
    NSStackView *help = tf_vstack(rows, 4.0);
    for (NSView *view in help.arrangedSubviews) {
        if (![view isKindOfClass:NSButton.class]) {
            [view.widthAnchor constraintEqualToAnchor:help.widthAnchor].active = YES;
        }
    }
    return help;
}

- (NSView *)repairHelp:(NSString *)text openSettings:(SEL _Nullable)action {
    return [self repairHelp:text openSettings:action includePath:YES];
}

- (NSView *)modelPage {
    NSView *languagePicker = [self makeLanguagePicker];
    return [self pageWithViews:@[
        tf_caption(@"TinyFlow needs a speech model before it can dictate. Download it once; speech is transcribed on this Mac and works offline afterward."),
        tf_caption(@"Recognition language"), languagePicker,
        tf_caption(@"You can change the language later in Settings."),
    ]];
}

- (NSView *)microphonePage {
    self.microphonePopup = [self makeMicrophonePopup];
    self.micStatus = tf_caption(@"");
    self.micButton = [self button:@"Allow Microphone…" action:@selector(requestMicAccess:)];
    self.micRepair = [self repairHelp:@"In Microphone settings, turn on TinyFlow. Match the running app below if you have more than one copy." openSettings:NULL];
    return [self pageWithViews:@[
        tf_caption(@"TinyFlow needs microphone access to hear you. Speech is transcribed on this Mac."),
        tf_hstack(@[tf_caption(@"Input device"), self.microphonePopup], 8.0),
        self.micStatus, self.micButton, self.micRepair,
    ]];
}

- (NSView *)fnPage {
    self.fnInstructions = tf_caption(@"");
    self.fnStatus = tf_caption(@"");
    self.fnButton = [self button:@"Allow Shortcut…" action:@selector(requestFnAccess:)];
    self.fnRepairToggle = [self repairToggleWithAction:@selector(toggleFnRepair:) label:@"Input Monitoring troubleshooting"];
    self.fnRepair = [self repairHelp:@"In Input Monitoring, turn on this copy of TinyFlow. If an old entry is already on, remove it and use + to add the running app."
                        openSettings:@selector(openInputMonitoring:)
                         includePath:NO];
    self.fnRepair.hidden = YES;
    return [self pageWithViews:@[
        self.fnInstructions, self.fnStatus, self.fnButton, self.fnRepairToggle, self.fnRepair,
    ]];
}

- (NSView *)pastePage {
    self.pasteIntro = tf_caption(@"Auto-paste inserts the transcript at your cursor. macOS uses Accessibility for paste permission and focus checks.");
    self.pasteStatus = tf_caption(@"");
    self.pasteButton = [self button:@"Allow Auto-Paste…" action:@selector(requestAccessibility:)];
    self.pasteRepairToggle = [self repairToggleWithAction:@selector(togglePasteRepair:) label:@"Accessibility troubleshooting"];
    self.pasteRepair = [self repairHelp:@"In Accessibility settings, turn on this copy of TinyFlow. If an old entry is already on, remove it and use + to add the running app."
                           openSettings:@selector(openAccessibility:)
                            includePath:NO];
    self.pasteRepair.hidden = YES;
    return [self pageWithViews:@[
        self.pasteIntro,
        self.pasteStatus, self.pasteButton, self.pasteRepairToggle, self.pasteRepair,
    ]];
}

- (NSView *)practicePage {
    self.practiceStatus = tf_caption(@"");
    self.practiceHelp = tf_caption(@"");
    self.toggleButton = [self button:@"Start Dictation" action:@selector(toggleDictation:)];

    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSZeroRect];
    scroll.borderType = NSBezelBorder;
    scroll.hasVerticalScroller = YES;
    scroll.autohidesScrollers = YES;
    [scroll.heightAnchor constraintEqualToConstant:68.0].active = YES;

    self.practiceView = [[TFPlaceholderTextView alloc] initWithFrame:NSMakeRect(0.0, 0.0, 470.0, 68.0)];
    self.practiceView.verticallyResizable = YES;
    self.practiceView.horizontallyResizable = NO;
    self.practiceView.autoresizingMask = NSViewWidthSizable;
    self.practiceView.textContainer.widthTracksTextView = YES;
    self.practiceView.textContainerInset = NSMakeSize(8.0, 8.0);
    self.practiceView.font = [NSFont systemFontOfSize:13.0];
    self.practiceView.editable = NO;
    self.practiceView.richText = NO;
    self.practiceView.placeholderText = @"Your practice transcript appears here.";
    [self.practiceView setAccessibilityLabel:@"Practice transcript"];
    scroll.documentView = self.practiceView;

    return [self pageWithViews:@[
        self.practiceHelp,
        tf_hstack(@[self.toggleButton, self.practiceStatus], 8.0), scroll,
    ]];
}

- (NSView *)finishPage {
    self.finishStatus = tf_caption(@"");
    self.finishShortcut = tf_caption(@"");
    self.finishOutput = tf_caption(@"");
    return [self pageWithViews:@[
        self.finishStatus, self.finishShortcut, self.finishOutput,
        tf_caption(@"To return here, open TinyFlow Settings and choose Practice."),
    ]];
}

- (void)buildUI {
    self.stepLabel = tf_caption(@"");
    self.stepHeading = tf_label(@"", [NSFont systemFontOfSize:19.0 weight:NSFontWeightSemibold], NSColor.labelColor);
    self.progressIndicator = [[NSProgressIndicator alloc] initWithFrame:NSZeroRect];
    self.progressIndicator.translatesAutoresizingMaskIntoConstraints = NO;
    self.progressIndicator.indeterminate = NO;
    self.progressIndicator.minValue = 0.0;
    self.progressIndicator.maxValue = (double)TFSetupStepCount;
    self.progressIndicator.controlSize = NSControlSizeSmall;
    self.progressIndicator.displayedWhenStopped = YES;
    [self.progressIndicator setAccessibilityLabel:@"Setup progress"];
    NSStackView *header = tf_vstack(@[self.stepLabel, self.stepHeading, self.progressIndicator], 6.0);
    [self.progressIndicator.widthAnchor constraintEqualToAnchor:header.widthAnchor].active = YES;
    self.stepHost = [[NSView alloc] initWithFrame:NSZeroRect];
    [self.stepHost setContentHuggingPriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationVertical];
    self.pages = @[[self modelPage], [self microphonePage], [self practicePage], [self pastePage], [self fnPage], [self finishPage]];

    self.skipButton = [self button:@"Skip Setup" action:@selector(finishSetup:)];
    self.backButton = [self button:@"Back" action:@selector(previousStep:)];
    self.nextButton = [self button:@"Continue" action:@selector(nextStep:)];
    self.nextButton.keyEquivalent = @"\r";
    NSView *spacer = [[NSView alloc] initWithFrame:NSZeroRect];
    NSStackView *footer = tf_hstack(@[self.skipButton, spacer, self.backButton, self.nextButton], 8.0);
    NSStackView *root = tf_vstack(@[header, tf_separator(), self.stepHost, tf_separator(), footer], 12.0);
    for (NSView *view in root.arrangedSubviews) {
        [view.widthAnchor constraintEqualToAnchor:root.widthAnchor].active = YES;
    }
    tf_pin_edges(root, self.window.contentView, NSEdgeInsetsMake(18.0, 22.0, 16.0, 22.0));
}

- (void)beginSetup {
    self.practiceView.string = @"";
    self.practiceSucceeded = NO;
    self.practiceCapture = 0;
    self.fnRepairExpanded = NO;
    self.pasteRepairExpanded = NO;
    TFSetupStep start = tf_model_url_for_language(tf_setting_language()) != nil
        ? TFSetupMicrophone : TFSetupModel;
    [self showStep:start];
    [self refreshAll];
}

- (void)showStep:(TFSetupStep)step {
    if (self.step != step) {
        // A result captured on a step the user left must stay isolated.
        gSetupCaptureToken++;
        self.practiceCapture = 0;
    }
    self.step = step;
    [self.stepHost.subviews makeObjectsPerformSelector:@selector(removeFromSuperview)];
    NSView *page = self.pages[step];
    page.translatesAutoresizingMaskIntoConstraints = NO;
    [self.stepHost addSubview:page];
    [NSLayoutConstraint activateConstraints:@[
        [page.topAnchor constraintEqualToAnchor:self.stepHost.topAnchor],
        [page.leadingAnchor constraintEqualToAnchor:self.stepHost.leadingAnchor],
        [page.trailingAnchor constraintEqualToAnchor:self.stepHost.trailingAnchor],
        [page.bottomAnchor constraintLessThanOrEqualToAnchor:self.stepHost.bottomAnchor],
    ]];

    uint32_t setupKey = tf_setting_dictation_key();
    NSString *keyHeading = (setupKey == TF_DICTATION_KEY_OFF)
        ? @"Set up dictation key"
        : [NSString stringWithFormat:@"Set up %@", tf_dictation_key_name_string(setupKey)];
    NSArray<NSString *> *headings = @[@"Download the speech model", @"Connect your microphone",
                                     @"Try dictation", @"Set up Auto-Paste",
                                     keyHeading, @"Start using TinyFlow"];
    self.stepHeading.stringValue = headings[step];
    self.stepLabel.stringValue = [NSString stringWithFormat:@"Step %ld of %ld", (long)step + 1, (long)TFSetupStepCount];
    self.progressIndicator.doubleValue = (double)(step + 1);
    self.progressIndicator.toolTip = self.stepLabel.stringValue;
    self.backButton.enabled = step > TFSetupModel;
    self.skipButton.hidden = step == TFSetupFinish;
    self.skipButton.enabled = step != TFSetupModel;
    self.nextButton.enabled = YES;
    if (step == TFSetupModel) [self refreshLanguageControls:YES];
    [self refreshPermissions];
}

- (void)previousStep:(id _Nullable)sender {
    (void)sender;
    if (self.step > TFSetupModel) [self showStep:self.step - 1];
}

- (void)nextStep:(id _Nullable)sender {
    (void)sender;
    if (self.step == TFSetupModel && !tf_selected_model_ready()) return;
    if (self.step < TFSetupFinish) [self showStep:self.step + 1];
    else [self finishSetup:nil];
}

- (void)refreshPermissions {
    AVAuthorizationStatus mic = [AVCaptureDevice authorizationStatusForMediaType:AVMediaTypeAudio];
    BOOL micReady = mic == AVAuthorizationStatusAuthorized;
    uint32_t dictationKey = tf_setting_dictation_key();
    BOOL fnOn = (dictationKey != TF_DICTATION_KEY_OFF);
    NSString *keyName = tf_dictation_key_name_string(dictationKey);
    BOOL doubleTapEnabled = tf_setting_double_tap_enabled();
    BOOL fnReady = fnOn && tf_fn_access_ready();
    BOOL fnAllowed = fnOn && tf_fn_listen_access_granted();
    BOOL pasteOn = tf_setting_auto_paste();
    BOOL postReady = pasteOn && tf_auto_paste_access_ready();
    BOOL axTrusted = pasteOn && tf_auto_paste_ax_trusted();
    TinyFlowToggleShortcut toggleShortcut = tf_setting_toggle_shortcut();
    BOOL toggleSet = !tf_toggle_shortcut_is_none(toggleShortcut);
    BOOL toggleReady = toggleSet && tf_toggle_shortcut_registered();
    NSString *toggleDisplay = toggleReady ? tf_toggle_shortcut_display(toggleShortcut) : @"";

    self.micStatus.stringValue = micReady ? @"Microphone access allowed."
        : mic == AVAuthorizationStatusNotDetermined ? @"Choose Allow Microphone, then allow access in the macOS prompt."
        : mic == AVAuthorizationStatusRestricted ? @"macOS has restricted microphone access."
        : @"Microphone access is blocked.";
    self.micButton.title = tf_mic_denied(mic) ? @"Open Microphone Settings…" : @"Allow Microphone…";
    self.micButton.hidden = micReady;
    self.micRepair.hidden = !tf_mic_denied(mic);

    if (!fnOn) {
        self.fnInstructions.stringValue = @"Dictation key is off in TinyFlow Settings. Choose Right Option (or another key) there to use hold-to-talk and double-tap.";
    } else if (doubleTapEnabled) {
        self.fnInstructions.stringValue = [NSString stringWithFormat:
            @"Hold %@ to speak and release it to transcribe. Double-tap %@ to start or stop. macOS requires Input Monitoring for this shortcut.",
            keyName, keyName];
    } else {
        self.fnInstructions.stringValue = [NSString stringWithFormat:
            @"Hold %@ to speak and release it to transcribe. macOS requires Input Monitoring for this shortcut.",
            keyName];
    }

    BOOL fnNeedsAttention = fnOn && !fnReady;
    if (!fnNeedsAttention) self.fnRepairExpanded = NO;
    self.fnStatus.stringValue = !fnOn ? @"Dictation key is off in TinyFlow Settings."
        : fnReady ? [NSString stringWithFormat:@"Ready. TinyFlow can detect %@.", keyName]
        : fnAllowed ? @"Input Monitoring is allowed. Retry the shortcut or reopen TinyFlow."
        : [NSString stringWithFormat:@"Input Monitoring is required to detect %@.", keyName];
    self.fnButton.title = fnAllowed
        ? [NSString stringWithFormat:@"Retry %@ Shortcut", keyName]
        : [NSString stringWithFormat:@"Allow %@ Shortcut…", keyName];
    self.fnButton.hidden = !fnNeedsAttention;
    self.fnRepairToggle.hidden = !fnNeedsAttention;
    self.fnRepairToggle.state = self.fnRepairExpanded ? NSControlStateValueOn : NSControlStateValueOff;
    self.fnRepairToggle.image = tf_symbol(self.fnRepairExpanded ? @"chevron.down" : @"chevron.right", 10.0, NSFontWeightSemibold, nil);
    [self.fnRepairToggle setAccessibilityValue:self.fnRepairExpanded ? @"Expanded" : @"Collapsed"];
    self.fnRepair.hidden = !fnNeedsAttention || !self.fnRepairExpanded;

    BOOL pasteNeedsAttention = pasteOn && !(postReady && axTrusted);
    if (!pasteNeedsAttention) self.pasteRepairExpanded = NO;
    self.pasteIntro.stringValue = self.practiceSucceeded
        ? @"Your practice transcript came through. Enable Auto-Paste to insert transcripts at your cursor."
        : @"Auto-paste inserts the transcript at your cursor. macOS uses Accessibility for paste permission and focus checks.";
    self.pasteStatus.stringValue = !pasteOn ? @"Auto-Paste is off in TinyFlow Settings."
        : postReady && axTrusted ? @"Ready. TinyFlow can paste and verify the focused field."
        : postReady ? @"Auto-Paste is ready. Allow Accessibility to enable focus checks."
        : axTrusted ? @"macOS trusts TinyFlow for focus checks. Re-add it to allow paste events."
        : @"Accessibility is required to send paste events.";
    self.pasteButton.title = postReady ? @"Allow Focus Checks…" : @"Allow Auto-Paste…";
    self.pasteButton.hidden = !pasteNeedsAttention;
    self.pasteRepairToggle.hidden = !pasteNeedsAttention;
    self.pasteRepairToggle.state = self.pasteRepairExpanded ? NSControlStateValueOn : NSControlStateValueOff;
    self.pasteRepairToggle.image = tf_symbol(self.pasteRepairExpanded ? @"chevron.down" : @"chevron.right", 10.0, NSFontWeightSemibold, nil);
    [self.pasteRepairToggle setAccessibilityValue:self.pasteRepairExpanded ? @"Expanded" : @"Collapsed"];
    self.pasteRepair.hidden = !pasteNeedsAttention || !self.pasteRepairExpanded;

    if (!micReady) {
        self.practiceHelp.stringValue = @"Go back to allow microphone access before trying dictation. You can also finish setup and return later.";
    } else if (fnReady) {
        self.practiceHelp.stringValue = doubleTapEnabled
            ? [NSString stringWithFormat:@"Click Start Dictation, or hold or double-tap %@. Press Esc to cancel. Your transcript stays in this window.", keyName]
            : [NSString stringWithFormat:@"Click Start Dictation, or hold %@. Press Esc to cancel. Your transcript stays in this window.", keyName];
    } else if (toggleReady) {
        self.practiceHelp.stringValue = [NSString stringWithFormat:@"Click Start Dictation or press %@. Press Esc to cancel. Your transcript stays in this window.", toggleDisplay];
    } else {
        self.practiceHelp.stringValue = @"Click Start Dictation, say a short phrase, then click Stop Dictation. Your transcript stays in this window.";
    }
    self.finishStatus.stringValue = self.practiceSucceeded ? @"Your practice transcript came through."
        : micReady ? @"Microphone access is allowed. You can try dictation anytime."
        : @"Dictation needs microphone access. Turn on TinyFlow in System Settings → Privacy & Security → Microphone.";
    NSString *finishShortcutText = @"";
    if (micReady) {
        if (fnReady) {
            if (doubleTapEnabled) {
                finishShortcutText = [NSString stringWithFormat:
                    @"Click Done, put your cursor in a text field in another app, then hold %@ while you speak, release to transcribe, or double-tap %@ to start and stop.",
                    keyName, keyName];
            } else {
                finishShortcutText = [NSString stringWithFormat:
                    @"Click Done, put your cursor in a text field in another app, then hold %@ while you speak and release to transcribe.",
                    keyName];
            }
            if (toggleReady) {
                finishShortcutText = [finishShortcutText stringByAppendingFormat:@" You can also press %@.", toggleDisplay];
            }
        } else if (toggleReady) {
            finishShortcutText = [NSString stringWithFormat:
                @"Click Done, put your cursor in a text field in another app, then press %@ to start dictation. Press it again to stop.",
                toggleDisplay];
        } else if (fnOn) {
            finishShortcutText = [NSString stringWithFormat:
                @"Click Done, then use the TinyFlow menu to dictate, or allow Input Monitoring for %@ in Settings.",
                keyName];
        } else {
            finishShortcutText = @"Click Done, then use the TinyFlow menu to dictate, or choose a shortcut in Settings.";
        }
    }
    self.finishShortcut.stringValue = finishShortcutText;
    self.finishShortcut.hidden = !micReady;
    self.finishOutput.stringValue = postReady
        ? @"When the target field can accept a paste, your transcript appears at the cursor."
        : @"To insert the result yourself, choose Copy Last Transcript in the TinyFlow menu and press ⌘V.";
    self.finishOutput.hidden = !micReady;
    if (self.step == TFSetupFn) {
        self.stepHeading.stringValue = fnOn
            ? [NSString stringWithFormat:@"Set up %@", keyName]
            : @"Set up dictation key";
    }

    switch (self.step) {
        case TFSetupModel:
            self.nextButton.title = @"Continue";
            self.nextButton.enabled = tf_selected_model_ready();
            self.skipButton.enabled = NO;
            self.backButton.enabled = NO;
            break;
        case TFSetupMicrophone: self.nextButton.title = micReady ? @"Continue to Practice" : @"Continue without Mic"; break;
        case TFSetupPractice: self.nextButton.title = self.practiceSucceeded ? @"Set up Auto-Paste" : @"Skip Practice"; break;
        case TFSetupAutoPaste:
            self.nextButton.title = !pasteOn || (postReady && axTrusted)
                ? @"Set up Shortcut"
                : @"Continue without Auto-Paste";
            break;
        case TFSetupFn:
            self.nextButton.title = !fnOn || fnReady
                ? @"Continue to Finish"
                : [NSString stringWithFormat:@"Continue without %@", keyName];
            break;
        case TFSetupFinish: self.nextButton.title = @"Done"; break;
        case TFSetupStepCount: break;
    }
    [self refreshLiveStatus];
}

- (void)refreshLiveStatus {
    if (self.step == TFSetupModel) {
        self.nextButton.enabled = tf_selected_model_ready();
        self.skipButton.enabled = NO;
        self.backButton.enabled = NO;
        return;
    }
    if (self.step != TFSetupPractice) return;
    BOOL micReady = [AVCaptureDevice authorizationStatusForMediaType:AVMediaTypeAudio] == AVAuthorizationStatusAuthorized;
    BOOL modelReady = tf_model_url_for_language(tf_setting_language()) != nil;
    BOOL practiceCapture = self.practiceCapture != 0 && self.practiceCapture == gSetupCaptureToken;
    BOOL busy = gLastStatus == TF_STARTING || gLastStatus == TF_RECORDING || gLastStatus == TF_TRANSCRIBING;
    tf_style_toggle(self.toggleButton, practiceCapture ? gLastStatus : TF_READY);
    self.toggleButton.enabled = (practiceCapture && gLastStatus == TF_RECORDING)
        || (!busy && micReady && modelReady);
    self.nextButton.enabled = !busy || !practiceCapture;
    self.backButton.enabled = !busy || !practiceCapture;

    self.practiceStatus.textColor = NSColor.secondaryLabelColor;
    if (!modelReady) {
        self.practiceStatus.stringValue = @"Download a language to begin.";
    } else if (practiceCapture && gLastStatus == TF_RECORDING) {
        self.practiceStatus.stringValue = @"Listening. Your microphone is working.";
    } else if (practiceCapture && busy) {
        self.practiceStatus.stringValue = tf_status_title(gLastStatus);
    } else if (practiceCapture && gLastStatus == TF_EMPTY) {
        self.practiceStatus.stringValue = @"No speech detected. Try again.";
    } else if (practiceCapture && (gLastStatus == TF_MICROPHONE_ERROR || gLastStatus == TF_RECOGNITION_ERROR)) {
        self.practiceStatus.stringValue = gLastDetail.length ? gLastDetail : tf_status_title(gLastStatus);
        self.practiceStatus.textColor = NSColor.systemOrangeColor;
    } else if (self.practiceSucceeded) {
        self.practiceStatus.stringValue = @"Transcript received. Next, set up Auto-Paste to insert transcripts at your cursor.";
        self.practiceStatus.textColor = NSColor.systemGreenColor;
    } else {
        self.practiceStatus.stringValue = @"";
    }
}

- (void)appendPracticeTranscript:(NSString *)transcript {
    NSString *trimmed = [transcript stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (trimmed.length == 0) return;
    self.practiceView.string = trimmed;
    self.practiceSucceeded = YES;
    self.nextButton.title = @"Set up Auto-Paste";
    self.pasteIntro.stringValue = @"Your practice transcript came through. Enable Auto-Paste to insert transcripts at your cursor.";
    [self refreshLiveStatus];
}

- (void)toggleFnRepair:(id _Nullable)sender {
    (void)sender;
    self.fnRepairExpanded = !self.fnRepairExpanded;
    [self refreshPermissions];
}

- (void)togglePasteRepair:(id _Nullable)sender {
    (void)sender;
    self.pasteRepairExpanded = !self.pasteRepairExpanded;
    [self refreshPermissions];
}

- (void)openInputMonitoring:(id)sender { (void)sender; tf_open_input_monitoring_privacy(); }
- (void)openAccessibility:(id)sender { (void)sender; tf_open_accessibility_privacy(); }

- (void)finishSetup:(id _Nullable)sender {
    (void)sender;
    if (self.step == TFSetupModel && !tf_selected_model_ready()) return;
    [self.window close];
}

- (void)windowWillClose:(NSNotification *)notification {
    (void)notification;
    gSetupSessionToken++;
    gSetupAcceptingPractice = NO;
    tf_mark_setup_done();
}

@end

#pragma mark - Preferences & Public API (include/tinyflow-ui.h)

static void tf_sync_windows(void) {
    if (gSettings != nil && gSettings.isWindowLoaded) [gSettings refreshAll];
    if (gSetup != nil && gSetup.isWindowLoaded) [gSetup refreshAll];
}

static void tf_sync_permissions(void) {
    if (gSettings != nil && gSettings.isWindowLoaded) [gSettings refreshPermissions];
    if (gSetup != nil && gSetup.isWindowLoaded) [gSetup refreshPermissions];
}

static void tf_sync_language_controls(BOOL reloadMenu) {
    if (gSettings != nil && gSettings.isWindowLoaded) [gSettings refreshLanguageControls:reloadMenu];
    if (gSetup != nil && gSetup.isWindowLoaded) {
        [gSetup refreshLanguageControls:reloadMenu];
        [gSetup refreshLiveStatus];
    }
}

static void tf_mark_setup_done(void) {
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    [defaults setBool:YES forKey:kTFPrefSetupCompleted];
}

static void tf_set_pref_language(NSString *code) {
    [[NSUserDefaults standardUserDefaults] setObject:tf_model_canonical_language(code) forKey:kTFPrefLanguage];
    tf_sync_windows();
    tf_input_preferences_changed();
}

static void tf_set_pref_mic(NSString *uid) {
    [[NSUserDefaults standardUserDefaults] setObject:(uid != nil ? uid : @"") forKey:kTFPrefMicrophoneUID];
    tf_sync_windows();
    tf_input_preferences_changed();
}

static void tf_set_pref_dictation_key(uint32_t key) {
    NSString *value = [NSString stringWithUTF8String:tf_dictation_key_pref_value(key)];
    [[NSUserDefaults standardUserDefaults] setObject:value forKey:kTFPrefDictationKey];
    tf_input_preferences_changed();
    tf_sync_windows();
}

static void tf_set_pref_double_tap(BOOL enabled) {
    [[NSUserDefaults standardUserDefaults] setBool:enabled forKey:kTFPrefDoubleTapEnabled];
    tf_input_preferences_changed();
    tf_sync_windows();
}

static void tf_set_pref_toggle_shortcut(TinyFlowToggleShortcut shortcut) {
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    if (tf_toggle_shortcut_is_none(shortcut)) {
        [defaults removeObjectForKey:kTFPrefToggleShortcut];
    } else {
        char encoded[64];
        if (tf_toggle_shortcut_encode(shortcut, encoded, sizeof(encoded))) {
            [defaults setObject:[NSString stringWithUTF8String:encoded] forKey:kTFPrefToggleShortcut];
        }
    }
    tf_input_preferences_changed();
    tf_sync_windows();
}

static void tf_set_pref_auto_paste(BOOL enabled) {
    [[NSUserDefaults standardUserDefaults] setBool:enabled forKey:kTFPrefAutoPaste];
    tf_input_preferences_changed();
    tf_sync_windows();
}

static void tf_set_pref_launch_at_login(BOOL enabled) {
    [[NSUserDefaults standardUserDefaults] setBool:enabled forKey:kTFPrefLaunchAtLogin];
}

static void tf_set_pref_sound_effects(BOOL enabled) {
    [[NSUserDefaults standardUserDefaults] setBool:enabled forKey:kTFPrefSoundEffects];
    tf_sync_windows();
}

NSString *tf_setting_language(void) {
    return tf_model_canonical_language([[NSUserDefaults standardUserDefaults] stringForKey:kTFPrefLanguage]);
}

NSString *tf_setting_microphone_uid(void) {
    NSString *raw = [[NSUserDefaults standardUserDefaults] stringForKey:kTFPrefMicrophoneUID];
    return (raw != nil) ? raw : @"";
}

uint32_t tf_setting_dictation_key(void) {
    NSString *stored = [[NSUserDefaults standardUserDefaults] stringForKey:kTFPrefDictationKey];
    if (stored == nil) {
        return TF_DICTATION_KEY_RIGHT_OPTION;
    }
    return tf_dictation_key_from_pref(stored.UTF8String);
}

BOOL tf_setting_double_tap_enabled(void) {
    id stored = [[NSUserDefaults standardUserDefaults] objectForKey:kTFPrefDoubleTapEnabled];
    return (stored != nil) ? [stored boolValue] : YES;
}

TinyFlowToggleShortcut tf_setting_toggle_shortcut(void) {
    NSString *stored = [[NSUserDefaults standardUserDefaults] stringForKey:kTFPrefToggleShortcut];
    TinyFlowToggleShortcut shortcut = tf_toggle_shortcut_none();
    if (stored == nil || stored.length == 0) {
        return shortcut;
    }
    if (!tf_toggle_shortcut_decode(stored.UTF8String, &shortcut)) {
        return tf_toggle_shortcut_none();
    }
    if (!tf_toggle_shortcut_is_valid(shortcut)) {
        return tf_toggle_shortcut_none();
    }
    return shortcut;
}

BOOL tf_setting_auto_paste(void) {
    id stored = [[NSUserDefaults standardUserDefaults] objectForKey:kTFPrefAutoPaste];
    return (stored != nil) ? [stored boolValue] : YES;
}

BOOL tf_setting_launch_at_login(void) {
    id stored = [[NSUserDefaults standardUserDefaults] objectForKey:kTFPrefLaunchAtLogin];
    return (stored != nil) ? [stored boolValue] : NO;
}

BOOL tf_setting_sound_effects(void) {
    id stored = [[NSUserDefaults standardUserDefaults] objectForKey:kTFPrefSoundEffects];
    return (stored != nil) ? [stored boolValue] : NO;
}

void tf_show_settings(void) {
    @autoreleasepool {
        if (gSettings == nil) {
            gSettings = [[TFSettingsController alloc] init];
            [gSettings.window center];
        } else {
            [gSettings refreshAll];
        }
        [gSettings showWindow:nil];
        [gSettings.window makeKeyAndOrderFront:nil];
        [NSApp activate];
    }
}

void tf_show_setup(void) {
    @autoreleasepool {
        if (gSetup == nil) {
            gSetup = [[TFSetupController alloc] init];
            [gSetup.window center];
        }
        if (!gSetupAcceptingPractice) {
            gSetupSessionToken++;
            gSetupAcceptingPractice = YES;
            [gSetup beginSetup];
        } else {
            [gSetup refreshAll];
        }
        [gSetup showWindow:nil];
        [gSetup.window makeKeyAndOrderFront:nil];
        [NSApp activate];
    }
}

void tf_show_setup_if_needed(void) {
    tf_model_migrate_legacy_default();
    BOOL modelReady = tf_model_url_for_language(tf_setting_language()) != nil;
    BOOL completed = [[NSUserDefaults standardUserDefaults] boolForKey:kTFPrefSetupCompleted];
    if (!modelReady || !completed) tf_show_setup();
}

TFPracticeReceiver _Nullable tf_capture_practice_receiver(void) {
    if (!gSetupAcceptingPractice || gSetup == nil || !gSetup.isWindowLoaded || !gSetup.window.isVisible) {
        return nil;
    }
    uint64_t session = gSetupSessionToken;
    uint64_t capture = ++gSetupCaptureToken;
    if (gSetup.step == TFSetupPractice) gSetup.practiceCapture = capture;
    __weak TFSetupController *weakSetup = gSetup;

    TFPracticeReceiver receiver = ^(NSString *transcript) {
        void (^deliver)(void) = ^{
            TFSetupController *setup = weakSetup;
            if (setup == nil || !gSetupAcceptingPractice) return;
            if (session != gSetupSessionToken || capture != gSetupCaptureToken) return;
            if (!setup.isWindowLoaded || !setup.window.isVisible || setup.step != TFSetupPractice) return;
            [setup appendPracticeTranscript:(transcript != nil) ? transcript : @""];
        };
        if ([NSThread isMainThread]) deliver();
        else dispatch_async(dispatch_get_main_queue(), deliver);
    };
    return [receiver copy];
}

void tf_update_overlay(uint32_t status, NSString *detail, NSStatusBarButton * _Nullable anchor) {
    tf_update_overlay_with_mode(status, detail, anchor, TF_OVERLAY_STANDARD, NULL);
}

void tf_update_live_preview(NSString * _Nullable committed, NSString * _Nullable partial) {
    @autoreleasepool {
        gLivePreviewCommitted = [committed copy] ?: @"";
        gLivePreviewPartial = [partial copy] ?: @"";
        if (gFnBubble != nil) {
            [gFnBubble updatePreviewCommitted:gLivePreviewCommitted partial:gLivePreviewPartial];
        }
    }
}

void tf_update_overlay_with_mode(uint32_t status,
                                 NSString *detail,
                                 NSStatusBarButton * _Nullable anchor,
                                 uint32_t mode,
                                 TFAudioLevelProvider _Nullable level_provider) {
    @autoreleasepool {
        gLastStatus = status;
        gLastDetail = (detail != nil) ? detail : @"";
        BOOL copyFallbackDone = (status == TF_DONE && [gLastDetail hasPrefix:kTFCopyFallbackPrefix]);
        BOOL allowPreview = (status == TF_RECORDING && mode == TF_OVERLAY_FN_BUBBLE && !copyFallbackDone);
        if (!allowPreview) {
            gLivePreviewCommitted = @"";
            gLivePreviewPartial = @"";
        }
        if (mode == TF_OVERLAY_FN_BUBBLE && !copyFallbackDone) {
            if (gOverlay != nil) [gOverlay hideImmediately];
            if (gFnBubble == nil) gFnBubble = [[TFFnBubbleController alloc] init];
            [gFnBubble showStatus:status anchor:anchor levelProvider:level_provider];
            if (allowPreview) {
                [gFnBubble updatePreviewCommitted:gLivePreviewCommitted partial:gLivePreviewPartial];
            }
        } else if (mode == TF_OVERLAY_SUPPRESSED && !copyFallbackDone) {
            if (gOverlay != nil) [gOverlay hideImmediately];
            if (gFnBubble != nil) [gFnBubble hidePromptly];
        } else {
            if (gFnBubble != nil) [gFnBubble hidePromptly];
            if (gOverlay == nil) gOverlay = [[TFOverlayController alloc] init];
            [gOverlay update:status detail:gLastDetail anchor:anchor];
        }
        if (gSettings != nil && gSettings.isWindowLoaded) [gSettings refreshLiveStatus];
        if (gSetup != nil && gSetup.isWindowLoaded) [gSetup refreshLiveStatus];
    }
}

NS_ASSUME_NONNULL_END
