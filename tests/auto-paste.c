#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "../native/paste.h"

static TFAutoPasteInput base_ready_input(void) {
    TFAutoPasteInput in;
    memset(&in, 0, sizeof(in));
    in.pref_enabled = 1;
    in.post_event_access = 1;
    in.ax_trusted = 1;
    in.has_target_app = 1;
    in.frontmost_is_self = 0;
    in.frontmost_matches_target = 1;
    in.secure_event_input = 0;
    in.ax_focus_known_at_start = 1;
    in.ax_focus_known_now = 1;
    in.ax_focus_is_secure = 0;
    in.ax_focus_matches = 1;
    in.ax_api_disabled = 0;
    return in;
}

static void expect_outcome(const TFAutoPasteInput *in,
                           TFAutoPasteOutcome expected,
                           const char *label) {
    TFAutoPasteOutcome actual = tf_auto_paste_evaluate(in);
    if (actual != expected) {
        fprintf(stderr, "FAIL %s: expected outcome %d, got %d\n",
                label, (int)expected, (int)actual);
        exit(EXIT_FAILURE);
    }
}

static void expect_int(int actual, int expected, const char *label) {
    if (actual != expected) {
        fprintf(stderr, "FAIL %s: expected %d, got %d\n",
                label, expected, actual);
        exit(EXIT_FAILURE);
    }
}

static void expect_contains(const char *haystack, const char *needle, const char *label) {
    if (haystack == NULL || strstr(haystack, needle) == NULL) {
        fprintf(stderr, "FAIL %s: expected \"%s\" to contain \"%s\"\n",
                label, haystack ? haystack : "(null)", needle);
        exit(EXIT_FAILURE);
    }
}

static void expect_not_contains(const char *haystack, const char *needle, const char *label) {
    if (haystack != NULL && strstr(haystack, needle) != NULL) {
        fprintf(stderr, "FAIL %s: expected \"%s\" not to contain \"%s\"\n",
                label, haystack, needle);
        exit(EXIT_FAILURE);
    }
}

int main(void) {
    /* 1. Default ON preference is independent of actual PostEvent permission. */
    TFAutoPasteInput in = base_ready_input();
    in.pref_enabled = 1;
    in.post_event_access = 0;
    in.ax_trusted = 0;
    expect_int(tf_auto_paste_ready_from_flags(in.post_event_access), 0,
               "pref ON without PostEvent is not ready");
    expect_outcome(&in, TF_PASTE_FALLBACK_NO_POST_EVENT_ACCESS,
                   "pref ON without PostEvent falls back with permission reason");
    expect_int((int)tf_auto_paste_menu_mode(1, 0, 0),
               (int)TF_PASTE_MENU_NEEDS_PERMISSION,
               "menu shows needs permission when pref ON and ungranted");
    expect_int(tf_auto_paste_should_restore_clipboard(0, 1), 0,
               "never restore clipboard when paste did not post");

    /* 2. AXIsProcessTrusted alone is NOT sufficient if PostEvent is denied. */
    in = base_ready_input();
    in.post_event_access = 0;
    in.ax_trusted = 1;
    expect_int(tf_auto_paste_ready_from_flags(in.post_event_access), 0,
               "AX trust without PostEvent is not ready");
    expect_outcome(&in, TF_PASTE_FALLBACK_POST_EVENT_MISMATCH,
                   "AX trust without PostEvent falls back as mismatch");
    expect_contains(tf_auto_paste_fallback_message(TF_PASTE_FALLBACK_POST_EVENT_MISMATCH, 0),
                    "remove and re-add",
                    "mismatch message gives Sequoia/ad-hoc regrant guidance");
    expect_int((int)tf_auto_paste_menu_mode(1, 0, 1),
               (int)TF_PASTE_MENU_FIX_MISMATCH,
               "menu enables fix action on AX/PostEvent mismatch");

    /* 3. Explicit saved Off remains meaningful even when both permissions granted. */
    in = base_ready_input();
    in.pref_enabled = 0;
    in.post_event_access = 1;
    in.ax_trusted = 1;
    expect_int(tf_auto_paste_ready_from_flags(in.post_event_access), 1,
               "readiness reflects OS permission independently of saved Off");
    expect_outcome(&in, TF_PASTE_FALLBACK_DISABLED,
                   "explicit saved Off stays off even when permitted");
    expect_int((int)tf_auto_paste_menu_mode(0, 1, 1),
               (int)TF_PASTE_MENU_OFF,
               "menu shows Off when explicitly disabled");

    /* 4. PostEvent granted without AX trust still reports ready and enforces app/secure-input safety. */
    in = base_ready_input();
    in.ax_trusted = 0;
    in.ax_focus_known_at_start = 0;
    in.ax_focus_known_now = 0;
    expect_int(tf_auto_paste_ready_from_flags(in.post_event_access), 1,
               "PostEvent granted reports ready even without AX read trust");
    expect_outcome(&in, TF_PASTE_PROCEED,
                   "PostEvent without AX proceeds when same app and no secure input");
    expect_int((int)tf_auto_paste_menu_mode(1, 1, 0),
               (int)TF_PASTE_MENU_READY_NO_AX,
               "menu distinguishes ready without AX check");

    /* 5. TinyFlow's own setup/settings window frontmost produces explicit fallback. */
    in = base_ready_input();
    in.frontmost_is_self = 1;
    in.frontmost_matches_target = 0;
    expect_outcome(&in, TF_PASTE_FALLBACK_SELF_FRONTMOST,
                   "own setup window frontmost falls back explicitly");
    expect_contains(tf_auto_paste_fallback_message(TF_PASTE_FALLBACK_SELF_FRONTMOST, 0),
                    "TinyFlow window is active",
                    "self-frontmost message is explicit");

    /* 6. Active external app changed produces explicit fallback. */
    in = base_ready_input();
    in.frontmost_matches_target = 0;
    expect_outcome(&in, TF_PASTE_FALLBACK_APP_CHANGED,
                   "active app changed falls back");

    /* 7. No external target app produces explicit fallback. */
    in = base_ready_input();
    in.has_target_app = 0;
    in.frontmost_matches_target = 0;
    expect_outcome(&in, TF_PASTE_FALLBACK_NO_TARGET_APP,
                   "missing target app falls back");

    /* 8. Secure Event Input and secure AX field both block pasting. */
    in = base_ready_input();
    in.secure_event_input = 1;
    expect_outcome(&in, TF_PASTE_FALLBACK_SECURE_INPUT,
                   "global secure event input blocks paste");
    in = base_ready_input();
    in.ax_focus_is_secure = 1;
    expect_outcome(&in, TF_PASTE_FALLBACK_SECURE_FIELD,
                   "AX secure text field blocks paste");

    /* 9. Transient AX retrieval failure is NOT treated as permission denial. */
    in = base_ready_input();
    in.ax_focus_known_at_start = 1;
    in.ax_focus_known_now = 0;
    in.ax_api_disabled = 0;
    expect_outcome(&in, TF_PASTE_FALLBACK_FOCUS_UNVERIFIED,
                   "transient AX failure with known start focus falls back as unverified");
    expect_not_contains(tf_auto_paste_fallback_message(TF_PASTE_FALLBACK_FOCUS_UNVERIFIED, 0),
                        "Allow Accessibility",
                        "unverified focus must not blame permission denial");

    in = base_ready_input();
    in.ax_focus_known_at_start = 0;
    in.ax_focus_known_now = 0;
    in.ax_api_disabled = 0;
    expect_outcome(&in, TF_PASTE_PROCEED,
                   "transient missing AX element at start and end does not deny paste");

    /* 10. Explicit kAXErrorAPIDisabled is distinguished from transient retrieval failure. */
    in = base_ready_input();
    in.ax_focus_known_at_start = 0;
    in.ax_focus_known_now = 0;
    in.ax_api_disabled = 1;
    expect_outcome(&in, TF_PASTE_FALLBACK_AX_UNAVAILABLE,
                   "explicit AX API disabled stops paste safely");

    /* 11. Focus changed blocks paste. */
    in = base_ready_input();
    in.ax_focus_matches = 0;
    expect_outcome(&in, TF_PASTE_FALLBACK_FOCUS_CHANGED,
                   "changed focused field blocks paste");

    /* 12. Happy path proceeds and restores clipboard only when posted and restorable. */
    in = base_ready_input();
    expect_outcome(&in, TF_PASTE_PROCEED, "ready same-app same-focus proceeds");
    expect_int((int)tf_auto_paste_menu_mode(1, 1, 1),
               (int)TF_PASTE_MENU_ENABLED,
               "menu shows enabled when pref ON and both permissions granted");
    expect_int(tf_auto_paste_should_restore_clipboard(1, 1), 1,
               "restore scheduled only when posted and restorable");
    expect_int(tf_auto_paste_should_restore_clipboard(1, 0), 0,
               "restore skipped when clipboard snapshot not allowed");

    /* 13. Every copy-fallback message leads with the explicit "Copied — press ⌘V" action. */
    {
        const char *prefix = "Copied — press ⌘V";
        size_t prefix_len = strlen(prefix);
        for (int outcome = (int)TF_PASTE_FALLBACK_DISABLED;
             outcome <= (int)TF_PASTE_FALLBACK_FOCUS_CHANGED;
             outcome++) {
            const char *before = tf_auto_paste_fallback_message((TFAutoPasteOutcome)outcome, 0);
            const char *after = tf_auto_paste_fallback_message((TFAutoPasteOutcome)outcome, 1);
            if (strncmp(before, prefix, prefix_len) != 0 ||
                strncmp(after, prefix, prefix_len) != 0) {
                fprintf(stderr, "FAIL copy-fallback prefix for outcome %d: before=\"%s\" after=\"%s\"\n",
                        outcome, before, after);
                exit(EXIT_FAILURE);
            }
        }
        expect_contains(tf_auto_paste_fallback_message(TF_PASTE_FALLBACK_DISABLED, 0),
                        "Copied — press ⌘V (auto-paste is off).",
                        "disabled fallback leads with Copied — press ⌘V and keeps reason");
        expect_contains(tf_auto_paste_fallback_message(TF_PASTE_FALLBACK_SECURE_INPUT, 0),
                        "Copied — press ⌘V (secure input active).",
                        "secure input fallback leads with Copied — press ⌘V and keeps reason");
    }

    /* 14. Fn menu mode distinguishes Off, blocked/stale, listener-failed, and true ready. */
    expect_int((int)tf_fn_menu_mode(0, 0, 0), (int)TF_FN_MENU_OFF, "Fn pref OFF while denied");
    expect_int((int)tf_fn_menu_mode(0, 1, 1), (int)TF_FN_MENU_OFF, "Fn pref OFF while ready");
    expect_int((int)tf_fn_menu_mode(1, 0, 0), (int)TF_FN_MENU_NEEDS_PERMISSION,
               "Fn pref ON with listen preflight denied");
    expect_int((int)tf_fn_menu_mode(1, 1, 0), (int)TF_FN_MENU_LISTENER_FAILED,
               "Fn pref ON with listen preflight allowed but tap inactive");
    expect_int((int)tf_fn_menu_mode(1, 1, 1), (int)TF_FN_MENU_READY,
               "Fn pref ON with listen preflight allowed and tap active");
    expect_int((int)tf_fn_menu_mode(1, 0, 1), (int)TF_FN_MENU_READY,
               "Fn pref ON with live active tap reports ready");

    puts("Auto-paste decision regression tests passed.");
    return EXIT_SUCCESS;
}
