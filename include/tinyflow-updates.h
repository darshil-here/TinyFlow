#ifndef TINYFLOW_UPDATES_H
#define TINYFLOW_UPDATES_H

#import <Foundation/Foundation.h>

#include "tinyflow-settings.h"

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, TFUpdateCheckStatus) {
    TFUpdateCheckStatusIdle = 0,
    TFUpdateCheckStatusChecking,
    TFUpdateCheckStatusUpToDate,
    TFUpdateCheckStatusUpdateAvailable,
    TFUpdateCheckStatusError,
};

typedef struct {
    NSInteger major;
    NSInteger minor;
    NSInteger patch;
    BOOL prerelease;
    BOOL valid;
} TFUpdateVersion;

@interface TFUpdateRelease : NSObject
@property (nonatomic, copy) NSString *tagName;
@property (nonatomic, copy) NSString *version;
@property (nonatomic, copy, nullable) NSString *name;
@property (nonatomic, copy, nullable) NSString *htmlURLString;
@property (nonatomic, assign) BOOL prerelease;
@property (nonatomic, assign) BOOL draft;
@end

@interface TFUpdateCheckResult : NSObject
@property (nonatomic, assign) TFUpdateCheckStatus status;
@property (nonatomic, copy) NSString *currentVersion;
@property (nonatomic, copy, nullable) NSString *latestVersion;
@property (nonatomic, copy, nullable) NSURL *releaseURL;
@property (nonatomic, copy) NSString *message;
@property (nonatomic, copy, nullable) NSString *errorDetail;
@end

// Pure version and release-feed helpers. No network access.
TFUpdateVersion tf_update_parse_version(NSString * _Nullable string);
NSComparisonResult tf_update_compare_versions(NSString * _Nullable lhs, NSString * _Nullable rhs);
NSString * _Nullable tf_update_normalize_tag(NSString * _Nullable tag);
NSArray<TFUpdateRelease *> * _Nullable tf_update_releases_from_json(NSData * _Nullable data, NSError * _Nullable * _Nullable error);
TFUpdateRelease * _Nullable tf_update_select_release(NSArray<TFUpdateRelease *> *releases, TFUpdateChannel channel);
TFUpdateCheckResult *tf_update_evaluate(NSData * _Nullable jsonData,
                                        NSString *currentVersion,
                                        TFUpdateChannel channel,
                                        NSError * _Nullable jsonError);
TFUpdateCheckResult *tf_update_error_result(NSString *currentVersion, NSString *message, NSString * _Nullable detail);
TFUpdateCheckResult *tf_update_network_error_result(NSString *currentVersion, NSError * _Nullable error);
NSString *tf_update_channel_display_name(TFUpdateChannel channel);
NSURL *tf_update_releases_url(void);
NSURLRequest *tf_update_releases_request(void);
NSString *tf_update_current_version(void);

// Manual update check. Performs one ephemeral NSURLSession request and invokes
// the completion on the main thread. Never called automatically.
typedef void (^TFUpdateCheckCompletion)(TFUpdateCheckResult *result);
void tf_update_check_async(NSString *currentVersion,
                           TFUpdateChannel channel,
                           TFUpdateCheckCompletion completion);

NS_ASSUME_NONNULL_END

#endif
