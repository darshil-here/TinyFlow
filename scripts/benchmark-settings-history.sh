#!/bin/bash
set -euo pipefail

# Repeatable Settings > History detail refresh/selection benchmark using
# synthetic history fixtures and test defaults in a temporary directory.
# Usage: scripts/benchmark-settings-history.sh
# Environment overrides:
#   BENCH_SIZES  comma-separated transcript byte sizes (default: 262144,4096)
#   BENCH_ITERS  iterations per benchmark (default: 5)

root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"

if [[ "$(uname -sm)" != 'Darwin arm64' ]]; then
    echo 'History benchmark runs on Apple Silicon Macs.' >&2
    exit 1
fi
if ! command -v xcrun >/dev/null 2>&1; then
    echo 'xcrun is required to compile the history benchmark harness.' >&2
    exit 1
fi

sizes="${BENCH_SIZES:-262144,4096}"
iters="${BENCH_ITERS:-5}"
if ! [[ "$iters" =~ ^[1-9][0-9]*$ ]]; then
    echo 'BENCH_ITERS must be a positive integer.' >&2
    exit 1
fi

tmp="$(mktemp -d "${TMPDIR:-/tmp}/tinyflow-history-bench.XXXXXX")"
cleanup() { rm -rf -- "$tmp"; }
trap cleanup EXIT

xcrun clang -arch arm64 -mmacosx-version-min=15.0 -O2 -fobjc-arc \
    -I "$root/include" -I "$root/native" -I "$root" \
    "$root/tests/settings-history-bench.m" "$root/native/shortcuts.m" \
    -framework AppKit -framework Foundation -framework AVFoundation \
    -framework AudioToolbox -framework ApplicationServices -framework Carbon \
    -framework CoreAudio -framework CoreGraphics -framework CoreMedia \
    -framework QuartzCore -framework ServiceManagement -lz \
    -o "$tmp/history-bench"

log="$tmp/run.log"
printf 'History benchmark: sizes=%s iters=%s synthetic_root=%s\n' "$sizes" "$iters" "$tmp/data"
TF_BENCH_ROOT="$tmp/data" TF_BENCH_SIZES="$sizes" TF_BENCH_ITERS="$iters" \
    "$tmp/history-bench" > "$log"
grep -E '^(FIXTURE|BENCH[[:space:]]+(history_refresh|history_detail|history_select|history_snippet|history_scroll|settings_refresh|detail_textview|render_page[[:space:]]+.*history))' "$log"
