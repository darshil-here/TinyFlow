// TinyFlow Personal Vocabulary & manual on-device correction review.
#if !__has_feature(objc_arc)
#error "native/vocabulary.m must be compiled with -fobjc-arc"
#endif

#import <AppKit/AppKit.h>
#include "../include/tinyflow-models.h"
#include "../include/tinyflow-ui.h"
#include <stdint.h>

static NSString *const kEntriesKey = @"tf.vocab.entries";
static NSString *const kLearningKey = @"tf.vocab.learningEnabled";
static NSString *const kChangedNote = @"TFVocabularyDidChangeNotification";
static NSString *const kLangAll = @"*";

enum {
    kMaxEntries = 200,
    kMaxFieldLen = 80,
    kMaxContextTerms = 80,
    kMaxContextChars = 1024,
    kMaxTranscriptChars = 8192,
    kMaxDiffTokens = 256,
    kMaxSpanTokens = 4,
    kMaxSuggestions = 24,
};

static NSString *tf_norm_lang(NSString * _Nullable raw) {
    NSString *s = raw ? [[raw stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] lowercaseString] : @"";
    if (s.length == 0) return @"en";
    if ([s isEqualToString:@"all"] || [s isEqualToString:kLangAll]) return kLangAll;
    s = [s stringByReplacingOccurrencesOfString:@"_" withString:@"-"];
    return s.length > 16 ? [s substringToIndex:16] : s;
}

static BOOL tf_lang_matches(NSString *entryLang, NSString *queryLang) {
    if ([entryLang isEqualToString:kLangAll] || [queryLang isEqualToString:kLangAll] ||
        [entryLang isEqualToString:queryLang]) return YES;
    NSRange eDash = [entryLang rangeOfString:@"-"];
    NSRange qDash = [queryLang rangeOfString:@"-"];
    NSString *eb = eDash.location != NSNotFound ? [entryLang substringToIndex:eDash.location] : entryLang;
    NSString *qb = qDash.location != NSNotFound ? [queryLang substringToIndex:qDash.location] : queryLang;
    return eb.length > 0 && [eb isEqualToString:qb];
}

static NSString *tf_clean_field(NSString * _Nullable raw) {
    if (![raw isKindOfClass:[NSString class]]) return @"";
    NSCharacterSet *ctrl = [NSCharacterSet controlCharacterSet];
    NSCharacterSet *ws = [NSCharacterSet whitespaceAndNewlineCharacterSet];
    NSMutableString *out = [NSMutableString string];
    BOOL pendingSpace = NO;
    for (NSUInteger i = 0; i < raw.length && out.length < kMaxFieldLen; ) {
        NSRange seq = [raw rangeOfComposedCharacterSequenceAtIndex:i];
        NSString *p = [raw substringWithRange:seq];
        unichar c = [p characterAtIndex:0];
        if ([ws characterIsMember:c]) {
            if (out.length > 0) pendingSpace = YES;
        } else if (![ctrl characterIsMember:c]) {
            if (pendingSpace) {
                if (out.length + 1 >= kMaxFieldLen) break;
                [out appendString:@" "];
                pendingSpace = NO;
            }
            if (out.length + p.length > kMaxFieldLen) break;
            [out appendString:p];
        }
        i = NSMaxRange(seq);
    }
    return [out stringByTrimmingCharactersInSet:ws];
}

#pragma mark - Store

@interface TFVocabStore : NSObject
@end

@implementation TFVocabStore {
    id _lock;
    BOOL _loaded;
    BOOL _learning;
    NSArray<NSDictionary<NSString *, NSString *> *> *_entries;
    NSString *_lastText;
    NSString *_lastLang;
    uint64_t _seq;
}

+ (instancetype)shared {
    static TFVocabStore *s;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ s = [[TFVocabStore alloc] init]; });
    return s;
}

- (instancetype)init {
    if ((self = [super init])) {
        _lock = [[NSObject alloc] init];
        _entries = @[];
        _lastText = @"";
        _lastLang = @"en";
    }
    return self;
}

- (NSArray<NSDictionary<NSString *, NSString *> *> *)sanitize:(id)raw {
    if (![raw isKindOfClass:[NSArray class]]) return @[];
    NSMutableArray *out = [NSMutableArray array];
    NSMutableSet *seen = [NSMutableSet set];
    for (id item in (NSArray *)raw) {
        if (out.count >= kMaxEntries || ![item isKindOfClass:[NSDictionary class]]) continue;
        NSDictionary *d = item;
        NSString *term = tf_clean_field(d[@"term"]);
        if (term.length == 0) continue;
        NSString *orig = tf_clean_field(d[@"original"]);
        if ([orig isEqualToString:term]) orig = @"";
        NSString *lang = tf_norm_lang(d[@"lang"]);
        NSString *key = [NSString stringWithFormat:@"%@\n%@\n%@", lang, orig.lowercaseString, term.lowercaseString];
        if ([seen containsObject:key]) continue;
        [seen addObject:key];
        NSString *eid = [d[@"id"] isKindOfClass:[NSString class]] && [d[@"id"] length] > 0 ? d[@"id"] : [NSUUID UUID].UUIDString;
        [out addObject:@{ @"id": eid, @"lang": lang, @"term": term, @"original": orig }];
    }
    return [out copy];
}

- (void)loadLocked {
    if (_loaded) return;
    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
    _entries = [self sanitize:[ud arrayForKey:kEntriesKey]];
    _learning = [ud boolForKey:kLearningKey];
    _loaded = YES;
}

- (void)notify {
    if ([NSThread isMainThread]) {
        [[NSNotificationCenter defaultCenter] postNotificationName:kChangedNote object:nil];
    } else {
        dispatch_async(dispatch_get_main_queue(), ^{
            [[NSNotificationCenter defaultCenter] postNotificationName:kChangedNote object:nil];
        });
    }
}

- (NSArray<NSDictionary<NSString *, NSString *> *> *)entries {
    @synchronized (_lock) { [self loadLocked]; return [_entries copy]; }
}

- (BOOL)learningEnabled {
    @synchronized (_lock) { [self loadLocked]; return _learning; }
}

- (void)setLearningEnabled:(BOOL)on {
    @synchronized (_lock) {
        [self loadLocked];
        _learning = on;
        if (!on) { _lastText = @""; _seq++; }
    }
    [[NSUserDefaults standardUserDefaults] setBool:on forKey:kLearningKey];
    [self notify];
}

- (BOOL)upsertID:(NSString * _Nullable)eid lang:(NSString *)rawLang term:(NSString *)rawTerm
        original:(NSString * _Nullable)rawOrig error:(NSString * _Nullable * _Nullable)err {
    NSString *lang = tf_norm_lang(rawLang);
    NSString *term = tf_clean_field(rawTerm);
    NSString *orig = tf_clean_field(rawOrig);
    if (term.length == 0) { if (err) *err = @"Enter a preferred term."; return NO; }
    if ([orig isEqualToString:term]) orig = @"";

    @synchronized (_lock) {
        [self loadLocked];
        NSMutableArray *list = [_entries mutableCopy];
        NSUInteger idx = NSNotFound;
        for (NSUInteger i = 0; i < list.count; i++) {
            NSDictionary *e = list[i];
            if (eid.length > 0 && [e[@"id"] isEqualToString:eid]) { idx = i; break; }
            if ([e[@"lang"] isEqualToString:lang] && orig.length > 0 &&
                [e[@"original"] caseInsensitiveCompare:orig] == NSOrderedSame) { idx = i; break; }
            if (eid.length == 0 && orig.length == 0 && [e[@"lang"] isEqualToString:lang] &&
                [e[@"original"] length] == 0 && [e[@"term"] caseInsensitiveCompare:term] == NSOrderedSame) {
                if (err) *err = @"Term already exists.";
                return NO;
            }
        }
        if (idx == NSNotFound && list.count >= kMaxEntries) {
            if (err) *err = @"Glossary limit reached (200).";
            return NO;
        }
        NSString *useID = (idx != NSNotFound) ? list[idx][@"id"] : (eid.length > 0 ? eid : [NSUUID UUID].UUIDString);
        NSDictionary *rec = @{ @"id": useID, @"lang": lang, @"term": term, @"original": orig };
        if (idx != NSNotFound) list[idx] = rec; else [list addObject:rec];
        _entries = [self sanitize:list];
        [[NSUserDefaults standardUserDefaults] setObject:_entries forKey:kEntriesKey];
    }
    [self notify];
    return YES;
}

- (void)removeID:(NSString *)eid {
    if (eid.length == 0) return;
    @synchronized (_lock) {
        [self loadLocked];
        NSMutableArray *list = [_entries mutableCopy];
        [list filterUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(NSDictionary *e, NSDictionary *b) {
            (void)b; return ![e[@"id"] isEqualToString:eid];
        }]];
        _entries = [list copy];
        [[NSUserDefaults standardUserDefaults] setObject:_entries forKey:kEntriesKey];
    }
    [self notify];
}

- (void)recordTranscript:(NSString *)text lang:(NSString *)lang {
    NSString *trimmed = text ? [text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] : @"";
    if (trimmed.length > kMaxTranscriptChars) trimmed = [trimmed substringToIndex:kMaxTranscriptChars];
    BOOL changed = NO;
    @synchronized (_lock) {
        [self loadLocked];
        if (!_learning) {
            if (_lastText.length > 0) { _lastText = @""; _seq++; changed = YES; }
        } else if (trimmed.length > 0) {
            _lastText = [trimmed copy];
            _lastLang = tf_norm_lang(lang);
            _seq++;
            changed = YES;
        }
    }
    if (changed) [self notify];
}

- (void)clearTranscript {
    @synchronized (_lock) { _lastText = @""; _seq++; }
    [self notify];
}

- (NSDictionary *)transcriptSnapshot {
    @synchronized (_lock) {
        [self loadLocked];
        return @{ @"text": _lastText ?: @"", @"lang": _lastLang ?: @"en",
                  @"seq": @(_seq), @"enabled": @(_learning) };
    }
}

@end

#pragma mark - Context, Apply & Diff

static BOOL tf_is_word(UTF32Char ch) {
    return ch == '_' || CFCharacterSetIsLongCharacterMember(CFCharacterSetGetPredefined(kCFCharacterSetAlphaNumeric), ch);
}

static UTF32Char tf_scalar_at(NSString *s, NSUInteger idx, BOOL before) {
    if (before) {
        if (idx == 0) return 0;
        unichar lo = [s characterAtIndex:idx - 1];
        if (CFStringIsSurrogateLowCharacter(lo) && idx >= 2 && CFStringIsSurrogateHighCharacter([s characterAtIndex:idx - 2]))
            return CFStringGetLongCharacterForSurrogatePair([s characterAtIndex:idx - 2], lo);
        return lo;
    }
    if (idx >= s.length) return 0;
    unichar hi = [s characterAtIndex:idx];
    if (CFStringIsSurrogateHighCharacter(hi) && idx + 1 < s.length && CFStringIsSurrogateLowCharacter([s characterAtIndex:idx + 1]))
        return CFStringGetLongCharacterForSurrogatePair(hi, [s characterAtIndex:idx + 1]);
    return hi;
}

NSString *tf_vocabulary_context(NSString *language) {
    NSString *q = tf_norm_lang(language);
    NSMutableArray *exact = [NSMutableArray array], *other = [NSMutableArray array];
    for (NSDictionary *e in [TFVocabStore shared].entries) {
        if ([e[@"lang"] isEqualToString:q]) [exact addObject:e[@"term"]];
        else if (tf_lang_matches(e[@"lang"], q)) [other addObject:e[@"term"]];
    }
    [exact addObjectsFromArray:other];
    NSMutableSet *seen = [NSMutableSet set];
    NSMutableString *out = [NSMutableString string];
    NSUInteger n = 0;
    for (NSString *t in exact) {
        if (n >= kMaxContextTerms) break;
        if ([seen containsObject:t.lowercaseString]) continue;
        NSUInteger add = (out.length > 0 ? 2 : 0) + t.length;
        if (out.length + add > kMaxContextChars) break;
        [seen addObject:t.lowercaseString];
        if (out.length > 0) [out appendString:@", "];
        [out appendString:t];
        n++;
    }
    return out;
}

NSString *tf_vocabulary_apply(NSString *text, NSString *language) {
    if (text.length == 0) return @"";
    NSString *q = tf_norm_lang(language);
    NSMutableArray<NSDictionary *> *rules = [NSMutableArray array];
    for (NSDictionary *e in [TFVocabStore shared].entries) {
        if ([e[@"original"] length] > 0 && tf_lang_matches(e[@"lang"], q)) [rules addObject:e];
    }
    if (rules.count == 0) return text;
    [rules sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        BOOL ae = [a[@"lang"] isEqualToString:q], be = [b[@"lang"] isEqualToString:q];
        if (ae != be) return ae ? NSOrderedAscending : NSOrderedDescending;
        NSUInteger al = [a[@"original"] length], bl = [b[@"original"] length];
        return al != bl ? (al > bl ? NSOrderedAscending : NSOrderedDescending) : [a[@"original"] compare:b[@"original"]];
    }];
    NSMutableString *res = nil;
    NSUInteger copyFrom = 0, i = 0, len = text.length;
    while (i < len) {
        BOOL hit = NO;
        for (NSDictionary *r in rules) {
            NSString *orig = r[@"original"];
            NSRange f = [text rangeOfString:orig options:(NSCaseInsensitiveSearch | NSAnchoredSearch)
                                      range:NSMakeRange(i, len - i)];
            if (f.location != i || f.length == 0) continue;
            if (tf_is_word(tf_scalar_at(orig, 0, NO)) && i > 0 && tf_is_word(tf_scalar_at(text, i, YES))) continue;
            NSUInteger end = NSMaxRange(f);
            if (tf_is_word(tf_scalar_at(orig, orig.length, YES)) && end < len && tf_is_word(tf_scalar_at(text, end, NO))) continue;
            if (!res) res = [NSMutableString stringWithCapacity:len + 16];
            if (i > copyFrom) [res appendString:[text substringWithRange:NSMakeRange(copyFrom, i - copyFrom)]];
            [res appendString:r[@"term"]];
            i = copyFrom = end;
            hit = YES;
            break;
        }
        if (!hit) i = NSMaxRange([text rangeOfComposedCharacterSequenceAtIndex:i]);
    }
    if (!res) return text;
    if (copyFrom < len) [res appendString:[text substringFromIndex:copyFrom]];
    return res;
}

void tf_vocabulary_record_transcript(NSString *text, NSString *language) {
    [[TFVocabStore shared] recordTranscript:text lang:language];
}

static NSArray<NSString *> *tf_tokens(NSString *s) {
    NSCharacterSet *trim = [NSCharacterSet characterSetWithCharactersInString:@".,!?;:\"'`()[]{}<>«»“”‘’—–…"];
    NSMutableArray *out = [NSMutableArray array];
    for (NSString *p in [s componentsSeparatedByCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]]) {
        NSString *t = [p stringByTrimmingCharactersInSet:trim];
        if (t.length > 0) [out addObject:t];
    }
    return out;
}

static NSArray<NSDictionary<NSString *, NSString *> *> *tf_diff_pairs(NSString *orig, NSString *corr, NSString *lang) {
    NSArray *aAll = tf_tokens(orig), *bAll = tf_tokens(corr);
    NSUInteger st = 0, ae = aAll.count, be = bAll.count;
    while (st < ae && st < be && [aAll[st] isEqualToString:bAll[st]]) st++;
    while (ae > st && be > st && [aAll[ae - 1] isEqualToString:bAll[be - 1]]) { ae--; be--; }
    if (ae == st && be == st) return @[];

    NSUInteger al = MIN(ae - st, kMaxDiffTokens), bl = MIN(be - st, kMaxDiffTokens), cols = bl + 1;
    NSArray *a = [aAll subarrayWithRange:NSMakeRange(st, al)];
    NSArray *b = [bAll subarrayWithRange:NSMakeRange(st, bl)];
    uint16_t *dp = calloc((al + 1) * cols, sizeof(uint16_t));
    if (!dp) return @[];
    for (NSUInteger i = al; i > 0; i--)
        for (NSUInteger j = bl; j > 0; j--)
            dp[(i - 1) * cols + j - 1] = [a[i - 1] isEqualToString:b[j - 1]]
                ? (uint16_t)(dp[i * cols + j] + 1)
                : MAX(dp[i * cols + j - 1], dp[(i - 1) * cols + j]);

    NSMutableArray *out = [NSMutableArray array], *oa = [NSMutableArray array], *ca = [NSMutableArray array];
    NSMutableSet *seen = [NSMutableSet set];
    NSString *nl = tf_norm_lang(lang);
    void (^flush)(void) = ^{
        if (oa.count && ca.count && oa.count <= kMaxSpanTokens && ca.count <= kMaxSpanTokens && out.count < kMaxSuggestions) {
            NSString *o = tf_clean_field([oa componentsJoinedByString:@" "]);
            NSString *c = tf_clean_field([ca componentsJoinedByString:@" "]);
            NSString *k = [NSString stringWithFormat:@"%@\n%@", o.lowercaseString, c];
            if (o.length && c.length && ![o isEqualToString:c] && ![seen containsObject:k]) {
                [seen addObject:k];
                [out addObject:@{ @"lang": nl, @"original": o, @"term": c }];
            }
        }
        [oa removeAllObjects]; [ca removeAllObjects];
    };
    NSUInteger i = 0, j = 0;
    while (i < al && j < bl) {
        if ([a[i] isEqualToString:b[j]]) { flush(); i++; j++; }
        else if (dp[i * cols + j + 1] >= dp[(i + 1) * cols + j]) [ca addObject:b[j++]];
        else [oa addObject:a[i++]];
    }
    while (i < al) [oa addObject:a[i++]];
    while (j < bl) [ca addObject:b[j++]];
    flush();
    free(dp);
    return out;
}

#pragma mark - Window & Settings View

@interface TFVocabWindowController : NSWindowController <NSTableViewDataSource, NSTableViewDelegate, NSTextViewDelegate>
@end

@implementation TFVocabWindowController {
    NSSegmentedControl *_tabs;
    NSTabView *_tabView;
    NSButton *_learnBox;
    NSTableView *_glossaryTable;
    NSPopUpButton *_langPopup;
    NSTextField *_termField, *_origField, *_status;
    NSButton *_saveBtn, *_forgetBtn;
    NSArray<NSDictionary<NSString *, NSString *> *> *_entries;
    NSString *_editingID;

    NSTextField *_origPreview, *_revStatus;
    NSTextView *_editor;
    NSTableView *_sugTable;
    NSButton *_approveBtn, *_clearTxBtn;
    NSArray<NSDictionary<NSString *, NSString *> *> *_sugs;
    NSString *_loadedOrig, *_loadedLang;
    uint64_t _loadedSeq;
    BOOL _dirty, _syncing;
}

static NSTableColumn *tf_col(NSString *ident, NSString *title, CGFloat w) {
    NSTableColumn *c = [[NSTableColumn alloc] initWithIdentifier:ident];
    c.title = title; c.width = w; return c;
}

static NSScrollView *tf_scroll_table(NSTableView *tv, CGFloat h) {
    NSScrollView *s = [[NSScrollView alloc] init];
    s.hasVerticalScroller = YES; s.borderType = NSBezelBorder; s.documentView = tv;
    [s.heightAnchor constraintGreaterThanOrEqualToConstant:h].active = YES;
    return s;
}

- (instancetype)init {
    NSWindow *w = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 620, 460)
        styleMask:(NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskResizable)
        backing:NSBackingStoreBuffered defer:NO];
    w.title = @"Personal Vocabulary";
    w.minSize = NSMakeSize(520, 380);
    w.releasedWhenClosed = NO;
    if (!(self = [super initWithWindow:w])) return nil;
    _entries = @[]; _sugs = @[]; _loadedOrig = @""; _loadedLang = @"en";

    NSStackView *root = [NSStackView stackViewWithViews:@[]];
    root.orientation = NSUserInterfaceLayoutOrientationVertical;
    root.alignment = NSLayoutAttributeLeading;
    root.spacing = 10;
    root.edgeInsets = NSEdgeInsetsMake(12, 14, 12, 14);
    root.translatesAutoresizingMaskIntoConstraints = NO;
    [w.contentView addSubview:root];
    [NSLayoutConstraint activateConstraints:@[
        [root.topAnchor constraintEqualToAnchor:w.contentView.topAnchor],
        [root.leadingAnchor constraintEqualToAnchor:w.contentView.leadingAnchor],
        [root.trailingAnchor constraintEqualToAnchor:w.contentView.trailingAnchor],
        [root.bottomAnchor constraintEqualToAnchor:w.contentView.bottomAnchor],
    ]];

    _tabs = [NSSegmentedControl segmentedControlWithLabels:@[ @"Glossary", @"Review Corrections" ]
        trackingMode:NSSegmentSwitchTrackingSelectOne target:self action:@selector(switchTab:)];
    _tabs.selectedSegment = 0;
    _learnBox = [NSButton checkboxWithTitle:@"Learn from manual edits (in memory)" target:self action:@selector(toggleLearn:)];
    NSStackView *top = [NSStackView stackViewWithViews:@[ _tabs, [[NSView alloc] init], _learnBox ]];
    top.distribution = NSStackViewDistributionFill;
    [root addArrangedSubview:top];
    [top.widthAnchor constraintEqualToAnchor:root.widthAnchor constant:-28].active = YES;

    _tabView = [[NSTabView alloc] init];
    _tabView.tabViewType = NSNoTabsNoBorder;
    NSTabViewItem *gItem = [[NSTabViewItem alloc] initWithIdentifier:@"g"];
    gItem.view = [self buildGlossary];
    NSTabViewItem *rItem = [[NSTabViewItem alloc] initWithIdentifier:@"r"];
    rItem.view = [self buildReview];
    [_tabView addTabViewItem:gItem]; [_tabView addTabViewItem:rItem];
    [root addArrangedSubview:_tabView];
    [_tabView.widthAnchor constraintEqualToAnchor:root.widthAnchor constant:-28].active = YES;

    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(onChanged:) name:kChangedNote object:nil];
    [self reloadAll:YES];
    [w center];
    return self;
}

- (void)dealloc { [[NSNotificationCenter defaultCenter] removeObserver:self]; }

- (NSView *)buildGlossary {
    _glossaryTable = [[NSTableView alloc] init];
    _glossaryTable.usesAlternatingRowBackgroundColors = YES;
    _glossaryTable.dataSource = self; _glossaryTable.delegate = self;
    [_glossaryTable addTableColumn:tf_col(@"lang", @"Lang", 56)];
    [_glossaryTable addTableColumn:tf_col(@"term", @"Preferred Term", 230)];
    [_glossaryTable addTableColumn:tf_col(@"original", @"Replaces", 230)];

    _langPopup = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
    for (NSDictionary *language in tf_model_languages()) {
        [_langPopup addItemWithTitle:language[@"name"]];
        _langPopup.lastItem.representedObject = language[@"code"];
    }
    [_langPopup addItemWithTitle:@"All"];
    _langPopup.lastItem.representedObject = kLangAll;
    [_langPopup selectItemAtIndex:[_langPopup indexOfItemWithRepresentedObject:@"en"]];
    _termField = [[NSTextField alloc] init]; _termField.placeholderString = @"Preferred term (e.g. TinyFlow)";
    _origField = [[NSTextField alloc] init]; _origField.placeholderString = @"Optional phrase to replace";
    NSStackView *fields = [NSStackView stackViewWithViews:@[ _langPopup, _termField, _origField ]];
    fields.distribution = NSStackViewDistributionFill; fields.spacing = 6;
    [_langPopup.widthAnchor constraintEqualToConstant:166].active = YES;
    [_origField.widthAnchor constraintEqualToAnchor:_termField.widthAnchor].active = YES;

    _saveBtn = [NSButton buttonWithTitle:@"Add" target:self action:@selector(saveEntry:)];
    _saveBtn.keyEquivalent = @"\r";
    _forgetBtn = [NSButton buttonWithTitle:@"Forget" target:self action:@selector(forgetEntry:)];
    _status = [NSTextField labelWithString:@""];
    _status.font = [NSFont systemFontOfSize:11]; _status.textColor = [NSColor secondaryLabelColor];
    NSStackView *btns = [NSStackView stackViewWithViews:@[ _saveBtn, _forgetBtn, _status ]];
    btns.spacing = 8;

    NSStackView *v = [NSStackView stackViewWithViews:@[ tf_scroll_table(_glossaryTable, 220), fields, btns ]];
    v.orientation = NSUserInterfaceLayoutOrientationVertical; v.alignment = NSLayoutAttributeLeading; v.spacing = 8;
    [v.arrangedSubviews[0].widthAnchor constraintEqualToAnchor:v.widthAnchor].active = YES;
    [fields.widthAnchor constraintEqualToAnchor:v.widthAnchor].active = YES;
    return v;
}

- (NSView *)buildReview {
    NSTextField *hint = [NSTextField wrappingLabelWithString:
        @"Edit the last in-memory transcript inside this window. Nothing is saved until you approve. No Accessibility reading or background key tracking."];
    hint.font = [NSFont systemFontOfSize:11]; hint.textColor = [NSColor secondaryLabelColor];
    _origPreview = [NSTextField wrappingLabelWithString:@""];
    _origPreview.font = [NSFont systemFontOfSize:11.5]; _origPreview.textColor = [NSColor secondaryLabelColor];
    _origPreview.selectable = YES;

    _editor = [[NSTextView alloc] initWithFrame:NSMakeRect(0, 0, 500, 90)];
    _editor.richText = NO; _editor.font = [NSFont systemFontOfSize:13];
    _editor.automaticQuoteSubstitutionEnabled = NO; _editor.automaticDashSubstitutionEnabled = NO;
    _editor.autoresizingMask = NSViewWidthSizable; _editor.delegate = self;
    NSScrollView *edScroll = [[NSScrollView alloc] init];
    edScroll.hasVerticalScroller = YES; edScroll.borderType = NSBezelBorder; edScroll.documentView = _editor;
    [edScroll.heightAnchor constraintGreaterThanOrEqualToConstant:90].active = YES;

    _sugTable = [[NSTableView alloc] init];
    _sugTable.usesAlternatingRowBackgroundColors = YES;
    _sugTable.dataSource = self; _sugTable.delegate = self;
    [_sugTable addTableColumn:tf_col(@"s_orig", @"Original", 240)];
    [_sugTable addTableColumn:tf_col(@"s_arrow", @"", 28)];
    [_sugTable addTableColumn:tf_col(@"s_corr", @"Corrected", 240)];

    _approveBtn = [NSButton buttonWithTitle:@"Approve All" target:self action:@selector(approveAll:)];
    _clearTxBtn = [NSButton buttonWithTitle:@"Clear Transcript" target:self action:@selector(clearTx:)];
    _revStatus = [NSTextField labelWithString:@""];
    _revStatus.font = [NSFont systemFontOfSize:11]; _revStatus.textColor = [NSColor secondaryLabelColor];
    NSStackView *btns = [NSStackView stackViewWithViews:@[ _approveBtn, _clearTxBtn, _revStatus ]];
    btns.spacing = 8;

    NSStackView *v = [NSStackView stackViewWithViews:@[ hint, _origPreview, edScroll, tf_scroll_table(_sugTable, 110), btns ]];
    v.orientation = NSUserInterfaceLayoutOrientationVertical; v.alignment = NSLayoutAttributeLeading; v.spacing = 8;
    for (NSView *sv in @[ hint, _origPreview, edScroll, v.arrangedSubviews[3] ]) {
        [sv.widthAnchor constraintEqualToAnchor:v.widthAnchor].active = YES;
    }
    return v;
}

- (void)onChanged:(NSNotification *)n { (void)n; [self reloadAll:NO]; }

- (void)reloadAll:(BOOL)force {
    _learnBox.state = [TFVocabStore shared].learningEnabled ? NSControlStateValueOn : NSControlStateValueOff;
    _entries = [TFVocabStore shared].entries;
    [_glossaryTable reloadData];
    _forgetBtn.enabled = (_glossaryTable.selectedRow >= 0 && (NSUInteger)_glossaryTable.selectedRow < _entries.count);

    NSDictionary *snap = [[TFVocabStore shared] transcriptSnapshot];
    BOOL on = [snap[@"enabled"] boolValue];
    NSString *tx = snap[@"text"];
    uint64_t seq = [snap[@"seq"] unsignedLongLongValue];
    _editor.editable = on && tx.length > 0;
    _clearTxBtn.enabled = on && tx.length > 0;
    if (!on || tx.length == 0) {
        _loadedOrig = @""; _loadedSeq = seq; _dirty = NO; _sugs = @[];
        _origPreview.stringValue = on ? @"No transcript yet. Dictate once with learning on." : @"Learning is off.";
        _syncing = YES; _editor.string = @""; _syncing = NO;
        [_sugTable reloadData];
    } else if (force || (seq != _loadedSeq && !_dirty)) {
        _loadedOrig = tx; _loadedLang = snap[@"lang"]; _loadedSeq = seq; _dirty = NO; _sugs = @[];
        _origPreview.stringValue = [NSString stringWithFormat:@"[%@] %@", _loadedLang, _loadedOrig];
        _syncing = YES; _editor.string = tx; _syncing = NO;
        [_sugTable reloadData];
    }
    _approveBtn.enabled = _sugs.count > 0;
}

- (void)switchTab:(id)s { (void)s; [_tabView selectTabViewItemAtIndex:_tabs.selectedSegment]; }
- (void)toggleLearn:(id)s { (void)s; [[TFVocabStore shared] setLearningEnabled:(_learnBox.state == NSControlStateValueOn)]; }

- (void)saveEntry:(id)s {
    (void)s;
    NSString *err = nil;
    NSString *lang = _langPopup.selectedItem.representedObject ?: @"en";
    if (![[TFVocabStore shared] upsertID:_editingID lang:lang term:_termField.stringValue original:_origField.stringValue error:&err]) {
        _status.stringValue = err ?: @"Could not save.";
        return;
    }
    _status.stringValue = _editingID ? @"Updated." : @"Added.";
    _editingID = nil; _termField.stringValue = @""; _origField.stringValue = @""; _saveBtn.title = @"Add";
    [_glossaryTable deselectAll:nil];
}

- (void)forgetEntry:(id)s {
    (void)s;
    NSInteger r = _glossaryTable.selectedRow;
    if (r < 0 || (NSUInteger)r >= _entries.count) return;
    [[TFVocabStore shared] removeID:_entries[(NSUInteger)r][@"id"]];
    _editingID = nil; _termField.stringValue = @""; _origField.stringValue = @""; _saveBtn.title = @"Add";
    _status.stringValue = @"Forgot term.";
}

- (void)approveAll:(id)s {
    (void)s;
    NSUInteger ok = 0; NSString *err = nil;
    for (NSDictionary *p in _sugs) {
        if ([[TFVocabStore shared] upsertID:nil lang:p[@"lang"] term:p[@"term"] original:p[@"original"] error:&err]) ok++;
    }
    _sugs = @[]; [_sugTable reloadData]; _approveBtn.enabled = NO;
    _revStatus.stringValue = err ?: [NSString stringWithFormat:@"Approved %lu rule(s).", (unsigned long)ok];
}

- (void)clearTx:(id)s { (void)s; [[TFVocabStore shared] clearTranscript]; _revStatus.stringValue = @"Cleared."; }

- (void)textDidChange:(NSNotification *)n {
    if (n.object != _editor || _syncing) return;
    _dirty = YES;
    _sugs = tf_diff_pairs(_loadedOrig, _editor.string ?: @"", _loadedLang);
    [_sugTable reloadData];
    _approveBtn.enabled = _sugs.count > 0;
}

- (NSInteger)numberOfRowsInTableView:(NSTableView *)tv {
    return tv == _glossaryTable ? (NSInteger)_entries.count : (NSInteger)_sugs.count;
}

- (NSView *)tableView:(NSTableView *)tv viewForTableColumn:(NSTableColumn *)col row:(NSInteger)row {
    NSString *ident = col.identifier;
    NSTextField *tf = [tv makeViewWithIdentifier:ident owner:self];
    if (!tf) {
        tf = [NSTextField labelWithString:@""];
        tf.identifier = ident; tf.font = [NSFont systemFontOfSize:12];
        tf.lineBreakMode = NSLineBreakByTruncatingTail;
    }
    if (tv == _glossaryTable) {
        NSDictionary *e = _entries[(NSUInteger)row];
        NSString *v = e[ident] ?: @"";
        tf.stringValue = ([ident isEqualToString:@"original"] && v.length == 0) ? @"—" : v;
    } else {
        NSDictionary *p = _sugs[(NSUInteger)row];
        tf.stringValue = [ident isEqualToString:@"s_orig"] ? p[@"original"]
                       : [ident isEqualToString:@"s_corr"] ? p[@"term"] : @"→";
    }
    return tf;
}

- (void)tableViewSelectionDidChange:(NSNotification *)n {
    if (n.object != _glossaryTable) return;
    NSInteger r = _glossaryTable.selectedRow;
    if (r >= 0 && (NSUInteger)r < _entries.count) {
        NSDictionary *e = _entries[(NSUInteger)r];
        _editingID = e[@"id"];
        NSString *code = e[@"lang"];
        NSInteger index = [_langPopup indexOfItemWithRepresentedObject:code];
        if (index < 0) {
            NSString *norm = tf_norm_lang(code);
            for (NSInteger i = 0; i < _langPopup.numberOfItems; i++) {
                NSString *itemCode = _langPopup.itemArray[(NSUInteger)i].representedObject;
                if ([itemCode isKindOfClass:[NSString class]] && [tf_norm_lang(itemCode) isEqualToString:norm]) {
                    index = i;
                    break;
                }
            }
        }
        if (index < 0) {
            [_langPopup addItemWithTitle:code];
            _langPopup.lastItem.representedObject = code;
            index = _langPopup.numberOfItems - 1;
        }
        [_langPopup selectItemAtIndex:index];
        _termField.stringValue = e[@"term"];
        _origField.stringValue = e[@"original"];
        _saveBtn.title = @"Update";
        _forgetBtn.enabled = YES;
    } else {
        _editingID = nil; _saveBtn.title = @"Add"; _forgetBtn.enabled = NO;
    }
}

@end

static TFVocabWindowController *gWin = nil;

void tf_show_vocabulary(void) {
    if (![NSThread isMainThread]) { dispatch_async(dispatch_get_main_queue(), ^{ tf_show_vocabulary(); }); return; }
    if (!gWin) gWin = [[TFVocabWindowController alloc] init];
    [gWin showWindow:nil]; [gWin.window makeKeyAndOrderFront:nil]; [NSApp activate];
}

@interface TFVocabSettingsView : NSStackView
@end

@implementation TFVocabSettingsView {
    NSButton *_learnBox;
    NSTextField *_summary;
}

- (instancetype)init {
    if (!(self = [super initWithFrame:NSMakeRect(0, 0, 420, 100)])) return nil;
    self.orientation = NSUserInterfaceLayoutOrientationVertical;
    self.alignment = NSLayoutAttributeLeading;
    self.spacing = 6;
    NSTextField *title = [NSTextField labelWithString:@"Personal Vocabulary"];
    title.font = [NSFont systemFontOfSize:13 weight:NSFontWeightSemibold];
    _learnBox = [NSButton checkboxWithTitle:@"Learn from manual edits (in memory only)" target:self action:@selector(toggleLearn:)];
    _summary = [NSTextField labelWithString:@""];
    _summary.font = [NSFont systemFontOfSize:11]; _summary.textColor = [NSColor secondaryLabelColor];
    NSButton *open = [NSButton buttonWithTitle:@"Open Personal Vocabulary…" target:self action:@selector(openWin:)];
    [self addArrangedSubview:title]; [self addArrangedSubview:_learnBox];
    [self addArrangedSubview:_summary]; [self addArrangedSubview:open];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(refresh) name:kChangedNote object:nil];
    [self refresh];
    return self;
}

- (void)dealloc { [[NSNotificationCenter defaultCenter] removeObserver:self]; }
- (void)toggleLearn:(id)s { (void)s; [[TFVocabStore shared] setLearningEnabled:(_learnBox.state == NSControlStateValueOn)]; }
- (void)openWin:(id)s { (void)s; tf_show_vocabulary(); }

- (void)refresh {
    NSArray *e = [TFVocabStore shared].entries;
    NSUInteger rep = 0;
    for (NSDictionary *d in e) if ([d[@"original"] length] > 0) rep++;
    _learnBox.state = [TFVocabStore shared].learningEnabled ? NSControlStateValueOn : NSControlStateValueOff;
    _summary.stringValue = [NSString stringWithFormat:@"%lu term(s) · %lu replacement rule(s) · stored on this Mac",
                            (unsigned long)e.count, (unsigned long)rep];
}

@end

NSView *tf_vocabulary_settings_view(void) { return [[TFVocabSettingsView alloc] init]; }
