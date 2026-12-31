#import <AppKit/AppKit.h>
#import <Foundation/Foundation.h>

#include <stdio.h>
#include <stdlib.h>

#include "tinyflow-updates.h"

/*
 * Permission-free tests for native/updates.m:
 * - Semver parsing/comparison and tag normalization
 * - Release feed JSON parsing, channel filtering, draft/prerelease exclusion
 * - Update evaluation results (available, up to date, malformed/API error)
 * - Network error/offline messaging and request construction
 * Never performs real network requests.
 */

static void check(BOOL condition, const char *message) {
    if (!condition) {
        fprintf(stderr, "FAIL: %s\n", message);
        exit(EXIT_FAILURE);
    }
}

static NSData *json_data(NSString *json) {
    return [json dataUsingEncoding:NSUTF8StringEncoding];
}

static void test_version_helpers(void) {
    TFUpdateVersion v = tf_update_parse_version(@"v1.2.3");
    check(v.valid && v.major == 1 && v.minor == 2 && v.patch == 3 && !v.prerelease,
          "v1.2.3 must parse as 1.2.3.");
    v = tf_update_parse_version(@"0.2.0");
    check(v.valid && v.major == 0 && v.minor == 2 && v.patch == 0,
          "0.2.0 must parse.");
    v = tf_update_parse_version(@"1.2");
    check(v.valid && v.major == 1 && v.minor == 2 && v.patch == 0,
          "1.2 must default patch to 0.");
    v = tf_update_parse_version(@"2");
    check(v.valid && v.major == 2 && v.minor == 0 && v.patch == 0,
          "2 must default minor and patch to 0.");
    v = tf_update_parse_version(@"v1.2.3-beta.1");
    check(v.valid && v.major == 1 && v.minor == 2 && v.patch == 3 && v.prerelease,
          "Prerelease tags must set the prerelease flag.");
    v = tf_update_parse_version(@"1.2.3+build.7");
    check(v.valid && !v.prerelease && v.patch == 3,
          "Build metadata must be ignored.");
    check(!tf_update_parse_version(@"dev").valid &&
          !tf_update_parse_version(@"").valid &&
          !tf_update_parse_version(nil).valid &&
          !tf_update_parse_version(@"1.2.3.4").valid &&
          !tf_update_parse_version(@"1.x.0").valid &&
          !tf_update_parse_version(@"v").valid,
          "Invalid versions must be rejected.");

    check(tf_update_compare_versions(@"0.1.9", @"0.2.0") == NSOrderedAscending &&
          tf_update_compare_versions(@"0.2.0", @"v0.2.0") == NSOrderedSame &&
          tf_update_compare_versions(@"0.10.0", @"0.9.9") == NSOrderedDescending &&
          tf_update_compare_versions(@"1.2.3", @"1.2.4") == NSOrderedAscending &&
          tf_update_compare_versions(@"1.0.0-beta.1", @"1.0.0") == NSOrderedAscending &&
          tf_update_compare_versions(@"1.0.0", @"1.0.0-beta.1") == NSOrderedDescending &&
          tf_update_compare_versions(@"1.0.0-beta.1", @"1.0.0-beta.2") == NSOrderedSame,
          "Version comparison must be numeric, semver-aware, and stable for invalid input.");

    check([tf_update_normalize_tag(@"v0.3.0") isEqualToString:@"0.3.0"] &&
          [tf_update_normalize_tag(@"V1.2.3") isEqualToString:@"1.2.3"] &&
          [tf_update_normalize_tag(@"0.3.0") isEqualToString:@"0.3.0"] &&
          tf_update_normalize_tag(@"") == nil &&
          tf_update_normalize_tag(nil) == nil,
          "Tag normalization must strip a leading v/V.");
}

static void test_release_parsing_and_selection(void) {
    NSString *json =
        @"["
        @"{"
        @"  \"tag_name\": \"v9.9.9\","
        @"  \"name\": \"Draft\","
        @"  \"html_url\": \"https://example.test/draft\","
        @"  \"prerelease\": false,"
        @"  \"draft\": true"
        @"},"
        @"{"
        @"  \"tag_name\": \"v0.2.0\","
        @"  \"html_url\": \"https://example.test/020\","
        @"  \"prerelease\": false,"
        @"  \"draft\": false"
        @"},"
        @"{"
        @"  \"tag_name\": \"v0.3.0\","
        @"  \"html_url\": \"https://example.test/030\","
        @"  \"prerelease\": false,"
        @"  \"draft\": false"
        @"},"
        @"{"
        @"  \"tag_name\": \"v0.10.0\","
        @"  \"html_url\": \"https://example.test/0100\","
        @"  \"prerelease\": false,"
        @"  \"draft\": false"
        @"},"
        @"{"
        @"  \"tag_name\": \"v0.4.0-beta.1\","
        @"  \"html_url\": \"https://example.test/040beta\","
        @"  \"prerelease\": false,"
        @"  \"draft\": false"
        @"},"
        @"{"
        @"  \"tag_name\": \"v0.11.0-beta.1\","
        @"  \"html_url\": \"https://example.test/0110beta\","
        @"  \"prerelease\": true,"
        @"  \"draft\": false"
        @"},"
        @"{"
        @"  \"tag_name\": \"v0.12.0\","
        @"  \"html_url\": \"https://example.test/0120\","
        @"  \"prerelease\": true,"
        @"  \"draft\": false"
        @"}"
        @"]";
    NSError *error = nil;
    NSArray<TFUpdateRelease *> *releases = tf_update_releases_from_json(json_data(json), &error);
    check(releases != nil && error == nil && releases.count == 7,
          "Valid GitHub release JSON must parse into releases.");
    check([releases.firstObject.tagName isEqualToString:@"v9.9.9"] &&
          releases.firstObject.draft &&
          [releases[1].version isEqualToString:@"0.2.0"],
          "Parsed releases must preserve tag/version/draft fields.");

    TFUpdateRelease *stable = tf_update_select_release(releases, TFUpdateChannelStable);
    TFUpdateRelease *beta = tf_update_select_release(releases, TFUpdateChannelBeta);
    check(stable != nil && [stable.version isEqualToString:@"0.10.0"],
          "Stable selection must skip drafts and prereleases and pick the highest semver.");
    check(beta != nil && [beta.version isEqualToString:@"0.12.0"],
          "Beta selection must include prereleases and pick the highest semver.");

    NSArray<TFUpdateRelease *> *prereleaseOnly =
        tf_update_releases_from_json(json_data(@"[{\"tag_name\":\"v0.2.0-beta.1\",\"prerelease\":true}]"), nil);
    check(tf_update_select_release(prereleaseOnly, TFUpdateChannelStable) == nil &&
          [tf_update_select_release(prereleaseOnly, TFUpdateChannelBeta).version isEqualToString:@"0.2.0-beta.1"],
          "Prerelease-only feeds must have no Stable candidate but a Beta candidate.");

    NSArray<TFUpdateRelease *> *empty = tf_update_releases_from_json(json_data(@"[]"), nil);
    check(empty != nil && empty.count == 0 &&
          tf_update_select_release(empty, TFUpdateChannelStable) == nil,
          "Empty release feeds must parse with no selection.");

    check(tf_update_releases_from_json(json_data(@"{}"), nil) == nil &&
          tf_update_releases_from_json(json_data(@"not-json"), nil) == nil &&
          tf_update_releases_from_json(nil, nil) == nil,
          "Non-array, malformed, and empty feeds must fail parsing.");
}

static void test_evaluation(void) {
    NSString *json =
        @"["
        @"{"
        @"  \"tag_name\": \"v0.2.0\","
        @"  \"html_url\": \"https://example.test/020\","
        @"  \"prerelease\": false,"
        @"  \"draft\": false"
        @"},"
        @"{"
        @"  \"tag_name\": \"v0.3.0\","
        @"  \"html_url\": \"https://example.test/030\","
        @"  \"prerelease\": false,"
        @"  \"draft\": false"
        @"}"
        @"]";
    NSData *data = json_data(json);

    TFUpdateCheckResult *available = tf_update_evaluate(data, @"0.2.0", TFUpdateChannelStable, nil);
    check(available.status == TFUpdateCheckStatusUpdateAvailable &&
          [available.latestVersion isEqualToString:@"0.3.0"] &&
          [available.message containsString:@"Update available"] &&
          [available.message containsString:@"v0.3.0"] &&
          [available.releaseURL.absoluteString isEqualToString:@"https://example.test/030"],
          "Older current version must report an update with its release URL.");

    TFUpdateCheckResult *current = tf_update_evaluate(data, @"0.3.0", TFUpdateChannelStable, nil);
    check(current.status == TFUpdateCheckStatusUpToDate &&
          [current.message containsString:@"Up to date"] &&
          current.releaseURL == nil,
          "Matching current version must report up to date.");

    TFUpdateCheckResult *newer = tf_update_evaluate(data, @"1.0.0", TFUpdateChannelStable, nil);
    check(newer.status == TFUpdateCheckStatusUpToDate,
          "Newer current version must report up to date.");

    TFUpdateCheckResult *noEligible = tf_update_evaluate(json_data(@"[{\"tag_name\":\"v0.3.0-beta.1\",\"prerelease\":true}]"),
                                                         @"0.2.0",
                                                         TFUpdateChannelStable,
                                                         nil);
    check(noEligible.status == TFUpdateCheckStatusUpToDate,
          "Stable channel with only prereleases must report up to date.");

    TFUpdateCheckResult *betaAvailable = tf_update_evaluate(json_data(@"[{\"tag_name\":\"v0.3.0-beta.1\",\"prerelease\":true}]"),
                                                            @"0.2.0",
                                                            TFUpdateChannelBeta,
                                                            nil);
    check(betaAvailable.status == TFUpdateCheckStatusUpdateAvailable &&
          [betaAvailable.latestVersion isEqualToString:@"0.3.0-beta.1"],
          "Beta channel must consider prerelease releases.");

    TFUpdateCheckResult *fallbackURL = tf_update_evaluate(json_data(@"[{\"tag_name\":\"v0.4.0\",\"prerelease\":false}]"),
                                                          @"0.2.0",
                                                          TFUpdateChannelStable,
                                                          nil);
    check(fallbackURL.status == TFUpdateCheckStatusUpdateAvailable &&
          [fallbackURL.releaseURL.absoluteString isEqualToString:@"https://github.com/darshil-here/TinyFlow/releases/tag/v0.4.0"],
          "Missing html_url must fall back to the GitHub tag page.");

    TFUpdateCheckResult *empty = tf_update_evaluate(json_data(@"[]"), @"0.2.0", TFUpdateChannelStable, nil);
    check(empty.status == TFUpdateCheckStatusUpToDate,
          "Empty feed must report up to date.");

    TFUpdateCheckResult *malformed = tf_update_evaluate(json_data(@"not-json"), @"0.2.0", TFUpdateChannelStable, nil);
    check(malformed.status == TFUpdateCheckStatusError &&
          [malformed.message containsString:@"Couldn't check for updates"] &&
          malformed.errorDetail.length > 0,
          "Malformed JSON must report an inline error.");

    TFUpdateCheckResult *notArray = tf_update_evaluate(json_data(@"{}"), @"0.2.0", TFUpdateChannelStable, nil);
    check(notArray.status == TFUpdateCheckStatusError,
          "Non-array JSON must report an inline error.");

    NSError *jsonError = [NSError errorWithDomain:@"Test" code:1
                                         userInfo:@{NSLocalizedDescriptionKey: @"JSON exploded"}];
    TFUpdateCheckResult *passedError = tf_update_evaluate(data, @"0.2.0", TFUpdateChannelStable, jsonError);
    check(passedError.status == TFUpdateCheckStatusError &&
          [passedError.errorDetail isEqualToString:@"JSON exploded"],
          "Supplied JSON errors must be surfaced in the result.");

    NSError *offline = [NSError errorWithDomain:NSURLErrorDomain
                                           code:NSURLErrorNotConnectedToInternet
                                       userInfo:@{NSLocalizedDescriptionKey: @"The Internet connection appears to be offline."}];
    TFUpdateCheckResult *offlineResult = tf_update_network_error_result(@"0.2.0", offline);
    check(offlineResult.status == TFUpdateCheckStatusError &&
          [offlineResult.message containsString:@"offline"] &&
          [offlineResult.errorDetail containsString:@"offline"],
          "Offline network errors must show an offline message.");

    NSError *timeout = [NSError errorWithDomain:NSURLErrorDomain
                                           code:NSURLErrorTimedOut
                                       userInfo:@{NSLocalizedDescriptionKey: @"The request timed out."}];
    TFUpdateCheckResult *timeoutResult = tf_update_network_error_result(@"0.2.0", timeout);
    check(timeoutResult.status == TFUpdateCheckStatusError &&
          [timeoutResult.message containsString:@"Couldn't check for updates"] &&
          [timeoutResult.errorDetail isEqualToString:@"The request timed out."],
          "Network errors must show a clear inline message with detail.");
}

static void test_request_helpers(void) {
    NSURL *url = tf_update_releases_url();
    check([url.absoluteString isEqualToString:@"https://api.github.com/repos/darshil-here/TinyFlow/releases?per_page=20"],
          "Release API URL must target TinyFlow GitHub releases with per_page=20.");
    NSURLRequest *request = tf_update_releases_request();
    check([request.URL.absoluteString isEqualToString:url.absoluteString] &&
          [request.HTTPMethod isEqualToString:@"GET"] &&
          [[request valueForHTTPHeaderField:@"Accept"] isEqualToString:@"application/vnd.github+json"] &&
          [request valueForHTTPHeaderField:@"User-Agent"].length > 0 &&
          request.cachePolicy == NSURLRequestReloadIgnoringLocalCacheData,
          "Release request must be a non-cached GET with GitHub API headers.");
    check(tf_update_current_version().length > 0,
          "Current version helper must always return a non-empty version.");
    check([tf_update_channel_display_name(TFUpdateChannelStable) isEqualToString:@"Stable"] &&
          [tf_update_channel_display_name(TFUpdateChannelBeta) isEqualToString:@"Beta"],
          "Update channel display names must be Stable/Beta.");
}

int main(void) {
    @autoreleasepool {
        test_version_helpers();
        test_release_parsing_and_selection();
        test_evaluation();
        test_request_helpers();
        puts("Update version, release selection, evaluation, and request tests passed.");
    }
    return EXIT_SUCCESS;
}
