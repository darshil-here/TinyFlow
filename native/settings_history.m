// TinyFlow Settings — History page.
#if !__has_feature(objc_arc)
#error "native/settings_history.m must be compiled with -fobjc-arc"
#endif

#import "settings_pages.h"
#import "../include/tinyflow-history.h"

NS_ASSUME_NONNULL_BEGIN

static NSString *tf_history_retention_display(NSInteger days) {
    switch (days) {
        case 0: return @"Off";
        case 1: return @"1 day";
        case 7: return @"7 days";
        case 30: return @"30 days";
        case 90: return @"90 days";
        case -1: return @"Forever";
        default: return @"7 days";
    }
}

static BOOL tf_history_is_whitespace(unichar c) {
    if (c > 0x20 && c < 0x7F) return NO;
    if (c == '\n' || c == '\r') return YES;
    return [[NSCharacterSet whitespaceAndNewlineCharacterSet] longCharacterIsMember:c];
}

static NSString *tf_history_preview_snippet(NSString *text) {
    NSUInteger length = text.length;
    NSUInteger start = 0;
    while (start < length) {
        unichar c = [text characterAtIndex:start];
        if (!tf_history_is_whitespace(c)) break;
        start++;
    }
    if (start >= length) return @"(empty transcript)";

    unichar buffer[96];
    NSUInteger collected = MIN((NSUInteger)96, length - start);
    [text getCharacters:buffer range:NSMakeRange(start, collected)];

    // The original implementation collapsed newlines to spaces and trimmed
    // trailing whitespace before deciding whether to truncate. A string is
    // longer than 96 characters only when a non-whitespace character exists at
    // collapsed index 96 or later.
    BOOL longer = NO;
    NSUInteger tailIndex = start + 96;
    while (tailIndex < length) {
        unichar c = [text characterAtIndex:tailIndex];
        if (!tf_history_is_whitespace(c)) {
            longer = YES;
            break;
        }
        tailIndex++;
    }

    NSUInteger outputLength = 0;
    if (longer) {
        outputLength = 95;
    } else {
        NSUInteger trimmedLength = collected;
        while (trimmedLength > 0 && tf_history_is_whitespace(buffer[trimmedLength - 1])) {
            trimmedLength--;
        }
        outputLength = trimmedLength;
    }
    for (NSUInteger i = 0; i < outputLength; i++) {
        if (buffer[i] == '\n' || buffer[i] == '\r') buffer[i] = ' ';
    }
    NSString *preview = [[NSString alloc] initWithCharacters:buffer length:outputLength];
    if (longer) return [preview stringByAppendingString:@"…"];
    return preview;
}

static NSString *tf_history_duration_text(NSInteger durationMs) {
    if (durationMs <= 0) return @"0.0 s";
    return [NSString stringWithFormat:@"%.1f s", (double)durationMs / 1000.0];
}

@interface TFSettingsHistoryPage : TFSettingPageController <NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate>
@property (nonatomic, strong) NSSearchField *searchField;
@property (nonatomic, strong) NSTableView *historyTable;
@property (nonatomic, strong) NSScrollView *historyScrollView;
@property (nonatomic, strong) NSButton *retentionButton;
@property (nonatomic, strong) NSPopover *retentionPopover;
@property (nonatomic, strong) NSView *retentionPopoverRoot;
@property (nonatomic, strong) NSStackView *retentionPopoverStack;
@property (nonatomic, strong) NSPopUpButton *retentionPopup;
@property (nonatomic, strong) NSSwitch *keepRecordingsSwitch;
@property (nonatomic, strong) NSButton *clearButton;
@property (nonatomic, strong) NSView *confirmClearView;
@property (nonatomic, strong) NSButton *confirmClearButton;
@property (nonatomic, strong) NSButton *cancelClearButton;
@property (nonatomic, strong) NSTextField *clearStatusLabel;
@property (nonatomic, strong) NSTextField *emptyStateLabel;
@property (nonatomic, strong) NSView *emptyStateView;
@property (nonatomic, strong) NSView *contentRow;
@property (nonatomic, strong) NSView *detailCard;
@property (nonatomic, strong) NSTextField *detailMetaLabel;
@property (nonatomic, strong) NSTextField *detailSecondaryMetaLabel;
@property (nonatomic, strong) NSTextView *detailTextView;
@property (nonatomic, strong) NSScrollView *detailTextScrollView;
@property (nonatomic, strong) NSButton *transcriptCopyButton;
@property (nonatomic, strong) NSButton *deleteButton;
@property (nonatomic, strong) NSButton *transcribeButton;
@property (nonatomic, strong) NSProgressIndicator *transcribeSpinner;
@property (nonatomic, strong) NSTextField *detailStatusLabel;
@property (nonatomic, copy) NSArray<TFHistoryEntry *> *allEntries;
@property (nonatomic, copy) NSArray<TFHistoryEntry *> *filteredEntries;
@property (nonatomic, copy, nullable) NSString *selectedEntryId;
@property (nonatomic, copy) NSString *searchQuery;
@property (nonatomic, copy, nullable) NSString *transcribingEntryId;
@property (nonatomic, strong, nullable) id historyObserver;
@property (nonatomic, assign) BOOL updatingTableSelection;
- (void)updateRetentionPopoverSize;
@end

@implementation TFSettingsHistoryPage

- (void)dealloc {
    if (self.historyObserver != nil) {
        [[NSNotificationCenter defaultCenter] removeObserver:self.historyObserver];
        self.historyObserver = nil;
    }
}

- (void)buildView {
    self.searchQuery = @"";
    self.allEntries = @[];
    self.filteredEntries = @[];

    // Toolbar: search field + Retention options button.
    self.searchField = [[NSSearchField alloc] initWithFrame:NSZeroRect];
    self.searchField.translatesAutoresizingMaskIntoConstraints = NO;
    self.searchField.placeholderString = @"Search history";
    self.searchField.target = self;
    self.searchField.action = @selector(searchChanged:);
    self.searchField.delegate = self;
    self.searchField.sendsSearchStringImmediately = YES;
    self.searchField.sendsWholeSearchString = NO;
    self.searchField.toolTip = @"Search transcripts and app names.";
    [self.searchField setAccessibilityLabel:@"Search history"];
    [self.searchField setContentHuggingPriority:NSLayoutPriorityDefaultLow
                                 forOrientation:NSLayoutConstraintOrientationHorizontal];
    [self.searchField.widthAnchor constraintGreaterThanOrEqualToConstant:160.0].active = YES;

    self.retentionButton = [NSButton buttonWithTitle:@"Retention: 7 days"
                                              target:self
                                              action:@selector(showRetentionPopover:)];
    self.retentionButton.translatesAutoresizingMaskIntoConstraints = NO;
    self.retentionButton.bezelStyle = NSBezelStyleRounded;
    self.retentionButton.controlSize = NSControlSizeRegular;
    self.retentionButton.image = tf_settings_symbol(@"clock.arrow.circlepath", 13.0, NSFontWeightRegular, nil);
    self.retentionButton.imagePosition = NSImageLeading;
    self.retentionButton.toolTip = @"History retention, recordings, and clear options";
    [self.retentionButton setContentHuggingPriority:NSLayoutPriorityRequired
                                     forOrientation:NSLayoutConstraintOrientationHorizontal];
    [self.retentionButton setContentCompressionResistancePriority:NSLayoutPriorityRequired
                                                   forOrientation:NSLayoutConstraintOrientationHorizontal];
    [self.retentionButton setAccessibilityLabel:@"History retention options"];

    NSStackView *toolbar = [[NSStackView alloc] initWithFrame:NSZeroRect];
    toolbar.translatesAutoresizingMaskIntoConstraints = NO;
    toolbar.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    toolbar.alignment = NSLayoutAttributeCenterY;
    toolbar.spacing = 10.0;
    [toolbar addArrangedSubview:self.searchField];
    [toolbar addArrangedSubview:self.retentionButton];

    // Search registry entries point at the visible Retention button on the page.
    tf_settings_register_row(self.registry, self.pageId, @"Retention",
                             @"How long TinyFlow keeps transcript history.", self.retentionButton);
    tf_settings_register_row(self.registry, self.pageId, @"Keep recordings",
                             @"Also keep audio recordings locally in addition to transcripts.", self.retentionButton);
    tf_settings_register_row(self.registry, self.pageId, @"Clear History",
                             @"Remove all saved transcripts and recordings.", self.retentionButton);

    [self buildRetentionPopover];
    [self buildHistoryListAndDetail];

    // Empty state card.
    self.emptyStateLabel = tf_settings_caption(@"No history yet. Delivered dictations will appear here when history is on.");
    self.emptyStateLabel.alignment = NSTextAlignmentCenter;
    [self.emptyStateLabel setAccessibilityLabel:@"No history yet"];
    NSView *emptyInner = [[NSView alloc] initWithFrame:NSZeroRect];
    [emptyInner addSubview:self.emptyStateLabel];
    [NSLayoutConstraint activateConstraints:@[
        [self.emptyStateLabel.topAnchor constraintEqualToAnchor:emptyInner.topAnchor constant:18.0],
        [self.emptyStateLabel.bottomAnchor constraintEqualToAnchor:emptyInner.bottomAnchor constant:-18.0],
        [self.emptyStateLabel.leadingAnchor constraintEqualToAnchor:emptyInner.leadingAnchor constant:16.0],
        [self.emptyStateLabel.trailingAnchor constraintEqualToAnchor:emptyInner.trailingAnchor constant:-16.0],
    ]];
    self.emptyStateView = tf_settings_card_custom(emptyInner);

    NSStackView *stack = tf_settings_vstack(@[toolbar, self.contentRow, self.emptyStateView], 12.0);
    for (NSView *view in stack.arrangedSubviews) {
        [view.widthAnchor constraintEqualToAnchor:stack.widthAnchor].active = YES;
    }
    self.view = stack;

    __weak TFSettingsHistoryPage *weakSelf = self;
    self.historyObserver = [[NSNotificationCenter defaultCenter]
        addObserverForName:TFHistoryDidChangeNotification
                    object:nil
                     queue:[NSOperationQueue mainQueue]
                usingBlock:^(NSNotification * _Nonnull note) {
        (void)note;
        TFSettingsHistoryPage *page = weakSelf;
        if (page != nil) [page refreshPage];
    }];

    [self refreshPage];
}

- (void)buildRetentionPopover {
    self.retentionPopup = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
    self.retentionPopup.target = self;
    self.retentionPopup.action = @selector(retentionChanged:);
    [self.retentionPopup.widthAnchor constraintGreaterThanOrEqualToConstant:130.0].active = YES;
    [self.retentionPopup setAccessibilityLabel:@"History retention"];
    NSArray<NSNumber *> *days = @[@0, @1, @7, @30, @90, @(-1)];
    for (NSNumber *value in days) {
        [self.retentionPopup addItemWithTitle:tf_history_retention_display(value.integerValue)];
        self.retentionPopup.lastItem.representedObject = value;
    }

    self.keepRecordingsSwitch = [[NSSwitch alloc] initWithFrame:NSZeroRect];
    self.keepRecordingsSwitch.target = self;
    self.keepRecordingsSwitch.action = @selector(keepRecordingsToggled:);
    self.keepRecordingsSwitch.toolTip = @"Keep audio recordings in addition to transcripts.";
    [self.keepRecordingsSwitch setAccessibilityLabel:@"Keep recordings"];

    self.clearButton = [NSButton buttonWithTitle:@"Clear History…"
                                           target:self
                                           action:@selector(clearHistoryClicked:)];
    self.clearButton.translatesAutoresizingMaskIntoConstraints = NO;
    self.clearButton.controlSize = NSControlSizeSmall;
    self.clearButton.bezelStyle = NSBezelStyleRounded;
    [self.clearButton setAccessibilityLabel:@"Clear history"];
    [self.clearButton setContentHuggingPriority:NSLayoutPriorityRequired
                                 forOrientation:NSLayoutConstraintOrientationHorizontal];

    self.clearStatusLabel = tf_settings_caption(@"");
    self.clearStatusLabel.hidden = YES;
    self.clearStatusLabel.textColor = [NSColor secondaryLabelColor];
    [self.clearStatusLabel setAccessibilityLabel:@"History status"];

    self.confirmClearButton = [NSButton buttonWithTitle:@"Clear History"
                                                 target:self
                                                 action:@selector(confirmClearClicked:)];
    self.confirmClearButton.bezelStyle = NSBezelStyleRounded;
    [self.confirmClearButton setAccessibilityLabel:@"Confirm clear history"];

    self.cancelClearButton = [NSButton buttonWithTitle:@"Cancel"
                                                target:self
                                                action:@selector(cancelClearClicked:)];
    self.cancelClearButton.bezelStyle = NSBezelStyleRounded;
    [self.cancelClearButton setAccessibilityLabel:@"Cancel clear history"];

    NSTextField *confirmLabel = tf_settings_caption(@"Clear all history? This removes every transcript and saved recording.");
    NSStackView *confirmButtons = tf_settings_hstack(@[self.confirmClearButton, self.cancelClearButton], 8.0);
    NSStackView *confirmStack = tf_settings_vstack(@[confirmLabel, confirmButtons], 8.0);
    [confirmLabel.widthAnchor constraintEqualToAnchor:confirmStack.widthAnchor].active = YES;
    NSView *confirmInner = [[NSView alloc] initWithFrame:NSZeroRect];
    [confirmInner addSubview:confirmStack];
    [NSLayoutConstraint activateConstraints:@[
        [confirmStack.topAnchor constraintEqualToAnchor:confirmInner.topAnchor constant:12.0],
        [confirmStack.bottomAnchor constraintEqualToAnchor:confirmInner.bottomAnchor constant:-12.0],
        [confirmStack.leadingAnchor constraintEqualToAnchor:confirmInner.leadingAnchor constant:14.0],
        [confirmStack.trailingAnchor constraintEqualToAnchor:confirmInner.trailingAnchor constant:-14.0],
    ]];
    self.confirmClearView = tf_settings_card_custom(confirmInner);
    self.confirmClearView.hidden = YES;

    NSView *optionsCard = tf_settings_card(@[
        tf_settings_row(@"Retention",
                        @"How long TinyFlow keeps transcript history.",
                        @"clock", self.retentionPopup),
        tf_settings_row(@"Keep recordings",
                        @"Also keep audio recordings locally in addition to transcripts.",
                        @"waveform", self.keepRecordingsSwitch),
        tf_settings_row(@"Clear History",
                        @"Remove all saved transcripts and recordings.",
                        @"trash", self.clearButton),
    ]);

    NSStackView *popoverStack = tf_settings_vstack(@[
        tf_settings_section_header(@"History Options"),
        optionsCard,
        self.confirmClearView,
        self.clearStatusLabel,
    ], 10.0);
    for (NSView *view in popoverStack.arrangedSubviews) {
        [view.widthAnchor constraintEqualToAnchor:popoverStack.widthAnchor].active = YES;
    }
    self.retentionPopoverStack = popoverStack;
    NSView *root = [[NSView alloc] initWithFrame:NSMakeRect(0.0, 0.0, 440.0, 220.0)];
    root.autoresizingMask = NSViewNotSizable;
    [root addSubview:popoverStack];
    [NSLayoutConstraint activateConstraints:@[
        [root.widthAnchor constraintEqualToConstant:440.0],
        [popoverStack.topAnchor constraintEqualToAnchor:root.topAnchor constant:14.0],
        [popoverStack.leadingAnchor constraintEqualToAnchor:root.leadingAnchor constant:14.0],
        [popoverStack.trailingAnchor constraintEqualToAnchor:root.trailingAnchor constant:-14.0],
        [popoverStack.bottomAnchor constraintEqualToAnchor:root.bottomAnchor constant:-14.0],
    ]];
    self.retentionPopoverRoot = root;
    NSViewController *controller = [[NSViewController alloc] init];
    controller.view = root;

    self.retentionPopover = [[NSPopover alloc] init];
    self.retentionPopover.behavior = NSPopoverBehaviorTransient;
    self.retentionPopover.contentViewController = controller;
    self.retentionPopover.contentSize = NSMakeSize(440.0, 220.0);
}

- (void)updateRetentionPopoverSize {
    if (self.retentionPopoverRoot == nil || self.retentionPopoverStack == nil) return;
    [self.retentionPopoverRoot layoutSubtreeIfNeeded];
    CGFloat height = ceil([self.retentionPopoverStack fittingSize].height) + 28.0;
    height = MAX(120.0, height);
    NSSize size = NSMakeSize(440.0, height);
    self.retentionPopoverRoot.frame = NSMakeRect(0.0, 0.0, size.width, size.height);
    self.retentionPopover.contentSize = size;
    self.retentionPopover.contentViewController.preferredContentSize = size;
}

- (void)buildHistoryListAndDetail {
    self.historyTable = [[NSTableView alloc] initWithFrame:NSZeroRect];
    self.historyTable.autoresizingMask = NSViewWidthSizable;
    NSTableColumn *column = [[NSTableColumn alloc] initWithIdentifier:@"historyEntry"];
    column.width = 210.0;
    column.resizingMask = NSTableColumnAutoresizingMask;
    [self.historyTable addTableColumn:column];
    self.historyTable.headerView = nil;
    self.historyTable.backgroundColor = NSColor.clearColor;
    self.historyTable.selectionHighlightStyle = NSTableViewSelectionHighlightStyleRegular;
    self.historyTable.allowsEmptySelection = YES;
    self.historyTable.allowsMultipleSelection = NO;
    self.historyTable.rowHeight = 54.0;
    self.historyTable.intercellSpacing = NSMakeSize(0.0, 1.0);
    self.historyTable.delegate = self;
    self.historyTable.dataSource = self;
    [self.historyTable setAccessibilityLabel:@"Dictation history"];

    self.historyScrollView = [[NSScrollView alloc] initWithFrame:NSZeroRect];
    self.historyScrollView.translatesAutoresizingMaskIntoConstraints = NO;
    self.historyScrollView.drawsBackground = NO;
    self.historyScrollView.borderType = NSBezelBorder;
    self.historyScrollView.hasVerticalScroller = YES;
    self.historyScrollView.autohidesScrollers = YES;
    self.historyScrollView.horizontalScroller = nil;
    self.historyScrollView.documentView = self.historyTable;
    [self.historyScrollView.widthAnchor constraintEqualToConstant:220.0].active = YES;
    [self.historyScrollView.heightAnchor constraintEqualToConstant:360.0].active = YES;
    [self.historyScrollView setContentHuggingPriority:NSLayoutPriorityRequired
                                       forOrientation:NSLayoutConstraintOrientationHorizontal];

    self.detailMetaLabel = tf_settings_label(@"", [NSFont systemFontOfSize:13.0 weight:NSFontWeightSemibold],
                                             [NSColor labelColor]);
    self.detailSecondaryMetaLabel = tf_settings_label(@"", [NSFont systemFontOfSize:[NSFont smallSystemFontSize]],
                                                      [NSColor secondaryLabelColor]);
    self.detailMetaLabel.toolTip = nil;
    self.detailSecondaryMetaLabel.toolTip = nil;

    self.detailTextView = [[NSTextView alloc] initWithFrame:NSMakeRect(0.0, 0.0, 260.0, 160.0)];
    self.detailTextView.editable = NO;
    self.detailTextView.selectable = YES;
    self.detailTextView.richText = NO;
    self.detailTextView.drawsBackground = NO;
    self.detailTextView.font = [NSFont systemFontOfSize:13.0];
    self.detailTextView.textColor = [NSColor labelColor];
    self.detailTextView.textContainerInset = NSMakeSize(6.0, 6.0);
    self.detailTextView.autoresizingMask = NSViewWidthSizable;
    self.detailTextView.verticallyResizable = YES;
    self.detailTextView.horizontallyResizable = NO;
    self.detailTextView.minSize = NSMakeSize(0.0, 0.0);
    self.detailTextView.maxSize = NSMakeSize(CGFLOAT_MAX, CGFLOAT_MAX);
    self.detailTextView.textContainer.containerSize = NSMakeSize(0.0, CGFLOAT_MAX);
    self.detailTextView.textContainer.widthTracksTextView = YES;
    self.detailTextView.layoutManager.allowsNonContiguousLayout = YES;
    self.detailTextView.string = @"";
    [self.detailTextView setAccessibilityLabel:@"Dictation transcript"];

    self.detailTextScrollView = [[NSScrollView alloc] initWithFrame:NSZeroRect];
    self.detailTextScrollView.translatesAutoresizingMaskIntoConstraints = NO;
    self.detailTextScrollView.borderType = NSBezelBorder;
    self.detailTextScrollView.drawsBackground = NO;
    self.detailTextScrollView.hasVerticalScroller = YES;
    self.detailTextScrollView.autohidesScrollers = YES;
    self.detailTextScrollView.documentView = self.detailTextView;
    [self.detailTextScrollView.heightAnchor constraintEqualToConstant:170.0].active = YES;

    self.transcriptCopyButton = [NSButton buttonWithTitle:@"Copy" target:self action:@selector(copySelected:)];
    self.transcriptCopyButton.controlSize = NSControlSizeSmall;
    self.transcriptCopyButton.bezelStyle = NSBezelStyleRounded;
    [self.transcriptCopyButton setAccessibilityLabel:@"Copy transcript"];
    self.transcriptCopyButton.toolTip = @"Copy this transcript to the clipboard";

    self.deleteButton = [NSButton buttonWithTitle:@"Delete" target:self action:@selector(deleteSelected:)];
    self.deleteButton.controlSize = NSControlSizeSmall;
    self.deleteButton.bezelStyle = NSBezelStyleRounded;
    [self.deleteButton setAccessibilityLabel:@"Delete dictation"];
    self.deleteButton.toolTip = @"Delete this dictation from history";

    self.transcribeButton = [NSButton buttonWithTitle:@"Transcribe Again"
                                               target:self
                                               action:@selector(transcribeSelected:)];
    self.transcribeButton.controlSize = NSControlSizeSmall;
    self.transcribeButton.bezelStyle = NSBezelStyleRounded;
    self.transcribeButton.hidden = YES;
    [self.transcribeButton setAccessibilityLabel:@"Transcribe again from saved recording"];
    self.transcribeButton.toolTip = @"Re-run speech recognition on the saved recording";

    self.transcribeSpinner = [[NSProgressIndicator alloc] initWithFrame:NSZeroRect];
    self.transcribeSpinner.translatesAutoresizingMaskIntoConstraints = NO;
    self.transcribeSpinner.style = NSProgressIndicatorStyleSpinning;
    self.transcribeSpinner.controlSize = NSControlSizeSmall;
    self.transcribeSpinner.indeterminate = YES;
    self.transcribeSpinner.displayedWhenStopped = NO;
    self.transcribeSpinner.hidden = YES;
    [self.transcribeSpinner.widthAnchor constraintEqualToConstant:16.0].active = YES;
    [self.transcribeSpinner.heightAnchor constraintEqualToConstant:16.0].active = YES;
    [self.transcribeSpinner setAccessibilityLabel:@"Transcribing"];

    NSStackView *buttonsRow = tf_settings_hstack(@[
        self.transcriptCopyButton,
        self.deleteButton,
        self.transcribeButton,
        self.transcribeSpinner,
    ], 8.0);

    self.detailStatusLabel = tf_settings_caption(@"");
    self.detailStatusLabel.hidden = YES;
    [self.detailStatusLabel setAccessibilityLabel:@"Dictation status"];

    NSStackView *detailStack = tf_settings_vstack(@[
        self.detailMetaLabel,
        self.detailSecondaryMetaLabel,
        self.detailTextScrollView,
        buttonsRow,
        self.detailStatusLabel,
    ], 8.0);
    for (NSView *view in detailStack.arrangedSubviews) {
        [view.widthAnchor constraintEqualToAnchor:detailStack.widthAnchor].active = YES;
    }
    NSView *detailInner = [[NSView alloc] initWithFrame:NSZeroRect];
    [detailInner addSubview:detailStack];
    [NSLayoutConstraint activateConstraints:@[
        [detailStack.topAnchor constraintEqualToAnchor:detailInner.topAnchor constant:14.0],
        [detailStack.leadingAnchor constraintEqualToAnchor:detailInner.leadingAnchor constant:14.0],
        [detailStack.trailingAnchor constraintEqualToAnchor:detailInner.trailingAnchor constant:-14.0],
        [detailStack.bottomAnchor constraintEqualToAnchor:detailInner.bottomAnchor constant:-14.0],
    ]];
    self.detailCard = tf_settings_card_custom(detailInner);
    [self.detailCard.heightAnchor constraintEqualToConstant:360.0].active = YES;
    [self.detailCard.widthAnchor constraintGreaterThanOrEqualToConstant:220.0].active = YES;
    [self.detailCard setContentHuggingPriority:NSLayoutPriorityDefaultLow
                                forOrientation:NSLayoutConstraintOrientationHorizontal];

    NSStackView *contentRow = [[NSStackView alloc] initWithFrame:NSZeroRect];
    contentRow.translatesAutoresizingMaskIntoConstraints = NO;
    contentRow.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    contentRow.alignment = NSLayoutAttributeTop;
    contentRow.spacing = 12.0;
    [contentRow addArrangedSubview:self.historyScrollView];
    [contentRow addArrangedSubview:self.detailCard];
    self.contentRow = contentRow;
}

- (void)showRetentionPopover:(NSButton *)sender {
    if (self.retentionPopover.shown) {
        [self.retentionPopover close];
        return;
    }
    [self refreshPage];
    [self updateRetentionPopoverSize];
    [self.retentionPopover showRelativeToRect:sender.bounds ofView:sender preferredEdge:NSRectEdgeMaxY];
}

#pragma mark - Refresh

- (void)refreshPage {
    NSInteger selectedDays = tf_setting_history_retention_days();
    NSMenuItem *selectedRetentionItem = nil;
    for (NSMenuItem *item in self.retentionPopup.itemArray) {
        if ([item.representedObject isKindOfClass:NSNumber.class] &&
            [item.representedObject integerValue] == selectedDays) {
            selectedRetentionItem = item;
            break;
        }
    }
    if (selectedRetentionItem != nil && self.retentionPopup.selectedItem != selectedRetentionItem) {
        [self.retentionPopup selectItem:selectedRetentionItem];
    }
    NSString *retentionTooltip = self.retentionPopup.titleOfSelectedItem;
    if (![self.retentionPopup.toolTip isEqualToString:retentionTooltip]) {
        self.retentionPopup.toolTip = retentionTooltip;
    }
    NSControlStateValue keepState = tf_setting_history_keep_recordings()
        ? NSControlStateValueOn : NSControlStateValueOff;
    if (self.keepRecordingsSwitch.state != keepState) {
        self.keepRecordingsSwitch.state = keepState;
    }
    NSString *retentionTitle = [NSString stringWithFormat:@"Retention: %@",
                                tf_history_retention_display(selectedDays)];
    if (![self.retentionButton.title isEqualToString:retentionTitle]) {
        self.retentionButton.title = retentionTitle;
    }
    NSString *retentionAccessibilityLabel =
        [NSString stringWithFormat:@"History retention options, currently %@",
         tf_history_retention_display(selectedDays)];
    if (![[self.retentionButton accessibilityLabel] isEqualToString:retentionAccessibilityLabel]) {
        [self.retentionButton setAccessibilityLabel:retentionAccessibilityLabel];
    }

    self.allEntries = tf_history_entries();
    self.filteredEntries = tf_history_search(self.searchQuery);

    if (self.selectedEntryId != nil) {
        BOOL stillVisible = NO;
        for (TFHistoryEntry *entry in self.filteredEntries) {
            if ([entry.entryId isEqualToString:self.selectedEntryId]) {
                stillVisible = YES;
                break;
            }
        }
        if (!stillVisible) self.selectedEntryId = nil;
    }
    if (self.selectedEntryId == nil && self.filteredEntries.count > 0) {
        self.selectedEntryId = self.filteredEntries.firstObject.entryId;
    }
    if (self.allEntries.count == 0) {
        self.confirmClearView.hidden = YES;
    }

    self.updatingTableSelection = YES;
    [self.historyTable reloadData];
    NSInteger selectedRow = -1;
    if (self.selectedEntryId != nil) {
        for (NSUInteger i = 0; i < self.filteredEntries.count; i++) {
            if ([self.filteredEntries[i].entryId isEqualToString:self.selectedEntryId]) {
                selectedRow = (NSInteger)i;
                break;
            }
        }
    }
    if (selectedRow >= 0) {
        [self.historyTable selectRowIndexes:[NSIndexSet indexSetWithIndex:(NSUInteger)selectedRow]
                       byExtendingSelection:NO];
    } else {
        [self.historyTable deselectAll:nil];
    }
    self.updatingTableSelection = NO;

    if (self.filteredEntries.count == 0) {
        if (!self.contentRow.hidden) self.contentRow.hidden = YES;
        if (self.emptyStateView.hidden) self.emptyStateView.hidden = NO;
        NSString *message = nil;
        if (self.allEntries.count > 0 && self.searchQuery.length > 0) {
            message = [NSString stringWithFormat:@"No dictations match “%@”.", self.searchQuery];
        } else if (selectedDays == 0) {
            message = @"History is off. Choose a retention period in History options to keep new transcripts.";
        } else {
            message = @"No history yet. Delivered dictations will appear here when history is on.";
        }
        if (![self.emptyStateLabel.stringValue isEqualToString:message]) {
            self.emptyStateLabel.stringValue = message;
            [self.emptyStateLabel setAccessibilityLabel:message];
        }
    } else {
        if (self.contentRow.hidden) self.contentRow.hidden = NO;
        if (!self.emptyStateView.hidden) self.emptyStateView.hidden = YES;
    }
    [self updateDetail];
}

- (void)updateDetail {
    TFHistoryEntry *entry = nil;
    if (self.selectedEntryId != nil) {
        for (TFHistoryEntry *candidate in self.filteredEntries) {
            if ([candidate.entryId isEqualToString:self.selectedEntryId]) {
                entry = candidate;
                break;
            }
        }
    }
    if (entry == nil) {
        if (![self.detailMetaLabel.stringValue isEqualToString:@"Select a dictation"]) {
            self.detailMetaLabel.stringValue = @"Select a dictation";
        }
        if (self.detailSecondaryMetaLabel.stringValue.length > 0) {
            self.detailSecondaryMetaLabel.stringValue = @"";
        }
        if (self.detailTextView.string.length > 0) {
            self.detailTextView.string = @"";
        }
        if (self.transcriptCopyButton.enabled) self.transcriptCopyButton.enabled = NO;
        if (self.deleteButton.enabled) self.deleteButton.enabled = NO;
        if (!self.transcribeButton.hidden) self.transcribeButton.hidden = YES;
        if (self.transcribeButton.enabled) self.transcribeButton.enabled = NO;
        if (!self.transcribeSpinner.hidden) {
            [self.transcribeSpinner stopAnimation:nil];
            self.transcribeSpinner.hidden = YES;
        }
        return;
    }

    NSString *relative = tf_history_relative_time(entry.createdAt, nil);
    NSString *appDisplay = entry.appName.length > 0 ? entry.appName : @"Unknown app";
    NSString *fullDate = [NSDateFormatter localizedStringFromDate:entry.createdAt
                                                        dateStyle:NSDateFormatterMediumStyle
                                                        timeStyle:NSDateFormatterShortStyle];
    NSString *meta = [NSString stringWithFormat:@"%@ · %@", relative, appDisplay];
    if (![self.detailMetaLabel.stringValue isEqualToString:meta]) {
        self.detailMetaLabel.stringValue = meta;
    }
    if (![self.detailMetaLabel.toolTip isEqualToString:fullDate]) {
        self.detailMetaLabel.toolTip = fullDate;
    }
    NSString *language = entry.language.length > 0 ? entry.language : @"en";
    NSURL *recordingURL = tf_history_recording_url(entry);
    NSString *recordingText = recordingURL != nil ? @"Recording saved" : @"No recording";
    NSString *secondaryMeta = [NSString stringWithFormat:@"%@ · %@ · %@ · %@",
                               fullDate, language,
                               tf_history_duration_text(entry.durationMs),
                               recordingText];
    if (![self.detailSecondaryMetaLabel.stringValue isEqualToString:secondaryMeta]) {
        self.detailSecondaryMetaLabel.stringValue = secondaryMeta;
    }
    if (![self.detailSecondaryMetaLabel.toolTip isEqualToString:secondaryMeta]) {
        self.detailSecondaryMetaLabel.toolTip = secondaryMeta;
    }
    NSString *detailText = entry.text ?: @"";
    if (![self.detailTextView.string isEqualToString:detailText]) {
        self.detailTextView.string = detailText;
    }
    BOOL copyEnabled = entry.text.length > 0;
    if (self.transcriptCopyButton.enabled != copyEnabled) {
        self.transcriptCopyButton.enabled = copyEnabled;
    }
    if (!self.deleteButton.enabled) self.deleteButton.enabled = YES;

    BOOL hasRecording = recordingURL != nil;
    if (self.transcribeButton.hidden != !hasRecording) {
        self.transcribeButton.hidden = !hasRecording;
    }
    BOOL transcribingThis = self.transcribingEntryId != nil &&
        [self.transcribingEntryId isEqualToString:entry.entryId];
    BOOL transcribeEnabled = hasRecording && self.transcribingEntryId == nil;
    if (self.transcribeButton.enabled != transcribeEnabled) {
        self.transcribeButton.enabled = transcribeEnabled;
    }
    if (transcribingThis) {
        if (self.transcribeSpinner.hidden) {
            self.transcribeSpinner.hidden = NO;
            [self.transcribeSpinner startAnimation:nil];
        }
    } else if (!self.transcribeSpinner.hidden) {
        [self.transcribeSpinner stopAnimation:nil];
        self.transcribeSpinner.hidden = YES;
    }
}

#pragma mark - Table View

- (NSInteger)numberOfRowsInTableView:(NSTableView *)tableView {
    (void)tableView;
    return (NSInteger)self.filteredEntries.count;
}

- (nullable NSView *)tableView:(NSTableView *)tableView
            viewForTableColumn:(nullable NSTableColumn *)tableColumn
                           row:(NSInteger)row {
    (void)tableColumn;
    if (row < 0 || (NSUInteger)row >= self.filteredEntries.count) return nil;
    NSTableCellView *cell = [tableView makeViewWithIdentifier:@"HistoryEntryCell" owner:self];
    if (cell == nil) {
        cell = [[NSTableCellView alloc] initWithFrame:NSZeroRect];
        cell.identifier = @"HistoryEntryCell";
        NSTextField *snippet = tf_settings_label(@"", [NSFont systemFontOfSize:13.0], [NSColor labelColor]);
        snippet.lineBreakMode = NSLineBreakByTruncatingTail;
        snippet.maximumNumberOfLines = 1;
        snippet.translatesAutoresizingMaskIntoConstraints = NO;
        NSTextField *time = tf_settings_label(@"", [NSFont systemFontOfSize:11.0],
                                              [NSColor secondaryLabelColor]);
        time.lineBreakMode = NSLineBreakByTruncatingTail;
        time.translatesAutoresizingMaskIntoConstraints = NO;
        time.tag = 101;
        [cell addSubview:snippet];
        [cell addSubview:time];
        cell.textField = snippet;
        [NSLayoutConstraint activateConstraints:@[
            [snippet.leadingAnchor constraintEqualToAnchor:cell.leadingAnchor constant:10.0],
            [snippet.trailingAnchor constraintEqualToAnchor:cell.trailingAnchor constant:-10.0],
            [snippet.topAnchor constraintEqualToAnchor:cell.topAnchor constant:7.0],
            [time.leadingAnchor constraintEqualToAnchor:cell.leadingAnchor constant:10.0],
            [time.trailingAnchor constraintEqualToAnchor:cell.trailingAnchor constant:-10.0],
            [time.topAnchor constraintEqualToAnchor:snippet.bottomAnchor constant:3.0],
            [time.bottomAnchor constraintLessThanOrEqualToAnchor:cell.bottomAnchor constant:-6.0],
        ]];
    }
    TFHistoryEntry *entry = self.filteredEntries[(NSUInteger)row];
    NSString *snippet = tf_history_preview_snippet(entry.text);
    cell.textField.stringValue = snippet;
    NSTextField *time = (NSTextField *)[cell viewWithTag:101];
    NSString *relative = tf_history_relative_time(entry.createdAt, nil);
    time.stringValue = entry.appName.length > 0
        ? [NSString stringWithFormat:@"%@ · %@", relative, entry.appName]
        : relative;
    [cell setAccessibilityLabel:[NSString stringWithFormat:@"%@, %@", snippet, time.stringValue]];
    return cell;
}

- (void)tableViewSelectionDidChange:(NSNotification *)notification {
    (void)notification;
    if (self.updatingTableSelection) return;
    NSInteger row = self.historyTable.selectedRow;
    if (row >= 0 && (NSUInteger)row < self.filteredEntries.count) {
        self.selectedEntryId = self.filteredEntries[(NSUInteger)row].entryId;
    } else {
        self.selectedEntryId = nil;
    }
    self.detailStatusLabel.stringValue = @"";
    self.detailStatusLabel.hidden = YES;
    [self updateDetail];
}

#pragma mark - Search

- (void)searchChanged:(id _Nullable)sender {
    (void)sender;
    self.searchQuery = [self.searchField.stringValue stringByTrimmingCharactersInSet:
                        [NSCharacterSet whitespaceAndNewlineCharacterSet]];
    self.detailStatusLabel.stringValue = @"";
    self.detailStatusLabel.hidden = YES;
    [self refreshPage];
}

- (void)controlTextDidChange:(NSNotification *)notification {
    if (notification.object == self.searchField) {
        [self searchChanged:self.searchField];
    }
}

#pragma mark - Actions

- (void)retentionChanged:(NSPopUpButton *)sender {
    id value = sender.selectedItem.representedObject;
    if (![value isKindOfClass:NSNumber.class]) return;
    NSInteger days = [value integerValue];
    tf_set_pref_history_retention_days(days);
    if (days == 0) {
        self.clearStatusLabel.stringValue = @"History is off. Existing transcripts and recordings were removed.";
        self.clearStatusLabel.hidden = NO;
    } else {
        self.clearStatusLabel.stringValue = [NSString stringWithFormat:@"Retention set to %@.",
                                             tf_history_retention_display(days)];
        self.clearStatusLabel.hidden = NO;
    }
    [self refreshPage];
    [self updateRetentionPopoverSize];
}

- (void)keepRecordingsToggled:(NSSwitch *)sender {
    BOOL enabled = sender.state == NSControlStateValueOn;
    tf_set_pref_history_keep_recordings(enabled);
    self.clearStatusLabel.stringValue = enabled
        ? @"New dictations will also keep their audio recording."
        : @"Keep recordings is off. Saved recordings were deleted.";
    self.clearStatusLabel.hidden = NO;
    [self refreshPage];
    [self updateRetentionPopoverSize];
}

- (void)clearHistoryClicked:(id _Nullable)sender {
    (void)sender;
    if (self.allEntries.count == 0) {
        self.confirmClearView.hidden = YES;
        self.clearStatusLabel.stringValue = @"No history to clear.";
        self.clearStatusLabel.hidden = NO;
        [self updateRetentionPopoverSize];
        return;
    }
    self.confirmClearView.hidden = NO;
    self.clearStatusLabel.stringValue = @"Confirm clearing all history below.";
    self.clearStatusLabel.hidden = NO;
    [self updateRetentionPopoverSize];
}

- (void)confirmClearClicked:(id _Nullable)sender {
    (void)sender;
    tf_history_clear_all();
    self.selectedEntryId = nil;
    self.confirmClearView.hidden = YES;
    self.clearStatusLabel.stringValue = @"History cleared.";
    self.clearStatusLabel.hidden = NO;
    [self refreshPage];
    [self updateRetentionPopoverSize];
}

- (void)cancelClearClicked:(id _Nullable)sender {
    (void)sender;
    self.confirmClearView.hidden = YES;
    self.clearStatusLabel.stringValue = @"Clear canceled.";
    self.clearStatusLabel.hidden = NO;
    [self updateRetentionPopoverSize];
}

- (TFHistoryEntry * _Nullable)selectedEntry {
    if (self.selectedEntryId == nil) return nil;
    for (TFHistoryEntry *entry in self.filteredEntries) {
        if ([entry.entryId isEqualToString:self.selectedEntryId]) return entry;
    }
    return nil;
}

- (void)copySelected:(id _Nullable)sender {
    (void)sender;
    TFHistoryEntry *entry = [self selectedEntry];
    if (entry == nil) return;
    NSPasteboard *pb = [NSPasteboard generalPasteboard];
    [pb clearContents];
    BOOL ok = [pb setString:(entry.text ?: @"") forType:NSPasteboardTypeString];
    self.detailStatusLabel.stringValue = ok ? @"Copied to clipboard." : @"Could not copy to clipboard.";
    self.detailStatusLabel.hidden = NO;
}

- (void)deleteSelected:(id _Nullable)sender {
    (void)sender;
    TFHistoryEntry *entry = [self selectedEntry];
    if (entry == nil) return;
    NSString *entryId = [entry.entryId copy];
    self.selectedEntryId = nil;
    BOOL ok = tf_history_delete_entry(entryId);
    self.detailStatusLabel.stringValue = ok ? @"Dictation deleted." : @"Could not delete dictation.";
    self.detailStatusLabel.hidden = NO;
    [self refreshPage];
}

- (void)transcribeSelected:(id _Nullable)sender {
    (void)sender;
    TFHistoryEntry *entry = [self selectedEntry];
    if (entry == nil || self.transcribingEntryId != nil) return;
    if (tf_history_recording_url(entry) == nil) return;
    NSString *entryId = [entry.entryId copy];
    self.transcribingEntryId = entryId;
    self.detailStatusLabel.stringValue = @"Transcribing again…";
    self.detailStatusLabel.hidden = NO;
    [self updateDetail];
    __weak TFSettingsHistoryPage *weakSelf = self;
    tf_history_transcribe_again(entryId, ^(NSString *message) {
        TFSettingsHistoryPage *page = weakSelf;
        if (page == nil || ![page.selectedEntryId isEqualToString:entryId]) return;
        page.detailStatusLabel.stringValue = message;
        page.detailStatusLabel.hidden = NO;
    }, ^(TFHistoryEntry * _Nullable updated, NSError * _Nullable error) {
        TFSettingsHistoryPage *page = weakSelf;
        if (page == nil) return;
        if ([page.transcribingEntryId isEqualToString:entryId]) {
            page.transcribingEntryId = nil;
        }
        if (error != nil) {
            page.detailStatusLabel.stringValue = error.localizedDescription ?: @"Could not transcribe again.";
        } else if (updated != nil) {
            page.detailStatusLabel.stringValue = @"Transcript updated.";
            page.selectedEntryId = updated.entryId;
        } else {
            page.detailStatusLabel.stringValue = @"Transcript updated.";
        }
        page.detailStatusLabel.hidden = NO;
        [page refreshPage];
    });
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
