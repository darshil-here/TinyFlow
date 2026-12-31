// TinyFlow Settings — Audio page.
#if !__has_feature(objc_arc)
#error "native/settings_audio.m must be compiled with -fobjc-arc"
#endif

#import "settings_pages.h"
#import <AVFoundation/AVFoundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface TFSettingsAudioPage : TFSettingPageController <NSMenuDelegate>
@property (nonatomic, strong) NSPopUpButton *microphonePopup;
@property (nonatomic, strong) NSSwitch *turnOffMicSwitch;
@property (nonatomic, strong) NSSwitch *preferBuiltinMicSwitch;
@property (nonatomic, strong) NSPopUpButton *otherAudioActionPopup;
@end

@implementation TFSettingsAudioPage

- (void)buildView {
    self.microphonePopup = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
    self.microphonePopup.target = self;
    self.microphonePopup.action = @selector(microphoneChanged:);
    self.microphonePopup.menu.delegate = self;
    [self.microphonePopup.widthAnchor constraintGreaterThanOrEqualToConstant:190.0].active = YES;
    [self.microphonePopup.widthAnchor constraintLessThanOrEqualToConstant:280.0].active = YES;

    self.turnOffMicSwitch = [[NSSwitch alloc] initWithFrame:NSZeroRect];
    self.turnOffMicSwitch.target = self;
    self.turnOffMicSwitch.action = @selector(turnOffMicToggled:);
    self.turnOffMicSwitch.toolTip = @"When on, release the microphone while idle. When off, keep it ready between dictations; the macOS microphone indicator stays on.";

    self.preferBuiltinMicSwitch = [[NSSwitch alloc] initWithFrame:NSZeroRect];
    self.preferBuiltinMicSwitch.target = self;
    self.preferBuiltinMicSwitch.action = @selector(preferBuiltinMicToggled:);
    self.preferBuiltinMicSwitch.toolTip = @"When Microphone is System Default and the default input is Bluetooth, use the Mac's built-in microphone instead.";

    self.otherAudioActionPopup = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
    self.otherAudioActionPopup.target = self;
    self.otherAudioActionPopup.action = @selector(otherAudioActionChanged:);
    [self.otherAudioActionPopup.widthAnchor constraintGreaterThanOrEqualToConstant:170.0].active = YES;
    const TFOtherAudioAction actions[] = {
        TFOtherAudioActionDoNothing,
        TFOtherAudioActionMute,
        TFOtherAudioActionLowerVolume,
    };
    const char *titles[] = { "Do Nothing", "Mute", "Lower Volume" };
    for (size_t i = 0; i < sizeof(actions) / sizeof(actions[0]); i++) {
        [self.otherAudioActionPopup addItemWithTitle:[NSString stringWithUTF8String:titles[i]]];
        self.otherAudioActionPopup.lastItem.representedObject = tf_other_audio_action_pref_value(actions[i]);
    }

    NSView *inputCard = tf_settings_card(@[
        tf_settings_popup_row(self.registry, self.pageId, @"Microphone", @"Input device used for dictation.",
                             @"mic", self.microphonePopup),
        tf_settings_switch_row(self.registry, self.pageId, @"Turn off mic when not dictating",
                               @"Release the microphone while idle. When off, TinyFlow keeps the mic ready between dictations and the macOS microphone indicator stays on.",
                               @"mic.slash", self.turnOffMicSwitch),
        tf_settings_switch_row(self.registry, self.pageId, @"Use the Mac's microphone instead of Bluetooth",
                               @"When Microphone is System Default and the default input is Bluetooth, use the built-in microphone if one is available.",
                               @"laptopcomputer", self.preferBuiltinMicSwitch),
    ]);
    NSView *otherAudioCard = tf_settings_card(@[
        tf_settings_popup_row(self.registry, self.pageId, @"While dictating",
                             @"How TinyFlow treats other audio playing on your Mac while you dictate. Lower Volume uses 20% and restores it afterward.",
                             @"speaker.wave.2", self.otherAudioActionPopup),
    ]);

    NSStackView *stack = tf_settings_vstack(@[
        tf_settings_section_header(@"Input"),
        inputCard,
        tf_settings_section_header(@"Other Audio"),
        otherAudioCard,
    ], 10.0);
    [stack setCustomSpacing:18.0 afterView:inputCard];
    for (NSView *view in stack.arrangedSubviews) {
        [view.widthAnchor constraintEqualToAnchor:stack.widthAnchor].active = YES;
    }
    self.view = stack;
    [self refreshPage];
}

- (void)refreshPage {
    tf_settings_fill_microphones(self.microphonePopup, tf_setting_microphone_uid());
    self.microphonePopup.toolTip = self.microphonePopup.titleOfSelectedItem;
    self.turnOffMicSwitch.state = tf_setting_turn_off_mic_when_not_dictating()
        ? NSControlStateValueOn : NSControlStateValueOff;
    self.preferBuiltinMicSwitch.state = tf_setting_prefer_builtin_mic()
        ? NSControlStateValueOn : NSControlStateValueOff;
    NSString *actionValue = tf_other_audio_action_pref_value(tf_setting_other_audio_action());
    for (NSMenuItem *item in self.otherAudioActionPopup.itemArray) {
        if ([item.representedObject isEqual:actionValue]) {
            [self.otherAudioActionPopup selectItem:item];
            break;
        }
    }
    self.otherAudioActionPopup.toolTip = self.otherAudioActionPopup.titleOfSelectedItem;
}

- (void)microphoneChanged:(NSPopUpButton *)sender {
    tf_set_pref_mic(tf_settings_popup_value(sender));
}

- (void)turnOffMicToggled:(NSSwitch *)sender {
    tf_set_pref_turn_off_mic_when_not_dictating(sender.state == NSControlStateValueOn);
}

- (void)preferBuiltinMicToggled:(NSSwitch *)sender {
    tf_set_pref_prefer_builtin_mic(sender.state == NSControlStateValueOn);
}

- (void)otherAudioActionChanged:(NSPopUpButton *)sender {
    tf_set_pref_other_audio_action(tf_other_audio_action_from_pref_value(tf_settings_popup_value(sender)));
}

- (void)menuNeedsUpdate:(NSMenu *)menu {
    if (menu == self.microphonePopup.menu) {
        tf_settings_fill_microphones(self.microphonePopup, tf_setting_microphone_uid());
    }
}

- (void)handleAppDidBecomeActive {
    [self refreshPage];
}

@end

TFSettingPageController *tf_settings_audio_page(TFSettingSearchRegistry *registry) {
    TFSettingsAudioPage *page = [[TFSettingsAudioPage alloc] initWithPageId:@"audio"
                                                                       title:@"Audio"
                                                                  symbolName:@"speaker.wave.2"
                                                                    registry:registry];
    [page buildView];
    return page;
}

NS_ASSUME_NONNULL_END
