#import <ApplicationServices/ApplicationServices.h>
#import <Carbon/Carbon.h>
#import <CoreFoundation/CoreFoundation.h>
#import <Foundation/Foundation.h>

#include <string.h>

#include "../include/tinyflow.h"

/*
 * Listen-only configurable modifier hold-to-talk + double-tap controller.
 *
 * Security & privacy invariants:
 * - Never logs keycodes, flags, or event contents.
 * - Uses kCGEventTapOptionListenOnly and returns events unmodified.
 * - Gates CGEventTapCreate behind CGPreflightListenEventAccess() so creating
 *   or enabling the tap never triggers an implicit Input Monitoring prompt.
 * - Calls CGRequestListenEventAccess() only from tf_fn_tap_request_access(),
 *   which is wired strictly to explicit user controls.
 */

static TinyFlowFnState gFnState = {
    .trigger_key = TF_DICTATION_KEY_RIGHT_OPTION,
    .double_tap_enabled = 1,
};
static uint32_t gFnTriggerKey = TF_DICTATION_KEY_RIGHT_OPTION;
static uint8_t gFnDoubleTapEnabled = 1;
static CFMachPortRef gFnEventTap = NULL;
static CFRunLoopSourceRef gFnRunLoopSource = NULL;
static uint64_t gFnTapGeneration = 0;
static BOOL gFnTapDesired = NO;
static TFFnActionCallback gOnFnAction = NULL;
static TFFnStatusCallback gOnFnStatusChanged = NULL;

static int64_t tf_fn_now_ms(void) {
    return (int64_t)(CFAbsoluteTimeGetCurrent() * 1000.0);
}

void tf_fn_state_reset(TinyFlowFnState *state) {
    if (state == NULL) {
        return;
    }
    uint32_t trigger = state->trigger_key;
    uint8_t double_tap = state->double_tap_enabled;
    memset(state, 0, sizeof(*state));
    state->trigger_key = trigger;
    state->double_tap_enabled = double_tap;
}

void tf_fn_state_configure(TinyFlowFnState *state, uint32_t trigger_key, int double_tap_enabled) {
    if (state == NULL) {
        return;
    }
    memset(state, 0, sizeof(*state));
    state->trigger_key = trigger_key;
    state->double_tap_enabled = double_tap_enabled ? 1 : 0;
}

static uint64_t tf_fn_chord_modifier_mask(uint32_t trigger_key) {
    uint64_t mask = kCGEventFlagMaskShift |
                    kCGEventFlagMaskControl |
                    kCGEventFlagMaskAlternate |
                    kCGEventFlagMaskCommand |
                    kCGEventFlagMaskSecondaryFn |
                    kCGEventFlagMaskHelp;
    mask &= ~tf_dictation_key_flag_mask(trigger_key);
    return mask;
}

static BOOL tf_fn_trigger_flag_set(uint64_t flags, uint32_t trigger_key) {
    uint64_t mask = tf_dictation_key_flag_mask(trigger_key);
    return (mask != 0 && (flags & mask) != 0);
}

static uint64_t tf_fn_modifier_flag_for_keycode(int64_t keycode) {
    switch (keycode) {
        case kVK_Command:
        case kVK_RightCommand:
            return kCGEventFlagMaskCommand;
        case kVK_Shift:
        case kVK_RightShift:
            return kCGEventFlagMaskShift;
        case kVK_Option:
        case kVK_RightOption:
            return kCGEventFlagMaskAlternate;
        case kVK_Control:
        case kVK_RightControl:
            return kCGEventFlagMaskControl;
        case kVK_Function:
            return kCGEventFlagMaskSecondaryFn;
        case kVK_CapsLock:
            return kCGEventFlagMaskAlphaShift;
        default:
            return 0;
    }
}

static void tf_fn_track_modifier_key(TinyFlowFnState *state, int64_t keycode, uint64_t flags) {
    uint64_t mask = tf_fn_modifier_flag_for_keycode(keycode);
    if (mask == 0 || keycode < 0 || keycode >= 64) {
        return;
    }
    uint64_t bit = 1ULL << (unsigned)keycode;
    if (keycode == kVK_CapsLock) {
        /* Caps Lock is a toggled lock state, not a held chord modifier. */
        state->modifiers_down &= ~bit;
        return;
    }
    if ((flags & mask) != 0) {
        state->modifiers_down |= bit;
    } else {
        state->modifiers_down &= ~bit;
    }
}

static uint64_t tf_fn_other_modifiers_down(const TinyFlowFnState *state, int64_t trigger_keycode) {
    uint64_t other = state->modifiers_down;
    if (trigger_keycode >= 0 && trigger_keycode < 64) {
        other &= ~(1ULL << (unsigned)trigger_keycode);
    }
    return other;
}

uint32_t tf_fn_state_step(TinyFlowFnState *state,
                          uint32_t event_kind,
                          int64_t keycode,
                          uint64_t flags,
                          int64_t now_ms) {
    if (state == NULL) {
        return TF_FN_ACTION_NONE;
    }

    uint32_t trigger_key = state->trigger_key;
    int64_t trigger_keycode = tf_dictation_key_keycode(trigger_key);
    if (trigger_key == TF_DICTATION_KEY_OFF || trigger_keycode < 0) {
        if (event_kind == TF_FN_EVENT_TAP_TIMEOUT || event_kind == TF_FN_EVENT_TAP_USER_DISABLED) {
            tf_fn_state_reset(state);
        }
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
            if (!state->trigger_down) {
                return TF_FN_ACTION_NONE;
            }
            if (keycode == trigger_keycode) {
                return TF_FN_ACTION_NONE;
            }
            uint8_t was_active = state->hold_active;
            state->hold_active = 0;
            state->combo_cancelled = 1;
            state->tap_candidate = 0;
            state->last_tap_valid = 0;
            return was_active ? TF_FN_ACTION_CANCEL : TF_FN_ACTION_NONE;
        }

        case TF_FN_EVENT_FLAGS_CHANGED: {
            tf_fn_track_modifier_key(state, keycode, flags);
            uint64_t chord_mask = tf_fn_chord_modifier_mask(trigger_key);

            if (keycode == trigger_keycode) {
                BOOL trigger_bit = tf_fn_trigger_flag_set(flags, trigger_key);
                if (trigger_bit) {
                    if (state->trigger_down) {
                        /* Key repeat or duplicate flags event while held. */
                        return TF_FN_ACTION_NONE;
                    }
                    state->trigger_down = 1;
                    state->press_ms = now_ms;
                    state->hold_active = 0;
                    state->combo_cancelled = 0;
                    state->tap_candidate = 0;

                    BOOL has_chord = ((flags & chord_mask) != 0) ||
                                     (tf_fn_other_modifiers_down(state, trigger_keycode) != 0);
                    if (has_chord) {
                        state->combo_cancelled = 1;
                        state->last_tap_valid = 0;
                        return TF_FN_ACTION_NONE;
                    }

                    state->hold_active = 1;
                    if (state->double_tap_enabled && state->last_tap_valid &&
                        now_ms >= state->last_tap_ms &&
                        (now_ms - state->last_tap_ms) <= TF_FN_DOUBLE_TAP_WINDOW_MS) {
                        state->tap_candidate = 1;
                    }
                    return TF_FN_ACTION_HOLD_START;
                }

                if (!state->trigger_down) {
                    /* Stray release without a matching press. */
                    return TF_FN_ACTION_NONE;
                }

                uint8_t was_active = state->hold_active;
                uint8_t was_cancelled = state->combo_cancelled;
                uint8_t was_candidate = state->tap_candidate;
                int64_t elapsed = now_ms - state->press_ms;
                if (elapsed < 0) {
                    elapsed = 0;
                }
                state->trigger_down = 0;
                state->hold_active = 0;
                state->combo_cancelled = 0;
                state->tap_candidate = 0;
                state->press_ms = 0;

                if (was_cancelled) {
                    state->last_tap_valid = 0;
                    return TF_FN_ACTION_NONE;
                }

                if (elapsed >= TF_FN_HOLD_DELAY_MS) {
                    state->last_tap_valid = 0;
                    return was_active ? TF_FN_ACTION_HOLD_END : TF_FN_ACTION_NONE;
                }

                /* Quick tap: confirm a double-tap or remember this as the first tap. */
                if (state->double_tap_enabled && was_candidate) {
                    state->last_tap_valid = 0;
                    return TF_FN_ACTION_TOGGLE;
                }
                if (state->double_tap_enabled) {
                    state->last_tap_valid = 1;
                    state->last_tap_ms = now_ms;
                } else {
                    state->last_tap_valid = 0;
                }
                return was_active ? TF_FN_ACTION_HOLD_END : TF_FN_ACTION_NONE;
            }

            if (!state->trigger_down) {
                return TF_FN_ACTION_NONE;
            }

            if (keycode == kVK_CapsLock) {
                uint8_t was_active = state->hold_active;
                state->hold_active = 0;
                state->combo_cancelled = 1;
                state->tap_candidate = 0;
                state->last_tap_valid = 0;
                return was_active ? TF_FN_ACTION_CANCEL : TF_FN_ACTION_NONE;
            }

            BOOL has_chord = ((flags & chord_mask) != 0) ||
                             (tf_fn_other_modifiers_down(state, trigger_keycode) != 0);
            if (has_chord) {
                uint8_t was_active = state->hold_active;
                state->hold_active = 0;
                state->combo_cancelled = 1;
                state->tap_candidate = 0;
                state->last_tap_valid = 0;
                return was_active ? TF_FN_ACTION_CANCEL : TF_FN_ACTION_NONE;
            }

            /* Stray modifier release while the trigger is held stays cancelled. */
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
        uint32_t action = tf_fn_state_step(&gFnState, TF_FN_EVENT_TAP_TIMEOUT, 0, 0, 0);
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
        uint32_t action = tf_fn_state_step(&gFnState, TF_FN_EVENT_TAP_USER_DISABLED, 0, 0, 0);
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
        uint32_t action = tf_fn_state_step(&gFnState,
                                           TF_FN_EVENT_FLAGS_CHANGED,
                                           keycode,
                                           flags,
                                           tf_fn_now_ms());
        tf_fn_emit_action(action);
    } else if (type == kCGEventKeyDown) {
        int64_t keycode = CGEventGetIntegerValueField(event, kCGKeyboardEventKeycode);
        uint64_t flags = (uint64_t)CGEventGetFlags(event);
        uint32_t action = tf_fn_state_step(&gFnState,
                                           TF_FN_EVENT_KEY_DOWN,
                                           keycode,
                                           flags,
                                           tf_fn_now_ms());
        tf_fn_emit_action(action);
        if (keycode == kVK_Escape) {
            tf_fn_emit_action(TF_FN_ACTION_ESCAPE);
        }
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
        uint32_t action = tf_fn_state_step(&gFnState, TF_FN_EVENT_TAP_USER_DISABLED, 0, 0, 0);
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
    gFnTriggerKey = TF_DICTATION_KEY_RIGHT_OPTION;
    gFnDoubleTapEnabled = 1;
    tf_fn_state_configure(&gFnState, gFnTriggerKey, gFnDoubleTapEnabled);
}

void tf_fn_tap_set_trigger(uint32_t trigger_key, int double_tap_enabled) {
    uint8_t double_tap = double_tap_enabled ? 1 : 0;
    if (gFnTriggerKey == trigger_key && gFnDoubleTapEnabled == double_tap) {
        return;
    }
    uint32_t action = tf_fn_state_step(&gFnState, TF_FN_EVENT_TAP_USER_DISABLED, 0, 0, 0);
    tf_fn_emit_action(action);
    gFnTriggerKey = trigger_key;
    gFnDoubleTapEnabled = double_tap;
    tf_fn_state_configure(&gFnState, gFnTriggerKey, gFnDoubleTapEnabled);
}

int tf_fn_tap_is_active(void) {
    return (gFnTapDesired && gFnEventTap != NULL && CGEventTapIsEnabled(gFnEventTap)) ? 1 : 0;
}

uint32_t tf_fn_tap_status(void) {
    if (!gFnTapDesired || gFnTriggerKey == TF_DICTATION_KEY_OFF) {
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
        uint32_t action = tf_fn_state_step(&gFnState, TF_FN_EVENT_TAP_USER_DISABLED, 0, 0, 0);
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
    gFnTriggerKey = TF_DICTATION_KEY_RIGHT_OPTION;
    gFnDoubleTapEnabled = 1;
    tf_fn_state_configure(&gFnState, gFnTriggerKey, gFnDoubleTapEnabled);
    tf_fn_teardown_tap();
    gOnFnAction = NULL;
    gOnFnStatusChanged = NULL;
}
