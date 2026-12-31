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
    TF_FN_ACTION_TOGGLE = 4,
    TF_FN_ACTION_ESCAPE = 5,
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

enum TinyFlowDictationKey {
    TF_DICTATION_KEY_OFF = 0,
    TF_DICTATION_KEY_RIGHT_OPTION = 1,
    TF_DICTATION_KEY_LEFT_OPTION = 2,
    TF_DICTATION_KEY_FN = 3,
    TF_DICTATION_KEY_RIGHT_COMMAND = 4,
    TF_DICTATION_KEY_RIGHT_CONTROL = 5,
    TF_DICTATION_KEY_RIGHT_SHIFT = 6,
};

/* Numeric shortcut contract shared with TFShortcutKeyFamily/Side/Mode. */
enum TinyFlowShortcutFamilyValue {
    TF_SHORTCUT_FAMILY_OPTION = 0,
    TF_SHORTCUT_FAMILY_FN = 1,
    TF_SHORTCUT_FAMILY_COMMAND = 2,
    TF_SHORTCUT_FAMILY_CONTROL = 3,
    TF_SHORTCUT_FAMILY_SHIFT = 4,
    TF_SHORTCUT_FAMILY_OFF = 5,
};

enum TinyFlowShortcutSideValue {
    TF_SHORTCUT_SIDE_LEFT = 0,
    TF_SHORTCUT_SIDE_RIGHT = 1,
    TF_SHORTCUT_SIDE_EITHER = 2,
};

enum TinyFlowShortcutModeValue {
    TF_SHORTCUT_MODE_HOLD = 0,
    TF_SHORTCUT_MODE_DOUBLE_TAP = 1,
    TF_SHORTCUT_MODE_HOLD_OR_DOUBLE_TAP = 2,
};

typedef struct TinyFlowFnState {
    uint32_t trigger_key;
    uint8_t double_tap_enabled;
    int32_t key_family;
    int32_t key_side;
    int32_t mode;
    int64_t active_keycode;
    uint8_t trigger_down;
    uint8_t hold_active;
    uint8_t combo_cancelled;
    uint8_t last_tap_valid;
    uint8_t tap_candidate;
    int64_t press_ms;
    int64_t last_tap_ms;
    uint64_t modifiers_down;
} TinyFlowFnState;

#define TF_FN_HOLD_DELAY_MS 135
#define TF_FN_DOUBLE_TAP_WINDOW_MS 350

typedef struct TinyFlowToggleShortcut {
    int32_t keycode;    /* -1 when unset */
    uint32_t modifiers; /* Carbon modifier mask: cmdKey|shiftKey|optionKey|controlKey */
} TinyFlowToggleShortcut;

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

/* Modifier dictation-key mapping (implemented in native/shortcuts.m). */
uint32_t tf_dictation_key_from_pref(const char *value);
const char *tf_dictation_key_pref_value(uint32_t key);
const char *tf_dictation_key_name(uint32_t key);
int64_t tf_dictation_key_keycode(uint32_t key);
uint64_t tf_dictation_key_flag_mask(uint32_t key);

/* Family/side/mode shortcut model (implemented in native/shortcuts.m). */
uint64_t tf_shortcut_family_flag_mask(int family);
int64_t tf_shortcut_family_left_keycode(int family);
int64_t tf_shortcut_family_right_keycode(int family);
int tf_shortcut_keycode_matches(int family, int side, int64_t keycode);

/* Optional Carbon toggle shortcut validation/encoding helpers. */
TinyFlowToggleShortcut tf_toggle_shortcut_none(void);
int tf_toggle_shortcut_is_none(TinyFlowToggleShortcut shortcut);
int tf_toggle_shortcut_is_valid(TinyFlowToggleShortcut shortcut);
int tf_toggle_shortcut_is_function_key(int32_t keycode);
int tf_toggle_shortcut_equal(TinyFlowToggleShortcut a, TinyFlowToggleShortcut b);
int tf_toggle_shortcut_encode(TinyFlowToggleShortcut shortcut, char *out, size_t capacity);
int tf_toggle_shortcut_decode(const char *text, TinyFlowToggleShortcut *out);

/* Pure modifier hold/double-tap gesture recognizer (safe to test without CGEventTap). */
void tf_fn_state_reset(TinyFlowFnState *state);
void tf_fn_state_configure(TinyFlowFnState *state, uint32_t trigger_key, int double_tap_enabled);
void tf_fn_state_configure_shortcut(TinyFlowFnState *state, int family, int side, int mode);
uint32_t tf_fn_state_step(TinyFlowFnState *state,
                          uint32_t event_kind,
                          int64_t keycode,
                          uint64_t flags,
                          int64_t now_ms);

/* Listen-only CGEventTap controller (implemented in native/hotkey.m). */
void tf_fn_tap_configure(TFFnActionCallback on_action,
                         TFFnStatusCallback on_status_changed);
void tf_fn_tap_set_trigger(uint32_t trigger_key, int double_tap_enabled);
void tf_fn_tap_set_shortcut(int family, int side, int mode);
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
