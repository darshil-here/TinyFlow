#ifndef TINYFLOW_HISTORY_H
#define TINYFLOW_HISTORY_H

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

extern NSNotificationName const TFHistoryDidChangeNotification;

@interface TFHistoryEntry : NSObject <NSCopying>
@property (nonatomic, copy) NSString *entryId;
@property (nonatomic, strong) NSDate *createdAt;
@property (nonatomic, copy) NSString *text;
@property (nonatomic, copy) NSString *language;
@property (nonatomic, copy, nullable) NSString *appName;
@property (nonatomic, copy, nullable) NSString *bundleIdentifier;
@property (nonatomic, assign) NSInteger durationMs;
@property (nonatomic, copy, nullable) NSString *recordingFilename;
@property (nonatomic, readonly) BOOL hasRecording;

- (instancetype)initWithDictionary:(NSDictionary<NSString *, id> *)dictionary;
- (NSDictionary<NSString *, id> *)dictionaryRepresentation;
@end

// Local-only storage location. Defaults to ~/Library/Application Support/TinyFlow.
// Tests can override it with tf_history_set_storage_directory(); nil restores the default.
NSURL *tf_history_storage_directory(void);
void tf_history_set_storage_directory(NSURL * _Nullable directory);
NSURL *tf_history_recordings_directory(void);

// Store operations. All entry mutations and queries run on the main thread.
void tf_history_apply_retention(void);
void tf_history_apply_keep_recordings(void);
NSArray<TFHistoryEntry *> *tf_history_entries(void);
TFHistoryEntry * _Nullable tf_history_entry(NSString *entryId);
NSArray<TFHistoryEntry *> *tf_history_search(NSString * _Nullable query);

// Applies the optional cleanup hook to text when cleanup is enabled.
NSString *tf_history_apply_cleanup_text(NSString *text, NSString * _Nullable language);

// Saves a delivered, non-practice dictation. Returns nil when retention is Off or text is empty.
// pcmData is 16 kHz mono Float32 and is only stored when Keep recordings is ON.
TFHistoryEntry * _Nullable tf_history_save_dictation(NSString *text,
                                                     NSString *language,
                                                     NSString * _Nullable appName,
                                                     NSString * _Nullable bundleIdentifier,
                                                     NSInteger durationMs,
                                                     NSData * _Nullable pcmData);

BOOL tf_history_delete_entry(NSString *entryId);
void tf_history_clear_all(void);
NSURL * _Nullable tf_history_recording_url(TFHistoryEntry *entry);
NSString *tf_history_relative_time(NSDate *date, NSDate * _Nullable referenceDate);

// Re-transcribes a stored recording on the shared recognition queue using the
// currently selected language/model. Callbacks run on the main queue.
void tf_history_transcribe_again(NSString *entryId,
                                 void (^ _Nullable progress)(NSString *message),
                                 void (^completion)(TFHistoryEntry * _Nullable entry, NSError * _Nullable error));

NS_ASSUME_NONNULL_END

#endif
