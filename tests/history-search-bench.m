#import <AppKit/AppKit.h>
#import <Foundation/Foundation.h>

#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/resource.h>
#include <time.h>

#include "tinyflow-ui.h"
#include "tinyflow-history.h"

/*
 * Focused warm history search benchmark.
 * Usage: history-search-bench <fixture-dir> ["query 1|query 2|..."]
 *
 * Loads the fixture once, then runs each query once in order so the first
 * query includes any lazy cache construction and later queries measure
 * warm/different-query search. Prints one parseable line.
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
    id value = self.store[key];
    return [value isKindOfClass:NSString.class] ? (NSString *)value : nil;
}
- (nullable NSDictionary *)dictionaryForKey:(NSString *)key {
    id value = self.store[key];
    return [value isKindOfClass:NSDictionary.class] ? (NSDictionary *)value : nil;
}
- (BOOL)boolForKey:(NSString *)key {
    id value = self.store[key];
    return [value respondsToSelector:@selector(boolValue)] ? [value boolValue] : NO;
}
- (NSInteger)integerForKey:(NSString *)key {
    id value = self.store[key];
    return [value respondsToSelector:@selector(integerValue)] ? [value integerValue] : 0;
}
- (void)setObject:(nullable id)value forKey:(NSString *)key {
    if (value == nil) [self.store removeObjectForKey:key];
    else self.store[key] = value;
}
- (void)setBool:(BOOL)value forKey:(NSString *)key { self.store[key] = @(value); }
- (void)setInteger:(NSInteger)value forKey:(NSString *)key { self.store[key] = @(value); }
- (void)removeObjectForKey:(NSString *)key { [self.store removeObjectForKey:key]; }
@end

NSString *tf_model_canonical_language(NSString *code) {
    return code.length > 0 ? code : @"en";
}
NSURL *tf_model_url_for_language(NSString *code) {
    (void)code;
    return nil;
}
int32_t tf_asr_transcribe_pcm(const char *model_path,
                              const char *language,
                              const char *context,
                              const float *samples,
                              size_t sample_count,
                              uint8_t *out,
                              size_t capacity) {
    (void)model_path; (void)language; (void)context;
    (void)samples; (void)sample_count; (void)out; (void)capacity;
    return 0;
}
NSString *tf_cleanup_apply(NSString *text, NSString *language) {
    (void)language;
    return text;
}

#define NSUserDefaults TestDefaults
#import "../native/settings_prefs.m"
#undef NSUserDefaults

static double bench_now_ms(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC_RAW, &ts);
    return (double)ts.tv_sec * 1000.0 + (double)ts.tv_nsec / 1000000.0;
}

static unsigned long long bench_rss_bytes(void) {
    struct rusage usage;
    getrusage(RUSAGE_SELF, &usage);
    return (unsigned long long)usage.ru_maxrss;
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        if (argc < 2) {
            fprintf(stderr, "usage: history-search-bench <fixture-dir> [\"q1|q2|...\"]\n");
            return 2;
        }
        TestDefaults *defaults = [TestDefaults standardUserDefaults];
        [defaults reset];
        [defaults setInteger:-1 forKey:@"com.tinyflow.history.retentionDays"];
        [defaults setBool:NO forKey:@"com.tinyflow.history.keepRecordings"];
        [defaults setBool:NO forKey:@"com.tinyflow.cleanup.enabled"];

        NSString *dir = [NSString stringWithUTF8String:argv[1]];
        tf_history_set_storage_directory([NSURL fileURLWithPath:dir isDirectory:YES]);

        double loadStart = bench_now_ms();
        NSUInteger count = 0;
        @autoreleasepool {
            count = tf_history_entries().count;
        }
        double loadEnd = bench_now_ms();
        unsigned long long rssLoad = bench_rss_bytes();

        NSArray<NSString *> *queries = nil;
        if (argc >= 3) {
            queries = [[NSString stringWithUTF8String:argv[2]] componentsSeparatedByString:@"|"];
        } else {
            queries = @[ @"zzzz-no-such-token", @"needle-000199",
                         @"needle-000199 BenchApp", @"synthetic dictation 000042" ];
        }

        printf("fixture=%s load_ms=%.3f count=%lu rss_load=%llu",
               dir.lastPathComponent.UTF8String,
               loadEnd - loadStart,
               (unsigned long)count,
               rssLoad);
        NSUInteger index = 0;
        for (NSString *query in queries) {
            double start = bench_now_ms();
            NSUInteger matches = 0;
            @autoreleasepool {
                matches = tf_history_search(query).count;
            }
            double end = bench_now_ms();
            printf(" q%lu_ms=%.3f matches%lu=%lu",
                   (unsigned long)index,
                   end - start,
                   (unsigned long)index,
                   (unsigned long)matches);
            index++;
        }
        printf(" rss_end=%llu\n", bench_rss_bytes());
        fflush(stdout);
    }
    return 0;
}
