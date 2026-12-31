# Speech Model Preload Results

Task 4 adds `tf_asr_preload()` and starts loading the selected speech model on
the serial ASR queue as soon as microphone capture successfully starts, so the
model is warm by the time the user releases.

## Environment and method

- Repository: `/Users/darshil/dev1/TinyFlow`
- Branch: `main` at `ecc15e8099c3578d468e5d18d9f5961643f23487` (plus this task's
  uncommitted changes)
- macOS: 26.7.1 (build 25G241), Darwin 25.6.0 arm64, Apple M1
- Blood: `blood 0.0.26 (#26b18274, store vintage #33f2e756)`
- Fixtures: the same 5 synthetic `say` + `afconvert` 16 kHz mono PCM16 WAVs as
  [`docs/baseline-v0.2.0.md`](baseline-v0.2.0.md), 5 runs per fixture
- Command: `BENCH_RUNS=5 ./scripts/benchmark.sh`

Measurements in fresh processes with the model in `.build/tinyasr/en.bin`
(`en-ru-uk`) and `.build/tinyasr/silero_vad.onnx`:

- **Preload**: time around `tf_asr_preload(model)` before any transcription.
  Includes path validation, model + VAD load into the shared cache, and thread
  configuration; excludes audio decode and file session creation.
- **Release to text**: time around `tf_asr_transcribe_pcm(...)` in a fresh
  process immediately after `tf_asr_preload` returned successfully. Model/VAD
  are already cached; PCM is already in memory.
- **Baseline first call**: first `tf_asr_transcribe_pcm(...)` in a fresh
  process without preload, including model load + VAD + decode.
- **p50**: median; **p95**: nearest-rank over 5 runs.

## Test, build, and smoke

| Step | Result | Real | Notes |
| --- | --- | ---: | --- |
| `~/.blood/bin/blood test` | PASS | 0.08 s | `ok listed=0 picked=9 executed=0 passed=9 failed=0 skipped=0 refused=0 cached=9` |
| `./scripts/build.sh` | PASS | 15.38 s | Built `TinyFlow.app` 0.2.0 (6), ad-hoc signed; ZIP/DMG verified |
| `./scripts/smoke.sh` | PASS | 24.96 s | Includes new `tests/asr-preload.m` preload error/concurrency/transcript-match test plus 10 existing native tests |

## Before and after

Current-run baseline vs preloaded release-to-text, per fixture (ms):

| Fixture | Preload p50 | Preload p95 | Release p50 | Release p95 | Baseline first call | Release vs baseline |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| 0 | 113.4 | 113.7 | 28.9 | 28.9 | 174.4 | -83.5% |
| 1 | 113.8 | 114.0 | 65.6 | 71.2 | 179.8 | -63.5% |
| 2 | 114.1 | 114.8 | 37.1 | 38.2 | 150.8 | -75.4% |
| 3 | 113.5 | 116.0 | 34.5 | 35.6 | 149.8 | -77.0% |
| 4 | 114.5 | 115.3 | 74.3 | 82.1 | 191.0 | -61.1% |
| **Overall** | **113.8** | **115.3** | **37.1** | **75.4** | **174.4** | **-78.7%** |

Comparison with the original v0.2.0 baseline document (which measured the same
fixtures on the same machine before the model was unbundled):

| Metric | `docs/baseline-v0.2.0.md` | This run |
| --- | ---: | ---: |
| Cold CLI p50 | 160.4–219.0 ms | 151.9–199.0 ms |
| First in-process call (load + decode) | 161.7–276.4 ms | 149.8–191.0 ms |
| Warm cached decode p50 | 32.5–84.7 ms | 28.0–71.9 ms |
| Preloaded release-to-text p50 | n/a | 28.9–74.3 ms (overall 37.1 ms) |
| Preload load p50 | n/a | 113.4–114.5 ms (overall 113.8 ms) |

The model load (~114 ms) now happens while the user is speaking instead of on
release. Release-to-text matches the warm cached decode range, removing roughly
61–84% of the first-call latency per fixture (overall median 37.1 ms vs
174.4 ms, -78.7%).

## Accuracy

Preload-path transcripts matched cold CLI transcripts exactly on all 5 fixtures.
WER/CER is unchanged from baseline: 9.4% WER / 5.2% CER overall (6 word edits /
64 reference words; 16 char edits / 310 reference chars), with the same
per-fixture synthetic TTS hypotheses.

## Limitations

- Synthetic `say` TTS fixtures on one Apple M1; no human microphone audio,
  accents, noise, or real-world accuracy claim.
- Measurements exclude process launch, WAV parsing, audio capture, and paste.
  Preload is measured as a fresh in-process call; in the app it runs on the
  serial ASR queue after capture start and overlaps live speech.
- Benefit depends on speaking for at least the preload duration (~114 ms);
  extremely short utterances still pay part of the load on release.
- Single run of the benchmark; thermal/background load and filesystem cache
  state are not controlled. The 180 s idle eviction and cache stat validation
  are unchanged and not exercised over a real 180 s wait here.

## Repeatability

Run `BENCH_RUNS=5 ./scripts/benchmark.sh`. The script keeps the original cold
CLI, warm in-process, latency, and accuracy sections intact and adds a
`Preloaded in-process transcription` section plus a preload summary table. It
verifies preload-path transcripts match CLI transcripts and reports any
mismatch.
