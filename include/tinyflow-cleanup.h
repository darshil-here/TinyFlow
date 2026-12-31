#ifndef TINYFLOW_CLEANUP_H
#define TINYFLOW_CLEANUP_H

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

// Deterministic, local transcript cleanup applied after final recognition.
//
// When tf_setting_cleanup_enabled() is NO, text is returned verbatim.
// When enabled, tf_cleanup_apply:
// - removes standalone filler words (en: um/umm/uh/uhh/erm/er/ah/ahh and
//   close variants; ru/uk: reasonable spoken hesitation equivalents),
// - collapses immediately repeated words and short phrases case-insensitively
//   without crossing sentence-ending punctuation,
// - converts spoken emails ("john dot doe at example dot com") and spoken or
//   dotted links ("example dot com", "www dot example dot com slash path",
//   "https colon slash slash example dot com") using plausible TLD checks and
//   conservative stopword guards so normal prose is left alone,
// - formats numbers conservatively: spoken number phrases with at least two
//   number words, scales, or decimals; percent phrases ("fifty percent" ->
//   "50%"); and thousands separators for plain integers of 4+ digits except
//   1900-2099 years and leading-zero identifiers. Single number words such as
//   "one of them" and "two cats" are not rewritten,
// - normalizes whitespace and punctuation spacing and capitalizes sentence
//   starts when appropriate (preserving URLs, emails, abbreviations, numbers,
//   negations, CJK, and RTL text).
//
// Pure and deterministic: same input and preference state produce same output.
NSString *tf_cleanup_apply(NSString *text, NSString * _Nullable language);

NS_ASSUME_NONNULL_END

#endif
