// TinyFlow local dictation history store, optional recordings, and re-transcription.
#if !__has_feature(objc_arc)
#error "native/history.m must be compiled with -fobjc-arc"
#endif

#import "../include/tinyflow-history.h"
#import "../include/tinyflow-cleanup.h"
#import "../include/tinyflow-ui.h"
#import "../include/tinyflow-models.h"

#include <dlfcn.h>
#include <stdlib.h>
#include <string.h>
#if defined(__ARM_NEON)
#include <arm_neon.h>
#endif

NS_ASSUME_NONNULL_BEGIN

NSNotificationName const TFHistoryDidChangeNotification = @"TFHistoryDidChangeNotification";

static NSString * const TFHistoryErrorDomain = @"io.github.darshil-here.TinyFlow.History";
static const NSInteger kTFHistorySchemaVersion = 1;
static const NSUInteger kTFHistoryMaxEntries = 200;
static const size_t kTFHistoryTranscriptCapacity = 256 * 1024;

// Optional hooks provided by other feature modules when linked.
static NSString *tf_history_cleanup_hook(NSString *text, NSString * _Nullable language) {
    static NSString *(*hook)(NSString *, NSString *) = NULL;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        hook = (NSString *(*)(NSString *, NSString *))dlsym(RTLD_DEFAULT, "tf_cleanup_apply");
    });
    return hook != NULL ? hook(text, language ?: @"en") : text;
}

static dispatch_queue_t _Nullable tf_history_shared_queue_hook(void) {
    static dispatch_queue_t (*hook)(void) = NULL;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        hook = (dispatch_queue_t (*)(void))dlsym(RTLD_DEFAULT, "tf_history_asr_queue");
    });
    return hook != NULL ? hook() : nil;
}

static NSURL * _Nullable gStorageOverride = nil;
static NSMutableArray<TFHistoryEntry *> *gEntries = nil;
static NSURL * _Nullable gLoadedDirectory = nil;
static BOOL gLoaded = NO;

static NSError *tf_history_error(NSInteger code, NSString *message) {
    return [NSError errorWithDomain:TFHistoryErrorDomain
                               code:code
                           userInfo:@{ NSLocalizedDescriptionKey: message }];
}

static void tf_history_notify(void) {
    void (^post)(void) = ^{
        [[NSNotificationCenter defaultCenter] postNotificationName:TFHistoryDidChangeNotification object:nil];
    };
    if ([NSThread isMainThread]) {
        post();
    } else {
        dispatch_async(dispatch_get_main_queue(), post);
    }
}

#pragma mark - Entry Model

// Warm search fast path: lazily cache a lowercased ASCII haystack per entry
// (bounded by a small total budget). Larger entries reuse a transient scratch
// buffer, and non-ASCII entries or queries fall back to Foundation's
// case/diacritic/width-insensitive rangeOfString path.
static const NSUInteger kTFHistorySearchCacheMaxEntryBytes = 64 * 1024;
static const NSUInteger kTFHistorySearchCacheBudgetBytes = 4 * 1024 * 1024;
static NSUInteger gTFHistorySearchCacheBytes = 0;

@interface TFHistoryEntry () {
@public
    NSData * _Nullable _tfASCIISearchCache;
    BOOL _tfASCIISearchChecked;
    BOOL _tfASCIISearchEligible;
}
@end

@implementation TFHistoryEntry

- (void)tf_invalidateASCIISearchCache {
    if (_tfASCIISearchCache != nil) {
        NSUInteger length = _tfASCIISearchCache.length;
        gTFHistorySearchCacheBytes = gTFHistorySearchCacheBytes >= length
            ? gTFHistorySearchCacheBytes - length : 0;
        _tfASCIISearchCache = nil;
    }
    _tfASCIISearchChecked = NO;
    _tfASCIISearchEligible = NO;
}

- (void)setText:(NSString *)text {
    _text = [text copy];
    [self tf_invalidateASCIISearchCache];
}

- (void)setAppName:(NSString * _Nullable)appName {
    _appName = [appName copy];
    [self tf_invalidateASCIISearchCache];
}

- (void)setBundleIdentifier:(NSString * _Nullable)bundleIdentifier {
    _bundleIdentifier = [bundleIdentifier copy];
    [self tf_invalidateASCIISearchCache];
}

- (void)dealloc {
    if (_tfASCIISearchCache != nil) {
        NSUInteger length = _tfASCIISearchCache.length;
        gTFHistorySearchCacheBytes = gTFHistorySearchCacheBytes >= length
            ? gTFHistorySearchCacheBytes - length : 0;
        _tfASCIISearchCache = nil;
    }
}

- (instancetype)init {
    self = [super init];
    if (self == nil) return nil;
    _entryId = [[NSUUID UUID] UUIDString];
    _createdAt = [NSDate date];
    _text = @"";
    _language = @"en";
    _durationMs = 0;
    return self;
}

- (instancetype)initWithDictionary:(NSDictionary<NSString *, id> *)dictionary {
    self = [super init];
    if (self == nil) return nil;
    id entryId = dictionary[@"id"];
    id createdAt = dictionary[@"createdAt"];
    id text = dictionary[@"text"];
    if (![entryId isKindOfClass:NSString.class] || [(NSString *)entryId length] == 0) return nil;
    if (![createdAt isKindOfClass:NSNumber.class]) return nil;
    if (![text isKindOfClass:NSString.class]) return nil;
    _entryId = [(NSString *)entryId copy];
    _createdAt = [NSDate dateWithTimeIntervalSince1970:[(NSNumber *)createdAt doubleValue]];
    _text = [(NSString *)text copy];
    id language = dictionary[@"language"];
    _language = [language isKindOfClass:NSString.class] && [(NSString *)language length] > 0
        ? [(NSString *)language copy] : @"en";
    id appName = dictionary[@"appName"];
    _appName = [appName isKindOfClass:NSString.class] ? [(NSString *)appName copy] : nil;
    id bundleIdentifier = dictionary[@"bundleIdentifier"];
    _bundleIdentifier = [bundleIdentifier isKindOfClass:NSString.class] ? [(NSString *)bundleIdentifier copy] : nil;
    id durationMs = dictionary[@"durationMs"];
    _durationMs = [durationMs isKindOfClass:NSNumber.class] ? MAX((NSInteger)0, [(NSNumber *)durationMs integerValue]) : 0;
    id recordingFilename = dictionary[@"recordingFilename"];
    _recordingFilename = [recordingFilename isKindOfClass:NSString.class] && [(NSString *)recordingFilename length] > 0
        ? [(NSString *)recordingFilename copy] : nil;
    return self;
}

- (NSDictionary<NSString *, id> *)dictionaryRepresentation {
    NSMutableDictionary<NSString *, id> *dict = [NSMutableDictionary dictionary];
    dict[@"id"] = self.entryId;
    dict[@"createdAt"] = @([self.createdAt timeIntervalSince1970]);
    dict[@"text"] = self.text ?: @"";
    dict[@"language"] = self.language.length > 0 ? self.language : @"en";
    dict[@"durationMs"] = @(MAX((NSInteger)0, self.durationMs));
    if (self.appName.length > 0) dict[@"appName"] = self.appName;
    if (self.bundleIdentifier.length > 0) dict[@"bundleIdentifier"] = self.bundleIdentifier;
    if (self.recordingFilename.length > 0) dict[@"recordingFilename"] = self.recordingFilename;
    return dict;
}

- (id)copyWithZone:(nullable NSZone *)zone {
    (void)zone;
    TFHistoryEntry *copy = [[TFHistoryEntry alloc] init];
    copy.entryId = self.entryId;
    copy.createdAt = self.createdAt;
    copy.text = self.text;
    copy.language = self.language;
    copy.appName = self.appName;
    copy.bundleIdentifier = self.bundleIdentifier;
    copy.durationMs = self.durationMs;
    copy.recordingFilename = self.recordingFilename;
    return copy;
}

- (BOOL)hasRecording {
    return self.recordingFilename.length > 0;
}

@end

#pragma mark - Storage Paths

static NSURL *tf_history_default_storage_directory(void) {
    NSURL *base = [[NSFileManager defaultManager] URLsForDirectory:NSApplicationSupportDirectory
                                                         inDomains:NSUserDomainMask].firstObject;
    if (base == nil) {
        base = [NSURL fileURLWithPath:[NSHomeDirectory() stringByAppendingPathComponent:@"Library/Application Support"]];
    }
    return [base URLByAppendingPathComponent:@"TinyFlow" isDirectory:YES];
}

NSURL *tf_history_storage_directory(void) {
    return gStorageOverride ?: tf_history_default_storage_directory();
}

void tf_history_set_storage_directory(NSURL * _Nullable directory) {
    gStorageOverride = directory ? [directory copy] : nil;
    gEntries = nil;
    gLoadedDirectory = nil;
    gLoaded = NO;
}

NSURL *tf_history_recordings_directory(void) {
    return [tf_history_storage_directory() URLByAppendingPathComponent:@"Recordings" isDirectory:YES];
}

static NSURL *tf_history_json_url(void) {
    return [tf_history_storage_directory() URLByAppendingPathComponent:@"history.json" isDirectory:NO];
}

static NSURL *tf_history_recording_url_for_filename(NSString * _Nullable filename) {
    if (filename.length == 0) return nil;
    if (![filename isEqualToString:filename.lastPathComponent]) return nil;
    return [tf_history_recordings_directory() URLByAppendingPathComponent:filename isDirectory:NO];
}

#pragma mark - Disk Load/Save

static void tf_history_ensure_loaded(void) {
    NSURL *directory = tf_history_storage_directory();
    if (gLoaded && gEntries != nil && [gLoadedDirectory isEqual:directory]) return;
    gEntries = [NSMutableArray array];
    gLoadedDirectory = [directory copy];
    gLoaded = YES;

    NSURL *jsonURL = tf_history_json_url();
    NSData *data = [NSData dataWithContentsOfURL:jsonURL];
    if (data.length == 0) return;
    id root = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    if (![root isKindOfClass:NSDictionary.class]) return;
    id rawEntries = ((NSDictionary *)root)[@"entries"];
    if (![rawEntries isKindOfClass:NSArray.class]) return;
    for (id rawEntry in (NSArray *)rawEntries) {
        if (![rawEntry isKindOfClass:NSDictionary.class]) continue;
        TFHistoryEntry *entry = [[TFHistoryEntry alloc] initWithDictionary:(NSDictionary *)rawEntry];
        if (entry != nil) [gEntries addObject:entry];
    }
    [gEntries sortUsingComparator:^NSComparisonResult(TFHistoryEntry *a, TFHistoryEntry *b) {
        return [b.createdAt compare:a.createdAt];
    }];
}

static BOOL tf_history_write_json(void) {
    tf_history_ensure_loaded();
    NSURL *directory = tf_history_storage_directory();
    NSError *error = nil;
    if (![[NSFileManager defaultManager] createDirectoryAtURL:directory
                                  withIntermediateDirectories:YES
                                                   attributes:nil
                                                        error:&error]) {
        return NO;
    }
    NSMutableArray<NSDictionary<NSString *, id> *> *serialized = [NSMutableArray arrayWithCapacity:gEntries.count];
    for (TFHistoryEntry *entry in gEntries) {
        [serialized addObject:[entry dictionaryRepresentation]];
    }
    NSDictionary<NSString *, id> *root = @{
        @"schemaVersion": @(kTFHistorySchemaVersion),
        @"entries": serialized,
    };
    NSData *data = [NSJSONSerialization dataWithJSONObject:root
                                                   options:(NSJSONWritingPrettyPrinted | NSJSONWritingSortedKeys)
                                                     error:&error];
    if (data == nil) return NO;
    return [data writeToURL:tf_history_json_url() options:NSDataWritingAtomic error:&error];
}

static void tf_history_delete_recording_file(NSString * _Nullable filename) {
    NSURL *url = tf_history_recording_url_for_filename(filename);
    if (url != nil) {
        [[NSFileManager defaultManager] removeItemAtURL:url error:nil];
    }
}

static BOOL tf_history_delete_all_recordings(void) {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSURL *dir = tf_history_recordings_directory();
    BOOL removedAny = NO;
    NSArray<NSURL *> *contents = [fm contentsOfDirectoryAtURL:dir
                                   includingPropertiesForKeys:nil
                                                      options:0
                                                        error:nil];
    for (NSURL *url in contents) {
        if ([fm removeItemAtURL:url error:nil]) removedAny = YES;
    }
    if (contents.count > 0) {
        [fm removeItemAtURL:dir error:nil];
    }
    return removedAny;
}

#pragma mark - Cleanup Hook

NSString *tf_history_apply_cleanup_text(NSString *text, NSString * _Nullable language) {
    if (text.length == 0) return text ?: @"";
    if (!tf_setting_cleanup_enabled()) return text;
    NSString *cleaned = tf_history_cleanup_hook(text, language);
    return (cleaned.length > 0) ? cleaned : text;
}

#pragma mark - Queries

NSArray<TFHistoryEntry *> *tf_history_entries(void) {
    tf_history_ensure_loaded();
    return [gEntries copy];
}

TFHistoryEntry * _Nullable tf_history_entry(NSString *entryId) {
    if (entryId.length == 0) return nil;
    tf_history_ensure_loaded();
    for (TFHistoryEntry *entry in gEntries) {
        if ([entry.entryId isEqualToString:entryId]) return entry;
    }
    return nil;
}

static BOOL tf_history_entry_matches(TFHistoryEntry *entry, NSArray<NSString *> *terms) {
    if (terms.count == 0) return YES;
    NSString *haystack = [NSString stringWithFormat:@"%@ %@ %@",
                          entry.text ?: @"",
                          entry.appName ?: @"",
                          entry.bundleIdentifier ?: @""];
    NSStringCompareOptions options = NSCaseInsensitiveSearch | NSDiacriticInsensitiveSearch | NSWidthInsensitiveSearch;
    for (NSString *term in terms) {
        if (term.length == 0) continue;
        if ([haystack rangeOfString:term options:options].location == NSNotFound) return NO;
    }
    return YES;
}

typedef struct {
    const uint8_t *bytes;
    NSUInteger length;
} TFHistoryASCIITerm;

typedef NS_ENUM(NSInteger, TFHistoryASCIISearchResult) {
    TFHistoryASCIISearchResultNoMatch = 0,
    TFHistoryASCIISearchResultMatch = 1,
    TFHistoryASCIISearchResultNonASCII = 2,
};

static void tf_history_ascii_lowercase(uint8_t *bytes, NSUInteger length) {
    NSUInteger i = 0;
#if defined(__ARM_NEON)
    const uint8x16_t upperA = vdupq_n_u8('A');
    const uint8x16_t upperZ = vdupq_n_u8('Z');
    const uint8x16_t caseBit = vdupq_n_u8(0x20);
    for (; i + 16 <= length; i += 16) {
        uint8x16_t value = vld1q_u8(bytes + i);
        uint8x16_t mask = vandq_u8(vcgeq_u8(value, upperA), vcleq_u8(value, upperZ));
        value = vaddq_u8(value, vandq_u8(mask, caseBit));
        vst1q_u8(bytes + i, value);
    }
#endif
    for (; i < length; i++) {
        uint8_t byte = bytes[i];
        if (byte >= 'A' && byte <= 'Z') bytes[i] = (uint8_t)(byte + ('a' - 'A'));
    }
}

// Copies an ASCII-only string into dst (capacity == string.length). Returns NO
// for any non-ASCII content; UTF-8 expands every non-ASCII UTF-16 unit, so a
// full conversion cannot fit in that capacity.
static BOOL tf_history_ascii_bytes(NSString * _Nullable string, uint8_t *dst, NSUInteger *outLength) {
    NSUInteger length = string.length;
    if (length == 0) {
        *outLength = 0;
        return YES;
    }
    NSUInteger used = 0;
    NSRange remaining = NSMakeRange(0, 0);
    BOOL ok = [string getBytes:dst
                     maxLength:length
                    usedLength:&used
                      encoding:NSUTF8StringEncoding
                       options:0
                         range:NSMakeRange(0, length)
                remainingRange:&remaining];
    if (!ok || used != length || remaining.length != 0) return NO;
    *outLength = length;
    return YES;
}

static BOOL tf_history_build_ascii_haystack(TFHistoryEntry *entry,
                                            uint8_t *dst,
                                            NSUInteger capacity,
                                            NSUInteger *outLength) {
    NSString *text = entry.text ?: @"";
    NSString *appName = entry.appName ?: @"";
    NSString *bundleIdentifier = entry.bundleIdentifier ?: @"";
    NSUInteger textLength = text.length;
    NSUInteger appNameLength = appName.length;
    NSUInteger bundleLength = bundleIdentifier.length;
    if (textLength > NSUIntegerMax - appNameLength ||
        textLength + appNameLength > NSUIntegerMax - bundleLength) {
        return NO;
    }
    NSUInteger total = textLength + appNameLength + bundleLength;
    if (total > NSUIntegerMax - 2) return NO;
    total += 2;
    if (total > capacity) return NO;

    NSUInteger offset = 0;
    NSUInteger used = 0;
    if (!tf_history_ascii_bytes(text, dst + offset, &used)) return NO;
    offset += used;
    dst[offset++] = ' ';
    if (!tf_history_ascii_bytes(appName, dst + offset, &used)) return NO;
    offset += used;
    dst[offset++] = ' ';
    if (!tf_history_ascii_bytes(bundleIdentifier, dst + offset, &used)) return NO;
    offset += used;
    tf_history_ascii_lowercase(dst, offset);
    *outLength = offset;
    return YES;
}

static BOOL tf_history_bytes_contains(const uint8_t *haystack,
                                      NSUInteger haystackLength,
                                      const uint8_t *needle,
                                      NSUInteger needleLength) {
    if (needleLength == 0) return YES;
    if (needleLength > haystackLength) return NO;
    const uint8_t *cursor = haystack;
    const uint8_t *limit = haystack + haystackLength - needleLength + 1;
    uint8_t first = needle[0];
    while (cursor < limit) {
        const uint8_t *found = memchr(cursor, first, (size_t)(limit - cursor));
        if (found == NULL) return NO;
        if (needleLength == 1) return YES;
        if (memcmp(found + 1, needle + 1, (size_t)(needleLength - 1)) == 0) return YES;
        cursor = found + 1;
    }
    return NO;
}

static BOOL tf_history_ascii_haystack_matches(const uint8_t *haystack,
                                              NSUInteger haystackLength,
                                              const TFHistoryASCIITerm *terms,
                                              NSUInteger termCount) {
    for (NSUInteger i = 0; i < termCount; i++) {
        if (!tf_history_bytes_contains(haystack, haystackLength, terms[i].bytes, terms[i].length)) {
            return NO;
        }
    }
    return YES;
}

static TFHistoryASCIISearchResult tf_history_entry_matches_ascii(TFHistoryEntry *entry,
                                                                 const TFHistoryASCIITerm *terms,
                                                                 NSUInteger termCount,
                                                                 uint8_t **scratchBuffer,
                                                                 NSUInteger *scratchCapacity) {
    if (entry->_tfASCIISearchChecked && !entry->_tfASCIISearchEligible) {
        return TFHistoryASCIISearchResultNonASCII;
    }
    NSData *cache = entry->_tfASCIISearchCache;
    if (cache != nil) {
        return tf_history_ascii_haystack_matches((const uint8_t *)cache.bytes,
                                                 cache.length, terms, termCount)
            ? TFHistoryASCIISearchResultMatch : TFHistoryASCIISearchResultNoMatch;
    }

    NSString *text = entry.text ?: @"";
    NSString *appName = entry.appName ?: @"";
    NSString *bundleIdentifier = entry.bundleIdentifier ?: @"";
    NSUInteger textLength = text.length;
    NSUInteger appNameLength = appName.length;
    NSUInteger bundleLength = bundleIdentifier.length;
    if (textLength > NSUIntegerMax - appNameLength ||
        textLength + appNameLength > NSUIntegerMax - bundleLength ||
        textLength + appNameLength + bundleLength > NSUIntegerMax - 2) {
        entry->_tfASCIISearchChecked = YES;
        entry->_tfASCIISearchEligible = NO;
        return TFHistoryASCIISearchResultNonASCII;
    }
    NSUInteger total = textLength + appNameLength + bundleLength + 2;
    BOOL useCache = total <= kTFHistorySearchCacheMaxEntryBytes &&
        total <= kTFHistorySearchCacheBudgetBytes &&
        gTFHistorySearchCacheBytes <= kTFHistorySearchCacheBudgetBytes - total;

    uint8_t *buffer = NULL;
    if (useCache) {
        buffer = (uint8_t *)malloc(total);
        if (buffer == NULL) useCache = NO;
    }
    if (!useCache) {
        if (*scratchCapacity < total) {
            uint8_t *grown = (uint8_t *)realloc(*scratchBuffer, total);
            if (grown == NULL) return TFHistoryASCIISearchResultNonASCII;
            *scratchBuffer = grown;
            *scratchCapacity = total;
        }
        buffer = *scratchBuffer;
    }

    NSUInteger builtLength = 0;
    if (!tf_history_build_ascii_haystack(entry, buffer, total, &builtLength)) {
        if (useCache) free(buffer);
        entry->_tfASCIISearchChecked = YES;
        entry->_tfASCIISearchEligible = NO;
        return TFHistoryASCIISearchResultNonASCII;
    }
    entry->_tfASCIISearchChecked = YES;
    entry->_tfASCIISearchEligible = YES;

    if (useCache) {
        NSData *data = [NSData dataWithBytesNoCopy:buffer length:builtLength freeWhenDone:YES];
        entry->_tfASCIISearchCache = data;
        gTFHistorySearchCacheBytes += builtLength;
        return tf_history_ascii_haystack_matches((const uint8_t *)data.bytes,
                                                 data.length, terms, termCount)
            ? TFHistoryASCIISearchResultMatch : TFHistoryASCIISearchResultNoMatch;
    }

    return tf_history_ascii_haystack_matches(buffer, builtLength, terms, termCount)
        ? TFHistoryASCIISearchResultMatch : TFHistoryASCIISearchResultNoMatch;
}

NSArray<TFHistoryEntry *> *tf_history_search(NSString * _Nullable query) {
    tf_history_ensure_loaded();
    NSString *trimmed = [(query ?: @"") stringByTrimmingCharactersInSet:
                         [NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (trimmed.length == 0) return [gEntries copy];
    NSArray<NSString *> *rawTerms = [trimmed componentsSeparatedByCharactersInSet:
                                     [NSCharacterSet whitespaceCharacterSet]];
    NSMutableArray<NSString *> *terms = [NSMutableArray array];
    for (NSString *term in rawTerms) {
        if (term.length > 0) [terms addObject:term];
    }
    if (terms.count == 0) return [gEntries copy];

    NSUInteger totalTermBytes = 0;
    BOOL termsAreASCII = YES;
    for (NSString *term in terms) {
        NSUInteger length = term.length;
        if (length > NSUIntegerMax - totalTermBytes) {
            termsAreASCII = NO;
            break;
        }
        totalTermBytes += length;
    }
    NSMutableData *termData = nil;
    TFHistoryASCIITerm *asciiTermArray = NULL;
    NSUInteger asciiTermCount = 0;
    BOOL useASCIIPath = NO;
    if (termsAreASCII) {
        termData = [NSMutableData dataWithLength:totalTermBytes > 0 ? totalTermBytes : 1];
        asciiTermArray = (TFHistoryASCIITerm *)calloc(terms.count, sizeof(TFHistoryASCIITerm));
        if (termData != nil && asciiTermArray != NULL) {
            uint8_t *base = (uint8_t *)termData.mutableBytes;
            NSUInteger offset = 0;
            BOOL converted = YES;
            for (NSString *term in terms) {
                NSUInteger length = 0;
                if (!tf_history_ascii_bytes(term, base + offset, &length)) {
                    converted = NO;
                    break;
                }
                tf_history_ascii_lowercase(base + offset, length);
                asciiTermArray[asciiTermCount].bytes = base + offset;
                asciiTermArray[asciiTermCount].length = length;
                asciiTermCount++;
                offset += length;
            }
            useASCIIPath = converted && asciiTermCount == terms.count;
        }
    }

    NSMutableArray<TFHistoryEntry *> *matches = [NSMutableArray array];
    if (useASCIIPath) {
        uint8_t *scratchBuffer = NULL;
        NSUInteger scratchCapacity = 0;
        for (TFHistoryEntry *entry in gEntries) {
            TFHistoryASCIISearchResult result = tf_history_entry_matches_ascii(entry,
                                                                               asciiTermArray,
                                                                               asciiTermCount,
                                                                               &scratchBuffer,
                                                                               &scratchCapacity);
            if (result == TFHistoryASCIISearchResultMatch) {
                [matches addObject:entry];
            } else if (result == TFHistoryASCIISearchResultNonASCII &&
                       tf_history_entry_matches(entry, terms)) {
                [matches addObject:entry];
            }
        }
        free(scratchBuffer);
    } else {
        for (TFHistoryEntry *entry in gEntries) {
            if (tf_history_entry_matches(entry, terms)) [matches addObject:entry];
        }
    }
    free(asciiTermArray);
    return [matches copy];
}

NSURL * _Nullable tf_history_recording_url(TFHistoryEntry *entry) {
    if (entry == nil) return nil;
    NSURL *url = tf_history_recording_url_for_filename(entry.recordingFilename);
    if (url == nil) return nil;
    return [[NSFileManager defaultManager] fileExistsAtPath:url.path] ? url : nil;
}

#pragma mark - Pruning and Retention

static BOOL tf_history_prune_loaded(NSDate *now, NSInteger retentionDays, BOOL keepRecordings) {
    BOOL changed = NO;
    NSMutableArray<TFHistoryEntry *> *kept = [NSMutableArray array];
    NSDate *cutoff = nil;
    if (retentionDays > 0) {
        cutoff = [now dateByAddingTimeInterval:-(double)retentionDays * 86400.0];
    }
    for (TFHistoryEntry *entry in gEntries) {
        BOOL expired = (cutoff != nil && [entry.createdAt compare:cutoff] == NSOrderedAscending);
        if (expired) {
            tf_history_delete_recording_file(entry.recordingFilename);
            changed = YES;
            continue;
        }
        if (!keepRecordings && entry.recordingFilename.length > 0) {
            tf_history_delete_recording_file(entry.recordingFilename);
            entry.recordingFilename = nil;
            changed = YES;
        }
        [kept addObject:entry];
    }
    if (kept.count > kTFHistoryMaxEntries) {
        for (NSUInteger i = kTFHistoryMaxEntries; i < kept.count; i++) {
            TFHistoryEntry *entry = kept[i];
            tf_history_delete_recording_file(entry.recordingFilename);
            changed = YES;
        }
        [kept removeObjectsInRange:NSMakeRange(kTFHistoryMaxEntries, kept.count - kTFHistoryMaxEntries)];
    }
    if (changed) {
        gEntries = kept;
    }
    return changed;
}

void tf_history_apply_retention(void) {
    tf_history_ensure_loaded();
    NSInteger days = tf_setting_history_retention_days();
    if (days == 0) {
        BOOL hadEntries = gEntries.count > 0;
        [gEntries removeAllObjects];
        BOOL removedRecordings = tf_history_delete_all_recordings();
        if (hadEntries || removedRecordings) {
            tf_history_write_json();
            tf_history_notify();
        } else if (![[NSFileManager defaultManager] fileExistsAtPath:tf_history_json_url().path]) {
            tf_history_write_json();
        }
        return;
    }
    BOOL keepRecordings = tf_setting_history_keep_recordings();
    BOOL changed = tf_history_prune_loaded([NSDate date], days, keepRecordings);
    if (!keepRecordings) {
        BOOL removedOrphans = tf_history_delete_all_recordings();
        if (removedOrphans) changed = YES;
    }
    if (changed) {
        tf_history_write_json();
        tf_history_notify();
    }
}

void tf_history_apply_keep_recordings(void) {
    tf_history_ensure_loaded();
    if (tf_setting_history_keep_recordings()) return;
    BOOL changed = NO;
    for (TFHistoryEntry *entry in gEntries) {
        if (entry.recordingFilename.length > 0) {
            entry.recordingFilename = nil;
            changed = YES;
        }
    }
    BOOL removedFiles = tf_history_delete_all_recordings();
    if (changed) tf_history_write_json();
    if (changed || removedFiles) tf_history_notify();
}

#pragma mark - Mutations

TFHistoryEntry * _Nullable tf_history_save_dictation(NSString *text,
                                                     NSString *language,
                                                     NSString * _Nullable appName,
                                                     NSString * _Nullable bundleIdentifier,
                                                     NSInteger durationMs,
                                                     NSData * _Nullable pcmData) {
    if (text.length == 0) return nil;
    NSInteger days = tf_setting_history_retention_days();
    if (days == 0) {
        tf_history_apply_retention();
        return nil;
    }
    tf_history_ensure_loaded();
    NSString *cleaned = tf_history_apply_cleanup_text(text, language);
    if (cleaned.length == 0) return nil;

    BOOL keepRecordings = tf_setting_history_keep_recordings();
    tf_history_prune_loaded([NSDate date], days, keepRecordings);

    TFHistoryEntry *entry = [[TFHistoryEntry alloc] init];
    entry.entryId = [[NSUUID UUID] UUIDString];
    entry.createdAt = [NSDate date];
    entry.text = cleaned;
    entry.language = language.length > 0 ? language : @"en";
    entry.appName = appName.length > 0 ? appName : nil;
    entry.bundleIdentifier = bundleIdentifier.length > 0 ? bundleIdentifier : nil;
    entry.durationMs = MAX((NSInteger)0, durationMs);

    if (keepRecordings && pcmData.length >= sizeof(float) && (pcmData.length % sizeof(float)) == 0) {
        NSURL *dir = tf_history_recordings_directory();
        NSError *error = nil;
        if ([[NSFileManager defaultManager] createDirectoryAtURL:dir
                                      withIntermediateDirectories:YES
                                                       attributes:nil
                                                            error:&error]) {
            NSString *filename = [entry.entryId stringByAppendingPathExtension:@"f32"];
            NSURL *url = [dir URLByAppendingPathComponent:filename isDirectory:NO];
            if ([pcmData writeToURL:url options:NSDataWritingAtomic error:&error]) {
                entry.recordingFilename = filename;
            }
        }
    }

    [gEntries insertObject:entry atIndex:0];
    if (gEntries.count > kTFHistoryMaxEntries) {
        for (NSUInteger i = kTFHistoryMaxEntries; i < gEntries.count; i++) {
            tf_history_delete_recording_file(gEntries[i].recordingFilename);
        }
        [gEntries removeObjectsInRange:NSMakeRange(kTFHistoryMaxEntries, gEntries.count - kTFHistoryMaxEntries)];
    }
    tf_history_write_json();
    tf_history_notify();
    return entry;
}

BOOL tf_history_delete_entry(NSString *entryId) {
    if (entryId.length == 0) return NO;
    tf_history_ensure_loaded();
    NSUInteger index = NSNotFound;
    for (NSUInteger i = 0; i < gEntries.count; i++) {
        if ([gEntries[i].entryId isEqualToString:entryId]) {
            index = i;
            break;
        }
    }
    if (index == NSNotFound) return NO;
    TFHistoryEntry *entry = gEntries[index];
    tf_history_delete_recording_file(entry.recordingFilename);
    [gEntries removeObjectAtIndex:index];
    tf_history_write_json();
    tf_history_notify();
    return YES;
}

void tf_history_clear_all(void) {
    tf_history_ensure_loaded();
    [gEntries removeAllObjects];
    tf_history_delete_all_recordings();
    tf_history_write_json();
    tf_history_notify();
}

#pragma mark - Relative Time

NSString *tf_history_relative_time(NSDate *date, NSDate * _Nullable referenceDate) {
    if (date == nil) return @"";
    NSDate *reference = referenceDate ?: [NSDate date];
    double delta = [reference timeIntervalSinceDate:date];
    if (delta < 0.0) delta = 0.0;
    if (delta < 60.0) return @"Just now";
    if (delta < 3600.0) {
        long minutes = (long)(delta / 60.0);
        return [NSString stringWithFormat:@"%ld min ago", minutes];
    }
    if (delta < 86400.0) {
        long hours = (long)(delta / 3600.0);
        return [NSString stringWithFormat:@"%ld hr ago", hours];
    }
    if (delta < 172800.0) return @"Yesterday";
    if (delta < 604800.0) {
        long days = (long)(delta / 86400.0);
        return [NSString stringWithFormat:@"%ld days ago", days];
    }
    return [NSDateFormatter localizedStringFromDate:date
                                          dateStyle:NSDateFormatterMediumStyle
                                          timeStyle:NSDateFormatterShortStyle];
}

#pragma mark - Transcribe Again

static dispatch_queue_t tf_history_recognition_queue(void) {
    dispatch_queue_t shared = tf_history_shared_queue_hook();
    if (shared != nil) return shared;
    static dispatch_queue_t fallback = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        fallback = dispatch_queue_create("com.tinyflow.history.asr", DISPATCH_QUEUE_SERIAL);
    });
    return fallback;
}

void tf_history_transcribe_again(NSString *entryId,
                                 void (^ _Nullable progress)(NSString *message),
                                 void (^completion)(TFHistoryEntry * _Nullable entry, NSError * _Nullable error)) {
    void (^finish)(TFHistoryEntry * _Nullable, NSError * _Nullable) = [completion copy];
    void (^reportProgress)(NSString *) = [progress copy];
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            tf_history_transcribe_again(entryId, reportProgress, finish);
        });
        return;
    }
    TFHistoryEntry *entry = tf_history_entry(entryId);
    if (entry == nil) {
        if (finish != nil) finish(nil, tf_history_error(404, @"History entry no longer exists."));
        return;
    }
    NSURL *recordingURL = tf_history_recording_url(entry);
    if (recordingURL == nil) {
        if (finish != nil) finish(nil, tf_history_error(404, @"No recording is available for this dictation."));
        return;
    }
    NSData *pcmData = [NSData dataWithContentsOfURL:recordingURL];
    if (pcmData.length < sizeof(float) || (pcmData.length % sizeof(float)) != 0) {
        if (finish != nil) finish(nil, tf_history_error(500, @"Saved recording is missing or unreadable."));
        return;
    }

    NSString *language = tf_model_canonical_language(tf_setting_language());
    NSURL *modelURL = tf_model_url_for_language(language);
    if (modelURL == nil || modelURL.path.length == 0 ||
        ![[NSFileManager defaultManager] isReadableFileAtPath:modelURL.path]) {
        if (finish != nil) finish(nil, tf_history_error(503, @"Download a speech model before transcribing again."));
        return;
    }
    NSString *modelPath = [modelURL.path copy];
    NSString *targetId = [entry.entryId copy];
    size_t sampleCount = pcmData.length / sizeof(float);
    if (reportProgress != nil) reportProgress(@"Transcribing…");

    dispatch_queue_t queue = tf_history_recognition_queue();
    dispatch_async(queue, ^{
        @autoreleasepool {
            uint8_t *outBuf = (uint8_t *)malloc(kTFHistoryTranscriptCapacity);
            if (outBuf == NULL) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    if (finish != nil) finish(nil, tf_history_error(500, @"Out of memory during recognition."));
                });
                return;
            }
            int32_t result = tf_asr_transcribe_pcm(modelPath.fileSystemRepresentation,
                                                   language.UTF8String,
                                                   NULL,
                                                   (const float *)pcmData.bytes,
                                                   sampleCount,
                                                   outBuf,
                                                   kTFHistoryTranscriptCapacity);
            if (result < 0) {
                free(outBuf);
                NSString *message = result == -2
                    ? @"Could not open the speech model. Download it again in TinyFlow Settings."
                    : [NSString stringWithFormat:@"Recognition failed (code %d).", result];
                dispatch_async(dispatch_get_main_queue(), ^{
                    if (finish != nil) finish(nil, tf_history_error(500, message));
                });
                return;
            }
            if (result == 0) {
                free(outBuf);
                dispatch_async(dispatch_get_main_queue(), ^{
                    if (finish != nil) finish(nil, tf_history_error(422, @"No speech detected."));
                });
                return;
            }
            if ((size_t)result > kTFHistoryTranscriptCapacity) {
                free(outBuf);
                dispatch_async(dispatch_get_main_queue(), ^{
                    if (finish != nil) finish(nil, tf_history_error(500, @"Recognition returned an invalid byte count."));
                });
                return;
            }
            NSString *raw = [[NSString alloc] initWithBytes:outBuf
                                                     length:(NSUInteger)result
                                                   encoding:NSUTF8StringEncoding];
            free(outBuf);
            if (raw == nil) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    if (finish != nil) finish(nil, tf_history_error(500, @"Recognition returned invalid UTF-8 text."));
                });
                return;
            }
            NSString *trimmed = [raw stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
            if (trimmed.length == 0) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    if (finish != nil) finish(nil, tf_history_error(422, @"No speech detected."));
                });
                return;
            }
            dispatch_async(dispatch_get_main_queue(), ^{
                TFHistoryEntry *current = tf_history_entry(targetId);
                if (current == nil) {
                    if (finish != nil) finish(nil, tf_history_error(404, @"History entry no longer exists."));
                    return;
                }
                current.text = tf_history_apply_cleanup_text(trimmed, current.language);
                tf_history_write_json();
                tf_history_notify();
                if (finish != nil) finish([current copy], nil);
            });
        }
    });
}

NS_ASSUME_NONNULL_END
