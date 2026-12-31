# TinyFlow v0.2.0 Baseline Measurement

Repeatable baseline captured before any app changes, per the instruction
"Measure before you change anything for speed or accuracy."

## Environment

- Repository: `/Users/darshil/dev1/TinyFlow`
- Branch: `main`
- Commit: `513f8f5ebbaa9f53867779d8d4e9925acb5c1385`
- Working tree at start: clean (`git status --porcelain` empty before adding
  measurement tooling; during the recorded run only the new untracked
  `scripts/benchmark.sh` was present)
- macOS: 26.7.1 (build 25G241)
- Kernel: Darwin 25.6.0 arm64
- Chip: Apple M1 (`arm64`)
- Blood: `blood 0.0.26 (#26b18274, store vintage #33f2e756)` at `~/.blood/bin/blood`
- Build cache before run: `.build` and `.build/tinyasr/libtinyasr.a` already
  existed (mtime 2026-12-30 00:35:30). `blood test` reported
  `cached=9 executed=0`; the build still ran end-to-end (23.37 s) and produced
  the app, ZIP, DMG, and checksums.
- Measurement tool: `scripts/benchmark.sh` (defaults: 5 phrases, 5 runs each)

## Commands

```sh
~/.blood/bin/blood test
./scripts/build.sh
./scripts/smoke.sh
./scripts/benchmark.sh   # full repeatable baseline; output below was produced by this
```

## Test, build, and smoke

| Step | Result | Real | User | Sys | Notes |
| --- | --- | ---: | ---: | ---: | --- |
| `~/.blood/bin/blood test` | PASS | 0.08 s | 0.00 s | 0.01 s | `listed=0 picked=9 executed=0 passed=9 failed=0 skipped=0 refused=0 cached=9` (test results cached) |
| `./scripts/build.sh` | PASS | 23.37 s | 7.60 s | 1.88 s | Built `TinyFlow.app` 0.2.0 (6); binary SHA-256 `f1aca8bcd185948915efd0bb3dcfdcdc3e092b2928da417986caa38da998e5b3`; adhoc signed; ZIP/DMG verified |
| `./scripts/smoke.sh` | PASS | 28.43 s | 8.46 s | 3.67 s | Bundle, icon, notices, synthetic speech/silence CLI, checksum, and 8 native regression test binaries passed |

## Artifact sizes

| Artifact | Exact bytes | MiB | Notes |
| --- | ---: | ---: | --- |
| `dist/TinyFlow.app` | 48,787,768 | 46.53 | Sum of regular file sizes; `du -sh` = `47M`; `du -sk` = 47,688 KiB (48,832,512 allocated bytes) |
| `dist/TinyFlow-0.2.0-macos-arm64.zip` | 39,308,826 | 37.49 | |
| `dist/TinyFlow-0.2.0-macos-arm64.dmg` | 40,256,818 | 38.39 | |
| `Contents/Resources/TinyFlow.icns` | 2,666,463 | 2.54 | |
| `Contents/Resources/en.bin` | 38,257,705 | 36.49 | Default English model |
| `Contents/Resources/silero_vad.onnx` | 2,204,103 | 2.10 | |
| `Contents/MacOS/TinyFlow` | 3,021,328 | 2.88 | |

## Transcription latency

Fixtures were generated with `say` + `afconvert -f WAVE -d LEI16@16000 -c 1`
(16 kHz mono 16-bit PCM WAV), 5 phrases of varying length:

0. "Hello, this is a quick dictation smoke test." (8 words)
1. "The quick brown fox jumps over the lazy dog." (9 words)
2. "Please remind me to call the dentist tomorrow morning at nine o'clock." (13 words)
3. "Open the settings window and check the microphone permissions." (10 words)
4. "TinyFlow transcribes speech entirely on this Mac without sending audio to a server, and it should remain accurate for both short notes and longer sentences." (24 words)

Measurement definitions:

- **Cold CLI**: fresh `TinyFlow --transcribe <wav>` process per run, wall time
  measured around fork/exec through exit. Includes process launch, WAV read,
  model load, and decode. 5 runs per fixture.
- **First call (in-process)**: fresh temporary harness linked against
  `native/asr.m` + `.build/tinyasr/libtinyasr.a`, first
  `tf_asr_transcribe_pcm` call on the fixture. Includes model load + VAD + decode,
  excludes process launch and WAV parsing (PCM converted in memory before timing).
- **Warm in-process**: the next 5 calls in the same harness process on the same
  PCM samples; model/VAD are cached in-process. 5 runs per fixture.
- **p50**: median; **p95**: nearest-rank (`ceil(0.95*n)`) over 5 runs.
- **Peak RSS**: `/usr/bin/time -l` maximum resident set size for one cold CLI run.

| Fixture | Cold CLI p50 (ms) | Cold CLI p95 (ms) | First in-process call (ms) | Warm p50 (ms) | Warm p95 (ms) | Cold CLI peak RSS (MiB) |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| 0 | 219.0 | 388.4 | 186.4 | 32.5 | 34.2 | 80.1 |
| 1 | 206.6 | 211.0 | 189.6 | 73.8 | 83.0 | 87.8 |
| 2 | 169.7 | 173.7 | 276.4 | 42.2 | 53.3 | 81.3 |
| 3 | 160.4 | 163.7 | 161.7 | 50.3 | 73.7 | 82.3 |
| 4 | 204.2 | 205.7 | 207.7 | 84.7 | 107.4 | 100.2 |

Raw warm-call times (ms) in call order 2..6:

- Fixture 0: 33.2, 34.2, 32.5, 30.9, 29.6
- Fixture 1: 83.0, 73.8, 77.0, 68.0, 70.8
- Fixture 2: 53.3, 49.3, 40.6, 42.2, 41.6
- Fixture 3: 73.7, 72.6, 50.3, 37.5, 38.4
- Fixture 4: 94.8, 107.4, 84.7, 81.6, 76.7

Fixture 0's cold p95 (388.4 ms) includes a first-run outlier; its other cold
runs were near the 219 ms p50. Warm calls show an initial stabilization over
the first one or two cached decodes on longer fixtures.

## Recognition accuracy (synthetic fixtures)

Default bundled English model (`Contents/Resources/en.bin`, language `en`,
no context/vocabulary), transcripts from the cold CLI runs.

Normalization: lowercase; replace every non-ASCII-alphanumeric character run
with a single space; strip/collapse whitespace. WER uses the resulting word
sequence. CER uses the same normalized text with spaces removed. Both use
standard Levenshtein edit distance.

| Fixture | WER | CER | Normalized hypothesis |
| --- | ---: | ---: | --- |
| 0 | 0.0% | 0.0% | hello this is a quick dictation smoke test |
| 1 | 0.0% | 0.0% | the quick brown fox jumps over the lazy dog |
| 2 | 7.7% | 7.0% | please remind me to call the dentist tomorrow morning at 9 o clock |
| 3 | 22.2% | 17.0% | open city s window and check the microphone permissions |
| 4 | 12.0% | 2.3% | tinaflow transcribes speech entirely on the smack without sending audio to a server and it should remain accurate for both short notes and longer sentences |
| **Overall** | **9.4%** | **5.2%** | 6 word edits / 64 ref words; 16 char edits / 310 ref chars |

Errors are dominated by TTS-specific artifacts ("nine" -> "9", "TinyFlow" ->
"TinaFlow", "Mac" -> "Smack", "settings" -> "City's"), which are useful as a
deterministic regression signal but are **not** a claim about real-world
dictation accuracy. Warm and CLI transcripts matched on all 5 fixtures.

## Limitations

- Synthetic `say` TTS only; no human microphone audio, accents, noise, or
  real-world WER claims.
- Single machine (Apple M1), single run of the benchmark; thermal/background
  load and cached filesystem state were not controlled.
- `blood test` results were cached (`executed=0 cached=9`), and `.build/tinyasr`
  was pre-populated; timings reflect a warm-cache checkout, not a cold build
  from an empty `.build`.
- Warm in-process timings exclude app UI, audio capture, resampling, and paste.
- Accuracy uses a simple ASCII normalization; it does not score punctuation,
  casing, or numerals formatting separately.

## Repeatability

Run `./scripts/benchmark.sh` from the repo root. It uses
`BLOOD_BIN` (default `~/.blood/bin/blood`), `BENCH_RUNS` (default 5), and
`BENCH_PHRASES` (default 5, max 5). It creates all fixtures, logs, the compiled
in-process harness, and transcript files in a `mktemp` directory, removes it
on exit, and does not modify source/resources/Info.plist/build scripts. It does
run `build.sh`, which refreshes existing `dist/` build artifacts.
