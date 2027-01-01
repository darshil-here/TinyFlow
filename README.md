<img src="resources/TinyFlow_Icon.png" width="112" alt="TinyFlow">

# TinyFlow

A lightweight macOS menu-bar dictation app written in [Blood](https://blood-lang.org/) and powered by Telegram’s [TinyASR](https://huggingface.co/TelegramMessenger/TinyASR). **Hold Right Option (`⌥`)** to dictate, or **double-tap Right Option** to start and stop — speech is transcribed locally on your Mac with on-device speech models, and audio, transcripts, and optional app context never leave your device. Shortcuts and app preferences are customizable in Settings.

Maintained by [@darshil-here](https://github.com/darshil-here).

## Install

Requires an **Apple Silicon Mac (`arm64`) running macOS 15 or later**.

1. Download the latest `TinyFlow-<version>-macos-arm64.dmg` (or `.zip`) and `SHA256SUMS-<version>.txt` from [Releases](https://github.com/darshil-here/TinyFlow/releases/latest).
2. *(Optional)* Verify the download checksum:
   ```sh
   shasum -a 256 -c SHA256SUMS-<version>.txt
   ```
3. Drag **TinyFlow.app** into **Applications** (or unzip the archive and move it there), then open it. TinyFlow shows a Dock icon by default and stays available in the menu bar; you can turn the Dock icon off in **Settings → Application**.

### First launch: allow the app

Prebuilt releases are **ad-hoc signed** and not notarized with Apple. If macOS blocks the first launch:

1. Dismiss the warning after trying to open TinyFlow.
2. Open **System Settings → Privacy & Security**, scroll to **Security**, and click **Open Anyway** next to TinyFlow. ([Apple’s instructions](https://support.apple.com/en-us/102445))

### First-run setup

On first launch, **TinyFlow Setup** walks through six steps:

1. **Download the speech model** (required before dictating; defaults to the `en-ru-uk` pack for English, Russian, and Ukrainian, ~31.9 MiB).
2. **Connect your microphone** (required for dictation).
3. **Try dictation** in an isolated local practice field — this works with only the model and microphone, before any optional permission steps. After a successful practice transcript, TinyFlow offers **Auto-Paste** next.
4. **Set up Auto-Paste** (optional Accessibility permission).
5. **Set up Right Option** — hold to talk and double-tap to toggle (optional Input Monitoring permission).
6. **Start using TinyFlow**.

The model step cannot be skipped or continued until the selected model is installed. If you update from a version that bundled `en.bin`, TinyFlow migrates that model automatically on launch so you do not need to download it again. You can skip any optional step and revisit the guide anytime from **TinyFlow Settings → General → Open Setup…**. TinyFlow never triggers Input Monitoring or Accessibility prompts silently in the background.

Clicking the Dock icon or reopening the already-running app from Finder or Spotlight opens **TinyFlow Settings**. The menu bar icon is always available; the Dock icon is shown by default and can be turned off in **Settings → Application**. In **Settings**, **Launch at Login** is off by default and uses macOS Login Items to launch TinyFlow when you log in (if macOS requires approval, TinyFlow shows inline guidance). If more than one TinyFlow copy is running with the same bundle ID, Settings shows a warning to quit duplicates so shortcuts and paste do not fire twice.

In **Settings → Application**, the **Sounds** row shows the current summary (**Off** or **On · Classic keys · 50%**) and opens a popover with an enable switch, a **Style** picker (**Classic keys** or **Soft**), and a **Volume** slider (0–100%). Changes persist and apply immediately. Under **Updates**, choose the **Stable** or **Beta** update channel, then use **Check for Updates…** to check GitHub Releases manually; TinyFlow shows an inline result (up to date, an available version with an **Open Release Page** button, or an offline/API error) and never installs updates automatically. TinyFlow does not check for updates on its own.

**TinyFlow Settings** uses a sidebar with search (`⌘K`) and grouped cards for only the features that exist: **General**, **Audio**, **History**, **Cleanup**, and **Application**. Search matches setting rows across every page; selecting a result jumps to its page and highlights the row. The interface language is fixed to **English**.

**History** is local-only. Every delivered, non-practice dictation is saved to `~/Library/Application Support/TinyFlow/history.json` (atomic, schema-versioned, bounded to 200 entries) unless retention is **Off**. Practice transcripts are never saved. Open **Settings → History** to search transcripts and app names (case- and diacritic-insensitive), select a dictation to view its full text and metadata, **Copy** it, **Delete** it, or **Transcribe Again** from its saved recording using the current language/model. The toolbar **Retention** button opens options for **Retention** (**Off**, **1 day**, **7 days** default, **30 days**, **90 days**, or **Forever**), **Keep recordings** (off by default; stores raw 16 kHz mono Float32 audio locally in `Recordings/` for new dictations only), and **Clear History** with confirmation. Expired entries and their recordings are pruned on launch, on save, and immediately when retention changes; choosing **Off** or **Clear History** deletes all saved transcripts and recordings, and turning **Keep recordings** off deletes stored recordings immediately. Nothing in History is uploaded or sent over the network.

## Use it

- **Hold Right Option (`⌥`) alone**, speak, and release to transcribe. Pressing another key or modifier while holding it cancels the capture without transcribing.
- **Double-tap Right Option** to start dictation; double-tap again to stop and transcribe. In the default **Hold or double-tap** mode, a single accidental tap does nothing, and a second press held past the hold delay behaves as hold-to-talk.
- **Press `Esc` while starting or recording** to cancel the capture and return to Ready without transcribing. `Esc` is only intercepted while TinyFlow is actively starting/recording; it works normally in other apps while idle.
- **Customize shortcuts in Settings**:
  - **Dictation shortcut** — choose the key family (**Option**, **Fn**, **Command**, **Control**, **Shift**, or **Off**), side (**Left**, **Right**, or **Either**), and activation mode (**Hold**, **Double-tap**, or **Hold or double-tap**). The default is **Option + Right + Hold or double-tap** (Right Option). **Hold** only starts while the key is held (quick taps do nothing); **Double-tap** only toggles start/stop on a quick double-tap (holding does nothing); **Hold or double-tap** supports both. **Either** matches both left and right keys, **Fn** is a single key (side fixed to Either), and **Off** disables the modifier tap and Input Monitoring requirement. The General page shows a live keycap preview and accessible description of the active shortcut.
  - **Toggle shortcut** — optional global start/stop combo (for example `Control + Shift + Space`). It is **not set by default**. Recording a combo requires at least one of `⌃⌥⇧⌘` or a function key, so bare letters/space are never hijacked. Press `Esc` while recording to cancel. Uses a Carbon global hotkey and does **not** require Input Monitoring. If the combo is unavailable, TinyFlow reverts to the previous shortcut and shows inline feedback.
  - **Sound effects** — optional subtle system sounds for dictation start, stop/finish, cancel, and error, with **Classic keys** and **Soft** styles and a 0–100% volume slider in **Settings → Application → Sounds**. **Off by default**; when enabled, no sounds play on launch, model downloads, or Settings actions.
  - **Cleanup** — in **Settings → Cleanup**, **Clean up what I say** is on by default and applies to the final transcript only. It removes standalone filler words (`um`, `uh`, `er`, and similar) and immediate repeated words or phrases, converts spoken emails and links (`john dot doe at example dot com` → `john.doe@example.com`, `example dot com slash docs` → `example.com/docs`), formats numbers, decimals, and percentages conservatively (`fifty percent of 1000` → `50% of 1,000`), and tidies spacing and sentence capitalization. The live recording preview stays raw. Turn it off to deliver every transcript exactly as transcribed.
- **Recording pill**: the compact menu-bar pill shows a waveform with a subtle red listening accent while starting/recording, a blue spinner while transcribing, and a brief green checkmark (~1.2s) on success. While recording, the pill also widens to show a live local transcript preview (committed words brighter, tentative words dimmer) and keeps the latest speech visible when the text is long. The final pasted transcript still comes from full-context recognition after you stop. Copy-fallback outcomes still use the standard **Copied / Press ⌘V** banner, and microphone, empty-speech, recognition, and shortcut errors surface visibly. With Reduce Motion enabled, spinners and slide animations are replaced by static, instant state changes.
- **Audio settings** in **Settings → Audio**:
  - **Microphone** — choose **System Default** or a specific input device (saved by persistent UID). An explicitly selected microphone is always honored.
  - **Use the Mac's microphone instead of Bluetooth** *(on by default)* — when **Microphone** is **System Default** and the system default input is Bluetooth or Bluetooth LE, TinyFlow uses the built-in microphone if one with an input channel is available; otherwise it falls back to the default input.
  - **Turn off mic when not dictating** *(on by default)* — when on, TinyFlow releases the microphone between dictations. When off, TinyFlow keeps a warm audio engine and input tap ready so dictation starts instantly and discards audio while idle; the macOS microphone indicator stays on while it is warm. Turning this setting back on or quitting TinyFlow releases the microphone.
  - **While dictating** — choose **Do Nothing** *(default)*, **Mute** the default output device during dictation and restore its previous mute state on stop, cancel, error, or quit, or **Lower Volume** to 20% of the original default output volume and restore it afterward. If you change the output volume yourself during dictation, TinyFlow keeps your new value; if the output device is unavailable or lacks the property, TinyFlow leaves it untouched.
- **Menu bar icon**: click to access **Start / Stop Dictation**, **Copy Last Transcript**, **Settings…** (`⌘,`), and **Quit TinyFlow** (`⌘Q`).

Recordings stop automatically after **2 minutes**.

## Permissions

TinyFlow keeps each permission separate so you only grant what you use:

| Permission | Needed for | If not granted |
| --- | --- | --- |
| **Microphone** | Capturing your voice locally for transcription | Dictation cannot start |
| **Input Monitoring** | Detecting the configured dictation shortcut (default **Hold or double-tap Right Option**) with a listen-only event tap | Use the menu bar, an optional toggle shortcut, or set the dictation key to **Off** |
| **Accessibility** | Auto-pasting via simulated `⌘V` and verifying the focused text field | Transcript stays on your clipboard for manual `⌘V` |

New and existing installs default to **Option + Right + Hold or double-tap** (Right Option) as the dictation shortcut, with **Auto-paste** on, independently of macOS grant state. Existing saved dictation-key and double-tap preferences migrate to the new family/side/mode prefs. Choosing **Off** for the dictation shortcut disables the modifier tap and its Input Monitoring requirement. The optional toggle shortcut is unset by default and never requires Input Monitoring.

## Languages & local models

TinyFlow bundles `silero_vad.onnx` for voice activity detection but does not bundle the TinyASR speech weights, keeping the app download small. On first launch, **TinyFlow Setup** downloads the default `en-ru-uk` pack (**English**, **Russian**, and **Ukrainian**, ~31.9 MiB compressed). Once installed, those languages work fully offline.

From **Setup** or **Settings**, you can download all **37 verified packs** (**94 language and script entries**, ~28.7–37.9 MiB compressed each) from the pinned [TelegramMessenger/TinyASR](https://huggingface.co/TelegramMessenger/TinyASR) revision. Downloads are verified by exact byte count and SHA-256 checksum, unpacked atomically, and stored locally in `~/Library/Application Support/TinyFlow/Models/` with content-addressed filenames. Existing downloaded packs remain in place across app updates, and a legacy bundled `en.bin` from an older app copy (including one in the Trash or `~/Library/Application Support/TinyFlow/Models/en.bin`) is migrated automatically when its size and SHA-256 match the pinned `en-ru-uk` pack.

The app never bundles a speech model in `Contents/Resources`. If the active language's model is missing, dictation is blocked with a prompt to download it, and **TinyFlow Setup** opens at the model step.

<details>
<summary>All 37 supported TinyASR packs (94 language & script entries)</summary>

- `en-ru-uk` (31.9 MiB): English, Russian, Ukrainian *(default first-run download)*
- `am` (35.0 MiB): Amharic
- `ar` (29.8 MiB): Arabic (Standard), Egyptian, Levantine, Gulf, Iraqi, Moroccan, Algerian, Tunisian, Libyan, Sudanese, Yemeni, Mauritanian
- `be` (35.1 MiB): Belarusian
- `bg-sr-hr-bs-sl-mk` (35.1 MiB): Bulgarian, Serbian (Cyrillic), Serbian (Latin), Croatian, Bosnian, Slovenian, Macedonian
- `bn` (34.2 MiB): Bengali
- `el` (34.2 MiB): Greek
- `en-es-it-pt` (30.7 MiB): Spanish, Italian, Portuguese
- `en-km` (28.7 MiB): Khmer
- `fa` (34.2 MiB): Persian
- `fr-de` (30.8 MiB): French, German
- `gu-bn-pa-si-or-as` (36.5 MiB): Gujarati, Punjabi, Sinhala, Odia, Assamese
- `he` (36.0 MiB): Hebrew
- `hi-mr-ur` (30.4 MiB): Hindi, Hindi (Devanagari), Marathi, Marathi (Devanagari), Urdu
- `hu-fi-et` (36.0 MiB): Hungarian, Finnish, Estonian
- `id-ms` (29.9 MiB): Indonesian, Malay
- `ja` (37.0 MiB): Japanese (Kanji and Kana), Hiragana, Katakana
- `ka-hy` (35.1 MiB): Georgian, Armenian
- `kk-ky` (36.0 MiB): Kazakh, Kyrgyz
- `ko` (36.0 MiB): Korean
- `ku` (35.1 MiB): Kurdish (Kurmanji), Kurdish (Sorani)
- `lt-lv` (35.1 MiB): Lithuanian, Latvian
- `mn` (35.0 MiB): Mongolian
- `my` (34.2 MiB): Burmese
- `nl-sv-no-da-is-af` (36.5 MiB): Dutch, Swedish, Norwegian (Bokmål), Norwegian (Nynorsk), Danish, Icelandic, Afrikaans
- `pl-cs-sk` (30.3 MiB): Polish, Czech, Slovak
- `ro-sq` (35.1 MiB): Romanian, Albanian
- `ta-te-kn-ml` (37.0 MiB): Tamil, Telugu, Kannada, Malayalam
- `tg` (35.0 MiB): Tajik
- `th-lo` (35.1 MiB): Thai, Lao
- `tk` (35.1 MiB): Turkmen
- `tr-az` (29.9 MiB): Turkish, Azerbaijani
- `tt-ba` (36.0 MiB): Tatar, Bashkir
- `uz` (32.6 MiB): Uzbek (Latin), Uzbek (Mixed), Uzbek (Cyrillic)
- `vi` (35.1 MiB): Vietnamese
- `yue` (37.9 MiB): Cantonese
- `zh` (35.5 MiB): Chinese (Simplified), Chinese (Traditional)

Source catalog: [`resources/TinyASR-languages.json`](resources/TinyASR-languages.json).

</details>

## Local features

- **Optional sound feedback**: an off-by-default **Sounds** control in **Settings → Application** opens a popover with an enable switch, **Classic keys**/**Soft** style, and a live 0–100% volume slider. Each style maps dictation start, stop/finish, cancel, and error to distinct macOS system sounds with the chosen volume, without bundling audio assets or playing on unrelated app actions.
- **Manual update check**: **Settings → Application → Updates** lets you pick the **Stable** or **Beta** channel and run **Check for Updates…**, which requests the GitHub Releases API only when clicked, compares release tags with the app version, and shows an inline result with a link to the release page. No automatic checks and no automatic installation; dictation remains fully offline.
- **Clipboard-first auto-paste**: TinyFlow writes every transcript to the clipboard first. It sends `⌘V` only when Auto-Paste is enabled, event-posting access is granted, the target app is still frontmost, the focused field has not changed (when Accessibility trust allows checking), and neither secure input nor a password field is active. Otherwise it keeps the transcript on the clipboard and shows a visible **Copied — press ⌘V** overlay with the reason (also shown in menu status and Settings). When macOS permits pasteboard access without prompting, TinyFlow snapshots and restores the previous clipboard afterward; if TinyFlow still owns the clipboard on quit, it restores it before exiting. Use **Copy Last Transcript** in the menu or the **Copy Last** button beside **Start Dictation** in Settings to copy the most recent transcript again.
- **Local audio & performance**: captures 16 kHz mono audio in memory using your chosen input device (saved by persistent UID), starts loading the selected model in the background as soon as recording begins so it is warm when you release, decodes on up to 4 Apple Silicon performance cores with 300 ms zero-padding (so short replies like “Yes.” or “No.” are kept without a minimum-length filter), and unloads the idle model after 3 minutes. If the microphone is disconnected, the Mac lid is closed, or the input device stalls, capture ends with a microphone error instead of waiting indefinitely.

## Troubleshooting

- **Right Option does not trigger**: allow **Input Monitoring** for this exact TinyFlow app, or choose a different dictation key in **Settings**. After granting Input Monitoring, quit and reopen TinyFlow once so macOS applies the grant.
- **`Fn` opens Emoji, switches input source, or starts Apple Dictation** *(only if you configured `Fn (Globe)` as the dictation key)*: open **System Settings → Keyboard** and set **Press Fn/Globe key to** to **Do Nothing**.
- **Permission toggles appear ON after an update or rebuild, but Input Monitoring or Auto-Paste stays blocked**: ad-hoc signed builds (`codesign --sign -`) use a `cdhash`-only designated requirement. Each rebuild changes that hash, so older System Settings entries can stay **ON** while failing code-requirement validation (`errSecCSReqFailed`, `-67050` — see Apple’s [TN3127](https://developer.apple.com/documentation/technotes/tn3127-inside-code-signing-requirements)).
  1. Open **System Settings → Privacy & Security → Input Monitoring** and/or **Accessibility**.
  2. Remove the stale **TinyFlow** entry (leave **Microphone** alone if it already works).
  3. Click **+**, add the exact running `TinyFlow.app` (use **Reveal TinyFlow in Finder** in Settings/Setup, or `⌘⇧G` in the picker), and turn the toggle **on**.
  4. Quit and reopen TinyFlow.
- **Configured toggle shortcut unavailable**: another app may already have registered that combo. Record a different combo in **Settings**, use the configured dictation key, or use the menu bar.
- **Shortcuts or paste fire twice / duplicate copies**: quit extra TinyFlow copies (for example one in Applications and another in Downloads). **Settings** warns when another instance with the same bundle ID is running, and **Copy Diagnostics** lists duplicate instances.
- **Microphone disconnected, lid closed, or no audio captured**: confirm Microphone access is allowed, check the microphone connection, reopen the Mac lid if it was closed, and choose another input in **Settings**. TinyFlow ends capture with a microphone error if no audio frames arrive for about 2 seconds or if stopping produces zero samples, so the next dictation attempt can start cleanly.
- **No speech detected**: the microphone worked, but the local model did not hear speech. Check the selected input in **Settings** and try again; short replies such as “Yes.” are supported.
- **Transcript was copied instead of pasted**: look for **Copied — press ⌘V** and press `⌘V` yourself. The reason appears in the overlay, menu status, and Settings (for example auto-paste is off, Accessibility is blocked, secure input is active, or focus changed). Choose **Copy Last Transcript** from the menu or **Copy Last** in Settings to copy it again. If another app changed the clipboard first, TinyFlow leaves the newer clipboard in place.
- **Uninstall**: quit TinyFlow from its menu, drag **TinyFlow.app** from Applications to the Trash, and optionally remove downloaded packs in `~/Library/Application Support/TinyFlow/Models/` and its entries in **System Settings → Privacy & Security**.

<details>
<summary>Read-only diagnostics for identifying the running build & TCC mismatches</summary>

You can also choose **Copy Diagnostics** from the more-options menu (`…`) in **TinyFlow Settings**, or run these read-only checks in Terminal:

```sh
ps -ax -o pid,lstart,command | grep 'TinyFlow.app/Contents/MacOS/TinyFlow' | grep -v grep
lsof -p <PID> | grep 'TinyFlow.app/Contents/MacOS/TinyFlow'
/Applications/TinyFlow.app/Contents/MacOS/TinyFlow --version
codesign -dvvv --requirements - /Applications/TinyFlow.app
log show --last 5m --predicate 'process == "tccd" AND eventMessage CONTAINS "TinyFlow"' --style compact
```

</details>

## Build from source

Requirements: an Apple Silicon Mac running macOS 15+, Xcode Command Line Tools, and [Blood 0.0.26](https://github.com/anomalyco/blood/releases/tag/v0.0.26).

```sh
blood test
./scripts/build.sh
./scripts/smoke.sh
open dist/TinyFlow.app
```

`./scripts/build.sh` fetches and SHA-256-verifies the pinned TinyASR source, the bundled VAD model (`silero_vad.onnx`), the `en.bin` test fixture/cache (not packaged into the app), and an isolated Rust toolchain into `.build/tinyasr`, compiles the Blood static library and `native/*.m` + `native/main.c` for `arm64` (macOS 15.0+), embeds the catalog and license notices, signs the bundle, and writes:

- `dist/TinyFlow.app`
- `dist/TinyFlow-<version>-macos-arm64.dmg`
- `dist/TinyFlow-<version>-macos-arm64.zip`
- `dist/SHA256SUMS-<version>.txt`

The app icon is generated with `sips`/`iconutil` and losslessly recompressed by `scripts/optimize-icns.py` (Python 3 standard library only), which strips unnecessary PNG metadata and verifies that every representation decodes to identical RGBA pixels before the build continues.

### Local stable signing (optional)

To preserve TCC grants across your own rebuilds, sign with a certificate in your Keychain:

```sh
TINYFLOW_CODESIGN_IDENTITY="Your Certificate Name" ./scripts/build.sh
```

Distribution without Gatekeeper warnings still requires an Apple Developer ID certificate and notarization.

### CLI & smoke tests

The built binary also supports headless diagnostics and transcription:

```sh
dist/TinyFlow.app/Contents/MacOS/TinyFlow --version
dist/TinyFlow.app/Contents/MacOS/TinyFlow --transcribe path/to/16khz-mono-pcm16.wav
dist/TinyFlow.app/Contents/MacOS/TinyFlow --transcribe path/to/16khz-mono-pcm16.wav --model .build/tinyasr/en.bin
```

`--transcribe` uses the installed model for English in `~/Library/Application Support/TinyFlow/Models/` by default, or an explicit `--model <path>` file (for example the cached `.build/tinyasr/en.bin` test fixture). The app bundle includes `silero_vad.onnx` but no `en.bin`.

`./scripts/smoke.sh` runs permission-free checks against the built bundle: `Info.plist` / `CFBundleIdentifier` / `--version` consistency, `arm64` architecture, strict signature check, app and menu-bar icon validation, bundled VAD/catalog/license notices, a regression guard that `en.bin` is not bundled, checksums (when present), CLI speech/silence/error checks using the cached test model, and 14 native unit/regression tests (`auto-paste.c`, `fn-gesture.c`, `shortcuts.m`, `fn-tap.m`, `audio-route.m`, `permissions.m`, `settings-prefs.m`, `settings-shell.m`, `permissions-paste.m`, `fn-bubble-ui.m`, `fn-bubble-lifecycle.m`, `models.m`, `asr-preload.m`, and `asr-stream.m`). Physical modifier holds, live Carbon shortcut conflicts, and live synthetic `⌘V` pasting into external apps are not automated by `smoke.sh`.

`./scripts/benchmark-asr-teardown.sh` reproduces the discarded-preview teardown benchmark on Apple Silicon using the cached TinyASR model (default `.build/tinyasr`, override with `TINYFLOW_ASR_CACHE` or `TINYFLOW_TEST_MODEL`): it compares finish+free vs free-only teardown medians for short speech, longer speech, and silence, reports separate teardown and total timings, and verifies the final full-context transcript is identical across both modes.

### CI & releases

- **CI** (`.github/workflows/ci.yml`) runs on pushes, pull requests, and manual `workflow_dispatch` on `macos-15` (`arm64`) with read-only permissions. It installs/verifies Blood 0.0.26 via `scripts/ci-install-blood.sh`, restores cached `~/.blood` and `.build/tinyasr` dependencies (keyed on the Blood version and `scripts/fetch-tinyasr.sh`), runs `BLOOD_NO_VERDICT_CACHE=1 blood test`, `./scripts/build.sh`, `./scripts/smoke.sh`, and `scripts/release-check.sh`, then uploads the ZIP, DMG, and versioned checksum file as workflow artifacts.
- **Release** (`.github/workflows/release.yml`) runs the same build, test, smoke, and release checks on `macos-15` (`arm64`). Pushing a `v*` tag publishes a GitHub Release with the ZIP, DMG, `SHA256SUMS-<version>.txt`, and a stable `SHA256SUMS.txt` copy using `gh`; the tag must be `vX.Y.Z` and match `CFBundleShortVersionString` in `resources/Info.plist` and the built `--version` output. Running the workflow manually (`workflow_dispatch`) is a dry run that builds and verifies artifacts without publishing.
- **Releasing**: after approval, update `resources/Info.plist` and `RELEASE_NOTES.md`, commit, then push a tag (`git tag vX.Y.Z && git push origin vX.Y.Z`). `scripts/ci-install-blood.sh` and `scripts/release-check.sh` can also be run locally.

## Architecture

- **Blood** ([`tinyflow.blood`](tinyflow.blood)): deterministic dictation state machine and FFI action ordering.
- **Native C / Objective-C** ([`native/main.c`](native/main.c), `native/*.m`): macOS AppKit UI, audio capture, configurable listen-only modifier tap with hold/double-tap, optional Carbon toggle hotkey, temporary `Esc` cancel hotkey, Accessibility/pasteboard delivery, model downloads, the sidebar Settings window, and TinyASR bridge. Live preview uses TinyASR’s streaming session API on the serial recognition queue with the same cached model/VAD and idle-eviction rules as final transcription; capture chunks are copied off the audio thread, preview updates are throttled and generation-guarded, and the stream is discarded/freed before the unchanged full-context `tf_asr_transcribe_pcm()` path runs on stop.

## Credits & license

TinyFlow’s original code and documentation are **MIT** licensed — see [LICENSE](LICENSE).

Third-party components and notices are listed in [NOTICE](NOTICE) and packaged in `TinyFlow.app/Contents/Resources/licenses/`. TinyASR language models are downloaded on demand from the pinned model revision:

- [TinyASR](https://github.com/dkaraush/tinyasr) inference library and [model distribution](https://huggingface.co/TelegramMessenger/TinyASR) (Apache 2.0; training corpus noted on the [YODAS v3 dataset card](https://huggingface.co/datasets/espnet/yodas3))
- [Silero VAD](https://github.com/snakers4/silero-vad) (MIT)
- [Blood](https://github.com/anomalyco/blood/releases/tag/v0.0.26) runtime (MIT)
- Rust standard library notices (`Rust-MIT.txt`, `LLVM-exception.txt`, `Unicode-3.0.txt`, `Rust-COPYRIGHT-library.html`)
