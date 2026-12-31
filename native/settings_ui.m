// Shared AppKit helpers for the redesigned Settings window and its page modules.
#if !__has_feature(objc_arc)
#error "native/settings_ui.m must be compiled with -fobjc-arc"
#endif

#import "settings_ui.h"
#import <QuartzCore/QuartzCore.h>

NS_ASSUME_NONNULL_BEGIN

#pragma mark - Search Registry

@interface TFSettingSearchEntry ()
@property (nonatomic, copy, readwrite) NSString *pageId;
@property (nonatomic, copy, readwrite) NSString *title;
@property (nonatomic, copy, readwrite) NSString *subtitle;
@property (nonatomic, weak, readwrite, nullable) NSView *rowView;
@end

@implementation TFSettingSearchEntry
- (instancetype)initWithPageId:(NSString *)pageId
                         title:(NSString *)title
                      subtitle:(NSString *)subtitle
                       rowView:(NSView *)rowView {
    self = [super init];
    if (self == nil) return nil;
    _pageId = [pageId copy];
    _title = [title copy];
    _subtitle = [subtitle copy];
    _rowView = rowView;
    return self;
}
@end

@implementation TFSettingSearchRegistry {
    NSMutableArray<TFSettingSearchEntry *> *_entries;
}

- (instancetype)init {
    self = [super init];
    if (self == nil) return nil;
    _entries = [NSMutableArray array];
    return self;
}

- (void)removeAllEntries {
    [_entries removeAllObjects];
}

- (void)registerPageId:(NSString *)pageId
                 title:(NSString *)title
              subtitle:(NSString *)subtitle
               rowView:(NSView *)rowView {
    if (pageId.length == 0 || title.length == 0 || rowView == nil) return;
    TFSettingSearchEntry *entry = [[TFSettingSearchEntry alloc] initWithPageId:pageId
                                                                         title:title
                                                                      subtitle:subtitle ?: @""
                                                                       rowView:rowView];
    [_entries addObject:entry];
}

- (NSArray<TFSettingSearchEntry *> *)entries {
    return [_entries copy];
}

- (NSArray<TFSettingSearchEntry *> *)entriesForPageId:(NSString *)pageId {
    NSMutableArray<TFSettingSearchEntry *> *result = [NSMutableArray array];
    for (TFSettingSearchEntry *entry in _entries) {
        if ([entry.pageId isEqualToString:pageId]) [result addObject:entry];
    }
    return [result copy];
}

- (NSArray<TFSettingSearchEntry *> *)entriesMatchingQuery:(NSString *)query {
    NSString *trimmed = [query stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (trimmed.length == 0) return @[];
    NSArray<NSString *> *terms = [trimmed componentsSeparatedByCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
    NSMutableArray<TFSettingSearchEntry *> *result = [NSMutableArray array];
    for (TFSettingSearchEntry *entry in _entries) {
        NSString *haystack = [[NSString stringWithFormat:@"%@ %@", entry.title, entry.subtitle ?: @""] lowercaseString];
        BOOL matches = YES;
        for (NSString *term in terms) {
            if (term.length == 0) continue;
            if ([haystack rangeOfString:term.lowercaseString].location == NSNotFound) {
                matches = NO;
                break;
            }
        }
        if (matches) [result addObject:entry];
    }
    return [result copy];
}
@end

#pragma mark - Page Controller Base

@implementation TFSettingPageController
- (instancetype)initWithPageId:(NSString *)pageId
                         title:(NSString *)title
                    symbolName:(NSString *)symbolName
                      registry:(TFSettingSearchRegistry *)registry {
    self = [super init];
    if (self == nil) return nil;
    _pageId = [pageId copy];
    _title = [title copy];
    _symbolName = [symbolName copy];
    _registry = registry;
    _view = [[NSView alloc] initWithFrame:NSZeroRect];
    _view.translatesAutoresizingMaskIntoConstraints = NO;
    return self;
}
- (void)buildView {}
- (void)refreshPage {}
- (void)refreshLanguageControls:(BOOL)reloadMenu { (void)reloadMenu; }
- (void)refreshPermissions {}
- (void)refreshLiveStatus {}
- (void)handleAppDidBecomeActive {}
- (void)handleWindowDidBecomeKey {}
- (void)handleWindowWillClose {}
@end

#pragma mark - Appearance Views

@implementation TFSettingFlippedView
- (BOOL)isFlipped { return YES; }
@end

@interface TFSettingCardView : NSView
@end
@implementation TFSettingCardView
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

@interface TFSettingDividerView : NSView
@end
@implementation TFSettingDividerView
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

@interface TFSettingKeycapView ()
@property (nonatomic, strong) NSTextField *textLabel;
@end

@implementation TFSettingKeycapView
- (instancetype)initWithTitle:(NSString *)title {
    self = [super initWithFrame:NSZeroRect];
    if (self == nil) return nil;
    self.translatesAutoresizingMaskIntoConstraints = NO;
    self.wantsLayer = YES;
    self.layer.cornerRadius = 5.0;
    self.layer.cornerCurve = kCACornerCurveContinuous;
    self.layer.borderWidth = 1.0;

    _textLabel = tf_settings_label(title, [NSFont systemFontOfSize:11.0 weight:NSFontWeightMedium], [NSColor labelColor]);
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

#pragma mark - UI Helpers

NSImage * _Nullable tf_settings_symbol(NSString *name, CGFloat pt, NSFontWeight weight, NSString * _Nullable desc) {
    NSImage *img = [NSImage imageWithSystemSymbolName:name accessibilityDescription:desc];
    if (img == nil) return nil;
    return [img imageWithSymbolConfiguration:[NSImageSymbolConfiguration configurationWithPointSize:pt weight:weight]];
}

NSTextField *tf_settings_label(NSString *text, NSFont *font, NSColor *color) {
    NSTextField *label = [NSTextField labelWithString:text];
    label.translatesAutoresizingMaskIntoConstraints = NO;
    label.font = font;
    label.textColor = color;
    label.lineBreakMode = NSLineBreakByTruncatingTail;
    return label;
}

NSTextField *tf_settings_caption(NSString *text) {
    NSTextField *label = [NSTextField wrappingLabelWithString:text];
    label.translatesAutoresizingMaskIntoConstraints = NO;
    label.font = [NSFont systemFontOfSize:[NSFont smallSystemFontSize]];
    label.textColor = [NSColor secondaryLabelColor];
    return label;
}

NSBox *tf_settings_separator(void) {
    NSBox *box = [[NSBox alloc] initWithFrame:NSZeroRect];
    box.translatesAutoresizingMaskIntoConstraints = NO;
    box.boxType = NSBoxSeparator;
    return box;
}

NSStackView *tf_settings_hstack(NSArray<NSView *> *views, CGFloat spacing) {
    NSStackView *stack = [NSStackView stackViewWithViews:views];
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    stack.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    stack.alignment = NSLayoutAttributeCenterY;
    stack.distribution = NSStackViewDistributionFill;
    stack.spacing = spacing;
    return stack;
}

NSStackView *tf_settings_vstack(NSArray<NSView *> *views, CGFloat spacing) {
    NSStackView *stack = [NSStackView stackViewWithViews:views];
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    stack.orientation = NSUserInterfaceLayoutOrientationVertical;
    stack.alignment = NSLayoutAttributeLeading;
    stack.distribution = NSStackViewDistributionFill;
    stack.spacing = spacing;
    [stack setContentHuggingPriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationVertical];
    return stack;
}

NSTextField *tf_settings_section_header(NSString *text) {
    return tf_settings_label(text, [NSFont systemFontOfSize:11.0 weight:NSFontWeightSemibold],
                             [NSColor secondaryLabelColor]);
}

static NSView *tf_settings_divider_row(void) {
    NSView *wrap = [[NSView alloc] initWithFrame:NSZeroRect];
    wrap.translatesAutoresizingMaskIntoConstraints = NO;
    TFSettingDividerView *line = [[TFSettingDividerView alloc] initWithFrame:NSZeroRect];
    [wrap addSubview:line];
    [NSLayoutConstraint activateConstraints:@[
        [line.leadingAnchor constraintEqualToAnchor:wrap.leadingAnchor constant:14.0],
        [line.trailingAnchor constraintEqualToAnchor:wrap.trailingAnchor constant:-14.0],
        [line.topAnchor constraintEqualToAnchor:wrap.topAnchor],
        [line.bottomAnchor constraintEqualToAnchor:wrap.bottomAnchor],
    ]];
    return wrap;
}

NSView *tf_settings_card(NSArray<NSView *> *rows) {
    TFSettingCardView *box = [[TFSettingCardView alloc] initWithFrame:NSZeroRect];
    NSStackView *stack = [[NSStackView alloc] initWithFrame:NSZeroRect];
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    stack.orientation = NSUserInterfaceLayoutOrientationVertical;
    stack.alignment = NSLayoutAttributeLeading;
    stack.distribution = NSStackViewDistributionFill;
    stack.spacing = 0.0;
    [stack setContentHuggingPriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationVertical];
    for (NSUInteger i = 0; i < rows.count; i++) {
        if (i > 0) {
            NSView *divider = tf_settings_divider_row();
            [stack addArrangedSubview:divider];
            [divider.widthAnchor constraintEqualToAnchor:stack.widthAnchor].active = YES;
        }
        NSView *row = rows[i];
        row.translatesAutoresizingMaskIntoConstraints = NO;
        [stack addArrangedSubview:row];
        [row.widthAnchor constraintEqualToAnchor:stack.widthAnchor].active = YES;
    }
    [box addSubview:stack];
    [box setContentHuggingPriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationVertical];
    [NSLayoutConstraint activateConstraints:@[
        [stack.topAnchor constraintEqualToAnchor:box.topAnchor],
        [stack.leadingAnchor constraintEqualToAnchor:box.leadingAnchor],
        [stack.trailingAnchor constraintEqualToAnchor:box.trailingAnchor],
        [stack.bottomAnchor constraintEqualToAnchor:box.bottomAnchor],
    ]];
    return box;
}

NSView *tf_settings_card_custom(NSView *content) {
    TFSettingCardView *box = [[TFSettingCardView alloc] initWithFrame:NSZeroRect];
    content.translatesAutoresizingMaskIntoConstraints = NO;
    [box addSubview:content];
    [box setContentHuggingPriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationVertical];
    [NSLayoutConstraint activateConstraints:@[
        [content.topAnchor constraintEqualToAnchor:box.topAnchor],
        [content.leadingAnchor constraintEqualToAnchor:box.leadingAnchor],
        [content.trailingAnchor constraintEqualToAnchor:box.trailingAnchor],
        [content.bottomAnchor constraintEqualToAnchor:box.bottomAnchor],
    ]];
    return box;
}

static NSView *tf_settings_row_content(NSView *leading, NSView * _Nullable trailing, CGFloat minHeight, CGFloat verticalPad) {
    NSView *row = [[NSView alloc] initWithFrame:NSZeroRect];
    row.translatesAutoresizingMaskIntoConstraints = NO;

    leading.translatesAutoresizingMaskIntoConstraints = NO;
    [leading setContentHuggingPriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
    [leading setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];

    NSMutableArray<NSView *> *parts = [NSMutableArray arrayWithObject:leading];
    if (trailing != nil) {
        trailing.translatesAutoresizingMaskIntoConstraints = NO;
        [trailing setContentHuggingPriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationHorizontal];
        [trailing setContentCompressionResistancePriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationHorizontal];
        [parts addObject:trailing];
    }
    NSStackView *content = tf_settings_hstack(parts, 12.0);
    content.alignment = NSLayoutAttributeCenterY;
    content.distribution = NSStackViewDistributionFill;
    [content setContentHuggingPriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
    [row addSubview:content];

    NSLayoutConstraint *hug = [row.heightAnchor constraintEqualToAnchor:content.heightAnchor constant:verticalPad * 2.0];
    hug.priority = NSLayoutPriorityDefaultHigh;
    [NSLayoutConstraint activateConstraints:@[
        [row.heightAnchor constraintGreaterThanOrEqualToConstant:minHeight],
        hug,
        [content.leadingAnchor constraintEqualToAnchor:row.leadingAnchor constant:14.0],
        [content.trailingAnchor constraintEqualToAnchor:row.trailingAnchor constant:-14.0],
        [content.centerYAnchor constraintEqualToAnchor:row.centerYAnchor],
        [content.topAnchor constraintGreaterThanOrEqualToAnchor:row.topAnchor constant:verticalPad],
        [row.bottomAnchor constraintGreaterThanOrEqualToAnchor:content.bottomAnchor constant:verticalPad],
    ]];
    return row;
}

NSView *tf_settings_row(NSString *title, NSString *subtitle, NSString * _Nullable symbolName, NSView * _Nullable trailing) {
    NSMutableArray<NSView *> *leadingParts = [NSMutableArray array];
    if (symbolName.length > 0) {
        NSImageView *icon = [[NSImageView alloc] initWithFrame:NSZeroRect];
        icon.translatesAutoresizingMaskIntoConstraints = NO;
        icon.image = tf_settings_symbol(symbolName, 15.0, NSFontWeightRegular, title);
        icon.contentTintColor = [NSColor secondaryLabelColor];
        icon.imageScaling = NSImageScaleProportionallyUpOrDown;
        [icon.widthAnchor constraintEqualToConstant:20.0].active = YES;
        [icon.heightAnchor constraintEqualToConstant:20.0].active = YES;
        [icon setContentHuggingPriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationHorizontal];
        [icon setContentCompressionResistancePriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationHorizontal];
        [leadingParts addObject:icon];
    }

    NSTextField *titleLabel = tf_settings_label(title, [NSFont systemFontOfSize:13.0], [NSColor labelColor]);
    titleLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    [titleLabel setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
    [titleLabel setContentHuggingPriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
    NSMutableArray<NSView *> *textParts = [NSMutableArray arrayWithObject:titleLabel];
    if (subtitle.length > 0) {
        NSTextField *subtitleLabel = [NSTextField wrappingLabelWithString:subtitle];
        subtitleLabel.translatesAutoresizingMaskIntoConstraints = NO;
        subtitleLabel.font = [NSFont systemFontOfSize:[NSFont smallSystemFontSize]];
        subtitleLabel.textColor = [NSColor secondaryLabelColor];
        subtitleLabel.maximumNumberOfLines = 2;
        subtitleLabel.lineBreakMode = NSLineBreakByWordWrapping;
        subtitleLabel.cell.wraps = YES;
        subtitleLabel.cell.usesSingleLineMode = NO;
        subtitleLabel.toolTip = subtitle;
        [subtitleLabel setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
        [subtitleLabel setContentHuggingPriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
        [textParts addObject:subtitleLabel];
    }
    NSStackView *textStack = tf_settings_vstack(textParts, 2.0);
    textStack.alignment = NSLayoutAttributeLeading;
    textStack.distribution = NSStackViewDistributionFill;
    [textStack setContentHuggingPriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
    [textStack setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
    for (NSView *part in textParts) {
        [part.widthAnchor constraintLessThanOrEqualToAnchor:textStack.widthAnchor].active = YES;
    }
    [leadingParts addObject:textStack];
    NSStackView *leading = tf_settings_hstack(leadingParts, 10.0);
    leading.alignment = NSLayoutAttributeCenterY;
    leading.distribution = NSStackViewDistributionFill;
    [leading setContentHuggingPriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
    [leading setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];

    return tf_settings_row_content(leading, trailing, 44.0, 8.0);
}

NSView *tf_settings_row_custom(NSView *leading, NSView * _Nullable trailing, CGFloat minHeight) {
    return tf_settings_row_content(leading, trailing, minHeight, 7.0);
}

void tf_settings_register_row(TFSettingSearchRegistry *registry,
                              NSString *pageId,
                              NSString *title,
                              NSString *subtitle,
                              NSView *rowView) {
    if (registry == nil || rowView == nil) return;
    if (rowView.identifier == nil) {
        rowView.identifier = [NSString stringWithFormat:@"setting.%@.%@", pageId, title];
    }
    [registry registerPageId:pageId title:title subtitle:subtitle ?: @"" rowView:rowView];
}

NSView *tf_settings_switch_row(TFSettingSearchRegistry *registry,
                               NSString *pageId,
                               NSString *title,
                               NSString *subtitle,
                               NSString * _Nullable symbolName,
                               NSSwitch *toggle) {
    toggle.translatesAutoresizingMaskIntoConstraints = NO;
    toggle.controlSize = NSControlSizeSmall;
    [toggle setAccessibilityLabel:title];
    NSView *row = tf_settings_row(title, subtitle, symbolName, toggle);
    tf_settings_register_row(registry, pageId, title, subtitle, row);
    return row;
}

NSView *tf_settings_popup_row(TFSettingSearchRegistry *registry,
                              NSString *pageId,
                              NSString *title,
                              NSString *subtitle,
                              NSString * _Nullable symbolName,
                              NSPopUpButton *popup) {
    popup.translatesAutoresizingMaskIntoConstraints = NO;
    popup.controlSize = NSControlSizeRegular;
    popup.cell.lineBreakMode = NSLineBreakByTruncatingTail;
    [popup setAccessibilityLabel:title];
    NSView *row = tf_settings_row(title, subtitle, symbolName, popup);
    tf_settings_register_row(registry, pageId, title, subtitle, row);
    return row;
}

NSView *tf_settings_button_row(TFSettingSearchRegistry *registry,
                               NSString *pageId,
                               NSString *title,
                               NSString *subtitle,
                               NSString * _Nullable symbolName,
                               NSView *trailing) {
    NSView *row = tf_settings_row(title, subtitle, symbolName, trailing);
    tf_settings_register_row(registry, pageId, title, subtitle, row);
    return row;
}

NSString *tf_settings_popup_value(NSPopUpButton *popup) {
    id obj = popup.selectedItem.representedObject;
    return [obj isKindOfClass:NSString.class] ? (NSString *)obj : @"";
}

void tf_settings_fill_microphones(NSPopUpButton *popup, NSString *selectedUID) {
    [popup removeAllItems];
    [popup addItemWithTitle:@"System Default"];
    popup.lastItem.representedObject = @"";
    NSInteger match = (selectedUID.length == 0) ? 0 : -1;

    NSArray<NSDictionary<NSString *, NSString *> *> *devices = tf_microphone_options();
    if (devices.count > 0) {
        [popup.menu addItem:[NSMenuItem separatorItem]];
        for (NSDictionary<NSString *, NSString *> *device in devices) {
            NSString *uid = device[@"uid"];
            if (uid.length == 0) continue;
            NSString *name = device[@"name"];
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

NSImageView *tf_settings_dot_view(CGFloat pt) {
    NSImageView *view = [[NSImageView alloc] initWithFrame:NSZeroRect];
    view.translatesAutoresizingMaskIntoConstraints = NO;
    view.imageScaling = NSImageScaleProportionallyUpOrDown;
    [view.widthAnchor constraintEqualToConstant:pt + 2.0].active = YES;
    [view.heightAnchor constraintEqualToConstant:pt + 2.0].active = YES;
    [view setContentHuggingPriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationHorizontal];
    return view;
}

void tf_settings_set_dot(NSImageView *view, NSString *symbol, NSColor *tint, CGFloat pt, NSString *desc) {
    view.image = tf_settings_symbol(symbol, pt, NSFontWeightSemibold, desc);
    view.contentTintColor = tint;
    [view setAccessibilityLabel:desc];
}

NSString *tf_settings_running_app_path(void) {
    NSURL *url = [[NSBundle mainBundle] bundleURL];
    if (url == nil) {
        NSString *arg0 = [[NSProcessInfo processInfo] arguments].firstObject;
        if (arg0.length > 0) url = [NSURL fileURLWithPath:arg0];
    }
    url = (url.URLByStandardizingPath != nil) ? url.URLByStandardizingPath : url;
    NSString *path = url.path;
    return (path.length > 0) ? path : @"TinyFlow.app";
}

void tf_settings_reveal_app_in_finder(void) {
    NSURL *url = [[NSBundle mainBundle] bundleURL];
    if (url == nil) {
        NSString *arg0 = [[NSProcessInfo processInfo] arguments].firstObject;
        if (arg0.length > 0) url = [NSURL fileURLWithPath:arg0];
    }
    if (url != nil) [[NSWorkspace sharedWorkspace] activateFileViewerSelectingURLs:@[url]];
}

static void tf_settings_open_url(NSString *urlString) {
    NSURL *url = [NSURL URLWithString:urlString];
    if (url != nil) [[NSWorkspace sharedWorkspace] openURL:url];
}

void tf_settings_open_mic_privacy(void) {
    tf_settings_open_url(@"x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone");
}

void tf_settings_open_input_monitoring_privacy(void) {
    tf_settings_open_url(@"x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent");
}

void tf_settings_open_accessibility_privacy(void) {
    tf_settings_open_url(@"x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility");
}

void tf_settings_flash_row(NSView *rowView) {
    if (rowView == nil) return;
    rowView.wantsLayer = YES;
    rowView.layer.backgroundColor = [[NSColor controlAccentColor] colorWithAlphaComponent:0.22].CGColor;
    __weak NSView *weakRow = rowView;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.9 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        NSView *strongRow = weakRow;
        if (strongRow == nil) return;
        strongRow.layer.backgroundColor = NSColor.clearColor.CGColor;
    });
}

void tf_settings_style_toggle(NSButton *button, uint32_t status) {
    if (status == TF_RECORDING) {
        button.title = @"Stop Dictation";
        button.enabled = YES;
        button.image = tf_settings_symbol(@"stop.fill", 12.0, NSFontWeightSemibold, @"Stop");
        button.contentTintColor = [NSColor systemRedColor];
    } else if (status == TF_STARTING) {
        button.title = @"Starting…";
        button.enabled = NO;
        button.image = tf_settings_symbol(@"mic.badge.plus", 12.0, NSFontWeightSemibold, @"Starting");
        button.contentTintColor = nil;
    } else if (status == TF_TRANSCRIBING) {
        button.title = @"Transcribing…";
        button.enabled = NO;
        button.image = tf_settings_symbol(@"ellipsis.circle", 12.0, NSFontWeightSemibold, @"Transcribing");
        button.contentTintColor = [NSColor systemBlueColor];
    } else {
        button.title = @"Start Dictation";
        button.enabled = YES;
        button.image = tf_settings_symbol(@"mic.fill", 12.0, NSFontWeightSemibold, @"Start");
        button.contentTintColor = nil;
    }
    button.imagePosition = NSImageLeading;
    [button setAccessibilityLabel:button.title];
}

NSString *tf_settings_status_title(uint32_t status) {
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

NS_ASSUME_NONNULL_END
