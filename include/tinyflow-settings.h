#ifndef TINYFLOW_SETTINGS_H
#define TINYFLOW_SETTINGS_H

#import <AppKit/AppKit.h>
#import <Foundation/Foundation.h>

#include "tinyflow.h"

NS_ASSUME_NONNULL_BEGIN

#pragma mark - Preference Enums

typedef NS_ENUM(NSInteger, TFShortcutKeyFamily) {
    TFShortcutKeyFamilyOption = 0,
    TFShortcutKeyFamilyFn,
    TFShortcutKeyFamilyCommand,
    TFShortcutKeyFamilyControl,
    TFShortcutKeyFamilyShift,
    TFShortcutKeyFamilyOff,
};

typedef NS_ENUM(NSInteger, TFShortcutSide) {
    TFShortcutSideLeft = 0,
    TFShortcutSideRight,
    TFShortcutSideEither,
};

typedef NS_ENUM(NSInteger, TFShortcutMode) {
    TFShortcutModeHold = 0,
    TFShortcutModeDoubleTap,
    TFShortcutModeHoldOrDoubleTap,
};

typedef NS_ENUM(NSInteger, TFOtherAudioAction) {
    TFOtherAudioActionDoNothing = 0,
    TFOtherAudioActionMute,
    TFOtherAudioActionLowerVolume,
};

typedef NS_ENUM(NSInteger, TFSoundStyle) {
    TFSoundStyleClassicKeys = 0,
    TFSoundStyleSoft,
};

typedef NS_ENUM(NSInteger, TFUpdateChannel) {
    TFUpdateChannelStable = 0,
    TFUpdateChannelBeta,
};

extern NSNotificationName const TFShowDockIconPreferenceDidChangeNotification;

#pragma mark - Existing Preferences

NSString *tf_setting_language(void);
NSString *tf_setting_microphone_uid(void);
uint32_t tf_setting_dictation_key(void);
BOOL tf_setting_double_tap_enabled(void);
TinyFlowToggleShortcut tf_setting_toggle_shortcut(void);
BOOL tf_setting_auto_paste(void);
BOOL tf_setting_launch_at_login(void);
BOOL tf_setting_sound_effects(void);
BOOL tf_setting_setup_completed(void);

void tf_set_pref_language(NSString *code);
void tf_set_pref_mic(NSString *uid);
void tf_set_pref_microphone_uid(NSString *uid);
void tf_set_pref_dictation_key(uint32_t key);
void tf_set_pref_double_tap(BOOL enabled);
void tf_set_pref_toggle_shortcut(TinyFlowToggleShortcut shortcut);
void tf_set_pref_auto_paste(BOOL enabled);
void tf_set_pref_launch_at_login(BOOL enabled);
void tf_set_pref_sound_effects(BOOL enabled);
void tf_mark_setup_done(void);

#pragma mark - Dictation Shortcut Preferences

TFShortcutKeyFamily tf_setting_shortcut_key_family(void);
void tf_set_pref_shortcut_key_family(TFShortcutKeyFamily family);
TFShortcutSide tf_setting_shortcut_side(void);
void tf_set_pref_shortcut_side(TFShortcutSide side);
TFShortcutMode tf_setting_shortcut_mode(void);
void tf_set_pref_shortcut_mode(TFShortcutMode mode);

NSString *tf_shortcut_key_family_pref_value(TFShortcutKeyFamily family);
TFShortcutKeyFamily tf_shortcut_key_family_from_pref_value(NSString * _Nullable value);
NSString *tf_shortcut_side_pref_value(TFShortcutSide side);
TFShortcutSide tf_shortcut_side_from_pref_value(NSString * _Nullable value);
NSString *tf_shortcut_mode_pref_value(TFShortcutMode mode);
TFShortcutMode tf_shortcut_mode_from_pref_value(NSString * _Nullable value);

#pragma mark - Audio Preferences

BOOL tf_setting_turn_off_mic_when_not_dictating(void);
void tf_set_pref_turn_off_mic_when_not_dictating(BOOL enabled);
BOOL tf_setting_prefer_builtin_mic(void);
void tf_set_pref_prefer_builtin_mic(BOOL enabled);
TFOtherAudioAction tf_setting_other_audio_action(void);
void tf_set_pref_other_audio_action(TFOtherAudioAction action);
NSString *tf_other_audio_action_pref_value(TFOtherAudioAction action);
TFOtherAudioAction tf_other_audio_action_from_pref_value(NSString * _Nullable value);

#pragma mark - History Preferences

NSInteger tf_setting_history_retention_days(void);
void tf_set_pref_history_retention_days(NSInteger days);
BOOL tf_setting_history_keep_recordings(void);
void tf_set_pref_history_keep_recordings(BOOL enabled);

#pragma mark - Cleanup Preferences

BOOL tf_setting_cleanup_enabled(void);
void tf_set_pref_cleanup_enabled(BOOL enabled);

#pragma mark - Application Preferences

BOOL tf_setting_show_dock_icon(void);
void tf_set_pref_show_dock_icon(BOOL show);
TFSoundStyle tf_setting_sound_style(void);
void tf_set_pref_sound_style(TFSoundStyle style);
double tf_setting_sound_volume(void);
void tf_set_pref_sound_volume(double volume);
TFUpdateChannel tf_setting_update_channel(void);
void tf_set_pref_update_channel(TFUpdateChannel channel);
NSString *tf_sound_style_pref_value(TFSoundStyle style);
TFSoundStyle tf_sound_style_from_pref_value(NSString * _Nullable value);
NSString *tf_update_channel_pref_value(TFUpdateChannel channel);
TFUpdateChannel tf_update_channel_from_pref_value(NSString * _Nullable value);
NSString *tf_sound_style_display_name(TFSoundStyle style);
NSString *tf_sound_summary_text(BOOL enabled, TFSoundStyle style, double volume);

BOOL tf_setting_sound_enabled(void);
void tf_set_pref_sound_enabled(BOOL enabled);

// Interface language is fixed to English; these accessors are read-only.
NSString *tf_setting_interface_language(void);
NSString *tf_setting_interface_language_display_name(void);

#pragma mark - Migration, Dock Policy, and UI Hooks

// Removes legacy vocabulary data and migrates old shortcut preferences into the
// new shortcut family/side/mode keys. Safe to call repeatedly.
void tf_settings_migrate_preferences(void);

// Pure mapping between the Show Dock icon preference and the app activation policy.
NSApplicationActivationPolicy tf_activation_policy_for_dock_icon(BOOL showDockIcon);

// Applies the current Show Dock icon preference to NSApp (implemented in macos.m).
void tf_apply_dock_icon_preference(void);

// Posted by preference setters so open windows refresh (implemented in interface.m).
void tf_settings_preferences_did_change(void);

NS_ASSUME_NONNULL_END

#endif
