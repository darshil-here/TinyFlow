// TinyFlow transcript cleanup pipeline.
#if !__has_feature(objc_arc)
#error "native/cleanup.m must be compiled with -fobjc-arc"
#endif

#import "tinyflow-cleanup.h"
#include "tinyflow-settings.h"

#include <limits.h>

NS_ASSUME_NONNULL_BEGIN

#pragma mark - Character Sets and Word Lists

static NSCharacterSet *tf_cleanup_sentence_punctuation(void) {
    static NSCharacterSet *set = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        set = [NSCharacterSet characterSetWithCharactersInString:@".!?"];
    });
    return set;
}

static NSSet<NSString *> *tf_cleanup_en_fillers(void) {
    static NSSet<NSString *> *set = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        set = [NSSet setWithArray:@[
            @"um", @"umm", @"ummm", @"uhm", @"uh", @"uhh", @"uhhh",
            @"erm", @"er", @"ah", @"ahh", @"ahhh", @"hmm", @"hmmm", @"hm",
        ]];
    });
    return set;
}

static NSSet<NSString *> *tf_cleanup_ru_fillers(void) {
    static NSSet<NSString *> *set = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        set = [NSSet setWithArray:@[
            @"эм", @"эмм", @"эммм", @"ээ", @"эээ", @"э-э", @"эм-м",
            @"гм", @"хм",
        ]];
    });
    return set;
}

static NSSet<NSString *> *tf_cleanup_uk_fillers(void) {
    static NSSet<NSString *> *set = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        set = [NSSet setWithArray:@[
            @"ем", @"емм", @"еммм", @"ее", @"еее", @"е-е", @"ем-м",
            @"гм", @"хм",
        ]];
    });
    return set;
}

static NSSet<NSString *> *tf_cleanup_fillers_for_language(NSString * _Nullable language) {
    NSString *lang = language.lowercaseString ?: @"";
    if ([lang hasPrefix:@"ru"]) return tf_cleanup_ru_fillers();
    if ([lang hasPrefix:@"uk"]) return tf_cleanup_uk_fillers();
    return tf_cleanup_en_fillers();
}

static NSSet<NSString *> *tf_cleanup_stopwords(void) {
    static NSSet<NSString *> *set = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        set = [NSSet setWithArray:@[
            @"the", @"a", @"an", @"and", @"or", @"but", @"at", @"to", @"for", @"of",
            @"in", @"on", @"with", @"from", @"by", @"is", @"are", @"was", @"were",
            @"be", @"been", @"am", @"this", @"that", @"these", @"those", @"it", @"its",
            @"as", @"if", @"then", @"than", @"so", @"not", @"no", @"yes", @"my", @"your",
            @"our", @"their", @"his", @"her", @"me", @"you", @"we", @"they", @"he",
            @"she", @"i", @"will", @"would", @"can", @"could", @"should", @"do", @"does",
            @"did", @"have", @"has", @"had", @"look", @"see", @"go", @"come", @"meet",
            @"find", @"visit", @"click", @"open", @"check", @"reach", @"write", @"stay",
            @"talk", @"speak", @"send", @"message", @"text", @"call", @"let", @"make",
            @"take", @"get", @"give", @"tell", @"ask", @"say", @"says", @"said", @"just",
            @"very", @"really", @"here", @"there", @"when", @"where", @"what", @"who",
            @"how", @"why", @"which", @"while", @"about", @"into", @"like", @"through",
            @"after", @"over", @"between", @"out", @"against", @"during", @"without",
            @"before", @"under", @"around", @"among", @"up", @"down", @"off", @"back",
            @"also", @"too", @"only", @"some", @"any", @"all", @"each", @"every", @"more",
            @"most", @"other", @"such", @"own", @"same", @"now", @"new", @"old", @"good",
            @"great", @"ok", @"okay", @"well", @"dot", @"slash", @"colon", @"per",
            @"cent", @"percent",
        ]];
    });
    return set;
}

static NSSet<NSString *> *tf_cleanup_tlds(void) {
    static NSSet<NSString *> *set = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        set = [NSSet setWithArray:@[
            @"com", @"org", @"net", @"edu", @"gov", @"mil", @"int", @"io", @"co", @"ai",
            @"app", @"dev", @"me", @"tv", @"cc", @"ws", @"ly", @"to", @"gg", @"sh", @"ac",
            @"info", @"biz", @"name", @"pro", @"plus", @"xyz", @"online", @"site", @"tech",
            @"store", @"shop", @"blog", @"cloud", @"email", @"design", @"media", @"news",
            @"world", @"live", @"life", @"art", @"inc", @"llc", @"ltd", @"group",
            @"solutions", @"systems", @"agency", @"studio", @"software", @"digital",
            @"network", @"social", @"today", @"tips", @"run", @"page", @"link", @"click",
            @"help", @"support", @"works", @"space", @"website", @"zone", @"team", @"tools",
            @"center", @"academy", @"company", @"consulting", @"finance", @"capital",
            @"partners", @"ventures", @"foundation", @"community", @"care", @"clinic",
            @"dental", @"health", @"fit", @"coffee", @"kitchen", @"recipes", @"travel",
            @"tours", @"hotel", @"house", @"home", @"garden", @"farm", @"food", @"bar",
            @"cafe", @"pub", @"beer", @"wine", @"music", @"film", @"photo", @"photos",
            @"gallery", @"game", @"games", @"play", @"fun", @"fyi", @"icu", @"top", @"vip",
            @"uk", @"de", @"fr", @"ru", @"ua", @"by", @"kz", @"uz", @"ge", @"am", @"az",
            @"md", @"pl", @"cz", @"sk", @"hu", @"ro", @"bg", @"gr", @"tr", @"il", @"ae",
            @"sa", @"qa", @"kw", @"bh", @"om", @"jo", @"lb", @"eg", @"ma", @"tn", @"dz",
            @"za", @"ng", @"ke", @"gh", @"ug", @"tz", @"zw", @"au", @"nz", @"ca", @"mx",
            @"br", @"ar", @"cl", @"pe", @"ve", @"ec", @"uy", @"py", @"bo", @"cr", @"pa",
            @"gt", @"sv", @"hn", @"ni", @"do", @"pr", @"jm", @"tt", @"bs", @"bb", @"gd",
            @"lc", @"vc", @"kn", @"ag", @"dm", @"ht", @"cu", @"es", @"it", @"pt", @"nl",
            @"be", @"lu", @"ch", @"at", @"dk", @"se", @"no", @"fi", @"is", @"ie", @"ee",
            @"lv", @"lt", @"si", @"hr", @"ba", @"rs", @"mk", @"al", @"cy", @"mt", @"ad",
            @"mc", @"li", @"sm", @"va", @"eu", @"in", @"pk", @"bd", @"lk", @"np", @"bt",
            @"mv", @"th", @"vn", @"my", @"sg", @"id", @"ph", @"kr", @"jp", @"cn", @"hk",
            @"tw", @"mo", @"mn", @"kh", @"la", @"mm", @"bn", @"ir", @"iq", @"sy", @"ye",
            @"af", @"tm", @"tj", @"kg",
        ]];
    });
    return set;
}

static NSSet<NSString *> *tf_cleanup_abbreviations(void) {
    static NSSet<NSString *> *set = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        set = [NSSet setWithArray:@[
            @"e.g", @"i.e", @"etc", @"vs", @"mr", @"mrs", @"ms", @"dr", @"prof", @"st",
            @"no", @"fig", @"inc", @"ltd", @"jr", @"sr", @"u.s", @"a.m", @"p.m", @"approx",
            @"dept", @"est", @"vol", @"pp", @"ph.d", @"cf", @"al",
        ]];
    });
    return set;
}

static NSDictionary<NSString *, NSNumber *> *tf_cleanup_number_values(void) {
    static NSDictionary<NSString *, NSNumber *> *values = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        values = @{
            @"zero": @0, @"one": @1, @"two": @2, @"three": @3, @"four": @4,
            @"five": @5, @"six": @6, @"seven": @7, @"eight": @8, @"nine": @9,
            @"ten": @10, @"eleven": @11, @"twelve": @12, @"thirteen": @13,
            @"fourteen": @14, @"fifteen": @15, @"sixteen": @16, @"seventeen": @17,
            @"eighteen": @18, @"nineteen": @19, @"twenty": @20, @"thirty": @30,
            @"forty": @40, @"fourty": @40, @"fifty": @50, @"sixty": @60,
            @"seventy": @70, @"eighty": @80, @"ninety": @90,
            @"hundred": @100, @"thousand": @1000, @"million": @1000000,
            @"billion": @1000000000,
        };
    });
    return values;
}

static NSSet<NSString *> *tf_cleanup_number_word_set(void) {
    static NSSet<NSString *> *set = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        set = [NSSet setWithArray:tf_cleanup_number_values().allKeys];
    });
    return set;
}

static NSRegularExpression *tf_cleanup_regex(NSString *pattern) {
    return [NSRegularExpression regularExpressionWithPattern:pattern options:0 error:NULL];
}

static NSRegularExpression *tf_cleanup_whitespace_regex(void) {
    static NSRegularExpression *regex = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        regex = tf_cleanup_regex(@"\\s+");
    });
    return regex;
}

static NSRegularExpression *tf_cleanup_space_before_punctuation_regex(void) {
    static NSRegularExpression *regex = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        regex = tf_cleanup_regex(@"\\s+([,.;:!?)\\]}])");
    });
    return regex;
}

static NSRegularExpression *tf_cleanup_space_after_open_regex(void) {
    static NSRegularExpression *regex = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        regex = tf_cleanup_regex(@"([(\\[{])\\s+");
    });
    return regex;
}

static NSRegularExpression *tf_cleanup_space_before_percent_regex(void) {
    static NSRegularExpression *regex = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        regex = tf_cleanup_regex(@"(\\d)\\s+%");
    });
    return regex;
}

static NSRegularExpression *tf_cleanup_leading_orphan_punctuation_regex(void) {
    static NSRegularExpression *regex = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        regex = tf_cleanup_regex(@"^[,;:]+\\s*");
    });
    return regex;
}

static NSRegularExpression *tf_cleanup_repeated_comma_regex(void) {
    static NSRegularExpression *regex = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        regex = tf_cleanup_regex(@",{2,}");
    });
    return regex;
}

static NSRegularExpression *tf_cleanup_plain_number_regex(void) {
    static NSRegularExpression *regex = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        regex = tf_cleanup_regex(@"^[+-]?[0-9]+(\\.[0-9]+)?$");
    });
    return regex;
}

static NSRegularExpression *tf_cleanup_formattable_number_regex(void) {
    static NSRegularExpression *regex = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        regex = tf_cleanup_regex(@"^([+-]?)([0-9]+)(\\.[0-9]+)?(%?)$");
    });
    return regex;
}

#pragma mark - Token Helpers

static inline BOOL tf_cleanup_is_boundary_punctuation(unichar c) {
    switch (c) {
        case '.': case ',': case '!': case '?': case ';': case ':':
        case '(': case ')': case '[': case ']': case '{': case '}':
        case 0x2026: // horizontal ellipsis
        case '"': case '\'':
        case 0x201C: case 0x201D: // curly double quotes
        case 0x2018: case 0x2019: // curly single quotes
        case 0x00AB: case 0x00BB: // guillemets
            return YES;
        default:
            return NO;
    }
}

static void tf_cleanup_split_token(NSString *token,
                                   NSString * _Nullable * _Nullable outLeading,
                                   NSString * _Nullable * _Nullable outCore,
                                   NSString * _Nullable * _Nullable outTrailing) {
    NSUInteger len = token.length;
    if (len == 0) {
        if (outLeading != NULL) *outLeading = @"";
        if (outCore != NULL) *outCore = @"";
        if (outTrailing != NULL) *outTrailing = token;
        return;
    }
    unichar first = [token characterAtIndex:0];
    unichar last = [token characterAtIndex:len - 1];
    if (!tf_cleanup_is_boundary_punctuation(first) &&
        !tf_cleanup_is_boundary_punctuation(last)) {
        if (outLeading != NULL) *outLeading = @"";
        if (outCore != NULL) *outCore = token;
        if (outTrailing != NULL) *outTrailing = @"";
        return;
    }
    NSUInteger start = 0;
    while (start < len) {
        unichar c = [token characterAtIndex:start];
        if (!tf_cleanup_is_boundary_punctuation(c)) break;
        start++;
    }
    NSUInteger end = len;
    while (end > start) {
        unichar c = [token characterAtIndex:end - 1];
        if (!tf_cleanup_is_boundary_punctuation(c)) break;
        end--;
    }
    if (start >= end) {
        // Punctuation-only token: keep it as trailing so sentence checks see it.
        if (outLeading != NULL) *outLeading = @"";
        if (outCore != NULL) *outCore = @"";
        if (outTrailing != NULL) *outTrailing = token;
        return;
    }
    if (outLeading != NULL) *outLeading = start == 0 ? @"" : [token substringToIndex:start];
    if (outCore != NULL) {
        *outCore = (start == 0 && end == len) ? token
                                              : [token substringWithRange:NSMakeRange(start, end - start)];
    }
    if (outTrailing != NULL) *outTrailing = end == len ? @"" : [token substringFromIndex:end];
}

static NSString *tf_cleanup_token_leading(NSString *token) {
    NSString *leading = nil;
    tf_cleanup_split_token(token, &leading, NULL, NULL);
    return leading ?: @"";
}

static NSString *tf_cleanup_token_core(NSString *token) {
    NSString *core = nil;
    tf_cleanup_split_token(token, NULL, &core, NULL);
    return core ?: @"";
}

static NSString *tf_cleanup_token_trailing(NSString *token) {
    NSString *trailing = nil;
    tf_cleanup_split_token(token, NULL, NULL, &trailing);
    return trailing ?: @"";
}

static NSString *tf_cleanup_token_core_lower(NSString *token) {
    return tf_cleanup_token_core(token).lowercaseString;
}

static BOOL tf_cleanup_token_is_plain(NSString *token) {
    NSUInteger len = token.length;
    if (len == 0) return YES;
    unichar first = [token characterAtIndex:0];
    if (tf_cleanup_is_boundary_punctuation(first)) return NO;
    unichar last = [token characterAtIndex:len - 1];
    return !tf_cleanup_is_boundary_punctuation(last);
}

static BOOL tf_cleanup_ascii_alnum(NSString *s) {
    if (s.length == 0) return NO;
    for (NSUInteger i = 0; i < s.length; i++) {
        unichar c = [s characterAtIndex:i];
        BOOL ok = (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9');
        if (!ok) return NO;
    }
    return YES;
}

static BOOL tf_cleanup_ascii_letters(NSString *s) {
    if (s.length == 0) return NO;
    for (NSUInteger i = 0; i < s.length; i++) {
        unichar c = [s characterAtIndex:i];
        BOOL ok = (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z');
        if (!ok) return NO;
    }
    return YES;
}

static BOOL tf_cleanup_ascii_path_piece(NSString *s) {
    if (s.length == 0) return NO;
    BOOL hasAlnum = NO;
    for (NSUInteger i = 0; i < s.length; i++) {
        unichar c = [s characterAtIndex:i];
        if ((c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9')) {
            hasAlnum = YES;
            continue;
        }
        if (c == '-' || c == '_' || c == '.') continue;
        return NO;
    }
    return hasAlnum;
}

static BOOL tf_cleanup_trailing_has_sentence_punctuation(NSString *token) {
    NSString *trailing = tf_cleanup_token_trailing(token);
    return [trailing rangeOfCharacterFromSet:tf_cleanup_sentence_punctuation()].location != NSNotFound;
}

static NSString * _Nullable tf_cleanup_sentence_terminator_in_trailing(NSString *trailing) {
    NSCharacterSet *sentence = tf_cleanup_sentence_punctuation();
    for (NSUInteger i = 0; i < trailing.length; i++) {
        unichar c = [trailing characterAtIndex:i];
        if ([sentence characterIsMember:c]) return [NSString stringWithCharacters:&c length:1];
    }
    return nil;
}

static NSString *tf_cleanup_append_sentence_terminator(NSString *token, NSString *terminator) {
    NSString *leading = nil, *core = nil, *trailing = nil;
    tf_cleanup_split_token(token, &leading, &core, &trailing);
    if (trailing == nil) trailing = @"";
    if ([trailing rangeOfCharacterFromSet:tf_cleanup_sentence_punctuation()].location != NSNotFound) {
        return token;
    }
    NSMutableString *newTrailing = [trailing mutableCopy];
    if (newTrailing.length > 0) {
        unichar last = [newTrailing characterAtIndex:newTrailing.length - 1];
        if (last == ',' || last == ';' || last == ':') {
            [newTrailing deleteCharactersInRange:NSMakeRange(newTrailing.length - 1, 1)];
        }
    }
    [newTrailing appendString:terminator];
    return [NSString stringWithFormat:@"%@%@%@", leading ?: @"", core ?: @"", newTrailing];
}

static BOOL tf_cleanup_is_stopword_label(NSString *lower) {
    return [tf_cleanup_stopwords() containsObject:lower];
}

static BOOL tf_cleanup_looks_like_url_or_email(NSString *core) {
    if (core.length == 0) return NO;
    if ([core rangeOfString:@"://"].location != NSNotFound) return YES;
    if ([core rangeOfString:@"@"].location != NSNotFound) return YES;
    if ([core rangeOfString:@"."].location != NSNotFound) return YES;
    if ([core rangeOfString:@"/"].location != NSNotFound) return YES;
    if ([core rangeOfString:@":"].location != NSNotFound) return YES;
    return NO;
}

#pragma mark - Spoken Emails and Links

static BOOL tf_cleanup_parse_spoken_domain(NSArray<NSString *> *tokens,
                                           NSUInteger start,
                                           BOOL allowLeadingOnFirst,
                                           NSUInteger * _Nullable outEnd,
                                           NSArray<NSString *> * _Nullable * _Nullable outLabels) {
    NSUInteger n = tokens.count;
    if (start >= n) return NO;
    NSString *first = tokens[start];
    if (!allowLeadingOnFirst && tf_cleanup_token_leading(first).length != 0) return NO;
    if (tf_cleanup_token_trailing(first).length != 0) return NO;
    NSString *firstCore = tf_cleanup_token_core(first);
    if (!tf_cleanup_ascii_alnum(firstCore)) return NO;
    NSString *firstLower = firstCore.lowercaseString;
    if (firstLower.length > 63) return NO;
    if (tf_cleanup_is_stopword_label(firstLower) &&
        ![tf_cleanup_tlds() containsObject:firstLower]) return NO;

    NSMutableArray<NSString *> *labels = [NSMutableArray arrayWithObject:firstLower];
    NSUInteger k = start + 1;
    while (labels.count < 6) {
        if (k >= n) break;
        NSString *sep = tokens[k];
        if (!tf_cleanup_token_is_plain(sep)) break;
        if (![tf_cleanup_token_core_lower(sep) isEqualToString:@"dot"]) break;
        if (k + 1 >= n) break;
        NSString *labelTok = tokens[k + 1];
        if (tf_cleanup_token_leading(labelTok).length != 0) break;
        NSString *labelCore = tf_cleanup_token_core(labelTok);
        if (!tf_cleanup_ascii_alnum(labelCore)) break;
        NSString *labelLower = labelCore.lowercaseString;
        if (labelLower.length > 63) break;
        if (tf_cleanup_is_stopword_label(labelLower) &&
            ![tf_cleanup_tlds() containsObject:labelLower]) break;
        [labels addObject:labelLower];
        k += 2;
        if (tf_cleanup_token_trailing(labelTok).length != 0) break;
    }
    if (labels.count < 2) return NO;
    for (NSUInteger idx = 0; idx + 1 < labels.count; idx++) {
        if (tf_cleanup_is_stopword_label(labels[idx])) return NO;
    }
    NSString *tld = labels.lastObject;
    if (![tf_cleanup_tlds() containsObject:tld]) return NO;
    if (outEnd != NULL) *outEnd = k;
    if (outLabels != NULL) *outLabels = [labels copy];
    return YES;
}

static BOOL tf_cleanup_try_parse_email(NSArray<NSString *> *tokens,
                                       NSUInteger start,
                                       NSUInteger * _Nullable outConsumed,
                                       NSString * _Nullable * _Nullable outReplacement) {
    NSUInteger n = tokens.count;
    if (start >= n) return NO;
    NSString *first = tokens[start];
    if (tf_cleanup_token_trailing(first).length != 0) return NO;
    NSString *firstCore = tf_cleanup_token_core(first);
    if (!tf_cleanup_ascii_alnum(firstCore)) return NO;
    NSString *firstLower = firstCore.lowercaseString;
    if (firstLower.length > 64 || tf_cleanup_is_stopword_label(firstLower)) return NO;

    NSMutableArray<NSString *> *localLabels = [NSMutableArray arrayWithObject:firstLower];
    NSUInteger k = start + 1;
    while (localLabels.count < 4) {
        if (k >= n) break;
        NSString *sep = tokens[k];
        if (!tf_cleanup_token_is_plain(sep)) break;
        if (![tf_cleanup_token_core_lower(sep) isEqualToString:@"dot"]) break;
        if (k + 1 >= n) break;
        NSString *labelTok = tokens[k + 1];
        if (!tf_cleanup_token_is_plain(labelTok)) break;
        NSString *labelCore = tf_cleanup_token_core(labelTok);
        if (!tf_cleanup_ascii_alnum(labelCore)) break;
        NSString *labelLower = labelCore.lowercaseString;
        if (labelLower.length > 64 || tf_cleanup_is_stopword_label(labelLower)) break;
        [localLabels addObject:labelLower];
        k += 2;
    }
    if (k >= n) return NO;
    NSString *atTok = tokens[k];
    if (!tf_cleanup_token_is_plain(atTok)) return NO;
    if (![tf_cleanup_token_core_lower(atTok) isEqualToString:@"at"]) return NO;

    NSUInteger domEnd = 0;
    NSArray<NSString *> *domainLabels = nil;
    if (!tf_cleanup_parse_spoken_domain(tokens, k + 1, NO, &domEnd, &domainLabels)) return NO;
    if (domEnd <= k + 1) return NO;

    NSString *leading = tf_cleanup_token_leading(tokens[start]);
    NSString *trailing = tf_cleanup_token_trailing(tokens[domEnd - 1]);
    NSString *local = [localLabels componentsJoinedByString:@"."];
    NSString *domain = [domainLabels componentsJoinedByString:@"."];
    if (outReplacement != NULL) {
        *outReplacement = [NSString stringWithFormat:@"%@%@@%@%@", leading, local, domain, trailing];
    }
    if (outConsumed != NULL) *outConsumed = domEnd - start;
    return YES;
}

static BOOL tf_cleanup_try_parse_link(NSArray<NSString *> *tokens,
                                      NSUInteger start,
                                      NSUInteger * _Nullable outConsumed,
                                      NSString * _Nullable * _Nullable outReplacement) {
    NSUInteger n = tokens.count;
    if (start >= n) return NO;
    NSString *first = tokens[start];
    NSString *firstCoreLower = tf_cleanup_token_core_lower(first);
    NSUInteger j = start;
    NSString *protocol = nil;

    if (([firstCoreLower isEqualToString:@"http"] || [firstCoreLower isEqualToString:@"https"]) &&
        tf_cleanup_token_trailing(first).length == 0 && j + 3 < n) {
        NSString *c1 = tokens[j + 1];
        NSString *c2 = tokens[j + 2];
        NSString *c3 = tokens[j + 3];
        if (tf_cleanup_token_is_plain(c1) && [tf_cleanup_token_core_lower(c1) isEqualToString:@"colon"] &&
            tf_cleanup_token_is_plain(c2) && [tf_cleanup_token_core_lower(c2) isEqualToString:@"slash"] &&
            tf_cleanup_token_is_plain(c3) && [tf_cleanup_token_core_lower(c3) isEqualToString:@"slash"]) {
            protocol = [firstCoreLower stringByAppendingString:@"://"];
            j += 4;
        }
    }

    NSUInteger domEnd = 0;
    NSArray<NSString *> *domainLabels = nil;
    BOOL allowLeading = (j == start);
    if (!tf_cleanup_parse_spoken_domain(tokens, j, allowLeading, &domEnd, &domainLabels)) return NO;
    if (domEnd <= j) return NO;

    NSMutableString *path = [NSMutableString string];
    NSUInteger k = domEnd;
    while (k < n) {
        if (tf_cleanup_token_trailing(tokens[k - 1]).length != 0) break;
        NSString *slashTok = tokens[k];
        if (!tf_cleanup_token_is_plain(slashTok)) break;
        if (![tf_cleanup_token_core_lower(slashTok) isEqualToString:@"slash"]) break;
        if (k + 1 >= n) break;
        NSString *pieceTok = tokens[k + 1];
        if (tf_cleanup_token_leading(pieceTok).length != 0) break;
        NSString *pieceCore = tf_cleanup_token_core(pieceTok);
        if (!tf_cleanup_ascii_path_piece(pieceCore)) break;
        [path appendFormat:@"/%@", pieceCore];
        k += 2;
        while (k < n) {
            if (tf_cleanup_token_trailing(tokens[k - 1]).length != 0) break;
            NSString *dotTok = tokens[k];
            if (!tf_cleanup_token_is_plain(dotTok)) break;
            if (![tf_cleanup_token_core_lower(dotTok) isEqualToString:@"dot"]) break;
            if (k + 1 >= n) break;
            NSString *nextTok = tokens[k + 1];
            if (tf_cleanup_token_leading(nextTok).length != 0) break;
            NSString *nextCore = tf_cleanup_token_core(nextTok);
            if (!tf_cleanup_ascii_path_piece(nextCore)) break;
            [path appendFormat:@".%@", nextCore];
            k += 2;
        }
    }

    NSString *leading = tf_cleanup_token_leading(tokens[start]);
    NSString *trailing = tf_cleanup_token_trailing(tokens[k - 1]);
    NSString *domain = [domainLabels componentsJoinedByString:@"."];
    if (outReplacement != NULL) {
        *outReplacement = [NSString stringWithFormat:@"%@%@%@%@%@",
                           leading, protocol ?: @"", domain, path, trailing];
    }
    if (outConsumed != NULL) *outConsumed = k - start;
    return YES;
}

static NSArray<NSString *> *tf_cleanup_convert_emails_and_links(NSArray<NSString *> *tokens) {
    NSMutableArray<NSString *> *out = [NSMutableArray arrayWithCapacity:tokens.count];
    NSUInteger i = 0;
    NSUInteger n = tokens.count;
    while (i < n) {
        NSUInteger consumed = 0;
        NSString *replacement = nil;
        if (tf_cleanup_try_parse_email(tokens, i, &consumed, &replacement) && consumed > 0) {
            [out addObject:replacement ?: tokens[i]];
            i += consumed;
            continue;
        }
        consumed = 0;
        replacement = nil;
        if (tf_cleanup_try_parse_link(tokens, i, &consumed, &replacement) && consumed > 0) {
            [out addObject:replacement ?: tokens[i]];
            i += consumed;
            continue;
        }
        [out addObject:tokens[i]];
        i++;
    }
    return [out copy];
}

#pragma mark - Spoken Numbers

static BOOL tf_cleanup_is_scale_word(NSString *word) {
    return [word isEqualToString:@"hundred"] || [word isEqualToString:@"thousand"] ||
           [word isEqualToString:@"million"] || [word isEqualToString:@"billion"];
}

static BOOL tf_cleanup_is_large_scale(NSString *word) {
    return [word isEqualToString:@"thousand"] || [word isEqualToString:@"million"] ||
           [word isEqualToString:@"billion"];
}

static long long tf_cleanup_large_scale_value(NSString *word) {
    if ([word isEqualToString:@"thousand"]) return 1000LL;
    if ([word isEqualToString:@"million"]) return 1000000LL;
    if ([word isEqualToString:@"billion"]) return 1000000000LL;
    return 0;
}

static NSArray<NSString *> * _Nullable tf_cleanup_number_words_for_token(NSString *token) {
    NSString *core = tf_cleanup_token_core(token);
    if (core.length == 0) return nil;
    NSArray<NSString *> *parts = [core componentsSeparatedByString:@"-"];
    if (parts.count == 0) return nil;
    NSSet<NSString *> *known = tf_cleanup_number_word_set();
    NSMutableArray<NSString *> *words = [NSMutableArray arrayWithCapacity:parts.count];
    for (NSString *part in parts) {
        if (!tf_cleanup_ascii_letters(part)) return nil;
        NSString *lower = part.lowercaseString;
        if (![known containsObject:lower]) return nil;
        [words addObject:lower];
    }
    return [words copy];
}

static BOOL tf_cleanup_parse_small_words(NSArray<NSString *> *words,
                                         NSUInteger start,
                                         NSUInteger end,
                                         long long *outValue) {
    if (start >= end) return NO;
    NSDictionary<NSString *, NSNumber *> *values = tf_cleanup_number_values();
    NSString *w = words[start];
    NSNumber *num = values[w];
    if (num == nil) return NO;
    NSInteger v = num.integerValue;
    if (v == 0) return NO;
    if (v >= 1 && v <= 9) {
        if (end - start != 1) return NO;
        *outValue = v;
        return YES;
    }
    if (v >= 10 && v <= 19) {
        if (end - start != 1) return NO;
        *outValue = v;
        return YES;
    }
    if (v >= 20 && v <= 90 && (v % 10) == 0) {
        long long total = v;
        NSUInteger i = start + 1;
        if (i < end) {
            NSNumber *n2 = values[words[i]];
            if (n2 == nil) return NO;
            NSInteger v2 = n2.integerValue;
            if (v2 < 1 || v2 > 9) return NO;
            total += v2;
            i++;
        }
        if (i != end) return NO;
        *outValue = total;
        return YES;
    }
    return NO;
}

static BOOL tf_cleanup_parse_group_words(NSArray<NSString *> *words,
                                         NSUInteger start,
                                         NSUInteger end,
                                         long long *outValue) {
    if (start >= end) return NO;
    if (end - start == 1 && [words[start] isEqualToString:@"zero"]) {
        *outValue = 0;
        return YES;
    }
    NSDictionary<NSString *, NSNumber *> *values = tf_cleanup_number_values();
    NSUInteger i = start;
    long long val = 0;
    BOOL hasHundred = NO;

    if ([words[i] isEqualToString:@"a"]) {
        if (i + 1 >= end || ![words[i + 1] isEqualToString:@"hundred"]) return NO;
        val = 1;
        i++;
    }

    if (i < end && [words[i] isEqualToString:@"hundred"]) {
        if (val < 1 || val > 9) return NO;
        val *= 100;
        hasHundred = YES;
        i++;
    } else if (i + 1 < end && [words[i + 1] isEqualToString:@"hundred"]) {
        NSNumber *num = values[words[i]];
        if (num == nil) return NO;
        NSInteger v = num.integerValue;
        if (v < 1 || v > 9) return NO;
        if (val != 0) return NO;
        val = (long long)v * 100;
        hasHundred = YES;
        i += 2;
    } else if (val != 0) {
        return NO;
    }

    if (hasHundred && i < end && [words[i] isEqualToString:@"and"]) {
        i++;
        if (i >= end) return NO;
    }

    if (i < end) {
        long long small = 0;
        if (!tf_cleanup_parse_small_words(words, i, end, &small)) return NO;
        if (hasHundred) {
            if (small <= 0 || small >= 100) return NO;
            val += small;
        } else {
            if (val != 0) return NO;
            val = small;
        }
        i = end;
    }
    if (i != end) return NO;
    if (!hasHundred && val == 0) return NO;
    *outValue = val;
    return YES;
}

static BOOL tf_cleanup_parse_integer_words(NSArray<NSString *> *words, long long *outValue) {
    if (words.count == 0) return NO;
    long long total = 0;
    NSUInteger i = 0;
    BOOL sawScale = NO;
    long long lastScale = LLONG_MAX;

    while (i < words.count) {
        if ([words[i] isEqualToString:@"and"]) {
            if (!sawScale || i + 1 >= words.count) return NO;
            i++;
        }
        NSUInteger groupStart = i;
        NSUInteger j = i;
        while (j < words.count && !tf_cleanup_is_large_scale(words[j])) {
            if ([words[j] isEqualToString:@"point"]) return NO;
            j++;
        }
        if (j == groupStart) return NO;

        long long groupVal = 0;
        if (j == groupStart + 1 && [words[groupStart] isEqualToString:@"a"] && j < words.count) {
            groupVal = 1;
        } else if (!tf_cleanup_parse_group_words(words, groupStart, j, &groupVal)) {
            return NO;
        }

        if (j < words.count) {
            if (groupVal <= 0) return NO;
            long long scale = tf_cleanup_large_scale_value(words[j]);
            if (scale <= 0) return NO;
            if (sawScale && scale >= lastScale) return NO;
            if (groupVal > LLONG_MAX / scale) return NO;
            long long add = groupVal * scale;
            if (total > LLONG_MAX - add) return NO;
            total += add;
            lastScale = scale;
            sawScale = YES;
            i = j + 1;
        } else {
            if (total > LLONG_MAX - groupVal) return NO;
            total += groupVal;
            i = j;
        }
    }
    *outValue = total;
    return YES;
}

static NSString * _Nullable tf_cleanup_parse_number_words_to_string(NSArray<NSString *> *words,
                                                                   BOOL * _Nullable outHasPoint) {
    if (words.count == 0) return nil;
    NSInteger pointIndex = -1;
    for (NSUInteger i = 0; i < words.count; i++) {
        if ([words[i] isEqualToString:@"point"]) {
            if (pointIndex != -1) return nil;
            pointIndex = (NSInteger)i;
        }
    }
    NSArray<NSString *> *intWords = words;
    NSArray<NSString *> *fracWords = @[];
    BOOL hasPoint = NO;
    if (pointIndex >= 0) {
        if (pointIndex == 0 || (NSUInteger)pointIndex == words.count - 1) return nil;
        intWords = [words subarrayWithRange:NSMakeRange(0, (NSUInteger)pointIndex)];
        fracWords = [words subarrayWithRange:NSMakeRange((NSUInteger)pointIndex + 1,
                                                         words.count - (NSUInteger)pointIndex - 1)];
        hasPoint = YES;
    }
    NSDictionary<NSString *, NSNumber *> *values = tf_cleanup_number_values();
    NSMutableString *frac = [NSMutableString string];
    for (NSString *w in fracWords) {
        NSNumber *num = values[w];
        if (num == nil) return nil;
        NSInteger v = num.integerValue;
        if (v < 0 || v > 9) return nil;
        [frac appendFormat:@"%ld", (long)v];
    }
    long long intVal = 0;
    if (!tf_cleanup_parse_integer_words(intWords, &intVal)) return nil;
    if (outHasPoint != NULL) *outHasPoint = hasPoint;
    if (hasPoint) return [NSString stringWithFormat:@"%lld.%@", intVal, frac];
    return [NSString stringWithFormat:@"%lld", intVal];
}

static BOOL tf_cleanup_percent_suffix_at(NSArray<NSString *> *tokens,
                                         NSUInteger index,
                                         NSUInteger * _Nullable outConsumed) {
    NSUInteger n = tokens.count;
    if (index >= n) return NO;
    NSString *tok = tokens[index];
    if (tf_cleanup_token_leading(tok).length != 0) return NO;
    NSString *lower = tf_cleanup_token_core_lower(tok);
    if ([lower isEqualToString:@"percent"]) {
        if (outConsumed != NULL) *outConsumed = 1;
        return YES;
    }
    if ([lower isEqualToString:@"per"]) {
        if (tf_cleanup_token_trailing(tok).length != 0) return NO;
        if (index + 1 >= n) return NO;
        NSString *cent = tokens[index + 1];
        if (tf_cleanup_token_leading(cent).length != 0) return NO;
        if (![tf_cleanup_token_core_lower(cent) isEqualToString:@"cent"]) return NO;
        if (outConsumed != NULL) *outConsumed = 2;
        return YES;
    }
    return NO;
}

static BOOL tf_cleanup_number_prefix_punctuation_ok(NSArray<NSString *> *tokens,
                                                    NSUInteger start,
                                                    NSUInteger count) {
    for (NSUInteger k = 0; k < count; k++) {
        NSString *token = tokens[start + k];
        NSString *leading = tf_cleanup_token_leading(token);
        NSString *trailing = tf_cleanup_token_trailing(token);
        if (k == 0) {
            if (count > 1 && trailing.length > 0) return NO;
        } else {
            if (leading.length > 0) return NO;
            if (k < count - 1 && trailing.length > 0) return NO;
        }
    }
    return YES;
}

static NSArray<NSString *> *tf_cleanup_convert_spoken_numbers(NSArray<NSString *> *tokens) {
    NSMutableArray<NSString *> *out = [NSMutableArray arrayWithCapacity:tokens.count];
    NSUInteger n = tokens.count;
    NSUInteger i = 0;
    while (i < n) {
        NSString *tok = tokens[i];
        NSString *core = tf_cleanup_token_core(tok);

        if (core.length > 0 && tf_cleanup_token_trailing(tok).length == 0) {
            unichar firstCore = [core characterAtIndex:0];
            BOOL couldBePlainNumber = (firstCore >= '0' && firstCore <= '9') ||
                                      firstCore == '+' || firstCore == '-';
            if (couldBePlainNumber) {
                NSRange full = NSMakeRange(0, core.length);
                if ([tf_cleanup_plain_number_regex() firstMatchInString:core options:0 range:full] != nil) {
                    NSUInteger pConsumed = 0;
                    if (tf_cleanup_percent_suffix_at(tokens, i + 1, &pConsumed)) {
                        NSString *pTok = tokens[i + pConsumed];
                        NSString *replacement = [NSString stringWithFormat:@"%@%@%%%@",
                                                 tf_cleanup_token_leading(tok), core,
                                                 tf_cleanup_token_trailing(pTok)];
                        [out addObject:replacement];
                        i += 1 + pConsumed;
                        continue;
                    }
                }
            }
        }

        NSMutableArray<NSString *> *raw = [NSMutableArray array];
        NSMutableArray<NSArray<NSString *> *> *wordsPerToken = [NSMutableArray array];
        NSUInteger j = i;
        while (j < n && raw.count < 12) {
            NSString *t = tokens[j];
            NSString *leading = tf_cleanup_token_leading(t);
            NSString *trailing = tf_cleanup_token_trailing(t);
            NSString *lower = tf_cleanup_token_core_lower(t);
            if (j > i && leading.length != 0) break;

            if ([lower isEqualToString:@"and"] || [lower isEqualToString:@"point"]) {
                if (j == i) break;
                if (leading.length != 0 || trailing.length != 0) break;
                [raw addObject:t];
                [wordsPerToken addObject:@[lower]];
                j++;
                continue;
            }
            if ([lower isEqualToString:@"a"]) {
                if (j + 1 >= n) break;
                NSString *nextLower = tf_cleanup_token_core_lower(tokens[j + 1]);
                if (!tf_cleanup_is_scale_word(nextLower)) break;
                if (trailing.length != 0) break;
                [raw addObject:t];
                [wordsPerToken addObject:@[@"a"]];
                j++;
                continue;
            }

            NSArray<NSString *> *words = tf_cleanup_number_words_for_token(t);
            if (words == nil) break;
            [raw addObject:t];
            [wordsPerToken addObject:words];
            j++;
            if (trailing.length != 0) break;
        }

        if (raw.count > 0) {
            BOOL converted = NO;
            for (NSInteger p = (NSInteger)raw.count; p >= 1; p--) {
                NSUInteger prefixCount = (NSUInteger)p;
                if (!tf_cleanup_number_prefix_punctuation_ok(tokens, i, prefixCount)) continue;
                NSMutableArray<NSString *> *expanded = [NSMutableArray array];
                for (NSUInteger k = 0; k < prefixCount; k++) {
                    [expanded addObjectsFromArray:wordsPerToken[k]];
                }
                BOOL hasPoint = NO;
                NSString *value = tf_cleanup_parse_number_words_to_string(expanded, &hasPoint);
                if (value == nil) continue;

                NSUInteger pConsumed = 0;
                BOOL percent = tf_cleanup_percent_suffix_at(tokens, i + prefixCount, &pConsumed);
                BOOL hasScale = NO;
                NSInteger numericWords = 0;
                for (NSString *w in expanded) {
                    if ([w isEqualToString:@"and"] || [w isEqualToString:@"a"]) continue;
                    if ([w isEqualToString:@"point"]) {
                        hasPoint = YES;
                        continue;
                    }
                    numericWords++;
                    if ([w isEqualToString:@"hundred"] || [w isEqualToString:@"thousand"] ||
                        [w isEqualToString:@"million"] || [w isEqualToString:@"billion"]) {
                        hasScale = YES;
                    }
                }
                if (!(numericWords >= 2 || hasScale || hasPoint || percent)) continue;

                NSUInteger lastIndex = i + prefixCount - 1 + (percent ? pConsumed : 0);
                NSString *replacement = [NSString stringWithFormat:@"%@%@%@%@",
                                         tf_cleanup_token_leading(tokens[i]), value,
                                         percent ? @"%" : @"",
                                         tf_cleanup_token_trailing(tokens[lastIndex])];
                [out addObject:replacement];
                i += prefixCount + (percent ? pConsumed : 0);
                converted = YES;
                break;
            }
            if (converted) continue;
        }

        [out addObject:tokens[i]];
        i++;
    }
    return [out copy];
}

static NSString *tf_cleanup_group_digits(NSString *digits) {
    NSUInteger len = digits.length;
    if (len <= 3) return digits;
    NSMutableString *grouped = [NSMutableString string];
    NSUInteger first = len % 3;
    if (first == 0) first = 3;
    [grouped appendString:[digits substringToIndex:first]];
    for (NSUInteger i = first; i < len; i += 3) {
        [grouped appendString:@","];
        [grouped appendString:[digits substringWithRange:NSMakeRange(i, 3)]];
    }
    return grouped;
}

static NSString *tf_cleanup_format_numeric_token(NSString *token) {
    NSString *leading = nil, *core = nil, *trailing = nil;
    tf_cleanup_split_token(token, &leading, &core, &trailing);
    if (core.length == 0) return token;
    unichar firstCore = [core characterAtIndex:0];
    BOOL couldBeNumber = (firstCore >= '0' && firstCore <= '9') ||
                         firstCore == '+' || firstCore == '-';
    if (!couldBeNumber) return token;
    NSRange full = NSMakeRange(0, core.length);
    NSTextCheckingResult *match = [tf_cleanup_formattable_number_regex() firstMatchInString:core
                                                                                    options:0
                                                                                      range:full];
    if (match == nil || match.range.location != 0 || match.range.length != core.length) return token;

    NSString *sign = [core substringWithRange:[match rangeAtIndex:1]];
    NSString *intPart = [core substringWithRange:[match rangeAtIndex:2]];
    NSRange decRange = [match rangeAtIndex:3];
    NSString *decPart = (decRange.location != NSNotFound) ? [core substringWithRange:decRange] : @"";
    NSRange pctRange = [match rangeAtIndex:4];
    NSString *percent = (pctRange.location != NSNotFound) ? [core substringWithRange:pctRange] : @"";
    if (intPart.length > 1 && [intPart characterAtIndex:0] == '0') return token;

    if (intPart.length == 4 && decPart.length == 0 && percent.length == 0) {
        long long value = intPart.longLongValue;
        if (value >= 1900 && value <= 2099) return token;
    }

    NSString *grouped = tf_cleanup_group_digits(intPart);
    return [NSString stringWithFormat:@"%@%@%@%@%@%@",
            leading ?: @"", sign, grouped, decPart, percent, trailing ?: @""];
}

#pragma mark - Fillers, Repeats, and Polish

static NSArray<NSString *> *tf_cleanup_remove_fillers(NSArray<NSString *> *tokens,
                                                      NSSet<NSString *> *fillers) {
    NSMutableArray<NSString *> *out = [NSMutableArray arrayWithCapacity:tokens.count];
    for (NSString *token in tokens) {
        NSString *core = tf_cleanup_token_core(token);
        NSString *lower = core.lowercaseString;
        if (core.length > 0 && [fillers containsObject:lower]) {
            BOOL allUpper = [core isEqualToString:core.uppercaseString] &&
                            ![core isEqualToString:core.lowercaseString];
            if (core.length <= 2 && allUpper) {
                [out addObject:token];
                continue;
            }
            NSString *trailing = tf_cleanup_token_trailing(token);
            NSString *terminator = tf_cleanup_sentence_terminator_in_trailing(trailing);
            if (terminator != nil && out.count > 0) {
                out[out.count - 1] = tf_cleanup_append_sentence_terminator(out.lastObject, terminator);
            }
            continue;
        }
        [out addObject:token];
    }
    return [out copy];
}

typedef struct {
    uint32_t coreId;
    unichar terminator;
} TFRepeatMeta;

static TFRepeatMeta tf_cleanup_repeat_meta_for_token(NSString *token,
                                                     NSMutableDictionary<NSString *, NSNumber *> *coreIds) {
    NSString *core = nil;
    NSString *trailing = nil;
    tf_cleanup_split_token(token, NULL, &core, &trailing);
    NSString *coreLower = (core ?: @"").lowercaseString;
    uint32_t coreId = 0;
    if (coreLower.length > 0) {
        NSNumber *existing = coreIds[coreLower];
        if (existing != nil) {
            coreId = existing.unsignedIntValue;
        } else {
            coreId = (uint32_t)coreIds.count + 1;
            coreIds[coreLower] = @(coreId);
        }
    }
    unichar terminator = 0;
    NSUInteger trailingLen = trailing.length;
    for (NSUInteger i = 0; i < trailingLen; i++) {
        unichar c = [trailing characterAtIndex:i];
        if (c == '.' || c == '!' || c == '?') {
            terminator = c;
            break;
        }
    }
    TFRepeatMeta meta = { coreId, terminator };
    return meta;
}

static NSArray<NSString *> *tf_cleanup_collapse_repeats(NSArray<NSString *> *tokens) {
    NSMutableArray<NSString *> *work = [tokens mutableCopy];
    NSUInteger n = work.count;
    if (n < 2) return [work copy];

    NSMutableDictionary<NSString *, NSNumber *> *coreIds = [NSMutableDictionary dictionary];
    TFRepeatMeta *meta = malloc(sizeof(TFRepeatMeta) * n);
    if (meta == NULL) return [work copy];
    for (NSUInteger idx = 0; idx < n; idx++) {
        meta[idx] = tf_cleanup_repeat_meta_for_token(work[idx], coreIds);
    }

    NSUInteger guard = 0;
    BOOL changed = YES;
    while (changed && guard++ < 64) {
        changed = NO;
        if (n < 2) break;
        for (NSInteger phraseLen = 5; phraseLen >= 1 && !changed; phraseLen--) {
            NSUInteger L = (NSUInteger)phraseLen;
            if (n < 2 * L) continue;
            for (NSUInteger i = 0; i + 2 * L <= n; i++) {
                BOOL match = YES;
                for (NSUInteger k = 0; k < L; k++) {
                    uint32_t a = meta[i + k].coreId;
                    uint32_t b = meta[i + L + k].coreId;
                    if (a == 0 || a != b) {
                        match = NO;
                        break;
                    }
                }
                if (!match) continue;

                BOOL sentenceGuard = NO;
                for (NSUInteger k = 0; k < L; k++) {
                    if (meta[i + k].terminator != 0) {
                        sentenceGuard = YES;
                        break;
                    }
                }
                if (sentenceGuard) continue;

                unichar terminator = meta[i + 2 * L - 1].terminator;
                if (terminator != 0) {
                    NSString *term = [NSString stringWithCharacters:&terminator length:1];
                    work[i + L - 1] = tf_cleanup_append_sentence_terminator(work[i + L - 1], term);
                    meta[i + L - 1].terminator = terminator;
                }
                NSUInteger remaining = n - (i + 2 * L);
                if (remaining > 0) {
                    memmove(&meta[i + L], &meta[i + 2 * L], remaining * sizeof(TFRepeatMeta));
                }
                [work removeObjectsInRange:NSMakeRange(i + L, L)];
                n -= L;
                changed = YES;
                break;
            }
        }
    }
    free(meta);
    return [work copy];
}

static NSString *tf_cleanup_capitalize_token(NSString *token) {
    NSString *leading = nil, *core = nil, *trailing = nil;
    tf_cleanup_split_token(token, &leading, &core, &trailing);
    if (core.length == 0) return token;
    if (tf_cleanup_looks_like_url_or_email(core)) return token;
    unichar first = [core characterAtIndex:0];
    if (![[NSCharacterSet lowercaseLetterCharacterSet] characterIsMember:first]) return token;
    NSRange composed = [core rangeOfComposedCharacterSequenceAtIndex:0];
    NSString *firstChar = [core substringWithRange:composed];
    NSString *upper = firstChar.uppercaseString;
    if (upper.length == 0 || [upper isEqualToString:firstChar]) return token;
    NSString *newCore = [upper stringByAppendingString:[core substringFromIndex:NSMaxRange(composed)]];
    return [NSString stringWithFormat:@"%@%@%@", leading ?: @"", newCore, trailing ?: @""];
}

static NSArray<NSString *> *tf_cleanup_capitalize_sentences(NSArray<NSString *> *tokens) {
    NSMutableArray<NSString *> *out = [NSMutableArray arrayWithCapacity:tokens.count];
    NSSet<NSString *> *abbrev = tf_cleanup_abbreviations();
    BOOL atSentenceStart = YES;
    for (NSString *token in tokens) {
        NSString *core = tf_cleanup_token_core(token);
        if (core.length == 0) {
            // Punctuation-only token: a sentence terminator starts a new sentence.
            if (tf_cleanup_trailing_has_sentence_punctuation(token)) atSentenceStart = YES;
            [out addObject:token];
            continue;
        }
        NSString *result = atSentenceStart ? tf_cleanup_capitalize_token(token) : token;
        [out addObject:result];
        atSentenceStart = NO;
        if (tf_cleanup_trailing_has_sentence_punctuation(result)) {
            NSString *lower = tf_cleanup_token_core_lower(result);
            if (![abbrev containsObject:lower]) atSentenceStart = YES;
        }
    }
    return [out copy];
}

#pragma mark - Public Entry Point

NSString *tf_cleanup_apply(NSString *text, NSString * _Nullable language) {
    if (text == nil) return @"";
    if (!tf_setting_cleanup_enabled()) return text;
    if (text.length == 0) return text;

    NSString *normalized = [tf_cleanup_whitespace_regex()
        stringByReplacingMatchesInString:text
                                  options:0
                                    range:NSMakeRange(0, text.length)
                             withTemplate:@" "];
    normalized = [normalized stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (normalized.length == 0) return @"";

    NSArray<NSString *> *tokens = [normalized componentsSeparatedByString:@" "];
    if (tokens.count == 0) return @"";

    tokens = tf_cleanup_convert_emails_and_links(tokens);
    tokens = tf_cleanup_convert_spoken_numbers(tokens);
    tokens = tf_cleanup_remove_fillers(tokens, tf_cleanup_fillers_for_language(language));
    tokens = tf_cleanup_collapse_repeats(tokens);

    NSMutableArray<NSString *> *formatted = [NSMutableArray arrayWithCapacity:tokens.count];
    for (NSString *token in tokens) {
        [formatted addObject:tf_cleanup_format_numeric_token(token)];
    }
    tokens = [formatted copy];
    tokens = tf_cleanup_capitalize_sentences(tokens);

    NSString *result = [tokens componentsJoinedByString:@" "];
    NSRange full = NSMakeRange(0, result.length);
    result = [tf_cleanup_space_before_punctuation_regex()
        stringByReplacingMatchesInString:result options:0 range:full withTemplate:@"$1"];
    full = NSMakeRange(0, result.length);
    result = [tf_cleanup_space_after_open_regex()
        stringByReplacingMatchesInString:result options:0 range:full withTemplate:@"$1"];
    full = NSMakeRange(0, result.length);
    result = [tf_cleanup_space_before_percent_regex()
        stringByReplacingMatchesInString:result options:0 range:full withTemplate:@"$1%"];
    full = NSMakeRange(0, result.length);
    result = [tf_cleanup_leading_orphan_punctuation_regex()
        stringByReplacingMatchesInString:result options:0 range:full withTemplate:@""];
    full = NSMakeRange(0, result.length);
    result = [tf_cleanup_repeated_comma_regex()
        stringByReplacingMatchesInString:result options:0 range:full withTemplate:@","];
    result = [result stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    return result;
}

NS_ASSUME_NONNULL_END
