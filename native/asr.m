/*
 * TinyFlow synchronous TinyASR Objective-C adapter.
 *
 * Build flags: -fobjc-arc -framework Foundation -framework AudioToolbox
 *              (plus tinyasr native-static-libs, see scripts/fetch-tinyasr.sh)
 *
 * Expects:
 *   - model_path: Uncompressed TinyASR .tzf file (en.bin, copied from en-ru-uk.tzf),
 *                 with sibling `silero_vad.onnx` in the same directory.
 *   - wav_path:   Regular RIFF/WAVE file, 16 kHz, mono, signed 16-bit PCM.
 *
 * Threading:
 *   - Blocking call; intended to run on a background queue.
 *   - No mutable global state; models are loaded via tinyasr_load_file()
 *     (streams .tzf tensors from disk) and freed before returning.
 *   - Uses up to 4 Apple Silicon performance cores via tinyasr_set_threads().
 *
 * Return codes for tf_asr_transcribe():
 *   > 0 : exact UTF-8 byte count written to `out` (not counting optional NUL).
 *         If byte count < `capacity`, `out[count]` is also set to '\0'.
 *     0 : valid inputs, no speech recognized (`out[0] = '\0'` if writable).
 *    -1 : invalid argument (NULL/empty path, NULL out, capacity == 0 or > INT32_MAX).
 *    -2 : model or sibling silero_vad.onnx missing, non-regular, or exceeds size bound.
 *    -3 : tinyasr version mismatch, tinyasr_load_file failure, or file session failure.
 *    -4 : WAV missing, non-regular, or exceeds size bound.
 *    -5 : invalid/unsupported WAV format (requires 16 kHz mono signed 16-bit PCM).
 *    -6 : AudioToolbox read error or audio exceeds max frame bound.
 *    -7 : malformed JSON output from tinyasr_file_next.
 *    -8 : decoded UTF-8 transcript exceeds `capacity` (or INT32_MAX).
 */

#if !__has_feature(objc_arc)
#error "native/asr.m must be compiled with -fobjc-arc"
#endif

#include "tinyflow.h"
#include "tinyasr.h"

#import <AudioToolbox/AudioToolbox.h>
#import <Foundation/Foundation.h>

#include <limits.h>
#include <stdint.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/sysctl.h>

enum {
    TF_ASR_ERR_INVALID_ARG      = -1,
    TF_ASR_ERR_MODEL_OPEN       = -2,
    TF_ASR_ERR_MODEL_LOAD       = -3,
    TF_ASR_ERR_WAV_OPEN         = -4,
    TF_ASR_ERR_WAV_FORMAT       = -5,
    TF_ASR_ERR_WAV_READ         = -6,
    TF_ASR_ERR_OUTPUT_PARSE     = -7,
    TF_ASR_ERR_OUTPUT_TOO_SMALL = -8,
};

#define TF_MIN_TINYASR_VERSION  10u
#define TF_MAX_ASR_BYTES        (128ull * 1024ull * 1024ull)
#define TF_MAX_VAD_BYTES        (16ull * 1024ull * 1024ull)
#define TF_MAX_WAV_BYTES        (64ull * 1024ull * 1024ull)
#define TF_MAX_WAV_FRAMES       (16000ull * 60ull * 35ull)
#define TF_MAX_JSON_BYTES       (1u * 1024u * 1024u)
#define TF_MAX_JSON_PIECES      100000u
#define TF_PCM_CHUNK_FRAMES     4096u
#define TF_ASR_SAMPLE_RATE      16000.0
#define TF_MAX_THREADS          4u

static uint32_t tf_perf_threads(void) {
    int pcores = 0;
    size_t sz = sizeof(pcores);
    if (sysctlbyname("hw.perflevel0.physicalcpu", &pcores, &sz, NULL, 0) == 0 && pcores > 0) {
        uint32_t n = (uint32_t)pcores;
        return n > TF_MAX_THREADS ? TF_MAX_THREADS : n;
    }
    return 1u;
}

static int check_regular_file(const char *path, uint64_t max_bytes) {
    struct stat st;
    if (path == NULL || path[0] == '\0' || stat(path, &st) != 0 || !S_ISREG(st.st_mode)) {
        return -1;
    }
    if (st.st_size < 0 || (uint64_t)st.st_size > max_bytes) {
        return -1;
    }
    return 0;
}

static int append_words_json(const char *json, NSMutableString *transcript, size_t max_utf8_bytes) {
    size_t len = strnlen(json, TF_MAX_JSON_BYTES + 1u);
    if (len > TF_MAX_JSON_BYTES) {
        return TF_ASR_ERR_OUTPUT_PARSE;
    }
    NSData *data = [NSData dataWithBytesNoCopy:(void *)json length:len freeWhenDone:NO];
    NSError *err = nil;
    id parsed = [NSJSONSerialization JSONObjectWithData:data options:0 error:&err];
    if (parsed == nil || ![parsed isKindOfClass:[NSArray class]]) {
        return TF_ASR_ERR_OUTPUT_PARSE;
    }

    for (id item in (NSArray *)parsed) {
        if (![item isKindOfClass:[NSDictionary class]]) {
            return TF_ASR_ERR_OUTPUT_PARSE;
        }
        id rawText = ((NSDictionary *)item)[@"text"];
        if (rawText == nil) {
            continue;
        }
        if (![rawText isKindOfClass:[NSString class]]) {
            return TF_ASR_ERR_OUTPUT_PARSE;
        }
        NSString *word = (NSString *)rawText;
        if (word.length == 0) {
            continue;
        }
        id rawJoin = ((NSDictionary *)item)[@"join"];
        BOOL join = [rawJoin isKindOfClass:[NSNumber class]] ? [rawJoin boolValue] : NO;
        if (transcript.length > 0 && !join &&
            ![transcript hasSuffix:@"\n"] && ![word hasPrefix:@"\n"]) {
            [transcript appendString:@" "];
        }
        [transcript appendString:word];
        if ([transcript lengthOfBytesUsingEncoding:NSUTF8StringEncoding] > max_utf8_bytes) {
            return TF_ASR_ERR_OUTPUT_TOO_SMALL;
        }
    }
    return 0;
}

static int drain_file(tinyasr_file *f, NSMutableString *transcript, size_t max_utf8_bytes) {
    for (uint32_t i = 0; i < TF_MAX_JSON_PIECES; ++i) {
        const char *json = tinyasr_file_next(f);
        if (json == NULL) {
            return 0;
        }
        int rc = append_words_json(json, transcript, max_utf8_bytes);
        if (rc != 0) {
            return rc;
        }
    }
    return TF_ASR_ERR_OUTPUT_PARSE;
}

int32_t tf_asr_transcribe(const char *model_path, const char *wav_path,
                          uint8_t *out, size_t capacity) {
    if (out != NULL && capacity > 0u) {
        out[0] = '\0';
    }
    if (model_path == NULL || model_path[0] == '\0' ||
        wav_path == NULL || wav_path[0] == '\0' ||
        out == NULL || capacity == 0u || capacity > (size_t)INT32_MAX) {
        return TF_ASR_ERR_INVALID_ARG;
    }

    @autoreleasepool {
        if (check_regular_file(model_path, TF_MAX_ASR_BYTES) != 0) {
            return TF_ASR_ERR_MODEL_OPEN;
        }
        if (check_regular_file(wav_path, TF_MAX_WAV_BYTES) != 0) {
            return TF_ASR_ERR_WAV_OPEN;
        }

        NSFileManager *fm = [NSFileManager defaultManager];
        NSString *modelStr = [fm stringWithFileSystemRepresentation:model_path length:strlen(model_path)];
        NSString *wavStr = [fm stringWithFileSystemRepresentation:wav_path length:strlen(wav_path)];
        if (modelStr == nil || wavStr == nil) {
            return TF_ASR_ERR_INVALID_ARG;
        }

        NSURL *modelURL = [NSURL fileURLWithPath:modelStr isDirectory:NO];
        __attribute__((objc_precise_lifetime)) NSURL *vadURL =
            [[modelURL URLByDeletingLastPathComponent]
             URLByAppendingPathComponent:@"silero_vad.onnx" isDirectory:NO];
        const char *vad_path = [vadURL fileSystemRepresentation];
        if (check_regular_file(vad_path, TF_MAX_VAD_BYTES) != 0) {
            return TF_ASR_ERR_MODEL_OPEN;
        }

        NSURL *wavURL = [NSURL fileURLWithPath:wavStr isDirectory:NO];
        ExtAudioFileRef audioFile = NULL;
        OSStatus status = ExtAudioFileOpenURL((__bridge CFURLRef)wavURL, &audioFile);
        if (status != noErr || audioFile == NULL) {
            return TF_ASR_ERR_WAV_FORMAT;
        }

        int32_t result = 0;
        tinyasr_models *models = NULL;
        tinyasr_file *file = NULL;
        NSMutableString *transcript = nil;
        NSString *trimmed = nil;

        AudioStreamBasicDescription fileFmt;
        memset(&fileFmt, 0, sizeof(fileFmt));
        UInt32 propSize = sizeof(fileFmt);
        status = ExtAudioFileGetProperty(audioFile, kExtAudioFileProperty_FileDataFormat,
                                         &propSize, &fileFmt);
        if (status != noErr ||
            fileFmt.mFormatID != kAudioFormatLinearPCM ||
            fileFmt.mSampleRate != TF_ASR_SAMPLE_RATE ||
            fileFmt.mChannelsPerFrame != 1u ||
            fileFmt.mBitsPerChannel != 16u ||
            (fileFmt.mFormatFlags & kAudioFormatFlagIsFloat) != 0u ||
            (fileFmt.mFormatFlags & kAudioFormatFlagIsSignedInteger) == 0u ||
            fileFmt.mBytesPerFrame != 2u) {
            result = TF_ASR_ERR_WAV_FORMAT;
            goto cleanup;
        }

        SInt64 frameCount = 0;
        propSize = sizeof(frameCount);
        status = ExtAudioFileGetProperty(audioFile, kExtAudioFileProperty_FileLengthFrames,
                                         &propSize, &frameCount);
        if (status != noErr || frameCount < 0 || (uint64_t)frameCount > TF_MAX_WAV_FRAMES) {
            result = TF_ASR_ERR_WAV_FORMAT;
            goto cleanup;
        }
        if (frameCount == 0) {
            result = 0;
            goto cleanup;
        }

        AudioStreamBasicDescription clientFmt;
        memset(&clientFmt, 0, sizeof(clientFmt));
        clientFmt.mSampleRate = TF_ASR_SAMPLE_RATE;
        clientFmt.mFormatID = kAudioFormatLinearPCM;
        clientFmt.mFormatFlags = kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked;
        clientFmt.mBytesPerPacket = sizeof(float);
        clientFmt.mFramesPerPacket = 1u;
        clientFmt.mBytesPerFrame = sizeof(float);
        clientFmt.mChannelsPerFrame = 1u;
        clientFmt.mBitsPerChannel = 32u;
        status = ExtAudioFileSetProperty(audioFile, kExtAudioFileProperty_ClientDataFormat,
                                         sizeof(clientFmt), &clientFmt);
        if (status != noErr) {
            result = TF_ASR_ERR_WAV_FORMAT;
            goto cleanup;
        }

        if (tinyasr_version() < TF_MIN_TINYASR_VERSION) {
            result = TF_ASR_ERR_MODEL_LOAD;
            goto cleanup;
        }

        char err[256];
        err[0] = '\0';
        models = tinyasr_load_file(model_path, vad_path, err, sizeof(err));
        if (models == NULL) {
            result = TF_ASR_ERR_MODEL_LOAD;
            goto cleanup;
        }
        tinyasr_set_threads(models, tf_perf_threads());

        err[0] = '\0';
        file = tinyasr_file_new(models, "en", 0u, err, sizeof(err));
        if (file == NULL) {
            result = TF_ASR_ERR_MODEL_LOAD;
            goto cleanup;
        }

        transcript = [NSMutableString string];
        float pcm[TF_PCM_CHUNK_FRAMES];
        uint64_t totalRead = 0u;
        /* Allow slight headroom for leading/trailing whitespace before final trim. */
        size_t maxStreamingBytes = capacity < ((size_t)INT32_MAX - 1024u)
                                   ? capacity + 1024u
                                   : (size_t)INT32_MAX;

        for (;;) {
            UInt32 ioFrames = TF_PCM_CHUNK_FRAMES;
            AudioBufferList abl;
            abl.mNumberBuffers = 1u;
            abl.mBuffers[0].mNumberChannels = 1u;
            abl.mBuffers[0].mDataByteSize = ioFrames * sizeof(float);
            abl.mBuffers[0].mData = pcm;

            status = ExtAudioFileRead(audioFile, &ioFrames, &abl);
            if (status != noErr) {
                result = TF_ASR_ERR_WAV_READ;
                goto cleanup;
            }
            if (ioFrames == 0u) {
                break;
            }
            totalRead += (uint64_t)ioFrames;
            if (totalRead > TF_MAX_WAV_FRAMES) {
                result = TF_ASR_ERR_WAV_READ;
                goto cleanup;
            }

            tinyasr_file_push(file, pcm, (size_t)ioFrames);
            int rc = drain_file(file, transcript, maxStreamingBytes);
            if (rc != 0) {
                result = rc;
                goto cleanup;
            }
        }

        tinyasr_file_finish(file);
        int rc = drain_file(file, transcript, maxStreamingBytes);
        if (rc != 0) {
            result = rc;
            goto cleanup;
        }

        trimmed = [transcript stringByTrimmingCharactersInSet:
                   [NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (trimmed.length == 0) {
            result = 0;
            goto cleanup;
        }

        size_t utf8Len = [trimmed lengthOfBytesUsingEncoding:NSUTF8StringEncoding];
        if (utf8Len > capacity || utf8Len > (size_t)INT32_MAX) {
            result = TF_ASR_ERR_OUTPUT_TOO_SMALL;
            goto cleanup;
        }

        NSUInteger used = 0;
        BOOL ok = [trimmed getBytes:out
                          maxLength:capacity
                         usedLength:&used
                           encoding:NSUTF8StringEncoding
                            options:0
                              range:NSMakeRange(0, trimmed.length)
                     remainingRange:NULL];
        if (!ok || used > capacity || used > (size_t)INT32_MAX) {
            result = TF_ASR_ERR_OUTPUT_TOO_SMALL;
            goto cleanup;
        }
        if (used < capacity) {
            out[used] = '\0';
        }
        result = (int32_t)used;

    cleanup:
        if (result < 0 && capacity > 0u) {
            out[0] = '\0';
        }
        tinyasr_file_free(file);
        tinyasr_free(models);
        ExtAudioFileDispose(audioFile);
        return result;
    }
}
