#ifndef TINYFLOW_SETTINGS_UI_H
#define TINYFLOW_SETTINGS_UI_H

#import <AppKit/AppKit.h>
#import <Foundation/Foundation.h>

#include "../include/tinyflow-ui.h"

NS_ASSUME_NONNULL_BEGIN

#pragma mark - Search Registry

@interface TFSettingSearchEntry : NSObject
@property (nonatomic, copy, readonly) NSString *pageId;
@property (nonatomic, copy, readonly) NSString *title;
@property (nonatomic, copy, readonly) NSString *subtitle;
@property (nonatomic, weak, readonly, nullable) NSView *rowView;
- (instancetype)initWithPageId:(NSString *)pageId
                         title:(NSString *)title
                      subtitle:(NSString *)subtitle
                       rowView:(NSView *)rowView;
@end

@interface TFSettingSearchRegistry : NSObject
- (void)removeAllEntries;
- (void)registerPageId:(NSString *)pageId
                 title:(NSString *)title
              subtitle:(NSString *)subtitle
               rowView:(NSView *)rowView;
- (NSArray<TFSettingSearchEntry *> *)entries;
- (NSArray<TFSettingSearchEntry *> *)entriesMatchingQuery:(NSString *)query;
- (NSArray<TFSettingSearchEntry *> *)entriesForPageId:(NSString *)pageId;
@end

#pragma mark - Page Controller Base

@interface TFSettingPageController : NSObject
@property (nonatomic, copy) NSString *pageId;
@property (nonatomic, copy) NSString *title;
@property (nonatomic, copy) NSString *symbolName;
@property (nonatomic, strong) TFSettingSearchRegistry *registry;
@property (nonatomic, strong) NSView *view;
- (instancetype)initWithPageId:(NSString *)pageId
                         title:(NSString *)title
                    symbolName:(NSString *)symbolName
                      registry:(TFSettingSearchRegistry *)registry;
- (void)buildView;
- (void)refreshPage;
- (void)refreshLanguageControls:(BOOL)reloadMenu;
- (void)refreshPermissions;
- (void)refreshLiveStatus;
- (void)handleAppDidBecomeActive;
- (void)handleWindowDidBecomeKey;
- (void)handleWindowWillClose;
@end

#pragma mark - Shared UI Helpers

NSImage * _Nullable tf_settings_symbol(NSString *name, CGFloat pt, NSFontWeight weight, NSString * _Nullable desc);
NSTextField *tf_settings_label(NSString *text, NSFont *font, NSColor *color);
NSTextField *tf_settings_caption(NSString *text);
NSBox *tf_settings_separator(void);
NSStackView *tf_settings_hstack(NSArray<NSView *> *views, CGFloat spacing);
NSStackView *tf_settings_vstack(NSArray<NSView *> *views, CGFloat spacing);
NSTextField *tf_settings_section_header(NSString *text);

// Grouped card container with one or more rows separated by dividers.
NSView *tf_settings_card(NSArray<NSView *> *rows);
NSView *tf_settings_card_custom(NSView *content);

// Row builders. The registered variants add the row to the search registry.
NSView *tf_settings_row(NSString *title, NSString *subtitle, NSString * _Nullable symbolName, NSView * _Nullable trailing);
NSView *tf_settings_row_custom(NSView *leading, NSView * _Nullable trailing, CGFloat minHeight);
NSView *tf_settings_switch_row(TFSettingSearchRegistry *registry,
                               NSString *pageId,
                               NSString *title,
                               NSString *subtitle,
                               NSString * _Nullable symbolName,
                               NSSwitch *toggle);
NSView *tf_settings_popup_row(TFSettingSearchRegistry *registry,
                              NSString *pageId,
                              NSString *title,
                              NSString *subtitle,
                              NSString * _Nullable symbolName,
                              NSPopUpButton *popup);
NSView *tf_settings_button_row(TFSettingSearchRegistry *registry,
                               NSString *pageId,
                               NSString *title,
                               NSString *subtitle,
                               NSString * _Nullable symbolName,
                               NSView *trailing);
void tf_settings_register_row(TFSettingSearchRegistry *registry,
                              NSString *pageId,
                              NSString *title,
                              NSString *subtitle,
                              NSView *rowView);

NSString *tf_settings_popup_value(NSPopUpButton *popup);
void tf_settings_fill_microphones(NSPopUpButton *popup, NSString *selectedUID);
NSImageView *tf_settings_dot_view(CGFloat pt);
void tf_settings_set_dot(NSImageView *view, NSString *symbol, NSColor *tint, CGFloat pt, NSString *desc);

NSString *tf_settings_running_app_path(void);
void tf_settings_reveal_app_in_finder(void);
void tf_settings_open_mic_privacy(void);
void tf_settings_open_input_monitoring_privacy(void);
void tf_settings_open_accessibility_privacy(void);
void tf_settings_flash_row(NSView *rowView);
void tf_settings_style_toggle(NSButton *button, uint32_t status);
NSString *tf_settings_status_title(uint32_t status);

@interface TFSettingFlippedView : NSView
@end

@interface TFSettingKeycapView : NSView
- (instancetype)initWithTitle:(NSString *)title;
@end

NS_ASSUME_NONNULL_END

#endif
