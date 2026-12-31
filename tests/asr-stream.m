#import <Foundation/Foundation.h>

#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "tinyflow.h"
#include "tinyflow-ui.h"

/*
 * Permission-free tests for native/asr.m live streaming API:
 * - Invalid arguments, missing/corrupt model, invalid stream handles
 * - Silence produces no preview text and is safe to finish/free repeatedly
 * - Synthetic speech produces partial/committed callbacks and final streaming text
 * - Freeing a live stream without finish (discard/cancel path) is safe
 * - Context biasing argument is accepted
 * - Final full-context tf_asr_transcribe_pcm() still matches the saved baseline
 *   exactly before and after a live stream, and tf_asr_preload() still works
 *
 * Usage: asr-stream <model> <speech.wav> <silence.wav> <baseline_transcript>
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
    int32_t err = 99;
    require(tf_asr_stream_start(NULL, "en", NULL, nil, &err) == NULL && err == -1,
            "NULL model path must fail with -1.");
    err = 99;
    require(tf_asr_stream_start("", "en", NULL, nil, &err) == NULL && err == -1,
            "Empty model path must fail with -1.");
    err = 99;
    require(tf_asr_stream_start(modelPath.fileSystemRepresentation, NULL, NULL, nil, &err) == NULL && err == -1,
            "NULL language must fail with -1.");
    err = 99;
    require(tf_asr_stream_start(modelPath.fileSystemRepresentation, "", NULL, nil, &err) == NULL && err == -1,
            "Empty language must fail with -1.");
    char longLang[80];
    memset(longLang, 'e', 64);
    longLang[64] = '\0';
    err = 99;
    require(tf_asr_stream_start(modelPath.fileSystemRepresentation, longLang, NULL, nil, &err) == NULL && err == -1,
            "Oversized language must fail with -1.");

    size_t ctxLen = 64u * 1024u + 16u;
    char *longCtx = malloc(ctxLen + 1u);
    require(longCtx != NULL, "Out of memory.");
    memset(longCtx, 'a', ctxLen);
    longCtx[ctxLen] = '\0';
    err = 99;
    require(tf_asr_stream_start(modelPath.fileSystemRepresentation, "en", longCtx, nil, &err) == NULL && err == -1,
            "Oversized context must fail with -1.");
    free(longCtx);

    NSString *missing = [NSTemporaryDirectory() stringByAppendingPathComponent:
        [NSString stringWithFormat:@"tf-stream-missing-%@.bin", [NSUUID UUID].UUIDString]];
    err = 99;
    require(tf_asr_stream_start(missing.fileSystemRepresentation, "en", NULL, nil, &err) == NULL && err == -2,
            "Missing model must fail with -2.");

    NSString *dir = [NSTemporaryDirectory() stringByAppendingPathComponent:
        [NSString stringWithFormat:@"tf-asr-stream-%@", [NSUUID UUID].UUIDString]];
    NSFileManager *fm = [NSFileManager defaultManager];
    NSError *fmErr = nil;
    require([fm createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:&fmErr],
            "Could not create temp directory.");

    NSString *noVadModel = [dir stringByAppendingPathComponent:@"model.bin"];
    require([fm createSymbolicLinkAtPath:noVadModel withDestinationPath:modelPath error:&fmErr],
            "Could not symlink model without VAD.");
    err = 99;
    require(tf_asr_stream_start(noVadModel.fileSystemRepresentation, "en", NULL, nil, &err) == NULL && err == -2,
            "Model without sibling VAD must fail with -2.");

    NSString *badModel = [dir stringByAppendingPathComponent:@"bad.bin"];
    require([@"not a tinyasr model" writeToFile:badModel atomically:YES encoding:NSUTF8StringEncoding error:&fmErr],
            "Could not write corrupt model.");
    NSString *vadPath = [[modelPath stringByDeletingLastPathComponent]
                         stringByAppendingPathComponent:@"silero_vad.onnx"];
    require([fm createSymbolicLinkAtPath:[dir stringByAppendingPathComponent:@"silero_vad.onnx"]
                     withDestinationPath:vadPath error:&fmErr],
            "Could not symlink VAD for corrupt model test.");
    err = 99;
    require(tf_asr_stream_start(badModel.fileSystemRepresentation, "en", NULL, nil, &err) == NULL && err == -3,
            "Corrupt model must fail with -3.");

    [fm removeItemAtPath:dir error:nil];

    require(tf_asr_stream_push(NULL, NULL, 0) == -1, "NULL stream push must return -1.");
    require(tf_asr_stream_finish(NULL) == -1, "NULL stream finish must return -1.");
    tf_asr_stream_free(NULL);
    tf_asr_stream_free(NULL);
}

static void test_silence_stream(NSString *modelPath, const float *samples, size_t count) {
    __block NSUInteger updateCalls = 0;
    __block NSString *lastCommitted = @"";
    __block NSString *lastPartial = @"";
    int32_t err = 99;
    tf_asr_stream *stream = tf_asr_stream_start(
        modelPath.fileSystemRepresentation,
        "en",
        NULL,
        ^(NSString *committed, NSString *partial) {
            updateCalls++;
            lastCommitted = committed ?: @"";
            lastPartial = partial ?: @"";
        },
        &err
    );
    require(stream != NULL && err == 0, "Silence stream must start.");

    require(tf_asr_stream_push(stream, NULL, 0) == 0, "Empty NULL chunk must be a no-op.");
    require(tf_asr_stream_push(stream, samples, 0) == 0, "Empty non-NULL chunk must be a no-op.");

    size_t offset = 0;
    while (offset < count) {
        size_t remaining = count - offset;
        size_t chunk = remaining < 1024u ? remaining : 1024u;
        require(tf_asr_stream_push(stream, samples + offset, chunk) == 0,
                "Silence chunk push must succeed.");
        offset += chunk;
    }
    require(tf_asr_stream_finish(stream) == 0, "Silence stream finish must succeed.");
    NSUInteger callsAfterFinish = updateCalls;
    require(tf_asr_stream_finish(stream) == 0, "Repeated finish must succeed.");
    require(updateCalls == callsAfterFinish, "Repeated finish must not emit callbacks.");
    require(lastCommitted.length == 0 && lastPartial.length == 0,
            "Silence must not produce preview text.");
    require(tf_asr_stream_push(stream, samples, 1) == -1,
            "Push after finish must return -1.");

    tf_asr_stream_free(stream);
    tf_asr_stream_free(stream); /* repeated free is a safe no-op */
}

static void test_speech_stream(NSString *modelPath, const float *samples, size_t count) {
    __block NSUInteger updateCalls = 0;
    __block NSUInteger partialUpdates = 0;
    __block NSUInteger committedUpdates = 0;
    __block NSString *lastCommitted = @"";
    __block NSString *lastPartial = @"";
    int32_t err = 99;
    tf_asr_stream *stream = tf_asr_stream_start(
        modelPath.fileSystemRepresentation,
        "en",
        "TinyFlow live preview smoke test",
        ^(NSString *committed, NSString *partial) {
            updateCalls++;
            if (committed.length > 0) committedUpdates++;
            if (partial.length > 0) partialUpdates++;
            lastCommitted = committed ?: @"";
            lastPartial = partial ?: @"";
        },
        &err
    );
    require(stream != NULL && err == 0, "Speech stream must start with context.");

    require(tf_asr_stream_push(stream, NULL, 1) == -1,
            "NULL samples with non-zero count must return -1.");

    size_t offset = 0;
    while (offset < count) {
        size_t remaining = count - offset;
        size_t chunk = remaining < 1024u ? remaining : 1024u;
        require(tf_asr_stream_push(stream, samples + offset, chunk) == 0,
                "Speech chunk push must succeed.");
        offset += chunk;
    }
    require(tf_asr_stream_finish(stream) == 0, "Speech stream finish must succeed.");
    NSUInteger callsAfterFinish = updateCalls;
    require(tf_asr_stream_finish(stream) == 0, "Repeated speech finish must succeed.");
    require(updateCalls == callsAfterFinish, "Repeated speech finish must not emit callbacks.");

    NSString *finalCommitted = lastCommitted ?: @"";
    NSString *lower = finalCommitted.lowercaseString;
    require(finalCommitted.length > 0, "Speech stream must produce committed preview text.");
    require([lower containsString:@"hello"], "Streaming preview must contain 'hello'.");
    require([lower containsString:@"test"] || [lower containsString:@"smoke"],
            "Streaming preview must contain the trailing smoke/test word.");
    require(partialUpdates > 0, "Speech stream must emit at least one non-empty partial update.");
    require(committedUpdates > 0, "Speech stream must emit at least one non-empty committed update.");
    require(lastPartial.length == 0, "Finish must clear the tentative partial preview.");

    tf_asr_stream_free(stream);
    tf_asr_stream_free(stream);
    printf("stream preview: committed='%s' updates=%lu partial=%lu\n",
           finalCommitted.UTF8String,
           (unsigned long)updateCalls,
           (unsigned long)partialUpdates);
}

static void test_discard_stream(NSString *modelPath, const float *samples, size_t count) {
    __block NSUInteger updateCalls = 0;
    int32_t err = 99;
    tf_asr_stream *stream = tf_asr_stream_start(
        modelPath.fileSystemRepresentation,
        "en",
        NULL,
        ^(NSString *committed, NSString *partial) {
            (void)committed;
            (void)partial;
            updateCalls++;
        },
        &err
    );
    require(stream != NULL && err == 0, "Discard stream must start.");

    size_t offset = 0;
    while (offset < count) {
        size_t remaining = count - offset;
        size_t chunk = remaining < 1024u ? remaining : 1024u;
        require(tf_asr_stream_push(stream, samples + offset, chunk) == 0,
                "Discard stream chunk push must succeed.");
        offset += chunk;
    }

    /* Cancel/stop teardown frees the preview stream without finishing it. */
    tf_asr_stream_free(stream);
    tf_asr_stream_free(stream); /* repeated free is a safe no-op */
    NSUInteger callsAfterFree = updateCalls;
    require(tf_asr_stream_push(stream, samples, 1) == -1,
            "Push on a freed stream must return -1.");
    require(tf_asr_stream_finish(stream) == -1,
            "Finish on a freed stream must return -1.");
    require(updateCalls == callsAfterFree,
            "Freeing a discarded stream must not emit callbacks.");
}

static NSData *transcribe_full_context(NSString *modelPath, const float *samples, size_t count) {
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

int main(int argc, char **argv) {
    @autoreleasepool {
        if (argc != 5) {
            fprintf(stderr, "usage: %s <model> <speech.wav> <silence.wav> <baseline_transcript>\n", argv[0]);
            return 2;
        }
        NSString *modelPath = [NSString stringWithUTF8String:argv[1]];
        const char *speechWav = argv[2];
        const char *silenceWav = argv[3];
        NSString *baselinePath = [NSString stringWithUTF8String:argv[4]];

        test_error_cases(modelPath);

        float *speech = NULL;
        size_t speechCount = 0;
        require(read_wav_pcm16(speechWav, &speech, &speechCount) == 0 && speechCount > 0,
                "Failed to read speech WAV.");
        float *silence = NULL;
        size_t silenceCount = 0;
        require(read_wav_pcm16(silenceWav, &silence, &silenceCount) == 0 && silenceCount > 0,
                "Failed to read silence WAV.");

        NSData *baseline = [NSData dataWithContentsOfFile:baselinePath];
        require(baseline != nil, "Could not read baseline transcript.");
        NSData *before = transcribe_full_context(modelPath, speech, speechCount);
        require([before isEqualToData:baseline],
                "Pre-stream full-context transcription must match baseline exactly.");

        test_silence_stream(modelPath, silence, silenceCount);
        test_speech_stream(modelPath, speech, speechCount);
        test_discard_stream(modelPath, speech, speechCount);

        require(tf_asr_preload(modelPath.fileSystemRepresentation) == 0,
                "tf_asr_preload must still work after a freed stream.");

        NSData *after = transcribe_full_context(modelPath, speech, speechCount);
        require([after isEqualToData:baseline],
                "Post-stream full-context transcription must match baseline exactly.");
        require([after isEqualToData:before],
                "Final full-context transcription must be unchanged by live preview.");

        free(speech);
        free(silence);
        printf("asr stream tests passed (%zu speech frames, %zu silence frames)\n",
               speechCount, silenceCount);
    }
    return 0;
}
