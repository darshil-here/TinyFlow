// TinyFlow preference contracts, legacy migration, and dock policy helpers.
#if !__has_feature(objc_arc)
#error "native/settings_prefs.m must be compiled with -fobjc-arc"
#endif

#import "../include/tinyflow-ui.h"
#include "../include/tinyflow-models.h"
#import "../include/tinyflow-history.h"

NS_ASSUME_NONNULL_BEGIN

NSNotificationName const TFShowDockIconPreferenceDidChangeNotification =
    @"TFShowDockIconPreferenceDidChangeNotification";

static NSString * const kTFPrefLanguage                     = @"com.tinyflow.language";
static NSString * const kTFPrefMicrophoneUID                = @"com.tinyflow.microphoneUID";
static NSString * const kTFPrefDictationKey                 = @"com.tinyflow.dictationKey";
static NSString * const kTFPrefDoubleTapEnabled             = @"com.tinyflow.doubleTapEnabled";
static NSString * const kTFPrefToggleShortcut               = @"com.tinyflow.toggleShortcut";
static NSString * const kTFPrefAutoPaste                    = @"com.tinyflow.autoPaste";
static NSString * const kTFPrefLaunchAtLogin                = @"com.tinyflow.launchAtLogin";
static NSString * const kTFPrefSoundEffects                 = @"com.tinyflow.soundEffects";
static NSString * const kTFPrefSetupCompleted               = @"com.tinyflow.setupCompleted";

static NSString * const kTFPrefShortcutKeyFamily            = @"com.tinyflow.shortcut.keyFamily";
static NSString * const kTFPrefShortcutSide                 = @"com.tinyflow.shortcut.side";
static NSString * const kTFPrefShortcutMode                 = @"com.tinyflow.shortcut.mode";

static NSString * const kTFPrefTurnOffMic                   = @"com.tinyflow.audio.turnOffMicWhenNotDictating";
static NSString * const kTFPrefPreferBuiltinMic             = @"com.tinyflow.audio.preferBuiltinMic";
static NSString * const kTFPrefOtherAudioAction             = @"com.tinyflow.audio.otherAudioAction";

static NSString * const kTFPrefHistoryRetentionDays         = @"com.tinyflow.history.retentionDays";
static NSString * const kTFPrefHistoryKeepRecordings        = @"com.tinyflow.history.keepRecordings";
static NSString * const kTFPrefCleanupEnabled               = @"com.tinyflow.cleanup.enabled";

static NSString * const kTFPrefShowDockIcon                 = @"com.tinyflow.showDockIcon";
static NSString * const kTFPrefSoundStyle                   = @"com.tinyflow.sound.style";
static NSString * const kTFPrefSoundVolume                  = @"com.tinyflow.sound.volume";
static NSString * const kTFPrefUpdateChannel                = @"com.tinyflow.update.channel";

static NSString * const kTFLegacyVocabEntries               = @"tf.vocab.entries";
static NSString * const kTFLegacyVocabLearningEnabled       = @"tf.vocab.learningEnabled";

static BOOL tf_pref_bool(NSUserDefaults *defaults, NSString *key, BOOL fallback) {
    id stored = [defaults objectForKey:key];
    return (stored != nil) ? [stored boolValue] : fallback;
}

static NSInteger tf_pref_integer(NSUserDefaults *defaults, NSString *key, NSInteger fallback) {
    id stored = [defaults objectForKey:key];
    return [stored isKindOfClass:NSNumber.class] ? [stored integerValue] : fallback;
}

static NSString * _Nullable tf_pref_string(NSUserDefaults *defaults, NSString *key, NSString * _Nullable fallback) {
    id stored = [defaults objectForKey:key];
    return [stored isKindOfClass:NSString.class] ? (NSString *)stored : fallback;
}

static void tf_pref_notify(BOOL inputChanged) {
    if (inputChanged) tf_input_preferences_changed();
    tf_settings_preferences_did_change();
}

#pragma mark - Value Conversions

NSString *tf_shortcut_key_family_pref_value(TFShortcutKeyFamily family) {
    switch (family) {
        case TFShortcutKeyFamilyOption: return @"option";
        case TFShortcutKeyFamilyFn: return @"fn";
        case TFShortcutKeyFamilyCommand: return @"command";
        case TFShortcutKeyFamilyControl: return @"control";
        case TFShortcutKeyFamilyShift: return @"shift";
        case TFShortcutKeyFamilyOff: return @"off";
    }
    return @"option";
}

TFShortcutKeyFamily tf_shortcut_key_family_from_pref_value(NSString * _Nullable value) {
    NSString *v = value.lowercaseString;
    if ([v isEqualToString:@"fn"]) return TFShortcutKeyFamilyFn;
    if ([v isEqualToString:@"command"]) return TFShortcutKeyFamilyCommand;
    if ([v isEqualToString:@"control"]) return TFShortcutKeyFamilyControl;
    if ([v isEqualToString:@"shift"]) return TFShortcutKeyFamilyShift;
    if ([v isEqualToString:@"off"]) return TFShortcutKeyFamilyOff;
    return TFShortcutKeyFamilyOption;
}

NSString *tf_shortcut_side_pref_value(TFShortcutSide side) {
    switch (side) {
        case TFShortcutSideLeft: return @"left";
        case TFShortcutSideRight: return @"right";
        case TFShortcutSideEither: return @"either";
    }
    return @"right";
}

TFShortcutSide tf_shortcut_side_from_pref_value(NSString * _Nullable value) {
    NSString *v = value.lowercaseString;
    if ([v isEqualToString:@"left"]) return TFShortcutSideLeft;
    if ([v isEqualToString:@"either"]) return TFShortcutSideEither;
    return TFShortcutSideRight;
}

NSString *tf_shortcut_mode_pref_value(TFShortcutMode mode) {
    switch (mode) {
        case TFShortcutModeHold: return @"hold";
        case TFShortcutModeDoubleTap: return @"doubleTap";
        case TFShortcutModeHoldOrDoubleTap: return @"holdOrDoubleTap";
    }
    return @"holdOrDoubleTap";
}

TFShortcutMode tf_shortcut_mode_from_pref_value(NSString * _Nullable value) {
    NSString *v = value.lowercaseString;
    if ([v isEqualToString:@"hold"]) return TFShortcutModeHold;
    if ([v isEqualToString:@"doubletap"] || [v isEqualToString:@"double-tap"] || [v isEqualToString:@"double_tap"]) {
        return TFShortcutModeDoubleTap;
    }
    return TFShortcutModeHoldOrDoubleTap;
}

NSString *tf_other_audio_action_pref_value(TFOtherAudioAction action) {
    switch (action) {
        case TFOtherAudioActionDoNothing: return @"doNothing";
        case TFOtherAudioActionMute: return @"mute";
        case TFOtherAudioActionLowerVolume: return @"lowerVolume";
    }
    return @"doNothing";
}

TFOtherAudioAction tf_other_audio_action_from_pref_value(NSString * _Nullable value) {
    NSString *v = value.lowercaseString;
    if ([v isEqualToString:@"mute"]) return TFOtherAudioActionMute;
    if ([v isEqualToString:@"lowervolume"] || [v isEqualToString:@"lower_volume"] || [v isEqualToString:@"lower-volume"]) {
        return TFOtherAudioActionLowerVolume;
    }
    return TFOtherAudioActionDoNothing;
}

NSString *tf_sound_style_pref_value(TFSoundStyle style) {
    switch (style) {
        case TFSoundStyleClassicKeys: return @"classicKeys";
        case TFSoundStyleSoft: return @"soft";
    }
    return @"classicKeys";
}

TFSoundStyle tf_sound_style_from_pref_value(NSString * _Nullable value) {
    return [value.lowercaseString isEqualToString:@"soft"] ? TFSoundStyleSoft : TFSoundStyleClassicKeys;
}

NSString *tf_update_channel_pref_value(TFUpdateChannel channel) {
    switch (channel) {
        case TFUpdateChannelStable: return @"stable";
        case TFUpdateChannelBeta: return @"beta";
    }
    return @"stable";
}

TFUpdateChannel tf_update_channel_from_pref_value(NSString * _Nullable value) {
    return [value.lowercaseString isEqualToString:@"beta"] ? TFUpdateChannelBeta : TFUpdateChannelStable;
}

NSString *tf_sound_style_display_name(TFSoundStyle style) {
    switch (style) {
        case TFSoundStyleClassicKeys: return @"Classic keys";
        case TFSoundStyleSoft: return @"Soft";
    }
    return @"Classic keys";
}

NSString *tf_sound_summary_text(BOOL enabled, TFSoundStyle style, double volume) {
    if (!enabled) return @"Off";
    if (volume < 0.0) volume = 0.0;
    if (volume > 1.0) volume = 1.0;
    NSInteger percent = (NSInteger)(volume * 100.0 + 0.5);
    return [NSString stringWithFormat:@"On · %@ · %ld%%",
            tf_sound_style_display_name(style), (long)percent];
}

#pragma mark - Old Shortcut Compatibility Mapping

static TFShortcutKeyFamily tf_family_from_old_dictation_key(NSString * _Nullable oldValue) {
    NSString *v = oldValue ?: @"rightOption";
    if ([v isEqualToString:@"leftOption"] || [v isEqualToString:@"rightOption"]) return TFShortcutKeyFamilyOption;
    if ([v isEqualToString:@"fn"]) return TFShortcutKeyFamilyFn;
    if ([v isEqualToString:@"rightCommand"]) return TFShortcutKeyFamilyCommand;
    if ([v isEqualToString:@"rightControl"]) return TFShortcutKeyFamilyControl;
    if ([v isEqualToString:@"rightShift"]) return TFShortcutKeyFamilyShift;
    if ([v isEqualToString:@"off"]) return TFShortcutKeyFamilyOff;
    return TFShortcutKeyFamilyOption;
}

static TFShortcutSide tf_side_from_old_dictation_key(NSString * _Nullable oldValue) {
    NSString *v = oldValue ?: @"rightOption";
    if ([v isEqualToString:@"leftOption"]) return TFShortcutSideLeft;
    if ([v isEqualToString:@"fn"]) return TFShortcutSideEither;
    return TFShortcutSideRight;
}

static NSString *tf_old_dictation_key_from_new(TFShortcutKeyFamily family, TFShortcutSide side) {
    switch (family) {
        case TFShortcutKeyFamilyOption:
            return (side == TFShortcutSideLeft) ? @"leftOption" : @"rightOption";
        case TFShortcutKeyFamilyFn: return @"fn";
        case TFShortcutKeyFamilyCommand: return @"rightCommand";
        case TFShortcutKeyFamilyControl: return @"rightControl";
        case TFShortcutKeyFamilyShift: return @"rightShift";
        case TFShortcutKeyFamilyOff: return @"off";
    }
    return @"rightOption";
}

static void tf_write_old_dictation_key(NSUserDefaults *defaults, TFShortcutKeyFamily family, TFShortcutSide side) {
    [defaults setObject:tf_old_dictation_key_from_new(family, side) forKey:kTFPrefDictationKey];
}

static void tf_write_shortcut_keys(NSUserDefaults *defaults,
                                   TFShortcutKeyFamily family,
                                   TFShortcutSide side,
                                   TFShortcutMode mode) {
    [defaults setObject:tf_shortcut_key_family_pref_value(family) forKey:kTFPrefShortcutKeyFamily];
    [defaults setObject:tf_shortcut_side_pref_value(side) forKey:kTFPrefShortcutSide];
    [defaults setObject:tf_shortcut_mode_pref_value(mode) forKey:kTFPrefShortcutMode];
}

#pragma mark - Migration

void tf_settings_migrate_preferences(void) {
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];

    // Drop legacy stored data from the removed feature once.
    [defaults removeObjectForKey:kTFLegacyVocabEntries];
    [defaults removeObjectForKey:kTFLegacyVocabLearningEnabled];

    // Persist the new shortcut contract, deriving it from legacy keys when absent.
    BOOL wrote = NO;
    if (tf_pref_string(defaults, kTFPrefShortcutKeyFamily, nil) == nil) {
        [defaults setObject:tf_shortcut_key_family_pref_value(tf_setting_shortcut_key_family())
                     forKey:kTFPrefShortcutKeyFamily];
        wrote = YES;
    }
    if (tf_pref_string(defaults, kTFPrefShortcutSide, nil) == nil) {
        [defaults setObject:tf_shortcut_side_pref_value(tf_setting_shortcut_side())
                     forKey:kTFPrefShortcutSide];
        wrote = YES;
    }
    if (tf_pref_string(defaults, kTFPrefShortcutMode, nil) == nil) {
        [defaults setObject:tf_shortcut_mode_pref_value(tf_setting_shortcut_mode())
                     forKey:kTFPrefShortcutMode];
        wrote = YES;
    }
    if (wrote) {
        tf_pref_notify(NO);
    }
}

#pragma mark - Existing Preferences

NSString *tf_setting_language(void) {
    return tf_model_canonical_language([[NSUserDefaults standardUserDefaults] stringForKey:kTFPrefLanguage]);
}

void tf_set_pref_language(NSString *code) {
    [[NSUserDefaults standardUserDefaults] setObject:tf_model_canonical_language(code)
                                              forKey:kTFPrefLanguage];
    tf_pref_notify(YES);
}

NSString *tf_setting_microphone_uid(void) {
    return tf_pref_string([NSUserDefaults standardUserDefaults], kTFPrefMicrophoneUID, @"");
}

void tf_set_pref_mic(NSString *uid) {
    [[NSUserDefaults standardUserDefaults] setObject:(uid != nil ? uid : @"")
                                              forKey:kTFPrefMicrophoneUID];
    tf_pref_notify(YES);
}

void tf_set_pref_microphone_uid(NSString *uid) {
    tf_set_pref_mic(uid);
}

TinyFlowToggleShortcut tf_setting_toggle_shortcut(void) {
    NSString *stored = [[NSUserDefaults standardUserDefaults] stringForKey:kTFPrefToggleShortcut];
    TinyFlowToggleShortcut shortcut = tf_toggle_shortcut_none();
    if (stored == nil || stored.length == 0) return shortcut;
    if (!tf_toggle_shortcut_decode(stored.UTF8String, &shortcut)) return tf_toggle_shortcut_none();
    if (!tf_toggle_shortcut_is_valid(shortcut)) return tf_toggle_shortcut_none();
    return shortcut;
}

void tf_set_pref_toggle_shortcut(TinyFlowToggleShortcut shortcut) {
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    if (tf_toggle_shortcut_is_none(shortcut)) {
        [defaults removeObjectForKey:kTFPrefToggleShortcut];
    } else {
        char encoded[64];
        if (tf_toggle_shortcut_encode(shortcut, encoded, sizeof(encoded))) {
            [defaults setObject:[NSString stringWithUTF8String:encoded] forKey:kTFPrefToggleShortcut];
        }
    }
    tf_pref_notify(YES);
}

BOOL tf_setting_auto_paste(void) {
    return tf_pref_bool([NSUserDefaults standardUserDefaults], kTFPrefAutoPaste, YES);
}

void tf_set_pref_auto_paste(BOOL enabled) {
    [[NSUserDefaults standardUserDefaults] setBool:enabled forKey:kTFPrefAutoPaste];
    tf_pref_notify(YES);
}

BOOL tf_setting_launch_at_login(void) {
    return tf_pref_bool([NSUserDefaults standardUserDefaults], kTFPrefLaunchAtLogin, NO);
}

void tf_set_pref_launch_at_login(BOOL enabled) {
    [[NSUserDefaults standardUserDefaults] setBool:enabled forKey:kTFPrefLaunchAtLogin];
    tf_pref_notify(NO);
}

BOOL tf_setting_sound_effects(void) {
    return tf_pref_bool([NSUserDefaults standardUserDefaults], kTFPrefSoundEffects, NO);
}

void tf_set_pref_sound_effects(BOOL enabled) {
    [[NSUserDefaults standardUserDefaults] setBool:enabled forKey:kTFPrefSoundEffects];
    tf_pref_notify(NO);
}

BOOL tf_setting_sound_enabled(void) {
    return tf_setting_sound_effects();
}

void tf_set_pref_sound_enabled(BOOL enabled) {
    tf_set_pref_sound_effects(enabled);
}

BOOL tf_setting_setup_completed(void) {
    return tf_pref_bool([NSUserDefaults standardUserDefaults], kTFPrefSetupCompleted, NO);
}

void tf_mark_setup_done(void) {
    [[NSUserDefaults standardUserDefaults] setBool:YES forKey:kTFPrefSetupCompleted];
}

#pragma mark - Dictation Shortcut Preferences

TFShortcutKeyFamily tf_setting_shortcut_key_family(void) {
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    NSString *stored = tf_pref_string(defaults, kTFPrefShortcutKeyFamily, nil);
    if (stored != nil) return tf_shortcut_key_family_from_pref_value(stored);
    return tf_family_from_old_dictation_key([defaults stringForKey:kTFPrefDictationKey]);
}

TFShortcutSide tf_setting_shortcut_side(void) {
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    NSString *stored = tf_pref_string(defaults, kTFPrefShortcutSide, nil);
    if (stored != nil) return tf_shortcut_side_from_pref_value(stored);
    return tf_side_from_old_dictation_key([defaults stringForKey:kTFPrefDictationKey]);
}

TFShortcutMode tf_setting_shortcut_mode(void) {
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    NSString *stored = tf_pref_string(defaults, kTFPrefShortcutMode, nil);
    if (stored != nil) return tf_shortcut_mode_from_pref_value(stored);
    BOOL doubleTap = tf_pref_bool(defaults, kTFPrefDoubleTapEnabled, YES);
    return doubleTap ? TFShortcutModeHoldOrDoubleTap : TFShortcutModeHold;
}

void tf_set_pref_shortcut_key_family(TFShortcutKeyFamily family) {
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    TFShortcutSide side = tf_setting_shortcut_side();
    TFShortcutMode mode = tf_setting_shortcut_mode();
    tf_write_shortcut_keys(defaults, family, side, mode);
    tf_write_old_dictation_key(defaults, family, side);
    tf_pref_notify(YES);
}

void tf_set_pref_shortcut_side(TFShortcutSide side) {
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    TFShortcutKeyFamily family = tf_setting_shortcut_key_family();
    TFShortcutMode mode = tf_setting_shortcut_mode();
    tf_write_shortcut_keys(defaults, family, side, mode);
    tf_write_old_dictation_key(defaults, family, side);
    tf_pref_notify(YES);
}

void tf_set_pref_shortcut_mode(TFShortcutMode mode) {
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    TFShortcutKeyFamily family = tf_setting_shortcut_key_family();
    TFShortcutSide side = tf_setting_shortcut_side();
    tf_write_shortcut_keys(defaults, family, side, mode);
    [defaults setBool:(mode != TFShortcutModeHold) forKey:kTFPrefDoubleTapEnabled];
    tf_pref_notify(YES);
}

uint32_t tf_setting_dictation_key(void) {
    TFShortcutKeyFamily family = tf_setting_shortcut_key_family();
    TFShortcutSide side = tf_setting_shortcut_side();
    switch (family) {
        case TFShortcutKeyFamilyOff: return TF_DICTATION_KEY_OFF;
        case TFShortcutKeyFamilyFn: return TF_DICTATION_KEY_FN;
        case TFShortcutKeyFamilyCommand: return TF_DICTATION_KEY_RIGHT_COMMAND;
        case TFShortcutKeyFamilyControl: return TF_DICTATION_KEY_RIGHT_CONTROL;
        case TFShortcutKeyFamilyShift: return TF_DICTATION_KEY_RIGHT_SHIFT;
        case TFShortcutKeyFamilyOption:
            return (side == TFShortcutSideLeft) ? TF_DICTATION_KEY_LEFT_OPTION : TF_DICTATION_KEY_RIGHT_OPTION;
    }
    return TF_DICTATION_KEY_RIGHT_OPTION;
}

BOOL tf_setting_double_tap_enabled(void) {
    return tf_setting_shortcut_mode() != TFShortcutModeHold;
}

void tf_set_pref_dictation_key(uint32_t key) {
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    TFShortcutKeyFamily family = TFShortcutKeyFamilyOption;
    TFShortcutSide side = TFShortcutSideRight;
    switch (key) {
        case TF_DICTATION_KEY_RIGHT_OPTION: family = TFShortcutKeyFamilyOption; side = TFShortcutSideRight; break;
        case TF_DICTATION_KEY_LEFT_OPTION: family = TFShortcutKeyFamilyOption; side = TFShortcutSideLeft; break;
        case TF_DICTATION_KEY_FN: family = TFShortcutKeyFamilyFn; side = TFShortcutSideEither; break;
        case TF_DICTATION_KEY_RIGHT_COMMAND: family = TFShortcutKeyFamilyCommand; side = TFShortcutSideRight; break;
        case TF_DICTATION_KEY_RIGHT_CONTROL: family = TFShortcutKeyFamilyControl; side = TFShortcutSideRight; break;
        case TF_DICTATION_KEY_RIGHT_SHIFT: family = TFShortcutKeyFamilyShift; side = TFShortcutSideRight; break;
        case TF_DICTATION_KEY_OFF:
        default: family = TFShortcutKeyFamilyOff; side = TFShortcutSideRight; break;
    }
    TFShortcutMode mode = tf_setting_shortcut_mode();
    tf_write_shortcut_keys(defaults, family, side, mode);
    [defaults setObject:[NSString stringWithUTF8String:tf_dictation_key_pref_value(key)]
                 forKey:kTFPrefDictationKey];
    tf_pref_notify(YES);
}

void tf_set_pref_double_tap(BOOL enabled) {
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    TFShortcutMode current = tf_setting_shortcut_mode();
    TFShortcutMode mode = current;
    if (enabled) {
        if (current == TFShortcutModeHold) mode = TFShortcutModeHoldOrDoubleTap;
    } else {
        mode = TFShortcutModeHold;
    }
    TFShortcutKeyFamily family = tf_setting_shortcut_key_family();
    TFShortcutSide side = tf_setting_shortcut_side();
    tf_write_shortcut_keys(defaults, family, side, mode);
    [defaults setBool:enabled forKey:kTFPrefDoubleTapEnabled];
    tf_pref_notify(YES);
}

#pragma mark - Audio Preferences

BOOL tf_setting_turn_off_mic_when_not_dictating(void) {
    return tf_pref_bool([NSUserDefaults standardUserDefaults], kTFPrefTurnOffMic, YES);
}

void tf_set_pref_turn_off_mic_when_not_dictating(BOOL enabled) {
    [[NSUserDefaults standardUserDefaults] setBool:enabled forKey:kTFPrefTurnOffMic];
    tf_pref_notify(YES);
}

BOOL tf_setting_prefer_builtin_mic(void) {
    return tf_pref_bool([NSUserDefaults standardUserDefaults], kTFPrefPreferBuiltinMic, YES);
}

void tf_set_pref_prefer_builtin_mic(BOOL enabled) {
    [[NSUserDefaults standardUserDefaults] setBool:enabled forKey:kTFPrefPreferBuiltinMic];
    tf_pref_notify(YES);
}

TFOtherAudioAction tf_setting_other_audio_action(void) {
    NSString *stored = tf_pref_string([NSUserDefaults standardUserDefaults], kTFPrefOtherAudioAction, nil);
    return tf_other_audio_action_from_pref_value(stored);
}

void tf_set_pref_other_audio_action(TFOtherAudioAction action) {
    [[NSUserDefaults standardUserDefaults] setObject:tf_other_audio_action_pref_value(action)
                                              forKey:kTFPrefOtherAudioAction];
    tf_pref_notify(YES);
}

#pragma mark - History Preferences

static BOOL tf_history_retention_is_valid(NSInteger days) {
    return days == -1 || days == 0 || days == 1 || days == 7 || days == 30 || days == 90;
}

NSInteger tf_setting_history_retention_days(void) {
    NSInteger days = tf_pref_integer([NSUserDefaults standardUserDefaults], kTFPrefHistoryRetentionDays, 7);
    return tf_history_retention_is_valid(days) ? days : 7;
}

void tf_set_pref_history_retention_days(NSInteger days) {
    if (!tf_history_retention_is_valid(days)) days = 7;
    [[NSUserDefaults standardUserDefaults] setInteger:days forKey:kTFPrefHistoryRetentionDays];
    tf_history_apply_retention();
    tf_pref_notify(NO);
}

BOOL tf_setting_history_keep_recordings(void) {
    return tf_pref_bool([NSUserDefaults standardUserDefaults], kTFPrefHistoryKeepRecordings, NO);
}

void tf_set_pref_history_keep_recordings(BOOL enabled) {
    [[NSUserDefaults standardUserDefaults] setBool:enabled forKey:kTFPrefHistoryKeepRecordings];
    tf_history_apply_keep_recordings();
    tf_pref_notify(NO);
}

#pragma mark - Cleanup Preferences

BOOL tf_setting_cleanup_enabled(void) {
    return tf_pref_bool([NSUserDefaults standardUserDefaults], kTFPrefCleanupEnabled, YES);
}

void tf_set_pref_cleanup_enabled(BOOL enabled) {
    [[NSUserDefaults standardUserDefaults] setBool:enabled forKey:kTFPrefCleanupEnabled];
    tf_pref_notify(NO);
}

#pragma mark - Application Preferences

BOOL tf_setting_show_dock_icon(void) {
    return tf_pref_bool([NSUserDefaults standardUserDefaults], kTFPrefShowDockIcon, YES);
}

void tf_set_pref_show_dock_icon(BOOL show) {
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    BOOL old = tf_pref_bool(defaults, kTFPrefShowDockIcon, YES);
    [defaults setBool:show forKey:kTFPrefShowDockIcon];
    if (old != show) {
        [[NSNotificationCenter defaultCenter] postNotificationName:TFShowDockIconPreferenceDidChangeNotification
                                                            object:nil];
    }
    tf_pref_notify(NO);
}

TFSoundStyle tf_setting_sound_style(void) {
    NSString *stored = tf_pref_string([NSUserDefaults standardUserDefaults], kTFPrefSoundStyle, nil);
    return tf_sound_style_from_pref_value(stored);
}

void tf_set_pref_sound_style(TFSoundStyle style) {
    [[NSUserDefaults standardUserDefaults] setObject:tf_sound_style_pref_value(style)
                                              forKey:kTFPrefSoundStyle];
    tf_pref_notify(NO);
}

double tf_setting_sound_volume(void) {
    id stored = [[NSUserDefaults standardUserDefaults] objectForKey:kTFPrefSoundVolume];
    double volume = [stored isKindOfClass:NSNumber.class] ? [stored doubleValue] : 0.5;
    if (volume < 0.0) volume = 0.0;
    if (volume > 1.0) volume = 1.0;
    return volume;
}

void tf_set_pref_sound_volume(double volume) {
    if (volume < 0.0) volume = 0.0;
    if (volume > 1.0) volume = 1.0;
    [[NSUserDefaults standardUserDefaults] setObject:@(volume) forKey:kTFPrefSoundVolume];
    tf_pref_notify(NO);
}

TFUpdateChannel tf_setting_update_channel(void) {
    NSString *stored = tf_pref_string([NSUserDefaults standardUserDefaults], kTFPrefUpdateChannel, nil);
    return tf_update_channel_from_pref_value(stored);
}

void tf_set_pref_update_channel(TFUpdateChannel channel) {
    [[NSUserDefaults standardUserDefaults] setObject:tf_update_channel_pref_value(channel)
                                              forKey:kTFPrefUpdateChannel];
    tf_pref_notify(NO);
}

NSString *tf_setting_interface_language(void) {
    return @"en";
}

NSString *tf_setting_interface_language_display_name(void) {
    return @"English";
}

#pragma mark - Dock Policy

NSApplicationActivationPolicy tf_activation_policy_for_dock_icon(BOOL showDockIcon) {
    return showDockIcon ? NSApplicationActivationPolicyRegular : NSApplicationActivationPolicyAccessory;
}

NS_ASSUME_NONNULL_END
