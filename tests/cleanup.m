#import <AppKit/AppKit.h>
#import <Foundation/Foundation.h>

#include <stdio.h>
#include <stdlib.h>

#include "tinyflow-ui.h"

/*
 * Permission-free tests for native/cleanup.m + native/settings_prefs.m:
 * - Cleanup toggle OFF returns input verbatim; ON applies deterministic cleanup
 * - Standalone filler removal (en/ru/uk) with acronym and word preservation
 * - Immediate repeated word/phrase collapse with sentence-boundary safety
 * - Conservative number/percent formatting, negations, years, identifiers
 * - Spoken emails and links with stopword guards and plausible TLD checks
 * - Whitespace, punctuation, capitalization, Unicode/CJK/RTL safety
 */

static NSUInteger gInputPrefsChangedCalls = 0;
static NSUInteger gPrefsDidChangeCalls = 0;

void tf_input_preferences_changed(void) { gInputPrefsChangedCalls++; }
void tf_settings_preferences_did_change(void) { gPrefsDidChangeCalls++; }
NSString *tf_model_canonical_language(NSString *code) { return code ?: @"en"; }
void tf_history_apply_retention(void) {}
void tf_history_apply_keep_recordings(void) {}

@interface TestDefaults : NSObject
@property (nonatomic, strong) NSMutableDictionary<NSString *, id> *store;
+ (instancetype)standardUserDefaults;
- (void)reset;
- (nullable id)objectForKey:(NSString *)key;
- (nullable NSString *)stringForKey:(NSString *)key;
- (nullable NSDictionary *)dictionaryForKey:(NSString *)key;
- (BOOL)boolForKey:(NSString *)key;
- (NSInteger)integerForKey:(NSString *)key;
- (void)setObject:(nullable id)value forKey:(NSString *)key;
- (void)setBool:(BOOL)value forKey:(NSString *)key;
- (void)setInteger:(NSInteger)value forKey:(NSString *)key;
- (void)removeObjectForKey:(NSString *)key;
@end

static TestDefaults *gTestDefaults = nil;

@implementation TestDefaults
+ (instancetype)standardUserDefaults {
    if (gTestDefaults == nil) {
        gTestDefaults = [[TestDefaults alloc] init];
        gTestDefaults.store = [NSMutableDictionary dictionary];
    }
    return gTestDefaults;
}
- (void)reset { [self.store removeAllObjects]; }
- (nullable id)objectForKey:(NSString *)key { return self.store[key]; }
- (nullable NSString *)stringForKey:(NSString *)key {
    id v = self.store[key];
    return [v isKindOfClass:[NSString class]] ? (NSString *)v : nil;
}
- (nullable NSDictionary *)dictionaryForKey:(NSString *)key {
    id v = self.store[key];
    return [v isKindOfClass:[NSDictionary class]] ? (NSDictionary *)v : nil;
}
- (BOOL)boolForKey:(NSString *)key {
    id v = self.store[key];
    return [v respondsToSelector:@selector(boolValue)] ? [v boolValue] : NO;
}
- (NSInteger)integerForKey:(NSString *)key {
    id v = self.store[key];
    return [v respondsToSelector:@selector(integerValue)] ? [v integerValue] : 0;
}
- (void)setObject:(nullable id)value forKey:(NSString *)key {
    if (value == nil) [self.store removeObjectForKey:key];
    else self.store[key] = value;
}
- (void)setBool:(BOOL)value forKey:(NSString *)key { self.store[key] = @(value); }
- (void)setInteger:(NSInteger)value forKey:(NSString *)key { self.store[key] = @(value); }
- (void)removeObjectForKey:(NSString *)key { [self.store removeObjectForKey:key]; }
@end

#define NSUserDefaults TestDefaults
#import "../native/settings_prefs.m"
#undef NSUserDefaults
#import "../native/cleanup.m"

static void check(BOOL condition, const char *message) {
    if (!condition) {
        fprintf(stderr, "FAIL: %s\n", message);
        exit(EXIT_FAILURE);
    }
}

static void reset_env(void) {
    [[TestDefaults standardUserDefaults] reset];
    gInputPrefsChangedCalls = 0;
    gPrefsDidChangeCalls = 0;
}

static void check_eq(NSString *input, NSString *language, NSString *expected, const char *message) {
    NSString *actual = tf_cleanup_apply(input, language);
    if (![actual isEqualToString:expected]) {
        fprintf(stderr, "FAIL: %s\n  input:    [%s]\n  expected: [%s]\n  actual:   [%s]\n",
                message, input.UTF8String, expected.UTF8String, actual.UTF8String);
        exit(EXIT_FAILURE);
    }
    NSString *again = tf_cleanup_apply(actual, language);
    if (![again isEqualToString:actual]) {
        fprintf(stderr, "FAIL: cleanup not idempotent for %s\n  first:  [%s]\n  second: [%s]\n",
                message, actual.UTF8String, again.UTF8String);
        exit(EXIT_FAILURE);
    }
}

static void test_toggle_and_determinism(void) {
    reset_env();
    check(tf_setting_cleanup_enabled() == YES, "Cleanup must default ON.");

    NSString *raw = @"  um   1000   example dot com  ";
    check_eq(raw, @"en", @"1,000 example.com", "Cleanup ON must normalize, format, and remove fillers.");
    check_eq(raw, @"en", @"1,000 example.com", "Cleanup must be deterministic.");
    NSString *first = tf_cleanup_apply(raw, @"en");
    NSString *second = tf_cleanup_apply(raw, @"en");
    check([first isEqualToString:second], "Repeated cleanup calls must match.");

    tf_set_pref_cleanup_enabled(NO);
    check(tf_setting_cleanup_enabled() == NO, "Cleanup setter must persist OFF.");
    NSString *verbatim = tf_cleanup_apply(raw, @"en");
    check([verbatim isEqualToString:raw],
          "Cleanup OFF must return the transcript verbatim including whitespace and fillers.");

    tf_set_pref_cleanup_enabled(YES);
    check_eq(@"um hello", @"en", @"Hello", "Cleanup ON again must apply immediately.");
}

static void test_fillers(void) {
    reset_env();
    check_eq(@"Um, hello world.", @"en", @"Hello world.", "Leading filler and comma removed.");
    check_eq(@"I uh think um this is er good.", @"en", @"I think this is good.", "Standalone en fillers removed.");
    check_eq(@"uhh wait", @"en", @"Wait", "uhh filler removed.");
    check_eq(@"ahh that is fine", @"en", @"That is fine", "ahh filler removed.");
    check_eq(@"erm okay", @"en", @"Okay", "erm filler removed.");
    check_eq(@"Well, um, I think so.", @"en", @"Well, I think so.", "Mid-sentence filler removed.");
    check_eq(@"Umbrella error ahem", @"en", @"Umbrella error ahem", "Words containing filler substrings are preserved.");
    check_eq(@"the ER is busy", @"en", @"The ER is busy", "All-caps acronym ER is preserved.");
    check_eq(@"I said um.", @"en", @"I said.", "Sentence terminator from removed filler is preserved.");
    check_eq(@"um , hello", @"en", @"Hello", "Orphan punctuation after removed leading filler is dropped.");

    check_eq(@"эм привет", @"ru", @"Привет", "Russian filler removed and sentence capitalized.");
    check_eq(@"ну, эм привет", @"ru", @"Ну, привет", "Russian filler removed without touching meaningful ну.");
    check_eq(@"ем привіт", @"uk", @"Привіт", "Ukrainian filler removed and sentence capitalized.");
    check_eq(@"ее, добре", @"uk", @"Добре", "Ukrainian filler removed.");
}

static void test_repeats(void) {
    reset_env();
    check_eq(@"I think think this works", @"en", @"I think this works", "Repeated word collapsed.");
    check_eq(@"Thank you thank you very much", @"en", @"Thank you very much", "Repeated two-word phrase collapsed.");
    check_eq(@"this is is a test", @"en", @"This is a test", "Repeated copula collapsed and sentence capitalized.");
    check_eq(@"We we should go", @"en", @"We should go", "Repeated pronoun collapsed.");
    check_eq(@"very very good", @"en", @"Very good", "Repeated intensifier collapsed.");
    check_eq(@"Hello hello world", @"en", @"Hello world", "Repeated word collapsed case-insensitively.");
    check_eq(@"No, no, do not do that.", @"en", @"No, do not do that.", "Repeated negation preserves meaning and punctuation.");
    check_eq(@"not not allowed", @"en", @"Not allowed", "Repeated negation collapsed but negation kept.");
    check_eq(@"the cat cat sat", @"en", @"The cat sat", "Repeated noun collapsed.");
    check_eq(@"I said that that was fine", @"en", @"I said that was fine", "Repeated that collapsed.");
    check_eq(@"Thank you. Thank you.", @"en", @"Thank you. Thank you.", "Repeats across sentence punctuation are not collapsed.");
    check_eq(@"Thank you thank you.", @"en", @"Thank you.", "Trailing sentence punctuation preserved when collapsing phrase.");
}

static void test_repeat_rescan_regressions(void) {
    reset_env();
    check_eq(@"a a a", @"en", @"A", "Chain of repeated words collapses across rescans.");
    check_eq(@"go now go now go now", @"en", @"Go now", "Repeated phrase created after splice is rescanned.");
    check_eq(@"café café naïve naïve", @"en", @"Café naïve", "Unicode repeated words collapse with normalized cores.");
    check_eq(@"word… word…", @"en", @"Word…", "Unicode ellipsis does not block word repeat collapse.");
    check_eq(@"“hi” “hi”", @"en", @"“Hi”", "Curly-quoted repeat collapses with punctuation preserved.");
    check_eq(@"x x a b c d e a b c d e", @"en", @"X a b c d e", "Longest phrase wins before earlier single-word repeat.");

    NSMutableArray<NSString *> *many = [NSMutableArray array];
    for (NSUInteger i = 0; i < 80; i++) {
        NSString *word = [NSString stringWithFormat:@"w%lu", (unsigned long)i];
        [many addObject:word];
        [many addObject:word];
    }
    NSArray<NSString *> *collapsed = tf_cleanup_collapse_repeats(many);
    check(collapsed.count == 96, "64-pass removal guard caps removals to one per pass.");
    check([collapsed[63] isEqualToString:@"w63"], "First 64 duplicate pairs collapse.");
    check([collapsed[64] isEqualToString:@"w64"] && [collapsed[65] isEqualToString:@"w64"],
          "Duplicate pair beyond the 64-pass guard remains intact.");
    check([collapsed.lastObject isEqualToString:@"w79"], "Tail token is preserved after guarded rescans.");
}

static void test_numbers(void) {
    reset_env();
    check_eq(@"There are 1000 people", @"en", @"There are 1,000 people", "4-digit number gets thousands separator.");
    check_eq(@"The budget is 25000 dollars.", @"en", @"The budget is 25,000 dollars.", "5-digit number gets separator.");
    check_eq(@"There are 10000 items", @"en", @"There are 10,000 items", "5-digit number gets separator.");
    check_eq(@"It happened in 2024.", @"en", @"It happened in 2024.", "4-digit years are not comma-formatted.");
    check_eq(@"The code is 007", @"en", @"The code is 007", "Leading-zero identifiers are preserved.");
    check_eq(@"Version 1.2.3 is out", @"en", @"Version 1.2.3 is out", "Version numbers are preserved.");
    check_eq(@"Pi is 3.14159", @"en", @"Pi is 3.14159", "Decimals are preserved.");
    check_eq(@"1234.5 meters", @"en", @"1,234.5 meters", "Decimal integer part gets thousands separator.");
    check_eq(@"Call 555-1234", @"en", @"Call 555-1234", "Phone-like numbers are preserved.");
    check_eq(@"It is 12:30 now", @"en", @"It is 12:30 now", "Clock times are preserved.");
    check_eq(@"not 1000", @"en", @"Not 1,000", "Negation preserved with number formatting.");
    check_eq(@"fifty percent of them", @"en", @"50% of them", "Spoken percent phrase converts.");
    check_eq(@"50 percent done", @"en", @"50% done", "Typed percent phrase converts.");
    check_eq(@"five per cent", @"en", @"5%", "per cent variant converts.");
    check_eq(@"1000 percent", @"en", @"1,000%", "Percent formatting also applies thousands separators.");
    check_eq(@"twenty five apples", @"en", @"25 apples", "Spoken number phrase converts.");
    check_eq(@"one hundred and twenty three", @"en", @"123", "Compound spoken number converts.");
    check_eq(@"one thousand", @"en", @"1,000", "Spoken thousand converts and formats.");
    check_eq(@"one million", @"en", @"1,000,000", "Spoken million converts and formats.");
    check_eq(@"two thousand twenty four", @"en", @"2024", "Spoken year converts without comma.");
    check_eq(@"twenty-five", @"en", @"25", "Hyphenated spoken number converts.");
    check_eq(@"three point one four", @"en", @"3.14", "Spoken decimal converts.");
    check_eq(@"zero point five", @"en", @"0.5", "Spoken leading-zero decimal converts.");
    check_eq(@"One of them is here", @"en", @"One of them is here", "Single one is not converted in prose.");
    check_eq(@"I have two cats", @"en", @"I have two cats", "Single two is not converted in prose.");
    check_eq(@"count one two three", @"en", @"Count one two three", "Invalid number sequences are preserved.");
    check_eq(@"not one hundred", @"en", @"Not 100", "Negation preserved with spoken number.");
    check_eq(@"no twenty five", @"en", @"No 25", "No negation preserved with spoken number.");
    check_eq(@"a hundred dollars", @"en", @"100 dollars", "Article a hundred converts.");
}

static void test_emails_and_links(void) {
    reset_env();
    check_eq(@"john dot doe at example dot com", @"en", @"john.doe@example.com", "Spoken email with local dot.");
    check_eq(@"john dot q dot public at example dot com", @"en", @"john.q.public@example.com", "Multiple local dots in email.");
    check_eq(@"john at example dot com", @"en", @"john@example.com", "Spoken email without local dot.");
    check_eq(@"john dot doe at example dot co dot uk", @"en", @"john.doe@example.co.uk", "Multi-label email domain.");
    check_eq(@"Email me at jane at example dot org.", @"en", @"Email me at jane@example.org.", "Email inside prose keeps surrounding words.");
    check_eq(@"john dot doe at example dot com and jane dot roe at example dot org", @"en",
             @"john.doe@example.com and jane.roe@example.org", "Multiple spoken emails convert.");
    check_eq(@"look at example dot com", @"en", @"Look at example.com", "Prose with at does not become an email.");
    check_eq(@"meet me at example dot com", @"en", @"Meet me at example.com", "me at does not become an email.");
    check_eq(@"the dot com boom", @"en", @"The dot com boom", "Stopword domain labels prevent dot com prose mangling.");
    check_eq(@"john dot doe at example dot zzz", @"en", @"John dot doe at example dot zzz", "Unknown TLD prevents email conversion.");
    check_eq(@"john.doe@example.com", @"en", @"john.doe@example.com", "Typed email preserved.");
    check_eq(@"example dot com", @"en", @"example.com", "Bare spoken domain converts.");
    check_eq(@"Go to example dot com.", @"en", @"Go to example.com.", "Link preserves trailing period.");
    check_eq(@"www dot example dot com slash path", @"en", @"www.example.com/path", "Spoken www link with path converts.");
    check_eq(@"https colon slash slash example dot com", @"en", @"https://example.com", "Spoken https link converts.");
    check_eq(@"http colon slash slash www dot example dot org slash docs slash index dot html", @"en",
             @"http://www.example.org/docs/index.html", "Spoken URL with protocol, path, and dotted file converts.");
    check_eq(@"example dot com slash about slash contact", @"en", @"example.com/about/contact", "Spoken multi-segment path converts.");
    check_eq(@"example dot co dot uk", @"en", @"example.co.uk", "Spoken multi-label domain converts.");
    check_eq(@"Use example dot com slash pricing today.", @"en", @"Use example.com/pricing today.", "Path stops before following prose.");
    check_eq(@"Visit example dot com, then call.", @"en", @"Visit example.com, then call.", "Link preserves trailing comma.");
    check_eq(@"example dot com slash 1000", @"en", @"example.com/1000", "Numbers in URL paths are not comma-formatted.");
    check_eq(@"www dot example dot com slash 12345", @"en", @"www.example.com/12345", "URL path digits remain untouched.");
    check_eq(@"The dot com bubble", @"en", @"The dot com bubble", "Prose dot com is not converted.");
    check_eq(@"a dot b", @"en", @"A dot b", "Short stopword labels are not converted.");
    check_eq(@"example dot zzz", @"en", @"Example dot zzz", "Unknown TLD prevents link conversion.");
    check_eq(@"visit example dot it", @"en", @"Visit example.it", "Country TLD matching a stopword still converts.");
    check_eq(@"visit example dot no", @"en", @"Visit example.no", "Another stopword-like country TLD converts.");
    check_eq(@"it dot com", @"en", @"It dot com", "Stopword non-final domain label is still rejected.");
    check_eq(@"https://example.com/path", @"en", @"https://example.com/path", "Typed URL preserved.");
    check_eq(@"example.com", @"en", @"example.com", "Typed domain preserved.");
    check_eq(@"e.g. example dot com", @"en", @"e.g. example.com", "Abbreviation does not trigger sentence capitalization.");
    check_eq(@"Visit example dot com. it works", @"en", @"Visit example.com. It works", "Sentence after link is capitalized.");
}

static void test_unicode_and_whitespace(void) {
    reset_env();
    check_eq(@"你好，世界", @"en", @"你好，世界", "CJK text without spaces is preserved.");
    check_eq(@"um 你好", @"en", @"你好", "Filler removal preserves CJK text.");
    check_eq(@"これは テスト です", @"en", @"これは テスト です", "Japanese text is preserved.");
    check_eq(@"مرحبا بالعالم", @"en", @"مرحبا بالعالم", "Arabic RTL text is preserved.");
    check_eq(@"مرحبا مرحبا", @"en", @"مرحبا", "Repeated Arabic word collapses safely.");
    check_eq(@"שלום עולם", @"en", @"שלום עולם", "Hebrew RTL text is preserved.");
    check_eq(@"hello 😀 um world", @"en", @"Hello 😀 world", "Emoji preserved while filler is removed.");
    check_eq(@"café um naïve", @"en", @"Café naïve", "Unicode accents preserved and sentence capitalized.");
    check_eq(@"Café um naïve", @"en", @"Café naïve", "Precomposed Unicode text preserved.");
    check_eq(@"  hello   world  ", @"en", @"Hello world", "Whitespace collapsed and trimmed.");
    check_eq(@"hello , world !", @"en", @"Hello, world!", "Spaces before punctuation normalized.");
    check_eq(@"( hello )", @"en", @"(Hello)", "Spaces around parentheses normalized and sentence capitalized.");
    check_eq(@"hello , um , world", @"en", @"Hello, world", "Filler between commas cleans up punctuation.");
    check_eq(@"Hello . world", @"en", @"Hello. World", "Sentence capitalization after detached period.");
}

int main(void) {
    @autoreleasepool {
        test_toggle_and_determinism();
        test_fillers();
        test_repeats();
        test_repeat_rescan_regressions();
        test_numbers();
        test_emails_and_links();
        test_unicode_and_whitespace();
        puts("Cleanup pipeline filler, repeat, number, email, link, Unicode, and toggle tests passed.");
    }
    return EXIT_SUCCESS;
}
