// TinyFlow Settings — History page shell.
#if !__has_feature(objc_arc)
#error "native/settings_history.m must be compiled with -fobjc-arc"
#endif

#import "settings_pages.h"

NS_ASSUME_NONNULL_BEGIN

@interface TFSettingsHistoryPage : TFSettingPageController
@property (nonatomic, strong) NSPopUpButton *retentionPopup;
@property (nonatomic, strong) NSSwitch *keepRecordingsSwitch;
@property (nonatomic, strong) NSButton *clearButton;
@property (nonatomic, strong) NSTextField *emptyStateLabel;
@property (nonatomic, strong) NSTextField *clearStatusLabel;
@end

@implementation TFSettingsHistoryPage

- (void)buildView {
    self.retentionPopup = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
    self.retentionPopup.target = self;
    self.retentionPopup.action = @selector(retentionChanged:);
    [self.retentionPopup.widthAnchor constraintGreaterThanOrEqualToConstant:130.0].active = YES;
    NSArray<NSNumber *> *days = @[@0, @1, @7, @30, @90, @(-1)];
    NSArray<NSString *> *titles = @[@"Off", @"1 day", @"7 days", @"30 days", @"90 days", @"Forever"];
    for (NSUInteger i = 0; i < days.count; i++) {
        [self.retentionPopup addItemWithTitle:titles[i]];
        self.retentionPopup.lastItem.representedObject = days[i];
    }

    self.keepRecordingsSwitch = [[NSSwitch alloc] initWithFrame:NSZeroRect];
    self.keepRecordingsSwitch.target = self;
    self.keepRecordingsSwitch.action = @selector(keepRecordingsToggled:);
    self.keepRecordingsSwitch.toolTip = @"Keep audio recordings in addition to transcripts.";

    self.clearButton = [NSButton buttonWithTitle:@"Clear…" target:self action:@selector(clearHistoryClicked:)];
    self.clearButton.translatesAutoresizingMaskIntoConstraints = NO;
    self.clearButton.controlSize = NSControlSizeSmall;
    self.clearButton.bezelStyle = NSBezelStyleRounded;
    [self.clearButton setAccessibilityLabel:@"Clear history"];
    [self.clearButton setContentHuggingPriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationHorizontal];

    self.clearStatusLabel = tf_settings_caption(@"");
    self.clearStatusLabel.hidden = YES;
    self.clearStatusLabel.textColor = [NSColor secondaryLabelColor];

    NSView *historyCard = tf_settings_card(@[
        tf_settings_popup_row(self.registry, self.pageId, @"Retention",
                             @"How long TinyFlow keeps transcript history.", @"clock",
                             self.retentionPopup),
        tf_settings_switch_row(self.registry, self.pageId, @"Keep recordings",
                               @"Also keep audio recordings locally in addition to transcripts.",
                               @"waveform", self.keepRecordingsSwitch),
        tf_settings_button_row(self.registry, self.pageId, @"Clear History",
                               @"Remove all saved transcripts and recordings.", @"trash",
                               self.clearButton),
    ]);

    self.emptyStateLabel = tf_settings_caption(@"No history yet. Transcripts you choose to keep will appear here.");
    self.emptyStateLabel.alignment = NSTextAlignmentCenter;
    [self.emptyStateLabel setAccessibilityLabel:@"No history yet"];

    NSStackView *stack = tf_settings_vstack(@[historyCard, self.emptyStateLabel, self.clearStatusLabel], 12.0);
    for (NSView *view in stack.arrangedSubviews) {
        [view.widthAnchor constraintEqualToAnchor:stack.widthAnchor].active = YES;
    }
    self.view = stack;
    [self refreshPage];
}

- (void)refreshPage {
    NSInteger selected = tf_setting_history_retention_days();
    for (NSMenuItem *item in self.retentionPopup.itemArray) {
        if ([item.representedObject isKindOfClass:NSNumber.class] &&
            [item.representedObject integerValue] == selected) {
            [self.retentionPopup selectItem:item];
            break;
        }
    }
    self.retentionPopup.toolTip = self.retentionPopup.titleOfSelectedItem;
    self.keepRecordingsSwitch.state = tf_setting_history_keep_recordings()
        ? NSControlStateValueOn : NSControlStateValueOff;
}

- (void)retentionChanged:(NSPopUpButton *)sender {
    id value = sender.selectedItem.representedObject;
    if (![value isKindOfClass:NSNumber.class]) return;
    tf_set_pref_history_retention_days([value integerValue]);
}

- (void)keepRecordingsToggled:(NSSwitch *)sender {
    tf_set_pref_history_keep_recordings(sender.state == NSControlStateValueOn);
}

- (void)clearHistoryClicked:(id _Nullable)sender {
    (void)sender;
    self.clearStatusLabel.stringValue = @"No history to clear.";
    self.clearStatusLabel.hidden = NO;
}

@end

TFSettingPageController *tf_settings_history_page(TFSettingSearchRegistry *registry) {
    TFSettingsHistoryPage *page = [[TFSettingsHistoryPage alloc] initWithPageId:@"history"
                                                                          title:@"History"
                                                                     symbolName:@"clock.arrow.circlepath"
                                                                       registry:registry];
    [page buildView];
    return page;
}

NS_ASSUME_NONNULL_END
