// TinyFlow Settings — Integrations page (Coding & Agent Context).
#if !__has_feature(objc_arc)
#error "native/settings_integrations.m must be compiled with -fobjc-arc"
#endif

#import "settings_pages.h"

NS_ASSUME_NONNULL_BEGIN

@interface TFSettingsIntegrationsPage : TFSettingPageController
@property (nonatomic, strong) NSView *agentsView;
@end

@implementation TFSettingsIntegrationsPage

- (void)buildView {
    self.agentsView = tf_agent_settings_view();
    self.agentsView.translatesAutoresizingMaskIntoConstraints = NO;

    NSView *padded = [[NSView alloc] initWithFrame:NSZeroRect];
    padded.translatesAutoresizingMaskIntoConstraints = NO;
    [padded addSubview:self.agentsView];
    [NSLayoutConstraint activateConstraints:@[
        [self.agentsView.topAnchor constraintEqualToAnchor:padded.topAnchor constant:14.0],
        [self.agentsView.leadingAnchor constraintEqualToAnchor:padded.leadingAnchor constant:14.0],
        [self.agentsView.trailingAnchor constraintEqualToAnchor:padded.trailingAnchor constant:-14.0],
        [self.agentsView.bottomAnchor constraintEqualToAnchor:padded.bottomAnchor constant:-14.0],
    ]];

    NSView *card = tf_settings_card(@[padded]);
    tf_settings_register_row(self.registry, self.pageId, @"Coding & Agent Context",
                             @"Bias TinyASR with local coding terms for enabled apps.", padded);

    NSStackView *stack = tf_settings_vstack(@[
        tf_settings_section_header(@"Context"),
        card,
    ], 10.0);
    for (NSView *view in stack.arrangedSubviews) {
        [view.widthAnchor constraintEqualToAnchor:stack.widthAnchor].active = YES;
    }
    self.view = stack;
}

@end

TFSettingPageController *tf_settings_integrations_page(TFSettingSearchRegistry *registry) {
    TFSettingsIntegrationsPage *page = [[TFSettingsIntegrationsPage alloc] initWithPageId:@"integrations"
                                                                                    title:@"Integrations"
                                                                               symbolName:@"bolt.horizontal"
                                                                                 registry:registry];
    [page buildView];
    return page;
}

NS_ASSUME_NONNULL_END
