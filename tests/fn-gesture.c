#include <ApplicationServices/ApplicationServices.h>
#include <Carbon/Carbon.h>
#include <stdio.h>
#include <stdlib.h>

#include "tinyflow.h"

static void expect(TinyFlowFnState *state, uint32_t event, int64_t key,
                   uint64_t flags, uint32_t expected, const char *label) {
    uint32_t actual = tf_fn_state_step(state, event, key, flags);
    if (actual != expected) {
        fprintf(stderr, "%s: expected %u, got %u\n", label, expected, actual);
        exit(EXIT_FAILURE);
    }
}

int main(void) {
    TinyFlowFnState state = {0};
    uint64_t fn = kCGEventFlagMaskSecondaryFn;
    uint64_t shift = kCGEventFlagMaskShift;

    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, kVK_Function, fn,
           TF_FN_ACTION_HOLD_START, "Fn down");
    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, kVK_Function, fn,
           TF_FN_ACTION_NONE, "Repeated Fn flag");
    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, kVK_Function, 0,
           TF_FN_ACTION_HOLD_END, "Fn release");

    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, kVK_Function, fn,
           TF_FN_ACTION_HOLD_START, "Fn down before chord");
    expect(&state, TF_FN_EVENT_KEY_DOWN, kVK_F1, fn,
           TF_FN_ACTION_CANCEL, "Fn plus F1");
    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, kVK_Function, 0,
           TF_FN_ACTION_NONE, "Chord release must not transcribe");

    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, kVK_Function, fn | shift,
           TF_FN_ACTION_NONE, "Shift held before Fn");
    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, kVK_Shift, fn,
           TF_FN_ACTION_NONE, "Releasing Shift does not start dictation");
    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, kVK_Function, 0,
           TF_FN_ACTION_NONE, "Modifier chord release");

    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, kVK_Function, fn,
           TF_FN_ACTION_HOLD_START, "Fn down after chord");
    expect(&state, TF_FN_EVENT_TAP_TIMEOUT, 0, 0,
           TF_FN_ACTION_CANCEL, "Disabled tap cancels capture");
    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, kVK_Function, 0,
           TF_FN_ACTION_NONE, "Unpaired release after timeout");
    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, kVK_Function, fn,
           TF_FN_ACTION_HOLD_START, "New hold after tap recovery");
    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, kVK_Function, 0,
           TF_FN_ACTION_HOLD_END, "Release after tap recovery");

    /* Back-to-back second Fn attempt after normal release (including Caps Lock on). */
    uint64_t caps = kCGEventFlagMaskAlphaShift;
    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, kVK_Function, fn | caps,
           TF_FN_ACTION_HOLD_START, "Second Fn hold with Caps Lock active");
    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, kVK_Function, caps,
           TF_FN_ACTION_HOLD_END, "Second Fn release with Caps Lock active");

    /* Fn + Shift chord cancels; releasing Shift then Fn clears state for next hold. */
    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, kVK_Function, fn,
           TF_FN_ACTION_HOLD_START, "Fn down before Shift chord");
    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, kVK_Shift, fn | shift,
           TF_FN_ACTION_CANCEL, "Shift pressed during Fn cancels");
    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, kVK_Shift, fn,
           TF_FN_ACTION_NONE, "Shift released while Fn held stays cancelled");
    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, kVK_Function, 0,
           TF_FN_ACTION_NONE, "Fn release after Shift chord emits none");
    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, kVK_Function, fn,
           TF_FN_ACTION_HOLD_START, "Next Fn hold after Shift chord");
    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, kVK_Function, 0,
           TF_FN_ACTION_HOLD_END, "Next Fn release after Shift chord");

    /* Non-Function flag-drop cancels active hold and allows a clean second Fn hold. */
    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, kVK_Function, fn,
           TF_FN_ACTION_HOLD_START, "Fn down before flag drop");
    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, kVK_Shift, 0,
           TF_FN_ACTION_CANCEL, "Unexpected Fn flag drop cancels");
    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, kVK_Function, fn,
           TF_FN_ACTION_HOLD_START, "Second Fn hold after flag drop");
    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, kVK_Function, 0,
           TF_FN_ACTION_HOLD_END, "Second Fn release after flag drop");

    /* User-disabled tap cancels active hold and allows clean retry. */
    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, kVK_Function, fn,
           TF_FN_ACTION_HOLD_START, "Fn down before user disable");
    expect(&state, TF_FN_EVENT_TAP_USER_DISABLED, 0, 0,
           TF_FN_ACTION_CANCEL, "User-disabled tap cancels");
    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, kVK_Function, shift,
           TF_FN_ACTION_NONE, "Unpaired release with lingering Shift ignored");
    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, kVK_Function, fn,
           TF_FN_ACTION_HOLD_START, "Fn hold after user-disable recovery");
    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, kVK_Function, 0,
           TF_FN_ACTION_HOLD_END, "Fn release after user-disable recovery");

    /* Caps Lock toggled while Fn is held cancels hold without affecting next Fn hold. */
    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, kVK_Function, fn,
           TF_FN_ACTION_HOLD_START, "Fn down before Caps Lock toggle");
    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, kVK_CapsLock, fn | caps,
           TF_FN_ACTION_CANCEL, "Caps Lock toggle during Fn cancels");
    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, kVK_Function, caps,
           TF_FN_ACTION_NONE, "Fn release after Caps Lock toggle emits none");
    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, kVK_Function, fn | caps,
           TF_FN_ACTION_HOLD_START, "Fn hold after Caps Lock toggle");
    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, kVK_Function, caps,
           TF_FN_ACTION_HOLD_END, "Fn release after Caps Lock toggle");

    puts("Fn gesture sequences passed.");
    return EXIT_SUCCESS;
}
