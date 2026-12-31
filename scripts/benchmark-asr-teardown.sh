#!/bin/bash
set -euo pipefail

# Reproducible benchmark for discarded preview teardown in native/asr.m.
# Usage: scripts/benchmark-asr-teardown.sh
# Environment overrides:
#   TINYFLOW_ASR_CACHE  cached TinyASR directory (default: <repo>/.build/tinyasr)
#   TINYFLOW_TEST_MODEL model path (default: <cache>/en.bin; needs sibling silero_vad.onnx)
#   BENCH_RUNS          measured runs per fixture/mode (default: 7)
#
# Measures the old discarded-preview teardown (finish+free) against the
# current discard-only teardown (free) for short speech, longer speech, and
# silence. The separate full-context final transcription runs after teardown
# in every case and its text is verified identical across both modes.

root="$(cd "$(dirname "$0")/.." && pwd)"
cache="${TINYFLOW_ASR_CACHE:-$root/.build/tinyasr}"
model="${TINYFLOW_TEST_MODEL:-$cache/en.bin}"
runs="${BENCH_RUNS:-7}"

if [[ ! -s "$model" ]]; then
    echo "TinyASR model not found: $model" >&2
    echo "Set TINYFLOW_ASR_CACHE or TINYFLOW_TEST_MODEL to a cached model directory." >&2
    exit 1
fi
if [[ ! -s "$(dirname "$model")/silero_vad.onnx" ]]; then
    echo "silero_vad.onnx not found next to model: $(dirname "$model")" >&2
    exit 1
fi
if [[ ! -s "$cache/libtinyasr.a" || ! -d "$cache/include" ]]; then
    echo "Cached TinyASR library/include not found under: $cache" >&2
    exit 1
fi
if ! [[ "$runs" =~ ^[1-9][0-9]*$ ]] || (( runs > 64 )); then
    echo "BENCH_RUNS must be an integer from 1 to 64." >&2
    exit 1
fi
for cmd in say afconvert perl xcrun; do
    if ! command -v "$cmd" >/dev/null 2>&1; then
        echo "Required command not found: $cmd" >&2
        exit 1
    fi
done

tmp="$(mktemp -d "${TMPDIR:-/tmp}/tinyflow-asr-teardown.XXXXXX")"
cleanup() { rm -rf -- "$tmp"; }
trap cleanup EXIT

echo "ASR teardown benchmark"
printf 'commit: %s\n' "$(git -C "$root" rev-parse HEAD 2>/dev/null || echo unknown)"
printf 'chip: %s (%s)\n' "$(sysctl -n machdep.cpu.brand_string 2>/dev/null || echo unknown)" "$(uname -m)"
printf 'runs: %s\n' "$runs"
printf 'model: %s\n' "$model"
printf 'cache: %s\n' "$cache"

say -o "$tmp/longer.aiff" "Hello, this is a quick dictation smoke test with a slightly longer sentence for TinyFlow."
afconvert -f WAVE -d LEI16@16000 -c 1 "$tmp/longer.aiff" "$tmp/full.wav"

# Trim to 1.5 s (24000 frames) and 3.0 s (48000 frames) to match short/longer
# speech fixtures, and generate 1.5 s of 16 kHz mono 16-bit silence.
perl -e '
    my ($in, $short_out, $long_out) = @ARGV;
    open my $fh, "<:raw", $in or die "open $in: $!";
    local $/;
    my $wav = <$fh>;
    close $fh;
    my $pos = 12;
    my ($data_pos, $data_size);
    while ($pos + 8 <= length($wav)) {
        my $id = substr($wav, $pos, 4);
        my $size = unpack("V", substr($wav, $pos + 4, 4));
        if ($id eq "data") { $data_pos = $pos; $data_size = $size; last; }
        $pos += 8 + $size + ($size & 1);
    }
    die "missing data chunk" unless defined $data_pos;
    my $all = substr($wav, $data_pos + 8, $data_size);
    for my $spec ([$short_out, 24000], [$long_out, 48000]) {
        my ($out, $frames) = @$spec;
        my $bytes = $frames * 2;
        die "audio too short for $frames frames" if $bytes > length($all);
        my $pcm = substr($all, 0, $bytes);
        my $head = substr($wav, 0, $data_pos + 8);
        substr($head, $data_pos + 4, 4) = pack("V", length($pcm));
        substr($head, 4, 4) = pack("V", length($head) + length($pcm) - 8);
        open my $oh, ">:raw", $out or die "open $out: $!";
        print $oh $head, $pcm;
        close $oh;
    }
' "$tmp/full.wav" "$tmp/short.wav" "$tmp/longer.wav"

/usr/bin/perl -e '
    my ($out, $frames) = @ARGV;
    my $rate = 16000; my $channels = 1; my $bits = 16;
    my $data_size = $frames * $channels * ($bits / 8);
    my $byte_rate = $rate * $channels * ($bits / 8);
    my $block_align = $channels * ($bits / 8);
    open my $oh, ">:raw", $out or die "open $out: $!";
    print $oh pack("A4VA4A4VvvVVvvA4V",
        "RIFF", 36 + $data_size, "WAVE",
        "fmt ", 16, 1, $channels, $rate, $byte_rate, $block_align, $bits,
        "data", $data_size);
    print $oh "\0" x $data_size;
    close $oh;
' "$tmp/silence.wav" 24000

xcrun clang -arch arm64 -mmacosx-version-min=15.0 -O2 -fobjc-arc \
    -I "$root/include" -I "$cache/include" \
    "$root/tests/asr-teardown-bench.m" "$root/native/asr.m" "$cache/libtinyasr.a" \
    -framework Foundation -framework AudioToolbox -framework CoreFoundation \
    -framework CoreAudio -framework AppKit -framework AVFoundation \
    -framework ApplicationServices -framework Carbon -framework CoreGraphics \
    -framework CoreMedia -framework QuartzCore -lz \
    -o "$tmp/asr-teardown-bench"

"$tmp/asr-teardown-bench" "$model" "$tmp/short.wav" "$tmp/longer.wav" "$tmp/silence.wav" "$runs"
