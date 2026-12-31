// TinyFlow manual update check: pure semver/release helpers and one-shot GitHub request.
#if !__has_feature(objc_arc)
#error "native/updates.m must be compiled with -fobjc-arc"
#endif

#import "../include/tinyflow-updates.h"

NS_ASSUME_NONNULL_BEGIN

static NSString * const kTFUpdatesErrorDomain = @"com.tinyflow.updates";
static NSString * const kTFReleasesURLString =
    @"https://api.github.com/repos/darshil-here/TinyFlow/releases?per_page=20";
static NSString * const kTFReleasesWebURLPrefix =
    @"https://github.com/darshil-here/TinyFlow/releases/tag/";

@implementation TFUpdateRelease
@end

@implementation TFUpdateCheckResult
@end

#pragma mark - Version Helpers

TFUpdateVersion tf_update_parse_version(NSString * _Nullable string) {
    TFUpdateVersion parsed = { 0, 0, 0, NO, NO };
    if (![string isKindOfClass:NSString.class]) return parsed;
    NSString *trimmed = [string stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (trimmed.length == 0) return parsed;
    if ([trimmed hasPrefix:@"v"] || [trimmed hasPrefix:@"V"]) {
        trimmed = [trimmed substringFromIndex:1];
    }
    if (trimmed.length == 0) return parsed;

    NSRange plusRange = [trimmed rangeOfString:@"+"];
    if (plusRange.location != NSNotFound) trimmed = [trimmed substringToIndex:plusRange.location];
    BOOL prerelease = NO;
    NSRange dashRange = [trimmed rangeOfString:@"-"];
    if (dashRange.location != NSNotFound) {
        prerelease = YES;
        trimmed = [trimmed substringToIndex:dashRange.location];
    }
    if (trimmed.length == 0) return parsed;

    NSArray<NSString *> *parts = [trimmed componentsSeparatedByString:@"."];
    if (parts.count == 0 || parts.count > 3) return parsed;
    NSInteger numbers[3] = { 0, 0, 0 };
    for (NSUInteger i = 0; i < parts.count; i++) {
        NSString *part = parts[i];
        if (part.length == 0) return parsed;
        for (NSUInteger j = 0; j < part.length; j++) {
            unichar c = [part characterAtIndex:j];
            if (c < '0' || c > '9') return parsed;
        }
        NSInteger value = [part integerValue];
        if (value < 0) return parsed;
        numbers[i] = value;
    }
    parsed.major = numbers[0];
    parsed.minor = numbers[1];
    parsed.patch = numbers[2];
    parsed.prerelease = prerelease;
    parsed.valid = YES;
    return parsed;
}

NSComparisonResult tf_update_compare_versions(NSString * _Nullable lhs, NSString * _Nullable rhs) {
    TFUpdateVersion a = tf_update_parse_version(lhs);
    TFUpdateVersion b = tf_update_parse_version(rhs);
    if (!a.valid || !b.valid) return NSOrderedSame;
    if (a.major != b.major) return a.major < b.major ? NSOrderedAscending : NSOrderedDescending;
    if (a.minor != b.minor) return a.minor < b.minor ? NSOrderedAscending : NSOrderedDescending;
    if (a.patch != b.patch) return a.patch < b.patch ? NSOrderedAscending : NSOrderedDescending;
    if (a.prerelease != b.prerelease) return a.prerelease ? NSOrderedAscending : NSOrderedDescending;
    return NSOrderedSame;
}

NSString * _Nullable tf_update_normalize_tag(NSString * _Nullable tag) {
    if (![tag isKindOfClass:NSString.class]) return nil;
    NSString *trimmed = [tag stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (trimmed.length == 0) return nil;
    if ([trimmed hasPrefix:@"v"] || [trimmed hasPrefix:@"V"]) {
        trimmed = [trimmed substringFromIndex:1];
    }
    return trimmed.length > 0 ? trimmed : nil;
}

NSString *tf_update_channel_display_name(TFUpdateChannel channel) {
    return channel == TFUpdateChannelBeta ? @"Beta" : @"Stable";
}

#pragma mark - Release Feed

NSArray<TFUpdateRelease *> * _Nullable tf_update_releases_from_json(NSData * _Nullable data,
                                                                     NSError * _Nullable * _Nullable error) {
    if (data.length == 0) {
        if (error != NULL) {
            *error = [NSError errorWithDomain:kTFUpdatesErrorDomain
                                         code:1
                                     userInfo:@{ NSLocalizedDescriptionKey: @"Release feed was empty." }];
        }
        return nil;
    }
    id root = [NSJSONSerialization JSONObjectWithData:data options:0 error:error];
    if (![root isKindOfClass:NSArray.class]) {
        if (error != NULL && *error == nil) {
            *error = [NSError errorWithDomain:kTFUpdatesErrorDomain
                                         code:2
                                     userInfo:@{ NSLocalizedDescriptionKey: @"Release feed was not a JSON array." }];
        }
        return nil;
    }
    NSMutableArray<TFUpdateRelease *> *releases = [NSMutableArray array];
    for (id item in (NSArray *)root) {
        if (![item isKindOfClass:NSDictionary.class]) continue;
        NSDictionary *dict = (NSDictionary *)item;
        id tag = dict[@"tag_name"];
        if (![tag isKindOfClass:NSString.class] || [(NSString *)tag length] == 0) continue;
        TFUpdateRelease *release = [[TFUpdateRelease alloc] init];
        release.tagName = (NSString *)tag;
        release.version = tf_update_normalize_tag((NSString *)tag) ?: (NSString *)tag;
        id name = dict[@"name"];
        release.name = [name isKindOfClass:NSString.class] ? (NSString *)name : nil;
        id htmlURL = dict[@"html_url"];
        release.htmlURLString = [htmlURL isKindOfClass:NSString.class] ? (NSString *)htmlURL : nil;
        id prerelease = dict[@"prerelease"];
        release.prerelease = [prerelease isKindOfClass:NSNumber.class] ? [(NSNumber *)prerelease boolValue] : NO;
        id draft = dict[@"draft"];
        release.draft = [draft isKindOfClass:NSNumber.class] ? [(NSNumber *)draft boolValue] : NO;
        [releases addObject:release];
    }
    return [releases copy];
}

TFUpdateRelease * _Nullable tf_update_select_release(NSArray<TFUpdateRelease *> *releases,
                                                     TFUpdateChannel channel) {
    TFUpdateRelease *best = nil;
    for (TFUpdateRelease *release in releases) {
        if (release.draft) continue;
        TFUpdateVersion parsed = tf_update_parse_version(release.version);
        if (!parsed.valid) continue;
        BOOL isPrerelease = release.prerelease || parsed.prerelease;
        if (channel == TFUpdateChannelStable && isPrerelease) continue;
        if (best == nil || tf_update_compare_versions(release.version, best.version) == NSOrderedDescending) {
            best = release;
        }
    }
    return best;
}

#pragma mark - Results

TFUpdateCheckResult *tf_update_error_result(NSString *currentVersion,
                                            NSString *message,
                                            NSString * _Nullable detail) {
    TFUpdateCheckResult *result = [[TFUpdateCheckResult alloc] init];
    result.status = TFUpdateCheckStatusError;
    result.currentVersion = currentVersion ?: @"";
    result.message = message ?: @"Couldn't check for updates.";
    result.errorDetail = detail;
    return result;
}

TFUpdateCheckResult *tf_update_network_error_result(NSString *currentVersion, NSError * _Nullable error) {
    NSString *message = @"Couldn't check for updates. Check your internet connection and try again.";
    if (error != nil) {
        NSInteger code = error.code;
        if (code == NSURLErrorNotConnectedToInternet ||
            code == NSURLErrorNetworkConnectionLost ||
            code == NSURLErrorDataNotAllowed ||
            code == NSURLErrorInternationalRoamingOff) {
            message = @"You appear to be offline. Check your internet connection and try again.";
        }
    }
    return tf_update_error_result(currentVersion, message, error.localizedDescription);
}

TFUpdateCheckResult *tf_update_evaluate(NSData * _Nullable jsonData,
                                        NSString *currentVersion,
                                        TFUpdateChannel channel,
                                        NSError * _Nullable jsonError) {
    NSString *current = currentVersion ?: @"0.0.0";
    if (jsonError != nil) {
        return tf_update_error_result(current,
                                      @"Couldn't check for updates. The release feed couldn't be read.",
                                      jsonError.localizedDescription);
    }
    NSError *parseError = nil;
    NSArray<TFUpdateRelease *> *releases = tf_update_releases_from_json(jsonData, &parseError);
    if (releases == nil) {
        return tf_update_error_result(current,
                                      @"Couldn't check for updates. The release feed was invalid.",
                                      parseError.localizedDescription);
    }
    TFUpdateRelease *release = tf_update_select_release(releases, channel);
    if (release == nil) {
        TFUpdateCheckResult *result = [[TFUpdateCheckResult alloc] init];
        result.status = TFUpdateCheckStatusUpToDate;
        result.currentVersion = current;
        result.message = [NSString stringWithFormat:@"Up to date — TinyFlow %@ is the latest version.", current];
        return result;
    }
    if (tf_update_compare_versions(release.version, current) == NSOrderedDescending) {
        TFUpdateCheckResult *result = [[TFUpdateCheckResult alloc] init];
        result.status = TFUpdateCheckStatusUpdateAvailable;
        result.currentVersion = current;
        result.latestVersion = release.version;
        NSURL *url = release.htmlURLString.length > 0 ? [NSURL URLWithString:release.htmlURLString] : nil;
        if (url == nil && release.tagName.length > 0) {
            NSString *escaped = [release.tagName stringByAddingPercentEncodingWithAllowedCharacters:
                                 [NSCharacterSet URLPathAllowedCharacterSet]];
            url = [NSURL URLWithString:[kTFReleasesWebURLPrefix stringByAppendingString:escaped ?: release.tagName]];
        }
        result.releaseURL = url;
        result.message = [NSString stringWithFormat:@"Update available: v%@ (you have %@).",
                          release.version, current];
        return result;
    }
    TFUpdateCheckResult *result = [[TFUpdateCheckResult alloc] init];
    result.status = TFUpdateCheckStatusUpToDate;
    result.currentVersion = current;
    result.latestVersion = release.version;
    result.message = [NSString stringWithFormat:@"Up to date — TinyFlow %@ is the latest version.", current];
    return result;
}

#pragma mark - Network Request

NSURL *tf_update_releases_url(void) {
    return [NSURL URLWithString:kTFReleasesURLString];
}

NSURLRequest *tf_update_releases_request(void) {
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:tf_update_releases_url()
                                                           cachePolicy:NSURLRequestReloadIgnoringLocalCacheData
                                                       timeoutInterval:15.0];
    request.HTTPMethod = @"GET";
    [request setValue:@"application/vnd.github+json" forHTTPHeaderField:@"Accept"];
    [request setValue:@"TinyFlow" forHTTPHeaderField:@"User-Agent"];
    [request setValue:@"2022-11-28" forHTTPHeaderField:@"X-GitHub-Api-Version"];
    return [request copy];
}

NSString *tf_update_current_version(void) {
    NSString *version = [[NSBundle mainBundle] objectForInfoDictionaryKey:@"CFBundleShortVersionString"];
    if (![version isKindOfClass:NSString.class] || version.length == 0) return @"0.0.0";
    return (NSString *)version;
}

void tf_update_check_async(NSString *currentVersion,
                           TFUpdateChannel channel,
                           TFUpdateCheckCompletion completion) {
    if (completion == nil) return;
    NSURLSessionConfiguration *configuration = [NSURLSessionConfiguration ephemeralSessionConfiguration];
    configuration.timeoutIntervalForRequest = 15.0;
    configuration.timeoutIntervalForResource = 20.0;
    configuration.requestCachePolicy = NSURLRequestReloadIgnoringLocalCacheData;
    configuration.URLCache = nil;
    NSURLSession *session = [NSURLSession sessionWithConfiguration:configuration];
    NSURLRequest *request = tf_update_releases_request();
    NSURLSessionDataTask *task = [session dataTaskWithRequest:request
                                            completionHandler:^(NSData * _Nullable data,
                                                                NSURLResponse * _Nullable response,
                                                                NSError * _Nullable error) {
        TFUpdateCheckResult *result = nil;
        if (error != nil) {
            result = tf_update_network_error_result(currentVersion, error);
        } else if (![response isKindOfClass:NSHTTPURLResponse.class]) {
            result = tf_update_error_result(currentVersion,
                                            @"Couldn't check for updates. The server response was invalid.",
                                            nil);
        } else {
            NSInteger statusCode = ((NSHTTPURLResponse *)response).statusCode;
            if (statusCode < 200 || statusCode >= 300) {
                result = tf_update_error_result(currentVersion,
                                                [NSString stringWithFormat:@"Couldn't check for updates. GitHub returned HTTP %ld.",
                                                 (long)statusCode],
                                                nil);
            } else {
                result = tf_update_evaluate(data, currentVersion, channel, nil);
            }
        }
        dispatch_async(dispatch_get_main_queue(), ^{ completion(result); });
    }];
    [task resume];
    [session finishTasksAndInvalidate];
}

NS_ASSUME_NONNULL_END
