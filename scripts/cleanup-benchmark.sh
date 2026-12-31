#!/bin/bash
set -euo pipefail

# Reproducible before/after benchmark for native/cleanup.m repeated rescans.
# The baseline (git ref) and current worktree implementations are compiled
# separately, linked into one harness, and measured back-to-back per sample.
# Usage: scripts/cleanup-benchmark.sh
# Environment overrides:
#   CLEANUP_BENCH_BASE    git ref for the baseline cleanup.m (default: a840c4e)
#   CLEANUP_BENCH_SAMPLES samples per fixture/mode (default: 15)

root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"

base="${CLEANUP_BENCH_BASE:-a840c4e}"
samples="${CLEANUP_BENCH_SAMPLES:-15}"
if ! [[ "$samples" =~ ^[1-9][0-9]*$ ]]; then
    echo "CLEANUP_BENCH_SAMPLES must be a positive integer." >&2
    exit 1
fi

tmp="$(mktemp -d "${TMPDIR:-/tmp}/tinyflow-cleanup-bench.XXXXXX")"
cleanup() { rm -rf -- "$tmp"; }
trap cleanup EXIT

git show "$base:native/cleanup.m" > "$tmp/cleanup-base.m"
cp "$root/native/cleanup.m" "$tmp/cleanup-new.m"

cflags=(-arch arm64 -mmacosx-version-min=15.0 -O2 -fobjc-arc -I "$root/include")
xcrun clang "${cflags[@]}" -Dtf_cleanup_apply=tf_cleanup_apply_base \
    -c "$tmp/cleanup-base.m" -o "$tmp/cleanup-base.o"
xcrun clang "${cflags[@]}" -Dtf_cleanup_apply=tf_cleanup_apply_new \
    -c "$tmp/cleanup-new.m" -o "$tmp/cleanup-new.o"
xcrun clang "${cflags[@]}" -c "$root/scripts/cleanup-bench.m" -o "$tmp/bench.o"
xcrun clang -arch arm64 -mmacosx-version-min=15.0 -fobjc-arc \
    "$tmp/bench.o" "$tmp/cleanup-base.o" "$tmp/cleanup-new.o" \
    -framework Foundation -framework AppKit -o "$tmp/bench"

"$tmp/bench" "$samples" > "$tmp/results.tsv"

printf 'baseline: %s; samples per fixture/mode: %s; times are ms per tf_cleanup_apply call\n' "$base" "$samples"
printf '%-10s %-10s %12s %12s %10s %12s %12s\n' fixture mode before_ms after_ms speedup before_p95 after_p95
awk -F'\t' '{
    speedup = ($4 > 0) ? $3 / $4 : 0
    printf "%-10s %-10s %12.3f %12.3f %9.2fx %12.3f %12.3f\n",
        $1, $2, $3, $4, speedup, $5, $6
}' "$tmp/results.tsv"
