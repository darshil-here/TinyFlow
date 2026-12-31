#ifndef TINYFLOW_SETTINGS_PAGES_H
#define TINYFLOW_SETTINGS_PAGES_H

#import "settings_ui.h"

NS_ASSUME_NONNULL_BEGIN

TFSettingPageController *tf_settings_general_page(TFSettingSearchRegistry *registry);
TFSettingPageController *tf_settings_audio_page(TFSettingSearchRegistry *registry);
TFSettingPageController *tf_settings_history_page(TFSettingSearchRegistry *registry);
TFSettingPageController *tf_settings_cleanup_page(TFSettingSearchRegistry *registry);
TFSettingPageController *tf_settings_application_page(TFSettingSearchRegistry *registry);
TFSettingPageController *tf_settings_integrations_page(TFSettingSearchRegistry *registry);

NS_ASSUME_NONNULL_END

#endif
