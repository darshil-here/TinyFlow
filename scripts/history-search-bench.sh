#!/bin/bash
set -euo pipefail

# Focused warm history search benchmark.
# Usage: scripts/history-search-bench.sh [--baseline <git-rev>] [--runs <n>]
# Generates synthetic fixtures in a temp dir and runs each fixture in a fresh
# process so q0 measures the first query (including lazy cache construction)
# and q1+ measure subsequent different queries.

root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"

baseline=""
runs=3
while [[ $# -gt 0 ]]; do
    case "$1" in
        --baseline)
            baseline="${2:-}"
            shift 2
            ;;
        --runs)
            runs="${2:-}"
            shift 2
            ;;
        *)
            echo "Unknown argument: $1" >&2
            exit 2
            ;;
    esac
done
if ! [[ "$runs" =~ ^[1-9][0-9]*$ ]]; then
    echo "--runs must be a positive integer." >&2
    exit 2
fi

tmp="$(mktemp -d "${TMPDIR:-/tmp}/tinyflow-history-search-bench.XXXXXX")"
cleanup() { rm -rf -- "$tmp"; }
trap cleanup EXIT

python3 - "$tmp/fixtures" <<'PY'
import json
import os
import sys
import time

root = sys.argv[1]
os.makedirs(root, exist_ok=True)


def make_ascii(i, size):
    prefix = f"Synthetic dictation {i:06d} "
    suffix = f" needle-{i:06d}"
    pad_len = size - len(prefix) - len(suffix)
    unit = "lorem ipsum dolor sit amet "
    pad = (unit * (pad_len // len(unit) + 1))[:pad_len]
    return prefix + pad + suffix


def make_multi(i, size):
    prefix = f"Dictée {i:06d} Café résumé naïve "
    suffix = f" needle-{i:06d} 世界 Привет ＡＢＣ"
    unit = "lorem ipsum dolor sit amet — привет мир 你好世界 café "
    pad_len = size - len((prefix + suffix).encode("utf-8"))
    pad = unit * (pad_len // len(unit.encode("utf-8")) + 2)
    while len((prefix + pad + suffix).encode("utf-8")) > size:
        pad = pad[:-1]
    return prefix + pad + suffix


def write_fixture(name, n, size, maker):
    path = os.path.join(root, name)
    os.makedirs(path, exist_ok=True)
    now = time.time()
    entries = []
    for i in range(n):
        entries.append({
            "id": f"entry-{i:06d}",
            "createdAt": now - i * 0.5,
            "text": maker(i, size),
            "language": "en",
            "durationMs": 1200,
            "appName": "BenchApp" if i % 3 else "Notes",
            "bundleIdentifier": "com.example.bench",
        })
    with open(os.path.join(path, "history.json"), "w", encoding="utf-8") as handle:
        json.dump({"schemaVersion": 1, "entries": entries}, handle, indent=2, sort_keys=True)
        handle.write("\n")


for name, size in (("n200_2k", 2048), ("n200_16k", 16384),
                   ("n200_64k", 65536), ("n200_256k", 262144)):
    write_fixture(name, 200, size, make_ascii)
for name, size in (("n200_2k_multi", 2048), ("n200_16k_multi", 16384)):
    write_fixture(name, 200, size, make_multi)
PY

compile_bench() {
    local history_m="$1"
    local out="$2"
    xcrun clang -arch arm64 -mmacosx-version-min=15.0 -O2 -fobjc-arc \
        -I "$root/include" -I "$root/native" \
        "$root/tests/history-search-bench.m" "$history_m" "$root/native/shortcuts.m" \
        -framework AppKit -framework Foundation -framework Carbon \
        -o "$out"
}

compile_bench "$root/native/history.m" "$tmp/bench-current"

if [[ -n "$baseline" ]]; then
    mkdir -p "$tmp/baseline/native"
    ln -s "$root/include" "$tmp/baseline/include"
    git show "$baseline:native/history.m" > "$tmp/baseline/native/history.m"
    compile_bench "$tmp/baseline/native/history.m" "$tmp/bench-baseline"
fi

ascii_queries="zzzz-no-such-token|needle-000199|needle-000199 BenchApp|synthetic dictation 000042"
multi_queries="zzzz-no-such-token|needle-000199|cafe|résumé|世界|ＡＢＣ|needle-000199 BenchApp"

run_bench() {
    local impl="$1"
    local bin="$2"
    local fixture="$3"
    local queries="$4"
    local r
    for ((r = 1; r <= runs; r++)); do
        printf 'impl=%s run=%d ' "$impl" "$r"
        "$bin" "$tmp/fixtures/$fixture" "$queries"
    done
}

for fixture in n200_2k n200_16k n200_64k n200_256k; do
    if [[ -n "$baseline" ]]; then
        run_bench baseline "$tmp/bench-baseline" "$fixture" "$ascii_queries"
    fi
    run_bench current "$tmp/bench-current" "$fixture" "$ascii_queries"
done
for fixture in n200_2k_multi n200_16k_multi; do
    if [[ -n "$baseline" ]]; then
        run_bench baseline "$tmp/bench-baseline" "$fixture" "$multi_queries"
    fi
    run_bench current "$tmp/bench-current" "$fixture" "$multi_queries"
done
