// TinyFlow Settings — Application page.
#if !__has_feature(objc_arc)
#error "native/settings_application.m must be compiled with -fobjc-arc"
#endif

#import "settings_pages.h"
#import "../include/tinyflow-updates.h"
#import <ServiceManagement/ServiceManagement.h>

NS_ASSUME_NONNULL_BEGIN

typedef void (^TFUpdateCheckerBlock)(NSString *currentVersion,
                                     TFUpdateChannel channel,
                                     TFUpdateCheckCompletion completion);

@interface TFSettingsApplicationPage : TFSettingPageController
@property (nonatomic, strong) NSSwitch *launchAtLoginSwitch;
@property (nonatomic, strong) NSTextField *launchAtLoginFeedbackLabel;
@property (nonatomic, strong) NSView *launchAtLoginFeedbackRow;
@property (nonatomic, strong) NSSwitch *showDockIconSwitch;

@property (nonatomic, strong) NSSwitch *soundEffectsSwitch;
@property (nonatomic, strong) NSPopUpButton *soundStylePopup;
@property (nonatomic, strong) NSSlider *soundVolumeSlider;
@property (nonatomic, strong) NSTextField *soundVolumeValueLabel;
@property (nonatomic, strong) NSButton *soundSummaryButton;
@property (nonatomic, strong) NSPopover *soundPopover;
@property (nonatomic, strong) NSViewController *soundPopoverController;

@property (nonatomic, strong) NSTextField *interfaceLanguageValueLabel;

@property (nonatomic, strong) NSPopUpButton *updateChannelPopup;
@property (nonatomic, strong) NSButton *checkForUpdatesButton;
@property (nonatomic, strong) NSTextField *updateStatusLabel;
@property (nonatomic, strong) NSButton *updateReleaseButton;
@property (nonatomic, strong, nullable) NSURL *pendingReleaseURL;
@property (nonatomic, copy) TFUpdateCheckerBlock updateChecker;
@property (nonatomic, assign) BOOL updateCheckInProgress;

@property (nonatomic, assign) BOOL refreshingLaunchAtLogin;
@end

@implementation TFSettingsApplicationPage

- (void)buildView {
    self.launchAtLoginSwitch = [[NSSwitch alloc] initWithFrame:NSZeroRect];
    self.launchAtLoginSwitch.target = self;
    self.launchAtLoginSwitch.action = @selector(launchAtLoginToggled:);
    self.launchAtLoginSwitch.toolTip = @"Launch TinyFlow automatically when you log in.";

    self.showDockIconSwitch = [[NSSwitch alloc] initWithFrame:NSZeroRect];
    self.showDockIconSwitch.target = self;
    self.showDockIconSwitch.action = @selector(showDockIconToggled:);
    self.showDockIconSwitch.toolTip = @"Show TinyFlow in the Dock. The menu bar icon stays available.";

    [self buildSoundControls];

    self.interfaceLanguageValueLabel = tf_settings_label(tf_setting_interface_language_display_name(),
                                                         [NSFont systemFontOfSize:13.0],
                                                         [NSColor secondaryLabelColor]);
    self.interfaceLanguageValueLabel.alignment = NSTextAlignmentRight;
    [self.interfaceLanguageValueLabel setAccessibilityLabel:@"Interface language value"];

    self.updateChannelPopup = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
    self.updateChannelPopup.target = self;
    self.updateChannelPopup.action = @selector(updateChannelChanged:);
    [self.updateChannelPopup.widthAnchor constraintGreaterThanOrEqualToConstant:120.0].active = YES;
    [self.updateChannelPopup addItemWithTitle:@"Stable"];
    self.updateChannelPopup.lastItem.representedObject = tf_update_channel_pref_value(TFUpdateChannelStable);
    [self.updateChannelPopup addItemWithTitle:@"Beta"];
    self.updateChannelPopup.lastItem.representedObject = tf_update_channel_pref_value(TFUpdateChannelBeta);

    self.checkForUpdatesButton = [NSButton buttonWithTitle:@"Check for Updates…"
                                                    target:self
                                                    action:@selector(checkForUpdates:)];
    self.checkForUpdatesButton.bezelStyle = NSBezelStyleRounded;
    self.checkForUpdatesButton.toolTip = @"Check GitHub Releases for a newer version. Updates are never installed automatically.";
    [self.checkForUpdatesButton setAccessibilityLabel:@"Check for Updates"];

    self.updateStatusLabel = tf_settings_caption(@"Not checked yet.");
    self.updateStatusLabel.textColor = [NSColor secondaryLabelColor];
    [self.updateStatusLabel setAccessibilityLabel:@"Update check result"];

    self.updateReleaseButton = [NSButton buttonWithTitle:@"Open Release Page"
                                                  target:self
                                                  action:@selector(openReleasePage:)];
    self.updateReleaseButton.bezelStyle = NSBezelStyleRounded;
    self.updateReleaseButton.controlSize = NSControlSizeSmall;
    self.updateReleaseButton.hidden = YES;
    self.updateReleaseButton.toolTip = @"Open the GitHub release page in your browser.";
    [self.updateReleaseButton setAccessibilityLabel:@"Open release page"];

    NSStackView *updateResultStack = tf_settings_vstack(@[self.updateStatusLabel, self.updateReleaseButton], 8.0);
    [self.updateStatusLabel.widthAnchor constraintEqualToAnchor:updateResultStack.widthAnchor].active = YES;

    self.updateChecker = ^(NSString *currentVersion, TFUpdateChannel channel, TFUpdateCheckCompletion completion) {
        tf_update_check_async(currentVersion, channel, completion);
    };

    self.launchAtLoginFeedbackLabel = tf_settings_caption(@"");
    self.launchAtLoginFeedbackLabel.hidden = YES;
    [self.launchAtLoginFeedbackLabel setAccessibilityLabel:@"Launch at Login status"];
    self.launchAtLoginFeedbackRow = [[NSView alloc] initWithFrame:NSZeroRect];
    self.launchAtLoginFeedbackRow.translatesAutoresizingMaskIntoConstraints = NO;
    self.launchAtLoginFeedbackRow.hidden = YES;
    [self.launchAtLoginFeedbackRow addSubview:self.launchAtLoginFeedbackLabel];
    [NSLayoutConstraint activateConstraints:@[
        [self.launchAtLoginFeedbackLabel.topAnchor constraintEqualToAnchor:self.launchAtLoginFeedbackRow.topAnchor],
        [self.launchAtLoginFeedbackLabel.leadingAnchor constraintEqualToAnchor:self.launchAtLoginFeedbackRow.leadingAnchor constant:2.0],
        [self.launchAtLoginFeedbackLabel.trailingAnchor constraintEqualToAnchor:self.launchAtLoginFeedbackRow.trailingAnchor constant:-2.0],
        [self.launchAtLoginFeedbackLabel.bottomAnchor constraintEqualToAnchor:self.launchAtLoginFeedbackRow.bottomAnchor],
    ]];

    NSView *startupCard = tf_settings_card(@[
        tf_settings_switch_row(self.registry, self.pageId, @"Launch at Login",
                               @"Start TinyFlow automatically when you log in.", @"power",
                               self.launchAtLoginSwitch),
        tf_settings_switch_row(self.registry, self.pageId, @"Show Dock icon",
                               @"Show TinyFlow in the Dock. The menu bar icon stays available; clicking the Dock icon opens Settings.",
                               @"dock.rectangle", self.showDockIconSwitch),
    ]);
    [self.launchAtLoginSwitch setAccessibilityLabel:@"Launch at Login"];

    NSView *soundRow = tf_settings_button_row(self.registry, self.pageId, @"Sounds",
                                              @"Play subtle sounds when dictation starts, stops, cancels, or fails.",
                                              @"speaker.wave.2", self.soundSummaryButton);
    NSView *languageRow = tf_settings_button_row(self.registry, self.pageId, @"Interface language",
                                                 @"TinyFlow is available in English only.",
                                                 @"globe", self.interfaceLanguageValueLabel);
    NSView *appearanceCard = tf_settings_card(@[soundRow, languageRow]);

    NSView *updatesCard = tf_settings_card(@[
        tf_settings_popup_row(self.registry, self.pageId, @"Update channel",
                              @"Choose Stable or Beta update notifications.", @"arrow.triangle.2.circlepath",
                              self.updateChannelPopup),
        tf_settings_button_row(self.registry, self.pageId, @"Check for Updates",
                               @"Check GitHub Releases for a newer version. TinyFlow never installs updates automatically.",
                               @"arrow.down.circle", self.checkForUpdatesButton),
    ]);

    NSStackView *stack = tf_settings_vstack(@[
        tf_settings_section_header(@"Startup"),
        startupCard,
        self.launchAtLoginFeedbackRow,
        tf_settings_section_header(@"Appearance"),
        appearanceCard,
        tf_settings_section_header(@"Updates"),
        updatesCard,
        updateResultStack,
    ], 10.0);
    [stack setCustomSpacing:18.0 afterView:self.launchAtLoginFeedbackRow];
    [stack setCustomSpacing:18.0 afterView:appearanceCard];
    for (NSView *view in stack.arrangedSubviews) {
        [view.widthAnchor constraintEqualToAnchor:stack.widthAnchor].active = YES;
    }
    self.view = stack;
    [self refreshPage];
}

- (void)buildSoundControls {
    self.soundEffectsSwitch = [[NSSwitch alloc] initWithFrame:NSZeroRect];
    self.soundEffectsSwitch.target = self;
    self.soundEffectsSwitch.action = @selector(soundEffectsToggled:);
    self.soundEffectsSwitch.toolTip = @"Play subtle sounds when dictation starts, stops, cancels, or fails.";
    self.soundEffectsSwitch.controlSize = NSControlSizeSmall;
    [self.soundEffectsSwitch setAccessibilityLabel:@"Sound effects"];

    self.soundStylePopup = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
    self.soundStylePopup.target = self;
    self.soundStylePopup.action = @selector(soundStyleChanged:);
    [self.soundStylePopup.widthAnchor constraintGreaterThanOrEqualToConstant:130.0].active = YES;
    [self.soundStylePopup addItemWithTitle:@"Classic keys"];
    self.soundStylePopup.lastItem.representedObject = tf_sound_style_pref_value(TFSoundStyleClassicKeys);
    [self.soundStylePopup addItemWithTitle:@"Soft"];
    self.soundStylePopup.lastItem.representedObject = tf_sound_style_pref_value(TFSoundStyleSoft);
    self.soundStylePopup.toolTip = @"Choose the system sound style for dictation cues.";
    [self.soundStylePopup setAccessibilityLabel:@"Sound style"];

    self.soundVolumeSlider = [[NSSlider alloc] initWithFrame:NSZeroRect];
    self.soundVolumeSlider.minValue = 0.0;
    self.soundVolumeSlider.maxValue = 100.0;
    self.soundVolumeSlider.doubleValue = 50.0;
    self.soundVolumeSlider.continuous = YES;
    self.soundVolumeSlider.target = self;
    self.soundVolumeSlider.action = @selector(soundVolumeChanged:);
    self.soundVolumeSlider.toolTip = @"Adjust the volume of dictation sounds.";
    [self.soundVolumeSlider.widthAnchor constraintEqualToConstant:150.0].active = YES;
    [self.soundVolumeSlider setAccessibilityLabel:@"Sound volume"];

    self.soundVolumeValueLabel = tf_settings_label(@"50%",
                                                   [NSFont systemFontOfSize:[NSFont smallSystemFontSize]],
                                                   [NSColor secondaryLabelColor]);
    self.soundVolumeValueLabel.alignment = NSTextAlignmentRight;
    [self.soundVolumeValueLabel.widthAnchor constraintGreaterThanOrEqualToConstant:42.0].active = YES;
    [self.soundVolumeValueLabel setAccessibilityLabel:@"Sound volume value"];

    NSStackView *volumeTrailing = tf_settings_hstack(@[self.soundVolumeSlider, self.soundVolumeValueLabel], 8.0);

    NSView *enableRow = tf_settings_row(@"Sound effects",
                                        @"Play subtle sounds when dictation starts, stops, cancels, or fails.",
                                        @"speaker.wave.2", self.soundEffectsSwitch);
    NSView *styleRow = tf_settings_row(@"Style",
                                       @"Classic keys uses crisp clicks; Soft uses gentler tones.",
                                       @"waveform", self.soundStylePopup);
    NSView *volumeRow = tf_settings_row(@"Volume",
                                        @"Set the loudness of dictation cues.",
                                        @"speaker.wave.3", volumeTrailing);

    NSView *card = tf_settings_card(@[enableRow, styleRow, volumeRow]);
    NSView *container = [[NSView alloc] initWithFrame:NSMakeRect(0.0, 0.0, 420.0, 190.0)];
    [container addSubview:card];
    [NSLayoutConstraint activateConstraints:@[
        [container.widthAnchor constraintEqualToConstant:420.0],
        [card.topAnchor constraintEqualToAnchor:container.topAnchor constant:10.0],
        [card.leadingAnchor constraintEqualToAnchor:container.leadingAnchor constant:10.0],
        [card.trailingAnchor constraintEqualToAnchor:container.trailingAnchor constant:-10.0],
        [card.bottomAnchor constraintEqualToAnchor:container.bottomAnchor constant:-10.0],
    ]];

    self.soundPopoverController = [[NSViewController alloc] init];
    self.soundPopoverController.view = container;
    self.soundPopoverController.preferredContentSize = NSMakeSize(420.0, 190.0);

    self.soundPopover = [[NSPopover alloc] init];
    self.soundPopover.contentViewController = self.soundPopoverController;
    self.soundPopover.behavior = NSPopoverBehaviorTransient;
    self.soundPopover.animates = YES;

    self.soundSummaryButton = [NSButton buttonWithTitle:@"Off"
                                                 target:self
                                                 action:@selector(showSoundPopover:)];
    self.soundSummaryButton.bezelStyle = NSBezelStyleRounded;
    self.soundSummaryButton.image = tf_settings_symbol(@"chevron.right", 10.0, NSFontWeightSemibold, nil);
    self.soundSummaryButton.imagePosition = NSImageRight;
    self.soundSummaryButton.imageHugsTitle = YES;
    self.soundSummaryButton.toolTip = @"Open sound settings";
    [self.soundSummaryButton setAccessibilityLabel:@"Sounds: Off"];
}

- (void)setLaunchAtLoginFeedback:(NSString *)text color:(NSColor *)color {
    NSString *shown = text ?: @"";
    self.launchAtLoginFeedbackLabel.stringValue = shown;
    self.launchAtLoginFeedbackLabel.textColor = color ?: [NSColor secondaryLabelColor];
    BOOL show = (shown.length > 0);
    self.launchAtLoginFeedbackLabel.hidden = !show;
    self.launchAtLoginFeedbackRow.hidden = !show;
}

- (void)refreshSoundControls {
    BOOL enabled = tf_setting_sound_effects();
    TFSoundStyle style = tf_setting_sound_style();
    double volume = tf_setting_sound_volume();
    self.soundEffectsSwitch.state = enabled ? NSControlStateValueOn : NSControlStateValueOff;
    NSString *styleValue = tf_sound_style_pref_value(style);
    for (NSMenuItem *item in self.soundStylePopup.itemArray) {
        if ([item.representedObject isEqual:styleValue]) {
            [self.soundStylePopup selectItem:item];
            break;
        }
    }
    self.soundVolumeSlider.doubleValue = volume * 100.0;
    NSInteger percent = (NSInteger)(volume * 100.0 + 0.5);
    self.soundVolumeValueLabel.stringValue = [NSString stringWithFormat:@"%ld%%", (long)percent];
    NSString *summary = tf_sound_summary_text(enabled, style, volume);
    self.soundSummaryButton.title = summary;
    [self.soundSummaryButton setAccessibilityLabel:[NSString stringWithFormat:@"Sounds: %@", summary]];
    self.soundSummaryButton.toolTip = [NSString stringWithFormat:@"Sound settings: %@", summary];
}

- (void)showSoundPopover:(id _Nullable)sender {
    (void)sender;
    if (self.soundPopover.isShown) {
        [self.soundPopover close];
        return;
    }
    [self refreshSoundControls];
    NSView *root = self.soundPopoverController.view;
    [root layoutSubtreeIfNeeded];
    CGFloat height = ceil([root fittingSize].height);
    if (height < 140.0) height = 190.0;
    NSSize size = NSMakeSize(420.0, height);
    self.soundPopover.contentSize = size;
    self.soundPopoverController.preferredContentSize = size;
    [self.soundPopover showRelativeToRect:self.soundSummaryButton.bounds
                                   ofView:self.soundSummaryButton
                            preferredEdge:NSRectEdgeMaxY];
}

- (void)soundEffectsToggled:(NSSwitch *)sender {
    tf_set_pref_sound_effects(sender.state == NSControlStateValueOn);
    [self refreshSoundControls];
}

- (void)soundStyleChanged:(NSPopUpButton *)sender {
    tf_set_pref_sound_style(tf_sound_style_from_pref_value(tf_settings_popup_value(sender)));
    [self refreshSoundControls];
}

- (void)soundVolumeChanged:(NSSlider *)sender {
    tf_set_pref_sound_volume(sender.doubleValue / 100.0);
    [self refreshSoundControls];
}

- (void)resetUpdateResult {
    if (self.updateCheckInProgress) return;
    self.pendingReleaseURL = nil;
    self.updateReleaseButton.hidden = YES;
    self.updateStatusLabel.stringValue = @"Not checked yet.";
    self.updateStatusLabel.textColor = [NSColor secondaryLabelColor];
}

- (void)refreshLaunchAtLogin {
    if (self.refreshingLaunchAtLogin) return;
    self.refreshingLaunchAtLogin = YES;
    SMAppService *service = [SMAppService mainAppService];
    SMAppServiceStatus status = service.status;
    BOOL enabled = (status == SMAppServiceStatusEnabled);
    self.launchAtLoginSwitch.state = enabled ? NSControlStateValueOn : NSControlStateValueOff;
    if (tf_setting_launch_at_login() != enabled) tf_set_pref_launch_at_login(enabled);
    if (status == SMAppServiceStatusRequiresApproval) {
        [self setLaunchAtLoginFeedback:@"Approve TinyFlow in System Settings → General → Login Items."
                                 color:[NSColor systemOrangeColor]];
    } else if (status == SMAppServiceStatusNotFound) {
        [self setLaunchAtLoginFeedback:@"Move TinyFlow to Applications to use Launch at Login."
                                 color:[NSColor secondaryLabelColor]];
    } else {
        [self setLaunchAtLoginFeedback:@"" color:[NSColor secondaryLabelColor]];
    }
    self.refreshingLaunchAtLogin = NO;
}

- (void)refreshPage {
    self.showDockIconSwitch.state = tf_setting_show_dock_icon()
        ? NSControlStateValueOn : NSControlStateValueOff;
    [self refreshSoundControls];
    self.interfaceLanguageValueLabel.stringValue = tf_setting_interface_language_display_name();
    NSString *channelValue = tf_update_channel_pref_value(tf_setting_update_channel());
    for (NSMenuItem *item in self.updateChannelPopup.itemArray) {
        if ([item.representedObject isEqual:channelValue]) {
            [self.updateChannelPopup selectItem:item];
            break;
        }
    }
    self.updateChannelPopup.toolTip = self.updateChannelPopup.titleOfSelectedItem;
    [self refreshLaunchAtLogin];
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
            message = @"Move TinyFlow to Applications to use Launch at Login.";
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

- (void)showDockIconToggled:(NSSwitch *)sender {
    BOOL on = (sender.state == NSControlStateValueOn);
    tf_set_pref_show_dock_icon(on);
    tf_apply_dock_icon_preference();
}

- (void)updateChannelChanged:(NSPopUpButton *)sender {
    tf_set_pref_update_channel(tf_update_channel_from_pref_value(tf_settings_popup_value(sender)));
    [self resetUpdateResult];
}

- (void)checkForUpdates:(id _Nullable)sender {
    (void)sender;
    if (self.updateCheckInProgress) return;
    self.updateCheckInProgress = YES;
    self.pendingReleaseURL = nil;
    self.updateReleaseButton.hidden = YES;
    self.checkForUpdatesButton.enabled = NO;
    self.checkForUpdatesButton.title = @"Checking…";
    self.updateStatusLabel.stringValue = @"Checking for updates…";
    self.updateStatusLabel.textColor = [NSColor secondaryLabelColor];
    TFUpdateCheckerBlock checker = self.updateChecker;
    if (checker == nil) {
        [self applyUpdateResult:tf_update_error_result(tf_update_current_version(),
                                                       @"Couldn't check for updates. Try again.",
                                                       nil)];
        return;
    }
    __weak TFSettingsApplicationPage *weakSelf = self;
    checker(tf_update_current_version(), tf_setting_update_channel(), ^(TFUpdateCheckResult *result) {
        TFSettingsApplicationPage *page = weakSelf;
        if (page == nil) return;
        if (![NSThread isMainThread]) {
            dispatch_async(dispatch_get_main_queue(), ^{ [page applyUpdateResult:result]; });
            return;
        }
        [page applyUpdateResult:result];
    });
}

- (void)applyUpdateResult:(TFUpdateCheckResult * _Nullable)result {
    self.updateCheckInProgress = NO;
    self.checkForUpdatesButton.enabled = YES;
    self.checkForUpdatesButton.title = @"Check for Updates…";
    if (result == nil) {
        result = tf_update_error_result(tf_update_current_version(),
                                        @"Couldn't check for updates. Try again.",
                                        nil);
    }
    self.updateStatusLabel.stringValue = result.message.length > 0 ? result.message : @"Couldn't check for updates.";
    self.pendingReleaseURL = nil;
    self.updateReleaseButton.hidden = YES;
    switch (result.status) {
        case TFUpdateCheckStatusUpdateAvailable: {
            self.updateStatusLabel.textColor = [NSColor labelColor];
            self.pendingReleaseURL = result.releaseURL;
            if (result.releaseURL != nil) {
                self.updateReleaseButton.hidden = NO;
                NSString *label = result.latestVersion.length > 0
                    ? [NSString stringWithFormat:@"Open release page for v%@", result.latestVersion]
                    : @"Open release page";
                [self.updateReleaseButton setAccessibilityLabel:label];
            }
            break;
        }
        case TFUpdateCheckStatusUpToDate:
            self.updateStatusLabel.textColor = [NSColor systemGreenColor];
            break;
        case TFUpdateCheckStatusError:
        case TFUpdateCheckStatusChecking:
        case TFUpdateCheckStatusIdle:
        default:
            self.updateStatusLabel.textColor = [NSColor systemOrangeColor];
            break;
    }
}

- (void)openReleasePage:(id _Nullable)sender {
    (void)sender;
    NSURL *url = self.pendingReleaseURL;
    if (url == nil) return;
    [[NSWorkspace sharedWorkspace] openURL:url];
}

- (void)handleAppDidBecomeActive {
    [self refreshLaunchAtLogin];
}

@end

TFSettingPageController *tf_settings_application_page(TFSettingSearchRegistry *registry) {
    TFSettingsApplicationPage *page = [[TFSettingsApplicationPage alloc] initWithPageId:@"application"
                                                                                   title:@"Application"
                                                                              symbolName:@"gearshape"
                                                                                registry:registry];
    [page buildView];
    return page;
}

NS_ASSUME_NONNULL_END
