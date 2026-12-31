#include "tinyflow-blood.h"
#include "tinyflow.h"

#include <CoreFoundation/CoreFoundation.h>
#include <limits.h>
#include <mach-o/dyld.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static const size_t kCliTranscriptCapacity = 256u * 1024u;

static void print_usage(FILE *stream, const char *prog) {
    fprintf(stream, "Usage:\n  %s                    Launch the TinyFlow menu-bar app\n", prog);
    fprintf(stream, "  %s --version          Print version, build number, bundle identifier, and executable path\n", prog);
    fprintf(stream, "  %s --transcribe <wav> [--model <path>]\n", prog);
    fprintf(stream, "                        Transcribe a 16 kHz mono 16-bit PCM WAV using an installed\n");
    fprintf(stream, "                        speech model or the model at <path>\n");
}

static int resolve_executable_path(char *out, size_t out_cap) {
    uint32_t exe_cap = 0;
    (void)_NSGetExecutablePath(NULL, &exe_cap);
    if (exe_cap == 0) {
        return -1;
    }

    char *exe_buf = (char *)malloc((size_t)exe_cap);
    if (exe_buf == NULL) {
        return -1;
    }
    if (_NSGetExecutablePath(exe_buf, &exe_cap) != 0) {
        free(exe_buf);
        return -1;
    }

    char resolved[PATH_MAX];
    char *ok = realpath(exe_buf, resolved);
    free(exe_buf);
    if (ok == NULL) {
        return -1;
    }

    int written = snprintf(out, out_cap, "%s", resolved);
    if (written < 0 || (size_t)written >= out_cap) {
        return -1;
    }
    return 0;
}

static void copy_bundle_info_string(CFBundleRef bundle, CFStringRef key, char *out, size_t out_cap) {
    if (out_cap == 0) {
        return;
    }
    snprintf(out, out_cap, "unknown");
    if (bundle == NULL || key == NULL) {
        return;
    }
    CFTypeRef val = CFBundleGetValueForInfoDictionaryKey(bundle, key);
    if (val != NULL && CFGetTypeID(val) == CFStringGetTypeID()) {
        if (!CFStringGetCString((CFStringRef)val, out, (CFIndex)out_cap, kCFStringEncodingUTF8)) {
            snprintf(out, out_cap, "unknown");
        }
    }
}

static int print_version(void) {
    char exe_path[PATH_MAX];
    if (resolve_executable_path(exe_path, sizeof(exe_path)) != 0) {
        snprintf(exe_path, sizeof(exe_path), "unknown");
    }

    char short_ver[128];
    char build_ver[128];
    char bundle_id[256];
    CFBundleRef bundle = CFBundleGetMainBundle();
    copy_bundle_info_string(bundle, CFSTR("CFBundleShortVersionString"), short_ver, sizeof(short_ver));
    copy_bundle_info_string(bundle, CFSTR("CFBundleVersion"), build_ver, sizeof(build_ver));
    copy_bundle_info_string(bundle, kCFBundleIdentifierKey, bundle_id, sizeof(bundle_id));

    if (printf("TinyFlow %s (%s)\nbundle_identifier=%s\nexecutable=%s\n",
               short_ver, build_ver, bundle_id, exe_path) < 0 ||
        fflush(stdout) != 0) {
        return EXIT_FAILURE;
    }
    return EXIT_SUCCESS;
}

static const char *asr_error_hint(int32_t code) {
    switch (code) {
        case -1: return "invalid argument";
        case -2: return "missing speech model or silero_vad.onnx";
        case -3: return "model load failed";
        case -4: return "WAV file missing or unreadable";
        case -5: return "unsupported WAV format (requires 16 kHz mono signed 16-bit PCM)";
        case -6: return "audio read error";
        case -7: return "malformed recognizer output";
        case -8: return "transcript exceeds buffer capacity";
        default: return "unknown error";
    }
}

static int run_cli_transcribe(const char *wav_path, const char *model_override) {
    char model_path[PATH_MAX];
    if (model_override != NULL && model_override[0] != '\0') {
        int written = snprintf(model_path, sizeof(model_path), "%s", model_override);
        if (written < 0 || (size_t)written >= sizeof(model_path)) {
            fputs("TinyFlow model path is too long.\n", stderr);
            return EXIT_FAILURE;
        }
    } else if (tf_model_copy_installed_path("en", model_path, sizeof(model_path)) != 0) {
        fputs("TinyFlow could not locate an installed speech model. "
              "Download one in TinyFlow Setup or pass --model <path>.\n", stderr);
        return EXIT_FAILURE;
    }

    uint8_t *buf = (uint8_t *)malloc(kCliTranscriptCapacity);
    if (buf == NULL) {
        fputs("TinyFlow could not allocate transcript buffer.\n", stderr);
        return EXIT_FAILURE;
    }

    int32_t bytes = tf_asr_transcribe(model_path, wav_path, buf, kCliTranscriptCapacity);
    if (bytes < 0) {
        fprintf(stderr, "TinyFlow transcription failed (code %d: %s).\n",
                bytes, asr_error_hint(bytes));
        free(buf);
        return EXIT_FAILURE;
    }

    int rc = EXIT_SUCCESS;
    if (bytes > 0) {
        if ((size_t)bytes > kCliTranscriptCapacity) {
            fputs("TinyFlow transcription returned an invalid byte count.\n", stderr);
            rc = EXIT_FAILURE;
        } else {
            if (fwrite(buf, 1u, (size_t)bytes, stdout) != (size_t)bytes ||
                (buf[bytes - 1] != '\n' && putchar('\n') == EOF) ||
                fflush(stdout) != 0) {
                fputs("TinyFlow failed to write transcript output.\n", stderr);
                rc = EXIT_FAILURE;
            }
        }
    }

    free(buf);
    return rc;
}

int main(int argc, char **argv) {
    if (argc >= 2 && (strcmp(argv[1], "-h") == 0 || strcmp(argv[1], "--help") == 0)) {
        print_usage(stdout, argv[0]);
        return EXIT_SUCCESS;
    }

    if (argc == 2 && strcmp(argv[1], "--version") == 0) {
        return print_version();
    }

    if (argc >= 2 && strcmp(argv[1], "--transcribe") == 0) {
        const char *wav_path = NULL;
        const char *model_path = NULL;
        for (int i = 2; i < argc; i++) {
            if (strcmp(argv[i], "--model") == 0) {
                if (model_path != NULL || i + 1 >= argc || argv[i + 1][0] == '\0') {
                    print_usage(stderr, argv[0]);
                    return 2;
                }
                model_path = argv[++i];
            } else if (wav_path == NULL && argv[i][0] != '\0') {
                wav_path = argv[i];
            } else {
                print_usage(stderr, argv[0]);
                return 2;
            }
        }
        if (wav_path == NULL) {
            print_usage(stderr, argv[0]);
            return 2;
        }
        return run_cli_transcribe(wav_path, model_path);
    }

    if (blood_thread_enter() != 0) {
        fputs("TinyFlow could not initialize the Blood runtime.\n", stderr);
        return EXIT_FAILURE;
    }

    tf_main();
    int32_t trap = blood_last_trap_code();
    if (trap != 0) {
        fprintf(stderr, "TinyFlow stopped with a Blood runtime error: %s\n", blood_last_trap_msg());
    }
    blood_thread_leave();
    return trap == 0 ? EXIT_SUCCESS : EXIT_FAILURE;
}
