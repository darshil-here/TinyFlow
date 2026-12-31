#ifndef TINYFLOW_UI_H
#define TINYFLOW_UI_H

#import <AppKit/AppKit.h>

#include "tinyflow.h"
#include "tinyflow-settings.h"

NS_ASSUME_NONNULL_BEGIN

// The UI, capture coordinator, and preference accessors run on the main thread.
typedef void (^TFPracticeReceiver)(NSString *transcript);
typedef void (^TFAudioEnded)(NSError * _Nullable error);
typedef void (^TFAudioChunkHandler)(NSData *chunk);

@interface TFAudioCapture : NSObject
// Optional live 16 kHz mono Float32 chunks copied and delivered off the audio
// thread as capture progresses. Set before startWithDeviceUID:ended:error:.
@property (nonatomic, copy, nullable) TFAudioChunkHandler chunkHandler;
- (BOOL)startWithDeviceUID:(NSString *)deviceUID
                    ended:(TFAudioEnded)ended
                    error:(NSError * _Nullable * _Nullable)error;
// Stops capture and returns native-endian float samples at 16 kHz, mono.
- (NSData *)stop;
- (void)cancel;
// Bounded real-time normalized microphone level in [0.0, 1.0] (0.0 when inactive).
- (float)currentLevel;
@end

// Computes a bounded [0.0, 1.0] perceptual level from 16 kHz mono Float32 samples.
float tf_audio_compute_level(const float * _Nullable samples, size_t sample_count);

// Warm idle capture lifecycle (used when "Turn off mic when not dictating" is OFF)
// and other-audio suppression (mute / lower volume) while dictating.
void tf_audio_release_warm_idle(void);
void tf_audio_preferences_changed(void);
void tf_audio_other_audio_begin(void);
void tf_audio_other_audio_end(void);
void tf_audio_shutdown(void);

// Each entry has a persistent "uid" and a localized "name".
NSArray<NSDictionary<NSString *, NSString *> *> *tf_microphone_options(void);

// Warms the shared model cache without decoding audio. Returns 0 on success or
// -1/-2/-3 for invalid path, missing model/VAD, or load failure.
int32_t tf_asr_preload(const char * _Nullable model_path);

// Called on the serial recognition queue. Returns UTF-8 bytes, silence, or an error.
int32_t tf_asr_transcribe_pcm(const char *model_path, const char *language,
                              const char * _Nullable context, const float *samples,
                              size_t sample_count, uint8_t *out, size_t capacity);

// Live streaming preview API. All operations must run on the serial recognition
// queue (the same queue as tf_asr_preload/tf_asr_transcribe_pcm) and a stream
// must be finished and freed before starting final full-context transcription.
// The final transcript still comes from tf_asr_transcribe_pcm().
typedef struct tf_asr_stream tf_asr_stream;
typedef void (^TFAsrStreamUpdate)(NSString *committed, NSString *partial);

// Starts a live session using the shared cached model/VAD. Returns NULL on
// failure; *out_error (when non-NULL) receives -1 invalid argument, -2 missing
// model/VAD, or -3 model/session load failure.
tf_asr_stream * _Nullable tf_asr_stream_start(const char * _Nullable model_path,
                                              const char * _Nullable language,
                                              const char * _Nullable context,
                                              TFAsrStreamUpdate _Nullable on_update,
                                              int32_t * _Nullable out_error);

// Pushes 16 kHz mono Float32 PCM. Returns 0 on success or a negative error
// (-1 invalid stream/state/argument, -6 too many frames, -7 malformed event
// JSON, -8 preview text exceeds internal bound). Empty chunks are no-ops.
int32_t tf_asr_stream_push(tf_asr_stream * _Nullable stream,
                           const float * _Nullable samples,
                           size_t sample_count);

// Finishes the stream once. Repeated calls are safe and return 0.
int32_t tf_asr_stream_finish(tf_asr_stream * _Nullable stream);

// Frees the stream and reschedules idle model eviction. Safe with NULL and
// repeated calls.
void tf_asr_stream_free(tf_asr_stream * _Nullable stream);

// Live preview text for the compact recording bubble (main thread).
void tf_update_live_preview(NSString * _Nullable committed, NSString * _Nullable partial);

// Window and settings implementation.
NSInteger tf_duplicate_instance_count(void);
void tf_show_settings(void);
void tf_show_setup(void);
void tf_show_setup_if_needed(void);
enum TinyFlowOverlayMode {
    TF_OVERLAY_STANDARD = 0,
    TF_OVERLAY_FN_BUBBLE = 1,
    TF_OVERLAY_SUPPRESSED = 2,
};

typedef float (*TFAudioLevelProvider)(void);

TFPracticeReceiver _Nullable tf_capture_practice_receiver(void);
void tf_update_overlay(uint32_t status, NSString *detail, NSStatusBarButton * _Nullable anchor);
void tf_update_overlay_with_mode(uint32_t status,
                                 NSString *detail,
                                 NSStatusBarButton * _Nullable anchor,
                                 uint32_t mode,
                                 TFAudioLevelProvider _Nullable level_provider);

// Display helpers for the optional Carbon toggle shortcut.
NSArray<NSString *> *tf_toggle_shortcut_keycap_titles(TinyFlowToggleShortcut shortcut);
NSString *tf_toggle_shortcut_display(TinyFlowToggleShortcut shortcut);
NSString *tf_toggle_shortcut_accessibility_label(TinyFlowToggleShortcut shortcut);

// Display helpers for the configurable dictation shortcut family/side/mode.
NSString *tf_shortcut_family_display_name(TFShortcutKeyFamily family);
NSString *tf_shortcut_side_display_name(TFShortcutSide side);
NSString *tf_shortcut_key_display_name(TFShortcutKeyFamily family, TFShortcutSide side);
NSString *tf_shortcut_mode_display_name(TFShortcutMode mode);
NSString *tf_shortcut_mode_phrase(TFShortcutKeyFamily family, TFShortcutSide side, TFShortcutMode mode);
NSArray<NSString *> *tf_shortcut_keycap_titles(TFShortcutKeyFamily family, TFShortcutSide side);

// Main-thread actions and permission indicators used by setup and settings.
NSString *tf_bundle_version_label(void);
NSString *tf_diagnostics_text(void);
BOOL tf_copy_diagnostics_text(void);
BOOL tf_has_last_transcript(void);
BOOL tf_copy_last_transcript(void);
void tf_request_dictation_toggle(void);
void tf_request_fn_access(void);
BOOL tf_fn_access_ready(void);
BOOL tf_fn_listen_access_granted(void);
BOOL tf_toggle_shortcut_try_register(int32_t keycode,
                                     uint32_t modifiers,
                                     NSString * _Nullable * _Nullable errorMessage);
BOOL tf_toggle_shortcut_registered(void);
NSString * _Nullable tf_toggle_shortcut_error_message(void);
BOOL tf_auto_paste_access_ready(void);
BOOL tf_auto_paste_ax_trusted(void);
void tf_input_preferences_changed(void);
void tf_relaunch_app(void);

// Optional per-app context settings.
NSView *tf_agent_settings_view(void);
NSString *tf_agent_context(NSRunningApplication * _Nullable application);

NS_ASSUME_NONNULL_END

#endif
