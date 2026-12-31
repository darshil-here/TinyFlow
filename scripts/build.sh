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
if ! command -v python3 >/dev/null 2>&1; then
    echo 'python3 is required to optimize the app icon (install Xcode Command Line Tools).' >&2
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

shopt -s nullglob
native_m=("$root"/native/*.m)
shopt -u nullglob
if [[ ${#native_m[@]} -eq 0 ]]; then
    echo 'No Objective-C source files found in native/.' >&2
    exit 1
fi

app="$stage/TinyFlow.app"
contents="$app/Contents"
resources="$contents/Resources"
mkdir -p "$contents/MacOS" "$resources/licenses"

xcrun clang -arch arm64 -mmacosx-version-min="$MACOSX_DEPLOYMENT_TARGET" \
    -O2 -Wall -Wextra -I "$stage" -I "$cache/include" -I include \
    -fobjc-arc native/main.c "${native_m[@]}" \
    "$stage/libtinyflow.a" "$cache/libtinyasr.a" \
    -framework AppKit -framework Foundation -framework AVFoundation \
    -framework AudioToolbox -framework ApplicationServices -framework Carbon \
    -framework CoreAudio -framework CoreGraphics -framework CoreMedia \
    -framework QuartzCore -framework ServiceManagement -lz \
    -o "$contents/MacOS/TinyFlow"

arch_info="$(lipo -archs "$contents/MacOS/TinyFlow")"
if [[ "$arch_info" != 'arm64' ]]; then
    echo "Unexpected binary architecture: $arch_info (expected arm64)." >&2
    exit 1
fi

icon_src="$root/resources/TinyFlow_Icon.png"
if [[ ! -s "$icon_src" ]]; then
    echo "Missing app icon source: $icon_src" >&2
    exit 1
fi
iconset="$stage/TinyFlow.iconset"
mkdir -p "$iconset"
sips -s format png -z 16 16 "$icon_src" --out "$iconset/icon_16x16.png" >/dev/null
sips -s format png -z 32 32 "$icon_src" --out "$iconset/icon_16x16@2x.png" >/dev/null
cp "$iconset/icon_16x16@2x.png" "$iconset/icon_32x32.png"
sips -s format png -z 64 64 "$icon_src" --out "$iconset/icon_32x32@2x.png" >/dev/null
sips -s format png -z 128 128 "$icon_src" --out "$iconset/icon_128x128.png" >/dev/null
sips -s format png -z 256 256 "$icon_src" --out "$iconset/icon_128x128@2x.png" >/dev/null
cp "$iconset/icon_128x128@2x.png" "$iconset/icon_256x256.png"
sips -s format png -z 512 512 "$icon_src" --out "$iconset/icon_256x256@2x.png" >/dev/null
cp "$iconset/icon_256x256@2x.png" "$iconset/icon_512x512.png"
cp "$icon_src" "$iconset/icon_512x512@2x.png"
base_icns="$stage/TinyFlow.base.icns"
iconutil -c icns "$iconset" -o "$base_icns"
python3 "$root/scripts/optimize-icns.py" "$base_icns" "$resources/TinyFlow.icns"
if [[ ! -s "$resources/TinyFlow.icns" ]]; then
    echo "Missing or empty optimized app icon: $resources/TinyFlow.icns" >&2
    exit 1
fi
base_icns_bytes="$(stat -f '%z' "$base_icns")"
opt_icns_bytes="$(stat -f '%z' "$resources/TinyFlow.icns")"
if [[ "$opt_icns_bytes" -ge "$base_icns_bytes" ]]; then
    echo "Optimized app icon is not smaller than the base icon ($opt_icns_bytes >= $base_icns_bytes bytes)." >&2
    exit 1
fi
printf 'App icon: %s -> %s bytes\n' "$base_icns_bytes" "$opt_icns_bytes"

menu_icon_src="$root/resources/TinyFlow_Menu_Bar_Extras.svg"
if [[ ! -s "$menu_icon_src" ]]; then
    echo "Missing menu bar icon source: $menu_icon_src" >&2
    exit 1
fi
sips -s format png -z 22 22 "$menu_icon_src" --out "$resources/TinyFlowMenuBarIcon.png" >/dev/null
sips -s format png -z 44 44 "$menu_icon_src" --out "$resources/TinyFlowMenuBarIcon@2x.png" >/dev/null
for mb_spec in "TinyFlowMenuBarIcon.png:22" "TinyFlowMenuBarIcon@2x.png:44"; do
    mb_name="${mb_spec%%:*}"
    mb_dim="${mb_spec##*:}"
    mb_path="$resources/$mb_name"
    if [[ ! -s "$mb_path" ]]; then
        echo "Missing or empty generated menu bar icon: $mb_path" >&2
        exit 1
    fi
    mb_w="$(sips -g pixelWidth "$mb_path" | awk '/pixelWidth/{print $2}')"
    mb_h="$(sips -g pixelHeight "$mb_path" | awk '/pixelHeight/{print $2}')"
    mb_a="$(sips -g hasAlpha "$mb_path" | awk '/hasAlpha/{print $2}')"
    if [[ "$mb_w" != "$mb_dim" || "$mb_h" != "$mb_dim" || "$mb_a" != 'yes' ]]; then
        echo "Unexpected menu bar icon metadata for $mb_name: ${mb_w}x${mb_h} hasAlpha=$mb_a (expected ${mb_dim}x${mb_dim} hasAlpha=yes)." >&2
        exit 1
    fi
done

cp resources/Info.plist "$contents/Info.plist"
cp "$cache/silero_vad.onnx" "$resources/silero_vad.onnx"
cp resources/TinyASR-languages.json "$resources/"
cp LICENSE NOTICE "$resources/"
cp licenses/*.txt "$resources/licenses/"
cp "$cache/RUST_COPYRIGHT-library.html" "$resources/licenses/Rust-COPYRIGHT-library.html"

plutil -lint "$contents/Info.plist"
icon_file="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIconFile' "$contents/Info.plist")"
if [[ "$icon_file" != *.icns ]]; then
    icon_file="$icon_file.icns"
fi
if [[ ! -s "$resources/$icon_file" ]]; then
    echo "Missing bundled app icon: $resources/$icon_file" >&2
    exit 1
fi

sign_identity="${TINYFLOW_CODESIGN_IDENTITY:--}"
codesign --force --sign "$sign_identity" "$app"
codesign --verify --strict "$app"

bundle_id="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$contents/Info.plist")"
version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$contents/Info.plist")"
build_version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$contents/Info.plist")"
version_out="$("$contents/MacOS/TinyFlow" --version)"
expected_header="TinyFlow $version ($build_version)"
if ! printf '%s\n' "$version_out" | grep -Fxq "$expected_header" || \
   ! printf '%s\n' "$version_out" | grep -Fxq "bundle_identifier=$bundle_id"; then
    echo "Unexpected --version output (expected '$expected_header' and 'bundle_identifier=$bundle_id'):" >&2
    printf '%s\n' "$version_out" >&2
    exit 1
fi

archive="TinyFlow-$version-macos-arm64.zip"
dmg="TinyFlow-$version-macos-arm64.dmg"
sums="SHA256SUMS-$version.txt"

ditto -c -k --sequesterRsrc --keepParent "$app" "$stage/$archive"

dmg_root="$stage/dmg"
mkdir -p "$dmg_root"
ditto "$app" "$dmg_root/TinyFlow.app"
ln -s /Applications "$dmg_root/Applications"
hdiutil create -volname "TinyFlow $version" -srcfolder "$dmg_root" \
    -ov -format UDZO -imagekey zlib-level=9 "$stage/$dmg" >/dev/null
hdiutil verify "$stage/$dmg" >/dev/null

(cd "$stage" && shasum -a 256 "$archive" "$dmg" > "$sums")

# Preserve previously versioned dist assets (e.g. 0.1.0 ZIP and SHA256SUMS.txt).
rm -rf -- "$dist/TinyFlow.app"
mv "$app" "$stage/$archive" "$stage/$dmg" "$stage/$sums" "$dist/"

bin_sha="$(shasum -a 256 "$dist/TinyFlow.app/Contents/MacOS/TinyFlow" | awk '{print $1}')"
bin_ino="$(stat -f '%i' "$dist/TinyFlow.app/Contents/MacOS/TinyFlow")"
sig_summary="$(codesign -dvvv --requirements - "$dist/TinyFlow.app" 2>&1 | grep -E '^(CDHash|Signature|TeamIdentifier|# designated)' || true)"

printf '\nBuilt %s (%s) [%s]\n' "$dist/TinyFlow.app" "$version ($build_version)" "$bundle_id"
printf 'Binary SHA-256: %s (inode %s)\n' "$bin_sha" "$bin_ino"
if [[ -n "$sig_summary" ]]; then
    printf '%s\n' "$sig_summary"
fi
printf 'Built %s\n' "$dist/$archive"
printf 'Built %s\n' "$dist/$dmg"
printf 'Checksums %s\n' "$dist/$sums"
