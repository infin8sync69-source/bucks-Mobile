#!/usr/bin/env bash
# Regenerates the UniFFI bindings the apps compile against, from crypto/ (the Rust core of encrypted chats, docs/E2EE_ARCHITECTURE.md):
#   app/src/main/uniffi/com/bucks/crypto/bucks_crypto.kt   (Kotlin, JNA)
#   ios/Sources/BucksCrypto/BucksCrypto.swift               (Swift; its C header and module map go into the xcframework, build-apple.sh)
# They are committed so the apps build without Rust. After changing crypto/src, run this and commit the result.
#   scripts/crypto/bindings.sh           write them
#   scripts/crypto/bindings.sh --check   fail if the committed ones differ from what crypto/src generates (CI)
set -euo pipefail
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$root/crypto"
# The bindings profile (Cargo.toml): release code, unstripped, so the UniFFI metadata is still in the library on Linux too.
cargo build --profile bindings --lib --locked
case "$(uname -s)" in Darwin) lib=target/bindings/libbucks_crypto.dylib ;; *) lib=target/bindings/libbucks_crypto.so ;; esac
out="$(mktemp -d)"; trap 'rm -rf "$out"' EXIT
gen() { cargo run --quiet --release --locked --features cli --bin uniffi-bindgen -- generate --no-format --library "$lib" --language "$1" --out-dir "$out/$1"; }
gen kotlin
gen swift
kt="$root/app/src/main/uniffi/com/bucks/crypto/bucks_crypto.kt"
sw="$root/ios/Sources/BucksCrypto/BucksCrypto.swift"
if [ "${1:-}" = "--check" ]; then
  ok=0
  cmp -s "$out/kotlin/com/bucks/crypto/bucks_crypto.kt" "$kt" || { echo "::error::$kt is out of date: run scripts/crypto/bindings.sh"; ok=1; }
  cmp -s "$out/swift/BucksCrypto.swift" "$sw" || { echo "::error::$sw is out of date: run scripts/crypto/bindings.sh"; ok=1; }
  [ "$ok" = 0 ] && echo "bindings: up to date"
  exit "$ok"
fi
mkdir -p "$(dirname "$kt")" "$(dirname "$sw")"
cp "$out/kotlin/com/bucks/crypto/bucks_crypto.kt" "$kt"
cp "$out/swift/BucksCrypto.swift" "$sw"
echo "wrote $kt and $sw"
