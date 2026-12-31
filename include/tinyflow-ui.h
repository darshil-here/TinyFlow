#ifndef TINYFLOW_UI_H
#define TINYFLOW_UI_H

#import <AppKit/AppKit.h>

#include "tinyflow.h"

NS_ASSUME_NONNULL_BEGIN

// The UI, capture coordinator, and preference accessors run on the main thread.
typedef void (^TFPracticeReceiver)(NSString *transcript);
typedef void (^TFAudioEnded)(NSError * _Nullable error);

@interface TFAudioCapture : NSObject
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

// Each entry has a persistent "uid" and a localized "name".
NSArray<NSDictionary<NSString *, NSString *> *> *tf_microphone_options(void);

// Warms the shared model cache without decoding audio. Returns 0 on success or
// -1/-2/-3 for invalid path, missing model/VAD, or load failure.
int32_t tf_asr_preload(const char * _Nullable model_path);

// Called on the serial recognition queue. Returns UTF-8 bytes, silence, or an error.
int32_t tf_asr_transcribe_pcm(const char *model_path, const char *language,
                              const char * _Nullable context, const float *samples,
                              size_t sample_count, uint8_t *out, size_t capacity);

// Window and settings implementation.
NSString *tf_setting_language(void);
NSString *tf_setting_microphone_uid(void);
uint32_t tf_setting_dictation_key(void);
BOOL tf_setting_double_tap_enabled(void);
TinyFlowToggleShortcut tf_setting_toggle_shortcut(void);
BOOL tf_setting_auto_paste(void);
BOOL tf_setting_launch_at_login(void);
BOOL tf_setting_sound_effects(void);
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

// Vocabulary and optional per-app context settings.
void tf_show_vocabulary(void);
NSView *tf_vocabulary_settings_view(void);
NSView *tf_agent_settings_view(void);
NSString *tf_vocabulary_context(NSString *language);
NSString *tf_vocabulary_apply(NSString *text, NSString *language);
void tf_vocabulary_record_transcript(NSString *text, NSString *language);
NSString *tf_agent_context(NSRunningApplication * _Nullable application);

NS_ASSUME_NONNULL_END

#endif
