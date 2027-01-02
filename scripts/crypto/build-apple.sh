#!/usr/bin/env bash
# Builds crypto/ as a static-library xcframework for the iOS app and the Swift package: ios/Frameworks/BucksCryptoFFI.xcframework with
# iOS (arm64), iOS Simulator (arm64, plus x86_64 when that Rust target is installed) and macOS (arm64 + x86_64, for `swift build` / `swift
# test`). ios/Package.swift adds the BucksCrypto target only when the xcframework exists, so without it everything still builds and
# encrypted chats report "unavailable". Not committed (hundreds of MB); CI builds it. Needs Xcode and the rustup targets
# aarch64-apple-ios aarch64-apple-ios-sim aarch64-apple-darwin x86_64-apple-darwin.
set -euo pipefail
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$root/crypto"
export IPHONEOS_DEPLOYMENT_TARGET=17.0 MACOSX_DEPLOYMENT_TARGET=14.0
installed="$(rustup target list --installed)"
build() { cargo build --release --lib --locked --target "$1"; }
for t in aarch64-apple-ios aarch64-apple-ios-sim aarch64-apple-darwin x86_64-apple-darwin; do build "$t"; done
sim_x86=0; if grep -qx x86_64-apple-ios <<<"$installed"; then build x86_64-apple-ios; sim_x86=1; fi
lib=libbucks_crypto.a
work="$root/crypto/target/apple"; rm -rf "$work"; mkdir -p "$work/ios" "$work/sim" "$work/macos" "$work/headers/BucksCryptoFFI"
cp "target/aarch64-apple-ios/release/$lib" "$work/ios/$lib"
if [ "$sim_x86" = 1 ]; then lipo -create "target/aarch64-apple-ios-sim/release/$lib" "target/x86_64-apple-ios/release/$lib" -output "$work/sim/$lib"
else cp "target/aarch64-apple-ios-sim/release/$lib" "$work/sim/$lib"; fi
lipo -create "target/aarch64-apple-darwin/release/$lib" "target/x86_64-apple-darwin/release/$lib" -output "$work/macos/$lib"
# The C side of the Swift bindings (the Swift side is committed: scripts/crypto/bindings.sh).
host=target/aarch64-apple-darwin/release/libbucks_crypto.dylib
cargo run --quiet --release --locked --features cli --bin uniffi-bindgen -- generate --no-format --library "$host" --language swift --out-dir "$work/gen"
cp "$work/gen/BucksCryptoFFI.h" "$work/headers/BucksCryptoFFI/"
cp "$work/gen/BucksCryptoFFI.modulemap" "$work/headers/BucksCryptoFFI/module.modulemap"
cmp -s "$work/gen/BucksCrypto.swift" "$root/ios/Sources/BucksCrypto/BucksCrypto.swift" \
  || { echo "ios/Sources/BucksCrypto/BucksCrypto.swift is out of date: run scripts/crypto/bindings.sh" >&2; exit 1; }
out="$root/ios/Frameworks/BucksCryptoFFI.xcframework"; rm -rf "$out"
xcodebuild -create-xcframework \
  -library "$work/ios/$lib" -headers "$work/headers" \
  -library "$work/sim/$lib" -headers "$work/headers" \
  -library "$work/macos/$lib" -headers "$work/headers" \
  -output "$out"
echo "wrote $out"
