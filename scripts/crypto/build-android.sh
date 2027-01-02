#!/usr/bin/env bash
# Builds crypto/ for Android (arm64-v8a, armeabi-v7a, x86_64; API 26, 16 KB pages) into crypto/target/android-jniLibs/<abi>/libbucks_crypto.so,
# which app/build.gradle.kts packages when it is there. Without it the app still builds; encrypted chats then report "unavailable".
# Needs rustup targets aarch64-linux-android armv7-linux-androideabi x86_64-linux-android, cargo-ndk, and an NDK
# (ANDROID_NDK_HOME, else ANDROID_NDK_LATEST_HOME as on GitHub runners, else the newest under $ANDROID_HOME/ndk).
set -euo pipefail
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
sdk="${ANDROID_HOME:-${ANDROID_SDK_ROOT:-$HOME/Library/Android/sdk}}"
if [ -z "${ANDROID_NDK_HOME:-}" ]; then
  if [ -n "${ANDROID_NDK_LATEST_HOME:-}" ]; then export ANDROID_NDK_HOME="$ANDROID_NDK_LATEST_HOME"
  else export ANDROID_NDK_HOME="$(ls -d "$sdk"/ndk/* 2>/dev/null | sort -V | tail -1)"; fi
fi
[ -d "${ANDROID_NDK_HOME:-}" ] || { echo "no Android NDK found (set ANDROID_NDK_HOME)" >&2; exit 1; }
echo "NDK: $ANDROID_NDK_HOME"
cd "$root/crypto"
out="$root/crypto/target/android-jniLibs"
rm -rf "$out"
cargo ndk -t arm64-v8a -t armeabi-v7a -t x86_64 --platform 26 -o "$out" build --release --lib --locked
find "$out" -name '*.so' -exec ls -l {} \;
