// TinyFlow Settings — Application page.
#if !__has_feature(objc_arc)
#error "native/settings_application.m must be compiled with -fobjc-arc"
#endif

#import "settings_pages.h"
#import <ServiceManagement/ServiceManagement.h>

NS_ASSUME_NONNULL_BEGIN

@interface TFSettingsApplicationPage : TFSettingPageController
@property (nonatomic, strong) NSSwitch *launchAtLoginSwitch;
@property (nonatomic, strong) NSTextField *launchAtLoginFeedbackLabel;
@property (nonatomic, strong) NSView *launchAtLoginFeedbackRow;
@property (nonatomic, strong) NSSwitch *showDockIconSwitch;
@property (nonatomic, strong) NSSwitch *soundEffectsSwitch;
@property (nonatomic, strong) NSTextField *interfaceLanguageValueLabel;
@property (nonatomic, strong) NSPopUpButton *updateChannelPopup;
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

    self.soundEffectsSwitch = [[NSSwitch alloc] initWithFrame:NSZeroRect];
    self.soundEffectsSwitch.target = self;
    self.soundEffectsSwitch.action = @selector(soundEffectsToggled:);
    self.soundEffectsSwitch.toolTip = @"Play subtle sounds when dictation starts, stops, cancels, or fails.";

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

    NSView *soundRow = tf_settings_switch_row(self.registry, self.pageId, @"Sounds",
                                              @"Play subtle sounds when dictation starts, stops, cancels, or fails.",
                                              @"speaker.wave.2", self.soundEffectsSwitch);
    [self.soundEffectsSwitch setAccessibilityLabel:@"Sound effects"];
    NSView *languageRow = tf_settings_button_row(self.registry, self.pageId, @"Interface language",
                                                 @"TinyFlow is available in English only.",
                                                 @"globe", self.interfaceLanguageValueLabel);
    NSView *appearanceCard = tf_settings_card(@[soundRow, languageRow]);

    NSView *updatesCard = tf_settings_card(@[
        tf_settings_popup_row(self.registry, self.pageId, @"Update channel",
                              @"Choose Stable or Beta update notifications.", @"arrow.triangle.2.circlepath",
                              self.updateChannelPopup),
    ]);

    NSStackView *stack = tf_settings_vstack(@[
        tf_settings_section_header(@"Startup"),
        startupCard,
        self.launchAtLoginFeedbackRow,
        tf_settings_section_header(@"Appearance"),
        appearanceCard,
        tf_settings_section_header(@"Updates"),
        updatesCard,
    ], 10.0);
    [stack setCustomSpacing:18.0 afterView:self.launchAtLoginFeedbackRow];
    [stack setCustomSpacing:18.0 afterView:appearanceCard];
    for (NSView *view in stack.arrangedSubviews) {
        [view.widthAnchor constraintEqualToAnchor:stack.widthAnchor].active = YES;
    }
    self.view = stack;
    [self refreshPage];
}

- (void)setLaunchAtLoginFeedback:(NSString *)text color:(NSColor *)color {
    NSString *shown = text ?: @"";
    self.launchAtLoginFeedbackLabel.stringValue = shown;
    self.launchAtLoginFeedbackLabel.textColor = color ?: [NSColor secondaryLabelColor];
    BOOL show = (shown.length > 0);
    self.launchAtLoginFeedbackLabel.hidden = !show;
    self.launchAtLoginFeedbackRow.hidden = !show;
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
        [self setLaunchAtLoginFeedback:@"Launch at Login is unavailable for this copy of TinyFlow."
                                 color:[NSColor systemOrangeColor]];
    } else {
        [self setLaunchAtLoginFeedback:@"" color:[NSColor secondaryLabelColor]];
    }
    self.refreshingLaunchAtLogin = NO;
}

- (void)refreshPage {
    self.showDockIconSwitch.state = tf_setting_show_dock_icon()
        ? NSControlStateValueOn : NSControlStateValueOff;
    self.soundEffectsSwitch.state = tf_setting_sound_effects()
        ? NSControlStateValueOn : NSControlStateValueOff;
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

- (void)showDockIconToggled:(NSSwitch *)sender {
    BOOL on = (sender.state == NSControlStateValueOn);
    tf_set_pref_show_dock_icon(on);
    tf_apply_dock_icon_preference();
}

- (void)soundEffectsToggled:(NSSwitch *)sender {
    BOOL on = (sender.state == NSControlStateValueOn);
    tf_set_pref_sound_effects(on);
}

- (void)updateChannelChanged:(NSPopUpButton *)sender {
    tf_set_pref_update_channel(tf_update_channel_from_pref_value(tf_settings_popup_value(sender)));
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
