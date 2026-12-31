#!/bin/sh
set -eu

# Fetch, verify, and build pinned TinyASR artifacts for Apple Silicon macOS.
# Usage: scripts/fetch-tinyasr.sh /absolute/cache/dir
#
# Outputs in <cache>:
#   libtinyasr.a                  Static library built from pinned commit (--features c-api, macOS 15.0+)
#   include/tinyasr.h             Upstream C header (SHA-256 verified)
#   en.bin                        Raw uncompressed en-ru-uk.tzf test fixture/cache (SHA-256 verified; not bundled in the app)
#   silero_vad.onnx               Raw uncompressed Silero VAD ONNX model (bundled in the app, SHA-256 verified)
#   LICENSE                       Upstream tinyasr Apache-2.0 license text
#   RUST_COPYRIGHT-library.html   Rust standard library copyright & third-party notices

if [ "$#" -ne 1 ]; then
    echo "usage: $0 /absolute/cache/dir" >&2
    exit 1
fi

CACHE="$1"
case "$CACHE" in
    /*) ;;
    *)
        echo "error: cache directory must be an absolute path: $CACHE" >&2
        exit 1
        ;;
esac

if [ "$(uname -s)" != "Darwin" ] || [ "$(uname -m)" != "arm64" ]; then
    echo "error: this script supports Apple Silicon macOS (Darwin arm64) only" >&2
    exit 1
fi

for cmd in curl git tar gzip shasum shlock; do
    if ! command -v "$cmd" >/dev/null 2>&1; then
        echo "error: required command not found: $cmd" >&2
        exit 1
    fi
done

# Pinned upstream sources
TINYASR_REPO="https://github.com/dkaraush/tinyasr.git"
TINYASR_COMMIT="c2e03f26442ab2e4b9e14c3919a85eede2f86d84"
TINYASR_HEADER_SHA256="56637eb7785bbe79e38f97dc445ff47773f4f24ae1aa18bf379d1aec177962d5"
TINYASR_LICENSE_SHA256="cfc7749b96f63bd31c3c42b5c471bf756814053e847c10f3eb003417bc523d30"
TINYASR_CARGO_TOML_SHA256="5dab821465c3c5bdbdbc9ec7b6738b77385054771b2f769d0b907feeba013507"

HF_REPO="TelegramMessenger/TinyASR"
HF_REVISION="0b8ad96c026b90e3d47e20fa2b3d7b0c87a68239"
EN_MODEL_GZ_URL="https://huggingface.co/${HF_REPO}/resolve/${HF_REVISION}/models/en-ru-uk.tzf.gz"
EN_MODEL_GZ_SHA256="5215d4e6c90b9c119f1267862d83833ba5b6ea9c28c5df4ebefe4265e26f2f53"
EN_MODEL_SHA256="78ab8bfdf294829dcc804ec9403283bb9ce4e69483ea59812c49ea5934b7ee69"

VAD_MODEL_GZ_URL="https://huggingface.co/${HF_REPO}/resolve/${HF_REVISION}/models/silero_vad.onnx.gz"
VAD_MODEL_GZ_SHA256="4f4fd094f7d05a852d037c5c190c91fd2c0b87047f4f788da63ad7322e7fbc13"
VAD_MODEL_SHA256="f6f4407b41e05e277e7f5cfd9b9ae957b1dfe763c6076a934734c0b448e09b31"

# Pinned isolated Rust toolchain (aarch64-apple-darwin, supports edition = "2024")
RUST_VERSION="1.101.0"
RUST_DIST_DATE="2026-12-24"
RUST_BASE_URL="https://static.rust-lang.org/dist/${RUST_DIST_DATE}"
CARGO_TGZ="cargo-${RUST_VERSION}-aarch64-apple-darwin.tar.gz"
CARGO_SHA256="2ad3d4c41d9fef6d9624deae449940bfe8a4506e295bac6ede68b630a43235a6"
RUSTC_TGZ="rustc-${RUST_VERSION}-aarch64-apple-darwin.tar.gz"
RUSTC_SHA256="0c596470f1666ff106db0f1b62d4b1e5dc7e98d4be8f021fafdbcd7844c1b6b1"
RUST_STD_TGZ="rust-std-${RUST_VERSION}-aarch64-apple-darwin.tar.gz"
RUST_STD_SHA256="8a3fc16199a2e813da225c32db97f95b532933fadd78172784fc2fb8fda4d879"
RUST_COPYRIGHT_SHA256="6ff267b906703be75054cd9148037ad347f3afa78f189108e60bd9933a0e3766"

DL_DIR="${CACHE}/.downloads"
SRC_DIR="${CACHE}/.src/tinyasr-${TINYASR_COMMIT}"
TOOL_DIR="${CACHE}/.toolchain/rust-${RUST_VERSION}"
CARGO_HOME_DIR="${CACHE}/.toolchain/cargo-home"
TMP_DIR="${CACHE}/.tmp"

mkdir -p "$CACHE/include" "$DL_DIR" "$CACHE/.src" "$CACHE/.toolchain" "$CARGO_HOME_DIR" "$TMP_DIR"
lock="$CACHE/.fetch.lock"
if ! shlock -f "$lock" -p "$$"; then
    echo "TinyASR dependencies are already being prepared in $CACHE." >&2
    exit 1
fi
trap 'rm -f -- "$lock"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

verify_sha256() {
    file="$1"
    expected="$2"
    actual="$(shasum -a 256 "$file" | awk '{print $1}')"
    if [ "$actual" != "$expected" ]; then
        echo "error: SHA-256 mismatch for $file (expected $expected, got $actual)" >&2
        return 1
    fi
}

fetch_verified() {
    url="$1"
    dest="$2"
    expected="$3"
    if [ -f "$dest" ] && verify_sha256 "$dest" "$expected" >/dev/null 2>&1; then
        return 0
    fi
    part="${dest}.part"
    rm -f "$part"
    echo "Downloading $(basename "$dest")..."
    curl -fsSL --retry 3 --retry-delay 2 -o "$part" "$url"
    verify_sha256 "$part" "$expected"
    mv "$part" "$dest"
}

ensure_rust() {
    set -- "$TOOL_DIR"/lib/rustlib/aarch64-apple-darwin/lib/libstd-*.rlib
    if [ -x "$TOOL_DIR/bin/cargo" ] && [ -x "$TOOL_DIR/bin/rustc" ] && [ -r "$1" ]; then
        return 0
    fi
    echo "Installing isolated Rust ${RUST_VERSION} into $TOOL_DIR..."
    fetch_verified "${RUST_BASE_URL}/${CARGO_TGZ}" "${DL_DIR}/${CARGO_TGZ}" "$CARGO_SHA256"
    fetch_verified "${RUST_BASE_URL}/${RUSTC_TGZ}" "${DL_DIR}/${RUSTC_TGZ}" "$RUSTC_SHA256"
    fetch_verified "${RUST_BASE_URL}/${RUST_STD_TGZ}" "${DL_DIR}/${RUST_STD_TGZ}" "$RUST_STD_SHA256"

    extract_dir="${TMP_DIR}/rust-extract"
    rm -rf "$extract_dir" "$TOOL_DIR"
    mkdir -p "$extract_dir" "$TOOL_DIR"

    for pkg in "$CARGO_TGZ" "$RUSTC_TGZ" "$RUST_STD_TGZ"; do
        tar -xzf "${DL_DIR}/${pkg}" -C "$extract_dir"
        pkg_dir="${extract_dir}/${pkg%.tar.gz}"
        "$pkg_dir/install.sh" --prefix="$TOOL_DIR" --disable-ldconfig >/dev/null
    done
    rm -rf "$extract_dir"
}

ensure_source() {
    if [ -d "$SRC_DIR/.git" ]; then
        head="$(git -C "$SRC_DIR" rev-parse HEAD 2>/dev/null || true)"
        if [ "$head" = "$TINYASR_COMMIT" ]; then
            verify_sha256 "$SRC_DIR/include/tinyasr.h" "$TINYASR_HEADER_SHA256"
            verify_sha256 "$SRC_DIR/LICENSE" "$TINYASR_LICENSE_SHA256"
            verify_sha256 "$SRC_DIR/Cargo.toml" "$TINYASR_CARGO_TOML_SHA256"
            return 0
        fi
    fi
    echo "Fetching tinyasr source at ${TINYASR_COMMIT} (sparse checkout)..."
    rm -rf "$SRC_DIR"
    mkdir -p "$SRC_DIR"
    git -C "$SRC_DIR" init -q
    git -C "$SRC_DIR" remote add origin "$TINYASR_REPO"
    git -C "$SRC_DIR" sparse-checkout init --cone
    git -C "$SRC_DIR" sparse-checkout set src include
    # Top-level Cargo.toml and LICENSE are included automatically in cone mode.
    git -C "$SRC_DIR" fetch -q --depth 1 --filter=blob:none origin "$TINYASR_COMMIT"
    git -C "$SRC_DIR" checkout -q --detach "$TINYASR_COMMIT"

    head="$(git -C "$SRC_DIR" rev-parse HEAD)"
    if [ "$head" != "$TINYASR_COMMIT" ]; then
        echo "error: git HEAD mismatch (expected $TINYASR_COMMIT, got $head)" >&2
        exit 1
    fi
    verify_sha256 "$SRC_DIR/include/tinyasr.h" "$TINYASR_HEADER_SHA256"
    verify_sha256 "$SRC_DIR/LICENSE" "$TINYASR_LICENSE_SHA256"
    verify_sha256 "$SRC_DIR/Cargo.toml" "$TINYASR_CARGO_TOML_SHA256"
}

ensure_source

# Install header and upstream Apache-2.0 license
if [ ! -f "$CACHE/include/tinyasr.h" ] || ! verify_sha256 "$CACHE/include/tinyasr.h" "$TINYASR_HEADER_SHA256" >/dev/null 2>&1; then
    cp "$SRC_DIR/include/tinyasr.h" "$CACHE/include/tinyasr.h.part"
    verify_sha256 "$CACHE/include/tinyasr.h.part" "$TINYASR_HEADER_SHA256"
    mv "$CACHE/include/tinyasr.h.part" "$CACHE/include/tinyasr.h"
fi

if [ ! -f "$CACHE/LICENSE" ] || ! verify_sha256 "$CACHE/LICENSE" "$TINYASR_LICENSE_SHA256" >/dev/null 2>&1; then
    cp "$SRC_DIR/LICENSE" "$CACHE/LICENSE.part"
    verify_sha256 "$CACHE/LICENSE.part" "$TINYASR_LICENSE_SHA256"
    mv "$CACHE/LICENSE.part" "$CACHE/LICENSE"
fi

# Build libtinyasr.a if missing or stamp does not match pinned commit/Rust/target
BUILD_STAMP="${CACHE}/.libtinyasr.stamp"
WANT_STAMP="tinyasr=${TINYASR_COMMIT} rust=${RUST_VERSION} target=aarch64-apple-darwin macos=15.0 features=c-api"
if [ ! -f "$CACHE/libtinyasr.a" ] || [ ! -f "$BUILD_STAMP" ] || [ "$(cat "$BUILD_STAMP")" != "$WANT_STAMP" ]; then
    ensure_rust
    echo "Building libtinyasr.a (release, --features c-api, aarch64-apple-darwin, macOS 15.0+)..."
    CARGO_HOME="$CARGO_HOME_DIR" \
    RUSTC="$TOOL_DIR/bin/rustc" \
    MACOSX_DEPLOYMENT_TARGET=15.0 \
    "$TOOL_DIR/bin/cargo" build \
        --manifest-path "$SRC_DIR/Cargo.toml" \
        --target-dir "$SRC_DIR/target" \
        --release \
        --offline \
        --target aarch64-apple-darwin \
        --features c-api
    cp "$SRC_DIR/target/aarch64-apple-darwin/release/libtinyasr.a" "$CACHE/libtinyasr.a.part"
    mv "$CACHE/libtinyasr.a.part" "$CACHE/libtinyasr.a"
    printf '%s\n' "$WANT_STAMP" > "$BUILD_STAMP"
fi

# Copy Rust standard library copyright/license notices for redistribution
if [ ! -f "$CACHE/RUST_COPYRIGHT-library.html" ] || ! verify_sha256 "$CACHE/RUST_COPYRIGHT-library.html" "$RUST_COPYRIGHT_SHA256" >/dev/null 2>&1; then
    ensure_rust
    cp "$TOOL_DIR/share/doc/rust/COPYRIGHT-library.html" "$CACHE/RUST_COPYRIGHT-library.html.part"
    verify_sha256 "$CACHE/RUST_COPYRIGHT-library.html.part" "$RUST_COPYRIGHT_SHA256"
    mv "$CACHE/RUST_COPYRIGHT-library.html.part" "$CACHE/RUST_COPYRIGHT-library.html"
fi

# Fetch and unpack raw uncompressed en.bin (en-ru-uk.tzf) and sibling silero_vad.onnx
if [ ! -f "$CACHE/en.bin" ] || ! verify_sha256 "$CACHE/en.bin" "$EN_MODEL_SHA256" >/dev/null 2>&1; then
    fetch_verified "$EN_MODEL_GZ_URL" "${DL_DIR}/en-ru-uk.tzf.gz" "$EN_MODEL_GZ_SHA256"
    echo "Unpacking en.bin (raw en-ru-uk.tzf)..."
    gzip -dc "${DL_DIR}/en-ru-uk.tzf.gz" > "$CACHE/en.bin.part"
    verify_sha256 "$CACHE/en.bin.part" "$EN_MODEL_SHA256"
    mv "$CACHE/en.bin.part" "$CACHE/en.bin"
fi

if [ ! -f "$CACHE/silero_vad.onnx" ] || ! verify_sha256 "$CACHE/silero_vad.onnx" "$VAD_MODEL_SHA256" >/dev/null 2>&1; then
    fetch_verified "$VAD_MODEL_GZ_URL" "${DL_DIR}/silero_vad.onnx.gz" "$VAD_MODEL_GZ_SHA256"
    echo "Unpacking silero_vad.onnx..."
    gzip -dc "${DL_DIR}/silero_vad.onnx.gz" > "$CACHE/silero_vad.onnx.part"
    verify_sha256 "$CACHE/silero_vad.onnx.part" "$VAD_MODEL_SHA256"
    mv "$CACHE/silero_vad.onnx.part" "$CACHE/silero_vad.onnx"
fi

echo "Verified TinyASR artifacts in $CACHE:"
shasum -a 256 \
    "$CACHE/libtinyasr.a" \
    "$CACHE/include/tinyasr.h" \
    "$CACHE/en.bin" \
    "$CACHE/silero_vad.onnx" \
    "$CACHE/LICENSE" \
    "$CACHE/RUST_COPYRIGHT-library.html"
