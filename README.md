# TinyFlow

TinyFlow is a tiny macOS menu-bar dictation app written in [Blood](https://blood-lang.org/) and powered by Telegram’s [TinyASR](https://huggingface.co/TelegramMessenger/TinyASR). The English model ships in the app. Audio and transcription stay on your Mac.

## Install

1. Download the macOS arm64 ZIP from [Releases](https://github.com/darshil-here/TinyFlow/releases/latest). TinyFlow requires Apple Silicon and macOS 15 or later.
2. Unzip it, move `TinyFlow.app` to Applications, and open it.
3. If macOS blocks the first launch, use **System Settings → Privacy & Security → Open Anyway** after trying to open the app. The release is ad hoc signed and lacks Apple notarization. [Apple’s instructions](https://support.apple.com/en-us/102445)

## Dictate

Press **Control + Shift + Space** to start and again to stop. You can also start and stop from the microphone icon in the menu bar. Grant microphone access on the first attempt. Recordings stop automatically after two minutes.

TinyFlow copies the transcript to the clipboard. To paste it automatically, enable auto-paste from the menu and grant Accessibility access. TinyFlow pastes only if the app you started dictating in is still active when the transcript is ready.

## Build from source

Install Blood 0.0.26 and the Xcode Command Line Tools on an Apple Silicon Mac. [Blood 0.0.26 release](https://github.com/anomalyco/blood/releases/tag/v0.0.26)

```sh
blood test
./scripts/build.sh
open dist/TinyFlow.app
```

The build fetches the pinned TinyASR code, model, and a project-local Rust toolchain. It produces an app bundle and ZIP in `dist/`. Blood drives the dictation state. A native bridge connects it to the macOS menu bar, permissions, audio capture, and clipboard.

TinyFlow is MIT licensed. The app bundle includes licenses for the [TinyASR engine and model](https://github.com/dkaraush/tinyasr) and the Blood runtime.
