// Run from a test bundle with the shipped TinyASR-languages.json in Contents/Resources.
// No-argument mode validates the catalog, installed paths, legacy migration, and
// preservation using a cached en.bin fixture (TINYFLOW_TEST_MODEL or .build/tinyasr/en.bin).
// Optional args: 16 kHz mono English, French and Mandarin speech WAVs. That mode
// also downloads official French/German and Mandarin packs into a temporary folder.
#import <AVFoundation/AVFoundation.h>
#import <objc/runtime.h>
#include <limits.h>
#include <string.h>
#import "tinyflow-models.h"
#import "tinyflow.h"
#import "tinyflow-ui.h"

static NSURL *gTestSupportURL;

// Optional recognition link: tests may link native/asr.m for the download/transcribe mode.
__attribute__((weak)) int32_t tf_asr_transcribe_pcm(const char *model_path, const char *language,
                                                    const char *context, const float *samples,
                                                    size_t sample_count, uint8_t *out, size_t capacity) {
    (void)model_path; (void)language; (void)context; (void)samples; (void)sample_count;
    (void)out; (void)capacity;
    return -1;
}

@interface NSFileManager (TFModelTests)
- (NSArray<NSURL *> *)tf_test_URLsForDirectory:(NSSearchPathDirectory)directory
                                    inDomains:(NSSearchPathDomainMask)domains;
@end

@implementation NSFileManager (TFModelTests)
- (NSArray<NSURL *> *)tf_test_URLsForDirectory:(NSSearchPathDirectory)directory
                                    inDomains:(NSSearchPathDomainMask)domains {
    if (directory == NSApplicationSupportDirectory && domains == NSUserDomainMask) {
        return @[gTestSupportURL];
    }
    return [self tf_test_URLsForDirectory:directory inDomains:domains];
}
@end

static void require(BOOL condition, NSString *message) {
    if (!condition) {
        fprintf(stderr, "FAIL: %s\n", message.UTF8String);
        exit(1);
    }
}

static void wait_until(BOOL (^done)(void)) {
    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:120];
    while (!done() && deadline.timeIntervalSinceNow > 0) {
        [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
    }
    require(done(), @"Model callback timed out.");
}

static NSString *transcribe(NSString *code, const char *input) {
    NSError *error = nil;
    NSURL *wav = [NSURL fileURLWithFileSystemRepresentation:input isDirectory:NO relativeToURL:nil];
    AVAudioFile *file = [[AVAudioFile alloc] initForReading:wav
                                             commonFormat:AVAudioPCMFormatFloat32
                                              interleaved:NO error:&error];
    require(file && file.processingFormat.sampleRate == 16000 && file.processingFormat.channelCount == 1,
            @"Expected a 16 kHz mono test WAV.");
    AVAudioPCMBuffer *audio = [[AVAudioPCMBuffer alloc] initWithPCMFormat:file.processingFormat
                                                         frameCapacity:(AVAudioFrameCount)file.length];
    require([file readIntoBuffer:audio error:&error], error.localizedDescription);
    uint8_t output[4096];
    NSURL *model = tf_model_url_for_language(code);
    require(model != nil, [@"Missing model for " stringByAppendingString:code]);
    int32_t bytes = tf_asr_transcribe_pcm(model.fileSystemRepresentation, code.UTF8String, NULL,
                                        audio.floatChannelData[0], audio.frameLength, output, sizeof(output));
    require(bytes > 0, [NSString stringWithFormat:@"No transcript for %@ (%d).", code, bytes]);
    NSString *text = [[NSString alloc] initWithBytes:output length:(NSUInteger)bytes encoding:NSUTF8StringEncoding];
    require(text.length > 0, @"Invalid recognition output.");
    printf("%s: %s\n", code.UTF8String, text.UTF8String);
    return text;
}

static NSURL *test_fixture_url(void) {
    const char *env = getenv("TINYFLOW_TEST_MODEL");
    if (env != NULL && env[0] != '\0') {
        return [NSURL fileURLWithFileSystemRepresentation:env isDirectory:NO relativeToURL:nil];
    }
    return [NSURL fileURLWithFileSystemRepresentation:".build/tinyasr/en.bin" isDirectory:NO relativeToURL:nil];
}

static void test_catalog_and_migration(NSURL *tempRoot) {
    NSURL *catalogURL = [NSBundle.mainBundle URLForResource:@"TinyASR-languages" withExtension:@"json"];
    require(catalogURL != nil, @"Missing TinyASR-languages.json test resource.");
    NSData *catalogData = [NSData dataWithContentsOfURL:catalogURL];
    NSDictionary *catalog = catalogData
        ? [NSJSONSerialization JSONObjectWithData:catalogData options:0 error:NULL] : nil;
    require([catalog isKindOfClass:NSDictionary.class], @"Catalog JSON did not parse.");
    NSArray<NSDictionary *> *packs = catalog[@"packs"];
    require(packs.count == 37, @"Expected 37 pinned runtime packs.");
    for (NSDictionary *pack in packs) {
        require(pack[@"bundled"] == nil, @"No pack should be marked bundled.");
        require([pack[@"bytes"] unsignedLongLongValue] > 0 &&
                [pack[@"modelBytes"] unsignedLongLongValue] > 0 &&
                [pack[@"sha256"] length] == 64 && [pack[@"name"] length] > 0,
                @"Incomplete pack metadata.");
    }
    NSDictionary *defaultPack = nil;
    for (NSDictionary *pack in packs) {
        if ([pack[@"name"] isEqualToString:@"en-ru-uk"]) defaultPack = pack;
    }
    require([defaultPack[@"sha256"] isEqualToString:@"5215d4e6c90b9c119f1267862d83833ba5b6ea9c28c5df4ebefe4265e26f2f53"] &&
            [defaultPack[@"modelSha256"] isEqualToString:@"78ab8bfdf294829dcc804ec9403283bb9ce4e69483ea59812c49ea5934b7ee69"],
            @"Default en-ru-uk pack hashes changed.");

    NSMutableDictionary *languages = [NSMutableDictionary dictionary];
    for (NSDictionary *language in tf_model_languages()) {
        NSString *code = language[@"code"];
        require(code.length > 0 && language[@"bytes"] && [language[@"name"] length] > 0,
                @"Incomplete language entry.");
        require(languages[code] == nil && [tf_model_canonical_language(code) isEqualToString:code],
                @"Duplicate or noncanonical language code.");
        languages[code] = language;
    }
    require(languages.count == 94, @"Expected 94 distinct codes from the pinned runtime packs.");
    require([tf_model_canonical_language(@"SR-LATN") isEqualToString:@"sr_latn"], @"Serbian Latin canonicalization failed.");
    require([tf_model_canonical_language(@"no_bokmål") isEqualToString:@"no-Bokmål"], @"Norwegian canonicalization failed.");
    require([tf_model_canonical_language(@"zh_hant") isEqualToString:@"zh-Hant"], @"Traditional Chinese canonicalization failed.");
    require([tf_model_canonical_language(@"invalid") isEqualToString:@"en"], @"Invalid saved language must fall back to English.");

    require(tf_model_url_for_language(@"en") == nil &&
            tf_model_url_for_language(@"ru") == nil &&
            tf_model_url_for_language(@"uk") == nil,
            @"Default pack must not be found before migration or download.");

    __block BOOL ready = NO;
    tf_model_install_language(@"invalid", nil, ^(NSError *failure) {
        require(NSThread.isMainThread && failure, @"Invalid install should fail asynchronously on the main thread.");
        ready = YES;
    });
    wait_until(^BOOL{ return ready; });

    NSURL *fixture = test_fixture_url();
    require([NSFileManager.defaultManager isReadableFileAtPath:fixture.path],
            @"Missing cached en.bin fixture; set TINYFLOW_TEST_MODEL or run scripts/fetch-tinyasr.sh .build/tinyasr.");

    NSFileManager *fm = NSFileManager.defaultManager;
    NSURL *wrongSize = [tempRoot URLByAppendingPathComponent:@"wrong-size.bin" isDirectory:NO];
    require([fm createDirectoryAtURL:tempRoot withIntermediateDirectories:YES attributes:nil error:NULL],
            @"Could not create temp directory.");
    require([[NSData dataWithBytes:"short" length:5] writeToURL:wrongSize atomically:NO],
            @"Could not write wrong-size fixture.");
    require(!tf_model_import_legacy_model(@[wrongSize]) && tf_model_url_for_language(@"en") == nil,
            @"Migration must reject a wrong-size legacy file.");

    NSURL *wrongHash = [tempRoot URLByAppendingPathComponent:@"wrong-hash.bin" isDirectory:NO];
    require([fm copyItemAtURL:fixture toURL:wrongHash error:NULL],
            @"Could not copy wrong-hash fixture.");
    NSFileHandle *handle = [NSFileHandle fileHandleForWritingAtPath:wrongHash.path];
    require(handle != nil, @"Could not open wrong-hash fixture.");
    [handle seekToFileOffset:0];
    uint8_t flipped = 0;
    [handle writeData:[NSData dataWithBytes:&flipped length:1]];
    [handle closeFile];
    require(!tf_model_import_legacy_model(@[wrongHash]) && tf_model_url_for_language(@"en") == nil,
            @"Migration must reject a same-size legacy file with a bad SHA-256.");

    NSURL *legacyBundle = [tempRoot URLByAppendingPathComponent:@"FakeLegacy.app" isDirectory:YES];
    NSURL *legacyResources = [[legacyBundle URLByAppendingPathComponent:@"Contents" isDirectory:YES]
        URLByAppendingPathComponent:@"Resources" isDirectory:YES];
    require([fm createDirectoryAtURL:legacyResources withIntermediateDirectories:YES attributes:nil error:NULL],
            @"Could not create fake legacy bundle.");
    NSURL *legacyEn = [legacyResources URLByAppendingPathComponent:@"en.bin" isDirectory:NO];
    require([fm copyItemAtURL:fixture toURL:legacyEn error:NULL],
            @"Could not populate fake legacy bundle.");

    require(tf_model_import_legacy_model(@[wrongSize, wrongHash, legacyEn]),
            @"Migration must import a valid legacy en.bin from a fake legacy bundle.");
    NSURL *installed = tf_model_url_for_language(@"en");
    require(installed != nil && [installed isEqual:tf_model_url_for_language(@"ru")] &&
            [installed isEqual:tf_model_url_for_language(@"uk")],
            @"English, Russian, and Ukrainian must resolve to the same installed pack.");
    require([installed.lastPathComponent isEqualToString:
             @"en-ru-uk-5215d4e6c90b9c119f1267862d83833ba5b6ea9c28c5df4ebefe4265e26f2f53.tzf"],
            @"Installed model must use the content-addressed pack filename.");
    NSDictionary *before = [fm attributesOfItemAtPath:installed.path error:NULL];
    require(before != nil, @"Installed model attributes missing.");
    require(tf_model_import_legacy_model(@[wrongSize, legacyEn]),
            @"Migration must preserve an already-installed pack.");
    NSDictionary *after = [fm attributesOfItemAtPath:installed.path error:NULL];
    require(after != nil &&
            [after[NSFileSystemFileNumber] isEqual:before[NSFileSystemFileNumber]] &&
            [after[NSFileModificationDate] isEqual:before[NSFileModificationDate]],
            @"Existing installed pack must not be rewritten by migration.");

    char modelPath[PATH_MAX];
    require(tf_model_copy_installed_path(NULL, modelPath, sizeof(modelPath)) == 0 &&
            [@(modelPath) isEqualToString:installed.path],
            @"CLI installed-model helper must resolve the default en pack.");
    require(tf_model_copy_installed_path("ru", modelPath, sizeof(modelPath)) == 0 &&
            [@(modelPath) isEqualToString:installed.path],
            @"CLI installed-model helper must share the en-ru-uk pack path.");
    require(tf_model_copy_installed_path("en", modelPath, 4) != 0,
            @"CLI installed-model helper must reject a small buffer.");

    __block NSUInteger installedCallbacks = 0;
    __block double lastProgress = -1;
    tf_model_install_language(@"en", ^(double progress) {
        lastProgress = progress;
    }, ^(NSError *error) {
        require(NSThread.isMainThread && error == nil && lastProgress == 1,
                @"Already-installed model should complete immediately without a download.");
        installedCallbacks++;
    });
    wait_until(^BOOL{ return installedCallbacks == 1; });
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        require(argc == 1 || argc == 4, @"Expected English, French and Mandarin WAVs, or no arguments.");
        NSString *temp = [NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString];
        gTestSupportURL = [NSURL fileURLWithPath:[temp stringByAppendingPathComponent:@"Support"] isDirectory:YES];
        require([NSFileManager.defaultManager createDirectoryAtURL:gTestSupportURL
                                      withIntermediateDirectories:YES attributes:nil error:NULL],
                @"Could not create temporary Application Support folder.");
        method_exchangeImplementations(
            class_getInstanceMethod(NSFileManager.class, @selector(URLsForDirectory:inDomains:)),
            class_getInstanceMethod(NSFileManager.class, @selector(tf_test_URLsForDirectory:inDomains:)));

        test_catalog_and_migration([NSURL fileURLWithPath:[temp stringByAppendingPathComponent:@"Legacy"] isDirectory:YES]);
        if (argc == 1) {
            require([NSFileManager.defaultManager removeItemAtPath:temp error:NULL],
                    @"Could not remove temporary model data.");
            puts("Model catalog, migration, preservation, and offline path tests passed.");
            return 0;
        }

        require(tf_model_url_for_language(@"fr") == nil && tf_model_url_for_language(@"zh-Hant") == nil,
                @"Pack unexpectedly exists in the temporary folder.");
        __block NSUInteger installed = 0;
        void (^finish)(NSError *) = ^(NSError *error) {
            require(NSThread.isMainThread && !error, error.localizedDescription ?: @"Completion left the main thread.");
            installed++;
        };
        tf_model_install_language(@"fr", ^(double progress) {
            require(NSThread.isMainThread && (progress == -1 || (progress >= 0 && progress <= 1)),
                    @"Invalid model download progress.");
        }, finish);
        tf_model_install_language(@"de", nil, finish);
        tf_model_install_language(@"zh-Hant", nil, finish);
        wait_until(^BOOL{ return installed == 3; });
        require([tf_model_url_for_language(@"fr") isEqual:tf_model_url_for_language(@"de")] &&
                [tf_model_url_for_language(@"zh-Hant") isEqual:tf_model_url_for_language(@"zh-Hans")],
                @"Downloaded packs should be shared by their sibling selections.");

        NSString *english = transcribe(@"en", argv[1]);
        NSString *french = transcribe(@"fr", argv[2]);
        NSString *traditional = transcribe(@"zh-Hant", argv[3]);
        NSString *simplified = transcribe(@"zh-Hans", argv[3]);
        require([english.lowercaseString containsString:@"dictation"], @"English speech recognition regressed.");
        require([french.lowercaseString containsString:@"bonjour"], @"French speech recognition failed.");
        require(![traditional isEqualToString:simplified] && [traditional containsString:@"學"] &&
                [simplified containsString:@"学"], @"Mandarin scripts did not produce distinct output.");
        tf_model_install_language(@"zh-Hans", nil, finish);
        wait_until(^BOOL{ return installed == 4; });
        require([NSFileManager.defaultManager removeItemAtPath:temp error:NULL],
                @"Could not remove temporary model data.");
        puts("Model download, shared pack selection, and offline recognition passed.");
    }
    return 0;
}
