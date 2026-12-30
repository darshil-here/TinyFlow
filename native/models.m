#import "tinyflow-models.h"

#import <CommonCrypto/CommonDigest.h>
#include <stdio.h>
#include <stdlib.h>
#include <sys/stat.h>
#include <unistd.h>
#include <zlib.h>

static NSString *const kTFModelErrorDomain = @"com.tinyflow.models";

static NSDictionary *tf_model_catalog(void) {
    static NSDictionary *catalog;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSURL *url = [NSBundle.mainBundle URLForResource:@"TinyASR-languages" withExtension:@"json"];
        NSData *data = url ? [NSData dataWithContentsOfURL:url] : nil;
        if (data) catalog = [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL];
    });
    return catalog;
}

static NSString *tf_model_language_key(NSString *code) {
    return [[code.lowercaseString stringByReplacingOccurrencesOfString:@"_" withString:@"-"]
        stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
}

static NSDictionary<NSString *, NSDictionary *> *tf_model_language_index(void) {
    static NSDictionary *index;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSMutableDictionary *entries = [NSMutableDictionary dictionary];
        for (NSDictionary *pack in tf_model_catalog()[@"packs"]) {
            NSDictionary *languages = pack[@"languages"];
            for (NSString *code in languages) {
                entries[tf_model_language_key(code)] = @{
                    @"pack": pack,
                    @"language": @{@"code": code, @"name": languages[code], @"bytes": pack[@"bytes"]},
                };
            }
        }
        index = [entries copy];
    });
    return index;
}

NSArray<NSDictionary<NSString *, id> *> *tf_model_languages(void) {
    static NSArray *languages;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSArray *entries = tf_model_language_index().allValues;
        languages = [[entries valueForKey:@"language"] sortedArrayUsingComparator:
                     ^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
            return [a[@"name"] localizedStandardCompare:b[@"name"]];
        }];
    });
    return languages;
}

NSString *tf_model_canonical_language(NSString *code) {
    NSString *key = tf_model_language_key(code);
    return key.length ? tf_model_language_index()[key][@"language"][@"code"] ?: @"en" : @"en";
}

static NSDictionary *tf_model_pack(NSString *code) {
    NSString *canonical = tf_model_canonical_language(code);
    return tf_model_language_index()[tf_model_language_key(canonical)][@"pack"];
}

static NSURL *tf_model_storage_directory(void) {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSURL *support = [fm URLsForDirectory:NSApplicationSupportDirectory inDomains:NSUserDomainMask].firstObject;
    return [support URLByAppendingPathComponent:@"TinyFlow/Models" isDirectory:YES];
}

static NSURL *tf_model_installed_url(NSDictionary *pack) {
    if ([pack[@"bundled"] boolValue]) {
        return [NSBundle.mainBundle URLForResource:@"en" withExtension:@"bin"];
    }
    if (!pack) return nil;

    // Content-addressed filenames keep old downloads isolated when a pack changes upstream.
    NSString *filename = [NSString stringWithFormat:@"%@-%@.tzf", pack[@"name"], pack[@"sha256"]];
    return [tf_model_storage_directory() URLByAppendingPathComponent:filename isDirectory:NO];
}

static BOOL tf_model_has_bytes(NSURL *url, unsigned long long bytes) {
    const char *path = url.fileSystemRepresentation;
    struct stat info;
    return path && lstat(path, &info) == 0 && S_ISREG(info.st_mode) &&
        (unsigned long long)info.st_size == bytes && access(path, R_OK) == 0;
}

NSURL *tf_model_url_for_language(NSString *code) {
    NSDictionary *pack = tf_model_pack(code);
    NSURL *url = tf_model_installed_url(pack);
    return tf_model_has_bytes(url, [pack[@"modelBytes"] unsignedLongLongValue]) ? url : nil;
}

static NSError *tf_model_error(NSString *message) {
    return [NSError errorWithDomain:kTFModelErrorDomain code:1
                            userInfo:@{NSLocalizedDescriptionKey: message}];
}

static BOOL tf_model_matches_hash(NSURL *url, NSDictionary *pack) {
    unsigned long long expected = [pack[@"bytes"] unsignedLongLongValue];
    if (!tf_model_has_bytes(url, expected)) return NO;

    FILE *file = fopen(url.fileSystemRepresentation, "rb");
    if (!file) return NO;

    CC_SHA256_CTX hash;
    CC_SHA256_Init(&hash);
    unsigned char buffer[64 * 1024];
    unsigned long long remaining = expected;
    while (remaining > 0) {
        size_t limit = remaining < sizeof(buffer) ? (size_t)remaining : sizeof(buffer);
        size_t count = fread(buffer, 1, limit, file);
        if (count == 0) break;
        CC_SHA256_Update(&hash, buffer, (CC_LONG)count);
        remaining -= count;
    }
    BOOL complete = remaining == 0 && fgetc(file) == EOF && !ferror(file);
    fclose(file);
    if (!complete) return NO;

    unsigned char digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256_Final(digest, &hash);
    char hex[CC_SHA256_DIGEST_LENGTH * 2 + 1];
    for (size_t i = 0; i < sizeof(digest); i++) {
        snprintf(hex + i * 2, 3, "%02x", digest[i]);
    }
    return [pack[@"sha256"] isEqualToString:[NSString stringWithUTF8String:hex]];
}

static NSError *tf_model_publish(NSURL *download, NSURL *destination, NSDictionary *pack) {
    if (!tf_model_matches_hash(download, pack)) {
        return tf_model_error(@"Language download failed verification. Try downloading it again.");
    }

    // Stage on the destination volume so readers see a complete model after rename.
    NSURL *directory = destination.URLByDeletingLastPathComponent;
    NSURL *stage = [directory URLByAppendingPathComponent:@".model.XXXXXX"];
    char *stagePath = strdup(stage.fileSystemRepresentation);
    if (!stagePath) return tf_model_error(@"Could not prepare the language model. Try again.");

    int stageFD = mkstemp(stagePath);
    if (stageFD < 0) {
        free(stagePath);
        return tf_model_error(@"Could not save the language model. Check available storage and try again.");
    }

    FILE *output = fdopen(stageFD, "wb");
    gzFile input = gzopen(download.fileSystemRepresentation, "rb");
    unsigned long long remaining = [pack[@"modelBytes"] unsignedLongLongValue];
    BOOL decoded = output && input && remaining > 0 && remaining <= 128ull * 1024 * 1024;
    BOOL saved = output != NULL;
    unsigned char buffer[64 * 1024];
    while (decoded && saved && remaining > 0) {
        unsigned int limit = remaining < sizeof(buffer) ? (unsigned int)remaining : sizeof(buffer);
        int count = gzread(input, buffer, limit);
        decoded = count > 0;
        if (decoded) {
            saved = fwrite(buffer, 1, (size_t)count, output) == (size_t)count;
            remaining -= (unsigned int)count;
        }
    }
    if (decoded && saved) decoded = remaining == 0 && gzread(input, buffer, 1) == 0 && gzeof(input);
    if (input && gzclose(input) != Z_OK) decoded = NO;
    if (output) {
        if (fclose(output) != 0) saved = NO;
    } else {
        close(stageFD);
    }

    NSError *error = nil;
    if (!saved || (decoded && rename(stagePath, destination.fileSystemRepresentation) != 0)) {
        error = tf_model_error(@"Could not save the language model. Check available storage and try again.");
    } else if (!decoded) {
        error = tf_model_error(@"Language download could not be unpacked. Try again.");
    }
    if (error) unlink(stagePath);
    free(stagePath);
    return error;
}

typedef void (^TFModelProgress)(double);
typedef void (^TFModelCompletion)(NSError *);

@interface TFModelDownload : NSObject <NSURLSessionDownloadDelegate>
@property (nonatomic, copy) NSDictionary *pack;
@property (nonatomic, strong) NSURL *destination;
// Progress and callback lists are accessed on the main queue only.
@property (nonatomic) double progress;
@property (nonatomic, strong) NSMutableArray<TFModelProgress> *progressHandlers;
@property (nonatomic, strong) NSMutableArray<TFModelCompletion> *completions;
// Download error is accessed on the session's serial delegate queue only.
@property (nonatomic, strong) NSError *error;
- (void)start;
@end

static NSMutableDictionary<NSString *, TFModelDownload *> *gModelDownloads;

@implementation TFModelDownload

- (void)start {
    NSString *url = [NSString stringWithFormat:@"%@/resolve/%@/models/%@.tzf.gz?download=true",
                     tf_model_catalog()[@"source"], tf_model_catalog()[@"revision"], self.pack[@"name"]];
    NSURLSessionConfiguration *config = NSURLSessionConfiguration.ephemeralSessionConfiguration;
    config.timeoutIntervalForRequest = 30;
    config.timeoutIntervalForResource = 300;
    NSURLSession *session = [NSURLSession sessionWithConfiguration:config delegate:self delegateQueue:nil];
    [[session downloadTaskWithURL:[NSURL URLWithString:url]] resume];
}

- (void)reportProgress:(double)value {
    dispatch_async(dispatch_get_main_queue(), ^{
        self.progress = value;
        for (TFModelProgress progress in [self.progressHandlers copy]) progress(value);
    });
}

- (void)URLSession:(NSURLSession *)session downloadTask:(NSURLSessionDownloadTask *)task
      didWriteData:(int64_t)bytesWritten totalBytesWritten:(int64_t)totalBytesWritten
 totalBytesExpectedToWrite:(int64_t)totalBytesExpectedToWrite {
    (void)session;
    (void)bytesWritten;
    int64_t expected = [self.pack[@"bytes"] longLongValue];
    if (totalBytesWritten > expected || totalBytesExpectedToWrite > expected) {
        self.error = tf_model_error(@"Unexpected language download size. Try downloading it again.");
        [task cancel];
        return;
    }
    [self reportProgress:MIN((double)totalBytesWritten / (double)expected, 0.99)];
}

- (void)URLSession:(NSURLSession *)session downloadTask:(NSURLSessionDownloadTask *)task
 didFinishDownloadingToURL:(NSURL *)location {
    (void)session;
    if (self.error) return;
    NSHTTPURLResponse *response = (NSHTTPURLResponse *)task.response;
    if (![response isKindOfClass:NSHTTPURLResponse.class] || response.statusCode != 200) {
        self.error = tf_model_error(@"The language download server could not provide this pack. Try again.");
        return;
    }
    [self reportProgress:-1];
    self.error = tf_model_publish(location, self.destination, self.pack);
}

- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task didCompleteWithError:(NSError *)error {
    (void)task;
    NSError *failure = self.error;
    if (!failure && error) {
        failure = tf_model_error([NSString stringWithFormat:@"Language download failed. %@",
                                  error.localizedDescription]);
    }
    [session finishTasksAndInvalidate];
    dispatch_async(dispatch_get_main_queue(), ^{
        [gModelDownloads removeObjectForKey:self.pack[@"name"]];
        if (!failure) {
            for (TFModelProgress progress in self.progressHandlers) progress(1);
        }
        for (TFModelCompletion completion in self.completions) completion(failure);
    });
}

@end

void tf_model_install_language(NSString *code, TFModelProgress progress, TFModelCompletion completion) {
    NSString *requested = [code copy];
    dispatch_async(dispatch_get_main_queue(), ^{
        NSString *key = tf_model_language_key(requested);
        NSDictionary *pack = key.length ? tf_model_language_index()[key][@"pack"] : nil;
        if (!pack) {
            completion(tf_model_error(@"This language is unavailable."));
            return;
        }
        NSURL *destination = tf_model_installed_url(pack);
        if (tf_model_has_bytes(destination, [pack[@"modelBytes"] unsignedLongLongValue])) {
            if (progress) progress(1);
            completion(nil);
            return;
        }
        if ([pack[@"bundled"] boolValue]) {
            completion(tf_model_error(@"The bundled language model is missing. Reinstall TinyFlow."));
            return;
        }

        NSString *name = pack[@"name"];
        TFModelDownload *download = gModelDownloads[name];
        if (!download) {
            NSURL *directory = destination.URLByDeletingLastPathComponent;
            NSError *error = nil;
            if (!directory || ![NSFileManager.defaultManager createDirectoryAtURL:directory
                                withIntermediateDirectories:YES attributes:nil error:&error]) {
                completion(error ?: tf_model_error(@"Could not open the TinyFlow model storage folder."));
                return;
            }

            download = [TFModelDownload new];
            download.pack = pack;
            download.destination = destination;
            download.progress = -1;
            download.progressHandlers = [NSMutableArray array];
            download.completions = [NSMutableArray array];
            if (!gModelDownloads) gModelDownloads = [NSMutableDictionary dictionary];
            gModelDownloads[name] = download;
            [download start];
        }
        [download.completions addObject:[completion copy]];
        if (progress) {
            [download.progressHandlers addObject:[progress copy]];
            progress(download.progress);
        }
    });
}
