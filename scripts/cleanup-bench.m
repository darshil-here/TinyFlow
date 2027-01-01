#import <Foundation/Foundation.h>
#import <dispatch/dispatch.h>
#include <stdio.h>
#include <stdlib.h>
#include <time.h>

#import "tinyflow-cleanup.h"

NSString *tf_cleanup_apply_base(NSString *text, NSString * _Nullable language);
NSString *tf_cleanup_apply_new(NSString *text, NSString * _Nullable language);

BOOL tf_setting_cleanup_enabled(void) { return YES; }

static volatile NSUInteger gSink = 0;

static double mono_seconds(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC_RAW, &ts);
    return (double)ts.tv_sec + (double)ts.tv_nsec * 1e-9;
}

static int compare_doubles(const void *a, const void *b) {
    double x = *(const double *)a;
    double y = *(const double *)b;
    return (x > y) - (x < y);
}

typedef struct {
    const char *name;
    NSString *text;
    int inner;
} CleanupBenchFixture;

static NSString *make_words(int n, int duplicateEveryTen) {
    NSArray<NSString *> *pattern = @[
        @"the", @"team", @"will", @"review", @"our",
        @"latest", @"report", @"before", @"lunch", @"today.",
    ];
    NSMutableArray<NSString *> *words = [NSMutableArray array];
    for (int i = 0; i < n; i++) {
        NSString *w = pattern[(NSUInteger)(i % 10)];
        [words addObject:w];
        if (duplicateEveryTen && i % 10 == 3) [words addObject:w];
    }
    return [words componentsJoinedByString:@" "];
}

static double median_of(const double *times, int samples) {
    if (samples % 2 == 1) return times[samples / 2];
    return (times[samples / 2 - 1] + times[samples / 2]) * 0.5;
}

static int p95_index(int samples) {
    int idx = (int)((95 * samples + 99) / 100) - 1;
    if (idx < 0) idx = 0;
    if (idx >= samples) idx = samples - 1;
    return idx;
}

static void run_pair(CleanupBenchFixture fixture, const char *mode, int samples) {
    NSString *warm = tf_cleanup_apply_base(fixture.text, @"en");
    NSString *warmNew = tf_cleanup_apply_new(fixture.text, @"en");
    if (![warm isEqualToString:warmNew]) {
        fprintf(stderr, "output mismatch for %s/%s\n", fixture.name, mode);
        exit(1);
    }
    gSink += warm.length + warmNew.length;

    double *baseTimes = malloc(sizeof(double) * (size_t)samples);
    double *newTimes = malloc(sizeof(double) * (size_t)samples);
    if (baseTimes == NULL || newTimes == NULL) exit(1);
    NSUInteger resultLen = 0;

    for (int s = 0; s < samples; s++) {
        BOOL baseFirst = (s % 2 == 0);
        for (int turn = 0; turn < 2; turn++) {
            BOOL runBase = (turn == 0) ? baseFirst : !baseFirst;
            double start = mono_seconds();
            for (int r = 0; r < fixture.inner; r++) {
                @autoreleasepool {
                    NSString *result = runBase
                        ? tf_cleanup_apply_base(fixture.text, @"en")
                        : tf_cleanup_apply_new(fixture.text, @"en");
                    resultLen = result.length;
                    gSink += resultLen;
                }
            }
            double elapsed = mono_seconds() - start;
            double perCall = elapsed * 1000.0 / (double)fixture.inner;
            if (runBase) baseTimes[s] = perCall;
            else newTimes[s] = perCall;
        }
    }
    qsort(baseTimes, (size_t)samples, sizeof(double), compare_doubles);
    qsort(newTimes, (size_t)samples, sizeof(double), compare_doubles);
    double baseMed = median_of(baseTimes, samples);
    double newMed = median_of(newTimes, samples);
    double baseP95 = baseTimes[p95_index(samples)];
    double newP95 = newTimes[p95_index(samples)];
    printf("%s\t%s\t%.4f\t%.4f\t%.4f\t%.4f\t%lu\n",
           fixture.name, mode, baseMed, newMed, baseP95, newP95,
           (unsigned long)resultLen);
    free(baseTimes);
    free(newTimes);
}

static CleanupBenchFixture gFixtures[4];

static void run_all(int samples) {
    gFixtures[0] = (CleanupBenchFixture){ "short", @"um I think think we should meet at 3 tomorrow.", 200 };
    gFixtures[1] = (CleanupBenchFixture){ "ordinary", make_words(800, 0), 5 };
    gFixtures[2] = (CleanupBenchFixture){ "large", make_words(3200, 0), 1 };
    gFixtures[3] = (CleanupBenchFixture){ "repeat", make_words(800, 1), 1 };
    size_t count = sizeof(gFixtures) / sizeof(gFixtures[0]);
    for (size_t i = 0; i < count; i++) {
        run_pair(gFixtures[i], "normal", samples);
    }
    dispatch_queue_attr_t attr =
        dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_BACKGROUND, 0);
    dispatch_queue_t queue = dispatch_queue_create("tinyflow.cleanup.bench.background", attr);
    dispatch_sync(queue, ^{
        for (size_t i = 0; i < count; i++) {
            @autoreleasepool {
                run_pair(gFixtures[i], "background", samples);
            }
        }
    });
    (void)gSink;
}

int main(int argc, char **argv) {
    @autoreleasepool {
        int samples = argc > 1 ? atoi(argv[1]) : 15;
        if (samples < 1) samples = 1;
        run_all(samples);
    }
    return 0;
}
