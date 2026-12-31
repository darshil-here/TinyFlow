// TinyFlow Settings — General page (language/model, shortcut, auto-paste, permissions).
#if !__has_feature(objc_arc)
#error "native/settings_general.m must be compiled with -fobjc-arc"
#endif

#import "settings_pages.h"
#import "settings_bridge.h"
#include "../include/tinyflow-models.h"
#import <AVFoundation/AVFoundation.h>
#import <Carbon/Carbon.h>

NS_ASSUME_NONNULL_BEGIN

static const NSTimeInterval kTFGeneralPermissionPollInterval = 1.5;
static const NSInteger kTFGeneralPermissionPollMaxTicks = 20;

static BOOL tf_general_mic_denied(AVAuthorizationStatus status) {
    return status == AVAuthorizationStatusDenied || status == AVAuthorizationStatusRestricted;
}

static uint32_t tf_general_carbon_modifiers(NSEventModifierFlags flags) {
    uint32_t mods = 0;
    if ((flags & NSEventModifierFlagControl) != 0) mods |= controlKey;
    if ((flags & NSEventModifierFlagOption) != 0) mods |= optionKey;
    if ((flags & NSEventModifierFlagShift) != 0) mods |= shiftKey;
    if ((flags & NSEventModifierFlagCommand) != 0) mods |= cmdKey;
    return mods;
}

static TFShortcutSide tf_general_effective_side(TFShortcutKeyFamily family, TFShortcutSide side) {
    if (family == TFShortcutKeyFamilyFn || family == TFShortcutKeyFamilyOff) {
        return TFShortcutSideEither;
    }
    return side;
}

static NSTextField *tf_general_path_label(NSString *path) {
    NSTextField *label = [NSTextField labelWithString:path];
    label.translatesAutoresizingMaskIntoConstraints = NO;
    label.font = [NSFont monospacedSystemFontOfSize:[NSFont smallSystemFontSize] weight:NSFontWeightRegular];
    label.textColor = [NSColor secondaryLabelColor];
    label.lineBreakMode = NSLineBreakByTruncatingMiddle;
    label.selectable = YES;
    label.toolTip = path;
    [label setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
    return label;
}

static NSView *tf_general_divider_row(void) {
    NSView *wrap = [[NSView alloc] initWithFrame:NSZeroRect];
    wrap.translatesAutoresizingMaskIntoConstraints = NO;
    NSBox *line = tf_settings_separator();
    [wrap addSubview:line];
    [NSLayoutConstraint activateConstraints:@[
        [line.leadingAnchor constraintEqualToAnchor:wrap.leadingAnchor constant:14.0],
        [line.trailingAnchor constraintEqualToAnchor:wrap.trailingAnchor constant:-14.0],
        [line.topAnchor constraintEqualToAnchor:wrap.topAnchor],
        [line.bottomAnchor constraintEqualToAnchor:wrap.bottomAnchor],
    ]];
    return wrap;
}

@interface TFSettingsGeneralPage : TFSettingPageController <NSMenuDelegate>
@property (nonatomic, strong) NSPopUpButton *languagePopup;
@property (nonatomic, strong) NSButton *languageDownloadButton;
@property (nonatomic, strong) NSTextField *languageStatusLabel;
@property (nonatomic, strong) NSProgressIndicator *languageProgressIndicator;
@property (nonatomic, strong) NSView *languageAccessoryRow;

@property (nonatomic, strong) NSPopUpButton *shortcutKeyPopup;
@property (nonatomic, strong) NSPopUpButton *shortcutSidePopup;
@property (nonatomic, strong) NSPopUpButton *shortcutModePopup;

@property (nonatomic, strong) NSStackView *dictationKeycaps;
@property (nonatomic, strong) NSStackView *shortcutKeycaps;
@property (nonatomic, strong) NSButton *toggleShortcutRecordButton;
@property (nonatomic, strong) NSButton *toggleShortcutClearButton;
@property (nonatomic, strong) NSTextField *toggleShortcutFeedbackLabel;
@property (nonatomic, strong) NSView *toggleShortcutFeedbackRow;
@property (nonatomic, assign) BOOL recordingToggleShortcut;
@property (nonatomic, strong, nullable) id shortcutMonitor;

@property (nonatomic, strong) NSSwitch *autoPasteSwitch;
@property (nonatomic, strong) NSButton *toggleButton;
@property (nonatomic, strong) NSButton *lastCopyButton;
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
@property (nonatomic, strong) NSButton *setupButton;
@property (nonatomic, strong) NSTextField *duplicateWarningLabel;
@property (nonatomic, strong, nullable) NSTimer *permissionPollTimer;
@property (nonatomic, assign) NSInteger permissionPollRemaining;
@end

@implementation TFSettingsGeneralPage

- (void)buildView {
    // Language & model card
    self.languagePopup = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
    self.languagePopup.target = self;
    self.languagePopup.action = @selector(languageChanged:);
    self.languagePopup.cell.lineBreakMode = NSLineBreakByTruncatingTail;
    self.languagePopup.menu.delegate = self;
    [self.languagePopup setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
    [self.languagePopup setAccessibilityLabel:@"Recognition language"];
    [self.languagePopup.widthAnchor constraintGreaterThanOrEqualToConstant:180.0].active = YES;
    [self.languagePopup.widthAnchor constraintLessThanOrEqualToConstant:280.0].active = YES;

    self.languageDownloadButton = [NSButton buttonWithTitle:@"Download" target:self action:@selector(downloadLanguage:)];
    self.languageDownloadButton.translatesAutoresizingMaskIntoConstraints = NO;
    self.languageDownloadButton.controlSize = NSControlSizeSmall;
    self.languageDownloadButton.bezelStyle = NSBezelStyleRounded;
    [self.languageDownloadButton setContentHuggingPriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationHorizontal];
    [self.languageDownloadButton setAccessibilityLabel:@"Download language model"];

    self.languageStatusLabel = tf_settings_label(@"", [NSFont systemFontOfSize:11.5], [NSColor secondaryLabelColor]);
    [self.languageStatusLabel setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];

    self.languageProgressIndicator = [[NSProgressIndicator alloc] initWithFrame:NSZeroRect];
    self.languageProgressIndicator.translatesAutoresizingMaskIntoConstraints = NO;
    self.languageProgressIndicator.controlSize = NSControlSizeSmall;
    self.languageProgressIndicator.minValue = 0.0;
    self.languageProgressIndicator.maxValue = 1.0;
    self.languageProgressIndicator.displayedWhenStopped = YES;
    [self.languageProgressIndicator setAccessibilityLabel:@"Language model download progress"];
    [self.languageProgressIndicator.widthAnchor constraintEqualToConstant:110.0].active = YES;

    NSView *modelIcon = [[NSImageView alloc] initWithFrame:NSZeroRect];
    ((NSImageView *)modelIcon).image = tf_settings_symbol(@"shippingbox", 15.0, NSFontWeightRegular, @"Speech model");
    ((NSImageView *)modelIcon).contentTintColor = [NSColor secondaryLabelColor];
    modelIcon.translatesAutoresizingMaskIntoConstraints = NO;
    [modelIcon.widthAnchor constraintEqualToConstant:20.0].active = YES;
    [modelIcon.heightAnchor constraintEqualToConstant:20.0].active = YES;
    NSTextField *modelTitle = tf_settings_label(@"Speech model", [NSFont systemFontOfSize:13.0], [NSColor labelColor]);
    NSStackView *modelText = tf_settings_vstack(@[modelTitle, self.languageStatusLabel], 2.0);
    NSStackView *modelLeading = tf_settings_hstack(@[modelIcon, modelText], 10.0);
    NSStackView *modelTrailing = tf_settings_hstack(@[self.languageProgressIndicator, self.languageDownloadButton], 8.0);
    self.languageAccessoryRow = tf_settings_row_custom(modelLeading, modelTrailing, 44.0);
    tf_settings_register_row(self.registry, self.pageId, @"Speech model",
                             @"Active speech model status, size, and download.", self.languageAccessoryRow);

    NSView *languageRow = tf_settings_popup_row(self.registry, self.pageId, @"Recognition language",
                                                @"Choose the language TinyFlow transcribes.", @"globe",
                                                self.languagePopup);
    NSView *languageCard = tf_settings_card(@[languageRow, self.languageAccessoryRow]);

    // Shortcut controls
    self.shortcutKeyPopup = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
    self.shortcutKeyPopup.target = self;
    self.shortcutKeyPopup.action = @selector(shortcutKeyChanged:);
    [self.shortcutKeyPopup.widthAnchor constraintGreaterThanOrEqualToConstant:150.0].active = YES;
    const TFShortcutKeyFamily families[] = {
        TFShortcutKeyFamilyOption, TFShortcutKeyFamilyFn, TFShortcutKeyFamilyCommand,
        TFShortcutKeyFamilyControl, TFShortcutKeyFamilyShift, TFShortcutKeyFamilyOff,
    };
    const char *familyTitles[] = { "Option (⌥)", "Fn (Globe)", "Command (⌘)", "Control (⌃)", "Shift (⇧)", "Off" };
    for (size_t i = 0; i < sizeof(families) / sizeof(families[0]); i++) {
        [self.shortcutKeyPopup addItemWithTitle:[NSString stringWithUTF8String:familyTitles[i]]];
        self.shortcutKeyPopup.lastItem.representedObject = tf_shortcut_key_family_pref_value(families[i]);
    }
    self.shortcutKeyPopup.toolTip = @"Key to hold or double-tap for dictation.";

    self.shortcutSidePopup = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
    self.shortcutSidePopup.target = self;
    self.shortcutSidePopup.action = @selector(shortcutSideChanged:);
    [self.shortcutSidePopup.widthAnchor constraintGreaterThanOrEqualToConstant:110.0].active = YES;
    [self.shortcutSidePopup addItemWithTitle:@"Left"];
    self.shortcutSidePopup.lastItem.representedObject = tf_shortcut_side_pref_value(TFShortcutSideLeft);
    [self.shortcutSidePopup addItemWithTitle:@"Right"];
    self.shortcutSidePopup.lastItem.representedObject = tf_shortcut_side_pref_value(TFShortcutSideRight);
    [self.shortcutSidePopup addItemWithTitle:@"Either"];
    self.shortcutSidePopup.lastItem.representedObject = tf_shortcut_side_pref_value(TFShortcutSideEither);

    self.shortcutModePopup = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
    self.shortcutModePopup.target = self;
    self.shortcutModePopup.action = @selector(shortcutModeChanged:);
    [self.shortcutModePopup.widthAnchor constraintGreaterThanOrEqualToConstant:170.0].active = YES;
    [self.shortcutModePopup addItemWithTitle:@"Hold"];
    self.shortcutModePopup.lastItem.representedObject = tf_shortcut_mode_pref_value(TFShortcutModeHold);
    [self.shortcutModePopup addItemWithTitle:@"Double-tap"];
    self.shortcutModePopup.lastItem.representedObject = tf_shortcut_mode_pref_value(TFShortcutModeDoubleTap);
    [self.shortcutModePopup addItemWithTitle:@"Hold or double-tap"];
    self.shortcutModePopup.lastItem.representedObject = tf_shortcut_mode_pref_value(TFShortcutModeHoldOrDoubleTap);

    self.dictationKeycaps = [[NSStackView alloc] initWithFrame:NSZeroRect];
    self.dictationKeycaps.translatesAutoresizingMaskIntoConstraints = NO;
    self.dictationKeycaps.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    self.dictationKeycaps.alignment = NSLayoutAttributeCenterY;
    self.dictationKeycaps.spacing = 3.0;
    [self.dictationKeycaps setAccessibilityElement:YES];
    [self.dictationKeycaps setAccessibilityRole:NSAccessibilityStaticTextRole];

    self.shortcutKeycaps = [[NSStackView alloc] initWithFrame:NSZeroRect];
    self.shortcutKeycaps.translatesAutoresizingMaskIntoConstraints = NO;
    self.shortcutKeycaps.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    self.shortcutKeycaps.alignment = NSLayoutAttributeCenterY;
    self.shortcutKeycaps.spacing = 3.0;
    [self.shortcutKeycaps setAccessibilityElement:YES];
    [self.shortcutKeycaps setAccessibilityRole:NSAccessibilityStaticTextRole];

    self.toggleShortcutRecordButton = [NSButton buttonWithTitle:@"Record…" target:self action:@selector(toggleShortcutRecordClicked:)];
    self.toggleShortcutRecordButton.translatesAutoresizingMaskIntoConstraints = NO;
    self.toggleShortcutRecordButton.controlSize = NSControlSizeSmall;
    self.toggleShortcutRecordButton.bezelStyle = NSBezelStyleRounded;
    self.toggleShortcutRecordButton.toolTip = @"Record an optional global start/stop shortcut.";
    [self.toggleShortcutRecordButton setAccessibilityLabel:@"Record toggle shortcut"];
    [self.toggleShortcutRecordButton setContentHuggingPriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationHorizontal];

    self.toggleShortcutClearButton = [NSButton buttonWithTitle:@"Clear" target:self action:@selector(toggleShortcutClearClicked:)];
    self.toggleShortcutClearButton.translatesAutoresizingMaskIntoConstraints = NO;
    self.toggleShortcutClearButton.controlSize = NSControlSizeSmall;
    self.toggleShortcutClearButton.bezelStyle = NSBezelStyleRounded;
    self.toggleShortcutClearButton.hidden = YES;
    [self.toggleShortcutClearButton setAccessibilityLabel:@"Clear toggle shortcut"];
    [self.toggleShortcutClearButton setContentHuggingPriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationHorizontal];

    NSView *shortcutTrailing = tf_settings_hstack(@[self.shortcutKeycaps, self.toggleShortcutRecordButton, self.toggleShortcutClearButton], 6.0);
    NSView *shortcutCard = tf_settings_card(@[
        tf_settings_popup_row(self.registry, self.pageId, @"Dictation key",
                             @"Modifier key for hold or double-tap dictation.", @"keyboard",
                             self.shortcutKeyPopup),
        tf_settings_popup_row(self.registry, self.pageId, @"Key side",
                             @"Which side of the keyboard to watch.", @"rectangle.split.2x1",
                             self.shortcutSidePopup),
        tf_settings_popup_row(self.registry, self.pageId, @"Activation",
                             @"How the dictation key starts and stops recording.", @"hand.tap",
                             self.shortcutModePopup),
        tf_settings_button_row(self.registry, self.pageId, @"Shortcut preview",
                               @"Current dictation key and activation mode.", @"keyboard.badge.ellipsis",
                               self.dictationKeycaps),
        tf_settings_button_row(self.registry, self.pageId, @"Toggle shortcut",
                               @"Optional global start/stop shortcut. Does not require Input Monitoring.",
                               @"command", shortcutTrailing),
    ]);

    self.toggleShortcutFeedbackLabel = tf_settings_caption(@"");
    self.toggleShortcutFeedbackLabel.hidden = YES;
    [self.toggleShortcutFeedbackLabel setAccessibilityLabel:@"Toggle shortcut status"];
    self.toggleShortcutFeedbackRow = [[NSView alloc] initWithFrame:NSZeroRect];
    self.toggleShortcutFeedbackRow.translatesAutoresizingMaskIntoConstraints = NO;
    self.toggleShortcutFeedbackRow.hidden = YES;
    [self.toggleShortcutFeedbackRow addSubview:self.toggleShortcutFeedbackLabel];
    [NSLayoutConstraint activateConstraints:@[
        [self.toggleShortcutFeedbackLabel.topAnchor constraintEqualToAnchor:self.toggleShortcutFeedbackRow.topAnchor],
        [self.toggleShortcutFeedbackLabel.leadingAnchor constraintEqualToAnchor:self.toggleShortcutFeedbackRow.leadingAnchor constant:2.0],
        [self.toggleShortcutFeedbackLabel.trailingAnchor constraintEqualToAnchor:self.toggleShortcutFeedbackRow.trailingAnchor constant:-2.0],
        [self.toggleShortcutFeedbackLabel.bottomAnchor constraintEqualToAnchor:self.toggleShortcutFeedbackRow.bottomAnchor],
    ]];

    // Dictation action card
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

    self.liveStatusLabel = tf_settings_label(@"", [NSFont systemFontOfSize:11.5], [NSColor secondaryLabelColor]);
    self.liveStatusLabel.alignment = NSTextAlignmentCenter;
    self.liveStatusLabel.hidden = YES;

    self.autoPasteSwitch = [[NSSwitch alloc] initWithFrame:NSZeroRect];
    self.autoPasteSwitch.target = self;
    self.autoPasteSwitch.action = @selector(autoPasteToggled:);
    self.autoPasteSwitch.toolTip = @"Paste transcripts into the active field.";

    NSView *dictationCard = tf_settings_card(@[
        tf_settings_button_row(self.registry, self.pageId, @"Dictation",
                               @"Start or stop dictation, or copy your last transcript.", @"waveform",
                               tf_settings_hstack(@[self.toggleButton, self.lastCopyButton], 8.0)),
        tf_settings_switch_row(self.registry, self.pageId, @"Auto-paste",
                               @"Insert transcripts into the active field with ⌘V when permitted.",
                               @"doc.on.clipboard", self.autoPasteSwitch),
    ]);

    // Permissions card
    self.permissionsSummaryDot = tf_settings_dot_view(10.0);
    self.permissionsSummaryLabel = tf_settings_label(@"All permissions granted", [NSFont systemFontOfSize:12.5], [NSColor labelColor]);
    [self.permissionsSummaryLabel setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
    NSView *permSummaryLeading = tf_settings_hstack(@[self.permissionsSummaryDot, self.permissionsSummaryLabel], 7.0);

    self.permissionsFixButton = [NSButton buttonWithTitle:@"Fix" target:self action:@selector(fixPermissionsClicked:)];
    self.permissionsFixButton.translatesAutoresizingMaskIntoConstraints = NO;
    self.permissionsFixButton.controlSize = NSControlSizeSmall;
    self.permissionsFixButton.bezelStyle = NSBezelStyleRounded;
    self.permissionsFixButton.hidden = YES;
    [self.permissionsFixButton setContentHuggingPriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationHorizontal];
    [self.permissionsFixButton setAccessibilityLabel:@"Fix missing permissions"];

    self.permissionsDisclosureButton = [[NSButton alloc] initWithFrame:NSZeroRect];
    self.permissionsDisclosureButton.translatesAutoresizingMaskIntoConstraints = NO;
    self.permissionsDisclosureButton.bezelStyle = NSBezelStyleDisclosure;
    self.permissionsDisclosureButton.buttonType = NSButtonTypeOnOff;
    self.permissionsDisclosureButton.title = @"";
    self.permissionsDisclosureButton.target = self;
    self.permissionsDisclosureButton.action = @selector(togglePermissionsDisclosure:);
    [self.permissionsDisclosureButton setAccessibilityLabel:@"Permission details"];
    [self.permissionsDisclosureButton setAccessibilityValue:@"Collapsed"];
    NSView *permSummaryTrailing = tf_settings_hstack(@[self.permissionsFixButton, self.permissionsDisclosureButton], 6.0);
    NSView *permSummaryRow = tf_settings_row_custom(permSummaryLeading, permSummaryTrailing, 44.0);
    NSClickGestureRecognizer *rowClick = [[NSClickGestureRecognizer alloc] initWithTarget:self action:@selector(togglePermissionsDisclosure:)];
    [permSummaryRow addGestureRecognizer:rowClick];
    tf_settings_register_row(self.registry, self.pageId, @"Permissions",
                             @"Microphone, Input Monitoring, and Accessibility status.", permSummaryRow);

    NSImageView *md = nil, *ad = nil, *fd = nil;
    NSTextField *ms = nil, *as = nil, *fs = nil;
    NSButton *mb = nil, *ab = nil, *fb = nil;
    NSView *micRow = [self permRowLabel:@"Microphone" dot:&md status:&ms button:&mb title:@"Allow…" action:@selector(requestMicAccess:)];
    NSView *fnRow = [self permRowLabel:@"Input Monitoring" dot:&fd status:&fs button:&fb title:@"Repair…" action:@selector(requestFnAccess:)];
    NSView *axRow = [self permRowLabel:@"Accessibility" dot:&ad status:&as button:&ab title:@"Repair…" action:@selector(requestAccessibility:)];
    self.micDot = md; self.micStatus = ms; self.micBtn = mb;
    self.fnDot = fd; self.fnStatus = fs; self.fnBtn = fb;
    self.axDot = ad; self.axStatus = as; self.axBtn = ab;

    NSString *appPath = tf_settings_running_app_path();
    self.appPathLabel = tf_general_path_label(appPath);
    self.revealBtn = [NSButton buttonWithTitle:@"Reveal" target:self action:@selector(revealAppInFinder:)];
    self.revealBtn.translatesAutoresizingMaskIntoConstraints = NO;
    self.revealBtn.controlSize = NSControlSizeSmall;
    self.revealBtn.bezelStyle = NSBezelStyleRounded;
    [self.revealBtn setContentHuggingPriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationHorizontal];
    [self.revealBtn setAccessibilityLabel:@"Reveal TinyFlow in Finder"];
    self.relaunchBtn = [NSButton buttonWithTitle:@"Restart" target:self action:@selector(relaunchApp:)];
    self.relaunchBtn.translatesAutoresizingMaskIntoConstraints = NO;
    self.relaunchBtn.controlSize = NSControlSizeSmall;
    self.relaunchBtn.bezelStyle = NSBezelStyleRounded;
    [self.relaunchBtn setContentHuggingPriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationHorizontal];
    [self.relaunchBtn setAccessibilityLabel:@"Restart TinyFlow"];

    NSView *helperContent = tf_settings_vstack(@[
        tf_settings_caption(@"If already on for an older build, remove old TinyFlow entries, add this app (+), then restart."),
        tf_settings_hstack(@[self.appPathLabel, self.revealBtn, self.relaunchBtn], 6.0),
    ], 5.0);
    for (NSView *subview in ((NSStackView *)helperContent).arrangedSubviews) {
        [subview.widthAnchor constraintEqualToAnchor:helperContent.widthAnchor].active = YES;
    }
    NSView *helperPad = [[NSView alloc] initWithFrame:NSZeroRect];
    helperPad.translatesAutoresizingMaskIntoConstraints = NO;
    [helperPad addSubview:helperContent];
    [NSLayoutConstraint activateConstraints:@[
        [helperContent.topAnchor constraintEqualToAnchor:helperPad.topAnchor constant:9.0],
        [helperContent.leadingAnchor constraintEqualToAnchor:helperPad.leadingAnchor constant:14.0],
        [helperContent.trailingAnchor constraintEqualToAnchor:helperPad.trailingAnchor constant:-14.0],
        [helperContent.bottomAnchor constraintEqualToAnchor:helperPad.bottomAnchor constant:-10.0],
    ]];
    NSView *helperDivider = tf_general_divider_row();
    NSStackView *helperStack = tf_settings_vstack(@[helperDivider, helperPad], 0.0);
    [helperDivider.widthAnchor constraintEqualToAnchor:helperStack.widthAnchor].active = YES;
    [helperPad.widthAnchor constraintEqualToAnchor:helperStack.widthAnchor].active = YES;
    helperStack.hidden = YES;
    self.appHelperView = helperStack;

    NSStackView *permDetailStack = tf_settings_vstack(@[
        micRow,
        tf_general_divider_row(),
        fnRow,
        tf_general_divider_row(),
        axRow,
        self.appHelperView,
    ], 0.0);
    for (NSView *view in permDetailStack.arrangedSubviews) {
        [view.widthAnchor constraintEqualToAnchor:permDetailStack.widthAnchor].active = YES;
    }
    permDetailStack.hidden = YES;
    self.permissionsDetailView = permDetailStack;

    NSStackView *permContent = tf_settings_vstack(@[permSummaryRow, self.permissionsDetailView], 0.0);
    [permSummaryRow.widthAnchor constraintEqualToAnchor:permContent.widthAnchor].active = YES;
    [self.permissionsDetailView.widthAnchor constraintEqualToAnchor:permContent.widthAnchor].active = YES;
    NSView *permissionsCard = tf_settings_card_custom(permContent);

    self.duplicateWarningLabel = tf_settings_caption(@"");
    self.duplicateWarningLabel.hidden = YES;
    self.duplicateWarningLabel.textColor = [NSColor systemOrangeColor];
    [self.duplicateWarningLabel setAccessibilityLabel:@"Duplicate TinyFlow warning"];

    self.setupButton = [NSButton buttonWithTitle:@"Open Setup…" target:self action:@selector(openSetup:)];
    self.setupButton.translatesAutoresizingMaskIntoConstraints = NO;
    self.setupButton.controlSize = NSControlSizeSmall;
    self.setupButton.bezelStyle = NSBezelStyleRounded;
    [self.setupButton setAccessibilityLabel:@"Open guided setup"];
    NSView *setupCard = tf_settings_card(@[
        tf_settings_button_row(self.registry, self.pageId, @"Setup",
                               @"Revisit guided setup and practice dictation.", @"wand.and.stars",
                               self.setupButton),
    ]);

    NSStackView *stack = tf_settings_vstack(@[
        tf_settings_section_header(@"Language & Model"),
        languageCard,
        tf_settings_section_header(@"Dictation Shortcut"),
        shortcutCard,
        self.toggleShortcutFeedbackRow,
        tf_settings_section_header(@"Dictation"),
        dictationCard,
        self.liveStatusLabel,
        tf_settings_section_header(@"Permissions"),
        permissionsCard,
        self.duplicateWarningLabel,
        setupCard,
    ], 10.0);
    [stack setCustomSpacing:18.0 afterView:languageCard];
    [stack setCustomSpacing:18.0 afterView:shortcutCard];
    [stack setCustomSpacing:18.0 afterView:dictationCard];
    [stack setCustomSpacing:18.0 afterView:permissionsCard];
    for (NSView *view in stack.arrangedSubviews) {
        [view.widthAnchor constraintEqualToAnchor:stack.widthAnchor].active = YES;
    }
    self.view = stack;

    self.permissionPollRemaining = kTFGeneralPermissionPollMaxTicks;
    [self refreshPage];
    [self refreshLanguageControls:YES];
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
                  button:(NSButton * _Nonnull * _Nonnull)button
                   title:(NSString *)title
                  action:(SEL)action {
    *dot = tf_settings_dot_view(10.0);
    NSTextField *nameLabel = tf_settings_label(name, [NSFont systemFontOfSize:12.5], [NSColor labelColor]);
    [nameLabel setContentCompressionResistancePriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationHorizontal];
    NSView *leading = tf_settings_hstack(@[*dot, nameLabel], 7.0);

    *status = tf_settings_label(@"", [NSFont systemFontOfSize:12.0], [NSColor secondaryLabelColor]);
    [*status setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
    *button = [NSButton buttonWithTitle:title target:self action:action];
    (*button).translatesAutoresizingMaskIntoConstraints = NO;
    (*button).controlSize = NSControlSizeSmall;
    (*button).bezelStyle = NSBezelStyleRounded;
    [*button setContentHuggingPriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationHorizontal];
    NSView *trailing = tf_settings_hstack(@[*status, *button], 8.0);
    return tf_settings_row_custom(leading, trailing, 34.0);
}

#pragma mark - Language & Model

- (void)refreshLanguageControls:(BOOL)reloadMenu {
    NSString *active = tf_setting_language();
    NSString *candidate = tf_bridge_language_candidate();
    NSString *selected = candidate ?: active;
    if (reloadMenu || self.languagePopup.numberOfItems == 0) {
        tf_bridge_fill_languages(self.languagePopup, selected, NO);
    } else {
        for (NSMenuItem *item in self.languagePopup.itemArray) {
            if ([item.representedObject isEqual:selected]) {
                [self.languagePopup selectItem:item];
                break;
            }
        }
    }
    self.languagePopup.toolTip = self.languagePopup.titleOfSelectedItem;

    NSDictionary<NSString *, id> *entry = tf_bridge_language_entry(selected);
    BOOL needsDownload = (entry != nil && tf_model_url_for_language(selected) == nil);
    BOOL downloading = tf_bridge_language_downloading();
    double progress = tf_bridge_language_progress();
    NSError *error = tf_bridge_language_error();
    self.languagePopup.enabled = !downloading;
    self.languageDownloadButton.hidden = (!needsDownload || downloading);
    self.languageDownloadButton.title = (error == nil) ? @"Download" : @"Retry Download";

    NSProgressIndicator *indicator = self.languageProgressIndicator;
    indicator.hidden = !downloading;
    if (downloading) {
        BOOL indeterminate = (progress < 0.0);
        indicator.indeterminate = indeterminate;
        if (indeterminate) {
            [indicator startAnimation:nil];
        } else {
            [indicator stopAnimation:nil];
            indicator.doubleValue = progress;
        }
    } else {
        [indicator stopAnimation:nil];
    }

    NSString *name = tf_bridge_language_display_name(selected);
    NSString *size = @"";
    if (entry != nil) {
        NSNumber *bytes = [entry[@"bytes"] isKindOfClass:NSNumber.class] ? entry[@"bytes"] : nil;
        if (bytes != nil) {
            size = [NSByteCountFormatter stringFromByteCount:bytes.longLongValue
                                                  countStyle:NSByteCountFormatterCountStyleFile];
        }
    }
    NSString *detail = @"";
    NSColor *color = [NSColor secondaryLabelColor];
    if (downloading) {
        detail = progress < 0.0
            ? [NSString stringWithFormat:@"Preparing %@…", name]
            : [NSString stringWithFormat:@"Downloading %@ (%.0f%%)…", name, progress * 100.0];
    } else if (needsDownload) {
        if (error != nil) {
            detail = size.length > 0 ? [NSString stringWithFormat:@"Download failed · %@", size]
                                     : @"Download failed";
            color = [NSColor systemOrangeColor];
        } else {
            detail = size.length > 0 ? [NSString stringWithFormat:@"Not downloaded · %@", size]
                                     : @"Not downloaded";
        }
    } else if (entry != nil) {
        detail = size.length > 0 ? [NSString stringWithFormat:@"%@ · Installed · %@", name, size]
                                 : [NSString stringWithFormat:@"%@ · Installed", name];
    }
    self.languageStatusLabel.stringValue = detail;
    self.languageStatusLabel.textColor = color;
    self.languageStatusLabel.toolTip = error.localizedDescription;
}

- (void)languageChanged:(NSPopUpButton *)sender {
    NSString *code = tf_settings_popup_value(sender);
    if (code.length == 0) return;
    tf_bridge_language_select_code(code);
}

- (void)downloadLanguage:(id _Nullable)sender {
    (void)sender;
    NSString *code = tf_bridge_language_candidate() ?: tf_setting_language();
    if (code.length == 0) return;
    tf_bridge_language_start_install(code);
}

- (void)menuNeedsUpdate:(NSMenu *)menu {
    (void)menu;
}

#pragma mark - Shortcut Controls

- (void)refreshDictationKeycapDisplay {
    TFShortcutKeyFamily family = tf_setting_shortcut_key_family();
    TFShortcutSide side = tf_general_effective_side(family, tf_setting_shortcut_side());
    TFShortcutMode mode = tf_setting_shortcut_mode();
    for (NSView *view in [self.dictationKeycaps.arrangedSubviews copy]) {
        [self.dictationKeycaps removeArrangedSubview:view];
        [view removeFromSuperview];
    }
    NSArray<NSString *> *titles = tf_shortcut_keycap_titles(family, side);
    if (titles.count == 0) {
        [self.dictationKeycaps addArrangedSubview:[[TFSettingKeycapView alloc] initWithTitle:@"Off"]];
    } else {
        for (NSString *title in titles) {
            [self.dictationKeycaps addArrangedSubview:[[TFSettingKeycapView alloc] initWithTitle:title]];
        }
    }
    NSString *phrase = tf_shortcut_mode_phrase(family, side, mode);
    if (family == TFShortcutKeyFamilyOff || phrase.length == 0) {
        [self.dictationKeycaps setAccessibilityLabel:@"Dictation shortcut is off"];
        self.dictationKeycaps.toolTip = @"The dictation shortcut is off.";
    } else {
        [self.dictationKeycaps setAccessibilityLabel:phrase];
        self.dictationKeycaps.toolTip = [NSString stringWithFormat:@"%@ starts or stops dictation.", phrase];
    }
}

- (void)refreshShortcutControls {
    TFShortcutKeyFamily family = tf_setting_shortcut_key_family();
    TFShortcutSide side = tf_general_effective_side(family, tf_setting_shortcut_side());
    TFShortcutMode mode = tf_setting_shortcut_mode();
    NSString *familyValue = tf_shortcut_key_family_pref_value(family);
    for (NSMenuItem *item in self.shortcutKeyPopup.itemArray) {
        if ([item.representedObject isEqual:familyValue]) {
            [self.shortcutKeyPopup selectItem:item];
            break;
        }
    }
    NSString *sideValue = tf_shortcut_side_pref_value(side);
    for (NSMenuItem *item in self.shortcutSidePopup.itemArray) {
        if ([item.representedObject isEqual:sideValue]) {
            [self.shortcutSidePopup selectItem:item];
            break;
        }
    }
    NSString *modeValue = tf_shortcut_mode_pref_value(mode);
    for (NSMenuItem *item in self.shortcutModePopup.itemArray) {
        if ([item.representedObject isEqual:modeValue]) {
            [self.shortcutModePopup selectItem:item];
            break;
        }
    }
    BOOL sideRelevant = (family != TFShortcutKeyFamilyOff && family != TFShortcutKeyFamilyFn);
    self.shortcutSidePopup.enabled = sideRelevant;
    self.shortcutModePopup.enabled = (family != TFShortcutKeyFamilyOff);
    self.shortcutKeyPopup.toolTip = self.shortcutKeyPopup.titleOfSelectedItem;
    self.shortcutSidePopup.toolTip = sideRelevant
        ? self.shortcutSidePopup.titleOfSelectedItem
        : (family == TFShortcutKeyFamilyFn ? @"Fn is a single key; side is Either." : @"Dictation shortcut is off.");
    self.shortcutModePopup.toolTip = self.shortcutModePopup.enabled
        ? self.shortcutModePopup.titleOfSelectedItem
        : @"Dictation shortcut is off.";
    [self refreshDictationKeycapDisplay];
}

- (void)shortcutKeyChanged:(NSPopUpButton *)sender {
    TFShortcutKeyFamily family = tf_shortcut_key_family_from_pref_value(tf_settings_popup_value(sender));
    tf_set_pref_shortcut_key_family(family);
    if ((family == TFShortcutKeyFamilyFn || family == TFShortcutKeyFamilyOff) &&
        tf_setting_shortcut_side() != TFShortcutSideEither) {
        tf_set_pref_shortcut_side(TFShortcutSideEither);
    }
    if (family != TFShortcutKeyFamilyOff && !tf_fn_access_ready()) {
        tf_request_fn_access();
        [self resetPermissionPollBudget];
        [self refreshPermissions];
    }
    [self refreshShortcutControls];
}

- (void)shortcutSideChanged:(NSPopUpButton *)sender {
    tf_set_pref_shortcut_side(tf_shortcut_side_from_pref_value(tf_settings_popup_value(sender)));
    [self refreshShortcutControls];
}

- (void)shortcutModeChanged:(NSPopUpButton *)sender {
    tf_set_pref_shortcut_mode(tf_shortcut_mode_from_pref_value(tf_settings_popup_value(sender)));
    [self refreshShortcutControls];
}

- (void)refreshDictationControls {
    [self refreshShortcutControls];
    self.lastCopyButton.enabled = tf_has_last_transcript();
    self.autoPasteSwitch.state = tf_setting_auto_paste() ? NSControlStateValueOn : NSControlStateValueOff;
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

#pragma mark - Toggle Shortcut Recorder

- (void)setToggleShortcutFeedback:(NSString *)text color:(NSColor *)color {
    NSString *shown = text ?: @"";
    self.toggleShortcutFeedbackLabel.stringValue = shown;
    self.toggleShortcutFeedbackLabel.textColor = color ?: [NSColor secondaryLabelColor];
    BOOL show = (shown.length > 0);
    self.toggleShortcutFeedbackLabel.hidden = !show;
    self.toggleShortcutFeedbackRow.hidden = !show;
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
        [self.shortcutKeycaps addArrangedSubview:[[TFSettingKeycapView alloc] initWithTitle:@"Not set"]];
    } else {
        for (NSString *title in titles) {
            [self.shortcutKeycaps addArrangedSubview:[[TFSettingKeycapView alloc] initWithTitle:title]];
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
    __weak TFSettingsGeneralPage *weakSelf = self;
    self.shortcutMonitor = [NSEvent addLocalMonitorForEventsMatchingMask:(NSEventMaskKeyDown | NSEventMaskFlagsChanged)
                                                                  handler:^NSEvent * _Nullable(NSEvent *event) {
        TFSettingsGeneralPage *s = weakSelf;
        if (s == nil || !s.recordingToggleShortcut) return event;
        if (event.type == NSEventTypeKeyDown) {
            uint32_t mods = tf_general_carbon_modifiers(event.modifierFlags);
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
    if (!self.recordingToggleShortcut) return NO;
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

#pragma mark - Dictation Actions & Live Status

- (void)toggleDictation:(id _Nullable)sender {
    (void)sender;
    tf_request_dictation_toggle();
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
    __weak TFSettingsGeneralPage *weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        TFSettingsGeneralPage *s = weakSelf;
        if (s == nil || s.transientStatusSeq != seq) return;
        s.showingTransientStatus = NO;
        [s refreshLiveStatus];
    });
}

- (void)refreshLiveStatus {
    self.lastCopyButton.enabled = tf_has_last_transcript();
    uint32_t status = tf_bridge_last_status();
    NSString *detail = tf_bridge_last_detail() ?: @"";
    tf_settings_style_toggle(self.toggleButton, status);
    if (status == TF_READY) {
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
    if (status == TF_STARTING) {
        text = detail;
    } else if (status == TF_RECORDING) {
        text = (detail.length > 0) ? detail : @"Listening…";
        color = [NSColor systemRedColor];
    } else if (status == TF_TRANSCRIBING) {
        text = detail;
        color = [NSColor systemBlueColor];
    } else if (status == TF_EMPTY) {
        text = (detail.length > 0) ? detail : @"No speech detected";
    } else if (status == TF_DONE) {
        text = (detail.length > 0) ? detail : @"Done";
        color = [NSColor systemGreenColor];
    } else if (status == TF_MICROPHONE_ERROR || status == TF_RECOGNITION_ERROR || status == TF_HOTKEY_ERROR) {
        text = (detail.length > 0) ? detail : tf_settings_status_title(status);
        color = [NSColor systemOrangeColor];
    }
    self.liveStatusLabel.stringValue = text;
    self.liveStatusLabel.textColor = color;
    self.liveStatusLabel.toolTip = (text.length > 0) ? text : nil;
    self.liveStatusLabel.hidden = (text.length == 0);
}

#pragma mark - Auto-paste

- (void)autoPasteToggled:(NSSwitch *)sender {
    BOOL on = (sender.state == NSControlStateValueOn);
    tf_set_pref_auto_paste(on);
    if (on && !tf_auto_paste_access_ready()) {
        tf_prompt_accessibility();
        [self resetPermissionPollBudget];
        [self refreshPermissions];
    }
}

#pragma mark - Permissions

- (BOOL)hasPendingEnabledPermission {
    AVAuthorizationStatus mic = [AVCaptureDevice authorizationStatusForMediaType:AVMediaTypeAudio];
    BOOL micReady = (mic == AVAuthorizationStatusAuthorized);
    BOOL modifierOn = (tf_setting_shortcut_key_family() != TFShortcutKeyFamilyOff);
    BOOL fnReady = tf_fn_access_ready();
    BOOL axOn = tf_setting_auto_paste();
    BOOL axFullReady = (tf_auto_paste_access_ready() && tf_auto_paste_ax_trusted());
    return !micReady || (modifierOn && !fnReady) || (axOn && !axFullReady);
}

- (void)resetPermissionPollBudget {
    self.permissionPollRemaining = kTFGeneralPermissionPollMaxTicks;
}

- (void)stopPermissionPolling {
    if (self.permissionPollTimer != nil) {
        [self.permissionPollTimer invalidate];
        self.permissionPollTimer = nil;
    }
}

- (void)schedulePermissionPollingIfNeeded {
    NSWindow *window = self.view.window;
    BOOL visible = (window != nil && window.isVisible);
    BOOL shouldPoll = (visible &&
                       self.permissionPollRemaining > 0 &&
                       ([self hasPendingEnabledPermission] || self.permissionsExpanded));
    if (!shouldPoll) {
        [self stopPermissionPolling];
        return;
    }
    if (self.permissionPollTimer != nil) return;
    __weak TFSettingsGeneralPage *weakSelf = self;
    NSTimer *timer = [NSTimer timerWithTimeInterval:kTFGeneralPermissionPollInterval
                                            repeats:YES
                                              block:^(NSTimer * _Nonnull t) {
        (void)t;
        [weakSelf permissionPollTick];
    }];
    [[NSRunLoop mainRunLoop] addTimer:timer forMode:NSRunLoopCommonModes];
    self.permissionPollTimer = timer;
}

- (void)permissionPollTick {
    NSWindow *window = self.view.window;
    if (window == nil || !window.isVisible || self.permissionPollRemaining <= 0) {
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
    [self refreshDuplicateWarning];
}

- (void)handleWindowDidBecomeKey {
    [self resetPermissionPollBudget];
    [self schedulePermissionPollingIfNeeded];
}

- (void)handleWindowWillClose {
    [self stopPermissionPolling];
    if (self.recordingToggleShortcut) {
        self.recordingToggleShortcut = NO;
    }
    [self removeShortcutMonitor];
}

- (void)setPermissionsExpanded:(BOOL)expanded animated:(BOOL)animated {
    (void)animated;
    self.permissionsExpanded = expanded;
    self.permissionsDisclosureButton.state = expanded ? NSControlStateValueOn : NSControlStateValueOff;
    [self.permissionsDisclosureButton setAccessibilityValue:(expanded ? @"Expanded" : @"Collapsed")];
    self.permissionsDetailView.hidden = !expanded;
    if (expanded) {
        [self resetPermissionPollBudget];
        [self refreshPermissions];
    } else {
        [self schedulePermissionPollingIfNeeded];
    }
}

- (void)togglePermissionsDisclosure:(id _Nullable)sender {
    (void)sender;
    [self setPermissionsExpanded:!self.permissionsExpanded animated:YES];
}

- (void)refreshPermissions {
    AVAuthorizationStatus mic = [AVCaptureDevice authorizationStatusForMediaType:AVMediaTypeAudio];
    BOOL denied = tf_general_mic_denied(mic);
    BOOL micReady = (mic == AVAuthorizationStatusAuthorized);
    NSString *mt = micReady ? @"Allowed"
                 : (mic == AVAuthorizationStatusNotDetermined) ? @"Not allowed"
                 : (mic == AVAuthorizationStatusDenied) ? @"Denied"
                 : @"Restricted";
    tf_settings_set_dot(self.micDot,
                        micReady ? @"checkmark.circle.fill" : denied ? @"exclamationmark.triangle.fill" : @"circle.dashed",
                        micReady ? [NSColor systemGreenColor] : denied ? [NSColor systemOrangeColor] : [NSColor secondaryLabelColor],
                        10.0, mt);
    self.micStatus.stringValue = mt;
    self.micBtn.title = denied ? @"Open Settings…" : @"Allow…";
    self.micBtn.hidden = micReady;

    BOOL fnReady = tf_fn_access_ready();
    BOOL fnListenGranted = tf_fn_listen_access_granted();
    TFShortcutKeyFamily shortcutFamily = tf_setting_shortcut_key_family();
    BOOL fnOn = (shortcutFamily != TFShortcutKeyFamilyOff);
    NSString *keyName = tf_shortcut_key_display_name(
        shortcutFamily, tf_general_effective_side(shortcutFamily, tf_setting_shortcut_side()));
    NSString *ft = !fnOn ? @"Off"
                 : fnReady ? @"Ready"
                 : fnListenGranted ? @"Listener inactive"
                 : @"Blocked";
    tf_settings_set_dot(self.fnDot,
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
    tf_settings_set_dot(self.axDot,
                        axFullReady ? @"checkmark.circle.fill" : postReady ? @"exclamationmark.circle.fill" : axOn ? @"exclamationmark.circle.fill" : @"circle.dashed",
                        axFullReady ? [NSColor systemGreenColor] : axOn ? [NSColor systemOrangeColor] : [NSColor secondaryLabelColor],
                        10.0, at);
    self.axStatus.stringValue = at;
    self.axBtn.title = postReady ? @"Focus Check…" : @"Repair…";
    self.axBtn.hidden = (axFullReady || !axOn);

    NSInteger attentionCount = 0;
    BOOL anyWarning = NO;
    NSInteger singleKind = 0;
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
    tf_settings_set_dot(self.permissionsSummaryDot,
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

    NSString *path = tf_settings_running_app_path();
    self.appPathLabel.stringValue = path;
    self.appPathLabel.toolTip = path;
    self.appHelperView.hidden = !((fnOn && !fnReady) || (axOn && !axFullReady));
    self.permissionsDetailView.hidden = !self.permissionsExpanded;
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

- (void)openMicSettings:(id _Nullable)sender {
    (void)sender;
    tf_settings_open_mic_privacy();
}

- (void)requestMicAccess:(id _Nullable)sender {
    (void)sender;
    AVAuthorizationStatus status = [AVCaptureDevice authorizationStatusForMediaType:AVMediaTypeAudio];
    if (status == AVAuthorizationStatusNotDetermined) {
        [AVCaptureDevice requestAccessForMediaType:AVMediaTypeAudio completionHandler:^(BOOL granted) {
            (void)granted;
            dispatch_async(dispatch_get_main_queue(), ^{
                tf_bridge_sync_permissions();
            });
        }];
    } else if (tf_general_mic_denied(status)) {
        tf_settings_open_mic_privacy();
    } else {
        [self refreshPermissions];
    }
}

- (void)requestFnAccess:(id _Nullable)sender {
    (void)sender;
    tf_request_fn_access();
    [self refreshPermissions];
}

- (void)requestAccessibility:(id _Nullable)sender {
    (void)sender;
    tf_prompt_accessibility();
    [self refreshPermissions];
}

- (void)openInputMonitoring:(id _Nullable)sender {
    (void)sender;
    tf_settings_open_input_monitoring_privacy();
}

- (void)openAccessibility:(id _Nullable)sender {
    (void)sender;
    tf_settings_open_accessibility_privacy();
}

- (void)revealAppInFinder:(id _Nullable)sender {
    (void)sender;
    tf_settings_reveal_app_in_finder();
}

- (void)relaunchApp:(id _Nullable)sender {
    (void)sender;
    tf_relaunch_app();
}

- (void)openSetup:(id _Nullable)sender {
    (void)sender;
    tf_show_setup();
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
}

#pragma mark - Page Refresh

- (void)refreshPage {
    [self refreshLanguageControls:(self.languagePopup.numberOfItems == 0)];
    [self refreshDictationControls];
    self.autoPasteSwitch.state = tf_setting_auto_paste() ? NSControlStateValueOn : NSControlStateValueOff;
    [self refreshDuplicateWarning];
    [self refreshPermissions];
}

@end

TFSettingPageController *tf_settings_general_page(TFSettingSearchRegistry *registry) {
    TFSettingsGeneralPage *page = [[TFSettingsGeneralPage alloc] initWithPageId:@"general"
                                                                          title:@"General"
                                                                     symbolName:@"gearshape.fill"
                                                                       registry:registry];
    [page buildView];
    return page;
}

NS_ASSUME_NONNULL_END
