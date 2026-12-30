#ifndef TINYFLOW_MODELS_H
#define TINYFLOW_MODELS_H

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

// Each entry contains code, name, and the compressed pack size in bytes.
NSArray<NSDictionary<NSString *, id> *> *tf_model_languages(void);
NSString *tf_model_canonical_language(NSString * _Nullable code);
NSURL * _Nullable tf_model_url_for_language(NSString *code);

// Callbacks run on the main queue. Progress is 0...1, or -1 when indeterminate.
void tf_model_install_language(NSString *code,
                               void (^ _Nullable progress)(double),
                               void (^completion)(NSError * _Nullable));

NS_ASSUME_NONNULL_END

#endif
