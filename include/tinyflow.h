#ifndef TINYFLOW_H
#define TINYFLOW_H

#include <stddef.h>
#include <stdint.h>

enum TinyFlowEvent {
    TF_TOGGLE = 1,
    TF_CAPTURE_STARTED,
    TF_CAPTURE_FAILED,
    TF_TRANSCRIPT_READY,
    TF_NO_SPEECH,
    TF_TRANSCRIPTION_FAILED,
    TF_ENABLE_PASTE,
    TF_CAPTURE_ENDED,
    TF_HOTKEY_FAILED,
    TF_HOLD_START,
    TF_HOLD_END,
    TF_CANCEL,
};

enum TinyFlowStatus {
    TF_READY = 0,
    TF_STARTING,
    TF_RECORDING,
    TF_TRANSCRIBING,
    TF_MICROPHONE_ERROR,
    TF_EMPTY,
    TF_RECOGNITION_ERROR,
    TF_DONE,
    TF_HOTKEY_ERROR,
};

enum TinyFlowFnAction {
    TF_FN_ACTION_NONE = 0,
    TF_FN_ACTION_HOLD_START = 1,
    TF_FN_ACTION_HOLD_END = 2,
    TF_FN_ACTION_CANCEL = 3,
};

enum TinyFlowFnEventKind {
    TF_FN_EVENT_FLAGS_CHANGED = 1,
    TF_FN_EVENT_KEY_DOWN = 2,
    TF_FN_EVENT_TAP_TIMEOUT = 3,
    TF_FN_EVENT_TAP_USER_DISABLED = 4,
};

enum TinyFlowFnTapStatus {
    TF_FN_TAP_DISABLED = 0,
    TF_FN_TAP_ACTIVE = 1,
    TF_FN_TAP_PERMISSION_DENIED = 2,
    TF_FN_TAP_UNAVAILABLE = 3,
};

typedef struct TinyFlowFnState {
    uint8_t fn_down;
    uint8_t hold_active;
    uint8_t combo_cancelled;
} TinyFlowFnState;

typedef void (*TFFnActionCallback)(uint32_t action);
typedef void (*TFFnStatusCallback)(void);

uint32_t tf_dispatch(uint32_t state, uint32_t event);
void tf_run(void);
void tf_start_capture(void);
void tf_finish_capture(void);
void tf_cancel_capture(void);
void tf_deliver_transcript(void);
void tf_show_status(uint32_t status);
void tf_prompt_accessibility(void);

/* Pure Fn/Globe hold-to-talk recognizer (safe to test without CGEventTap). */
void tf_fn_state_reset(TinyFlowFnState *state);
uint32_t tf_fn_state_step(TinyFlowFnState *state,
                          uint32_t event_kind,
                          int64_t keycode,
                          uint64_t flags);

/* Listen-only CGEventTap controller (implemented in native/hotkey.m). */
void tf_fn_tap_configure(TFFnActionCallback on_action,
                         TFFnStatusCallback on_status_changed);
int tf_fn_tap_is_active(void);
uint32_t tf_fn_tap_status(void);
int tf_fn_tap_access_granted(void);
int tf_fn_tap_request_access(void);
int tf_fn_tap_set_enabled(int enabled);
int tf_fn_tap_retry(void);
void tf_fn_tap_reset_gesture(void);
void tf_fn_tap_shutdown(void);

/* Returns UTF-8 bytes written, zero for no speech, or a negative error code. */
int32_t tf_asr_transcribe(const char *model_path, const char *wav_path,
                          uint8_t *out, size_t capacity);

/* Copies the installed model path for a language (NULL/empty uses "en").
 * Returns 0 on success, -1 when the model is not installed or the buffer is too small. */
int tf_model_copy_installed_path(const char *language, char *out, size_t out_cap);

#endif
