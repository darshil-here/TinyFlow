#include "paste.h"

#include <stddef.h>

int tf_auto_paste_ready_from_flags(int post_event_access) {
    return post_event_access != 0 ? 1 : 0;
}

TFAutoPasteOutcome tf_auto_paste_evaluate(const TFAutoPasteInput *input) {
    if (input == NULL) {
        return TF_PASTE_FALLBACK_NO_TARGET_APP;
    }
    /* Explicit user preference Off remains meaningful even when granted. */
    if (!input->pref_enabled) {
        return TF_PASTE_FALLBACK_DISABLED;
    }
    /* Event-posting permission is independent of AX read trust. */
    if (!input->post_event_access) {
        return input->ax_trusted
            ? TF_PASTE_FALLBACK_POST_EVENT_MISMATCH
            : TF_PASTE_FALLBACK_NO_POST_EVENT_ACCESS;
    }
    if (!input->has_target_app) {
        return TF_PASTE_FALLBACK_NO_TARGET_APP;
    }
    if (input->frontmost_is_self) {
        return TF_PASTE_FALLBACK_SELF_FRONTMOST;
    }
    if (!input->frontmost_matches_target) {
        return TF_PASTE_FALLBACK_APP_CHANGED;
    }
    if (input->secure_event_input) {
        return TF_PASTE_FALLBACK_SECURE_INPUT;
    }
    if (input->ax_focus_is_secure) {
        return TF_PASTE_FALLBACK_SECURE_FIELD;
    }
    if (input->ax_trusted) {
        if (input->ax_api_disabled) {
            return TF_PASTE_FALLBACK_AX_UNAVAILABLE;
        }
        /*
         * Only block when focus was known at capture start and cannot be
         * verified now; a transient missing AX element is not reported as a
         * permission denial.
         */
        if (input->ax_focus_known_at_start) {
            if (!input->ax_focus_known_now) {
                return TF_PASTE_FALLBACK_FOCUS_UNVERIFIED;
            }
            if (!input->ax_focus_matches) {
                return TF_PASTE_FALLBACK_FOCUS_CHANGED;
            }
        }
    }
    return TF_PASTE_PROCEED;
}

const char *tf_auto_paste_fallback_message(TFAutoPasteOutcome outcome, int before_post) {
    switch (outcome) {
        case TF_PASTE_PROCEED:
            return "";
        case TF_PASTE_FALLBACK_DISABLED:
            return "Copied to clipboard (auto-paste is off).";
        case TF_PASTE_FALLBACK_NO_POST_EVENT_ACCESS:
            return "Copied to clipboard (Accessibility blocked; allow or re-add this app and relaunch).";
        case TF_PASTE_FALLBACK_POST_EVENT_MISMATCH:
            return "Copied to clipboard (event posting blocked; remove and re-add this app in Accessibility, then relaunch).";
        case TF_PASTE_FALLBACK_NO_TARGET_APP:
            return "Copied to clipboard (no target app active).";
        case TF_PASTE_FALLBACK_SELF_FRONTMOST:
            return before_post
                ? "Copied to clipboard (TinyFlow window became active before paste)."
                : "Copied to clipboard (TinyFlow window is active).";
        case TF_PASTE_FALLBACK_APP_CHANGED:
            return before_post
                ? "Copied to clipboard (active app changed before paste)."
                : "Copied to clipboard (active app changed).";
        case TF_PASTE_FALLBACK_SECURE_INPUT:
            return "Copied to clipboard (secure input active).";
        case TF_PASTE_FALLBACK_SECURE_FIELD:
            return "Copied to clipboard (secure text field).";
        case TF_PASTE_FALLBACK_AX_UNAVAILABLE:
            return "Copied to clipboard (Accessibility unavailable for focus check).";
        case TF_PASTE_FALLBACK_FOCUS_UNVERIFIED:
            return "Copied to clipboard (could not verify focused field).";
        case TF_PASTE_FALLBACK_FOCUS_CHANGED:
            return before_post
                ? "Copied to clipboard (focus changed before paste)."
                : "Copied to clipboard (focused field changed).";
    }
    return "Copied to clipboard.";
}

TFAutoPasteMenuMode tf_auto_paste_menu_mode(int pref_enabled,
                                            int post_event_access,
                                            int ax_trusted) {
    if (!pref_enabled) {
        return TF_PASTE_MENU_OFF;
    }
    if (!post_event_access) {
        return ax_trusted
            ? TF_PASTE_MENU_FIX_MISMATCH
            : TF_PASTE_MENU_NEEDS_PERMISSION;
    }
    if (!ax_trusted) {
        return TF_PASTE_MENU_READY_NO_AX;
    }
    return TF_PASTE_MENU_ENABLED;
}

TFFnMenuMode tf_fn_menu_mode(int pref_enabled,
                             int listen_access,
                             int tap_active) {
    if (!pref_enabled) {
        return TF_FN_MENU_OFF;
    }
    if (tap_active) {
        return TF_FN_MENU_READY;
    }
    return listen_access
        ? TF_FN_MENU_LISTENER_FAILED
        : TF_FN_MENU_NEEDS_PERMISSION;
}

int tf_auto_paste_should_restore_clipboard(int posted_ok, int can_restore) {
    return (posted_ok != 0 && can_restore != 0) ? 1 : 0;
}
