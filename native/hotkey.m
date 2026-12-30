#import <ApplicationServices/ApplicationServices.h>
#import <Carbon/Carbon.h>
#import <CoreFoundation/CoreFoundation.h>
#import <Foundation/Foundation.h>

#include "../include/tinyflow.h"

/*
 * Listen-only Fn/Globe hold-to-talk controller.
 *
 * Security & privacy invariants:
 * - Never logs keycodes, flags, or event contents.
 * - Uses kCGEventTapOptionListenOnly and returns events unmodified.
 * - Gates CGEventTapCreate behind CGPreflightListenEventAccess() so creating
 *   or enabling the tap never triggers an implicit Input Monitoring prompt.
 * - Calls CGRequestListenEventAccess() only from tf_fn_tap_request_access(),
 *   which is wired strictly to explicit user controls.
 */

static const uint64_t kTFChordModifierMask =
    kCGEventFlagMaskShift |
    kCGEventFlagMaskControl |
    kCGEventFlagMaskAlternate |
    kCGEventFlagMaskCommand |
    kCGEventFlagMaskHelp;

static TinyFlowFnState gFnState = { 0, 0, 0 };
static CFMachPortRef gFnEventTap = NULL;
static CFRunLoopSourceRef gFnRunLoopSource = NULL;
static uint64_t gFnTapGeneration = 0;
static BOOL gFnTapDesired = NO;
static TFFnActionCallback gOnFnAction = NULL;
static TFFnStatusCallback gOnFnStatusChanged = NULL;

void tf_fn_state_reset(TinyFlowFnState *state) {
    if (state == NULL) {
        return;
    }
    state->fn_down = 0;
    state->hold_active = 0;
    state->combo_cancelled = 0;
}

uint32_t tf_fn_state_step(TinyFlowFnState *state,
                          uint32_t event_kind,
                          int64_t keycode,
                          uint64_t flags) {
    if (state == NULL) {
        return TF_FN_ACTION_NONE;
    }

    switch (event_kind) {
        case TF_FN_EVENT_TAP_TIMEOUT:
        case TF_FN_EVENT_TAP_USER_DISABLED: {
            uint8_t was_active = state->hold_active;
            tf_fn_state_reset(state);
            return was_active ? TF_FN_ACTION_CANCEL : TF_FN_ACTION_NONE;
        }

        case TF_FN_EVENT_KEY_DOWN: {
            if (!state->fn_down) {
                return TF_FN_ACTION_NONE;
            }
            uint8_t was_active = state->hold_active;
            state->hold_active = 0;
            state->combo_cancelled = 1;
            return was_active ? TF_FN_ACTION_CANCEL : TF_FN_ACTION_NONE;
        }

        case TF_FN_EVENT_FLAGS_CHANGED: {
            BOOL fn_bit = (flags & kCGEventFlagMaskSecondaryFn) != 0;
            BOOL has_chord_mod = (flags & kTFChordModifierMask) != 0;

            if (keycode == (int64_t)kVK_Function) {
                if (fn_bit) {
                    if (!state->fn_down) {
                        state->fn_down = 1;
                        if (has_chord_mod) {
                            state->hold_active = 0;
                            state->combo_cancelled = 1;
                            return TF_FN_ACTION_NONE;
                        }
                        state->hold_active = 1;
                        state->combo_cancelled = 0;
                        return TF_FN_ACTION_HOLD_START;
                    }
                    if (has_chord_mod) {
                        uint8_t was_active = state->hold_active;
                        state->hold_active = 0;
                        state->combo_cancelled = 1;
                        return was_active ? TF_FN_ACTION_CANCEL : TF_FN_ACTION_NONE;
                    }
                    return TF_FN_ACTION_NONE;
                }

                uint8_t should_end = (state->fn_down && state->hold_active && !state->combo_cancelled);
                tf_fn_state_reset(state);
                return should_end ? TF_FN_ACTION_HOLD_END : TF_FN_ACTION_NONE;
            }

            if (!state->fn_down) {
                return TF_FN_ACTION_NONE;
            }

            if (!fn_bit) {
                uint8_t was_active = state->hold_active;
                tf_fn_state_reset(state);
                return was_active ? TF_FN_ACTION_CANCEL : TF_FN_ACTION_NONE;
            }

            if (has_chord_mod || keycode == (int64_t)kVK_CapsLock) {
                uint8_t was_active = state->hold_active;
                state->hold_active = 0;
                state->combo_cancelled = 1;
                return was_active ? TF_FN_ACTION_CANCEL : TF_FN_ACTION_NONE;
            }

            return TF_FN_ACTION_NONE;
        }

        default:
            return TF_FN_ACTION_NONE;
    }
}

static void tf_fn_emit_action(uint32_t action) {
    if (action == TF_FN_ACTION_NONE || gOnFnAction == NULL) {
        return;
    }
    gOnFnAction(action);
}

static void tf_fn_notify_status(void) {
    if (gOnFnStatusChanged != NULL) {
        gOnFnStatusChanged();
    }
}

static void tf_fn_teardown_tap(void) {
    gFnTapGeneration++;
    if (gFnRunLoopSource != NULL) {
        CFRunLoopRemoveSource(CFRunLoopGetMain(), gFnRunLoopSource, kCFRunLoopCommonModes);
        CFRelease(gFnRunLoopSource);
        gFnRunLoopSource = NULL;
    }
    if (gFnEventTap != NULL) {
        CGEventTapEnable(gFnEventTap, false);
        CFMachPortInvalidate(gFnEventTap);
        CFRelease(gFnEventTap);
        gFnEventTap = NULL;
    }
}

static CGEventRef tf_fn_event_tap_callback(CGEventTapProxy proxy,
                                           CGEventType type,
                                           CGEventRef event,
                                           void *userInfo) {
    (void)proxy;
    (void)userInfo;

    if (type == kCGEventTapDisabledByTimeout) {
        uint64_t generation = gFnTapGeneration;
        uint32_t action = tf_fn_state_step(&gFnState, TF_FN_EVENT_TAP_TIMEOUT, 0, 0);
        tf_fn_emit_action(action);
        if (gFnTapDesired && gFnEventTap != NULL && CGPreflightListenEventAccess()) {
            CGEventTapEnable(gFnEventTap, true);
            if (!CGEventTapIsEnabled(gFnEventTap)) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    if (gFnTapGeneration != generation) {
                        return;
                    }
                    if (gFnTapDesired && gFnEventTap != NULL &&
                        CGPreflightListenEventAccess() && CGEventTapIsEnabled(gFnEventTap)) {
                        return;
                    }
                    tf_fn_teardown_tap();
                    tf_fn_notify_status();
                });
            }
        } else {
            dispatch_async(dispatch_get_main_queue(), ^{
                if (gFnTapGeneration != generation) {
                    return;
                }
                tf_fn_teardown_tap();
                tf_fn_notify_status();
            });
        }
        return event;
    }

    if (type == kCGEventTapDisabledByUserInput) {
        uint64_t generation = gFnTapGeneration;
        uint32_t action = tf_fn_state_step(&gFnState, TF_FN_EVENT_TAP_USER_DISABLED, 0, 0);
        tf_fn_emit_action(action);
        dispatch_async(dispatch_get_main_queue(), ^{
            if (gFnTapGeneration != generation) {
                return;
            }
            if (!CGPreflightListenEventAccess()) {
                tf_fn_teardown_tap();
            }
            tf_fn_notify_status();
        });
        return event;
    }

    if (event == NULL) {
        return NULL;
    }

    if (type == kCGEventFlagsChanged) {
        int64_t keycode = CGEventGetIntegerValueField(event, kCGKeyboardEventKeycode);
        uint64_t flags = (uint64_t)CGEventGetFlags(event);
        uint32_t action = tf_fn_state_step(&gFnState, TF_FN_EVENT_FLAGS_CHANGED, keycode, flags);
        tf_fn_emit_action(action);
    } else if (type == kCGEventKeyDown) {
        int64_t keycode = CGEventGetIntegerValueField(event, kCGKeyboardEventKeycode);
        uint64_t flags = (uint64_t)CGEventGetFlags(event);
        uint32_t action = tf_fn_state_step(&gFnState, TF_FN_EVENT_KEY_DOWN, keycode, flags);
        tf_fn_emit_action(action);
    }

    /* Listen-only tap; always return the event untouched. */
    return event;
}

static int tf_fn_install_tap(void) {
    if (gFnEventTap != NULL) {
        if (CGPreflightListenEventAccess()) {
            CGEventTapEnable(gFnEventTap, true);
            if (CGEventTapIsEnabled(gFnEventTap)) {
                gFnTapGeneration++;
                return 1;
            }
        }
        uint32_t action = tf_fn_state_step(&gFnState, TF_FN_EVENT_TAP_USER_DISABLED, 0, 0);
        tf_fn_teardown_tap();
        tf_fn_emit_action(action);
    }

    /* Never call CGEventTapCreate without preflight grant (avoids implicit OS prompt). */
    if (!CGPreflightListenEventAccess()) {
        return 0;
    }

    CGEventMask mask = CGEventMaskBit(kCGEventFlagsChanged) | CGEventMaskBit(kCGEventKeyDown);
    CFMachPortRef tap = CGEventTapCreate(kCGSessionEventTap,
                                         kCGHeadInsertEventTap,
                                         kCGEventTapOptionListenOnly,
                                         mask,
                                         tf_fn_event_tap_callback,
                                         NULL);
    if (tap == NULL) {
        return 0;
    }

    CFRunLoopSourceRef source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0);
    if (source == NULL) {
        CFMachPortInvalidate(tap);
        CFRelease(tap);
        return 0;
    }

    gFnTapGeneration++;
    gFnEventTap = tap;
    gFnRunLoopSource = source;
    CFRunLoopAddSource(CFRunLoopGetMain(), gFnRunLoopSource, kCFRunLoopCommonModes);
    CGEventTapEnable(gFnEventTap, true);

    if (!CGEventTapIsEnabled(gFnEventTap)) {
        tf_fn_teardown_tap();
        return 0;
    }
    return 1;
}

void tf_fn_tap_configure(TFFnActionCallback on_action,
                         TFFnStatusCallback on_status_changed) {
    gOnFnAction = on_action;
    gOnFnStatusChanged = on_status_changed;
}

int tf_fn_tap_is_active(void) {
    return (gFnTapDesired && gFnEventTap != NULL && CGEventTapIsEnabled(gFnEventTap)) ? 1 : 0;
}

uint32_t tf_fn_tap_status(void) {
    if (!gFnTapDesired) {
        return TF_FN_TAP_DISABLED;
    }
    if (gFnEventTap != NULL && CGEventTapIsEnabled(gFnEventTap)) {
        return TF_FN_TAP_ACTIVE;
    }
    if (!CGPreflightListenEventAccess()) {
        return TF_FN_TAP_PERMISSION_DENIED;
    }
    return TF_FN_TAP_UNAVAILABLE;
}

int tf_fn_tap_access_granted(void) {
    return CGPreflightListenEventAccess() ? 1 : 0;
}

int tf_fn_tap_request_access(void) {
    return CGRequestListenEventAccess() ? 1 : 0;
}

int tf_fn_tap_set_enabled(int enabled) {
    gFnTapDesired = (enabled != 0);
    if (!gFnTapDesired) {
        uint32_t action = tf_fn_state_step(&gFnState, TF_FN_EVENT_TAP_USER_DISABLED, 0, 0);
        tf_fn_teardown_tap();
        tf_fn_emit_action(action);
        return 0;
    }
    return tf_fn_install_tap();
}

int tf_fn_tap_retry(void) {
    if (!gFnTapDesired) {
        return 0;
    }
    return tf_fn_install_tap();
}

void tf_fn_tap_reset_gesture(void) {
    tf_fn_state_reset(&gFnState);
}

void tf_fn_tap_shutdown(void) {
    gFnTapDesired = NO;
    tf_fn_state_reset(&gFnState);
    tf_fn_teardown_tap();
    gOnFnAction = NULL;
    gOnFnStatusChanged = NULL;
}
