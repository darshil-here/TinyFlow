#import <Foundation/Foundation.h>

#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "tinyflow.h"
#include "tinyflow-ui.h"

/*
 * Permission-free tests for native/asr.m tf_asr_preload():
 * - Invalid/missing/corrupt model error codes (-1/-2/-3)
 * - Successful preload, repeated and concurrent preload calls
 * - Preloaded transcription matches the existing transcription path exactly
 * - Failed preload of a missing path does not disturb an already-cached model
 *
 * Usage: asr-preload <model> <speech.wav> <transcript_out> <baseline|preload>
 * The model must have a sibling silero_vad.onnx (or be inside an app bundle
 * with the bundled VAD resource).
 */

static void require(BOOL condition, const char *message) {
    if (!condition) {
        fprintf(stderr, "FAIL: %s\n", message);
        exit(EXIT_FAILURE);
    }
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

static void test_error_cases(NSString *modelPath) {
    require(tf_asr_preload(NULL) == -1, "NULL model path must return -1.");
    require(tf_asr_preload("") == -1, "Empty model path must return -1.");

    NSString *missing = [NSTemporaryDirectory() stringByAppendingPathComponent:
        [NSString stringWithFormat:@"tf-missing-%@.bin", [NSUUID UUID].UUIDString]];
    require(tf_asr_preload(missing.fileSystemRepresentation) == -2,
            "Missing model must return -2.");

    NSString *dir = [NSTemporaryDirectory() stringByAppendingPathComponent:
        [NSString stringWithFormat:@"tf-asr-preload-%@", [NSUUID UUID].UUIDString]];
    NSFileManager *fm = [NSFileManager defaultManager];
    NSError *err = nil;
    require([fm createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:&err],
            "Could not create temp directory.");

    NSString *noVadModel = [dir stringByAppendingPathComponent:@"model.bin"];
    require([fm createSymbolicLinkAtPath:noVadModel withDestinationPath:modelPath error:&err],
            "Could not symlink model without VAD.");
    require(tf_asr_preload(noVadModel.fileSystemRepresentation) == -2,
            "Model without sibling VAD must return -2.");

    NSString *badModel = [dir stringByAppendingPathComponent:@"bad.bin"];
    require([@"not a tinyasr model" writeToFile:badModel atomically:YES encoding:NSUTF8StringEncoding error:&err],
            "Could not write corrupt model.");
    NSString *vadPath = [[modelPath stringByDeletingLastPathComponent]
                         stringByAppendingPathComponent:@"silero_vad.onnx"];
    require([fm createSymbolicLinkAtPath:[dir stringByAppendingPathComponent:@"silero_vad.onnx"]
                     withDestinationPath:vadPath error:&err],
            "Could not symlink VAD for corrupt model test.");
    require(tf_asr_preload(badModel.fileSystemRepresentation) == -3,
            "Corrupt model must return -3.");

    [fm removeItemAtPath:dir error:nil];
}

int main(int argc, char **argv) {
    @autoreleasepool {
        if (argc != 5) {
            fprintf(stderr, "usage: %s <model> <speech.wav> <transcript_out> <baseline|preload>\n", argv[0]);
            return 2;
        }
        NSString *modelPath = [NSString stringWithUTF8String:argv[1]];
        const char *wavPath = argv[2];
        NSString *outPath = [NSString stringWithUTF8String:argv[3]];
        BOOL preloadMode = strcmp(argv[4], "preload") == 0;
        require(preloadMode || strcmp(argv[4], "baseline") == 0, "Unknown mode.");

        test_error_cases(modelPath);

        if (preloadMode) {
            require(tf_asr_preload(modelPath.fileSystemRepresentation) == 0,
                    "Valid preload must return 0.");
            require(tf_asr_preload(modelPath.fileSystemRepresentation) == 0,
                    "Repeated preload must return 0.");

            int32_t *concurrent = calloc(4, sizeof(int32_t));
            require(concurrent != NULL, "Out of memory.");
            for (size_t i = 0; i < 4; i++) concurrent[i] = -99;
            dispatch_apply(4, dispatch_get_global_queue(QOS_CLASS_DEFAULT, 0), ^(size_t i) {
                concurrent[i] = tf_asr_preload(modelPath.fileSystemRepresentation);
            });
            for (size_t i = 0; i < 4; i++) {
                require(concurrent[i] == 0, "Concurrent preload must return 0.");
            }
            free(concurrent);

            NSString *missing = [NSTemporaryDirectory() stringByAppendingPathComponent:
                [NSString stringWithFormat:@"tf-missing-%@.bin", [NSUUID UUID].UUIDString]];
            require(tf_asr_preload(missing.fileSystemRepresentation) == -2,
                    "Missing model preload must return -2.");
        }

        float *samples = NULL;
        size_t count = 0;
        require(read_wav_pcm16(wavPath, &samples, &count) == 0 && count > 0,
                "Failed to read test WAV.");

        const size_t capacity = 256u * 1024u;
        uint8_t *out = malloc(capacity);
        require(out != NULL, "Out of memory.");
        int32_t bytes = tf_asr_transcribe_pcm(modelPath.fileSystemRepresentation, "en", NULL,
                                              samples, count, out, capacity);
        require(bytes > 0, "Transcription failed or produced no speech.");
        NSData *transcript = [NSData dataWithBytes:out length:(NSUInteger)bytes];
        free(out);
        free(samples);

        if (!preloadMode) {
            require([transcript writeToFile:outPath atomically:YES],
                    "Could not write baseline transcript.");
        } else {
            NSData *baseline = [NSData dataWithContentsOfFile:outPath];
            require(baseline != nil && [transcript isEqualToData:baseline],
                    "Preloaded transcription must match baseline transcription exactly.");
        }
        printf("tf_asr_preload %s: %s\n", preloadMode ? "preload" : "baseline",
               [[[NSString alloc] initWithData:transcript encoding:NSUTF8StringEncoding] UTF8String]);
    }
    return 0;
}
