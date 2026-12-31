// TinyFlow Settings — redesigned sidebar/search Settings window.
#if !__has_feature(objc_arc)
#error "native/settings.m must be compiled with -fobjc-arc"
#endif

#import "settings_pages.h"
#import "settings_bridge.h"
#import <AVFoundation/AVFoundation.h>
#import <QuartzCore/QuartzCore.h>

NS_ASSUME_NONNULL_BEGIN

@class TFSettingsController;

static const CGFloat kTFSettingsWidth = 900.0;
static const CGFloat kTFSettingsHeight = 640.0;
static const CGFloat kTFSettingsMinWidth = 760.0;
static const CGFloat kTFSettingsMinHeight = 520.0;
static const CGFloat kTFSettingsSidebarWidth = 220.0;

static TFSettingsController *gSettings = nil;

@interface TFSettingsWindow : NSWindow
@property (nonatomic, weak, nullable) TFSettingsController *controller;
@end

@interface TFSearchResultRowView : NSView
@property (nonatomic, strong) TFSettingSearchEntry *entry;
@property (nonatomic, weak) TFSettingsController *controller;
- (instancetype)initWithEntry:(TFSettingSearchEntry *)entry
                    pageTitle:(NSString *)pageTitle
                   symbolName:(NSString *)symbolName
                   controller:(TFSettingsController *)controller;
@end

@interface TFSettingsController : NSWindowController <NSWindowDelegate, NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate>
@property (nonatomic, strong) NSSearchField *searchField;
@property (nonatomic, strong) NSTableView *pageTable;
@property (nonatomic, strong) NSScrollView *contentScrollView;
@property (nonatomic, strong) NSView *contentDocumentView;
@property (nonatomic, strong) NSView *currentContentRootView;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSView *> *pageRootsById;
@property (nonatomic, strong) NSMapTable<NSView *, NSArray<NSLayoutConstraint *> *> *contentRootConstraints;
@property (nonatomic, strong) NSButton *footerMenuButton;
@property (nonatomic, strong) NSTextField *versionLabel;
@property (nonatomic, strong) TFSettingSearchRegistry *registry;
@property (nonatomic, copy) NSArray<TFSettingPageController *> *pageControllers;
@property (nonatomic, strong) NSMutableDictionary<NSString *, TFSettingPageController *> *pageById;
@property (nonatomic, copy) NSString *selectedPageId;
@property (nonatomic, copy) NSString *searchQuery;
@property (nonatomic, copy) NSArray<TFSettingSearchEntry *> *searchResultEntries;
@property (nonatomic, copy) NSArray<NSView *> *searchResultRowViews;
@property (nonatomic, weak, nullable) NSView *lastHighlightedRowView;
@property (nonatomic, strong, nullable) NSView *searchEmptyStateView;
@property (nonatomic, strong) NSArray *observers;
@property (nonatomic, assign) BOOL updatingSelection;
@property (nonatomic, assign) BOOL updatingSearchField;
@property (nonatomic, assign) BOOL builtUI;
- (TFSettingPageController *)pageWithId:(NSString *)pageId;
- (void)updateSearchQuery:(NSString *)query;
- (void)activateSearchEntry:(TFSettingSearchEntry *)entry;
- (void)focusSearchField;
- (void)selectPageWithId:(NSString *)pageId;
- (NSMenu *)buildMoreMenu;
@end

@implementation TFSearchResultRowView

- (instancetype)initWithEntry:(TFSettingSearchEntry *)entry
                    pageTitle:(NSString *)pageTitle
                   symbolName:(NSString *)symbolName
                   controller:(TFSettingsController *)controller {
    self = [super initWithFrame:NSZeroRect];
    if (self == nil) return nil;
    self.translatesAutoresizingMaskIntoConstraints = NO;
    _entry = entry;
    _controller = controller;

    NSImageView *icon = [[NSImageView alloc] initWithFrame:NSZeroRect];
    icon.translatesAutoresizingMaskIntoConstraints = NO;
    icon.image = tf_settings_symbol(symbolName, 15.0, NSFontWeightRegular, pageTitle);
    icon.contentTintColor = [NSColor secondaryLabelColor];
    icon.imageScaling = NSImageScaleProportionallyUpOrDown;
    [icon.widthAnchor constraintEqualToConstant:20.0].active = YES;
    [icon.heightAnchor constraintEqualToConstant:20.0].active = YES;

    NSTextField *titleLabel = tf_settings_label(entry.title, [NSFont systemFontOfSize:13.0], [NSColor labelColor]);
    NSTextField *subtitleLabel = tf_settings_label(entry.subtitle,
                                                   [NSFont systemFontOfSize:[NSFont smallSystemFontSize]],
                                                   [NSColor secondaryLabelColor]);
    subtitleLabel.toolTip = entry.subtitle;
    NSStackView *textStack = tf_settings_vstack(@[titleLabel, subtitleLabel], 2.0);
    NSStackView *leading = tf_settings_hstack(@[icon, textStack], 10.0);

    NSImageView *chevron = [[NSImageView alloc] initWithFrame:NSZeroRect];
    chevron.translatesAutoresizingMaskIntoConstraints = NO;
    chevron.image = tf_settings_symbol(@"chevron.right", 10.0, NSFontWeightSemibold, nil);
    chevron.contentTintColor = [NSColor tertiaryLabelColor];
    [chevron.widthAnchor constraintEqualToConstant:12.0].active = YES;
    [chevron.heightAnchor constraintEqualToConstant:12.0].active = YES;

    [self addSubview:leading];
    [self addSubview:chevron];
    [NSLayoutConstraint activateConstraints:@[
        [self.heightAnchor constraintGreaterThanOrEqualToConstant:44.0],
        [leading.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:14.0],
        [leading.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
        [leading.trailingAnchor constraintLessThanOrEqualToAnchor:chevron.leadingAnchor constant:-10.0],
        [chevron.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-14.0],
        [chevron.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
    ]];

    NSClickGestureRecognizer *click = [[NSClickGestureRecognizer alloc] initWithTarget:self action:@selector(clicked:)];
    [self addGestureRecognizer:click];
    [self setAccessibilityElement:YES];
    [self setAccessibilityRole:NSAccessibilityButtonRole];
    [self setAccessibilityLabel:[NSString stringWithFormat:@"%@, %@, %@", entry.title, entry.subtitle, pageTitle]];
    self.identifier = [NSString stringWithFormat:@"searchResult.%@.%@", entry.pageId, entry.title];
    return self;
}

- (void)clicked:(id _Nullable)sender {
    (void)sender;
    if (self.entry != nil) [self.controller activateSearchEntry:self.entry];
}

@end

@implementation TFSettingsWindow
- (BOOL)performKeyEquivalent:(NSEvent *)event {
    if (event.type == NSEventTypeKeyDown) {
        NSEventModifierFlags flags = event.modifierFlags & NSEventModifierFlagDeviceIndependentFlagsMask;
        BOOL onlyCommand = ((flags & NSEventModifierFlagCommand) != 0) &&
            ((flags & (NSEventModifierFlagOption | NSEventModifierFlagControl | NSEventModifierFlagShift)) == 0);
        NSString *chars = event.charactersIgnoringModifiers.lowercaseString;
        if (onlyCommand && [chars isEqualToString:@"k"]) {
            [self.controller focusSearchField];
            return YES;
        }
    }
    return [super performKeyEquivalent:event];
}
@end

@implementation TFSettingsController

- (instancetype)init {
    TFSettingsWindow *window = [[TFSettingsWindow alloc] initWithContentRect:NSMakeRect(0.0, 0.0, kTFSettingsWidth, kTFSettingsHeight)
                                                                   styleMask:(NSWindowStyleMaskTitled | NSWindowStyleMaskClosable |
                                                                              NSWindowStyleMaskMiniaturizable | NSWindowStyleMaskResizable)
                                                                     backing:NSBackingStoreBuffered
                                                                       defer:YES];
    window.title = @"TinyFlow Settings";
    window.minSize = NSMakeSize(kTFSettingsMinWidth, kTFSettingsMinHeight);
    window.releasedWhenClosed = NO;
    window.autorecalculatesKeyViewLoop = NO;

    self = [super initWithWindow:window];
    if (self == nil) return nil;
    window.controller = self;
    window.delegate = self;

    _registry = [[TFSettingSearchRegistry alloc] init];
    _pageById = [NSMutableDictionary dictionary];
    _pageRootsById = [NSMutableDictionary dictionary];
    _contentRootConstraints = [NSMapTable strongToStrongObjectsMapTable];
    _pageControllers = @[
        tf_settings_general_page(_registry),
        tf_settings_audio_page(_registry),
        tf_settings_history_page(_registry),
        tf_settings_cleanup_page(_registry),
        tf_settings_application_page(_registry),
    ];
    for (TFSettingPageController *page in _pageControllers) {
        _pageById[page.pageId] = page;
    }
    _selectedPageId = @"general";
    _searchQuery = @"";
    _searchResultEntries = @[];
    _searchResultRowViews = @[];

    [self buildUI];
    [self installObservers];
    [self showPageWithId:@"general"];
    [self refreshAll];
    return self;
}

- (void)dealloc {
    NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
    for (id observer in self.observers) [nc removeObserver:observer];
}

- (void)installObservers {
    NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
    __weak TFSettingsController *weakSelf = self;
    id active = [nc addObserverForName:NSApplicationDidBecomeActiveNotification
                                object:nil
                                 queue:[NSOperationQueue mainQueue]
                            usingBlock:^(NSNotification * _Nonnull note) {
        (void)note;
        TFSettingsController *s = weakSelf;
        if (s == nil || !s.isWindowLoaded) return;
        for (TFSettingPageController *page in s.pageControllers) [page handleAppDidBecomeActive];
        [s refreshAll];
        [s refreshPermissions];
    }];
    id connected = [nc addObserverForName:AVCaptureDeviceWasConnectedNotification
                                   object:nil
                                    queue:[NSOperationQueue mainQueue]
                               usingBlock:^(NSNotification * _Nonnull note) {
        (void)note;
        [[weakSelf pageWithId:@"audio"] refreshPage];
    }];
    id disconnected = [nc addObserverForName:AVCaptureDeviceWasDisconnectedNotification
                                      object:nil
                                       queue:[NSOperationQueue mainQueue]
                                  usingBlock:^(NSNotification * _Nonnull note) {
        (void)note;
        [[weakSelf pageWithId:@"audio"] refreshPage];
    }];
    self.observers = @[active, connected, disconnected];
}

- (void)buildUI {
    NSView *root = self.window.contentView;
    root.wantsLayer = YES;

    NSVisualEffectView *sidebar = [[NSVisualEffectView alloc] initWithFrame:NSZeroRect];
    sidebar.translatesAutoresizingMaskIntoConstraints = NO;
    sidebar.material = NSVisualEffectMaterialSidebar;
    sidebar.blendingMode = NSVisualEffectBlendingModeWithinWindow;
    sidebar.state = NSVisualEffectStateActive;
    [root addSubview:sidebar];

    self.searchField = [[NSSearchField alloc] initWithFrame:NSZeroRect];
    self.searchField.translatesAutoresizingMaskIntoConstraints = NO;
    self.searchField.placeholderString = @"Search Settings";
    self.searchField.target = self;
    self.searchField.action = @selector(searchFieldAction:);
    self.searchField.delegate = self;
    self.searchField.sendsSearchStringImmediately = YES;
    self.searchField.sendsWholeSearchString = NO;
    [self.searchField setAccessibilityLabel:@"Search settings"];
    self.searchField.toolTip = @"Search all settings (⌘K)";
    [sidebar addSubview:self.searchField];

    NSScrollView *tableScroll = [[NSScrollView alloc] initWithFrame:NSZeroRect];
    tableScroll.translatesAutoresizingMaskIntoConstraints = NO;
    tableScroll.drawsBackground = NO;
    tableScroll.borderType = NSNoBorder;
    tableScroll.hasVerticalScroller = YES;
    tableScroll.autohidesScrollers = YES;
    tableScroll.horizontalScroller = nil;
    [sidebar addSubview:tableScroll];

    self.pageTable = [[NSTableView alloc] initWithFrame:NSMakeRect(0.0, 0.0, kTFSettingsSidebarWidth - 16.0, 300.0)];
    self.pageTable.autoresizingMask = NSViewWidthSizable;
    NSTableColumn *column = [[NSTableColumn alloc] initWithIdentifier:@"page"];
    column.width = kTFSettingsSidebarWidth - 16.0;
    column.resizingMask = NSTableColumnAutoresizingMask;
    [self.pageTable addTableColumn:column];
    self.pageTable.headerView = nil;
    self.pageTable.backgroundColor = NSColor.clearColor;
    self.pageTable.selectionHighlightStyle = NSTableViewSelectionHighlightStyleRegular;
    self.pageTable.allowsEmptySelection = NO;
    self.pageTable.allowsMultipleSelection = NO;
    self.pageTable.rowHeight = 34.0;
    self.pageTable.intercellSpacing = NSMakeSize(0.0, 2.0);
    self.pageTable.delegate = self;
    self.pageTable.dataSource = self;
    self.pageTable.focusRingType = NSFocusRingTypeNone;
    [self.pageTable setAccessibilityLabel:@"Settings pages"];
    tableScroll.documentView = self.pageTable;

    NSView *footer = [[NSView alloc] initWithFrame:NSZeroRect];
    footer.translatesAutoresizingMaskIntoConstraints = NO;
    [sidebar addSubview:footer];

    self.versionLabel = tf_settings_label(tf_bundle_version_label(), [NSFont systemFontOfSize:11.0],
                                          [NSColor secondaryLabelColor]);
    self.versionLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    [self.versionLabel setAccessibilityLabel:[NSString stringWithFormat:@"Version %@", tf_bundle_version_label()]];
    [footer addSubview:self.versionLabel];

    self.footerMenuButton = [[NSButton alloc] initWithFrame:NSZeroRect];
    self.footerMenuButton.translatesAutoresizingMaskIntoConstraints = NO;
    self.footerMenuButton.bezelStyle = NSBezelStyleRounded;
    self.footerMenuButton.controlSize = NSControlSizeSmall;
    self.footerMenuButton.bordered = NO;
    self.footerMenuButton.image = tf_settings_symbol(@"ellipsis.circle", 16.0, NSFontWeightRegular, @"More options");
    self.footerMenuButton.imagePosition = NSImageOnly;
    self.footerMenuButton.contentTintColor = [NSColor secondaryLabelColor];
    self.footerMenuButton.target = self;
    self.footerMenuButton.action = @selector(showFooterMenu:);
    self.footerMenuButton.toolTip = @"Diagnostics, setup, and About TinyFlow";
    [self.footerMenuButton setAccessibilityLabel:@"More options"];
    [footer addSubview:self.footerMenuButton];

    NSView *sidebarSeparator = [[NSView alloc] initWithFrame:NSZeroRect];
    sidebarSeparator.translatesAutoresizingMaskIntoConstraints = NO;
    sidebarSeparator.wantsLayer = YES;
    sidebarSeparator.layer.backgroundColor = [NSColor separatorColor].CGColor;
    [root addSubview:sidebarSeparator];

    self.contentScrollView = [[NSScrollView alloc] initWithFrame:NSZeroRect];
    self.contentScrollView.translatesAutoresizingMaskIntoConstraints = NO;
    self.contentScrollView.drawsBackground = NO;
    self.contentScrollView.borderType = NSNoBorder;
    self.contentScrollView.hasVerticalScroller = YES;
    self.contentScrollView.autohidesScrollers = YES;
    self.contentScrollView.horizontalScroller = nil;
    [root addSubview:self.contentScrollView];

    [NSLayoutConstraint activateConstraints:@[
        [sidebar.leadingAnchor constraintEqualToAnchor:root.leadingAnchor],
        [sidebar.topAnchor constraintEqualToAnchor:root.topAnchor],
        [sidebar.bottomAnchor constraintEqualToAnchor:root.bottomAnchor],
        [sidebar.widthAnchor constraintEqualToConstant:kTFSettingsSidebarWidth],

        [self.searchField.topAnchor constraintEqualToAnchor:sidebar.topAnchor constant:12.0],
        [self.searchField.leadingAnchor constraintEqualToAnchor:sidebar.leadingAnchor constant:12.0],
        [self.searchField.trailingAnchor constraintEqualToAnchor:sidebar.trailingAnchor constant:-12.0],

        [tableScroll.topAnchor constraintEqualToAnchor:self.searchField.bottomAnchor constant:10.0],
        [tableScroll.leadingAnchor constraintEqualToAnchor:sidebar.leadingAnchor constant:8.0],
        [tableScroll.trailingAnchor constraintEqualToAnchor:sidebar.trailingAnchor constant:-8.0],
        [tableScroll.bottomAnchor constraintEqualToAnchor:footer.topAnchor constant:-8.0],

        [footer.leadingAnchor constraintEqualToAnchor:sidebar.leadingAnchor],
        [footer.trailingAnchor constraintEqualToAnchor:sidebar.trailingAnchor],
        [footer.bottomAnchor constraintEqualToAnchor:sidebar.bottomAnchor],
        [footer.heightAnchor constraintEqualToConstant:40.0],
        [self.versionLabel.leadingAnchor constraintEqualToAnchor:footer.leadingAnchor constant:14.0],
        [self.versionLabel.centerYAnchor constraintEqualToAnchor:footer.centerYAnchor],
        [self.versionLabel.trailingAnchor constraintLessThanOrEqualToAnchor:self.footerMenuButton.leadingAnchor constant:-8.0],
        [self.footerMenuButton.trailingAnchor constraintEqualToAnchor:footer.trailingAnchor constant:-10.0],
        [self.footerMenuButton.centerYAnchor constraintEqualToAnchor:footer.centerYAnchor],
        [self.footerMenuButton.widthAnchor constraintEqualToConstant:24.0],
        [self.footerMenuButton.heightAnchor constraintEqualToConstant:24.0],

        [sidebarSeparator.leadingAnchor constraintEqualToAnchor:sidebar.trailingAnchor],
        [sidebarSeparator.topAnchor constraintEqualToAnchor:root.topAnchor],
        [sidebarSeparator.bottomAnchor constraintEqualToAnchor:root.bottomAnchor],
        [sidebarSeparator.widthAnchor constraintEqualToConstant:1.0],

        [self.contentScrollView.leadingAnchor constraintEqualToAnchor:sidebarSeparator.trailingAnchor],
        [self.contentScrollView.trailingAnchor constraintEqualToAnchor:root.trailingAnchor],
        [self.contentScrollView.topAnchor constraintEqualToAnchor:root.topAnchor],
        [self.contentScrollView.bottomAnchor constraintEqualToAnchor:root.bottomAnchor],
    ]];

    TFSettingFlippedView *emptyDoc = [[TFSettingFlippedView alloc] initWithFrame:NSMakeRect(0.0, 0.0, 600.0, 400.0)];
    emptyDoc.autoresizingMask = NSViewWidthSizable;
    self.contentScrollView.documentView = emptyDoc;
    self.contentDocumentView = emptyDoc;
    self.builtUI = YES;
}

- (TFSettingPageController *)pageWithId:(NSString *)pageId {
    return self.pageById[pageId];
}

#pragma mark - Table View

- (NSInteger)numberOfRowsInTableView:(NSTableView *)tableView {
    (void)tableView;
    return (NSInteger)self.pageControllers.count;
}

- (nullable NSView *)tableView:(NSTableView *)tableView viewForTableColumn:(nullable NSTableColumn *)tableColumn row:(NSInteger)row {
    (void)tableColumn;
    NSTableCellView *cell = [tableView makeViewWithIdentifier:@"TFSidebarCell" owner:self];
    if (cell == nil) {
        cell = [[NSTableCellView alloc] initWithFrame:NSZeroRect];
        cell.identifier = @"TFSidebarCell";

        NSImageView *imageView = [[NSImageView alloc] initWithFrame:NSZeroRect];
        imageView.translatesAutoresizingMaskIntoConstraints = NO;
        imageView.imageScaling = NSImageScaleProportionallyUpOrDown;
        imageView.contentTintColor = [NSColor controlAccentColor];
        [cell addSubview:imageView];

        NSTextField *textField = [NSTextField labelWithString:@""];
        textField.translatesAutoresizingMaskIntoConstraints = NO;
        textField.font = [NSFont systemFontOfSize:13.0 weight:NSFontWeightMedium];
        textField.lineBreakMode = NSLineBreakByTruncatingTail;
        [cell addSubview:textField];

        cell.imageView = imageView;
        cell.textField = textField;
        [NSLayoutConstraint activateConstraints:@[
            [imageView.leadingAnchor constraintEqualToAnchor:cell.leadingAnchor constant:8.0],
            [imageView.centerYAnchor constraintEqualToAnchor:cell.centerYAnchor],
            [imageView.widthAnchor constraintEqualToConstant:18.0],
            [imageView.heightAnchor constraintEqualToConstant:18.0],
            [textField.leadingAnchor constraintEqualToAnchor:imageView.trailingAnchor constant:8.0],
            [textField.trailingAnchor constraintLessThanOrEqualToAnchor:cell.trailingAnchor constant:-8.0],
            [textField.centerYAnchor constraintEqualToAnchor:cell.centerYAnchor],
        ]];
    }
    if (row < 0 || (NSUInteger)row >= self.pageControllers.count) return cell;
    TFSettingPageController *page = self.pageControllers[(NSUInteger)row];
    cell.textField.stringValue = page.title;
    cell.imageView.image = tf_settings_symbol(page.symbolName, 14.0, NSFontWeightMedium, page.title);
    [cell setAccessibilityLabel:page.title];
    return cell;
}

- (void)tableViewSelectionDidChange:(NSNotification *)notification {
    (void)notification;
    if (self.updatingSelection || !self.builtUI) return;
    NSInteger row = self.pageTable.selectedRow;
    if (row < 0 || (NSUInteger)row >= self.pageControllers.count) return;
    TFSettingPageController *page = self.pageControllers[(NSUInteger)row];
    if (self.searchQuery.length > 0) {
        [self setSearchFieldText:@""];
        self.searchQuery = @"";
        self.searchResultEntries = @[];
        self.searchResultRowViews = @[];
    }
    [self showPageWithId:page.pageId];
}

#pragma mark - Content

- (void)layoutContentDocument {
    NSView *root = self.currentContentRootView;
    NSView *doc = self.contentDocumentView;
    if (root == nil || doc == nil) return;
    CGFloat width = MAX(320.0, self.contentScrollView.contentSize.width);
    if (fabs(doc.frame.size.width - width) > 0.5) {
        NSRect frame = doc.frame;
        frame.size.width = width;
        doc.frame = frame;
    }
    [root layoutSubtreeIfNeeded];
    CGFloat contentHeight = root.frame.size.height;
    if (contentHeight < 1.0) contentHeight = 200.0;
    CGFloat height = MAX(contentHeight + 48.0, self.contentScrollView.contentSize.height);
    NSRect target = NSMakeRect(0.0, 0.0, width, height);
    if (!NSEqualRects(doc.frame, target)) {
        doc.frame = target;
        [doc layoutSubtreeIfNeeded];
    }
}

- (BOOL)isCachedPageRoot:(NSView *)view {
    for (NSView *root in self.pageRootsById.allValues) {
        if (root == view) return YES;
    }
    return NO;
}

- (void)setContentRoot:(NSView *)content {
    if (content == nil) return;
    TFSettingFlippedView *doc = (TFSettingFlippedView *)self.contentDocumentView;
    if (doc == nil) {
        doc = [[TFSettingFlippedView alloc] initWithFrame:NSMakeRect(0.0, 0.0, 600.0, 400.0)];
        doc.autoresizingMask = NSViewWidthSizable;
        [self.contentScrollView setDocumentView:doc];
        self.contentDocumentView = doc;
    }
    if (self.currentContentRootView == content) {
        [self layoutContentDocument];
        [self configureKeyViewLoop];
        return;
    }
    NSView *oldRoot = self.currentContentRootView;
    if (oldRoot != nil) {
        NSArray<NSLayoutConstraint *> *oldConstraints = [self.contentRootConstraints objectForKey:oldRoot];
        if ([self isCachedPageRoot:oldRoot]) {
            oldRoot.hidden = YES;
        } else {
            if (oldConstraints.count > 0) {
                [NSLayoutConstraint deactivateConstraints:oldConstraints];
                [doc removeConstraints:oldConstraints];
            }
            [self.contentRootConstraints removeObjectForKey:oldRoot];
            [oldRoot removeFromSuperview];
        }
    }

    NSArray<NSLayoutConstraint *> *constraints = [self.contentRootConstraints objectForKey:content];
    if (content.superview != doc) {
        content.translatesAutoresizingMaskIntoConstraints = NO;
        [doc addSubview:content];
    }
    if (constraints == nil) {
        constraints = @[
            [content.topAnchor constraintEqualToAnchor:doc.topAnchor constant:24.0],
            [content.leadingAnchor constraintEqualToAnchor:doc.leadingAnchor constant:28.0],
            [content.trailingAnchor constraintEqualToAnchor:doc.trailingAnchor constant:-28.0],
        ];
        [self.contentRootConstraints setObject:constraints forKey:content];
    }
    content.hidden = NO;
    for (NSLayoutConstraint *constraint in constraints) constraint.active = YES;
    self.currentContentRootView = content;
    [self layoutContentDocument];
    [self configureKeyViewLoop];
}

- (NSView *)pageRootForPage:(TFSettingPageController *)page {
    NSTextField *title = tf_settings_label(page.title, [NSFont systemFontOfSize:22.0 weight:NSFontWeightSemibold],
                                           [NSColor labelColor]);
    NSStackView *stack = tf_settings_vstack(@[title, page.view], 16.0);
    for (NSView *view in stack.arrangedSubviews) {
        [view.widthAnchor constraintEqualToAnchor:stack.widthAnchor].active = YES;
    }
    return stack;
}

- (void)showPageWithId:(NSString *)pageId {
    TFSettingPageController *page = self.pageById[pageId];
    if (page == nil) return;
    self.selectedPageId = pageId;
    NSUInteger index = [self.pageControllers indexOfObject:page];
    if (index != NSNotFound) {
        self.updatingSelection = YES;
        [self.pageTable selectRowIndexes:[NSIndexSet indexSetWithIndex:index] byExtendingSelection:NO];
        [self.pageTable scrollRowToVisible:(NSInteger)index];
        self.updatingSelection = NO;
    }
    NSView *root = self.pageRootsById[pageId];
    if (root == nil) {
        root = [self pageRootForPage:page];
        self.pageRootsById[pageId] = root;
    }
    [self setContentRoot:root];
}

- (void)setSearchFieldText:(NSString *)text {
    if ([self.searchField.stringValue isEqualToString:text]) return;
    self.updatingSearchField = YES;
    self.searchField.stringValue = text;
    self.updatingSearchField = NO;
}

- (void)selectPageWithId:(NSString *)pageId {
    if (self.pageById[pageId] == nil) return;
    [self setSearchFieldText:@""];
    self.searchQuery = @"";
    self.searchResultEntries = @[];
    self.searchResultRowViews = @[];
    self.searchEmptyStateView = nil;
    [self showPageWithId:pageId];
}

- (void)displaySearchResultsForQuery:(NSString *)query {
    NSTextField *title = tf_settings_label(@"Search Results",
                                           [NSFont systemFontOfSize:22.0 weight:NSFontWeightSemibold],
                                           [NSColor labelColor]);
    NSUInteger count = self.searchResultEntries.count;
    NSString *summary = count == 0
        ? [NSString stringWithFormat:@"No settings found for “%@”.", query]
        : [NSString stringWithFormat:@"%lu result%@ for “%@”.", (unsigned long)count, count == 1 ? @"" : @"s", query];
    NSTextField *subtitle = tf_settings_caption(summary);

    NSMutableArray<NSView *> *sections = [NSMutableArray array];
    NSMutableArray<NSView *> *resultViews = [NSMutableArray array];
    if (count == 0) {
        NSTextField *empty = tf_settings_caption(@"Try a different word, such as microphone, shortcut, or dock.");
        empty.alignment = NSTextAlignmentCenter;
        NSView *card = tf_settings_card(@[empty]);
        self.searchEmptyStateView = card;
        [sections addObject:card];
    } else {
        for (TFSettingPageController *page in self.pageControllers) {
            NSMutableArray<NSView *> *rows = [NSMutableArray array];
            for (TFSettingSearchEntry *entry in self.searchResultEntries) {
                if (![entry.pageId isEqualToString:page.pageId]) continue;
                TFSearchResultRowView *row = [[TFSearchResultRowView alloc] initWithEntry:entry
                                                                                pageTitle:page.title
                                                                               symbolName:page.symbolName
                                                                               controller:self];
                [rows addObject:row];
                [resultViews addObject:row];
            }
            if (rows.count == 0) continue;
            [sections addObject:tf_settings_section_header(page.title)];
            [sections addObject:tf_settings_card(rows)];
        }
        self.searchEmptyStateView = nil;
    }
    self.searchResultRowViews = [resultViews copy];

    NSMutableArray<NSView *> *stackViews = [NSMutableArray arrayWithObjects:title, subtitle, nil];
    [stackViews addObjectsFromArray:sections];
    NSStackView *stack = tf_settings_vstack(stackViews, 12.0);
    for (NSView *view in stack.arrangedSubviews) {
        [view.widthAnchor constraintEqualToAnchor:stack.widthAnchor].active = YES;
    }
    [self setContentRoot:stack];
}

#pragma mark - Search

- (void)updateSearchQuery:(NSString *)query {
    NSString *raw = query ?: @"";
    [self setSearchFieldText:raw];
    NSString *trimmed = [raw stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (trimmed.length == 0) {
        self.searchQuery = @"";
        self.searchResultEntries = @[];
        self.searchResultRowViews = @[];
        self.searchEmptyStateView = nil;
        TFSettingPageController *page = self.pageById[self.selectedPageId] ?: self.pageControllers.firstObject;
        if (page != nil) [self showPageWithId:page.pageId];
        return;
    }
    self.searchQuery = trimmed;
    self.searchResultEntries = [self.registry entriesMatchingQuery:trimmed];
    [self displaySearchResultsForQuery:trimmed];
}

- (void)searchFieldAction:(id _Nullable)sender {
    (void)sender;
    if (self.updatingSearchField) return;
    [self updateSearchQuery:self.searchField.stringValue];
}

- (void)controlTextDidChange:(NSNotification *)notification {
    if (self.updatingSearchField) return;
    if (notification.object == self.searchField) {
        [self updateSearchQuery:self.searchField.stringValue];
    }
}

- (void)focusSearchField {
    if (!self.isWindowLoaded) return;
    [self.window makeFirstResponder:self.searchField];
    [self.searchField selectText:nil];
}

- (void)activateSearchEntry:(TFSettingSearchEntry *)entry {
    if (entry == nil) return;
    NSView *targetRow = entry.rowView;
    [self setSearchFieldText:@""];
    self.searchQuery = @"";
    self.searchResultEntries = @[];
    self.searchResultRowViews = @[];
    self.searchEmptyStateView = nil;
    [self showPageWithId:entry.pageId];
    [self.window.contentView layoutSubtreeIfNeeded];
    [self.contentScrollView layoutSubtreeIfNeeded];
    [self layoutContentDocument];
    if (targetRow != nil) {
        NSClipView *clip = (NSClipView *)self.contentScrollView.contentView;
        NSRect rectInDoc = [targetRow convertRect:targetRow.bounds toView:self.contentDocumentView];
        CGFloat maxY = MAX(0.0, NSHeight(self.contentDocumentView.frame) - NSHeight(clip.bounds));
        CGFloat targetY = MIN(MAX(0.0, rectInDoc.origin.y - 40.0), maxY);
        [clip scrollToPoint:NSMakePoint(0.0, targetY)];
        [self.contentScrollView reflectScrolledClipView:clip];
        tf_settings_flash_row(targetRow);
        self.lastHighlightedRowView = targetRow;
    }
}

#pragma mark - Key Loop

- (void)collectKeyViews:(NSView *)view into:(NSMutableArray<NSView *> *)views {
    if (view == nil || view.hidden) return;
    if ([view isKindOfClass:NSControl.class] && view != self.searchField && view != self.pageTable && view != self.footerMenuButton) {
        NSControl *control = (NSControl *)view;
        if (control.enabled && control.acceptsFirstResponder) [views addObject:control];
    }
    for (NSView *subview in view.subviews) {
        [self collectKeyViews:subview into:views];
    }
}

- (void)configureKeyViewLoop {
    if (!self.isWindowLoaded) return;
    NSMutableArray<NSView *> *views = [NSMutableArray arrayWithObjects:self.searchField, self.pageTable, self.footerMenuButton, nil];
    [self collectKeyViews:self.currentContentRootView into:views];
    for (NSUInteger i = 0; i < views.count; i++) {
        views[i].nextKeyView = views[(i + 1) % views.count];
    }
    self.window.initialFirstResponder = self.searchField;
}

#pragma mark - Footer Menu & Actions

- (NSMenu *)buildMoreMenu {
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@"More"];
    menu.autoenablesItems = NO;

    NSMenuItem *setupItem = [[NSMenuItem alloc] initWithTitle:@"Guided Setup…" action:@selector(openSetup:) keyEquivalent:@""];
    setupItem.target = self;
    [menu addItem:setupItem];

    NSMenuItem *refreshItem = [[NSMenuItem alloc] initWithTitle:@"Refresh Status" action:@selector(refreshClicked:) keyEquivalent:@""];
    refreshItem.target = self;
    [menu addItem:refreshItem];

    NSMenuItem *copyItem = [[NSMenuItem alloc] initWithTitle:@"Copy Diagnostics" action:@selector(copyDiagnostics:) keyEquivalent:@""];
    copyItem.target = self;
    [menu addItem:copyItem];

    NSMenuItem *revealItem = [[NSMenuItem alloc] initWithTitle:@"Reveal Running App in Finder" action:@selector(revealAppInFinder:) keyEquivalent:@""];
    revealItem.target = self;
    [menu addItem:revealItem];

    [menu addItem:[NSMenuItem separatorItem]];

    NSMenuItem *micItem = [[NSMenuItem alloc] initWithTitle:@"Open Microphone Settings…" action:@selector(openMicSettings:) keyEquivalent:@""];
    micItem.target = self;
    [menu addItem:micItem];

    NSMenuItem *listenItem = [[NSMenuItem alloc] initWithTitle:@"Open Input Monitoring Settings…" action:@selector(openInputMonitoring:) keyEquivalent:@""];
    listenItem.target = self;
    [menu addItem:listenItem];

    NSMenuItem *axItem = [[NSMenuItem alloc] initWithTitle:@"Open Accessibility Settings…" action:@selector(openAccessibility:) keyEquivalent:@""];
    axItem.target = self;
    [menu addItem:axItem];

    [menu addItem:[NSMenuItem separatorItem]];

    NSMenuItem *relaunchItem = [[NSMenuItem alloc] initWithTitle:@"Restart TinyFlow" action:@selector(relaunchApp:) keyEquivalent:@""];
    relaunchItem.target = self;
    [menu addItem:relaunchItem];

    NSMenuItem *aboutItem = [[NSMenuItem alloc] initWithTitle:@"About TinyFlow" action:@selector(showAbout:) keyEquivalent:@""];
    aboutItem.target = self;
    [menu addItem:aboutItem];

    return menu;
}

- (void)showFooterMenu:(NSButton *)sender {
    NSMenu *menu = [self buildMoreMenu];
    [menu popUpMenuPositioningItem:nil atLocation:NSMakePoint(0.0, NSHeight(sender.bounds)) inView:sender];
}

- (void)openSetup:(id _Nullable)sender { (void)sender; tf_show_setup(); }

- (void)refreshClicked:(id _Nullable)sender {
    (void)sender;
    tf_input_preferences_changed();
    [self refreshAll];
    [self refreshPermissions];
}

- (void)copyDiagnostics:(id _Nullable)sender {
    (void)sender;
    BOOL ok = tf_copy_diagnostics_text();
    NSString *original = tf_bundle_version_label();
    self.versionLabel.stringValue = ok ? @"Diagnostics copied" : @"Copy failed";
    __weak TFSettingsController *weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        TFSettingsController *s = weakSelf;
        if (s != nil) s.versionLabel.stringValue = original;
    });
}

- (void)revealAppInFinder:(id _Nullable)sender { (void)sender; tf_settings_reveal_app_in_finder(); }
- (void)openMicSettings:(id _Nullable)sender { (void)sender; tf_settings_open_mic_privacy(); }
- (void)openInputMonitoring:(id _Nullable)sender { (void)sender; tf_settings_open_input_monitoring_privacy(); }
- (void)openAccessibility:(id _Nullable)sender { (void)sender; tf_settings_open_accessibility_privacy(); }
- (void)relaunchApp:(id _Nullable)sender { (void)sender; tf_relaunch_app(); }

- (void)showAbout:(id _Nullable)sender {
    (void)sender;
    NSString *credits = [NSString stringWithFormat:@"%@\n", tf_diagnostics_text()];
    NSAttributedString *attr = [[NSAttributedString alloc]
        initWithString:credits
            attributes:@{
                NSFontAttributeName: [NSFont monospacedSystemFontOfSize:11.0 weight:NSFontWeightRegular],
                NSForegroundColorAttributeName: [NSColor secondaryLabelColor],
            }];
    [NSApp activate];
    [NSApp orderFrontStandardAboutPanelWithOptions:@{ NSAboutPanelOptionCredits: attr }];
}

#pragma mark - Refresh

- (void)refreshAll {
    for (TFSettingPageController *page in self.pageControllers) [page refreshPage];
    [self configureKeyViewLoop];
}

- (void)refreshLanguageControls:(BOOL)reloadMenu {
    TFSettingPageController *page = [self pageWithId:@"general"];
    if (page != nil) [page refreshLanguageControls:reloadMenu];
}

- (void)refreshPermissions {
    TFSettingPageController *page = [self pageWithId:@"general"];
    if (page != nil) [page refreshPermissions];
}

- (void)refreshLiveStatus {
    TFSettingPageController *page = [self pageWithId:@"general"];
    if (page != nil) [page refreshLiveStatus];
}

#pragma mark - Window Delegate

- (void)showWindow:(id _Nullable)sender {
    [super showWindow:sender];
    [self.window layoutIfNeeded];
    [self layoutContentDocument];
}

- (void)windowDidBecomeKey:(NSNotification *)notification {
    (void)notification;
    for (TFSettingPageController *page in self.pageControllers) [page handleWindowDidBecomeKey];
    [self refreshAll];
    [self refreshPermissions];
    [self layoutContentDocument];
}

- (void)windowDidResize:(NSNotification *)notification {
    (void)notification;
    [self layoutContentDocument];
}

- (void)windowWillClose:(NSNotification *)notification {
    (void)notification;
    for (TFSettingPageController *page in self.pageControllers) [page handleWindowWillClose];
}

@end

#pragma mark - Bridge Functions

void tf_settings_show_window(void) {
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{ tf_settings_show_window(); });
        return;
    }
    @autoreleasepool {
        if (gSettings == nil) {
            gSettings = [[TFSettingsController alloc] init];
            [gSettings.window center];
        } else {
            [gSettings refreshAll];
        }
        [gSettings showWindow:nil];
        [gSettings.window makeKeyAndOrderFront:nil];
        [NSApp activate];
    }
}

void tf_settings_refresh_all(void) {
    if (gSettings != nil && gSettings.isWindowLoaded) [gSettings refreshAll];
}

void tf_settings_refresh_language_controls(BOOL reloadMenu) {
    if (gSettings != nil && gSettings.isWindowLoaded) [gSettings refreshLanguageControls:reloadMenu];
}

void tf_settings_refresh_permissions(void) {
    if (gSettings != nil && gSettings.isWindowLoaded) [gSettings refreshPermissions];
}

void tf_settings_refresh_live_status(void) {
    if (gSettings != nil && gSettings.isWindowLoaded) [gSettings refreshLiveStatus];
}

BOOL tf_settings_is_window_loaded(void) {
    return gSettings != nil && gSettings.isWindowLoaded;
}

NS_ASSUME_NONNULL_END
