#!/bin/bash
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"

if [[ "$(uname -sm)" != 'Darwin arm64' ]]; then
    echo 'TinyFlow builds on Apple Silicon Macs.' >&2
    exit 1
fi

blood="${BLOOD_BIN:-blood}"
if ! command -v "$blood" >/dev/null 2>&1; then
    blood="$HOME/.blood/bin/blood"
fi
if ! command -v "$blood" >/dev/null 2>&1; then
    echo 'Install Blood 0.0.26 from https://blood-lang.org/.' >&2
    exit 1
fi

build="$root/.build"
cache="$build/tinyasr"
dist="$root/dist"
mkdir -p "$build" "$dist"
lock="$build/build.lock"
if ! shlock -f "$lock" -p "$$"; then
    echo 'Another TinyFlow build is already running in this checkout.' >&2
    exit 1
fi
stage=
cleanup() {
    if [[ -n "$stage" ]]; then rm -rf -- "$stage"; fi
    rm -f -- "$lock"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
stage="$(mktemp -d "$build/package.XXXXXX")"

export MACOSX_DEPLOYMENT_TARGET=15.0
"$root/scripts/fetch-tinyasr.sh" "$cache"
"$blood" build tinyflow --emit staticlib --emit-header "$stage/tinyflow-blood.h" \
    -o "$stage/libtinyflow.a"

app="$stage/TinyFlow.app"
contents="$app/Contents"
resources="$contents/Resources"
mkdir -p "$contents/MacOS" "$resources/licenses"

xcrun clang -arch arm64 -mmacosx-version-min="$MACOSX_DEPLOYMENT_TARGET" \
    -O2 -Wall -Wextra -I "$stage" -I "$cache/include" -I include \
    -fobjc-arc native/main.c native/macos.m native/asr.m \
    "$stage/libtinyflow.a" "$cache/libtinyasr.a" \
    -framework AppKit -framework Foundation -framework AVFoundation \
    -framework AudioToolbox -framework ApplicationServices -framework Carbon \
    -o "$contents/MacOS/TinyFlow"

cp resources/Info.plist "$contents/Info.plist"
cp "$cache/en.bin" "$resources/en.bin"
cp "$cache/silero_vad.onnx" "$resources/silero_vad.onnx"
cp LICENSE NOTICE "$resources/"
cp licenses/*.txt "$resources/licenses/"
cp "$cache/RUST_COPYRIGHT-library.html" "$resources/licenses/Rust-COPYRIGHT-library.html"

plutil -lint "$contents/Info.plist"
codesign --force --sign - "$app"
codesign --verify --strict "$app"

version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$contents/Info.plist")"
archive="TinyFlow-$version-macos-arm64.zip"
ditto -c -k --sequesterRsrc --keepParent "$app" "$stage/$archive"
(cd "$stage" && shasum -a 256 "$archive" > SHA256SUMS.txt)

rm -rf -- "$dist/TinyFlow.app"
mv "$app" "$stage/$archive" "$stage/SHA256SUMS.txt" "$dist/"
printf '\nBuilt %s\n' "$dist/$archive"
