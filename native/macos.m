#import <ApplicationServices/ApplicationServices.h>
#import <AVFoundation/AVFoundation.h>
#import <Carbon/Carbon.h>
#import <Cocoa/Cocoa.h>

#include <errno.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#include "../include/tinyflow.h"

static const NSTimeInterval kMaxCaptureDuration = 120.0;
static const size_t kTranscriptCapacity = 256 * 1024;
static const OSType kHotKeySignature = 'TFLW';
static const UInt32 kHotKeyID = 1;

static uint32_t gState = 0;
static uint32_t gStatus = TF_READY;
static BOOL gStarted = NO;
static uint64_t gCaptureGeneration = 0;

static NSStatusItem *gStatusItem = nil;
static NSMenu *gMenu = nil;
static NSMenuItem *gStatusHeaderItem = nil;
static NSMenuItem *gDetailItem = nil;
static NSMenuItem *gToggleItem = nil;
static NSMenuItem *gAutoPasteItem = nil;
static NSMenuItem *gMicSettingsItem = nil;

static EventHotKeyRef gHotKeyRef = NULL;
static EventHandlerRef gHotKeyHandlerRef = NULL;
static BOOL gHotKeyRegistered = NO;

static NSRunningApplication *gPreviousApp = nil;
static NSRunningApplication *gLastExternalApp = nil;
static id gAppActivateObserver = nil;

static AVAudioRecorder *gRecorder = nil;
static NSURL *gWavURL = nil;

static NSString *gPendingTranscript = nil;
static NSString *gLastErrorDetail = nil;
static NSString *gLastOutcomeDetail = nil;
static NSString *gHotKeyErrorDetail = nil;
static BOOL gMicPermissionDenied = NO;

static NSMutableSet<NSString *> *gInFlightWavPaths = nil;
static dispatch_queue_t gAsrQueue = nil;

static void tf_track_wav_path(NSString *path) {
    if (path.length == 0) return;
    @synchronized ([NSObject class]) {
        if (gInFlightWavPaths == nil) {
            gInFlightWavPaths = [[NSMutableSet alloc] init];
        }
        [gInFlightWavPaths addObject:path];
    }
}

static void tf_untrack_and_remove_wav_path(NSString *path) {
    if (path.length == 0) return;
    unlink(path.fileSystemRepresentation);
    @synchronized ([NSObject class]) {
        [gInFlightWavPaths removeObject:path];
    }
}

static void tf_remove_all_tracked_wavs(void) {
    NSSet<NSString *> *snapshot = nil;
    @synchronized ([NSObject class]) {
        snapshot = [gInFlightWavPaths copy];
        [gInFlightWavPaths removeAllObjects];
    }
    for (NSString *path in snapshot) {
        if (path.length > 0) {
            unlink(path.fileSystemRepresentation);
        }
    }
}

static void tf_dispatch_event(uint32_t event) {
    dispatch_async(dispatch_get_main_queue(), ^{
        gState = tf_dispatch(gState, event);
    });
}

static void tf_remove_wav(NSURL *url) {
    if (url != nil && url.isFileURL) {
        unlink(url.path.fileSystemRepresentation);
    }
}

static NSURL *tf_make_temp_wav_url(NSString **outError) {
    NSString *tempDir = NSTemporaryDirectory();
    if (tempDir.length == 0) {
        tempDir = @"/tmp";
    }
    NSString *pattern = [tempDir stringByAppendingPathComponent:@"tinyflow-XXXXXXXX.wav"];
    const char *src = pattern.fileSystemRepresentation;
    char *buf = strdup(src);
    if (buf == NULL) {
        if (outError) *outError = @"Out of memory creating temporary audio file.";
        return nil;
    }
    int fd = mkstemps(buf, 4);
    if (fd < 0) {
        int err = errno;
        free(buf);
        if (outError) *outError = [NSString stringWithFormat:@"Could not create temp file (%s).", strerror(err)];
        return nil;
    }
    close(fd);
    NSString *path = [[NSFileManager defaultManager] stringWithFileSystemRepresentation:buf length:strlen(buf)];
    free(buf);
    return [NSURL fileURLWithPath:path];
}

static BOOL tf_is_self_app(NSRunningApplication *app) {
    return app == nil || app.processIdentifier == [[NSProcessInfo processInfo] processIdentifier];
}

static void tf_record_previous_app(void) {
    NSRunningApplication *front = [[NSWorkspace sharedWorkspace] frontmostApplication];
    if (front != nil && !tf_is_self_app(front)) {
        gPreviousApp = front;
        gLastExternalApp = front;
    } else if (gLastExternalApp != nil && !gLastExternalApp.isTerminated && !tf_is_self_app(gLastExternalApp)) {
        gPreviousApp = gLastExternalApp;
    } else {
        gPreviousApp = nil;
    }
}

static void tf_open_privacy_pane(NSString *urlString) {
    NSURL *url = [NSURL URLWithString:urlString];
    if (url != nil) {
        [[NSWorkspace sharedWorkspace] openURL:url];
    }
}

static BOOL tf_post_cmd_v_to_pid(pid_t pid) {
    if (pid <= 0) {
        return NO;
    }
    CGEventSourceRef source = CGEventSourceCreate(kCGEventSourceStateCombinedSessionState);
    if (source == NULL) {
        return NO;
    }
    CGEventRef down = CGEventCreateKeyboardEvent(source, (CGKeyCode)kVK_ANSI_V, true);
    CGEventRef up = CGEventCreateKeyboardEvent(source, (CGKeyCode)kVK_ANSI_V, false);
    if (down == NULL || up == NULL) {
        if (down != NULL) CFRelease(down);
        if (up != NULL) CFRelease(up);
        CFRelease(source);
        return NO;
    }
    CGEventSetFlags(down, kCGEventFlagMaskCommand);
    CGEventSetFlags(up, kCGEventFlagMaskCommand);
    CGEventPostToPid(pid, down);
    CGEventPostToPid(pid, up);
    CFRelease(down);
    CFRelease(up);
    CFRelease(source);
    return YES;
}

static void tf_discard_capture(void) {
    if (gRecorder != nil) {
        gRecorder.delegate = nil;
        if (gRecorder.recording) {
            [gRecorder stop];
        }
        gRecorder = nil;
    }
    tf_remove_wav(gWavURL);
    gWavURL = nil;
}

#pragma mark - Status UI

static NSString *tf_status_label(uint32_t status) {
    switch (status) {
        case TF_READY:             return @"Ready";
        case TF_STARTING:          return @"Starting…";
        case TF_RECORDING:         return @"Listening…";
        case TF_TRANSCRIBING:      return @"Transcribing…";
        case TF_MICROPHONE_ERROR:  return @"Microphone Error";
        case TF_EMPTY:             return @"No Speech";
        case TF_RECOGNITION_ERROR: return @"Recognition Error";
        case TF_DONE:              return @"Done";
        case TF_HOTKEY_ERROR:      return @"Shortcut Error";
        default:                   return @"Ready";
    }
}

static NSString *tf_status_detail(uint32_t status) {
    switch (status) {
        case TF_READY:
            if (!gHotKeyRegistered && gHotKeyErrorDetail.length > 0) return gHotKeyErrorDetail;
            return gHotKeyRegistered ? @"Press ⌃⇧Space to dictate." : @"Use this menu to dictate.";
        case TF_STARTING:          return @"Preparing microphone…";
        case TF_RECORDING:         return gHotKeyRegistered ? @"Press ⌃⇧Space or Stop to transcribe." : @"Click Stop to transcribe.";
        case TF_TRANSCRIBING:      return @"Transcribing locally…";
        case TF_MICROPHONE_ERROR:  return gLastErrorDetail.length > 0 ? gLastErrorDetail : @"Could not access the microphone.";
        case TF_EMPTY:             return gLastErrorDetail.length > 0 ? gLastErrorDetail : @"No speech detected.";
        case TF_RECOGNITION_ERROR: return gLastErrorDetail.length > 0 ? gLastErrorDetail : @"Speech recognition failed.";
        case TF_DONE:              return gLastOutcomeDetail.length > 0 ? gLastOutcomeDetail : @"Transcript ready.";
        case TF_HOTKEY_ERROR:      return gHotKeyErrorDetail.length > 0 ? gHotKeyErrorDetail : @"Global shortcut unavailable. Use the menu bar.";
        default:                   return @"";
    }
}

static void tf_refresh_menu(void) {
    if (gStatusItem == nil) {
        return;
    }

    NSString *label = tf_status_label(gStatus);
    NSString *detail = tf_status_detail(gStatus);
    NSString *symbol = @"mic";
    NSString *fallback = @"TF";
    NSColor *tint = nil;

    switch (gStatus) {
        case TF_STARTING:          symbol = @"mic.badge.plus"; fallback = @"…"; break;
        case TF_RECORDING:         symbol = @"record.circle.fill"; fallback = @"●"; tint = [NSColor systemRedColor]; break;
        case TF_TRANSCRIBING:      symbol = @"waveform"; fallback = @"~"; break;
        case TF_MICROPHONE_ERROR:  symbol = @"mic.slash"; fallback = @"!"; tint = [NSColor systemOrangeColor]; break;
        case TF_EMPTY:             symbol = @"waveform.slash"; fallback = @"∅"; break;
        case TF_RECOGNITION_ERROR: symbol = @"exclamationmark.triangle"; fallback = @"!"; tint = [NSColor systemOrangeColor]; break;
        case TF_DONE:              symbol = @"checkmark.circle"; fallback = @"✓"; break;
        case TF_HOTKEY_ERROR:      symbol = @"keyboard"; fallback = @"!"; tint = [NSColor systemOrangeColor]; break;
        default:                   break;
    }

    NSStatusBarButton *button = gStatusItem.button;
    NSImage *img = [NSImage imageWithSystemSymbolName:symbol accessibilityDescription:label];
    if (img != nil) {
        img.template = YES;
        button.image = img;
        button.title = @"";
    } else {
        button.image = nil;
        button.title = fallback;
    }
    button.contentTintColor = tint;
    button.toolTip = detail.length > 0
        ? [NSString stringWithFormat:@"TinyFlow — %@\n%@", label, detail]
        : [NSString stringWithFormat:@"TinyFlow — %@", label];

    gStatusHeaderItem.title = [NSString stringWithFormat:@"TinyFlow — %@", label];
    gDetailItem.title = detail;
    gDetailItem.hidden = (detail.length == 0);

    if (gStatus == TF_RECORDING) {
        gToggleItem.title = gHotKeyRegistered ? @"Stop Dictation (⌃⇧Space)" : @"Stop Dictation";
        gToggleItem.enabled = YES;
    } else if (gStatus == TF_STARTING || gStatus == TF_TRANSCRIBING) {
        gToggleItem.title = gStatus == TF_STARTING ? @"Starting…" : @"Transcribing…";
        gToggleItem.enabled = NO;
    } else {
        gToggleItem.title = gHotKeyRegistered ? @"Start Dictation (⌃⇧Space)" : @"Start Dictation";
        gToggleItem.enabled = YES;
    }

    BOOL trusted = AXIsProcessTrusted();
    gAutoPasteItem.title = trusted ? @"Auto-Paste Enabled" : @"Enable Auto-Paste…";
    gAutoPasteItem.state = trusted ? NSControlStateValueOn : NSControlStateValueOff;
    gAutoPasteItem.enabled = !trusted;

    AVAuthorizationStatus micStatus = [AVCaptureDevice authorizationStatusForMediaType:AVMediaTypeAudio];
    gMicSettingsItem.hidden = !(gMicPermissionDenied || micStatus == AVAuthorizationStatusDenied || micStatus == AVAuthorizationStatusRestricted);
}

#pragma mark - Global Hotkey (Carbon)

static OSStatus tf_hotkey_callback(EventHandlerCallRef nextHandler, EventRef event, void *userData) {
    (void)nextHandler;
    (void)userData;
    EventHotKeyID hkID;
    if (GetEventParameter(event, kEventParamDirectObject, typeEventHotKeyID, NULL, sizeof(hkID), NULL, &hkID) == noErr &&
        hkID.signature == kHotKeySignature && hkID.id == kHotKeyID) {
        tf_dispatch_event(TF_TOGGLE);
    }
    return noErr;
}

static void tf_unregister_hotkey(void) {
    if (gHotKeyRef != NULL) {
        UnregisterEventHotKey(gHotKeyRef);
        gHotKeyRef = NULL;
    }
    if (gHotKeyHandlerRef != NULL) {
        RemoveEventHandler(gHotKeyHandlerRef);
        gHotKeyHandlerRef = NULL;
    }
    gHotKeyRegistered = NO;
}

static BOOL tf_register_hotkey(void) {
    tf_unregister_hotkey();
    EventTypeSpec spec = { kEventClassKeyboard, kEventHotKeyPressed };
    OSStatus err = InstallEventHandler(GetApplicationEventTarget(), tf_hotkey_callback, 1, &spec, NULL, &gHotKeyHandlerRef);
    if (err != noErr) {
        gHotKeyErrorDetail = [NSString stringWithFormat:@"Shortcut handler failed (OSStatus %d). Use the menu bar.", (int)err];
        return NO;
    }
    EventHotKeyID hkID = { kHotKeySignature, kHotKeyID };
    err = RegisterEventHotKey((UInt32)kVK_Space, (UInt32)(controlKey | shiftKey), hkID, GetApplicationEventTarget(), 0, &gHotKeyRef);
    if (err != noErr) {
        RemoveEventHandler(gHotKeyHandlerRef);
        gHotKeyHandlerRef = NULL;
        gHotKeyErrorDetail = [NSString stringWithFormat:@"Shortcut ⌃⇧Space unavailable (OSStatus %d). Use the menu bar.", (int)err];
        return NO;
    }
    gHotKeyRegistered = YES;
    gHotKeyErrorDetail = nil;
    return YES;
}

#pragma mark - App & Recorder Delegate

@interface TFAppDelegate : NSObject <NSApplicationDelegate, NSMenuDelegate, AVAudioRecorderDelegate>
@end

@implementation TFAppDelegate

- (void)applicationDidFinishLaunching:(NSNotification *)notification {
    (void)notification;
    NSRunningApplication *front = [[NSWorkspace sharedWorkspace] frontmostApplication];
    gLastExternalApp = tf_is_self_app(front) ? nil : front;

    gAppActivateObserver = [[[NSWorkspace sharedWorkspace] notificationCenter]
        addObserverForName:NSWorkspaceDidActivateApplicationNotification
                    object:nil
                     queue:[NSOperationQueue mainQueue]
                usingBlock:^(NSNotification *note) {
                    NSRunningApplication *app = note.userInfo[NSWorkspaceApplicationKey];
                    if (app != nil && !tf_is_self_app(app)) {
                        gLastExternalApp = app;
                    }
                }];

    gMenu = [[NSMenu alloc] initWithTitle:@"TinyFlow"];
    gMenu.delegate = self;
    gMenu.autoenablesItems = NO;

    gStatusHeaderItem = [[NSMenuItem alloc] initWithTitle:@"TinyFlow — Ready" action:nil keyEquivalent:@""];
    gStatusHeaderItem.enabled = NO;
    [gMenu addItem:gStatusHeaderItem];

    gDetailItem = [[NSMenuItem alloc] initWithTitle:@"" action:nil keyEquivalent:@""];
    gDetailItem.enabled = NO;
    gDetailItem.hidden = YES;
    [gMenu addItem:gDetailItem];

    [gMenu addItem:[NSMenuItem separatorItem]];

    gToggleItem = [[NSMenuItem alloc] initWithTitle:@"Start Dictation (⌃⇧Space)" action:@selector(toggleDictation:) keyEquivalent:@""];
    gToggleItem.target = self;
    [gMenu addItem:gToggleItem];

    gAutoPasteItem = [[NSMenuItem alloc] initWithTitle:@"Enable Auto-Paste…" action:@selector(enableAutoPaste:) keyEquivalent:@""];
    gAutoPasteItem.target = self;
    [gMenu addItem:gAutoPasteItem];

    gMicSettingsItem = [[NSMenuItem alloc] initWithTitle:@"Microphone Settings…" action:@selector(openMicSettings:) keyEquivalent:@""];
    gMicSettingsItem.target = self;
    gMicSettingsItem.hidden = YES;
    [gMenu addItem:gMicSettingsItem];

    [gMenu addItem:[NSMenuItem separatorItem]];

    NSMenuItem *quitItem = [[NSMenuItem alloc] initWithTitle:@"Quit TinyFlow" action:@selector(quitApp:) keyEquivalent:@"q"];
    quitItem.target = self;
    [gMenu addItem:quitItem];

    gStatusItem = [[NSStatusBar systemStatusBar] statusItemWithLength:NSVariableStatusItemLength];
    gStatusItem.menu = gMenu;

    BOOL hotkeyOK = tf_register_hotkey();
    tf_refresh_menu();
    if (!hotkeyOK) {
        tf_dispatch_event(TF_HOTKEY_FAILED);
    }
}

- (void)applicationWillTerminate:(NSNotification *)notification {
    (void)notification;
    gCaptureGeneration++;
    tf_unregister_hotkey();
    if (gAppActivateObserver != nil) {
        [[[NSWorkspace sharedWorkspace] notificationCenter] removeObserver:gAppActivateObserver];
        gAppActivateObserver = nil;
    }
    tf_discard_capture();
    tf_remove_all_tracked_wavs();
}

- (void)menuNeedsUpdate:(NSMenu *)menu {
    (void)menu;
    tf_refresh_menu();
}

- (void)toggleDictation:(id)sender {
    (void)sender;
    tf_dispatch_event(TF_TOGGLE);
}

- (void)enableAutoPaste:(id)sender {
    (void)sender;
    tf_dispatch_event(TF_ENABLE_PASTE);
}

- (void)openMicSettings:(id)sender {
    (void)sender;
    tf_open_privacy_pane(@"x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone");
}

- (void)quitApp:(id)sender {
    (void)sender;
    [NSApp terminate:nil];
}

- (void)audioRecorderDidFinishRecording:(AVAudioRecorder *)recorder successfully:(BOOL)flag {
    if (recorder != gRecorder) {
        return;
    }
    gRecorder.delegate = nil;
    if (flag) {
        /* Keep gWavURL owned for tf_finish_capture. */
        tf_dispatch_event(TF_CAPTURE_ENDED);
    } else {
        tf_discard_capture();
        gLastErrorDetail = @"Recording stopped unexpectedly.";
        tf_dispatch_event(TF_CAPTURE_FAILED);
    }
}

- (void)audioRecorderEncodeErrorDidOccur:(AVAudioRecorder *)recorder error:(NSError *)error {
    if (recorder != gRecorder) {
        return;
    }
    tf_discard_capture();
    gLastErrorDetail = error.localizedDescription.length > 0
        ? error.localizedDescription
        : @"Audio encoding error.";
    tf_dispatch_event(TF_CAPTURE_FAILED);
}

@end

static TFAppDelegate *gAppDelegate = nil;

static void tf_begin_recording(uint64_t generation) {
    if (generation != gCaptureGeneration) {
        return;
    }
    tf_discard_capture();

    NSString *errText = nil;
    NSURL *wavURL = tf_make_temp_wav_url(&errText);
    if (wavURL == nil) {
        gLastErrorDetail = errText ?: @"Could not create temporary recording file.";
        tf_dispatch_event(TF_CAPTURE_FAILED);
        return;
    }

    NSDictionary *settings = @{
        AVFormatIDKey: @(kAudioFormatLinearPCM),
        AVSampleRateKey: @(16000.0),
        AVNumberOfChannelsKey: @(1),
        AVLinearPCMBitDepthKey: @(16),
        AVLinearPCMIsBigEndianKey: @NO,
        AVLinearPCMIsFloatKey: @NO,
        AVLinearPCMIsNonInterleaved: @NO,
    };

    NSError *err = nil;
    AVAudioRecorder *recorder = [[AVAudioRecorder alloc] initWithURL:wavURL settings:settings error:&err];
    if (recorder == nil || err != nil) {
        tf_remove_wav(wavURL);
        gLastErrorDetail = err.localizedDescription.length > 0
            ? err.localizedDescription
            : @"Could not initialize microphone recorder.";
        tf_dispatch_event(TF_CAPTURE_FAILED);
        return;
    }

    recorder.delegate = gAppDelegate;
    if (![recorder prepareToRecord] || ![recorder recordForDuration:kMaxCaptureDuration]) {
        recorder.delegate = nil;
        tf_remove_wav(wavURL);
        gLastErrorDetail = @"Could not start microphone recording.";
        tf_dispatch_event(TF_CAPTURE_FAILED);
        return;
    }

    gRecorder = recorder;
    gWavURL = wavURL;
    tf_dispatch_event(TF_CAPTURE_STARTED);
}

#pragma mark - Public Native Ports

void tf_run(void) {
    @autoreleasepool {
        if (gStarted) {
            return;
        }
        gStarted = YES;
        gAsrQueue = dispatch_queue_create("com.tinyflow.asr", DISPATCH_QUEUE_SERIAL);

        NSApplication *app = [NSApplication sharedApplication];
        [app setActivationPolicy:NSApplicationActivationPolicyAccessory];
        gAppDelegate = [[TFAppDelegate alloc] init];
        app.delegate = gAppDelegate;
        [app run];
    }
}

void tf_start_capture(void) {
    @autoreleasepool {
        tf_record_previous_app();
        gPendingTranscript = nil;
        gLastErrorDetail = nil;
        gMicPermissionDenied = NO;

        uint64_t generation = ++gCaptureGeneration;
        switch ([AVCaptureDevice authorizationStatusForMediaType:AVMediaTypeAudio]) {
            case AVAuthorizationStatusAuthorized:
                tf_begin_recording(generation);
                break;

            case AVAuthorizationStatusNotDetermined:
                [AVCaptureDevice requestAccessForMediaType:AVMediaTypeAudio completionHandler:^(BOOL granted) {
                    dispatch_async(dispatch_get_main_queue(), ^{
                        if (generation != gCaptureGeneration) {
                            return;
                        }
                        if (granted) {
                            gMicPermissionDenied = NO;
                            tf_begin_recording(generation);
                        } else {
                            gMicPermissionDenied = YES;
                            gLastErrorDetail = @"Microphone access denied. Grant permission in System Settings.";
                            tf_refresh_menu();
                            tf_dispatch_event(TF_CAPTURE_FAILED);
                        }
                    });
                }];
                break;

            case AVAuthorizationStatusDenied:
                gMicPermissionDenied = YES;
                gLastErrorDetail = @"Microphone access denied. Grant permission in System Settings.";
                tf_refresh_menu();
                tf_dispatch_event(TF_CAPTURE_FAILED);
                break;

            case AVAuthorizationStatusRestricted:
                gMicPermissionDenied = YES;
                gLastErrorDetail = @"Microphone access is restricted on this Mac.";
                tf_refresh_menu();
                tf_dispatch_event(TF_CAPTURE_FAILED);
                break;
        }
    }
}

void tf_finish_capture(void) {
    @autoreleasepool {
        gCaptureGeneration++;
        AVAudioRecorder *recorder = gRecorder;
        NSURL *wavURL = gWavURL;
        gRecorder = nil;
        gWavURL = nil;

        if (recorder != nil) {
            recorder.delegate = nil;
            if (recorder.recording) {
                [recorder stop];
            }
            recorder = nil;
        }

        if (wavURL == nil) {
            gLastErrorDetail = @"No recorded audio available.";
            tf_dispatch_event(TF_TRANSCRIPTION_FAILED);
            return;
        }

        NSString *wavPath = wavURL.path;
        NSDictionary *attrs = [[NSFileManager defaultManager] attributesOfItemAtPath:wavPath error:nil];
        unsigned long long fileSize = [attrs fileSize];
        if (fileSize <= 44) {
            tf_remove_wav(wavURL);
            gLastErrorDetail = @"No audio captured.";
            tf_dispatch_event(TF_NO_SPEECH);
            return;
        }

        NSString *modelPath = [[NSBundle mainBundle] pathForResource:@"en" ofType:@"bin"];
        if (modelPath.length == 0 || ![[NSFileManager defaultManager] isReadableFileAtPath:modelPath]) {
            tf_remove_wav(wavURL);
            gLastErrorDetail = @"Speech model Resources/en.bin not found in app bundle.";
            tf_dispatch_event(TF_TRANSCRIPTION_FAILED);
            return;
        }

        if (gAsrQueue == nil) {
            gAsrQueue = dispatch_queue_create("com.tinyflow.asr", DISPATCH_QUEUE_SERIAL);
        }

        tf_track_wav_path(wavPath);

        dispatch_async(gAsrQueue, ^{
            uint8_t *outBuf = (uint8_t *)malloc(kTranscriptCapacity);
            if (outBuf == NULL) {
                tf_untrack_and_remove_wav_path(wavPath);
                dispatch_async(dispatch_get_main_queue(), ^{
                    gLastErrorDetail = @"Out of memory during recognition.";
                    tf_dispatch_event(TF_TRANSCRIPTION_FAILED);
                });
                return;
            }

            int32_t result = tf_asr_transcribe(
                modelPath.fileSystemRepresentation,
                wavPath.fileSystemRepresentation,
                outBuf,
                kTranscriptCapacity
            );
            tf_untrack_and_remove_wav_path(wavPath);

            if (result < 0) {
                free(outBuf);
                dispatch_async(dispatch_get_main_queue(), ^{
                    gLastErrorDetail = [NSString stringWithFormat:@"Recognition failed (code %d).", result];
                    tf_dispatch_event(TF_TRANSCRIPTION_FAILED);
                });
                return;
            }

            if (result == 0) {
                free(outBuf);
                dispatch_async(dispatch_get_main_queue(), ^{
                    gLastErrorDetail = @"No speech detected.";
                    tf_dispatch_event(TF_NO_SPEECH);
                });
                return;
            }

            if ((size_t)result > kTranscriptCapacity) {
                free(outBuf);
                dispatch_async(dispatch_get_main_queue(), ^{
                    gLastErrorDetail = @"Recognition returned an invalid byte count.";
                    tf_dispatch_event(TF_TRANSCRIPTION_FAILED);
                });
                return;
            }

            NSString *raw = [[NSString alloc] initWithBytes:outBuf length:(NSUInteger)result encoding:NSUTF8StringEncoding];
            free(outBuf);

            if (raw == nil) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    gLastErrorDetail = @"Recognition returned invalid UTF-8 text.";
                    tf_dispatch_event(TF_TRANSCRIPTION_FAILED);
                });
                return;
            }

            NSString *trimmed = [raw stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
            if (trimmed.length == 0) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    gLastErrorDetail = @"No speech detected.";
                    tf_dispatch_event(TF_NO_SPEECH);
                });
                return;
            }

            dispatch_async(dispatch_get_main_queue(), ^{
                gPendingTranscript = trimmed;
                gLastErrorDetail = nil;
                tf_dispatch_event(TF_TRANSCRIPT_READY);
            });
        });
    }
}

void tf_deliver_transcript(void) {
    @autoreleasepool {
        NSString *transcript = gPendingTranscript;
        gPendingTranscript = nil;

        if (transcript.length == 0) {
            gLastOutcomeDetail = @"No transcript available to deliver.";
            tf_refresh_menu();
            return;
        }

        NSPasteboard *pb = [NSPasteboard generalPasteboard];
        [pb clearContents];
        if (![pb setString:transcript forType:NSPasteboardTypeString]) {
            gLastOutcomeDetail = @"Failed to copy transcript to clipboard.";
            tf_refresh_menu();
            return;
        }

        if (!AXIsProcessTrusted()) {
            gLastOutcomeDetail = @"Copied to clipboard. Enable Auto-Paste for direct insertion.";
            tf_refresh_menu();
            return;
        }

        NSRunningApplication *target = gPreviousApp;
        if (target == nil || target.isTerminated || tf_is_self_app(target)) {
            gLastOutcomeDetail = @"Copied to clipboard.";
            tf_refresh_menu();
            return;
        }

        NSRunningApplication *front = [[NSWorkspace sharedWorkspace] frontmostApplication];
        pid_t targetPid = target.processIdentifier;
        if (front == nil || front.processIdentifier != targetPid) {
            gLastOutcomeDetail = @"Copied to clipboard (previous app is no longer active).";
            tf_refresh_menu();
            return;
        }

        NSString *appName = target.localizedName.length > 0 ? target.localizedName : @"previous app";
        gLastOutcomeDetail = tf_post_cmd_v_to_pid(targetPid)
            ? [NSString stringWithFormat:@"Pasted into %@ (also on clipboard).", appName]
            : @"Copied to clipboard (could not send paste event).";
        tf_refresh_menu();
    }
}

void tf_show_status(uint32_t status) {
    @autoreleasepool {
        gStatus = status;
        tf_refresh_menu();
    }
}

void tf_prompt_accessibility(void) {
    @autoreleasepool {
        NSDictionary *options = @{ (__bridge id)kAXTrustedCheckOptionPrompt: @YES };
        if (AXIsProcessTrustedWithOptions((__bridge CFDictionaryRef)options)) {
            gLastOutcomeDetail = @"Auto-Paste is enabled.";
        } else {
            gLastOutcomeDetail = @"Allow TinyFlow in Accessibility settings to enable Auto-Paste.";
            tf_open_privacy_pane(@"x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility");
        }
        tf_refresh_menu();
    }
}
