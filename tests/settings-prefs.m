#import <AppKit/AppKit.h>
#import <Foundation/Foundation.h>

#include <stdio.h>
#include <stdlib.h>

#include "tinyflow-ui.h"

/*
 * Permission-free tests for native/settings_prefs.m:
 * - New preference defaults and validation/clamping
 * - Legacy shortcut migration and old/new coherence
 * - Legacy vocabulary key cleanup
 * - Dock icon policy helper and preference notification
 */

static NSUInteger gInputPrefsChangedCalls = 0;
static NSUInteger gPrefsDidChangeCalls = 0;
static NSUInteger gHistoryRetentionApplyCalls = 0;
static NSUInteger gHistoryKeepApplyCalls = 0;

void tf_input_preferences_changed(void) { gInputPrefsChangedCalls++; }
void tf_settings_preferences_did_change(void) { gPrefsDidChangeCalls++; }
void tf_history_apply_retention(void) { gHistoryRetentionApplyCalls++; }
void tf_history_apply_keep_recordings(void) { gHistoryKeepApplyCalls++; }

@interface TestDefaults : NSObject
@property (nonatomic, strong) NSMutableDictionary<NSString *, id> *store;
+ (instancetype)standardUserDefaults;
- (void)reset;
- (nullable id)objectForKey:(NSString *)key;
- (nullable NSString *)stringForKey:(NSString *)key;
- (nullable NSDictionary *)dictionaryForKey:(NSString *)key;
- (BOOL)boolForKey:(NSString *)key;
- (NSInteger)integerForKey:(NSString *)key;
- (void)setObject:(nullable id)value forKey:(NSString *)key;
- (void)setBool:(BOOL)value forKey:(NSString *)key;
- (void)setInteger:(NSInteger)value forKey:(NSString *)key;
- (void)removeObjectForKey:(NSString *)key;
@end

static TestDefaults *gTestDefaults = nil;

@implementation TestDefaults
+ (instancetype)standardUserDefaults {
    if (gTestDefaults == nil) {
        gTestDefaults = [[TestDefaults alloc] init];
        gTestDefaults.store = [NSMutableDictionary dictionary];
    }
    return gTestDefaults;
}
- (void)reset { [self.store removeAllObjects]; }
- (nullable id)objectForKey:(NSString *)key { return self.store[key]; }
- (nullable NSString *)stringForKey:(NSString *)key {
    id v = self.store[key];
    return [v isKindOfClass:[NSString class]] ? (NSString *)v : nil;
}
- (nullable NSDictionary *)dictionaryForKey:(NSString *)key {
    id v = self.store[key];
    return [v isKindOfClass:[NSDictionary class]] ? (NSDictionary *)v : nil;
}
- (BOOL)boolForKey:(NSString *)key {
    id v = self.store[key];
    return [v respondsToSelector:@selector(boolValue)] ? [v boolValue] : NO;
}
- (NSInteger)integerForKey:(NSString *)key {
    id v = self.store[key];
    return [v respondsToSelector:@selector(integerValue)] ? [v integerValue] : 0;
}
- (void)setObject:(nullable id)value forKey:(NSString *)key {
    if (value == nil) [self.store removeObjectForKey:key];
    else self.store[key] = value;
}
- (void)setBool:(BOOL)value forKey:(NSString *)key { self.store[key] = @(value); }
- (void)setInteger:(NSInteger)value forKey:(NSString *)key { self.store[key] = @(value); }
- (void)removeObjectForKey:(NSString *)key { [self.store removeObjectForKey:key]; }
@end

NSString *tf_model_canonical_language(NSString *code) {
    return code.length > 0 ? code : @"en";
}

#define NSUserDefaults TestDefaults
#import "../native/settings_prefs.m"
#undef NSUserDefaults

static void check(BOOL condition, const char *message) {
    if (!condition) {
        fprintf(stderr, "FAIL: %s\n", message);
        exit(EXIT_FAILURE);
    }
}

static void reset_env(void) {
    [[TestDefaults standardUserDefaults] reset];
    gInputPrefsChangedCalls = 0;
    gPrefsDidChangeCalls = 0;
    gHistoryRetentionApplyCalls = 0;
    gHistoryKeepApplyCalls = 0;
}

static void test_defaults(void) {
    reset_env();
    check(tf_setting_shortcut_key_family() == TFShortcutKeyFamilyOption,
          "Shortcut family must default to Option.");
    check(tf_setting_shortcut_side() == TFShortcutSideRight,
          "Shortcut side must default to Right.");
    check(tf_setting_shortcut_mode() == TFShortcutModeHoldOrDoubleTap,
          "Shortcut mode must default to Hold or double-tap.");
    check(tf_setting_dictation_key() == TF_DICTATION_KEY_RIGHT_OPTION,
          "Legacy dictation key must default to Right Option.");
    check(tf_setting_double_tap_enabled() == YES,
          "Legacy double-tap must default ON.");

    check(tf_setting_turn_off_mic_when_not_dictating() == YES,
          "Turn off mic when not dictating must default ON.");
    check(tf_setting_prefer_builtin_mic() == YES,
          "Prefer built-in mic must default ON.");
    check(tf_setting_other_audio_action() == TFOtherAudioActionDoNothing,
          "Other audio action must default Do Nothing.");

    check(tf_setting_history_retention_days() == 7,
          "History retention must default to 7 days.");
    check(tf_setting_history_keep_recordings() == NO,
          "Keep recordings must default OFF.");

    check(tf_setting_cleanup_enabled() == YES,
          "Cleanup must default ON.");

    check(tf_setting_show_dock_icon() == YES,
          "Show Dock icon must default ON.");
    check(tf_setting_sound_style() == TFSoundStyleClassicKeys,
          "Sound style must default to Classic keys.");
    check(tf_setting_sound_volume() == 0.5,
          "Sound volume must default to 0.5.");
    check(tf_setting_update_channel() == TFUpdateChannelStable,
          "Update channel must default to Stable.");
    check([tf_setting_interface_language() isEqualToString:@"en"] &&
          [tf_setting_interface_language_display_name() isEqualToString:@"English"],
          "Interface language must be fixed English.");

    check([tf_setting_language() isEqualToString:@"en"],
          "Recognition language must default to English.");
    check([tf_setting_microphone_uid() isEqualToString:@""],
          "Microphone UID must default empty.");
    check(tf_toggle_shortcut_is_none(tf_setting_toggle_shortcut()),
          "Toggle shortcut must default unset.");
    check(tf_setting_auto_paste() == YES, "Auto-paste must default ON.");
    check(tf_setting_launch_at_login() == NO, "Launch at Login must default OFF.");
    check(tf_setting_sound_effects() == NO, "Sound effects must default OFF.");
    check(tf_setting_sound_enabled() == NO, "Sound enabled alias must default OFF.");
    check(tf_setting_setup_completed() == NO, "Setup completed must default OFF.");

    check(tf_activation_policy_for_dock_icon(YES) == NSApplicationActivationPolicyRegular,
          "Show Dock icon ON must map to Regular activation policy.");
    check(tf_activation_policy_for_dock_icon(NO) == NSApplicationActivationPolicyAccessory,
          "Show Dock icon OFF must map to Accessory activation policy.");
}

static void test_shortcut_migration_and_coherence(void) {
    reset_env();
    TestDefaults *d = [TestDefaults standardUserDefaults];
    [d setObject:@"leftOption" forKey:@"com.tinyflow.dictationKey"];
    [d setBool:NO forKey:@"com.tinyflow.doubleTapEnabled"];

    check(tf_setting_shortcut_key_family() == TFShortcutKeyFamilyOption,
          "Legacy leftOption must migrate to Option family.");
    check(tf_setting_shortcut_side() == TFShortcutSideLeft,
          "Legacy leftOption must migrate to Left side.");
    check(tf_setting_shortcut_mode() == TFShortcutModeHold,
          "Legacy doubleTapEnabled=NO must migrate to Hold mode.");
    check(tf_setting_dictation_key() == TF_DICTATION_KEY_LEFT_OPTION,
          "Legacy leftOption must remain Left Option.");
    check(tf_setting_double_tap_enabled() == NO,
          "Legacy double-tap OFF must remain OFF.");

    [d setObject:@[@{}] forKey:@"tf.vocab.entries"];
    [d setBool:YES forKey:@"tf.vocab.learningEnabled"];
    tf_settings_migrate_preferences();
    check([d objectForKey:@"tf.vocab.entries"] == nil &&
          [d objectForKey:@"tf.vocab.learningEnabled"] == nil,
          "Migration must remove legacy vocabulary keys.");
    check([[d stringForKey:@"com.tinyflow.shortcut.keyFamily"] isEqualToString:@"option"] &&
          [[d stringForKey:@"com.tinyflow.shortcut.side"] isEqualToString:@"left"] &&
          [[d stringForKey:@"com.tinyflow.shortcut.mode"] isEqualToString:@"hold"],
          "Migration must persist new shortcut keys derived from legacy prefs.");
    check([d stringForKey:@"com.tinyflow.dictationKey"] != nil,
          "Migration must keep legacy shortcut key readable for old consumers.");

    reset_env();
    d = [TestDefaults standardUserDefaults];
    [d setObject:@"fn" forKey:@"com.tinyflow.dictationKey"];
    check(tf_setting_shortcut_key_family() == TFShortcutKeyFamilyFn &&
          tf_setting_shortcut_side() == TFShortcutSideEither &&
          tf_setting_dictation_key() == TF_DICTATION_KEY_FN,
          "Legacy fn must map to Fn family and Either side.");
    [d setObject:@"rightCommand" forKey:@"com.tinyflow.dictationKey"];
    check(tf_setting_shortcut_key_family() == TFShortcutKeyFamilyCommand &&
          tf_setting_shortcut_side() == TFShortcutSideRight &&
          tf_setting_dictation_key() == TF_DICTATION_KEY_RIGHT_COMMAND,
          "Legacy rightCommand must map to Command family and Right side.");
    [d setObject:@"off" forKey:@"com.tinyflow.dictationKey"];
    check(tf_setting_shortcut_key_family() == TFShortcutKeyFamilyOff &&
          tf_setting_dictation_key() == TF_DICTATION_KEY_OFF,
          "Legacy off must map to Off family.");

    reset_env();
    d = [TestDefaults standardUserDefaults];
    [d setObject:@"rightOption" forKey:@"com.tinyflow.dictationKey"];
    [d setBool:NO forKey:@"com.tinyflow.doubleTapEnabled"];
    [d setObject:@"command" forKey:@"com.tinyflow.shortcut.keyFamily"];
    [d setObject:@"left" forKey:@"com.tinyflow.shortcut.side"];
    [d setObject:@"doubleTap" forKey:@"com.tinyflow.shortcut.mode"];
    check(tf_setting_shortcut_key_family() == TFShortcutKeyFamilyCommand &&
          tf_setting_shortcut_side() == TFShortcutSideLeft &&
          tf_setting_shortcut_mode() == TFShortcutModeDoubleTap,
          "New shortcut keys must take precedence over legacy keys.");
    check(tf_setting_dictation_key() == TF_DICTATION_KEY_RIGHT_COMMAND &&
          tf_setting_double_tap_enabled() == YES,
          "Legacy accessors must derive from new shortcut keys.");

    reset_env();
    d = [TestDefaults standardUserDefaults];
    tf_set_pref_shortcut_key_family(TFShortcutKeyFamilyCommand);
    check([[d stringForKey:@"com.tinyflow.dictationKey"] isEqualToString:@"rightCommand"] &&
          tf_setting_dictation_key() == TF_DICTATION_KEY_RIGHT_COMMAND,
          "Setting key family must keep legacy dictationKey coherent.");
    check(gInputPrefsChangedCalls == 1, "Shortcut family setter must notify input preferences.");

    tf_set_pref_shortcut_side(TFShortcutSideLeft);
    tf_set_pref_shortcut_key_family(TFShortcutKeyFamilyOption);
    check([[d stringForKey:@"com.tinyflow.dictationKey"] isEqualToString:@"leftOption"] &&
          tf_setting_dictation_key() == TF_DICTATION_KEY_LEFT_OPTION,
          "Option + Left must map to legacy leftOption.");

    tf_set_pref_shortcut_mode(TFShortcutModeHold);
    check([d boolForKey:@"com.tinyflow.doubleTapEnabled"] == NO &&
          tf_setting_double_tap_enabled() == NO,
          "Hold mode must clear legacy double-tap.");
    tf_set_pref_shortcut_mode(TFShortcutModeDoubleTap);
    check([d boolForKey:@"com.tinyflow.doubleTapEnabled"] == YES &&
          tf_setting_double_tap_enabled() == YES,
          "Double-tap mode must set legacy double-tap.");

    tf_set_pref_double_tap(NO);
    check(tf_setting_shortcut_mode() == TFShortcutModeHold,
          "Legacy double-tap OFF must update new mode to Hold.");
    tf_set_pref_double_tap(YES);
    check(tf_setting_shortcut_mode() == TFShortcutModeHoldOrDoubleTap,
          "Legacy double-tap ON from Hold must update new mode to Hold or double-tap.");

    tf_set_pref_dictation_key(TF_DICTATION_KEY_FN);
    check(tf_setting_shortcut_key_family() == TFShortcutKeyFamilyFn &&
          tf_setting_shortcut_side() == TFShortcutSideEither &&
          tf_setting_shortcut_mode() == TFShortcutModeHoldOrDoubleTap,
          "Legacy dictation key setter must update new family/side and preserve mode.");

    tf_set_pref_dictation_key(TF_DICTATION_KEY_OFF);
    check(tf_setting_shortcut_key_family() == TFShortcutKeyFamilyOff &&
          tf_setting_dictation_key() == TF_DICTATION_KEY_OFF,
          "Legacy Off must update new family to Off.");
}

static void test_shortcut_enum_conversions_and_live_notifications(void) {
    reset_env();
    TestDefaults *d = [TestDefaults standardUserDefaults];
    const TFShortcutKeyFamily families[] = {
        TFShortcutKeyFamilyOption, TFShortcutKeyFamilyFn, TFShortcutKeyFamilyCommand,
        TFShortcutKeyFamilyControl, TFShortcutKeyFamilyShift, TFShortcutKeyFamilyOff,
    };
    for (size_t i = 0; i < sizeof(families) / sizeof(families[0]); i++) {
        NSString *value = tf_shortcut_key_family_pref_value(families[i]);
        check(tf_shortcut_key_family_from_pref_value(value) == families[i],
              "Shortcut family pref value must round-trip.");
    }
    const TFShortcutSide sides[] = { TFShortcutSideLeft, TFShortcutSideRight, TFShortcutSideEither };
    for (size_t i = 0; i < sizeof(sides) / sizeof(sides[0]); i++) {
        NSString *value = tf_shortcut_side_pref_value(sides[i]);
        check(tf_shortcut_side_from_pref_value(value) == sides[i],
              "Shortcut side pref value must round-trip.");
    }
    const TFShortcutMode modes[] = {
        TFShortcutModeHold, TFShortcutModeDoubleTap, TFShortcutModeHoldOrDoubleTap,
    };
    for (size_t i = 0; i < sizeof(modes) / sizeof(modes[0]); i++) {
        NSString *value = tf_shortcut_mode_pref_value(modes[i]);
        check(tf_shortcut_mode_from_pref_value(value) == modes[i],
              "Shortcut mode pref value must round-trip.");
    }
    check(tf_shortcut_side_from_pref_value(@"garbage") == TFShortcutSideRight &&
          tf_shortcut_mode_from_pref_value(@"garbage") == TFShortcutModeHoldOrDoubleTap &&
          tf_shortcut_key_family_from_pref_value(@"garbage") == TFShortcutKeyFamilyOption,
          "Unknown shortcut pref values must fall back to defaults.");

    tf_set_pref_shortcut_key_family(TFShortcutKeyFamilyCommand);
    tf_set_pref_shortcut_side(TFShortcutSideEither);
    tf_set_pref_shortcut_mode(TFShortcutModeDoubleTap);
    check(tf_setting_shortcut_key_family() == TFShortcutKeyFamilyCommand &&
          tf_setting_shortcut_side() == TFShortcutSideEither &&
          tf_setting_shortcut_mode() == TFShortcutModeDoubleTap,
          "New shortcut family/side/mode setters must persist and read back.");
    check([[d stringForKey:@"com.tinyflow.shortcut.keyFamily"] isEqualToString:@"command"] &&
          [[d stringForKey:@"com.tinyflow.shortcut.side"] isEqualToString:@"either"] &&
          [[d stringForKey:@"com.tinyflow.shortcut.mode"] isEqualToString:@"doubleTap"],
          "New shortcut pref keys must store canonical values.");
    check(gInputPrefsChangedCalls == 3 && gPrefsDidChangeCalls == 3,
          "Each shortcut setter must notify input preferences and settings UI live.");
    check(tf_setting_double_tap_enabled() == YES &&
          tf_setting_dictation_key() == TF_DICTATION_KEY_RIGHT_COMMAND,
          "Legacy accessors must remain coherent with new shortcut prefs.");

    tf_set_pref_shortcut_mode(TFShortcutModeHold);
    check([d boolForKey:@"com.tinyflow.doubleTapEnabled"] == NO &&
          gInputPrefsChangedCalls == 4 && gPrefsDidChangeCalls == 4,
          "Hold mode must clear legacy double-tap and notify live.");
    tf_set_pref_shortcut_mode(TFShortcutModeHoldOrDoubleTap);
    check([d boolForKey:@"com.tinyflow.doubleTapEnabled"] == YES,
          "Hold or double-tap mode must set legacy double-tap ON.");

    /* Legacy rightControl/rightShift values also migrate. */
    reset_env();
    d = [TestDefaults standardUserDefaults];
    [d setObject:@"rightControl" forKey:@"com.tinyflow.dictationKey"];
    check(tf_setting_shortcut_key_family() == TFShortcutKeyFamilyControl &&
          tf_setting_shortcut_side() == TFShortcutSideRight &&
          tf_setting_shortcut_mode() == TFShortcutModeHoldOrDoubleTap,
          "Legacy rightControl must migrate to Control + Right + default mode.");
    [d setObject:@"rightShift" forKey:@"com.tinyflow.dictationKey"];
    check(tf_setting_shortcut_key_family() == TFShortcutKeyFamilyShift &&
          tf_setting_shortcut_side() == TFShortcutSideRight &&
          tf_setting_dictation_key() == TF_DICTATION_KEY_RIGHT_SHIFT,
          "Legacy rightShift must migrate to Shift + Right.");
}

static void test_audio_history_cleanup_application_prefs(void) {
    reset_env();
    TestDefaults *d = [TestDefaults standardUserDefaults];

    tf_set_pref_turn_off_mic_when_not_dictating(NO);
    tf_set_pref_prefer_builtin_mic(NO);
    tf_set_pref_other_audio_action(TFOtherAudioActionMute);
    check(tf_setting_turn_off_mic_when_not_dictating() == NO &&
          tf_setting_prefer_builtin_mic() == NO &&
          tf_setting_other_audio_action() == TFOtherAudioActionMute,
          "Audio preference setters must persist.");
    check([tf_other_audio_action_pref_value(TFOtherAudioActionLowerVolume) isEqualToString:@"lowerVolume"] &&
          tf_other_audio_action_from_pref_value(@"mute") == TFOtherAudioActionMute,
          "Other audio action conversion must round-trip.");
    check(gInputPrefsChangedCalls >= 3, "Audio setters must notify input preferences.");

    tf_set_pref_history_retention_days(30);
    tf_set_pref_history_keep_recordings(YES);
    check(gHistoryRetentionApplyCalls == 1 && gHistoryKeepApplyCalls == 1,
          "History retention and keep-recordings changes must apply immediately.");
    check(tf_setting_history_retention_days() == 30 &&
          tf_setting_history_keep_recordings() == YES,
          "History preference setters must persist.");
    const NSInteger valid[] = { 0, 1, 7, 30, 90, -1 };
    for (size_t i = 0; i < sizeof(valid) / sizeof(valid[0]); i++) {
        tf_set_pref_history_retention_days(valid[i]);
        check(tf_setting_history_retention_days() == valid[i],
              "Supported history retention values must round-trip.");
    }
    tf_set_pref_history_retention_days(5);
    check(tf_setting_history_retention_days() == 7,
          "Unsupported history retention must fall back to 7 days.");
    [d setInteger:42 forKey:@"com.tinyflow.history.retentionDays"];
    check(tf_setting_history_retention_days() == 7,
          "Stored unsupported history retention must read as 7 days.");

    tf_set_pref_cleanup_enabled(NO);
    check(tf_setting_cleanup_enabled() == NO, "Cleanup setter must persist.");

    __block NSUInteger notifications = 0;
    id observer = [[NSNotificationCenter defaultCenter]
        addObserverForName:TFShowDockIconPreferenceDidChangeNotification
                    object:nil
                     queue:nil
                usingBlock:^(NSNotification *note) {
                    (void)note;
                    notifications++;
                }];
    tf_set_pref_show_dock_icon(YES);
    check(notifications == 0, "Setting Dock icon to its current value must not post a change notification.");
    tf_set_pref_show_dock_icon(NO);
    check(tf_setting_show_dock_icon() == NO && notifications == 1,
          "Changing Show Dock icon must persist and post a change notification.");
    tf_set_pref_show_dock_icon(YES);
    check(tf_setting_show_dock_icon() == YES && notifications == 2,
          "Changing Show Dock icon back ON must post another notification.");
    [[NSNotificationCenter defaultCenter] removeObserver:observer];

    check([tf_sound_style_display_name(TFSoundStyleClassicKeys) isEqualToString:@"Classic keys"] &&
          [tf_sound_style_display_name(TFSoundStyleSoft) isEqualToString:@"Soft"],
          "Sound style display names must be user-facing.");
    check([tf_sound_summary_text(NO, TFSoundStyleClassicKeys, 0.5) isEqualToString:@"Off"] &&
          [tf_sound_summary_text(YES, TFSoundStyleClassicKeys, 0.5) isEqualToString:@"On · Classic keys · 50%"] &&
          [tf_sound_summary_text(YES, TFSoundStyleSoft, 0.75) isEqualToString:@"On · Soft · 75%"] &&
          [tf_sound_summary_text(YES, TFSoundStyleSoft, 1.0) isEqualToString:@"On · Soft · 100%"],
          "Sound summary text must reflect enabled state, style, and rounded volume.");

    tf_set_pref_sound_style(TFSoundStyleSoft);
    tf_set_pref_sound_volume(0.25);
    check(tf_setting_sound_style() == TFSoundStyleSoft &&
          tf_setting_sound_volume() == 0.25,
          "Sound style and volume setters must persist.");
    tf_set_pref_sound_volume(-2.0);
    check(tf_setting_sound_volume() == 0.0, "Sound volume must clamp to 0.");
    tf_set_pref_sound_volume(3.0);
    check(tf_setting_sound_volume() == 1.0, "Sound volume must clamp to 1.");

    tf_set_pref_update_channel(TFUpdateChannelBeta);
    check(tf_setting_update_channel() == TFUpdateChannelBeta,
          "Update channel setter must persist Beta.");
    tf_set_pref_update_channel(TFUpdateChannelStable);
    check(tf_setting_update_channel() == TFUpdateChannelStable,
          "Update channel setter must persist Stable.");

    tf_set_pref_sound_enabled(YES);
    check(tf_setting_sound_effects() == YES && tf_setting_sound_enabled() == YES &&
          [d boolForKey:@"com.tinyflow.soundEffects"],
          "Sound enabled alias must stay coherent with soundEffects.");
    tf_set_pref_sound_effects(NO);
    check(tf_setting_sound_enabled() == NO,
          "Sound enabled alias must read soundEffects.");

    tf_set_pref_language(@"zh-Hant");
    tf_set_pref_mic(@"mic-uid");
    tf_set_pref_auto_paste(NO);
    tf_set_pref_launch_at_login(YES);
    tf_mark_setup_done();
    check([tf_setting_language() isEqualToString:@"zh-Hant"] &&
          [tf_setting_microphone_uid() isEqualToString:@"mic-uid"] &&
          tf_setting_auto_paste() == NO &&
          tf_setting_launch_at_login() == YES &&
          tf_setting_setup_completed() == YES,
          "Existing preference setters must persist.");
}

int main(void) {
    @autoreleasepool {
        test_defaults();
        test_shortcut_migration_and_coherence();
        test_shortcut_enum_conversions_and_live_notifications();
        test_audio_history_cleanup_application_prefs();
        puts("Settings preference defaults, migration, cleanup, and dock policy tests passed.");
    }
    return EXIT_SUCCESS;
}
