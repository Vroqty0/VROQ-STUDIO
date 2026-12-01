#!/usr/bin/env bash
# Cross-compiles engine/rust_core for Android and places libvroq_core.so into
# apps/mobile/android/app/src/main/jniLibs/<abi>/ (packaged automatically).
#
# Requires: Rust (rustup), Android NDK (ANDROID_NDK_HOME), cargo-ndk.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="$ROOT/apps/mobile/android/app/src/main/jniLibs"

if [ -z "${ANDROID_NDK_HOME:-}" ]; then
  echo "ANDROID_NDK_HOME is not set (Android Studio > SDK Manager > NDK)." >&2
  exit 1
fi
command -v cargo-ndk >/dev/null || cargo install cargo-ndk --locked
rustup target add aarch64-linux-android armv7-linux-androideabi x86_64-linux-android

mkdir -p "$OUT"
cd "$ROOT/engine/rust_core"
cargo ndk -t arm64-v8a -t armeabi-v7a -t x86_64 -o "$OUT" build --release
find "$OUT" -name 'libvroq_core.so' -exec ls -l {} \;
