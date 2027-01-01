#!/bin/bash
set -euo pipefail

# Reproducible synthetic Settings page-switch benchmark (selection + layout).
# Uses the permission-free settings-shell harness with 94 synthetic languages.
# Usage:
#   scripts/settings-layout-bench.sh [checkout-root]
# Without an argument, benchmarks this checkout. Pass a baseline checkout path
# to run the same harness against that checkout's native/ sources.

script_root="$(cd "$(dirname "$0")/.." && pwd)"
target="${1:-$script_root}"
target="$(cd "$target" && pwd)"
work="$(mktemp -d "$target/.settings-layout-bench.XXXXXX")"
cleanup() { rm -rf -- "$work"; }
trap cleanup EXIT

cp "$script_root/tests/settings-shell.m" "$work/settings-shell.m"
mkdir -p "$work/home"

printf 'commit: %s\n' "$(git -C "$target" rev-parse HEAD 2>/dev/null || echo unknown)"
printf 'root: %s\n' "$target"

xcrun clang -arch arm64 -mmacosx-version-min=15.0 -Wall -Wextra -fobjc-arc \
    -I "$target/include" "$work/settings-shell.m" "$target/native/shortcuts.m" \
    -framework AppKit -framework AVFoundation -framework ApplicationServices \
    -framework Carbon -framework QuartzCore -framework Foundation \
    -framework ServiceManagement -o "$work/settings-layout-bench"

CFFIXED_USER_HOME="$work/home" TF_SETTINGS_LAYOUT_BENCH=1 "$work/settings-layout-bench"
