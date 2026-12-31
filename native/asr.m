/*
 * TinyFlow synchronous TinyASR Objective-C adapter.
 *
 * Build flags: -fobjc-arc -framework Foundation -framework AudioToolbox
 *              (plus tinyasr native-static-libs, see scripts/fetch-tinyasr.sh)
 *
 * Expects:
 *   - model_path: Uncompressed TinyASR .tzf file, using the app's bundled Silero VAD.
 *                 Standalone callers may provide a sibling `silero_vad.onnx`.
 *   - language:   A TinyASR language or script code supported by the selected model.
 *   - context:    Optional generic UTF-8 text forwarded to tinyasr_file_set_context().
 *   - samples:    16 kHz mono Float32 PCM (in [-1, 1]) for tf_asr_transcribe_pcm().
 *   - wav_path:   Regular RIFF/WAVE file, 16 kHz, mono, signed 16-bit PCM.
 *
 * Threading & lifetime:
 *   - Blocking calls intended to run on the serial recognition queue.
 *   - Reuses one loaded tinyasr_models instance per (model_path, vad_path, file stat)
 *     guarded by a mutex so concurrent callers remain safe.
 *   - Idle models are freed automatically after TF_MODEL_IDLE_TTL_SECONDS.
 *   - Uses up to 4 Apple Silicon performance cores via tinyasr_set_threads().
 *
 * tf_asr_preload() warms the shared model cache without creating a file session
 * or decoding audio. It validates the same model/VAD paths as transcription,
 * acquires the model under the same mutex/stat rules, and schedules the same
 * 180 s idle eviction. Safe to call repeatedly or concurrently.
 *
 * Return codes for tf_asr_preload():
 *     0 : model loaded or already cached.
 *    -1 : invalid argument (NULL/empty model path).
 *    -2 : model or Silero VAD missing, non-regular, or exceeds size bound.
 *    -3 : tinyasr version mismatch or tinyasr_load_file failure.
 *
 * Return codes for tf_asr_transcribe() and tf_asr_transcribe_pcm():
 *   > 0 : exact UTF-8 byte count written to `out` (not counting optional NUL).
 *         If byte count < `capacity`, `out[count]` is also set to '\0'.
 *     0 : valid inputs, no speech recognized (`out[0] = '\0'` if writable).
 *    -1 : invalid argument (NULL/empty path, unsupported language, NULL out,
 *         invalid capacity, NULL samples with sample_count > 0, oversized context).
 *    -2 : model or Silero VAD missing, non-regular, or exceeds size bound.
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
#include "tinyflow-ui.h"
#include "tinyasr.h"

#import <AudioToolbox/AudioToolbox.h>
#import <Foundation/Foundation.h>

#include <limits.h>
#include <math.h>
#include <pthread.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/sysctl.h>
#include <time.h>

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

#define TF_MIN_TINYASR_VERSION    10u
#define TF_MAX_ASR_BYTES          (128ull * 1024ull * 1024ull)
#define TF_MAX_VAD_BYTES          (16ull * 1024ull * 1024ull)
#define TF_MAX_WAV_BYTES          (64ull * 1024ull * 1024ull)
#define TF_MAX_WAV_FRAMES         (16000ull * 60ull * 35ull)
#define TF_MAX_CONTEXT_BYTES      (64u * 1024u)
#define TF_MAX_JSON_BYTES         (1u * 1024u * 1024u)
#define TF_MAX_JSON_PIECES        100000u
#define TF_MAX_STREAM_TEXT_BYTES  (1u * 1024u * 1024u)
#define TF_PCM_CHUNK_FRAMES       4096u
#define TF_ASR_SAMPLE_RATE        16000.0
#define TF_MAX_THREADS            4u
/* Measured on en.bin (en/ru/uk): 300 ms start/end zero padding recovers clipped
 * short utterances ("Testing.") and leading words in ru/uk without extra copies. */
#define TF_PAD_FRAMES             4800u
#define TF_MODEL_IDLE_TTL_SECONDS 180ull

static const float kTFZeroPad[TF_PAD_FRAMES];

typedef struct {
    dev_t dev;
    ino_t ino;
    off_t size;
    struct timespec mtime;
} tf_file_sig;

static pthread_mutex_t gModelMutex = PTHREAD_MUTEX_INITIALIZER;
static tinyasr_models *gCachedModel = NULL;
static char *gCachedModelPath = NULL;
static char *gCachedVadPath = NULL;
static tf_file_sig gCachedModelSig;
static tf_file_sig gCachedVadSig;
static double gEvictDeadlineSec = 0.0;
static dispatch_queue_t gEvictQueue = nil;
static dispatch_source_t gEvictTimer = nil;
static size_t gActiveStreamCount = 0;

typedef struct tf_asr_stream {
    void *state;
    struct tf_asr_stream *next;
} tf_asr_stream;

static tf_asr_stream *gStreamHead = NULL;

@interface _TFAsrStreamState : NSObject
@property (nonatomic, assign) tinyasr_session *session;
@property (nonatomic, strong) NSMutableString *committed;
@property (nonatomic, strong) NSMutableString *partial;
@property (nonatomic, copy, nullable) TFAsrStreamUpdate onUpdate;
@property (nonatomic, assign) BOOL finished;
@property (nonatomic, assign) BOOL activeCounted;
@end

@implementation _TFAsrStreamState
@end

static void cancel_model_eviction_locked(void);

static double tf_monotonic_sec(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (double)ts.tv_sec + (double)ts.tv_nsec * 1e-9;
}

static uint32_t tf_perf_threads(void) {
    int pcores = 0;
    size_t sz = sizeof(pcores);
    if (sysctlbyname("hw.perflevel0.physicalcpu", &pcores, &sz, NULL, 0) == 0 && pcores > 0) {
        uint32_t n = (uint32_t)pcores;
        return n > TF_MAX_THREADS ? TF_MAX_THREADS : n;
    }
    return 1u;
}

static int check_regular_file_sig(const char *path, uint64_t max_bytes, tf_file_sig *out_sig) {
    struct stat st;
    if (path == NULL || path[0] == '\0' || stat(path, &st) != 0 || !S_ISREG(st.st_mode)) {
        return -1;
    }
    if (st.st_size < 0 || (uint64_t)st.st_size > max_bytes) {
        return -1;
    }
    if (out_sig != NULL) {
        out_sig->dev = st.st_dev;
        out_sig->ino = st.st_ino;
        out_sig->size = st.st_size;
        out_sig->mtime = st.st_mtimespec;
    }
    return 0;
}

static int file_sig_equal(const tf_file_sig *a, const tf_file_sig *b) {
    return a->dev == b->dev &&
           a->ino == b->ino &&
           a->size == b->size &&
           a->mtime.tv_sec == b->mtime.tv_sec &&
           a->mtime.tv_nsec == b->mtime.tv_nsec;
}

static void free_cached_model_locked(void) {
    if (gCachedModel != NULL) {
        tinyasr_free(gCachedModel);
        gCachedModel = NULL;
    }
    free(gCachedModelPath);
    gCachedModelPath = NULL;
    free(gCachedVadPath);
    gCachedVadPath = NULL;
    memset(&gCachedModelSig, 0, sizeof(gCachedModelSig));
    memset(&gCachedVadSig, 0, sizeof(gCachedVadSig));
    gEvictDeadlineSec = 0.0;
}

static void schedule_model_eviction_locked(void) {
    if (gCachedModel == NULL) {
        return;
    }
    if (gActiveStreamCount > 0) {
        cancel_model_eviction_locked();
        return;
    }
    gEvictDeadlineSec = tf_monotonic_sec() + (double)TF_MODEL_IDLE_TTL_SECONDS;
    if (gEvictQueue == nil) {
        gEvictQueue = dispatch_queue_create("com.tinyflow.asr.evict", DISPATCH_QUEUE_SERIAL);
    }
    if (gEvictTimer == nil) {
        gEvictTimer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, gEvictQueue);
        if (gEvictTimer == nil) {
            return;
        }
        dispatch_source_set_event_handler(gEvictTimer, ^{
            pthread_mutex_lock(&gModelMutex);
            if (gCachedModel != NULL && gActiveStreamCount == 0 && gEvictDeadlineSec > 0.0 &&
                tf_monotonic_sec() >= gEvictDeadlineSec) {
                free_cached_model_locked();
            }
            pthread_mutex_unlock(&gModelMutex);
        });
        dispatch_source_set_timer(
            gEvictTimer,
            dispatch_time(DISPATCH_TIME_NOW, (int64_t)(TF_MODEL_IDLE_TTL_SECONDS * NSEC_PER_SEC)),
            DISPATCH_TIME_FOREVER,
            (uint64_t)(5ull * NSEC_PER_SEC)
        );
        dispatch_resume(gEvictTimer);
        return;
    }
    dispatch_source_set_timer(
        gEvictTimer,
        dispatch_time(DISPATCH_TIME_NOW, (int64_t)(TF_MODEL_IDLE_TTL_SECONDS * NSEC_PER_SEC)),
        DISPATCH_TIME_FOREVER,
        (uint64_t)(5ull * NSEC_PER_SEC)
    );
}

static void cancel_model_eviction_locked(void) {
    gEvictDeadlineSec = 0.0;
    if (gEvictTimer != nil) {
        dispatch_source_set_timer(gEvictTimer, DISPATCH_TIME_FOREVER, DISPATCH_TIME_FOREVER, 0);
    }
}

static tinyasr_models *acquire_model_locked(const char *model_path,
                                            const char *vad_path,
                                            const tf_file_sig *model_sig,
                                            const tf_file_sig *vad_sig) {
    if (tinyasr_version() < TF_MIN_TINYASR_VERSION) {
        return NULL;
    }

    if (gCachedModel != NULL &&
        gCachedModelPath != NULL && gCachedVadPath != NULL &&
        strcmp(gCachedModelPath, model_path) == 0 &&
        strcmp(gCachedVadPath, vad_path) == 0 &&
        file_sig_equal(&gCachedModelSig, model_sig) &&
        file_sig_equal(&gCachedVadSig, vad_sig)) {
        cancel_model_eviction_locked();
        return gCachedModel;
    }

    if (gActiveStreamCount > 0) {
        /* A live stream owns the cached model; never free it out from under the session. */
        return NULL;
    }

    cancel_model_eviction_locked();
    free_cached_model_locked();

    char err[256];
    err[0] = '\0';
    tinyasr_models *models = tinyasr_load_file(model_path, vad_path, err, sizeof(err));
    if (models == NULL) {
        return NULL;
    }
    tinyasr_set_threads(models, tf_perf_threads());

    char *model_copy = strdup(model_path);
    char *vad_copy = strdup(vad_path);
    if (model_copy == NULL || vad_copy == NULL) {
        free(model_copy);
        free(vad_copy);
        tinyasr_free(models);
        return NULL;
    }

    gCachedModel = models;
    gCachedModelPath = model_copy;
    gCachedVadPath = vad_copy;
    gCachedModelSig = *model_sig;
    gCachedVadSig = *vad_sig;
    return gCachedModel;
}

static int context_has_non_whitespace(const char *context, size_t len) {
    for (size_t i = 0; i < len; ++i) {
        unsigned char ch = (unsigned char)context[i];
        if (ch > ' ' || (ch != ' ' && ch != '\t' && ch != '\n' && ch != '\r' && ch != '\f' && ch != '\v')) {
            return 1;
        }
    }
    return 0;
}

static int append_word_array(NSArray *items, NSMutableString *transcript, size_t max_utf8_bytes) {
    if (![items isKindOfClass:[NSArray class]]) {
        return TF_ASR_ERR_OUTPUT_PARSE;
    }
    for (id item in items) {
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
    return append_word_array((NSArray *)parsed, transcript, max_utf8_bytes);
}

static int apply_stream_events_json(const char *json,
                                    NSMutableString *committed,
                                    NSMutableString *partial,
                                    size_t max_utf8_bytes) {
    if (json == NULL) {
        return 0;
    }
    size_t len = strnlen(json, TF_MAX_JSON_BYTES + 1u);
    if (len > TF_MAX_JSON_BYTES) {
        return TF_ASR_ERR_OUTPUT_PARSE;
    }
    if (len == 0u) {
        return 0;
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
        NSDictionary *event = (NSDictionary *)item;
        id rawType = event[@"type"];
        if (![rawType isKindOfClass:[NSString class]]) {
            return TF_ASR_ERR_OUTPUT_PARSE;
        }
        NSString *type = (NSString *)rawType;
        if ([type isEqualToString:@"commit"]) {
            id words = event[@"words"];
            if (![words isKindOfClass:[NSArray class]]) {
                return TF_ASR_ERR_OUTPUT_PARSE;
            }
            int rc = append_word_array((NSArray *)words, committed, max_utf8_bytes);
            if (rc != 0) {
                return rc;
            }
        } else if ([type isEqualToString:@"replace"]) {
            id words = event[@"words"];
            if (![words isKindOfClass:[NSArray class]]) {
                return TF_ASR_ERR_OUTPUT_PARSE;
            }
            NSMutableString *replacement = [NSMutableString string];
            int rc = append_word_array((NSArray *)words, replacement, max_utf8_bytes);
            if (rc != 0) {
                return rc;
            }
            [committed setString:replacement];
        } else if ([type isEqualToString:@"partial"]) {
            NSMutableString *nextPartial = [NSMutableString string];
            id open = event[@"open"];
            id tail = event[@"tail"];
            if (open != nil) {
                if (![open isKindOfClass:[NSArray class]]) {
                    return TF_ASR_ERR_OUTPUT_PARSE;
                }
                int rc = append_word_array((NSArray *)open, nextPartial, max_utf8_bytes);
                if (rc != 0) {
                    return rc;
                }
            }
            if (tail != nil) {
                if (![tail isKindOfClass:[NSArray class]]) {
                    return TF_ASR_ERR_OUTPUT_PARSE;
                }
                int rc = append_word_array((NSArray *)tail, nextPartial, max_utf8_bytes);
                if (rc != 0) {
                    return rc;
                }
            }
            [partial setString:nextPartial];
        } else if ([type isEqualToString:@"eou"]) {
            /* End-of-turn metadata does not change displayed text. */
        } else {
            /* Ignore unknown future event types safely. */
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

static int push_sanitized_chunk(tinyasr_file *file,
                                const float *chunk,
                                size_t count,
                                NSMutableString *transcript,
                                size_t max_streaming_bytes) {
    for (size_t i = 0; i < count; ++i) {
        if (!isfinite(chunk[i])) {
            float clean[TF_PCM_CHUNK_FRAMES];
            size_t copy_count = count <= TF_PCM_CHUNK_FRAMES ? count : TF_PCM_CHUNK_FRAMES;
            for (size_t j = 0; j < copy_count; ++j) {
                clean[j] = isfinite(chunk[j]) ? chunk[j] : 0.0f;
            }
            tinyasr_file_push(file, clean, copy_count);
            return drain_file(file, transcript, max_streaming_bytes);
        }
    }
    tinyasr_file_push(file, chunk, count);
    return drain_file(file, transcript, max_streaming_bytes);
}

static int32_t write_trimmed_transcript(NSMutableString *transcript, uint8_t *out, size_t capacity) {
    NSString *trimmed = [transcript stringByTrimmingCharactersInSet:
                         [NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (trimmed.length == 0) {
        return 0;
    }

    size_t utf8Len = [trimmed lengthOfBytesUsingEncoding:NSUTF8StringEncoding];
    if (utf8Len > capacity || utf8Len > (size_t)INT32_MAX) {
        return TF_ASR_ERR_OUTPUT_TOO_SMALL;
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
        return TF_ASR_ERR_OUTPUT_TOO_SMALL;
    }
    if (used < capacity) {
        out[used] = '\0';
    }
    return (int32_t)used;
}

static int resolve_model_paths(const char *model_path,
                               NSString **outVadPath,
                               tf_file_sig *outModelSig,
                               tf_file_sig *outVadSig) {
    if (check_regular_file_sig(model_path, TF_MAX_ASR_BYTES, outModelSig) != 0) {
        return TF_ASR_ERR_MODEL_OPEN;
    }

    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *modelStr = [fm stringWithFileSystemRepresentation:model_path length:strlen(model_path)];
    if (modelStr == nil) {
        return TF_ASR_ERR_INVALID_ARG;
    }

    NSURL *vadURL = [NSBundle.mainBundle URLForResource:@"silero_vad" withExtension:@"onnx"];
    if (vadURL == nil) {
        NSURL *modelURL = [NSURL fileURLWithPath:modelStr isDirectory:NO];
        vadURL = [modelURL.URLByDeletingLastPathComponent
                  URLByAppendingPathComponent:@"silero_vad.onnx" isDirectory:NO];
    }
    NSString *vadStr = vadURL.path;
    if (vadStr.length == 0) {
        return TF_ASR_ERR_MODEL_OPEN;
    }
    const char *vad_path = [vadStr fileSystemRepresentation];
    if (check_regular_file_sig(vad_path, TF_MAX_VAD_BYTES, outVadSig) != 0) {
        return TF_ASR_ERR_MODEL_OPEN;
    }
    if (outVadPath != NULL) {
        *outVadPath = vadStr;
    }
    return 0;
}

static size_t streaming_byte_limit(size_t capacity) {
    /* Allow slight headroom for leading/trailing whitespace before final trim. */
    return capacity < ((size_t)INT32_MAX - 1024u)
        ? capacity + 1024u
        : (size_t)INT32_MAX;
}

static tinyasr_file *open_file_session(tinyasr_models *models,
                                       const char *language,
                                       const char * _Nullable context) {
    char err[256];
    err[0] = '\0';
    tinyasr_file *file = tinyasr_file_new(models, language, 0u, err, sizeof(err));
    if (file == NULL) {
        return NULL;
    }
    if (context != NULL) {
        size_t ctx_len = strnlen(context, TF_MAX_CONTEXT_BYTES + 1u);
        if (ctx_len > 0u && ctx_len <= TF_MAX_CONTEXT_BYTES && context_has_non_whitespace(context, ctx_len)) {
            tinyasr_file_set_context(file, context, NULL, NULL, 0.0f);
        }
    }
    return file;
}

typedef int (^tf_pcm_feeder)(tinyasr_file *file,
                             NSMutableString *transcript,
                             size_t max_streaming_bytes);

static int32_t tf_asr_run_with_cache(const char *model_path,
                                     const char *vad_path,
                                     const tf_file_sig *model_sig,
                                     const tf_file_sig *vad_sig,
                                     const char *language,
                                     const char * _Nullable context,
                                     uint8_t *out,
                                     size_t capacity,
                                     tf_pcm_feeder feeder) {
    int32_t result = 0;
    tinyasr_file *file = NULL;
    NSMutableString *transcript = nil;

    pthread_mutex_lock(&gModelMutex);

    tinyasr_models *models = acquire_model_locked(model_path, vad_path, model_sig, vad_sig);
    if (models == NULL) {
        result = TF_ASR_ERR_MODEL_LOAD;
        goto cleanup;
    }

    file = open_file_session(models, language, context);
    if (file == NULL) {
        result = TF_ASR_ERR_MODEL_LOAD;
        goto cleanup;
    }

    transcript = [NSMutableString string];
    size_t maxStreamingBytes = streaming_byte_limit(capacity);

    tinyasr_file_push(file, kTFZeroPad, TF_PAD_FRAMES);
    int rc = drain_file(file, transcript, maxStreamingBytes);
    if (rc != 0) {
        result = rc;
        goto cleanup;
    }

    rc = feeder(file, transcript, maxStreamingBytes);
    if (rc != 0) {
        result = rc;
        goto cleanup;
    }

    tinyasr_file_push(file, kTFZeroPad, TF_PAD_FRAMES);
    rc = drain_file(file, transcript, maxStreamingBytes);
    if (rc != 0) {
        result = rc;
        goto cleanup;
    }

    tinyasr_file_finish(file);
    rc = drain_file(file, transcript, maxStreamingBytes);
    if (rc != 0) {
        result = rc;
        goto cleanup;
    }

    result = write_trimmed_transcript(transcript, out, capacity);

cleanup:
    if (result < 0 && capacity > 0u) {
        out[0] = '\0';
    }
    tinyasr_file_free(file);
    schedule_model_eviction_locked();
    pthread_mutex_unlock(&gModelMutex);
    return result;
}

int32_t tf_asr_preload(const char *model_path) {
    if (model_path == NULL || model_path[0] == '\0') {
        return TF_ASR_ERR_INVALID_ARG;
    }

    @autoreleasepool {
        NSString *vadStr = nil;
        tf_file_sig modelSig;
        tf_file_sig vadSig;
        int pathRC = resolve_model_paths(model_path, &vadStr, &modelSig, &vadSig);
        if (pathRC != 0) {
            return pathRC;
        }

        const char *vad_path = [vadStr fileSystemRepresentation];
        pthread_mutex_lock(&gModelMutex);
        tinyasr_models *models = acquire_model_locked(model_path,
                                                      vad_path,
                                                      &modelSig,
                                                      &vadSig);
        if (models == NULL) {
            pthread_mutex_unlock(&gModelMutex);
            return TF_ASR_ERR_MODEL_LOAD;
        }
        schedule_model_eviction_locked();
        pthread_mutex_unlock(&gModelMutex);
        return 0;
    }
}

int32_t tf_asr_transcribe_pcm(const char *model_path,
                              const char *language,
                              const char * _Nullable context,
                              const float *samples,
                              size_t sample_count,
                              uint8_t *out,
                              size_t capacity) {
    if (out != NULL && capacity > 0u) {
        out[0] = '\0';
    }
    if (model_path == NULL || model_path[0] == '\0' ||
        language == NULL || language[0] == '\0' || strnlen(language, 64) == 64 ||
        out == NULL || capacity == 0u || capacity > (size_t)INT32_MAX) {
        return TF_ASR_ERR_INVALID_ARG;
    }
    if (sample_count > 0u && samples == NULL) {
        return TF_ASR_ERR_INVALID_ARG;
    }
    if (sample_count > TF_MAX_WAV_FRAMES) {
        return TF_ASR_ERR_WAV_READ;
    }
    if (context != NULL && strnlen(context, TF_MAX_CONTEXT_BYTES + 1u) > TF_MAX_CONTEXT_BYTES) {
        return TF_ASR_ERR_INVALID_ARG;
    }

    @autoreleasepool {
        NSString *vadStr = nil;
        tf_file_sig modelSig;
        tf_file_sig vadSig;
        int pathRC = resolve_model_paths(model_path, &vadStr, &modelSig, &vadSig);
        if (pathRC != 0) {
            return pathRC;
        }
        if (sample_count == 0u) {
            return 0;
        }

        const char *vad_path = [vadStr fileSystemRepresentation];
        return tf_asr_run_with_cache(model_path,
                                     vad_path,
                                     &modelSig,
                                     &vadSig,
                                     language,
                                     context,
                                     out,
                                     capacity,
                                     ^int(tinyasr_file *file,
                                          NSMutableString *transcript,
                                          size_t maxStreamingBytes) {
            size_t offset = 0u;
            while (offset < sample_count) {
                size_t remaining = sample_count - offset;
                size_t chunk = remaining < TF_PCM_CHUNK_FRAMES ? remaining : TF_PCM_CHUNK_FRAMES;
                int rc = push_sanitized_chunk(file, samples + offset, chunk, transcript, maxStreamingBytes);
                if (rc != 0) {
                    return rc;
                }
                offset += chunk;
            }
            return 0;
        });
    }
}

int32_t tf_asr_transcribe(const char *model_path,
                          const char *wav_path,
                          uint8_t *out,
                          size_t capacity) {
    if (out != NULL && capacity > 0u) {
        out[0] = '\0';
    }
    if (model_path == NULL || model_path[0] == '\0' ||
        wav_path == NULL || wav_path[0] == '\0' ||
        out == NULL || capacity == 0u || capacity > (size_t)INT32_MAX) {
        return TF_ASR_ERR_INVALID_ARG;
    }

    @autoreleasepool {
        NSString *vadStr = nil;
        tf_file_sig modelSig;
        tf_file_sig vadSig;
        int pathRC = resolve_model_paths(model_path, &vadStr, &modelSig, &vadSig);
        if (pathRC != 0) {
            return pathRC;
        }

        if (check_regular_file_sig(wav_path, TF_MAX_WAV_BYTES, NULL) != 0) {
            return TF_ASR_ERR_WAV_OPEN;
        }

        NSFileManager *fm = [NSFileManager defaultManager];
        NSString *wavStr = [fm stringWithFileSystemRepresentation:wav_path length:strlen(wav_path)];
        if (wavStr == nil) {
            return TF_ASR_ERR_INVALID_ARG;
        }

        NSURL *wavURL = [NSURL fileURLWithPath:wavStr isDirectory:NO];
        ExtAudioFileRef audioFile = NULL;
        OSStatus status = ExtAudioFileOpenURL((__bridge CFURLRef)wavURL, &audioFile);
        if (status != noErr || audioFile == NULL) {
            return TF_ASR_ERR_WAV_FORMAT;
        }

        int32_t result = 0;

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
            ExtAudioFileDispose(audioFile);
            return TF_ASR_ERR_WAV_FORMAT;
        }

        SInt64 frameCount = 0;
        propSize = sizeof(frameCount);
        status = ExtAudioFileGetProperty(audioFile, kExtAudioFileProperty_FileLengthFrames,
                                         &propSize, &frameCount);
        if (status != noErr || frameCount < 0 || (uint64_t)frameCount > TF_MAX_WAV_FRAMES) {
            ExtAudioFileDispose(audioFile);
            return TF_ASR_ERR_WAV_FORMAT;
        }
        if (frameCount == 0) {
            ExtAudioFileDispose(audioFile);
            return 0;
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
            ExtAudioFileDispose(audioFile);
            return TF_ASR_ERR_WAV_FORMAT;
        }

        const char *vad_path = [vadStr fileSystemRepresentation];
        result = tf_asr_run_with_cache(model_path,
                                       vad_path,
                                       &modelSig,
                                       &vadSig,
                                       "en",
                                       NULL,
                                       out,
                                       capacity,
                                       ^int(tinyasr_file *file,
                                            NSMutableString *transcript,
                                            size_t maxStreamingBytes) {
            float pcm[TF_PCM_CHUNK_FRAMES];
            uint64_t totalRead = 0u;

            for (;;) {
                UInt32 ioFrames = TF_PCM_CHUNK_FRAMES;
                AudioBufferList abl;
                abl.mNumberBuffers = 1u;
                abl.mBuffers[0].mNumberChannels = 1u;
                abl.mBuffers[0].mDataByteSize = ioFrames * sizeof(float);
                abl.mBuffers[0].mData = pcm;

                OSStatus readStatus = ExtAudioFileRead(audioFile, &ioFrames, &abl);
                if (readStatus != noErr) {
                    return TF_ASR_ERR_WAV_READ;
                }
                if (ioFrames == 0u) {
                    break;
                }
                totalRead += (uint64_t)ioFrames;
                if (totalRead > TF_MAX_WAV_FRAMES) {
                    return TF_ASR_ERR_WAV_READ;
                }

                int rc = push_sanitized_chunk(file, pcm, (size_t)ioFrames, transcript, maxStreamingBytes);
                if (rc != 0) {
                    return rc;
                }
            }
            return 0;
        });

        ExtAudioFileDispose(audioFile);
        return result;
    }
}

#pragma mark - Live Streaming Session

static BOOL stream_is_registered_locked(tf_asr_stream *stream) {
    for (tf_asr_stream *s = gStreamHead; s != NULL; s = s->next) {
        if (s == stream) {
            return YES;
        }
    }
    return NO;
}

static void stream_register_locked(tf_asr_stream *stream) {
    stream->next = gStreamHead;
    gStreamHead = stream;
}

static BOOL stream_unregister_locked(tf_asr_stream *stream) {
    tf_asr_stream **pp = &gStreamHead;
    while (*pp != NULL) {
        if (*pp == stream) {
            *pp = stream->next;
            return YES;
        }
        pp = &(*pp)->next;
    }
    return NO;
}

tf_asr_stream *tf_asr_stream_start(const char * _Nullable model_path,
                                   const char * _Nullable language,
                                   const char * _Nullable context,
                                   TFAsrStreamUpdate _Nullable on_update,
                                   int32_t * _Nullable out_error) {
    if (out_error != NULL) {
        *out_error = 0;
    }
    if (model_path == NULL || model_path[0] == '\0' ||
        language == NULL || language[0] == '\0' || strnlen(language, 64) == 64 ||
        (context != NULL && strnlen(context, TF_MAX_CONTEXT_BYTES + 1u) > TF_MAX_CONTEXT_BYTES)) {
        if (out_error != NULL) {
            *out_error = TF_ASR_ERR_INVALID_ARG;
        }
        return NULL;
    }

    @autoreleasepool {
        NSString *vadStr = nil;
        tf_file_sig modelSig;
        tf_file_sig vadSig;
        int pathRC = resolve_model_paths(model_path, &vadStr, &modelSig, &vadSig);
        if (pathRC != 0) {
            if (out_error != NULL) {
                *out_error = pathRC;
            }
            return NULL;
        }

        const char *vad_path = [vadStr fileSystemRepresentation];
        if (vad_path == NULL) {
            if (out_error != NULL) {
                *out_error = TF_ASR_ERR_INVALID_ARG;
            }
            return NULL;
        }

        pthread_mutex_lock(&gModelMutex);
        tinyasr_models *models = acquire_model_locked(model_path, vad_path, &modelSig, &vadSig);
        if (models == NULL) {
            schedule_model_eviction_locked();
            pthread_mutex_unlock(&gModelMutex);
            if (out_error != NULL) {
                *out_error = TF_ASR_ERR_MODEL_LOAD;
            }
            return NULL;
        }

        char err[256];
        err[0] = '\0';
        tinyasr_session *session = tinyasr_session_new(models, language, NULL, 0u, 0, err, sizeof(err));
        if (session == NULL) {
            schedule_model_eviction_locked();
            pthread_mutex_unlock(&gModelMutex);
            if (out_error != NULL) {
                *out_error = TF_ASR_ERR_MODEL_LOAD;
            }
            return NULL;
        }

        if (context != NULL) {
            size_t ctx_len = strnlen(context, TF_MAX_CONTEXT_BYTES + 1u);
            if (ctx_len > 0u && ctx_len <= TF_MAX_CONTEXT_BYTES &&
                context_has_non_whitespace(context, ctx_len)) {
                tinyasr_session_set_context(session, context, NULL, NULL, 0.0f);
            }
        }

        _TFAsrStreamState *state = [[_TFAsrStreamState alloc] init];
        state.session = session;
        state.committed = [NSMutableString string];
        state.partial = [NSMutableString string];
        state.onUpdate = on_update;
        state.finished = NO;
        state.activeCounted = YES;

        tf_asr_stream *stream = (tf_asr_stream *)calloc(1u, sizeof(tf_asr_stream));
        if (stream == NULL) {
            state.session = NULL;
            tinyasr_session_free(session);
            schedule_model_eviction_locked();
            pthread_mutex_unlock(&gModelMutex);
            if (out_error != NULL) {
                *out_error = TF_ASR_ERR_MODEL_LOAD;
            }
            return NULL;
        }
        stream->state = (__bridge_retained void *)state;
        gActiveStreamCount++;
        cancel_model_eviction_locked();
        stream_register_locked(stream);
        pthread_mutex_unlock(&gModelMutex);
        return stream;
    }
}

int32_t tf_asr_stream_push(tf_asr_stream *stream,
                           const float * _Nullable samples,
                           size_t sample_count) {
    if (stream == NULL) {
        return TF_ASR_ERR_INVALID_ARG;
    }
    if (sample_count > 0u && samples == NULL) {
        return TF_ASR_ERR_INVALID_ARG;
    }
    if (sample_count > TF_MAX_WAV_FRAMES) {
        return TF_ASR_ERR_WAV_READ;
    }

    @autoreleasepool {
        TFAsrStreamUpdate callback = nil;
        NSString *committedCopy = nil;
        NSString *partialCopy = nil;
        BOOL shouldNotify = NO;
        int32_t result = 0;

        pthread_mutex_lock(&gModelMutex);
        if (!stream_is_registered_locked(stream)) {
            pthread_mutex_unlock(&gModelMutex);
            return TF_ASR_ERR_INVALID_ARG;
        }
        _TFAsrStreamState *state = (__bridge _TFAsrStreamState *)stream->state;
        if (state == nil || state.session == NULL || state.finished) {
            pthread_mutex_unlock(&gModelMutex);
            return TF_ASR_ERR_INVALID_ARG;
        }
        if (sample_count == 0u) {
            pthread_mutex_unlock(&gModelMutex);
            return 0;
        }

        NSMutableString *newCommitted = [state.committed mutableCopy];
        NSMutableString *newPartial = [state.partial mutableCopy];
        size_t offset = 0u;
        while (offset < sample_count) {
            size_t remaining = sample_count - offset;
            size_t chunk = remaining < TF_PCM_CHUNK_FRAMES ? remaining : TF_PCM_CHUNK_FRAMES;
            const float *src = samples + offset;
            BOOL hasBad = NO;
            for (size_t i = 0u; i < chunk; ++i) {
                if (!isfinite(src[i])) {
                    hasBad = YES;
                    break;
                }
            }
            const char *json = NULL;
            if (hasBad) {
                float clean[TF_PCM_CHUNK_FRAMES];
                for (size_t i = 0u; i < chunk; ++i) {
                    clean[i] = isfinite(src[i]) ? src[i] : 0.0f;
                }
                json = tinyasr_session_push(state.session, clean, chunk);
            } else {
                json = tinyasr_session_push(state.session, src, chunk);
            }
            if (json != NULL) {
                int rc = apply_stream_events_json(json, newCommitted, newPartial, TF_MAX_STREAM_TEXT_BYTES);
                if (rc != 0) {
                    result = rc;
                    break;
                }
            }
            offset += chunk;
        }

        if (result == 0) {
            BOOL committedChanged = ![newCommitted isEqualToString:state.committed];
            BOOL partialChanged = ![newPartial isEqualToString:state.partial];
            if (committedChanged) {
                [state.committed setString:newCommitted];
            }
            if (partialChanged) {
                [state.partial setString:newPartial];
            }
            if ((committedChanged || partialChanged) && state.onUpdate != nil) {
                shouldNotify = YES;
                callback = [state.onUpdate copy];
                committedCopy = [state.committed copy];
                partialCopy = [state.partial copy];
            }
        }
        pthread_mutex_unlock(&gModelMutex);

        if (shouldNotify && callback != nil) {
            callback(committedCopy, partialCopy);
        }
        return result;
    }
}

int32_t tf_asr_stream_finish(tf_asr_stream *stream) {
    if (stream == NULL) {
        return TF_ASR_ERR_INVALID_ARG;
    }

    @autoreleasepool {
        TFAsrStreamUpdate callback = nil;
        NSString *committedCopy = nil;
        BOOL shouldNotify = NO;
        int32_t result = 0;

        pthread_mutex_lock(&gModelMutex);
        if (!stream_is_registered_locked(stream)) {
            pthread_mutex_unlock(&gModelMutex);
            return TF_ASR_ERR_INVALID_ARG;
        }
        _TFAsrStreamState *state = (__bridge _TFAsrStreamState *)stream->state;
        if (state == nil) {
            pthread_mutex_unlock(&gModelMutex);
            return TF_ASR_ERR_INVALID_ARG;
        }
        if (state.finished) {
            pthread_mutex_unlock(&gModelMutex);
            return 0;
        }
        state.finished = YES;

        NSMutableString *newCommitted = [state.committed mutableCopy];
        NSMutableString *newPartial = [state.partial mutableCopy];
        if (state.session != NULL) {
            const char *json = tinyasr_session_finish(state.session);
            if (json != NULL) {
                int rc = apply_stream_events_json(json, newCommitted, newPartial, TF_MAX_STREAM_TEXT_BYTES);
                if (rc != 0) {
                    result = rc;
                }
            }
        }

        /* Clear any tentative partial on finish; keep final committed text. */
        BOOL committedChanged = ![newCommitted isEqualToString:state.committed];
        BOOL partialChanged = (state.partial.length > 0);
        if (result == 0 && committedChanged) {
            [state.committed setString:newCommitted];
        }
        if (state.partial.length > 0) {
            [state.partial setString:@""];
        }
        if (result == 0 && (committedChanged || partialChanged) && state.onUpdate != nil) {
            shouldNotify = YES;
            callback = [state.onUpdate copy];
            committedCopy = [state.committed copy];
        }
        pthread_mutex_unlock(&gModelMutex);

        if (shouldNotify && callback != nil) {
            callback(committedCopy, @"");
        }
        return result;
    }
}

void tf_asr_stream_free(tf_asr_stream *stream) {
    if (stream == NULL) {
        return;
    }
    @autoreleasepool {
        pthread_mutex_lock(&gModelMutex);
        if (!stream_unregister_locked(stream)) {
            pthread_mutex_unlock(&gModelMutex);
            return;
        }
        _TFAsrStreamState *state = (__bridge_transfer _TFAsrStreamState *)stream->state;
        stream->state = NULL;
        if (state != nil) {
            if (state.session != NULL) {
                tinyasr_session_free(state.session);
                state.session = NULL;
            }
            state.onUpdate = nil;
            if (state.activeCounted) {
                state.activeCounted = NO;
                if (gActiveStreamCount > 0u) {
                    gActiveStreamCount--;
                }
            }
        }
        schedule_model_eviction_locked();
        pthread_mutex_unlock(&gModelMutex);
        free(stream);
    }
}
