#!/bin/bash
set -euo pipefail

# Install pinned Blood 0.0.26 into ~/.blood for Apple Silicon macOS.
# Safe to run repeatedly: an existing install is verified (binary checksums and
# --version) and reinstalled if anything is missing or corrupt.

version="0.0.26"
url="https://github.com/anomalyco/blood/releases/download/v${version}/blood-${version}-macos-arm64.tar.gz"
sha256="d057a989731a975d68da322a5cee546b72dff5a0553ae9a7df0bf3cdbe2bf028"

if [[ "$(uname -s)" != 'Darwin' || "$(uname -m)" != 'arm64' ]]; then
    echo "error: Blood ${version} installation supports Apple Silicon macOS (Darwin arm64) only." >&2
    exit 1
fi

for cmd in curl tar shasum; do
    if ! command -v "$cmd" >/dev/null 2>&1; then
        echo "error: required command not found: $cmd" >&2
        exit 1
    fi
done

root="$HOME/.blood"
toolchain="$root/toolchains/v$version"

verify_installed() {
    [[ -x "$root/bin/blood" ]] || return 1
    [[ -x "$root/bin/blood-dev" ]] || return 1
    [[ -d "$toolchain/std-store" ]] || return 1
    [[ -f "$toolchain/.installed-sha256" ]] || return 1
    (cd "$toolchain" && shasum -a 256 -c .installed-sha256 >/dev/null 2>&1) || return 1
    local out
    out="$("$root/bin/blood" --version 2>/dev/null)" || return 1
    case "$out" in
        "blood $version"|"blood $version "*) return 0 ;;
        *) return 1 ;;
    esac
}

if verify_installed; then
    echo "Blood ${version} is already installed and verified at ${root}/bin/blood."
    exit 0
fi

echo "Installing Blood ${version} into ${root}..."
tmp="$(mktemp -d "${TMPDIR:-/tmp}/tinyflow-blood.XXXXXX")"
cleanup() {
    rm -rf -- "$tmp"
}
trap cleanup EXIT

tarball="$tmp/blood-${version}-macos-arm64.tar.gz"
curl -fsSL --retry 3 --retry-delay 2 -o "$tarball" "$url"

actual="$(shasum -a 256 "$tarball" | awk '{print $1}')"
if [[ "$actual" != "$sha256" ]]; then
    echo "error: SHA-256 mismatch for Blood tarball (expected $sha256, got $actual)" >&2
    exit 1
fi

extract="$tmp/extract"
mkdir -p "$extract"
tar -xzf "$tarball" -C "$extract"

for required in blood blood-dev; do
    if [[ ! -f "$extract/$required" ]]; then
        echo "error: Blood tarball is missing $required" >&2
        exit 1
    fi
done
if [[ ! -d "$extract/std-store" ]]; then
    echo "error: Blood tarball is missing std-store/" >&2
    exit 1
fi

mkdir -p "$root/toolchains" "$root/bin"
rm -rf -- "$toolchain"
mkdir -p "$toolchain"
cp -R "$extract"/. "$toolchain/"
chmod +x "$toolchain/blood" "$toolchain/blood-dev"
(cd "$toolchain" && shasum -a 256 blood blood-dev > .installed-sha256)

if [[ -L "$root/default" || -e "$root/default" ]]; then
    rm -rf -- "$root/default"
fi
ln -s "toolchains/v$version" "$root/default"
rm -f -- "$root/bin/blood" "$root/bin/blood-dev"
ln -s "../default/blood" "$root/bin/blood"
ln -s "../default/blood-dev" "$root/bin/blood-dev"

if ! verify_installed; then
    echo "error: Blood ${version} installation failed verification at ${root}/bin/blood" >&2
    exit 1
fi

echo "Installed Blood ${version} at ${root}/bin/blood."
