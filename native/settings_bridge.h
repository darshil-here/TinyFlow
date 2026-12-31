#ifndef TINYFLOW_SETTINGS_BRIDGE_H
#define TINYFLOW_SETTINGS_BRIDGE_H

#import <AppKit/AppKit.h>
#import <Foundation/Foundation.h>

#include "../include/tinyflow-ui.h"

NS_ASSUME_NONNULL_BEGIN

// Shared language/model installer state (implemented in native/interface.m).
NSDictionary<NSString *, id> * _Nullable tf_bridge_language_entry(NSString *code);
NSString *tf_bridge_language_display_name(NSString *code);
void tf_bridge_fill_languages(NSPopUpButton *popup, NSString *selected, BOOL showInstalledQualifier);
NSString * _Nullable tf_bridge_language_candidate(void);
BOOL tf_bridge_language_downloading(void);
double tf_bridge_language_progress(void);
NSError * _Nullable tf_bridge_language_error(void);
void tf_bridge_language_select_code(NSString *code);
void tf_bridge_language_start_install(NSString *code);

uint32_t tf_bridge_last_status(void);
NSString *tf_bridge_last_detail(void);
void tf_bridge_sync_permissions(void);

// New Settings window bridge (implemented in native/settings.m).
void tf_settings_show_window(void);
void tf_settings_refresh_all(void);
void tf_settings_refresh_language_controls(BOOL reloadMenu);
void tf_settings_refresh_permissions(void);
void tf_settings_refresh_live_status(void);
BOOL tf_settings_is_window_loaded(void);

NS_ASSUME_NONNULL_END

#endif
