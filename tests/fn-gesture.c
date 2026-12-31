#include <ApplicationServices/ApplicationServices.h>
#include <Carbon/Carbon.h>
#include <stdio.h>
#include <stdlib.h>

#include "tinyflow.h"

static uint32_t step(TinyFlowFnState *state, uint32_t event, int64_t key,
                     uint64_t flags, int64_t now_ms) {
    return tf_fn_state_step(state, event, key, flags, now_ms);
}

static void expect(TinyFlowFnState *state, uint32_t event, int64_t key,
                   uint64_t flags, int64_t now_ms, uint32_t expected, const char *label) {
    uint32_t actual = step(state, event, key, flags, now_ms);
    if (actual != expected) {
        fprintf(stderr, "%s: expected %u, got %u\n", label, expected, actual);
        exit(EXIT_FAILURE);
    }
}

int main(void) {
    TinyFlowFnState state;
    const uint64_t opt = kCGEventFlagMaskAlternate;
    const uint64_t shift = kCGEventFlagMaskShift;
    const uint64_t caps = kCGEventFlagMaskAlphaShift;
    const int64_t rightOpt = kVK_RightOption;
    const int64_t leftOpt = kVK_Option;

    tf_fn_state_configure(&state, TF_DICTATION_KEY_RIGHT_OPTION, 1);

    /* Hold: press starts, release after 135ms transcribes. */
    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, rightOpt, opt, 0,
           TF_FN_ACTION_HOLD_START, "Right Option down");
    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, rightOpt, opt, 50,
           TF_FN_ACTION_NONE, "Repeated Right Option flag ignored");
    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, rightOpt, 0, 200,
           TF_FN_ACTION_HOLD_END, "Right Option release after hold delay");
    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, rightOpt, 0, 210,
           TF_FN_ACTION_NONE, "Stray release after hold ignored");

    /* Accidental single quick tap must not toggle. */
    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, rightOpt, opt, 1000,
           TF_FN_ACTION_HOLD_START, "Quick tap down");
    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, rightOpt, 0, 1040,
           TF_FN_ACTION_HOLD_END, "Quick tap release cancels pending hold");
    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, rightOpt, opt, 1600,
           TF_FN_ACTION_HOLD_START, "Later tap after window");
    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, rightOpt, 0, 1620,
           TF_FN_ACTION_HOLD_END, "Later tap stays a single tap");

    /* Double-tap start, then double-tap stop. */
    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, rightOpt, opt, 2000,
           TF_FN_ACTION_HOLD_START, "Double-tap first press");
    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, rightOpt, 0, 2040,
           TF_FN_ACTION_HOLD_END, "Double-tap first release");
    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, rightOpt, opt, 2150,
           TF_FN_ACTION_HOLD_START, "Double-tap second press within window");
    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, rightOpt, 0, 2190,
           TF_FN_ACTION_TOGGLE, "Double-tap second quick release toggles start");
    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, rightOpt, opt, 3000,
           TF_FN_ACTION_HOLD_START, "Stop double-tap first press");
    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, rightOpt, 0, 3030,
           TF_FN_ACTION_HOLD_END, "Stop double-tap first release");
    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, rightOpt, opt, 3120,
           TF_FN_ACTION_HOLD_START, "Stop double-tap second press");
    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, rightOpt, 0, 3160,
           TF_FN_ACTION_TOGGLE, "Double-tap again toggles stop");

    /* Second press held past the hold delay is hold-to-talk, not toggle. */
    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, rightOpt, opt, 4000,
           TF_FN_ACTION_HOLD_START, "Held-second first tap press");
    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, rightOpt, 0, 4040,
           TF_FN_ACTION_HOLD_END, "Held-second first tap release");
    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, rightOpt, opt, 4100,
           TF_FN_ACTION_HOLD_START, "Held-second press within window");
    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, rightOpt, 0, 4250,
           TF_FN_ACTION_HOLD_END, "Held-second release after delay is hold end, not toggle");
    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, rightOpt, opt, 4600,
           TF_FN_ACTION_HOLD_START, "Next tap after held second is fresh");
    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, rightOpt, 0, 4640,
           TF_FN_ACTION_HOLD_END, "Fresh single tap stays single");

    /* Second press outside double-tap window starts a fresh tap. */
    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, rightOpt, opt, 5000,
           TF_FN_ACTION_HOLD_START, "Window first press");
    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, rightOpt, 0, 5040,
           TF_FN_ACTION_HOLD_END, "Window first release");
    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, rightOpt, opt, 5391,
           TF_FN_ACTION_HOLD_START, "Second press just outside window");
    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, rightOpt, 0, 5420,
           TF_FN_ACTION_HOLD_END, "Quick release outside window does not toggle");

    /* Chord key press while trigger held cancels without transcribing. */
    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, rightOpt, opt, 6000,
           TF_FN_ACTION_HOLD_START, "Hold before key chord");
    expect(&state, TF_FN_EVENT_KEY_DOWN, kVK_F1, opt, 6050,
           TF_FN_ACTION_CANCEL, "Key down during hold cancels");
    expect(&state, TF_FN_EVENT_KEY_DOWN, kVK_F1, opt, 6060,
           TF_FN_ACTION_NONE, "Key auto-repeat does not double-cancel");
    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, rightOpt, 0, 6100,
           TF_FN_ACTION_NONE, "Trigger release after chord must not transcribe");

    /* Another modifier pressed while trigger held cancels. */
    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, rightOpt, opt, 6200,
           TF_FN_ACTION_HOLD_START, "Hold before modifier chord");
    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, kVK_Shift, opt | shift, 6230,
           TF_FN_ACTION_CANCEL, "Shift press during hold cancels");
    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, kVK_Shift, opt, 6260,
           TF_FN_ACTION_NONE, "Shift release stays cancelled");
    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, rightOpt, 0, 6290,
           TF_FN_ACTION_NONE, "Trigger release after Shift chord emits none");

    /* Modifiers already held before trigger prevent hold start. */
    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, kVK_Shift, shift, 6400,
           TF_FN_ACTION_NONE, "Shift held before trigger");
    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, rightOpt, opt | shift, 6420,
           TF_FN_ACTION_NONE, "Trigger with pre-held Shift does not start");
    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, rightOpt, shift, 6450,
           TF_FN_ACTION_NONE, "Trigger release with Shift still held");
    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, kVK_Shift, 0, 6470,
           TF_FN_ACTION_NONE, "Shift release after chord");

    /* Left vs Right Option distinction (same Alternate flag bit, different keycode). */
    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, leftOpt, opt, 6600,
           TF_FN_ACTION_NONE, "Left Option does not trigger Right Option");
    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, leftOpt, 0, 6630,
           TF_FN_ACTION_NONE, "Left Option release ignored");
    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, leftOpt, opt, 6700,
           TF_FN_ACTION_NONE, "Left Option held before Right Option");
    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, rightOpt, opt, 6720,
           TF_FN_ACTION_NONE, "Right Option with Left Option held is a chord");
    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, leftOpt, 0, 6750,
           TF_FN_ACTION_NONE, "Left Option release while Right held");
    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, rightOpt, 0, 6780,
           TF_FN_ACTION_NONE, "Right Option release after Left chord");
    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, rightOpt, opt, 6800,
           TF_FN_ACTION_HOLD_START, "Right Option works after chord clears");
    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, rightOpt, 0, 7000,
           TF_FN_ACTION_HOLD_END, "Right Option hold release");

    /* Caps Lock active does not block; Caps Lock toggle during hold cancels. */
    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, rightOpt, opt | caps, 7200,
           TF_FN_ACTION_HOLD_START, "Hold with Caps Lock active");
    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, rightOpt, caps, 7400,
           TF_FN_ACTION_HOLD_END, "Release with Caps Lock active");
    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, rightOpt, opt, 7600,
           TF_FN_ACTION_HOLD_START, "Hold before Caps Lock toggle");
    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, kVK_CapsLock, opt | caps, 7620,
           TF_FN_ACTION_CANCEL, "Caps Lock toggle during hold cancels");
    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, rightOpt, caps, 7640,
           TF_FN_ACTION_NONE, "Release after Caps Lock toggle emits none");

    /* Tap timeout / user-disable cancels active hold and recovers cleanly. */
    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, rightOpt, opt, 7800,
           TF_FN_ACTION_HOLD_START, "Hold before tap timeout");
    expect(&state, TF_FN_EVENT_TAP_TIMEOUT, 0, 0, 7810,
           TF_FN_ACTION_CANCEL, "Tap timeout cancels active hold");
    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, rightOpt, 0, 7820,
           TF_FN_ACTION_NONE, "Unpaired release after timeout ignored");
    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, rightOpt, opt, 7900,
           TF_FN_ACTION_HOLD_START, "New hold after tap recovery");
    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, rightOpt, 0, 8100,
           TF_FN_ACTION_HOLD_END, "Release after tap recovery");
    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, rightOpt, opt, 8200,
           TF_FN_ACTION_HOLD_START, "Hold before user-disable");
    expect(&state, TF_FN_EVENT_TAP_USER_DISABLED, 0, 0, 8210,
           TF_FN_ACTION_CANCEL, "User-disabled tap cancels");
    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, rightOpt, opt, 8300,
           TF_FN_ACTION_HOLD_START, "Hold after user-disable recovery");
    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, rightOpt, 0, 8500,
           TF_FN_ACTION_HOLD_END, "Release after user-disable recovery");

    /* Double-tap disabled: only hold-to-talk works. */
    tf_fn_state_configure(&state, TF_DICTATION_KEY_RIGHT_OPTION, 0);
    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, rightOpt, opt, 0,
           TF_FN_ACTION_HOLD_START, "No double-tap first press");
    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, rightOpt, 0, 30,
           TF_FN_ACTION_HOLD_END, "No double-tap first release");
    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, rightOpt, opt, 100,
           TF_FN_ACTION_HOLD_START, "No double-tap second press");
    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, rightOpt, 0, 130,
           TF_FN_ACTION_HOLD_END, "No double-tap second release does not toggle");
    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, rightOpt, opt, 300,
           TF_FN_ACTION_HOLD_START, "No double-tap hold press");
    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, rightOpt, 0, 500,
           TF_FN_ACTION_HOLD_END, "No double-tap hold release");

    /* Custom Left Option trigger works; Right Option is ignored. */
    tf_fn_state_configure(&state, TF_DICTATION_KEY_LEFT_OPTION, 1);
    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, rightOpt, opt, 0,
           TF_FN_ACTION_NONE, "Right Option ignored when Left Option configured");
    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, rightOpt, 0, 20,
           TF_FN_ACTION_NONE, "Right Option release ignored");
    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, leftOpt, opt, 100,
           TF_FN_ACTION_HOLD_START, "Left Option triggers when configured");
    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, leftOpt, 0, 300,
           TF_FN_ACTION_HOLD_END, "Left Option release ends hold");

    /* Off trigger ignores all input. */
    tf_fn_state_configure(&state, TF_DICTATION_KEY_OFF, 1);
    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, rightOpt, opt, 0,
           TF_FN_ACTION_NONE, "Off ignores trigger press");
    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, rightOpt, 0, 20,
           TF_FN_ACTION_NONE, "Off ignores trigger release");

    /* New family/side/mode model: every family and side matches the right keycodes. */
    const int families[] = {
        TF_SHORTCUT_FAMILY_OPTION, TF_SHORTCUT_FAMILY_FN, TF_SHORTCUT_FAMILY_COMMAND,
        TF_SHORTCUT_FAMILY_CONTROL, TF_SHORTCUT_FAMILY_SHIFT, TF_SHORTCUT_FAMILY_OFF,
    };
    const int sides[] = {
        TF_SHORTCUT_SIDE_LEFT, TF_SHORTCUT_SIDE_RIGHT, TF_SHORTCUT_SIDE_EITHER,
    };
    for (size_t fi = 0; fi < sizeof(families) / sizeof(families[0]); fi++) {
        int family = families[fi];
        uint64_t familyFlag = tf_shortcut_family_flag_mask(family);
        for (size_t si = 0; si < sizeof(sides) / sizeof(sides[0]); si++) {
            int side = sides[si];
            tf_fn_state_configure_shortcut(&state, family, side, TF_SHORTCUT_MODE_HOLD_OR_DOUBLE_TAP);
            if (family == TF_SHORTCUT_FAMILY_FN) {
                expect(&state, TF_FN_EVENT_FLAGS_CHANGED, kVK_Function, familyFlag, 0,
                       TF_FN_ACTION_HOLD_START, "Fn press matches configured Fn");
                expect(&state, TF_FN_EVENT_FLAGS_CHANGED, kVK_Function, 0, 200,
                       TF_FN_ACTION_HOLD_END, "Fn release ends hold");
                expect(&state, TF_FN_EVENT_FLAGS_CHANGED, kVK_Option, kCGEventFlagMaskAlternate, 300,
                       TF_FN_ACTION_NONE, "Fn config ignores Option");
            } else if (family == TF_SHORTCUT_FAMILY_OFF) {
                expect(&state, TF_FN_EVENT_FLAGS_CHANGED, kVK_RightOption, kCGEventFlagMaskAlternate, 0,
                       TF_FN_ACTION_NONE, "Off ignores Right Option");
                expect(&state, TF_FN_EVENT_FLAGS_CHANGED, kVK_Option, kCGEventFlagMaskAlternate, 20,
                       TF_FN_ACTION_NONE, "Off ignores Left Option");
                expect(&state, TF_FN_EVENT_FLAGS_CHANGED, kVK_Function, kCGEventFlagMaskSecondaryFn, 40,
                       TF_FN_ACTION_NONE, "Off ignores Fn");
            } else {
                int64_t left = tf_shortcut_family_left_keycode(family);
                int64_t right = tf_shortcut_family_right_keycode(family);
                int leftMatches = (side == TF_SHORTCUT_SIDE_LEFT || side == TF_SHORTCUT_SIDE_EITHER);
                int rightMatches = (side == TF_SHORTCUT_SIDE_RIGHT || side == TF_SHORTCUT_SIDE_EITHER);
                expect(&state, TF_FN_EVENT_FLAGS_CHANGED, left, familyFlag, 0,
                       leftMatches ? TF_FN_ACTION_HOLD_START : TF_FN_ACTION_NONE,
                       "Family/side left keycode press");
                expect(&state, TF_FN_EVENT_FLAGS_CHANGED, left, 0, 200,
                       leftMatches ? TF_FN_ACTION_HOLD_END : TF_FN_ACTION_NONE,
                       "Family/side left keycode release");
                expect(&state, TF_FN_EVENT_FLAGS_CHANGED, right, familyFlag, 300,
                       rightMatches ? TF_FN_ACTION_HOLD_START : TF_FN_ACTION_NONE,
                       "Family/side right keycode press");
                expect(&state, TF_FN_EVENT_FLAGS_CHANGED, right, 0, 500,
                       rightMatches ? TF_FN_ACTION_HOLD_END : TF_FN_ACTION_NONE,
                       "Family/side right keycode release");
            }
        }
    }

    /* Hold-only: quick single/double taps never toggle; hold works. */
    tf_fn_state_configure_shortcut(&state, TF_SHORTCUT_FAMILY_OPTION, TF_SHORTCUT_SIDE_RIGHT, TF_SHORTCUT_MODE_HOLD);
    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, rightOpt, opt, 0,
           TF_FN_ACTION_HOLD_START, "Hold mode quick tap press");
    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, rightOpt, 0, 30,
           TF_FN_ACTION_HOLD_END, "Hold mode quick tap release cancels pending hold");
    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, rightOpt, opt, 100,
           TF_FN_ACTION_HOLD_START, "Hold mode second quick tap press");
    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, rightOpt, 0, 130,
           TF_FN_ACTION_HOLD_END, "Hold mode second quick tap release does not toggle");
    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, rightOpt, opt, 1000,
           TF_FN_ACTION_HOLD_START, "Hold mode hold press");
    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, rightOpt, 0, 1200,
           TF_FN_ACTION_HOLD_END, "Hold mode hold release");

    /* Double-tap-only: holding does not start hold; double-tap toggles start/stop. */
    tf_fn_state_configure_shortcut(&state, TF_SHORTCUT_FAMILY_OPTION, TF_SHORTCUT_SIDE_RIGHT, TF_SHORTCUT_MODE_DOUBLE_TAP);
    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, rightOpt, opt, 0,
           TF_FN_ACTION_NONE, "Double-tap mode press does not start hold");
    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, rightOpt, 0, 30,
           TF_FN_ACTION_NONE, "Double-tap mode single quick release ignored");
    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, rightOpt, opt, 1000,
           TF_FN_ACTION_NONE, "Double-tap mode hold press still none");
    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, rightOpt, 0, 1200,
           TF_FN_ACTION_NONE, "Double-tap mode hold release none");
    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, rightOpt, opt, 2000,
           TF_FN_ACTION_NONE, "Double-tap start first press");
    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, rightOpt, 0, 2030,
           TF_FN_ACTION_NONE, "Double-tap start first release");
    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, rightOpt, opt, 2100,
           TF_FN_ACTION_NONE, "Double-tap start second press");
    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, rightOpt, 0, 2130,
           TF_FN_ACTION_TOGGLE, "Double-tap start second quick release toggles");
    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, rightOpt, opt, 3000,
           TF_FN_ACTION_NONE, "Double-tap stop first press");
    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, rightOpt, 0, 3030,
           TF_FN_ACTION_NONE, "Double-tap stop first release");
    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, rightOpt, opt, 3100,
           TF_FN_ACTION_NONE, "Double-tap stop second press");
    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, rightOpt, 0, 3130,
           TF_FN_ACTION_TOGGLE, "Double-tap stop toggles again");
    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, rightOpt, opt, 4000,
           TF_FN_ACTION_NONE, "Double-tap second-press-held first press");
    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, rightOpt, 0, 4030,
           TF_FN_ACTION_NONE, "Double-tap second-press-held first release");
    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, rightOpt, opt, 4100,
           TF_FN_ACTION_NONE, "Double-tap second-press-held second press");
    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, rightOpt, 0, 4300,
           TF_FN_ACTION_NONE, "Double-tap second press held does not toggle or start hold");
    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, rightOpt, opt, 4400,
           TF_FN_ACTION_NONE, "Double-tap fresh first press after held second");
    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, rightOpt, 0, 4430,
           TF_FN_ACTION_NONE, "Double-tap fresh first release");
    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, rightOpt, opt, 4500,
           TF_FN_ACTION_NONE, "Double-tap fresh second press");
    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, rightOpt, 0, 4530,
           TF_FN_ACTION_TOGGLE, "Double-tap works again after held second press");

    /* Double-tap chord cancel clears a pending candidate. */
    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, rightOpt, opt, 5000,
           TF_FN_ACTION_NONE, "Double-tap chord first press");
    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, rightOpt, 0, 5030,
           TF_FN_ACTION_NONE, "Double-tap chord first release");
    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, rightOpt, opt, 5100,
           TF_FN_ACTION_NONE, "Double-tap chord second press");
    expect(&state, TF_FN_EVENT_KEY_DOWN, kVK_F1, opt, 5120,
           TF_FN_ACTION_NONE, "Chord key during double-tap candidate cancels");
    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, rightOpt, 0, 5140,
           TF_FN_ACTION_NONE, "Double-tap release after chord does not toggle");
    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, rightOpt, opt, 5600,
           TF_FN_ACTION_NONE, "Double-tap fresh press after chord");
    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, rightOpt, 0, 5630,
           TF_FN_ACTION_NONE, "Double-tap fresh release after chord");
    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, rightOpt, opt, 5700,
           TF_FN_ACTION_NONE, "Double-tap second press after chord");
    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, rightOpt, 0, 5730,
           TF_FN_ACTION_TOGGLE, "Double-tap toggles once after chord clears");

    /* Double-tap pre-held modifier prevents double-tap candidate. */
    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, kVK_Shift, shift, 6000,
           TF_FN_ACTION_NONE, "Double-tap pre-held Shift");
    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, rightOpt, opt | shift, 6020,
           TF_FN_ACTION_NONE, "Double-tap with pre-held Shift does not start candidate");
    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, rightOpt, shift, 6050,
           TF_FN_ACTION_NONE, "Double-tap release with Shift held");
    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, kVK_Shift, 0, 6070,
           TF_FN_ACTION_NONE, "Double-tap Shift release");
    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, rightOpt, opt, 6100,
           TF_FN_ACTION_NONE, "Double-tap after pre-held chord first press");
    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, rightOpt, 0, 6130,
           TF_FN_ACTION_NONE, "Double-tap after pre-held chord first release");
    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, rightOpt, opt, 6200,
           TF_FN_ACTION_NONE, "Double-tap after pre-held chord second press");
    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, rightOpt, 0, 6230,
           TF_FN_ACTION_TOGGLE, "Double-tap still works after chord clears");

    /* Hold or double-tap with Either Command: both sides trigger, hold and toggle work. */
    const uint64_t cmd = kCGEventFlagMaskCommand;
    const int64_t leftCmd = kVK_Command;
    const int64_t rightCmd = kVK_RightCommand;
    tf_fn_state_configure_shortcut(&state, TF_SHORTCUT_FAMILY_COMMAND, TF_SHORTCUT_SIDE_EITHER,
                                   TF_SHORTCUT_MODE_HOLD_OR_DOUBLE_TAP);
    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, leftCmd, cmd, 0,
           TF_FN_ACTION_HOLD_START, "Either Command left press");
    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, leftCmd, 0, 30,
           TF_FN_ACTION_HOLD_END, "Either Command left single tap ignored");
    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, rightCmd, cmd, 100,
           TF_FN_ACTION_HOLD_START, "Either Command right press");
    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, rightCmd, 0, 130,
           TF_FN_ACTION_TOGGLE, "Either Command right second quick tap toggles");
    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, rightCmd, cmd, 500,
           TF_FN_ACTION_HOLD_START, "Either Command hold press");
    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, rightCmd, 0, 700,
           TF_FN_ACTION_HOLD_END, "Either Command hold release");
    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, leftOpt, opt, 800,
           TF_FN_ACTION_NONE, "Either Command ignores Option");
    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, leftOpt, 0, 810,
           TF_FN_ACTION_NONE, "Either Command ignores Option release");
    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, rightCmd, cmd, 1000,
           TF_FN_ACTION_HOLD_START, "Either Command held-second first tap press");
    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, rightCmd, 0, 1030,
           TF_FN_ACTION_HOLD_END, "Either Command held-second first tap release");
    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, leftCmd, cmd, 1100,
           TF_FN_ACTION_HOLD_START, "Either Command held-second second press");
    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, leftCmd, 0, 1300,
           TF_FN_ACTION_HOLD_END, "Either Command held-second release is hold, not toggle");

    /* Fn with Double-tap-only works on the single Function key. */
    tf_fn_state_configure_shortcut(&state, TF_SHORTCUT_FAMILY_FN, TF_SHORTCUT_SIDE_LEFT,
                                   TF_SHORTCUT_MODE_DOUBLE_TAP);
    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, kVK_Function, kCGEventFlagMaskSecondaryFn, 0,
           TF_FN_ACTION_NONE, "Fn double-tap press does not start hold");
    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, kVK_Function, 0, 30,
           TF_FN_ACTION_NONE, "Fn double-tap first release");
    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, kVK_Function, kCGEventFlagMaskSecondaryFn, 100,
           TF_FN_ACTION_NONE, "Fn double-tap second press");
    expect(&state, TF_FN_EVENT_FLAGS_CHANGED, kVK_Function, 0, 130,
           TF_FN_ACTION_TOGGLE, "Fn double-tap second release toggles");

    puts("Modifier gesture sequences passed.");
    return EXIT_SUCCESS;
}
