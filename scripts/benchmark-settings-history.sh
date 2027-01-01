#!/bin/bash
set -euo pipefail
# Compare the same offscreen selection and refresh workload against a git ref.
cd "$(dirname "$0")/.."
tmp="$(mktemp -d "${TMPDIR:-/tmp}/tinyflow-history-bench.XXXXXX")"
trap 'rm -rf -- "$tmp"' EXIT
for variant in baseline current; do
    root="$tmp/$variant"
    mkdir -p "$root/tests" "$root/home"
    if [[ "$variant" == baseline ]]; then
        git archive "${1:-a840c4e}" native include tests/settings-shell.m | tar -x -C "$root"
    else
        cp -R native include "$root/"
        cp tests/settings-shell.m "$root/tests/"
    fi
    cp tests/settings-history-bench.m "$root/tests/"
    xcrun clang -arch arm64 -mmacosx-version-min=15.0 -O2 -fobjc-arc -Wno-nullability-completeness \
        -I "$root/include" "$root/tests/settings-history-bench.m" "$root/native/shortcuts.m" \
        -framework AppKit -framework Foundation -framework AVFoundation \
        -framework ApplicationServices -framework Carbon -framework QuartzCore \
        -framework ServiceManagement -o "$root/bench"
    echo "$variant (median of 7, including layout)"
    CFFIXED_USER_HOME="$root/home" "$root/bench" "$root/data"
done
