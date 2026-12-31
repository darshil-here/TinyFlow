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

// Imports a verified legacy bundled en.bin from candidate files into the
// content-addressed installed location. Preserves an existing installed pack.
// Exposed for tests so migration never needs to read or write real user folders.
BOOL tf_model_import_legacy_model(NSArray<NSURL *> *candidateFiles);

// Best-effort launch migration from old app bundles and the legacy Models/en.bin.
void tf_model_migrate_legacy_default(void);

NS_ASSUME_NONNULL_END

#endif
