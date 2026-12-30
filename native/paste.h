#ifndef TINYFLOW_PASTE_H
#define TINYFLOW_PASTE_H

#include <stdint.h>

typedef enum TFAutoPasteOutcome {
    TF_PASTE_PROCEED = 0,
    TF_PASTE_FALLBACK_DISABLED,
    TF_PASTE_FALLBACK_NO_POST_EVENT_ACCESS,
    TF_PASTE_FALLBACK_POST_EVENT_MISMATCH,
    TF_PASTE_FALLBACK_NO_TARGET_APP,
    TF_PASTE_FALLBACK_SELF_FRONTMOST,
    TF_PASTE_FALLBACK_APP_CHANGED,
    TF_PASTE_FALLBACK_SECURE_INPUT,
    TF_PASTE_FALLBACK_SECURE_FIELD,
    TF_PASTE_FALLBACK_AX_UNAVAILABLE,
    TF_PASTE_FALLBACK_FOCUS_UNVERIFIED,
    TF_PASTE_FALLBACK_FOCUS_CHANGED,
} TFAutoPasteOutcome;

typedef enum TFAutoPasteMenuMode {
    TF_PASTE_MENU_OFF = 0,
    TF_PASTE_MENU_NEEDS_PERMISSION,
    TF_PASTE_MENU_FIX_MISMATCH,
    TF_PASTE_MENU_READY_NO_AX,
    TF_PASTE_MENU_ENABLED,
} TFAutoPasteMenuMode;

typedef enum TFFnMenuMode {
    TF_FN_MENU_OFF = 0,
    TF_FN_MENU_NEEDS_PERMISSION,
    TF_FN_MENU_LISTENER_FAILED,
    TF_FN_MENU_READY,
} TFFnMenuMode;

typedef struct TFAutoPasteInput {
    uint8_t pref_enabled;
    uint8_t post_event_access;
    uint8_t ax_trusted;
    uint8_t has_target_app;
    uint8_t frontmost_is_self;
    uint8_t frontmost_matches_target;
    uint8_t secure_event_input;
    uint8_t ax_focus_known_at_start;
    uint8_t ax_focus_known_now;
    uint8_t ax_focus_is_secure;
    uint8_t ax_focus_matches;
    uint8_t ax_api_disabled;
} TFAutoPasteInput;

/*
 * Pure auto-paste policy helpers (no TCC, AX, or CGEvent calls).
 * Event-posting readiness reflects CGPreflightPostEventAccess(), distinct from
 * AX read access (AXIsProcessTrusted()) and independent of the user preference.
 */
int tf_auto_paste_ready_from_flags(int post_event_access);
TFAutoPasteOutcome tf_auto_paste_evaluate(const TFAutoPasteInput *input);
const char *tf_auto_paste_fallback_message(TFAutoPasteOutcome outcome, int before_post);
TFAutoPasteMenuMode tf_auto_paste_menu_mode(int pref_enabled,
                                            int post_event_access,
                                            int ax_trusted);
TFFnMenuMode tf_fn_menu_mode(int pref_enabled,
                             int listen_access,
                             int tap_active);
int tf_auto_paste_should_restore_clipboard(int posted_ok, int can_restore);

#endif
