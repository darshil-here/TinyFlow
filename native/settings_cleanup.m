// TinyFlow Settings — Cleanup page.
#if !__has_feature(objc_arc)
#error "native/settings_cleanup.m must be compiled with -fobjc-arc"
#endif

#import "settings_pages.h"

NS_ASSUME_NONNULL_BEGIN

@interface TFSettingsCleanupPage : TFSettingPageController
@property (nonatomic, strong) NSSwitch *cleanupEnabledSwitch;
@end

@implementation TFSettingsCleanupPage

- (void)buildView {
    self.cleanupEnabledSwitch = [[NSSwitch alloc] initWithFrame:NSZeroRect];
    self.cleanupEnabledSwitch.target = self;
    self.cleanupEnabledSwitch.action = @selector(cleanupToggled:);
    self.cleanupEnabledSwitch.toolTip = @"Clean up new transcripts automatically after transcription.";
    [self.cleanupEnabledSwitch setAccessibilityLabel:@"Clean up what I say"];

    NSView *card = tf_settings_card(@[
        tf_settings_switch_row(self.registry, self.pageId,
                               @"Clean up what I say",
                               @"Removes ums and repeats, and writes numbers, emails, and links as text",
                               @"sparkles", self.cleanupEnabledSwitch),
    ]);

    NSStackView *examples = tf_settings_vstack(@[
        tf_settings_caption(@"• Filler words and repeats: “Um, I I think so” → “I think so.”"),
        tf_settings_caption(@"• Numbers: “fifty percent of 1000” → “50% of 1,000”"),
        tf_settings_caption(@"• Emails and links: “john dot doe at example dot com” → “john.doe@example.com”"),
        tf_settings_caption(@"• Cleanup applies to the final transcript; the live preview stays raw. Turn it off to deliver transcripts exactly as transcribed."),
    ], 6.0);
    for (NSView *view in examples.arrangedSubviews) {
        [view.widthAnchor constraintEqualToAnchor:examples.widthAnchor].active = YES;
    }

    NSView *examplesContent = [[NSView alloc] initWithFrame:NSZeroRect];
    examplesContent.translatesAutoresizingMaskIntoConstraints = NO;
    examples.translatesAutoresizingMaskIntoConstraints = NO;
    [examplesContent addSubview:examples];
    [NSLayoutConstraint activateConstraints:@[
        [examples.topAnchor constraintEqualToAnchor:examplesContent.topAnchor constant:14.0],
        [examples.leadingAnchor constraintEqualToAnchor:examplesContent.leadingAnchor constant:14.0],
        [examples.trailingAnchor constraintEqualToAnchor:examplesContent.trailingAnchor constant:-14.0],
        [examples.bottomAnchor constraintEqualToAnchor:examplesContent.bottomAnchor constant:-14.0],
    ]];
    NSView *examplesCard = tf_settings_card_custom(examplesContent);

    NSStackView *stack = tf_settings_vstack(@[
        card,
        tf_settings_section_header(@"Examples"),
        examplesCard,
    ], 10.0);
    [stack setCustomSpacing:18.0 afterView:card];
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
