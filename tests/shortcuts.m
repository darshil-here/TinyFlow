#import <Carbon/Carbon.h>
#import <Foundation/Foundation.h>

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "tinyflow-ui.h"

static void check(BOOL condition, const char *message) {
    if (!condition) {
        fprintf(stderr, "FAIL: %s\n", message);
        exit(EXIT_FAILURE);
    }
}

int main(void) {
    @autoreleasepool {
        check(tf_dictation_key_from_pref(NULL) == TF_DICTATION_KEY_RIGHT_OPTION,
              "Missing pref must default to Right Option.");
        check(tf_dictation_key_from_pref("garbage") == TF_DICTATION_KEY_RIGHT_OPTION,
              "Unknown pref value must default to Right Option.");
        check(strcmp(tf_dictation_key_pref_value(TF_DICTATION_KEY_RIGHT_OPTION), "rightOption") == 0,
              "Right Option pref value.");
        check(strcmp(tf_dictation_key_pref_value(TF_DICTATION_KEY_LEFT_OPTION), "leftOption") == 0,
              "Left Option pref value.");
        check(strcmp(tf_dictation_key_pref_value(TF_DICTATION_KEY_FN), "fn") == 0,
              "Fn pref value.");
        check(strcmp(tf_dictation_key_pref_value(TF_DICTATION_KEY_RIGHT_COMMAND), "rightCommand") == 0,
              "Right Command pref value.");
        check(strcmp(tf_dictation_key_pref_value(TF_DICTATION_KEY_RIGHT_CONTROL), "rightControl") == 0,
              "Right Control pref value.");
        check(strcmp(tf_dictation_key_pref_value(TF_DICTATION_KEY_RIGHT_SHIFT), "rightShift") == 0,
              "Right Shift pref value.");
        check(strcmp(tf_dictation_key_pref_value(TF_DICTATION_KEY_OFF), "off") == 0,
              "Off pref value.");

        const uint32_t keys[] = {
            TF_DICTATION_KEY_RIGHT_OPTION,
            TF_DICTATION_KEY_LEFT_OPTION,
            TF_DICTATION_KEY_FN,
            TF_DICTATION_KEY_RIGHT_COMMAND,
            TF_DICTATION_KEY_RIGHT_CONTROL,
            TF_DICTATION_KEY_RIGHT_SHIFT,
            TF_DICTATION_KEY_OFF,
        };
        for (size_t i = 0; i < sizeof(keys) / sizeof(keys[0]); i++) {
            const char *pref = tf_dictation_key_pref_value(keys[i]);
            check(tf_dictation_key_from_pref(pref) == keys[i],
                  "Dictation key pref value must round-trip.");
        }
        check(tf_dictation_key_keycode(TF_DICTATION_KEY_RIGHT_OPTION) == kVK_RightOption &&
              kVK_RightOption == 61,
              "Right Option keycode must be kVK_RightOption (61).");
        check(tf_dictation_key_keycode(TF_DICTATION_KEY_LEFT_OPTION) == kVK_Option,
              "Left Option keycode must be kVK_Option.");
        check(tf_dictation_key_keycode(TF_DICTATION_KEY_FN) == kVK_Function,
              "Fn keycode must be kVK_Function.");
        check(tf_dictation_key_keycode(TF_DICTATION_KEY_RIGHT_COMMAND) == kVK_RightCommand,
              "Right Command keycode.");
        check(tf_dictation_key_keycode(TF_DICTATION_KEY_RIGHT_CONTROL) == kVK_RightControl,
              "Right Control keycode.");
        check(tf_dictation_key_keycode(TF_DICTATION_KEY_RIGHT_SHIFT) == kVK_RightShift,
              "Right Shift keycode.");
        check(tf_dictation_key_keycode(TF_DICTATION_KEY_OFF) == -1,
              "Off keycode is -1.");
        check(tf_dictation_key_flag_mask(TF_DICTATION_KEY_RIGHT_OPTION) == kCGEventFlagMaskAlternate,
              "Right Option flag mask is Alternate.");
        check(tf_dictation_key_flag_mask(TF_DICTATION_KEY_FN) == kCGEventFlagMaskSecondaryFn,
              "Fn flag mask is SecondaryFn.");
        check(tf_dictation_key_flag_mask(TF_DICTATION_KEY_RIGHT_COMMAND) == kCGEventFlagMaskCommand,
              "Right Command flag mask.");
        check(tf_dictation_key_flag_mask(TF_DICTATION_KEY_RIGHT_CONTROL) == kCGEventFlagMaskControl,
              "Right Control flag mask.");
        check(tf_dictation_key_flag_mask(TF_DICTATION_KEY_RIGHT_SHIFT) == kCGEventFlagMaskShift,
              "Right Shift flag mask.");
        check(tf_dictation_key_flag_mask(TF_DICTATION_KEY_OFF) == 0,
              "Off flag mask is 0.");
        check(strcmp(tf_dictation_key_name(TF_DICTATION_KEY_RIGHT_OPTION), "Right Option") == 0,
              "Right Option display name.");

        TinyFlowToggleShortcut none = tf_toggle_shortcut_none();
        check(tf_toggle_shortcut_is_none(none), "None shortcut must report none.");
        check(!tf_toggle_shortcut_is_valid(none), "None shortcut is invalid.");
        check(tf_toggle_shortcut_equal(none, tf_toggle_shortcut_none()),
              "None shortcuts compare equal.");

        TinyFlowToggleShortcut bareA = { kVK_ANSI_A, 0 };
        TinyFlowToggleShortcut bareSpace = { kVK_Space, 0 };
        check(!tf_toggle_shortcut_is_valid(bareA), "Bare letter shortcut must be invalid.");
        check(!tf_toggle_shortcut_is_valid(bareSpace), "Bare Space shortcut must be invalid.");

        TinyFlowToggleShortcut ctrlShiftSpace = { kVK_Space, (uint32_t)(controlKey | shiftKey) };
        check(tf_toggle_shortcut_is_valid(ctrlShiftSpace),
              "Control+Shift+Space must be valid.");
        TinyFlowToggleShortcut fnKey = { kVK_F5, 0 };
        check(tf_toggle_shortcut_is_valid(fnKey), "Bare function key must be valid.");
        check(tf_toggle_shortcut_is_function_key(kVK_F1) && tf_toggle_shortcut_is_function_key(kVK_F20),
              "F1 and F20 are function keys.");
        TinyFlowToggleShortcut modifierKey = { kVK_Option, (uint32_t)controlKey };
        check(!tf_toggle_shortcut_is_valid(modifierKey), "Modifier keycode cannot be the combo key.");
        TinyFlowToggleShortcut unknownMods = { kVK_ANSI_K, 0x40000000u };
        check(!tf_toggle_shortcut_is_valid(unknownMods), "Unknown modifier bits are invalid.");

        check([tf_toggle_shortcut_display(ctrlShiftSpace) isEqualToString:@"⌃⇧Space"],
              "Control+Shift+Space display string.");
        check([tf_toggle_shortcut_accessibility_label(ctrlShiftSpace) isEqualToString:@"Control Shift Space"],
              "Control+Shift+Space accessibility label.");
        NSArray<NSString *> *titles = tf_toggle_shortcut_keycap_titles(ctrlShiftSpace);
        check(titles.count == 3 && [titles[0] isEqualToString:@"⌃"] &&
              [titles[1] isEqualToString:@"⇧"] && [titles[2] isEqualToString:@"Space"],
              "Control+Shift+Space keycap titles.");
        check([tf_toggle_shortcut_display(fnKey) isEqualToString:@"F5"],
              "Function key display string.");
        check([tf_toggle_shortcut_keycap_titles(none) count] == 0,
              "No keycap titles for unset shortcut.");

        char encoded[64];
        check(tf_toggle_shortcut_encode(ctrlShiftSpace, encoded, sizeof(encoded)),
              "Encode valid shortcut.");
        check(strcmp(encoded, "49:4608") == 0, "Encoded Control+Shift+Space format.");
        TinyFlowToggleShortcut decoded = none;
        check(tf_toggle_shortcut_decode(encoded, &decoded), "Decode valid shortcut.");
        check(tf_toggle_shortcut_equal(decoded, ctrlShiftSpace), "Decoded shortcut matches original.");
        check(!tf_toggle_shortcut_decode("49:4608junk", &decoded), "Decode rejects trailing junk.");
        check(!tf_toggle_shortcut_decode("", &decoded), "Decode rejects empty string.");
        check(tf_toggle_shortcut_encode(none, encoded, sizeof(encoded)) && encoded[0] == '\0',
              "Encode none yields empty string.");

        puts("Shortcut model, validation, display, and encoding tests passed.");
    }
    return EXIT_SUCCESS;
}
