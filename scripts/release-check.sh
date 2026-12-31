#!/bin/bash
set -euo pipefail

# Verify built TinyFlow release artifacts and metadata consistency.
# Usage: scripts/release-check.sh [expected-version]

root="$(cd "$(dirname "$0")/.." && pwd)"
dist="$root/dist"
app="$dist/TinyFlow.app"
contents="$app/Contents"
resources="$contents/Resources"
bin="$contents/MacOS/TinyFlow"
expected_version="${1:-}"

fail() {
    echo "FAIL: $*" >&2
    exit 1
}

if [[ "$(uname -sm)" != 'Darwin arm64' ]]; then
    fail 'TinyFlow release checks run on Apple Silicon Macs.'
fi

for cmd in lipo plutil shasum unzip; do
    if ! command -v "$cmd" >/dev/null 2>&1; then
        fail "Required command not found: $cmd"
    fi
done
if [[ ! -x /usr/libexec/PlistBuddy ]]; then
    fail 'Required tool not found: /usr/libexec/PlistBuddy'
fi

if [[ ! -d "$app" ]]; then
    fail "Built app bundle not found: $app (run ./scripts/build.sh)"
fi
if [[ ! -x "$bin" ]]; then
    fail "Built app binary not found or not executable: $bin"
fi
if [[ ! -f "$root/resources/Info.plist" ]]; then
    fail "Missing source Info.plist: $root/resources/Info.plist"
fi

if [[ -n "$expected_version" ]]; then
    expected_version="${expected_version#v}"
    if [[ ! "$expected_version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
        fail "Expected version must be X.Y.Z (or vX.Y.Z), got: $expected_version"
    fi
fi

plutil -lint "$contents/Info.plist" >/dev/null
if ! cmp -s "$root/resources/Info.plist" "$contents/Info.plist"; then
    fail 'Bundled Info.plist differs from resources/Info.plist.'
fi

bundle_id="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$contents/Info.plist")"
version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$contents/Info.plist")"
build_version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$contents/Info.plist")"

[[ -n "$bundle_id" ]] || fail 'CFBundleIdentifier is empty.'
[[ -n "$version" ]] || fail 'CFBundleShortVersionString is empty.'
[[ "$build_version" =~ ^[0-9]+$ ]] || fail "CFBundleVersion must be numeric, got: $build_version"

if [[ -n "$expected_version" && "$version" != "$expected_version" ]]; then
    fail "Expected version $expected_version does not match CFBundleShortVersionString $version in resources/Info.plist."
fi

arch_info="$(lipo -archs "$bin")"
if [[ "$arch_info" != 'arm64' ]]; then
    fail "Expected arm64 binary, got: $arch_info"
fi

version_out="$("$bin" --version)"
if ! printf '%s\n' "$version_out" | grep -Fxq "TinyFlow $version ($build_version)"; then
    fail "--version output does not match Info.plist version $version ($build_version)."
fi
if ! printf '%s\n' "$version_out" | grep -Fxq "bundle_identifier=$bundle_id"; then
    fail "--version output does not match CFBundleIdentifier=$bundle_id."
fi
if [[ -n "$expected_version" ]] && ! printf '%s\n' "$version_out" | grep -Fxq "TinyFlow $expected_version ($build_version)"; then
    fail "--version output does not match expected version $expected_version."
fi

if [[ -e "$resources/en.bin" || -L "$resources/en.bin" ]]; then
    fail 'TinyASR model en.bin must not be bundled in TinyFlow.app/Contents/Resources.'
fi

archive="TinyFlow-$version-macos-arm64.zip"
dmg="TinyFlow-$version-macos-arm64.dmg"
sums="SHA256SUMS-$version.txt"
for name in "$archive" "$dmg" "$sums"; do
    if [[ ! -s "$dist/$name" ]]; then
        fail "Missing or empty release artifact: $dist/$name"
    fi
done

for name in "$archive" "$dmg"; do
    if ! awk '{print $2}' "$dist/$sums" | grep -Fxq "$name"; then
        fail "$sums does not list $name."
    fi
done
if ! (cd "$dist" && shasum -a 256 -c "$sums"); then
    fail "Checksum verification failed for $dist/$sums."
fi

zip_listing="$(unzip -Z1 "$dist/$archive")" || fail "Failed to list zip archive: $dist/$archive"
if ! printf '%s\n' "$zip_listing" | grep -Fxq 'TinyFlow.app/Contents/MacOS/TinyFlow'; then
    fail "Zip archive does not contain TinyFlow.app/Contents/MacOS/TinyFlow."
fi
if printf '%s\n' "$zip_listing" | grep -Eq '(^|/)Contents/Resources/en\.bin$'; then
    fail "TinyASR model en.bin must not be bundled in $archive."
fi

echo "Release check passed for TinyFlow $version ($build_version)."
for name in "$archive" "$dmg" "$sums"; do
    printf '  %s (%s bytes)\n' "$name" "$(stat -f '%z' "$dist/$name")"
done
