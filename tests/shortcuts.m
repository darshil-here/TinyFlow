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

        /* Family/side/mode pure model: keycodes, flags, Either matching, Fn, Off. */
        check(tf_shortcut_family_flag_mask(TF_SHORTCUT_FAMILY_OPTION) == kCGEventFlagMaskAlternate &&
              tf_shortcut_family_flag_mask(TF_SHORTCUT_FAMILY_FN) == kCGEventFlagMaskSecondaryFn &&
              tf_shortcut_family_flag_mask(TF_SHORTCUT_FAMILY_COMMAND) == kCGEventFlagMaskCommand &&
              tf_shortcut_family_flag_mask(TF_SHORTCUT_FAMILY_CONTROL) == kCGEventFlagMaskControl &&
              tf_shortcut_family_flag_mask(TF_SHORTCUT_FAMILY_SHIFT) == kCGEventFlagMaskShift &&
              tf_shortcut_family_flag_mask(TF_SHORTCUT_FAMILY_OFF) == 0,
              "Shortcut family flag masks must match each modifier.");

        const struct {
            int family;
            int64_t left;
            int64_t right;
        } familyKeys[] = {
            { TF_SHORTCUT_FAMILY_OPTION, kVK_Option, kVK_RightOption },
            { TF_SHORTCUT_FAMILY_COMMAND, kVK_Command, kVK_RightCommand },
            { TF_SHORTCUT_FAMILY_CONTROL, kVK_Control, kVK_RightControl },
            { TF_SHORTCUT_FAMILY_SHIFT, kVK_Shift, kVK_RightShift },
        };
        for (size_t i = 0; i < sizeof(familyKeys) / sizeof(familyKeys[0]); i++) {
            int f = familyKeys[i].family;
            int64_t left = familyKeys[i].left;
            int64_t right = familyKeys[i].right;
            check(tf_shortcut_family_left_keycode(f) == left &&
                  tf_shortcut_family_right_keycode(f) == right,
                  "Left/right keycodes must map per family.");
            check(tf_shortcut_keycode_matches(f, TF_SHORTCUT_SIDE_LEFT, left) &&
                  !tf_shortcut_keycode_matches(f, TF_SHORTCUT_SIDE_LEFT, right),
                  "Left side matches only the left keycode.");
            check(tf_shortcut_keycode_matches(f, TF_SHORTCUT_SIDE_RIGHT, right) &&
                  !tf_shortcut_keycode_matches(f, TF_SHORTCUT_SIDE_RIGHT, left),
                  "Right side matches only the right keycode.");
            check(tf_shortcut_keycode_matches(f, TF_SHORTCUT_SIDE_EITHER, left) &&
                  tf_shortcut_keycode_matches(f, TF_SHORTCUT_SIDE_EITHER, right),
                  "Either side matches both left and right keycodes.");
        }
        check(tf_shortcut_family_left_keycode(TF_SHORTCUT_FAMILY_FN) == kVK_Function &&
              tf_shortcut_family_right_keycode(TF_SHORTCUT_FAMILY_FN) == kVK_Function &&
              tf_shortcut_keycode_matches(TF_SHORTCUT_FAMILY_FN, TF_SHORTCUT_SIDE_LEFT, kVK_Function) &&
              tf_shortcut_keycode_matches(TF_SHORTCUT_FAMILY_FN, TF_SHORTCUT_SIDE_RIGHT, kVK_Function) &&
              tf_shortcut_keycode_matches(TF_SHORTCUT_FAMILY_FN, TF_SHORTCUT_SIDE_EITHER, kVK_Function) &&
              !tf_shortcut_keycode_matches(TF_SHORTCUT_FAMILY_FN, TF_SHORTCUT_SIDE_EITHER, kVK_Option),
              "Fn is a single key matched regardless of side.");
        check(!tf_shortcut_keycode_matches(TF_SHORTCUT_FAMILY_OFF, TF_SHORTCUT_SIDE_EITHER, kVK_RightOption) &&
              !tf_shortcut_keycode_matches(TF_SHORTCUT_FAMILY_OFF, TF_SHORTCUT_SIDE_LEFT, kVK_Option),
              "Off matches no keycodes.");

        /* Display strings and keycap previews for family/side/mode. */
        check([tf_shortcut_key_display_name(TFShortcutKeyFamilyOption, TFShortcutSideRight) isEqualToString:@"Right Option"] &&
              [tf_shortcut_key_display_name(TFShortcutKeyFamilyCommand, TFShortcutSideEither) isEqualToString:@"Either Command"] &&
              [tf_shortcut_key_display_name(TFShortcutKeyFamilyControl, TFShortcutSideLeft) isEqualToString:@"Left Control"] &&
              [tf_shortcut_key_display_name(TFShortcutKeyFamilyFn, TFShortcutSideEither) isEqualToString:@"Fn (Globe)"] &&
              [tf_shortcut_key_display_name(TFShortcutKeyFamilyOff, TFShortcutSideEither) isEqualToString:@"Off"],
              "Shortcut key display names must describe family/side accurately.");
        check([tf_shortcut_mode_phrase(TFShortcutKeyFamilyOption, TFShortcutSideRight, TFShortcutModeHoldOrDoubleTap)
               isEqualToString:@"Hold or double-tap Right Option"] &&
              [tf_shortcut_mode_phrase(TFShortcutKeyFamilyCommand, TFShortcutSideEither, TFShortcutModeDoubleTap)
               isEqualToString:@"Double-tap Either Command"] &&
              [tf_shortcut_mode_phrase(TFShortcutKeyFamilyOption, TFShortcutSideLeft, TFShortcutModeHold)
               isEqualToString:@"Hold Left Option"] &&
              [tf_shortcut_mode_phrase(TFShortcutKeyFamilyFn, TFShortcutSideEither, TFShortcutModeHoldOrDoubleTap)
               isEqualToString:@"Hold or double-tap Fn (Globe)"] &&
              [tf_shortcut_mode_phrase(TFShortcutKeyFamilyOff, TFShortcutSideEither, TFShortcutModeHold) isEqualToString:@""],
              "Shortcut mode phrases must describe family/side/mode accurately.");
        NSArray<NSString *> *optionCaps = tf_shortcut_keycap_titles(TFShortcutKeyFamilyOption, TFShortcutSideRight);
        check(optionCaps.count == 2 && [optionCaps[0] isEqualToString:@"⌥"] &&
              [optionCaps[1] isEqualToString:@"Right"],
              "Right Option keycap preview.");
        NSArray<NSString *> *eitherCaps = tf_shortcut_keycap_titles(TFShortcutKeyFamilyCommand, TFShortcutSideEither);
        check(eitherCaps.count == 2 && [eitherCaps[0] isEqualToString:@"⌘"] &&
              [eitherCaps[1] isEqualToString:@"Either"],
              "Either Command keycap preview.");
        NSArray<NSString *> *fnCaps = tf_shortcut_keycap_titles(TFShortcutKeyFamilyFn, TFShortcutSideEither);
        check(fnCaps.count == 1 && [fnCaps[0] isEqualToString:@"fn"], "Fn keycap preview.");
        NSArray<NSString *> *offCaps = tf_shortcut_keycap_titles(TFShortcutKeyFamilyOff, TFShortcutSideEither);
        check(offCaps.count == 1 && [offCaps[0] isEqualToString:@"Off"], "Off keycap preview.");

        puts("Shortcut model, validation, display, and encoding tests passed.");
    }
    return EXIT_SUCCESS;
}
