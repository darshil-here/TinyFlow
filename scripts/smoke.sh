#!/bin/bash
set -euo pipefail

# Permission-free end-to-end TinyASR CLI smoke test using a built TinyFlow.app bundle.
# Usage: scripts/smoke.sh [path/to/TinyFlow.app]

root="$(cd "$(dirname "$0")/.." && pwd)"
app="${1:-$root/dist/TinyFlow.app}"
contents="$app/Contents"
bin="$contents/MacOS/TinyFlow"
resources="$contents/Resources"

if [[ "$(uname -sm)" != 'Darwin arm64' ]]; then
    echo 'TinyFlow smoke test runs on Apple Silicon Macs.' >&2
    exit 1
fi

for cmd in lipo plutil codesign iconutil sips say afconvert perl shasum xcrun; do
    if ! command -v "$cmd" >/dev/null 2>&1; then
        echo "Required command not found: $cmd" >&2
        exit 1
    fi
done

if [[ ! -x "$bin" ]]; then
    echo "TinyFlow binary not found or not executable: $bin" >&2
    exit 1
fi

tmp="$(mktemp -d "${TMPDIR:-/tmp}/tinyflow-smoke.XXXXXX")"
cleanup() {
    rm -rf -- "$tmp"
}
trap cleanup EXIT

echo "Checking bundle metadata, version, architecture, signature, icon, and notices..."
plutil -lint "$contents/Info.plist" >/dev/null
bundle_id="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$contents/Info.plist")"
version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$contents/Info.plist")"
build_version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$contents/Info.plist")"
if [[ "$bundle_id" != 'io.github.darshil-here.TinyFlow' ]]; then
    echo "FAIL: unexpected CFBundleIdentifier: $bundle_id" >&2
    exit 1
fi
if [[ -z "$version" || -z "$build_version" ]]; then
    echo "FAIL: empty CFBundleShortVersionString or CFBundleVersion." >&2
    exit 1
fi

arch_info="$(lipo -archs "$bin")"
if [[ "$arch_info" != 'arm64' ]]; then
    echo "FAIL: expected arm64 binary, got: $arch_info" >&2
    exit 1
fi
codesign --verify --strict "$app"

real_bin="$(/usr/bin/perl -MCwd=realpath -e 'print realpath($ARGV[0])' "$bin")"
version_out="$("$bin" --version)"
printf '%s\n' "$version_out" | sed 's/^/  /'
if ! printf '%s\n' "$version_out" | grep -Fxq "TinyFlow $version ($build_version)"; then
    echo "FAIL: --version did not match Info.plist version $version ($build_version)." >&2
    exit 1
fi
if ! printf '%s\n' "$version_out" | grep -Fxq "bundle_identifier=$bundle_id"; then
    echo "FAIL: --version did not match CFBundleIdentifier=$bundle_id." >&2
    exit 1
fi
if ! printf '%s\n' "$version_out" | grep -Fxq "executable=$real_bin"; then
    echo "FAIL: --version did not match executable=$real_bin." >&2
    exit 1
fi
bin_sha="$(shasum -a 256 "$bin" | awk '{print $1}')"
bin_ino="$(stat -f '%i' "$bin")"
echo "  binary sha256=$bin_sha inode=$bin_ino"
codesign -dvvv --requirements - "$app" 2>&1 | grep -E '^(CDHash|Signature|TeamIdentifier|# designated)' | sed 's/^/  /' || true

icon_file="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIconFile' "$contents/Info.plist")"
if [[ -z "$icon_file" ]]; then
    echo "FAIL: CFBundleIconFile is empty." >&2
    exit 1
fi
if [[ "$icon_file" != *.icns ]]; then
    icon_file="$icon_file.icns"
fi
if [[ ! -s "$resources/$icon_file" ]]; then
    echo "FAIL: missing or empty bundled app icon: $resources/$icon_file" >&2
    exit 1
fi
icon_bytes="$(stat -f '%z' "$resources/$icon_file")"
# Regression guard: the bundled icon must stay smaller than the unoptimized
# iconutil output for the 1024x1024 source icon (2,666,463 bytes).
if [[ "$icon_bytes" -ge 2666463 ]]; then
    echo "FAIL: bundled $icon_file is not optimized ($icon_bytes bytes >= 2666463)." >&2
    exit 1
fi
iconset_check="$tmp/check.iconset"
iconutil --convert iconset "$resources/$icon_file" -o "$iconset_check"
for rep in \
    icon_16x16.png icon_16x16@2x.png \
    icon_32x32.png icon_32x32@2x.png \
    icon_128x128.png icon_128x128@2x.png \
    icon_256x256.png icon_256x256@2x.png \
    icon_512x512.png icon_512x512@2x.png
do
    if [[ ! -s "$iconset_check/$rep" ]]; then
        echo "FAIL: bundled $icon_file missing representation: $rep" >&2
        exit 1
    fi
done
icon_w="$(sips -g pixelWidth "$iconset_check/icon_512x512@2x.png" | awk '/pixelWidth/{print $2}')"
icon_h="$(sips -g pixelHeight "$iconset_check/icon_512x512@2x.png" | awk '/pixelHeight/{print $2}')"
if [[ "$icon_w" != '1024' || "$icon_h" != '1024' ]]; then
    echo "FAIL: expected 1024x1024 icon_512x512@2x.png, got ${icon_w}x${icon_h}." >&2
    exit 1
fi
echo "  bundled icon validated: $icon_file (10 reps, 1024x1024 @2x)"

for mb_spec in "TinyFlowMenuBarIcon.png:22" "TinyFlowMenuBarIcon@2x.png:44"; do
    mb_name="${mb_spec%%:*}"
    mb_dim="${mb_spec##*:}"
    mb_path="$resources/$mb_name"
    if [[ ! -s "$mb_path" ]]; then
        echo "FAIL: missing or empty menu bar icon: $mb_path" >&2
        exit 1
    fi
    mb_w="$(sips -g pixelWidth "$mb_path" | awk '/pixelWidth/{print $2}')"
    mb_h="$(sips -g pixelHeight "$mb_path" | awk '/pixelHeight/{print $2}')"
    mb_a="$(sips -g hasAlpha "$mb_path" | awk '/hasAlpha/{print $2}')"
    if [[ "$mb_w" != "$mb_dim" || "$mb_h" != "$mb_dim" || "$mb_a" != 'yes' ]]; then
        echo "FAIL: unexpected $mb_name metadata: ${mb_w}x${mb_h} hasAlpha=$mb_a (expected ${mb_dim}x${mb_dim} hasAlpha=yes)." >&2
        exit 1
    fi
done
echo "  bundled menu bar icon validated: TinyFlowMenuBarIcon.png (22x22) & @2x (44x44)"

for required in \
    "$resources/silero_vad.onnx" \
    "$resources/TinyASR-languages.json" \
    "$resources/LICENSE" \
    "$resources/NOTICE" \
    "$resources/licenses/Blood.txt" \
    "$resources/licenses/TinyASR.txt" \
    "$resources/licenses/Silero-VAD.txt" \
    "$resources/licenses/Rust-MIT.txt" \
    "$resources/licenses/LLVM-exception.txt" \
    "$resources/licenses/Unicode-3.0.txt" \
    "$resources/licenses/Rust-COPYRIGHT-library.html"
do
    if [[ ! -s "$required" ]]; then
        echo "FAIL: missing or empty bundled file: $required" >&2
        exit 1
    fi
done
if [[ -e "$resources/en.bin" || -L "$resources/en.bin" ]]; then
    echo "FAIL: TinyASR model en.bin must not be bundled in the app." >&2
    exit 1
fi

echo "Checking Personal Vocabulary removal..."
if [[ -e "$root/native/vocabulary.m" ]]; then
    echo "FAIL: native/vocabulary.m must not exist." >&2
    exit 1
fi
if grep -R -n -E 'tf_show_vocabulary|tf_vocabulary_settings_view|tf_vocabulary_context|tf_vocabulary_apply|tf_vocabulary_record_transcript|openVocabulary|Personal Vocabulary' \
    "$root/native" "$root/include" "$root/tests" \
    --include='*.m' --include='*.h' --include='*.c' 2>/dev/null; then
    echo "FAIL: dead Personal Vocabulary references remain in source or tests." >&2
    exit 1
fi

echo "Checking Integrations removal..."
if [[ -e "$root/native/agents.m" || -e "$root/native/settings_integrations.m" ]]; then
    echo "FAIL: removed Integrations source files must not exist." >&2
    exit 1
fi
if grep -R -n -E 'tf_agent_context|tf_agent_settings_view|tf_settings_integrations_page|Coding & Agent Context' \
    "$root/native" "$root/include" "$root/tests" \
    --include='*.m' --include='*.h' --include='*.c' 2>/dev/null; then
    echo "FAIL: dead Integrations references remain in source or tests." >&2
    exit 1
fi

model="${TINYFLOW_TEST_MODEL:-$root/.build/tinyasr/en.bin}"
if [[ ! -s "$model" ]]; then
    echo "FAIL: cached test model not found: $model (run scripts/fetch-tinyasr.sh .build/tinyasr)" >&2
    exit 1
fi

echo "Generating synthetic speech WAV via say + afconvert..."
say -o "$tmp/speech.aiff" "Hello, this is a quick dictation smoke test."
afconvert -f WAVE -d LEI16@16000 -c 1 "$tmp/speech.aiff" "$tmp/speech.wav"

echo "Generating 1s silence WAV (16 kHz mono 16-bit PCM)..."
/usr/bin/perl -e '
    my $rate = 16000;
    my $channels = 1;
    my $bits = 16;
    my $frames = $rate;
    my $bytes_per_sample = $bits / 8;
    my $data_size = $frames * $channels * $bytes_per_sample;
    my $byte_rate = $rate * $channels * $bytes_per_sample;
    my $block_align = $channels * $bytes_per_sample;
    print pack("A4VA4A4VvvVVvvA4V",
        "RIFF", 36 + $data_size, "WAVE",
        "fmt ", 16, 1, $channels, $rate, $byte_rate, $block_align, $bits,
        "data", $data_size);
    print "\0" x $data_size;
' > "$tmp/silence.wav"

if ! "$bin" --help | grep -q -- '--model'; then
    echo "FAIL: --help must document the optional --model flag." >&2
    exit 1
fi

echo "Running CLI transcription on synthetic speech using cached model..."
speech_out="$("$bin" --transcribe "$tmp/speech.wav" --model "$model")"
echo "  speech output: $speech_out"
if [[ -z "$speech_out" ]]; then
    echo "FAIL: expected non-empty transcript for synthetic speech." >&2
    exit 1
fi
speech_lc="$(printf '%s' "$speech_out" | tr '[:upper:]' '[:lower:]')"
if [[ "$speech_lc" != *hello* ]] || { [[ "$speech_lc" != *smoke* ]] && [[ "$speech_lc" != *test* ]]; }; then
    echo "FAIL: transcript did not contain expected words (hello + smoke/test): $speech_out" >&2
    exit 1
fi

echo "Generating short one-word utterance WAV via say + afconvert..."
say -o "$tmp/yes.aiff" "Yes."
afconvert -f WAVE -d LEI16@16000 -c 1 "$tmp/yes.aiff" "$tmp/yes.wav"
echo "Running CLI transcription on short one-word utterance..."
yes_out="$("$bin" --transcribe "$tmp/yes.wav" --model "$model")"
echo "  short utterance output: $yes_out"
yes_lc="$(printf '%s' "$yes_out" | tr '[:upper:]' '[:lower:]')"
if [[ "$yes_lc" != *yes* ]]; then
    echo "FAIL: short utterance 'Yes.' was not preserved: $yes_out" >&2
    exit 1
fi

echo "Trimming trailing 150 ms to simulate a clipped release tail..."
/usr/bin/perl -e '
    my ($in, $out, $trim_ms) = @ARGV;
    open my $fh, "<:raw", $in or die "open $in: $!";
    local $/;
    my $wav = <$fh>;
    close $fh;
    my $pos = 12;
    my ($data_pos, $data_size);
    while ($pos + 8 <= length($wav)) {
        my $id = substr($wav, $pos, 4);
        my $size = unpack("V", substr($wav, $pos + 4, 4));
        if ($id eq "data") {
            $data_pos = $pos;
            $data_size = $size;
            last;
        }
        $pos += 8 + $size + ($size & 1);
    }
    die "missing data chunk" unless defined $data_pos;
    my $trim_bytes = $trim_ms * 16 * 2;
    my $new_size = $data_size - $trim_bytes;
    $new_size = 0 if $new_size < 0;
    my $pcm = substr($wav, $data_pos + 8, $new_size);
    my $head = substr($wav, 0, $data_pos + 8);
    substr($head, $data_pos + 4, 4) = pack("V", $new_size);
    substr($head, 4, 4) = pack("V", length($head) + length($pcm) - 8);
    open my $oh, ">:raw", $out or die "open $out: $!";
    print $oh $head, $pcm;
    close $oh;
' "$tmp/yes.wav" "$tmp/yes-clipped.wav" 150
clipped_out="$("$bin" --transcribe "$tmp/yes-clipped.wav" --model "$model")"
echo "  clipped-tail output: $clipped_out"
clipped_lc="$(printf '%s' "$clipped_out" | tr '[:upper:]' '[:lower:]')"
if [[ "$clipped_lc" != *yes* ]]; then
    echo "FAIL: clipped short utterance 'Yes.' was not preserved: $clipped_out" >&2
    exit 1
fi

echo "Running CLI transcription on silence using cached model..."
silence_out="$("$bin" --transcribe "$tmp/silence.wav" --model "$model")"
if [[ -n "$silence_out" ]]; then
    echo "FAIL: expected empty output for silence, got: $silence_out" >&2
    exit 1
fi

echo "Running CLI transcription using installed model resolution..."
fake_home="$tmp/home"
installed_dir="$fake_home/Library/Application Support/TinyFlow/Models"
mkdir -p "$installed_dir"
cp "$model" "$installed_dir/en-ru-uk-5215d4e6c90b9c119f1267862d83833ba5b6ea9c28c5df4ebefe4265e26f2f53.tzf"
installed_out="$(CFFIXED_USER_HOME="$fake_home" "$bin" --transcribe "$tmp/speech.wav")"
installed_lc="$(printf '%s' "$installed_out" | tr '[:upper:]' '[:lower:]')"
if [[ "$installed_lc" != *hello* ]] || { [[ "$installed_lc" != *smoke* ]] && [[ "$installed_lc" != *test* ]]; }; then
    echo "FAIL: default installed-model CLI transcript unexpected: $installed_out" >&2
    exit 1
fi

echo "Checking missing-WAV error handling..."
if "$bin" --transcribe "$tmp/does-not-exist.wav" --model "$model" >/dev/null 2>&1; then
    echo "FAIL: expected non-zero exit for missing WAV file." >&2
    exit 1
fi

echo "Checking missing-model error handling..."
if "$bin" --transcribe "$tmp/speech.wav" --model "$tmp/does-not-exist.bin" >/dev/null 2>&1; then
    echo "FAIL: expected non-zero exit for missing model file." >&2
    exit 1
fi

echo "Checking CLI usage error handling..."
if "$bin" --transcribe >/dev/null 2>&1; then
    echo "FAIL: expected non-zero exit for missing --transcribe path." >&2
    exit 1
fi
if "$bin" --transcribe "$tmp/speech.wav" --model >/dev/null 2>&1; then
    echo "FAIL: expected non-zero exit for missing --model value." >&2
    exit 1
fi

echo "Running speech model preload regression test..."
preload_dir="$tmp/asr-preload-fixture"
mkdir -p "$preload_dir"
ln -s "$model" "$preload_dir/model.bin"
ln -s "$root/.build/tinyasr/silero_vad.onnx" "$preload_dir/silero_vad.onnx"
asr_cache="$root/.build/tinyasr"
xcrun clang -arch arm64 -mmacosx-version-min=15.0 -O2 -fobjc-arc \
    -I "$root/include" -I "$asr_cache/include" \
    "$root/tests/asr-preload.m" "$root/native/asr.m" "$asr_cache/libtinyasr.a" \
    -framework Foundation -framework AudioToolbox -framework CoreFoundation \
    -framework CoreAudio -framework AppKit -framework AVFoundation \
    -framework ApplicationServices -framework Carbon -framework CoreGraphics \
    -framework CoreMedia -framework QuartzCore -lz \
    -o "$tmp/asr-preload"
"$tmp/asr-preload" "$preload_dir/model.bin" "$tmp/speech.wav" "$tmp/preload-baseline.txt" baseline
"$tmp/asr-preload" "$preload_dir/model.bin" "$tmp/speech.wav" "$tmp/preload-baseline.txt" preload

echo "Running live streaming preview regression test..."
xcrun clang -arch arm64 -mmacosx-version-min=15.0 -O2 -fobjc-arc \
    -I "$root/include" -I "$asr_cache/include" \
    "$root/tests/asr-stream.m" "$root/native/asr.m" "$asr_cache/libtinyasr.a" \
    -framework Foundation -framework AudioToolbox -framework CoreFoundation \
    -framework CoreAudio -framework AppKit -framework AVFoundation \
    -framework ApplicationServices -framework Carbon -framework CoreGraphics \
    -framework CoreMedia -framework QuartzCore -lz \
    -o "$tmp/asr-stream"
"$tmp/asr-stream" "$preload_dir/model.bin" "$tmp/speech.wav" "$tmp/silence.wav" "$tmp/preload-baseline.txt"

echo "Running auto-paste decision regression test..."
xcrun clang -arch arm64 -mmacosx-version-min=15.0 -Wall -Wextra \
    -I "$root/include" -I "$root/native" \
    "$root/tests/auto-paste.c" "$root/native/paste.m" \
    -framework Foundation -o "$tmp/auto-paste"
"$tmp/auto-paste"

echo "Running modifier gesture state-machine test..."
xcrun clang -arch arm64 -mmacosx-version-min=15.0 -Wall -Wextra \
    -I "$root/include" -fobjc-arc \
    "$root/tests/fn-gesture.c" "$root/native/hotkey.m" "$root/native/shortcuts.m" \
    -framework ApplicationServices -framework Carbon -framework Foundation \
    -o "$tmp/fn-gesture"
"$tmp/fn-gesture"

echo "Running shortcut model, validation, display, and encoding test..."
xcrun clang -arch arm64 -mmacosx-version-min=15.0 -Wall -Wextra \
    -I "$root/include" -fobjc-arc \
    "$root/tests/shortcuts.m" "$root/native/shortcuts.m" \
    -framework Carbon -framework Foundation \
    -o "$tmp/shortcuts"
"$tmp/shortcuts"

echo "Running modifier event-tap readiness, retry, and recovery test..."
xcrun clang -arch arm64 -mmacosx-version-min=15.0 -Wall -Wextra \
    -I "$root/include" -I "$root/native" -fobjc-arc \
    "$root/tests/fn-tap.m" "$root/native/shortcuts.m" \
    -framework ApplicationServices -framework Carbon -framework CoreFoundation -framework Foundation \
    -o "$tmp/fn-tap"
"$tmp/fn-tap"

echo "Running audio route recovery test..."
xcrun clang -arch arm64 -mmacosx-version-min=15.0 -fobjc-arc \
    -I "$root/include" "$root/tests/audio-route.m" \
    -framework AppKit -framework AVFoundation -framework AudioToolbox \
    -framework CoreAudio -o "$tmp/audio-route"
"$tmp/audio-route"

echo "Running permissions defaults, migration, and action test..."
xcrun clang -arch arm64 -mmacosx-version-min=15.0 -Wall -Wextra -fobjc-arc \
    -I "$root/include" "$root/tests/permissions.m" "$root/native/shortcuts.m" \
    -framework AppKit -framework AVFoundation -framework ApplicationServices \
    -framework Carbon -framework QuartzCore -framework Foundation \
    -framework ServiceManagement -o "$tmp/permissions"
"$tmp/permissions"

echo "Running settings preference defaults, migration, cleanup, and dock policy test..."
xcrun clang -arch arm64 -mmacosx-version-min=15.0 -Wall -Wextra -fobjc-arc \
    -I "$root/include" "$root/tests/settings-prefs.m" "$root/native/shortcuts.m" \
    -framework AppKit -framework Foundation -framework Carbon \
    -o "$tmp/settings-prefs"
"$tmp/settings-prefs"

echo "Running Cleanup text pipeline, toggle, Unicode, and formatting test..."
xcrun clang -arch arm64 -mmacosx-version-min=15.0 -Wall -Wextra -fobjc-arc \
    -I "$root/include" "$root/tests/cleanup.m" "$root/native/shortcuts.m" \
    -framework AppKit -framework Foundation -framework Carbon \
    -o "$tmp/cleanup"
"$tmp/cleanup"

echo "Running local dictation history store, retention, recordings, search, and re-transcription test..."
xcrun clang -arch arm64 -mmacosx-version-min=15.0 -Wall -Wextra -fobjc-arc \
    -I "$root/include" -I "$root/native" \
    "$root/tests/history.m" "$root/native/history.m" "$root/native/shortcuts.m" \
    -framework AppKit -framework Foundation -framework Carbon \
    -o "$tmp/history"
"$tmp/history"

echo "Running settings shell, search, static English, dock icon, and page controls test..."
xcrun clang -arch arm64 -mmacosx-version-min=15.0 -Wall -Wextra -fobjc-arc \
    -I "$root/include" "$root/tests/settings-shell.m" "$root/native/shortcuts.m" \
    -framework AppKit -framework AVFoundation -framework ApplicationServices \
    -framework Carbon -framework QuartzCore -framework Foundation \
    -framework ServiceManagement -o "$tmp/settings-shell"
"$tmp/settings-shell"

echo "Running update version, release selection, evaluation, and request test..."
xcrun clang -arch arm64 -mmacosx-version-min=15.0 -Wall -Wextra -fobjc-arc \
    -I "$root/include" "$root/tests/updates.m" "$root/native/updates.m" \
    -framework AppKit -framework Foundation \
    -o "$tmp/updates"
"$tmp/updates"

echo "Running permissions paste-dispatch and shortcut fallback test..."
xcrun clang -arch arm64 -mmacosx-version-min=15.0 -Wall -Wextra -fobjc-arc \
    -I "$root/include" -I "$root/native" \
    "$root/tests/permissions-paste.m" "$root/native/paste.m" "$root/native/shortcuts.m" \
    -framework AppKit -framework AVFoundation -framework ApplicationServices \
    -framework Carbon -framework Foundation -o "$tmp/permissions-paste"
"$tmp/permissions-paste"

echo "Running Fn bubble UI, waveform, Reduce Motion, and audio level test..."
xcrun clang -arch arm64 -mmacosx-version-min=15.0 -Wall -Wextra -fobjc-arc \
    -I "$root/include" \
    "$root/tests/fn-bubble-ui.m" "$root/native/audio.m" "$root/native/shortcuts.m" \
    -framework AppKit -framework AVFoundation -framework AudioToolbox \
    -framework CoreAudio -framework ApplicationServices -framework Carbon \
    -framework QuartzCore -framework Foundation -framework ServiceManagement \
    -o "$tmp/fn-bubble-ui"
"$tmp/fn-bubble-ui"

echo "Running Fn bubble lifecycle, timing, and suppression test..."
xcrun clang -arch arm64 -mmacosx-version-min=15.0 -Wall -Wextra -fobjc-arc \
    -I "$root/include" -I "$root/native" \
    "$root/tests/fn-bubble-lifecycle.m" "$root/native/paste.m" "$root/native/shortcuts.m" \
    -framework AppKit -framework AVFoundation -framework ApplicationServices \
    -framework Carbon -framework Foundation -o "$tmp/fn-bubble-lifecycle"
"$tmp/fn-bubble-lifecycle"

echo "Running model catalog, migration, preservation, and offline path test..."
mkdir -p "$tmp/ModelTests.app/Contents/MacOS" "$tmp/ModelTests.app/Contents/Resources"
cp "$root/resources/TinyASR-languages.json" "$tmp/ModelTests.app/Contents/Resources/"
cat > "$tmp/ModelTests.app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key>
    <string>ModelTests</string>
    <key>CFBundleIdentifier</key>
    <string>io.github.darshil-here.TinyFlow.ModelTests</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
</dict>
</plist>
PLIST
xcrun clang -arch arm64 -mmacosx-version-min=15.0 -Wall -Wextra -fobjc-arc \
    -I "$root/include" \
    "$root/tests/models.m" "$root/native/models.m" \
    -framework Foundation -framework AVFoundation -lz \
    -o "$tmp/ModelTests.app/Contents/MacOS/ModelTests"
TINYFLOW_TEST_MODEL="$model" "$tmp/ModelTests.app/Contents/MacOS/ModelTests"

sums="$(dirname "$app")/SHA256SUMS-$version.txt"
if [[ -f "$sums" ]]; then
    echo "Verifying checksums in $sums..."
    (cd "$(dirname "$app")" && shasum -a 256 -c "$(basename "$sums")")
fi

echo "PASS: TinyFlow $version ($build_version) permission-free smoke test succeeded."
echo "Note: physical modifier hold/double-tap, live Carbon shortcut conflicts, live Dock activation-policy switching, and live synthetic Cmd+V auto-paste are not exercised by smoke.sh."
