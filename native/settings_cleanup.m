// TinyFlow Settings — Cleanup page.
#if !__has_feature(objc_arc)
#error "native/settings_cleanup.m must be compiled with -fobjc-arc"
#endif

#import "settings_pages.h"

NS_ASSUME_NONNULL_BEGIN

@interface TFSettingsCleanupPage : TFSettingPageController
@property (nonatomic, strong) NSSwitch *cleanupEnabledSwitch;
@property (nonatomic, strong) NSTextField *detailLabel;
@end

@implementation TFSettingsCleanupPage

- (void)buildView {
    self.cleanupEnabledSwitch = [[NSSwitch alloc] initWithFrame:NSZeroRect];
    self.cleanupEnabledSwitch.target = self;
    self.cleanupEnabledSwitch.action = @selector(cleanupToggled:);
    self.cleanupEnabledSwitch.toolTip = @"Clean up transcripts automatically after transcription.";

    NSView *card = tf_settings_card(@[
        tf_settings_switch_row(self.registry, self.pageId, @"Enable Cleanup",
                               @"Automatically clean up new transcripts after transcription.",
                               @"sparkles", self.cleanupEnabledSwitch),
    ]);
    self.detailLabel = tf_settings_caption(@"Cleanup options will appear here as they are added.");

    NSStackView *stack = tf_settings_vstack(@[card, self.detailLabel], 12.0);
    for (NSView *view in stack.arrangedSubviews) {
        [view.widthAnchor constraintEqualToAnchor:stack.widthAnchor].active = YES;
    }
    self.view = stack;
    [self refreshPage];
}

- (void)refreshPage {
    self.cleanupEnabledSwitch.state = tf_setting_cleanup_enabled()
        ? NSControlStateValueOn : NSControlStateValueOff;
}

- (void)cleanupToggled:(NSSwitch *)sender {
    tf_set_pref_cleanup_enabled(sender.state == NSControlStateValueOn);
}

@end

TFSettingPageController *tf_settings_cleanup_page(TFSettingSearchRegistry *registry) {
    TFSettingsCleanupPage *page = [[TFSettingsCleanupPage alloc] initWithPageId:@"cleanup"
                                                                          title:@"Cleanup"
                                                                     symbolName:@"sparkles"
                                                                       registry:registry];
    [page buildView];
    return page;
}

NS_ASSUME_NONNULL_END
