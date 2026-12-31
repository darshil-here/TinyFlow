#import <Foundation/Foundation.h>

#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

#include "tinyflow.h"
#include "tinyflow-ui.h"

/*
 * Reproducible preview teardown benchmark for native/asr.m.
 *
 * Compares the old discarded-preview teardown (tf_asr_stream_finish +
 * tf_asr_stream_free) with the current discard-only teardown
 * (tf_asr_stream_free). Each run also performs the separate full-context
 * tf_asr_transcribe_pcm() call used for final delivery, verifies that its
 * transcript is identical to the baseline and across both teardown modes,
 * and reports median teardown/full/total timings separately.
 *
 * Usage: asr-teardown-bench <model> <short.wav> <longer.wav> <silence.wav> [runs]
 */

static void require(BOOL condition, const char *message) {
    if (!condition) {
        fprintf(stderr, "FAIL: %s\n", message);
        exit(EXIT_FAILURE);
    }
}

static double now_ms(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (double)ts.tv_sec * 1000.0 + (double)ts.tv_nsec / 1000000.0;
}

static int read_wav_pcm16(const char *path, float **out_samples, size_t *out_count) {
    FILE *f = fopen(path, "rb");
    if (!f) return -1;
    if (fseek(f, 0, SEEK_END) != 0) { fclose(f); return -1; }
    long size = ftell(f);
    if (size < 44) { fclose(f); return -1; }
    if (fseek(f, 0, SEEK_SET) != 0) { fclose(f); return -1; }
    unsigned char *buf = malloc((size_t)size);
    if (!buf) { fclose(f); return -1; }
    if (fread(buf, 1, (size_t)size, f) != (size_t)size) { free(buf); fclose(f); return -1; }
    fclose(f);
    if (memcmp(buf, "RIFF", 4) != 0 || memcmp(buf + 8, "WAVE", 4) != 0) {
        free(buf);
        return -1;
    }
    int fmt_ok = 0;
    const unsigned char *data = NULL;
    uint32_t data_size = 0;
    size_t pos = 12;
    while (pos + 8 <= (size_t)size) {
        uint32_t chunk_size = (uint32_t)buf[pos + 4] |
                              ((uint32_t)buf[pos + 5] << 8) |
                              ((uint32_t)buf[pos + 6] << 16) |
                              ((uint32_t)buf[pos + 7] << 24);
        const unsigned char *body = buf + pos + 8;
        if (pos + 8 + chunk_size > (size_t)size) break;
        if (memcmp(buf + pos, "fmt ", 4) == 0 && chunk_size >= 16) {
            uint16_t format = (uint16_t)(body[0] | (body[1] << 8));
            uint16_t channels = (uint16_t)(body[2] | (body[3] << 8));
            uint32_t rate = (uint32_t)body[4] | ((uint32_t)body[5] << 8) |
                            ((uint32_t)body[6] << 16) | ((uint32_t)body[7] << 24);
            uint16_t bits = (uint16_t)(body[14] | (body[15] << 8));
            fmt_ok = (format == 1 && channels == 1 && rate == 16000 && bits == 16);
        } else if (memcmp(buf + pos, "data", 4) == 0) {
            data = body;
            data_size = chunk_size;
        }
        pos += 8 + chunk_size + (chunk_size & 1u);
    }
    if (!fmt_ok || data == NULL) { free(buf); return -1; }
    size_t frames = data_size / 2u;
    float *samples = malloc(frames * sizeof(float));
    if (!samples) { free(buf); return -1; }
    for (size_t i = 0; i < frames; i++) {
        int16_t s = (int16_t)(data[i * 2] | (data[i * 2 + 1] << 8));
        samples[i] = (float)s / 32768.0f;
    }
    free(buf);
    *out_samples = samples;
    *out_count = frames;
    return 0;
}

static NSData *transcribe_full(NSString *modelPath, const float *samples, size_t count) {
    const size_t capacity = 256u * 1024u;
    uint8_t *out = malloc(capacity);
    require(out != NULL, "Out of memory.");
    int32_t bytes = tf_asr_transcribe_pcm(modelPath.fileSystemRepresentation, "en", NULL,
                                          samples, count, out, capacity);
    require(bytes >= 0, "Full-context transcription failed.");
    NSData *result = [NSData dataWithBytes:out length:(NSUInteger)bytes];
    free(out);
    return result;
}

typedef struct {
    const char *name;
    const float *samples;
    size_t count;
    int expect_speech;
} BenchFixture;

typedef struct {
    double teardown;
    double full;
    double total;
} BenchSample;

static NSData *run_once(NSString *modelPath,
                        const BenchFixture *fixture,
                        BOOL finishPreview,
                        BenchSample *timing) {
    __block NSString *lastCommitted = @"";
    int32_t err = 99;
    tf_asr_stream *stream = tf_asr_stream_start(
        modelPath.fileSystemRepresentation,
        "en",
        NULL,
        ^(NSString *committed, NSString *partial) {
            (void)partial;
            lastCommitted = committed ?: @"";
        },
        &err
    );
    require(stream != NULL && err == 0, "Stream start failed.");
    for (size_t offset = 0; offset < fixture->count; offset += 1024u) {
        size_t remaining = fixture->count - offset;
        size_t chunk = remaining < 1024u ? remaining : 1024u;
        require(tf_asr_stream_push(stream, fixture->samples + offset, chunk) == 0,
                "Stream push failed.");
    }

    double t0 = now_ms();
    if (finishPreview) {
        require(tf_asr_stream_finish(stream) == 0, "Preview stream finish failed.");
    }
    tf_asr_stream_free(stream);
    double t1 = now_ms();
    NSData *out = transcribe_full(modelPath, fixture->samples, fixture->count);
    double t2 = now_ms();

    timing->teardown = t1 - t0;
    timing->full = t2 - t1;
    timing->total = t2 - t0;
    (void)lastCommitted;
    return out;
}

static int compare_double(const void *a, const void *b) {
    double da = *(const double *)a;
    double db = *(const double *)b;
    return (da > db) - (da < db);
}

static double median_ms(double *values, size_t count) {
    double *sorted = malloc(count * sizeof(double));
    require(sorted != NULL, "Out of memory.");
    memcpy(sorted, values, count * sizeof(double));
    qsort(sorted, count, sizeof(double), compare_double);
    double result = (count % 2u) == 1u
        ? sorted[count / 2u]
        : (sorted[count / 2u - 1u] + sorted[count / 2u]) / 2.0;
    free(sorted);
    return result;
}

int main(int argc, char **argv) {
    @autoreleasepool {
        if (argc != 5 && argc != 6) {
            fprintf(stderr,
                    "usage: %s <model> <short.wav> <longer.wav> <silence.wav> [runs]\n",
                    argv[0]);
            return 2;
        }
        NSString *modelPath = [NSString stringWithUTF8String:argv[1]];
        int runs = argc == 6 ? atoi(argv[5]) : 7;
        if (runs <= 0) {
            fprintf(stderr, "runs must be a positive integer\n");
            return 2;
        }

        BenchFixture fixtures[3];
        fixtures[0].name = "short";
        fixtures[0].expect_speech = 1;
        fixtures[1].name = "longer";
        fixtures[1].expect_speech = 1;
        fixtures[2].name = "silence";
        fixtures[2].expect_speech = 0;

        float *loaded[3] = { NULL, NULL, NULL };
        size_t loadedCount[3] = { 0, 0, 0 };
        for (int i = 0; i < 3; i++) {
            require(read_wav_pcm16(argv[2 + i], &loaded[i], &loadedCount[i]) == 0 &&
                    loadedCount[i] > 0,
                    "Failed to read benchmark WAV.");
            fixtures[i].samples = loaded[i];
            fixtures[i].count = loadedCount[i];
        }

        require(tf_asr_preload(modelPath.fileSystemRepresentation) == 0,
                "Model preload failed.");

        const char *modeNames[2] = { "finish+free", "free" };
        int failures = 0;

        for (int f = 0; f < 3; f++) {
            const BenchFixture *fixture = &fixtures[f];
            NSData *baseline = transcribe_full(modelPath, fixture->samples, fixture->count);
            if (fixture->expect_speech) {
                require(baseline.length > 0, "Speech fixture produced an empty transcript.");
            } else {
                require(baseline.length == 0, "Silence fixture produced a transcript.");
            }

            /* Warm the model/full-context path and both teardown modes untimed. */
            BenchSample warm;
            NSData *warmFinish = run_once(modelPath, fixture, YES, &warm);
            NSData *warmFree = run_once(modelPath, fixture, NO, &warm);
            require([warmFinish isEqualToData:baseline] && [warmFree isEqualToData:baseline],
                    "Warmup full-context transcript changed.");

            double teardown[2][64];
            double full[2][64];
            double total[2][64];
            int equal[2] = { 1, 1 };
            require(runs <= 64, "runs must be <= 64.");

            for (int r = 0; r < runs; r++) {
                for (int order = 0; order < 2; order++) {
                    int mode = (r % 2 == 0) ? order : (1 - order);
                    BenchSample timing;
                    NSData *out = run_once(modelPath, fixture, mode == 0, &timing);
                    int isEqual = [out isEqualToData:baseline] ? 1 : 0;
                    if (!isEqual) equal[mode] = 0;
                    teardown[mode][r] = timing.teardown;
                    full[mode][r] = timing.full;
                    total[mode][r] = timing.total;
                    printf("run %s %s %d teardown %.3f full %.3f total %.3f equal %d\n",
                           fixture->name, modeNames[mode], r + 1,
                           timing.teardown, timing.full, timing.total, isEqual);
                }
            }

            double medTeardown[2];
            double medFull[2];
            double medTotal[2];
            for (int mode = 0; mode < 2; mode++) {
                medTeardown[mode] = median_ms(teardown[mode], (size_t)runs);
                medFull[mode] = median_ms(full[mode], (size_t)runs);
                medTotal[mode] = median_ms(total[mode], (size_t)runs);
                if (!equal[mode]) failures++;
                printf("median %-7s %-11s teardown %.3f full %.3f total %.3f runs %d equal %d\n",
                       fixture->name, modeNames[mode],
                       medTeardown[mode], medFull[mode], medTotal[mode], runs, equal[mode]);
            }
            printf("delta %-7s teardown_gain %.3f total_gain %.3f full_delta %.3f\n",
                   fixture->name,
                   medTeardown[0] - medTeardown[1],
                   medTotal[0] - medTotal[1],
                   medFull[1] - medFull[0]);
            fflush(stdout);
        }

        for (int i = 0; i < 3; i++) free(loaded[i]);
        if (failures != 0) {
            fprintf(stderr, "FAIL: full-context transcript differed across teardown modes.\n");
            return EXIT_FAILURE;
        }
        printf("ASR teardown benchmark passed (full-context transcripts identical across modes).\n");
    }
    return 0;
}
