// TinyFlow opt-in local context profiles for installed coding/agent apps.
#if !__has_feature(objc_arc)
#error "native/agents.m must be compiled with -fobjc-arc"
#endif

#import <AppKit/AppKit.h>
#include "../include/tinyflow-ui.h"

static NSString *const kAgentsEnabledKey = @"tf.agents.enabled";
static NSString *const kEditorTerms =
    @"AppKit, Objective-C, Swift, TypeScript, Rust, Blood, TinyASR, API, CLI, JSON, git, diff, refactor, PR";
static NSString *const kAgentTerms =
    @"codebase, diff, refactor, worktree, subagent, tool call, PR, commit, branch, build, test, lint, repo, API";
static NSString *const kTerminalTerms =
    @"zsh, bash, git, rebase, cherry-pick, curl, ssh, cargo, clang, xcodebuild, grep, stdout, stderr";

static NSArray<NSDictionary<NSString *, NSString *> *> *tf_known_apps(void) {
    // Verified locally from installed /Applications and /System/Applications Info.plist files.
    static NSArray<NSDictionary<NSString *, NSString *> *> *apps;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        apps = @[
            @{ @"id": @"com.google.antigravity",     @"name": @"Antigravity",        @"terms": kAgentTerms },
            @{ @"id": @"com.google.antigravity-ide", @"name": @"Antigravity IDE",    @"terms": kEditorTerms },
            @{ @"id": @"com.microsoft.VSCode",       @"name": @"Visual Studio Code", @"terms": kEditorTerms },
            @{ @"id": @"dev.zed.Zed",                @"name": @"Zed",                @"terms": kEditorTerms },
            @{ @"id": @"com.mitchellh.ghostty",      @"name": @"Ghostty",            @"terms": kTerminalTerms },
            @{ @"id": @"com.apple.Terminal",         @"name": @"Terminal",           @"terms": kTerminalTerms },
        ];
    });
    return apps;
}

static NSDictionary<NSString *, NSNumber *> *tf_agents_enabled_map(void) {
    id raw = [[NSUserDefaults standardUserDefaults] dictionaryForKey:kAgentsEnabledKey];
    return [raw isKindOfClass:[NSDictionary class]] ? (NSDictionary *)raw : @{};
}

NSString *tf_agent_context(NSRunningApplication * _Nullable application) {
    if (application == nil || application.processIdentifier == [NSProcessInfo processInfo].processIdentifier) {
        return @"";
    }
    NSString *bid = application.bundleIdentifier;
    if (bid.length == 0) return @"";
    id flag = tf_agents_enabled_map()[bid];
    if (![flag isKindOfClass:[NSNumber class]] || ![flag boolValue]) return @"";
    for (NSDictionary<NSString *, NSString *> *app in tf_known_apps()) {
        if ([app[@"id"] isEqualToString:bid]) return app[@"terms"];
    }
    return @"";
}

@interface TFAgentsSettingsView : NSStackView
@end

@implementation TFAgentsSettingsView

- (instancetype)init {
    self = [super initWithFrame:NSMakeRect(0, 0, 420, 120)];
    if (!self) return nil;
    self.orientation = NSUserInterfaceLayoutOrientationVertical;
    self.alignment = NSLayoutAttributeLeading;
    self.spacing = 6;

    NSTextField *title = [NSTextField labelWithString:@"Coding & Agent Context"];
    title.font = [NSFont systemFontOfSize:13 weight:NSFontWeightSemibold];
    [self addArrangedSubview:title];

    NSTextField *note = [NSTextField wrappingLabelWithString:
        @"Opt-in only. Biases TinyASR with local coding terms while an enabled app is frontmost. No prompt submission, config writes, hooks, or audio sharing."];
    note.font = [NSFont systemFontOfSize:11];
    note.textColor = [NSColor secondaryLabelColor];
    [self addArrangedSubview:note];

    NSDictionary<NSString *, NSNumber *> *enabled = tf_agents_enabled_map();
    NSWorkspace *ws = [NSWorkspace sharedWorkspace];
    NSUInteger count = 0;

    for (NSDictionary<NSString *, NSString *> *app in tf_known_apps()) {
        NSString *bid = app[@"id"];
        if (![ws URLForApplicationWithBundleIdentifier:bid]) continue;
        NSString *label = [NSString stringWithFormat:@"%@ (%@)", app[@"name"], bid];
        NSButton *cb = [NSButton checkboxWithTitle:label target:self action:@selector(toggleApp:)];
        cb.identifier = bid;
        id flag = enabled[bid];
        cb.state = ([flag isKindOfClass:[NSNumber class]] && [flag boolValue]) ? NSControlStateValueOn : NSControlStateValueOff;
        [self addArrangedSubview:cb];
        count++;
    }

    if (count == 0) {
        NSTextField *empty = [NSTextField labelWithString:@"No supported coding apps detected."];
        empty.font = [NSFont systemFontOfSize:11.5];
        empty.textColor = [NSColor tertiaryLabelColor];
        [self addArrangedSubview:empty];
    }
    return self;
}

- (void)toggleApp:(NSButton *)sender {
    NSString *bid = sender.identifier;
    if (bid.length == 0) return;
    NSMutableDictionary<NSString *, NSNumber *> *map = [tf_agents_enabled_map() mutableCopy];
    if (sender.state == NSControlStateValueOn) {
        map[bid] = @YES;
    } else {
        [map removeObjectForKey:bid];
    }
    [[NSUserDefaults standardUserDefaults] setObject:map forKey:kAgentsEnabledKey];
}

@end

NSView *tf_agent_settings_view(void) {
    return [[TFAgentsSettingsView alloc] init];
}
