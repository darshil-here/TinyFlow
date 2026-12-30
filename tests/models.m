// Run from a test bundle with the shipped model resources in Contents/Resources.
// Optional args: 16 kHz mono English, French and Mandarin speech WAVs. The latter
// mode downloads official French/German and Mandarin packs into a temporary folder.
#import <AVFoundation/AVFoundation.h>
#import <objc/runtime.h>
#import "tinyflow-models.h"
#import "tinyflow-ui.h"

static NSURL *gTestSupportURL;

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

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        require(argc == 1 || argc == 4, @"Expected English, French and Mandarin WAVs, or no arguments.");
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

        NSURL *bundled = tf_model_url_for_language(@"en");
        require(bundled && [bundled isEqual:tf_model_url_for_language(@"ru")] &&
                [bundled isEqual:tf_model_url_for_language(@"uk")], @"Bundled languages must share the shipped pack.");
        __block BOOL ready = NO;
        tf_model_install_language(@"invalid", nil, ^(NSError *failure) {
            require(NSThread.isMainThread && failure, @"Invalid install should fail asynchronously on the main thread.");
            ready = YES;
        });
        wait_until(^BOOL{ return ready; });
        if (argc == 1) {
            puts("Model catalog and bundled pack passed.");
            return 0;
        }

        NSString *temp = [NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString];
        gTestSupportURL = [NSURL fileURLWithPath:temp isDirectory:YES];
        method_exchangeImplementations(
            class_getInstanceMethod(NSFileManager.class, @selector(URLsForDirectory:inDomains:)),
            class_getInstanceMethod(NSFileManager.class, @selector(tf_test_URLsForDirectory:inDomains:)));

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
        require([NSFileManager.defaultManager removeItemAtURL:gTestSupportURL error:NULL],
                @"Could not remove temporary model data.");
        puts("Model download, shared pack selection, and offline recognition passed.");
    }
    return 0;
}
