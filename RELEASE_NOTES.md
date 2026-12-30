# TinyFlow v0.2.0

Local, offline macOS menu-bar dictation powered by [Blood 0.0.26](https://github.com/anomalyco/blood/releases/tag/v0.0.26) and [TinyASR](https://huggingface.co/TelegramMessenger/TinyASR).

**Target:** Apple Silicon (`arm64`) · **Minimum OS:** macOS 15.0 · **Build:** `0.2.0 (6)` · **Bundle ID:** `io.github.darshil-here.TinyFlow`

## What’s new since v0.1.0

### Dictation & shortcuts
- **Hold Fn (Globe) to dictate**: listen-only global event tap lets you hold `Fn` alone to speak and release to transcribe. Pressing another key or modifier while holding `Fn` cancels capture without interfering with normal `Fn` shortcuts.
- **Fallback shortcut preserved**: `Control + Shift + Space` (`⌃⇧Space`) toggles dictation anywhere without requiring Input Monitoring.
- **Expanded state machine**: added `HoldStart`, `HoldEnd`, and `Cancel` transitions in `tinyflow.blood` alongside menu-bar start/stop controls and a 2-minute recording cap.
- **Floating listening indicator**: live waveform feedback with Reduce Motion support during recording and transcribing.

### Setup, Settings & permissions
- **5-step first-run Setup guide** (**TinyFlow Setup**): walks through Microphone, Hold Fn (Input Monitoring), Auto-Paste (Accessibility), an isolated local practice field, and completion summary. Reopen anytime from **TinyFlow Settings → Practice**.
- **Independent permission controls**: **Hold Fn** and **Auto-paste** default to on separately from macOS grant state; turning either off is saved and respected even when granted. TinyFlow never triggers Input Monitoring or Accessibility prompts silently in the background.
- **Repair & diagnostics helpers**: **Reveal TinyFlow in Finder**, troubleshooting disclosures for stale ad-hoc TCC grants, and **Copy Diagnostics** in the Settings more-options menu (`…`).

### Languages & local models
- **Bundled offline pack**: `en-ru-uk` (`en.bin`) and `silero_vad.onnx` ship inside the app bundle for **English**, **Russian**, and **Ukrainian** immediately offline.
- **On-demand model catalog**: choose from **37 verified TinyASR packs** (**94 language and script entries** total) in `resources/TinyASR-languages.json`. Optional packs (~28.7–37.9 MiB compressed) download from the pinned Hugging Face revision, verify exact byte count and SHA-256 checksum, and unpack locally into `~/Library/Application Support/TinyFlow/Models/`.
- **Idle memory & padding**: decoding uses up to 4 Apple Silicon performance cores, 300 ms start/end zero-padding to avoid clipped utterances, and automatic model eviction after 3 minutes idle.

### Auto-paste & clipboard safety
- **Clipboard-first delivery**: transcripts are always copied to the clipboard first, with explicit fallback status messages when pasting is skipped (auto-paste off, missing permission, event-posting mismatch, target app changed, TinyFlow frontmost, secure input/password field, or focus changed/unverified).
- **Safe clipboard restore**: when macOS allows pasteboard access without prompting, TinyFlow snapshots and restores the previous clipboard after auto-paste.

### Personal Vocabulary & opt-in context
- **Personal Vocabulary**: up to 200 local entries (per language or all languages) for preferred term hints and exact word/phrase replacements. Optional **Review Corrections** edit learning runs in memory and is **off by default**.
- **Coding & Agent Context** *(opt-in)*: local term hints while a selected coding or terminal app is frontmost (**Antigravity**, **Antigravity IDE**, **Visual Studio Code**, **Zed**, **Ghostty**, **Terminal**). No prompt submission, config writes, hooks, or audio sharing.

### Packaging & CLI
- **Drag-to-Applications DMG + ZIP**: `scripts/build.sh` now builds both `TinyFlow-0.2.0-macos-arm64.dmg` and `TinyFlow-0.2.0-macos-arm64.zip` alongside `SHA256SUMS-0.2.0.txt`, while preserving older versioned artifacts.
- **App & menu-bar icons**: added `TinyFlow.icns` (10 representations up to 1024×1024 `@2x`) and shaded `22×22` / `44×44` menu-bar artwork.
- **CLI utilities**: added `--version` (prints version, build, bundle ID, and resolved executable path) and `--transcribe <wav>` (16 kHz mono signed 16-bit PCM WAV).

## Install & verify

Download the release assets:
- `TinyFlow-0.2.0-macos-arm64.dmg`
- `TinyFlow-0.2.0-macos-arm64.zip`
- `SHA256SUMS-0.2.0.txt`

Optional checksum verification:
```sh
shasum -a 256 -c SHA256SUMS-0.2.0.txt
```

1. Drag **TinyFlow.app** into **Applications** (or unzip and move it there).
2. Because releases are **ad-hoc signed** and not notarized, if macOS blocks first launch, try opening once and choose **System Settings → Privacy & Security → Open Anyway**.
3. If upgrading from v0.1.0 and **Input Monitoring** or **Accessibility** toggles look on while Fn or Auto-Paste stays blocked, remove the old **TinyFlow** entry, re-add the new `TinyFlow.app`, and relaunch.

## Automated checks covered in this release

- **Blood unit tests (`blood test`)**: 9 state-machine tests in `tinyflow_tests.blood`.
- **Permission-free smoke test (`./scripts/smoke.sh`)**: verifies `Info.plist`, `CFBundleIdentifier`, `--version` output, `arm64` architecture, strict codesign, `TinyFlow.icns` and menu-bar icon metadata, bundled models/licenses, checksums (when present), CLI `--transcribe` on synthetic speech + 1-second silence + error handling, and 8 native tests (`auto-paste.c`, `fn-gesture.c`, `fn-tap.m`, `audio-route.m`, `permissions.m`, `permissions-paste.m`, `fn-bubble-ui.m`, and `fn-bubble-lifecycle.m`).
- **Model catalog test (`tests/models.m`)**: separate test harness (not invoked by `smoke.sh`) for validating the language catalog and optional pack downloads.

## Known limitations & manual verification

- **Not Apple notarized**: prebuilt binaries use ad-hoc signing (`codesign --sign -`). Gatekeeper requires **Open Anyway** on first launch, and rebuilds/upgrades change the `cdhash` designated requirement, which can require removing and re-adding TCC entries.
- **Platform support**: Apple Silicon (`arm64`) and macOS 15+ only; no Intel build.
- **Unautomated live desktop checks**: `scripts/smoke.sh` does **not** exercise physical `Fn` hold gestures or live synthetic `⌘V` auto-paste into external user apps. To verify manually after install: close **TinyFlow Setup**, click inside a plain-text **TextEdit** document, dictate with **Hold Fn** or `⌃⇧Space`, and confirm direct paste (with Accessibility granted) or clipboard fallback (`⌘V`).
- **Language downloads**: only `en-ru-uk` ships inside the app bundle; the remaining 36 packs require an internet connection once per pack.
- **Capture & updates**: recordings are capped at 2 minutes, and there is no built-in auto-updater (install new versions from GitHub Releases).

## License & attributions

TinyFlow’s original code and documentation are **MIT** licensed (`LICENSE`). Bundled third-party notices for **TinyASR** (Apache 2.0), **Silero VAD** (MIT), **Blood** (MIT), and the **Rust standard library** ship inside `TinyFlow.app/Contents/Resources/NOTICE` and `Contents/Resources/licenses/`.
