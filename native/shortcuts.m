#import <Carbon/Carbon.h>
#import <Foundation/Foundation.h>

#include <stdio.h>
#include <string.h>

#include "../include/tinyflow-ui.h"

/* Pure shortcut model shared by the UI, event tap, Carbon registration, and tests. */

uint32_t tf_dictation_key_from_pref(const char *value) {
    if (value == NULL) {
        return TF_DICTATION_KEY_RIGHT_OPTION;
    }
    static const struct {
        const char *pref;
        uint32_t key;
    } entries[] = {
        { "rightOption", TF_DICTATION_KEY_RIGHT_OPTION },
        { "leftOption", TF_DICTATION_KEY_LEFT_OPTION },
        { "fn", TF_DICTATION_KEY_FN },
        { "rightCommand", TF_DICTATION_KEY_RIGHT_COMMAND },
        { "rightControl", TF_DICTATION_KEY_RIGHT_CONTROL },
        { "rightShift", TF_DICTATION_KEY_RIGHT_SHIFT },
        { "off", TF_DICTATION_KEY_OFF },
    };
    for (size_t i = 0; i < sizeof(entries) / sizeof(entries[0]); i++) {
        if (strcmp(value, entries[i].pref) == 0) {
            return entries[i].key;
        }
    }
    return TF_DICTATION_KEY_RIGHT_OPTION;
}

const char *tf_dictation_key_pref_value(uint32_t key) {
    switch (key) {
        case TF_DICTATION_KEY_RIGHT_OPTION: return "rightOption";
        case TF_DICTATION_KEY_LEFT_OPTION: return "leftOption";
        case TF_DICTATION_KEY_FN: return "fn";
        case TF_DICTATION_KEY_RIGHT_COMMAND: return "rightCommand";
        case TF_DICTATION_KEY_RIGHT_CONTROL: return "rightControl";
        case TF_DICTATION_KEY_RIGHT_SHIFT: return "rightShift";
        case TF_DICTATION_KEY_OFF:
        default: return "off";
    }
}

const char *tf_dictation_key_name(uint32_t key) {
    switch (key) {
        case TF_DICTATION_KEY_RIGHT_OPTION: return "Right Option";
        case TF_DICTATION_KEY_LEFT_OPTION: return "Left Option";
        case TF_DICTATION_KEY_FN: return "Fn (Globe)";
        case TF_DICTATION_KEY_RIGHT_COMMAND: return "Right Command";
        case TF_DICTATION_KEY_RIGHT_CONTROL: return "Right Control";
        case TF_DICTATION_KEY_RIGHT_SHIFT: return "Right Shift";
        case TF_DICTATION_KEY_OFF:
        default: return "Off";
    }
}

int64_t tf_dictation_key_keycode(uint32_t key) {
    switch (key) {
        case TF_DICTATION_KEY_RIGHT_OPTION: return kVK_RightOption;
        case TF_DICTATION_KEY_LEFT_OPTION: return kVK_Option;
        case TF_DICTATION_KEY_FN: return kVK_Function;
        case TF_DICTATION_KEY_RIGHT_COMMAND: return kVK_RightCommand;
        case TF_DICTATION_KEY_RIGHT_CONTROL: return kVK_RightControl;
        case TF_DICTATION_KEY_RIGHT_SHIFT: return kVK_RightShift;
        case TF_DICTATION_KEY_OFF:
        default: return -1;
    }
}

uint64_t tf_dictation_key_flag_mask(uint32_t key) {
    switch (key) {
        case TF_DICTATION_KEY_RIGHT_OPTION:
        case TF_DICTATION_KEY_LEFT_OPTION:
            return kCGEventFlagMaskAlternate;
        case TF_DICTATION_KEY_FN:
            return kCGEventFlagMaskSecondaryFn;
        case TF_DICTATION_KEY_RIGHT_COMMAND:
            return kCGEventFlagMaskCommand;
        case TF_DICTATION_KEY_RIGHT_CONTROL:
            return kCGEventFlagMaskControl;
        case TF_DICTATION_KEY_RIGHT_SHIFT:
            return kCGEventFlagMaskShift;
        case TF_DICTATION_KEY_OFF:
        default:
            return 0;
    }
}

uint64_t tf_shortcut_family_flag_mask(int family) {
    switch (family) {
        case TF_SHORTCUT_FAMILY_OPTION: return kCGEventFlagMaskAlternate;
        case TF_SHORTCUT_FAMILY_FN: return kCGEventFlagMaskSecondaryFn;
        case TF_SHORTCUT_FAMILY_COMMAND: return kCGEventFlagMaskCommand;
        case TF_SHORTCUT_FAMILY_CONTROL: return kCGEventFlagMaskControl;
        case TF_SHORTCUT_FAMILY_SHIFT: return kCGEventFlagMaskShift;
        case TF_SHORTCUT_FAMILY_OFF:
        default:
            return 0;
    }
}

int64_t tf_shortcut_family_left_keycode(int family) {
    switch (family) {
        case TF_SHORTCUT_FAMILY_OPTION: return kVK_Option;
        case TF_SHORTCUT_FAMILY_FN: return kVK_Function;
        case TF_SHORTCUT_FAMILY_COMMAND: return kVK_Command;
        case TF_SHORTCUT_FAMILY_CONTROL: return kVK_Control;
        case TF_SHORTCUT_FAMILY_SHIFT: return kVK_Shift;
        case TF_SHORTCUT_FAMILY_OFF:
        default:
            return -1;
    }
}

int64_t tf_shortcut_family_right_keycode(int family) {
    switch (family) {
        case TF_SHORTCUT_FAMILY_OPTION: return kVK_RightOption;
        case TF_SHORTCUT_FAMILY_FN: return kVK_Function;
        case TF_SHORTCUT_FAMILY_COMMAND: return kVK_RightCommand;
        case TF_SHORTCUT_FAMILY_CONTROL: return kVK_RightControl;
        case TF_SHORTCUT_FAMILY_SHIFT: return kVK_RightShift;
        case TF_SHORTCUT_FAMILY_OFF:
        default:
            return -1;
    }
}

int tf_shortcut_keycode_matches(int family, int side, int64_t keycode) {
    switch (family) {
        case TF_SHORTCUT_FAMILY_FN:
            return keycode == kVK_Function ? 1 : 0;
        case TF_SHORTCUT_FAMILY_OPTION:
        case TF_SHORTCUT_FAMILY_COMMAND:
        case TF_SHORTCUT_FAMILY_CONTROL:
        case TF_SHORTCUT_FAMILY_SHIFT: {
            int64_t left = tf_shortcut_family_left_keycode(family);
            int64_t right = tf_shortcut_family_right_keycode(family);
            if (side == TF_SHORTCUT_SIDE_LEFT) return keycode == left ? 1 : 0;
            if (side == TF_SHORTCUT_SIDE_EITHER) return (keycode == left || keycode == right) ? 1 : 0;
            return keycode == right ? 1 : 0;
        }
        case TF_SHORTCUT_FAMILY_OFF:
        default:
            return 0;
    }
}

NSString *tf_shortcut_family_display_name(TFShortcutKeyFamily family) {
    switch (family) {
        case TFShortcutKeyFamilyOption: return @"Option";
        case TFShortcutKeyFamilyFn: return @"Fn";
        case TFShortcutKeyFamilyCommand: return @"Command";
        case TFShortcutKeyFamilyControl: return @"Control";
        case TFShortcutKeyFamilyShift: return @"Shift";
        case TFShortcutKeyFamilyOff: return @"Off";
    }
    return @"Option";
}

NSString *tf_shortcut_side_display_name(TFShortcutSide side) {
    switch (side) {
        case TFShortcutSideLeft: return @"Left";
        case TFShortcutSideRight: return @"Right";
        case TFShortcutSideEither: return @"Either";
    }
    return @"Right";
}

NSString *tf_shortcut_key_display_name(TFShortcutKeyFamily family, TFShortcutSide side) {
    if (family == TFShortcutKeyFamilyOff) return @"Off";
    if (family == TFShortcutKeyFamilyFn) return @"Fn (Globe)";
    return [NSString stringWithFormat:@"%@ %@",
            tf_shortcut_side_display_name(side),
            tf_shortcut_family_display_name(family)];
}

NSString *tf_shortcut_mode_display_name(TFShortcutMode mode) {
    switch (mode) {
        case TFShortcutModeHold: return @"Hold";
        case TFShortcutModeDoubleTap: return @"Double-tap";
        case TFShortcutModeHoldOrDoubleTap: return @"Hold or double-tap";
    }
    return @"Hold or double-tap";
}

NSString *tf_shortcut_mode_phrase(TFShortcutKeyFamily family, TFShortcutSide side, TFShortcutMode mode) {
    if (family == TFShortcutKeyFamilyOff) return @"";
    NSString *name = tf_shortcut_key_display_name(family, side);
    switch (mode) {
        case TFShortcutModeHold: return [NSString stringWithFormat:@"Hold %@", name];
        case TFShortcutModeDoubleTap: return [NSString stringWithFormat:@"Double-tap %@", name];
        case TFShortcutModeHoldOrDoubleTap: return [NSString stringWithFormat:@"Hold or double-tap %@", name];
    }
    return [NSString stringWithFormat:@"Hold or double-tap %@", name];
}

NSArray<NSString *> *tf_shortcut_keycap_titles(TFShortcutKeyFamily family, TFShortcutSide side) {
    switch (family) {
        case TFShortcutKeyFamilyOff: return @[@"Off"];
        case TFShortcutKeyFamilyFn: return @[@"fn"];
        case TFShortcutKeyFamilyOption: return @[@"⌥", tf_shortcut_side_display_name(side)];
        case TFShortcutKeyFamilyCommand: return @[@"⌘", tf_shortcut_side_display_name(side)];
        case TFShortcutKeyFamilyControl: return @[@"⌃", tf_shortcut_side_display_name(side)];
        case TFShortcutKeyFamilyShift: return @[@"⇧", tf_shortcut_side_display_name(side)];
    }
    return @[];
}

TinyFlowToggleShortcut tf_toggle_shortcut_none(void) {
    TinyFlowToggleShortcut none = { -1, 0 };
    return none;
}

int tf_toggle_shortcut_is_none(TinyFlowToggleShortcut shortcut) {
    return shortcut.keycode < 0 ? 1 : 0;
}

int tf_toggle_shortcut_is_function_key(int32_t keycode) {
    switch (keycode) {
        case kVK_F1:
        case kVK_F2:
        case kVK_F3:
        case kVK_F4:
        case kVK_F5:
        case kVK_F6:
        case kVK_F7:
        case kVK_F8:
        case kVK_F9:
        case kVK_F10:
        case kVK_F11:
        case kVK_F12:
        case kVK_F13:
        case kVK_F14:
        case kVK_F15:
        case kVK_F16:
        case kVK_F17:
        case kVK_F18:
        case kVK_F19:
        case kVK_F20:
            return 1;
        default:
            return 0;
    }
}

static int tf_toggle_shortcut_is_modifier_keycode(int32_t keycode) {
    switch (keycode) {
        case kVK_Command:
        case kVK_Shift:
        case kVK_CapsLock:
        case kVK_Option:
        case kVK_Control:
        case kVK_RightCommand:
        case kVK_RightShift:
        case kVK_RightOption:
        case kVK_RightControl:
        case kVK_Function:
            return 1;
        default:
            return 0;
    }
}

int tf_toggle_shortcut_is_valid(TinyFlowToggleShortcut shortcut) {
    if (tf_toggle_shortcut_is_none(shortcut)) {
        return 0;
    }
    if (tf_toggle_shortcut_is_modifier_keycode(shortcut.keycode)) {
        return 0;
    }
    const uint32_t allowed = (uint32_t)(cmdKey | shiftKey | optionKey | controlKey);
    if ((shortcut.modifiers & ~allowed) != 0) {
        return 0;
    }
    if ((shortcut.modifiers & allowed) != 0) {
        return 1;
    }
    return tf_toggle_shortcut_is_function_key(shortcut.keycode);
}

int tf_toggle_shortcut_equal(TinyFlowToggleShortcut a, TinyFlowToggleShortcut b) {
    if (tf_toggle_shortcut_is_none(a) && tf_toggle_shortcut_is_none(b)) {
        return 1;
    }
    return (a.keycode == b.keycode && a.modifiers == b.modifiers) ? 1 : 0;
}

int tf_toggle_shortcut_encode(TinyFlowToggleShortcut shortcut, char *out, size_t capacity) {
    if (out == NULL || capacity == 0) {
        return 0;
    }
    if (tf_toggle_shortcut_is_none(shortcut)) {
        out[0] = '\0';
        return 1;
    }
    int written = snprintf(out, capacity, "%d:%u", (int)shortcut.keycode, (unsigned)shortcut.modifiers);
    return (written > 0 && (size_t)written < capacity) ? 1 : 0;
}

int tf_toggle_shortcut_decode(const char *text, TinyFlowToggleShortcut *out) {
    if (text == NULL || out == NULL || text[0] == '\0') {
        return 0;
    }
    int keycode = -1;
    unsigned modifiers = 0;
    char trailing = '\0';
    if (sscanf(text, "%d:%u%c", &keycode, &modifiers, &trailing) != 2) {
        return 0;
    }
    out->keycode = (int32_t)keycode;
    out->modifiers = (uint32_t)modifiers;
    return 1;
}

static NSString *tf_toggle_key_name(int32_t keycode) {
    switch (keycode) {
        case kVK_Space: return @"Space";
        case kVK_Return: return @"Return";
        case kVK_Tab: return @"Tab";
        case kVK_Escape: return @"Esc";
        case kVK_Delete: return @"Delete";
        case kVK_ForwardDelete: return @"Forward Delete";
        case kVK_LeftArrow: return @"←";
        case kVK_RightArrow: return @"→";
        case kVK_UpArrow: return @"↑";
        case kVK_DownArrow: return @"↓";
        case kVK_Home: return @"Home";
        case kVK_End: return @"End";
        case kVK_PageUp: return @"Page Up";
        case kVK_PageDown: return @"Page Down";
        case kVK_ANSI_A: return @"A";
        case kVK_ANSI_B: return @"B";
        case kVK_ANSI_C: return @"C";
        case kVK_ANSI_D: return @"D";
        case kVK_ANSI_E: return @"E";
        case kVK_ANSI_F: return @"F";
        case kVK_ANSI_G: return @"G";
        case kVK_ANSI_H: return @"H";
        case kVK_ANSI_I: return @"I";
        case kVK_ANSI_J: return @"J";
        case kVK_ANSI_K: return @"K";
        case kVK_ANSI_L: return @"L";
        case kVK_ANSI_M: return @"M";
        case kVK_ANSI_N: return @"N";
        case kVK_ANSI_O: return @"O";
        case kVK_ANSI_P: return @"P";
        case kVK_ANSI_Q: return @"Q";
        case kVK_ANSI_R: return @"R";
        case kVK_ANSI_S: return @"S";
        case kVK_ANSI_T: return @"T";
        case kVK_ANSI_U: return @"U";
        case kVK_ANSI_V: return @"V";
        case kVK_ANSI_W: return @"W";
        case kVK_ANSI_X: return @"X";
        case kVK_ANSI_Y: return @"Y";
        case kVK_ANSI_Z: return @"Z";
        case kVK_ANSI_0: return @"0";
        case kVK_ANSI_1: return @"1";
        case kVK_ANSI_2: return @"2";
        case kVK_ANSI_3: return @"3";
        case kVK_ANSI_4: return @"4";
        case kVK_ANSI_5: return @"5";
        case kVK_ANSI_6: return @"6";
        case kVK_ANSI_7: return @"7";
        case kVK_ANSI_8: return @"8";
        case kVK_ANSI_9: return @"9";
        case kVK_ANSI_Minus: return @"-";
        case kVK_ANSI_Equal: return @"=";
        case kVK_ANSI_LeftBracket: return @"[";
        case kVK_ANSI_RightBracket: return @"]";
        case kVK_ANSI_Backslash: return @"\\";
        case kVK_ANSI_Semicolon: return @";";
        case kVK_ANSI_Quote: return @"'";
        case kVK_ANSI_Grave: return @"`";
        case kVK_ANSI_Comma: return @",";
        case kVK_ANSI_Period: return @".";
        case kVK_ANSI_Slash: return @"/";
        case kVK_F1: return @"F1";
        case kVK_F2: return @"F2";
        case kVK_F3: return @"F3";
        case kVK_F4: return @"F4";
        case kVK_F5: return @"F5";
        case kVK_F6: return @"F6";
        case kVK_F7: return @"F7";
        case kVK_F8: return @"F8";
        case kVK_F9: return @"F9";
        case kVK_F10: return @"F10";
        case kVK_F11: return @"F11";
        case kVK_F12: return @"F12";
        case kVK_F13: return @"F13";
        case kVK_F14: return @"F14";
        case kVK_F15: return @"F15";
        case kVK_F16: return @"F16";
        case kVK_F17: return @"F17";
        case kVK_F18: return @"F18";
        case kVK_F19: return @"F19";
        case kVK_F20: return @"F20";
        default:
            return [NSString stringWithFormat:@"Key %d", (int)keycode];
    }
}

NSArray<NSString *> *tf_toggle_shortcut_keycap_titles(TinyFlowToggleShortcut shortcut) {
    if (tf_toggle_shortcut_is_none(shortcut)) {
        return @[];
    }
    NSMutableArray<NSString *> *titles = [NSMutableArray array];
    if ((shortcut.modifiers & controlKey) != 0) [titles addObject:@"⌃"];
    if ((shortcut.modifiers & optionKey) != 0) [titles addObject:@"⌥"];
    if ((shortcut.modifiers & shiftKey) != 0) [titles addObject:@"⇧"];
    if ((shortcut.modifiers & cmdKey) != 0) [titles addObject:@"⌘"];
    [titles addObject:tf_toggle_key_name(shortcut.keycode)];
    return [titles copy];
}

NSString *tf_toggle_shortcut_display(TinyFlowToggleShortcut shortcut) {
    if (tf_toggle_shortcut_is_none(shortcut)) {
        return @"";
    }
    NSArray<NSString *> *titles = tf_toggle_shortcut_keycap_titles(shortcut);
    return [titles componentsJoinedByString:@""];
}

NSString *tf_toggle_shortcut_accessibility_label(TinyFlowToggleShortcut shortcut) {
    if (tf_toggle_shortcut_is_none(shortcut)) {
        return @"No toggle shortcut";
    }
    NSMutableArray<NSString *> *parts = [NSMutableArray array];
    if ((shortcut.modifiers & controlKey) != 0) [parts addObject:@"Control"];
    if ((shortcut.modifiers & optionKey) != 0) [parts addObject:@"Option"];
    if ((shortcut.modifiers & shiftKey) != 0) [parts addObject:@"Shift"];
    if ((shortcut.modifiers & cmdKey) != 0) [parts addObject:@"Command"];
    [parts addObject:tf_toggle_key_name(shortcut.keycode)];
    return [parts componentsJoinedByString:@" "];
}
