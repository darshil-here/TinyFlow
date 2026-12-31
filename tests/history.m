#import <AppKit/AppKit.h>
#import <Foundation/Foundation.h>

#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "tinyflow-ui.h"
#include "tinyflow-history.h"

/*
 * Permission-free tests for native/history.m:
 * - JSON store persistence, schema, bounded entries, notifications
 * - Retention (Off/1/7/30/90/Forever) pruning on launch/save/preference change
 * - Keep recordings storage/deletion and Clear History cleanup
 * - Case- and diacritic-insensitive search over text and app name
 * - Transcribe Again with mocked ASR, cleanup hook, progress, and errors
 */

static NSUInteger gInputPrefsChangedCalls = 0;
static NSUInteger gPrefsDidChangeCalls = 0;

void tf_input_preferences_changed(void) { gInputPrefsChangedCalls++; }
void tf_settings_preferences_did_change(void) { gPrefsDidChangeCalls++; }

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

static BOOL gTestModelAvailable = YES;
static NSString *gTestModelPath = nil;

NSString *tf_model_canonical_language(NSString *code) {
    return code.length > 0 ? code : @"en";
}
NSURL *tf_model_url_for_language(NSString *code) {
    (void)code;
    if (!gTestModelAvailable || gTestModelPath.length == 0) return nil;
    return [NSURL fileURLWithPath:gTestModelPath];
}

/* Mocked ASR + cleanup hook. */
static NSString *gTestAsrTranscript = nil;
static int32_t gTestAsrReturnOverride = 0;
static NSUInteger gTestAsrCalls = 0;
static NSString *gTestAsrLastModel = nil;
static NSString *gTestAsrLastLanguage = nil;
static BOOL gTestAsrLastContextWasNull = NO;
static size_t gTestAsrLastSampleCount = 0;
static NSData *gTestAsrLastSamples = nil;
static BOOL gTestCleanupActive = NO;
static NSUInteger gTestCleanupCalls = 0;

int32_t tf_asr_transcribe_pcm(const char *model_path,
                              const char *language,
                              const char *context,
                              const float *samples,
                              size_t sample_count,
                              uint8_t *out,
                              size_t capacity) {
    gTestAsrCalls++;
    gTestAsrLastModel = model_path != NULL ? [NSString stringWithUTF8String:model_path] : nil;
    gTestAsrLastLanguage = language != NULL ? [NSString stringWithUTF8String:language] : nil;
    gTestAsrLastContextWasNull = (context == NULL);
    gTestAsrLastSampleCount = sample_count;
    gTestAsrLastSamples = samples != NULL && sample_count > 0
        ? [NSData dataWithBytes:samples length:sample_count * sizeof(float)] : nil;
    if (out != NULL && capacity > 0) out[0] = '\0';
    if (gTestAsrReturnOverride != 0) return gTestAsrReturnOverride;
    if (gTestAsrTranscript.length == 0) return 0;
    NSData *data = [gTestAsrTranscript dataUsingEncoding:NSUTF8StringEncoding];
    if (data.length >= capacity) return -8;
    memcpy(out, data.bytes, data.length);
    if (data.length < capacity) out[data.length] = '\0';
    return (int32_t)data.length;
}

NSString *tf_cleanup_apply(NSString *text, NSString *language) {
    (void)language;
    gTestCleanupCalls++;
    if (!gTestCleanupActive) return text;
    return [text stringByAppendingString:@" [clean]"];
}

#define NSUserDefaults TestDefaults
#import "../native/settings_prefs.m"
#undef NSUserDefaults

static void check(BOOL condition, const char *message) {
    if (!condition) {
        fprintf(stderr, "FAIL: %s\n", message);
        exit(EXIT_FAILURE);
    }
}

static NSString *gTempRoot = nil;
static NSURL *gStoreURL = nil;
static NSUInteger gHistoryNotifications = 0;

static void reset_env(void) {
    [[TestDefaults standardUserDefaults] reset];
    gInputPrefsChangedCalls = 0;
    gPrefsDidChangeCalls = 0;
    gTestModelAvailable = YES;
    gTestAsrTranscript = nil;
    gTestAsrReturnOverride = 0;
    gTestAsrCalls = 0;
    gTestAsrLastModel = nil;
    gTestAsrLastLanguage = nil;
    gTestAsrLastContextWasNull = NO;
    gTestAsrLastSampleCount = 0;
    gTestAsrLastSamples = nil;
    gTestCleanupActive = NO;
    gTestCleanupCalls = 0;
    gHistoryNotifications = 0;

    static NSUInteger counter = 0;
    counter++;
    NSString *dir = [gTempRoot stringByAppendingPathComponent:
                     [NSString stringWithFormat:@"store-%lu", (unsigned long)counter]];
    [[NSFileManager defaultManager] removeItemAtPath:dir error:nil];
    gStoreURL = [NSURL fileURLWithPath:dir isDirectory:YES];
    tf_history_set_storage_directory(gStoreURL);
}

static NSData *make_pcm(float a, float b, float c) {
    float samples[3] = { a, b, c };
    return [NSData dataWithBytes:samples length:sizeof(samples)];
}

static NSURL *write_fixture(NSArray<NSDictionary<NSString *, id> *> *entries,
                            NSDictionary<NSString *, NSData *> *recordings) {
    reset_env();
    NSFileManager *fm = [NSFileManager defaultManager];
    NSError *error = nil;
    [fm createDirectoryAtURL:gStoreURL withIntermediateDirectories:YES attributes:nil error:&error];
    NSDictionary *root = @{ @"schemaVersion": @1, @"entries": entries };
    NSData *json = [NSJSONSerialization dataWithJSONObject:root options:0 error:&error];
    check(json != nil, "Fixture history JSON must serialize.");
    check([json writeToURL:[gStoreURL URLByAppendingPathComponent:@"history.json"] atomically:YES],
          "Fixture history.json must be written.");
    if (recordings.count > 0) {
        NSURL *recDir = tf_history_recordings_directory();
        [fm createDirectoryAtURL:recDir withIntermediateDirectories:YES attributes:nil error:&error];
        for (NSString *name in recordings) {
            check([recordings[name] writeToURL:[recDir URLByAppendingPathComponent:name] atomically:YES],
                  "Fixture recording must be written.");
        }
    }
    // Reset the in-memory cache to load the fixture from disk.
    tf_history_set_storage_directory(gStoreURL);
    return gStoreURL;
}

static NSDictionary<NSString *, id> *fixture_entry(NSString *entryId,
                                                   NSTimeInterval ageSeconds,
                                                   NSString *text,
                                                   NSString *recordingFilename) {
    NSMutableDictionary<NSString *, id> *entry = [NSMutableDictionary dictionary];
    entry[@"id"] = entryId;
    entry[@"createdAt"] = @([[NSDate date] timeIntervalSince1970] - ageSeconds);
    entry[@"text"] = text;
    entry[@"language"] = @"en";
    entry[@"durationMs"] = @1200;
    entry[@"appName"] = @"Notes";
    if (recordingFilename.length > 0) entry[@"recordingFilename"] = recordingFilename;
    return entry;
}

static void test_save_load_schema_and_search(void) {
    reset_env();
    check(tf_setting_history_retention_days() == 7, "Retention must default to 7 days.");
    check(tf_history_entries().count == 0, "Fresh history must be empty.");

    NSData *pcm = make_pcm(0.1f, 0.2f, 0.3f);
    TFHistoryEntry *first = tf_history_save_dictation(@"Hello world", @"en", @"TextEdit",
                                                       @"com.apple.TextEdit", 1234, pcm);
    check(first != nil, "Saving a delivered dictation must return an entry.");
    check(gHistoryNotifications == 1, "Saving must post a history change notification.");
    check(first.entryId.length > 0 && first.text.length > 0, "Entry must have id and text.");
    check([first.language isEqualToString:@"en"] &&
          [first.appName isEqualToString:@"TextEdit"] &&
          [first.bundleIdentifier isEqualToString:@"com.apple.TextEdit"] &&
          first.durationMs == 1234,
          "Entry must store language, app metadata, and duration.");
    check(!first.hasRecording && first.recordingFilename == nil,
          "Keep recordings OFF must not store a recording.");

    NSURL *jsonURL = [tf_history_storage_directory() URLByAppendingPathComponent:@"history.json"];
    NSData *jsonData = [NSData dataWithContentsOfURL:jsonURL];
    check(jsonData.length > 0, "history.json must exist after saving.");
    NSDictionary *root = [NSJSONSerialization JSONObjectWithData:jsonData options:0 error:nil];
    check([root[@"schemaVersion"] integerValue] == 1, "history.json must store schema version 1.");
    check([root[@"entries"] count] == 1, "history.json must contain the saved entry.");

    TFHistoryEntry *second = tf_history_save_dictation(@"Café résumé", @"fr", @"Notes",
                                                        nil, 500, nil);
    check(second != nil, "Second save must succeed.");
    check(tf_history_entries().count == 2, "Store must contain two entries.");
    check([tf_history_entries().firstObject.entryId isEqualToString:second.entryId],
          "Entries must be ordered newest first.");

    NSArray<TFHistoryEntry *> *results = tf_history_search(@"cafe");
    check(results.count == 1 && [results.firstObject.entryId isEqualToString:second.entryId],
          "Search must be case- and diacritic-insensitive on transcript text.");
    results = tf_history_search(@"RESUME");
    check(results.count == 1 && [results.firstObject.entryId isEqualToString:second.entryId],
          "Search must ignore case for diacritic text.");
    results = tf_history_search(@"notes");
    check(results.count == 1 && [results.firstObject.entryId isEqualToString:second.entryId],
          "Search must match app names case-insensitively.");
    results = tf_history_search(@"textedit");
    check(results.count == 1 && [results.firstObject.entryId isEqualToString:first.entryId],
          "Search must match app names for entries without bundle id.");
    results = tf_history_search(@"hello textedit");
    check(results.count == 1 && [results.firstObject.entryId isEqualToString:first.entryId],
          "Multi-term search must require all terms.");
    check(tf_history_search(@"zzzz-no-match").count == 0, "Search must return empty for no matches.");
    check(tf_history_search(@"").count == 2 && tf_history_search(@"   ").count == 2,
          "Empty search must return all entries.");

    NSDate *now = [NSDate date];
    check([tf_history_relative_time(now, now) isEqualToString:@"Just now"], "Recent time must be Just now.");
    check([tf_history_relative_time([now dateByAddingTimeInterval:-120], now) isEqualToString:@"2 min ago"],
          "Minutes must render relatively.");
    check([tf_history_relative_time([now dateByAddingTimeInterval:-7200], now) isEqualToString:@"2 hr ago"],
          "Hours must render relatively.");
    check([tf_history_relative_time([now dateByAddingTimeInterval:-90000], now) isEqualToString:@"Yesterday"],
          "Previous day must render Yesterday.");
    check([tf_history_relative_time([now dateByAddingTimeInterval:-3 * 86400], now) isEqualToString:@"3 days ago"],
          "Days must render relatively.");
}

static NSArray<NSString *> *history_ids(NSArray<TFHistoryEntry *> *entries) {
    NSMutableArray<NSString *> *ids = [NSMutableArray arrayWithCapacity:entries.count];
    for (TFHistoryEntry *entry in entries) {
        [ids addObject:entry.entryId];
    }
    return ids;
}

static NSArray<NSString *> *reference_search_ids(NSString *query) {
    NSArray<TFHistoryEntry *> *entries = tf_history_entries();
    NSString *trimmed = [(query ?: @"") stringByTrimmingCharactersInSet:
                         [NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (trimmed.length == 0) return history_ids(entries);
    NSArray<NSString *> *rawTerms = [trimmed componentsSeparatedByCharactersInSet:
                                     [NSCharacterSet whitespaceCharacterSet]];
    NSMutableArray<NSString *> *terms = [NSMutableArray array];
    for (NSString *term in rawTerms) {
        if (term.length > 0) [terms addObject:term];
    }
    NSStringCompareOptions options = NSCaseInsensitiveSearch | NSDiacriticInsensitiveSearch | NSWidthInsensitiveSearch;
    NSMutableArray<NSString *> *ids = [NSMutableArray array];
    for (TFHistoryEntry *entry in entries) {
        NSString *haystack = [NSString stringWithFormat:@"%@ %@ %@",
                              entry.text ?: @"",
                              entry.appName ?: @"",
                              entry.bundleIdentifier ?: @""];
        BOOL matches = YES;
        for (NSString *term in terms) {
            if (term.length == 0) continue;
            if ([haystack rangeOfString:term options:options].location == NSNotFound) {
                matches = NO;
                break;
            }
        }
        if (matches) [ids addObject:entry.entryId];
    }
    return ids;
}

static void check_search_matches_reference(NSArray<NSString *> *queries, const char *context) {
    for (NSString *query in queries) {
        NSArray<NSString *> *actual = history_ids(tf_history_search(query));
        NSArray<NSString *> *expected = reference_search_ids(query);
        if (![actual isEqualToArray:expected]) {
            fprintf(stderr, "FAIL: %s search mismatch for query '%s' (actual=%lu expected=%lu)\n",
                    context, query.UTF8String,
                    (unsigned long)actual.count, (unsigned long)expected.count);
            exit(EXIT_FAILURE);
        }
    }
}

static NSDictionary<NSString *, id> *custom_fixture_entry(NSString *entryId,
                                                          NSString *text,
                                                          NSString *appName,
                                                          NSString *bundleIdentifier) {
    NSMutableDictionary<NSString *, id> *entry = [NSMutableDictionary dictionary];
    entry[@"id"] = entryId;
    entry[@"createdAt"] = @([[NSDate date] timeIntervalSince1970]);
    entry[@"text"] = text;
    entry[@"language"] = @"en";
    entry[@"durationMs"] = @1200;
    if (appName != nil) entry[@"appName"] = appName;
    if (bundleIdentifier != nil) entry[@"bundleIdentifier"] = bundleIdentifier;
    return entry;
}

static void test_search_fast_path_matches_foundation(void) {
    write_fixture(@[
        custom_fixture_entry(@"ascii-1", @"Alpha Bravo needle-000001", @"NotesApp", @"com.example.notes"),
        custom_fixture_entry(@"ascii-2", @"Plain lower-case TEXT with MixedCase and 12345", nil, nil),
        custom_fixture_entry(@"unicode-1", @"Café résumé naïve ＡＢＣ 世界", @"Réunion", @"com.example.unicode"),
        custom_fixture_entry(@"fullwidth-1", @"ＡＢＣ１２３", @"Ａｐｐ", @"com.example.fullwidth"),
        custom_fixture_entry(@"nul-1", @"abc\0def", @"NullApp", @"com.example.nul"),
    ], nil);
    check_search_matches_reference(@[
        @"alpha",
        @"ALPHA bravo",
        @"needle-000001",
        @"notesapp",
        @"com.example.notes",
        @"zzzz-no-match",
        @"",
        @"   ",
        @"MixedCase 12345",
        @"needle-000001 notesapp",
        @"alpha   bravo",
        @"cafe",
        @"résumé",
        @"resume",
        @"naive",
        @"abc",
        @"世界",
        @"ＡＢＣ",
        @"app",
        @"zzzz 世界",
        @"def",
        @"abc def",
    ], "mixed fixture");

    // Purely ASCII fixture exercises the cached fast path, including first and
    // subsequent different queries and large uncached entries.
    NSMutableString *big = [NSMutableString stringWithCapacity:70000];
    for (NSUInteger i = 0; i < 2700; i++) [big appendString:@"lorem ipsum dolor sit amet "];
    [big appendString:@"HugeNeedle"];
    write_fixture(@[
        custom_fixture_entry(@"cache-1", @"OriginalToken", @"OldAppName", @"com.old.bundle"),
        custom_fixture_entry(@"cache-2", big, @"BenchApp", @"com.example.bench"),
    ], nil);
    check_search_matches_reference(@[
        @"originaltoken",
        @"originaltoken oldappname",
        @"com.old.bundle",
        @"hugeneedle",
        @"lorem ipsum",
        @"zzzz-no-match",
        @"originaltoken hugeneedle",
    ], "ASCII fixture");
}

static void test_search_cache_invalidation_on_setters_and_reload(void) {
    write_fixture(@[
        custom_fixture_entry(@"cache-1", @"OriginalToken", @"OldAppName", @"com.old.bundle"),
    ], nil);
    check(tf_history_search(@"originaltoken").count == 1, "Initial search must populate the fast path.");
    check(tf_history_search(@"oldappname").count == 1, "Search must match the initial app name.");
    check(tf_history_search(@"com.old.bundle").count == 1, "Search must match the initial bundle id.");

    TFHistoryEntry *entry = tf_history_entry(@"cache-1");
    check(entry != nil, "Fixture entry must load.");
    entry.text = @"ReplacementToken";
    check(tf_history_search(@"originaltoken").count == 0,
          "Changing text must invalidate the cached search haystack.");
    check(tf_history_search(@"replacementtoken").count == 1,
          "Search must see new text immediately after setter mutation.");

    entry.appName = @"NewAppName";
    check(tf_history_search(@"oldappname").count == 0,
          "Changing appName must invalidate the cached search haystack.");
    check(tf_history_search(@"newappname").count == 1,
          "Search must see the new app name immediately.");

    entry.bundleIdentifier = @"com.new.bundle";
    check(tf_history_search(@"com.old.bundle").count == 0,
          "Changing bundleIdentifier must invalidate the cached search haystack.");
    check(tf_history_search(@"com.new.bundle").count == 1,
          "Search must see the new bundle id immediately.");

    entry.text = @"Café résumé";
    check(tf_history_search(@"cafe").count == 1,
          "Non-ASCII text must fall back to Foundation diacritic-insensitive search.");
    check(tf_history_search(@"replacementtoken").count == 0,
          "Non-ASCII replacement must not leave stale cached matches.");
    entry.text = @"PlainASCIIAgain";
    check(tf_history_search(@"cafe").count == 0,
          "Changing back to ASCII must invalidate the non-ASCII fallback state.");
    check(tf_history_search(@"plainasciiagain").count == 1,
          "Search must work again after switching back to ASCII.");

    entry.appName = nil;
    check(tf_history_search(@"newappname").count == 0,
          "Clearing appName must invalidate cached app name matches.");

    NSMutableString *mutable = [NSMutableString stringWithString:@"MutableFirst"];
    entry.text = mutable;
    [mutable appendString:@"Second"];
    check([entry.text isEqualToString:@"MutableFirst"],
          "Public text setter must preserve copy semantics.");
    check(tf_history_search(@"mutablefirst").count == 1 &&
          tf_history_search(@"mutablesecond").count == 0,
          "Public text setter must copy and refresh search state.");

    // Reloading from disk must not reuse search state from the old entries.
    write_fixture(@[
        custom_fixture_entry(@"reload-1", @"ReloadedToken", nil, nil),
    ], nil);
    check(tf_history_search(@"mutablefirst").count == 0,
          "Storage reload must discard cached search state from old entries.");
    check(tf_history_search(@"reloadedtoken").count == 1,
          "Search must find entries after storage reload.");
    tf_history_clear_all();
    check(tf_history_search(@"reloadedtoken").count == 0,
          "Clear History must not leave cached search matches behind.");
}

static void test_recordings_keep_and_delete(void) {
    reset_env();
    tf_set_pref_history_keep_recordings(YES);
    NSData *pcm = make_pcm(0.25f, -0.5f, 0.75f);
    TFHistoryEntry *entry = tf_history_save_dictation(@"With recording", @"en", @"App", nil, 900, pcm);
    check(entry != nil && entry.hasRecording, "Keep recordings ON must store a recording filename.");
    NSURL *recordingURL = tf_history_recording_url(entry);
    check(recordingURL != nil, "Stored recording URL must resolve.");
    NSData *stored = [NSData dataWithContentsOfURL:recordingURL];
    check([stored isEqualToData:pcm], "Stored raw Float32 recording must match captured PCM.");

    tf_set_pref_history_keep_recordings(NO);
    check(![[NSFileManager defaultManager] fileExistsAtPath:recordingURL.path],
          "Turning Keep recordings OFF must delete stored recordings immediately.");
    TFHistoryEntry *afterOff = tf_history_entry(entry.entryId);
    check(afterOff != nil && afterOff.recordingFilename == nil && !afterOff.hasRecording,
          "Turning Keep recordings OFF must clear recording references while keeping transcripts.");
    check(tf_history_recording_url(afterOff) == nil, "Recording URL must be nil after recordings are removed.");

    TFHistoryEntry *noRec = tf_history_save_dictation(@"No rec", @"en", nil, nil, 100, pcm);
    check(noRec != nil && !noRec.hasRecording, "Keep recordings OFF must not save new audio.");

    tf_set_pref_history_keep_recordings(YES);
    TFHistoryEntry *second = tf_history_save_dictation(@"Delete me", @"en", nil, nil, 100, pcm);
    NSURL *secondURL = tf_history_recording_url(second);
    check(secondURL != nil, "Second recording must be stored.");
    check(tf_history_delete_entry(second.entryId), "Deleting an entry must succeed.");
    check(![[NSFileManager defaultManager] fileExistsAtPath:secondURL.path],
          "Deleting an entry must delete its recording.");
    check(tf_history_entry(second.entryId) == nil, "Deleted entry must be gone.");
    check(!tf_history_delete_entry(@"missing-id"), "Deleting a missing entry must return NO.");
}

static void test_retention_prune_and_off(void) {
    NSData *pcm = make_pcm(0.1f, 0.2f, 0.3f);
    write_fixture(@[
        fixture_entry(@"old", 10 * 86400, @"Old transcript", @"old.f32"),
        fixture_entry(@"recent", 1 * 86400, @"Recent transcript", @"recent.f32"),
        fixture_entry(@"ancient", 40 * 86400, @"Ancient transcript", @"ancient.f32"),
    ], @{ @"old.f32": pcm, @"recent.f32": pcm, @"ancient.f32": pcm });
    tf_set_pref_history_keep_recordings(YES);
    gHistoryNotifications = 0;
    tf_history_apply_retention();
    NSArray<TFHistoryEntry *> *entries = tf_history_entries();
    check(entries.count == 1 && [entries.firstObject.entryId isEqualToString:@"recent"],
          "Launch/apply retention must prune entries older than 7 days.");
    NSURL *recDir = tf_history_recordings_directory();
    check(![[NSFileManager defaultManager] fileExistsAtPath:[recDir URLByAppendingPathComponent:@"old.f32"].path] &&
          ![[NSFileManager defaultManager] fileExistsAtPath:[recDir URLByAppendingPathComponent:@"ancient.f32"].path],
          "Pruning expired entries must delete their recordings.");
    check([[NSFileManager defaultManager] fileExistsAtPath:[recDir URLByAppendingPathComponent:@"recent.f32"].path],
          "Pruning must keep recordings for unexpired entries.");
    check(gHistoryNotifications == 1, "Pruning must notify the UI.");

    // Prune on save.
    write_fixture(@[
        fixture_entry(@"old", 10 * 86400, @"Old transcript", @"old.f32"),
    ], @{ @"old.f32": pcm });
    recDir = tf_history_recordings_directory();
    TFHistoryEntry *saved = tf_history_save_dictation(@"New transcript", @"en", nil, nil, 100, nil);
    check(saved != nil && tf_history_entries().count == 1 &&
          [tf_history_entries().firstObject.entryId isEqualToString:saved.entryId],
          "Saving must prune expired entries first.");
    check(![[NSFileManager defaultManager] fileExistsAtPath:[recDir URLByAppendingPathComponent:@"old.f32"].path],
          "Pruning on save must delete expired recordings.");

    // Retention changes apply immediately.
    write_fixture(@[
        fixture_entry(@"twenty", 20 * 86400, @"Twenty days", nil),
    ], nil);
    tf_set_pref_history_retention_days(30);
    check(tf_history_entries().count == 1, "30-day retention must keep a 20-day-old entry.");
    tf_set_pref_history_retention_days(1);
    check(tf_history_entries().count == 0,
          "Changing retention to 1 day must prune immediately.");
    write_fixture(@[
        fixture_entry(@"ancient", 400 * 86400, @"Forever", nil),
    ], nil);
    tf_set_pref_history_retention_days(-1);
    tf_history_apply_retention();
    check(tf_history_entries().count == 1, "Forever retention must keep old entries.");

    // Off clears existing history/recordings and blocks new saves.
    write_fixture(@[
        fixture_entry(@"one", 60, @"One", @"one.f32"),
        fixture_entry(@"two", 120, @"Two", @"two.f32"),
    ], @{ @"one.f32": pcm, @"two.f32": pcm });
    recDir = tf_history_recordings_directory();
    tf_set_pref_history_retention_days(0);
    check(tf_history_entries().count == 0, "Retention Off must clear existing entries immediately.");
    check(![[NSFileManager defaultManager] fileExistsAtPath:[recDir URLByAppendingPathComponent:@"one.f32"].path] &&
          ![[NSFileManager defaultManager] fileExistsAtPath:[recDir URLByAppendingPathComponent:@"two.f32"].path],
          "Retention Off must delete existing recordings.");
    TFHistoryEntry *blocked = tf_history_save_dictation(@"Not saved", @"en", nil, nil, 100, pcm);
    check(blocked == nil && tf_history_entries().count == 0,
          "Retention Off must not save new dictations.");

    // Clear History removes all entries and recordings.
    tf_set_pref_history_retention_days(-1);
    tf_set_pref_history_keep_recordings(YES);
    tf_history_save_dictation(@"Keep me not", @"en", nil, nil, 100, pcm);
    check(tf_history_entries().count == 1, "Setup for clear must save an entry.");
    recDir = tf_history_recordings_directory();
    NSArray<NSURL *> *beforeClear = [[NSFileManager defaultManager] contentsOfDirectoryAtURL:recDir
                                                                    includingPropertiesForKeys:nil
                                                                                       options:0
                                                                                         error:nil];
    check(beforeClear.count == 1, "Setup for clear must have a recording.");
    gHistoryNotifications = 0;
    tf_history_clear_all();
    check(tf_history_entries().count == 0, "Clear History must delete all entries.");
    NSArray<NSURL *> *afterClear = [[NSFileManager defaultManager] contentsOfDirectoryAtURL:recDir
                                                                   includingPropertiesForKeys:nil
                                                                                      options:0
                                                                                        error:nil];
    check(afterClear.count == 0, "Clear History must delete all recordings.");
    check(gHistoryNotifications == 1, "Clear History must notify the UI.");
}

static void test_bounded_entries(void) {
    reset_env();
    tf_set_pref_history_retention_days(-1);
    for (NSUInteger i = 0; i < 205; i++) {
        NSString *text = [NSString stringWithFormat:@"Entry %lu", (unsigned long)i];
        TFHistoryEntry *entry = tf_history_save_dictation(text, @"en", nil, nil, 10, nil);
        check(entry != nil, "Bounded-entry setup save must succeed.");
    }
    NSArray<TFHistoryEntry *> *entries = tf_history_entries();
    check(entries.count == 200, "History store must bound entries to 200.");
    check([entries.firstObject.text isEqualToString:@"Entry 204"] &&
          [entries.lastObject.text isEqualToString:@"Entry 5"],
          "Bounded store must drop the oldest entries.");
}

static void wait_for_completion(BOOL (^predicate)(void)) {
    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:5.0];
    while (!predicate() && [deadline timeIntervalSinceNow] > 0.0) {
        [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
    }
    check(predicate(), "Timed out waiting for asynchronous history work.");
}

static void test_transcribe_again(void) {
    reset_env();
    tf_set_pref_history_keep_recordings(YES);
    NSData *pcm = make_pcm(0.1f, 0.2f, 0.3f);
    TFHistoryEntry *entry = tf_history_save_dictation(@"Old text", @"en", @"App", nil, 1000, pcm);
    check(entry != nil && entry.hasRecording, "Transcribe Again setup must store a recording.");

    tf_set_pref_language(@"fr");
    gTestAsrTranscript = @"Fresh transcript";
    gTestCleanupActive = YES;
    __block BOOL done = NO;
    __block TFHistoryEntry *updated = nil;
    __block NSError *error = nil;
    __block NSMutableArray<NSString *> *progressMessages = [NSMutableArray array];
    tf_history_transcribe_again(entry.entryId, ^(NSString *message) {
        [progressMessages addObject:message];
    }, ^(TFHistoryEntry * _Nullable result, NSError * _Nullable resultError) {
        updated = result;
        error = resultError;
        done = YES;
    });
    wait_for_completion(^BOOL { return done; });
    check(error == nil && updated != nil, "Transcribe Again must succeed with mocked ASR.");
    check([updated.text isEqualToString:@"Fresh transcript [clean]"],
          "Transcribe Again must apply the cleanup hook to new text.");
    check(tf_history_search(@"fresh transcript").count == 1 &&
          tf_history_search(@"old text").count == 0,
          "Transcribe Again must refresh search state for replaced text.");
    check(progressMessages.count >= 1 && [progressMessages.firstObject containsString:@"Transcribing"],
          "Transcribe Again must report progress.");
    check(gTestAsrCalls == 1, "Transcribe Again must call tf_asr_transcribe_pcm once.");
    check([gTestAsrLastModel isEqualToString:gTestModelPath], "Transcribe Again must use the current model.");
    check([gTestAsrLastLanguage isEqualToString:@"fr"], "Transcribe Again must use the selected language.");
    check(gTestAsrLastContextWasNull, "Transcribe Again must run without agent context.");
    check(gTestAsrLastSampleCount == 3, "Transcribe Again must read the stored PCM sample count.");
    float expected[3] = { 0.1f, 0.2f, 0.3f };
    NSData *expectedData = [NSData dataWithBytes:expected length:sizeof(expected)];
    check([gTestAsrLastSamples isEqualToData:expectedData],
          "Transcribe Again must pass the stored Float32 samples to ASR.");

    // Persisted to disk.
    tf_history_set_storage_directory(gStoreURL);
    TFHistoryEntry *reloaded = tf_history_entry(entry.entryId);
    check([reloaded.text isEqualToString:@"Fresh transcript [clean]"],
          "Transcribe Again must update and persist entry text.");

    // Cleanup hook also applies before history save when enabled.
    TFHistoryEntry *cleanedSave = tf_history_save_dictation(@"Raw text", @"en", nil, nil, 100, nil);
    check([cleanedSave.text isEqualToString:@"Raw text [clean]"],
          "Cleanup hook must apply before history save when cleanup is enabled.");
    tf_set_pref_cleanup_enabled(NO);
    NSUInteger cleanupCallsBefore = gTestCleanupCalls;
    TFHistoryEntry *uncleaned = tf_history_save_dictation(@"Unchanged", @"en", nil, nil, 100, nil);
    check([uncleaned.text isEqualToString:@"Unchanged"] && gTestCleanupCalls == cleanupCallsBefore,
          "Cleanup hook must not run when cleanup is disabled.");

    // Error: no recording.
    gTestCleanupActive = NO;
    TFHistoryEntry *noRec = tf_history_save_dictation(@"No recording", @"en", nil, nil, 100, nil);
    done = NO; error = nil; updated = nil;
    tf_history_transcribe_again(noRec.entryId, nil, ^(TFHistoryEntry * _Nullable result, NSError * _Nullable resultError) {
        updated = result;
        error = resultError;
        done = YES;
    });
    wait_for_completion(^BOOL { return done; });
    check(updated == nil && error != nil, "Transcribe Again without a recording must report an error.");

    // Error: missing model.
    gTestModelAvailable = NO;
    done = NO; error = nil; updated = nil;
    tf_history_transcribe_again(entry.entryId, nil, ^(TFHistoryEntry * _Nullable result, NSError * _Nullable resultError) {
        updated = result;
        error = resultError;
        done = YES;
    });
    wait_for_completion(^BOOL { return done; });
    check(updated == nil && error != nil, "Transcribe Again without an installed model must report an error.");
    gTestModelAvailable = YES;

    // Error: ASR failure.
    gTestAsrReturnOverride = -3;
    done = NO; error = nil; updated = nil;
    tf_history_transcribe_again(entry.entryId, nil, ^(TFHistoryEntry * _Nullable result, NSError * _Nullable resultError) {
        updated = result;
        error = resultError;
        done = YES;
    });
    wait_for_completion(^BOOL { return done; });
    check(updated == nil && error != nil, "Transcribe Again must surface ASR errors.");
    gTestAsrReturnOverride = 0;

    // Error: no speech.
    gTestAsrTranscript = nil;
    done = NO; error = nil; updated = nil;
    tf_history_transcribe_again(entry.entryId, nil, ^(TFHistoryEntry * _Nullable result, NSError * _Nullable resultError) {
        updated = result;
        error = resultError;
        done = YES;
    });
    wait_for_completion(^BOOL { return done; });
    check(updated == nil && error != nil, "Transcribe Again must report no speech.");

    // Deleted entry.
    check(tf_history_delete_entry(entry.entryId), "Deleting entry for missing-entry test must succeed.");
    done = NO; error = nil; updated = nil;
    tf_history_transcribe_again(entry.entryId, nil, ^(TFHistoryEntry * _Nullable result, NSError * _Nullable resultError) {
        updated = result;
        error = resultError;
        done = YES;
    });
    wait_for_completion(^BOOL { return done; });
    check(updated == nil && error != nil, "Transcribe Again on a missing entry must report an error.");
}

int main(void) {
    @autoreleasepool {
        gTempRoot = [NSTemporaryDirectory() stringByAppendingPathComponent:
                     [NSString stringWithFormat:@"tinyflow-history-tests-%@", [NSUUID UUID].UUIDString]];
        [[NSFileManager defaultManager] createDirectoryAtPath:gTempRoot
                                  withIntermediateDirectories:YES
                                                   attributes:nil
                                                        error:nil];
        NSString *modelPath = [gTempRoot stringByAppendingPathComponent:@"mock-model.bin"];
        [[NSData dataWithBytes:"model" length:5] writeToFile:modelPath atomically:YES];
        gTestModelPath = modelPath;

        id observer = [[NSNotificationCenter defaultCenter]
            addObserverForName:TFHistoryDidChangeNotification
                        object:nil
                         queue:nil
                    usingBlock:^(NSNotification * _Nonnull note) {
            (void)note;
            gHistoryNotifications++;
        }];

        test_save_load_schema_and_search();
        test_search_fast_path_matches_foundation();
        test_search_cache_invalidation_on_setters_and_reload();
        test_recordings_keep_and_delete();
        test_retention_prune_and_off();
        test_bounded_entries();
        test_transcribe_again();

        [[NSNotificationCenter defaultCenter] removeObserver:observer];
        tf_history_set_storage_directory(nil);
        [[NSFileManager defaultManager] removeItemAtPath:gTempRoot error:nil];
        puts("Local dictation history store, retention, recordings, search, and re-transcription tests passed.");
    }
    return EXIT_SUCCESS;
}
