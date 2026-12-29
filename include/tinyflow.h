#ifndef TINYFLOW_H
#define TINYFLOW_H

#include <stddef.h>
#include <stdint.h>

enum TinyFlowEvent {
    TF_TOGGLE = 1,
    TF_CAPTURE_STARTED,
    TF_CAPTURE_FAILED,
    TF_TRANSCRIPT_READY,
    TF_NO_SPEECH,
    TF_TRANSCRIPTION_FAILED,
    TF_ENABLE_PASTE,
    TF_CAPTURE_ENDED,
    TF_HOTKEY_FAILED,
};

enum TinyFlowStatus {
    TF_READY = 0,
    TF_STARTING,
    TF_RECORDING,
    TF_TRANSCRIBING,
    TF_MICROPHONE_ERROR,
    TF_EMPTY,
    TF_RECOGNITION_ERROR,
    TF_DONE,
    TF_HOTKEY_ERROR,
};

uint32_t tf_dispatch(uint32_t state, uint32_t event);
void tf_run(void);
void tf_start_capture(void);
void tf_finish_capture(void);
void tf_deliver_transcript(void);
void tf_show_status(uint32_t status);
void tf_prompt_accessibility(void);

/* Returns UTF-8 bytes written, zero for no speech, or a negative error code. */
int32_t tf_asr_transcribe(const char *model_path, const char *wav_path,
                          uint8_t *out, size_t capacity);

#endif
