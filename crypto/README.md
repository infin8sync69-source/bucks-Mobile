# crypto: the core of Bucks encrypted chats

A small Rust crate around [OpenMLS](https://github.com/openmls/openmls) 0.10 (MLS, RFC 9420) with its RustCrypto provider, exported to
Kotlin and Swift with [UniFFI](https://github.com/mozilla/uniffi-rs) 0.33. It adds no cipher of its own. The whole design, the server
side and the app flow are in [docs/E2EE_ARCHITECTURE.md](../docs/E2EE_ARCHITECTURE.md); this file is about building it.

## Layout
- `src/lib.rs`: `MlsClient` (one per phone and profile), `safety_number`, `crypto_version`. `src/tests.rs`: the unit tests.
- `Cargo.toml` pins every direct dependency to an exact version; `Cargo.lock` is committed; builds use `--locked`.
- `rust-toolchain.toml`: the Rust version (1.101.0). `.cargo/config.toml`: 16 KB page alignment for the Android libraries.
- `uniffi.toml`: binding names (Kotlin package `com.bucks.crypto`, Swift module `BucksCrypto` over the C module `BucksCryptoFFI`).

## Keys at rest
The crate never writes a file. `MlsClient.exportState()` returns the signing key and every group secret as one blob; the app seals it
with AES-256-GCM under a wrapping key held by the Android Keystore (non-exportable) or the iOS Keychain (this device only) and hands
it back to `MlsClient.restore` at the next start. The blob is the serialised OpenMLS memory store (length-prefixed key/value pairs,
sorted, behind the magic `BKMLS\0\1\0`). Forward secrecy relies on the app overwriting the old sealed blob after each change.

## Commands
```sh
. "$HOME/.cargo/env"
cd crypto && cargo test --locked            # unit tests: two members exchange messages, a member is added and removed, a wrong key fails, ...
scripts/crypto/bindings.sh                  # regenerate the committed bindings after changing src/ (CI: --check)
scripts/crypto/build-android.sh             # crypto/target/android-jniLibs/<abi>/libbucks_crypto.so (cargo-ndk, API 26)
scripts/crypto/build-apple.sh               # ios/Frameworks/BucksCryptoFFI.xcframework (iOS, Simulator, macOS)
```

## What is committed, and why
- Committed: the Rust source, `Cargo.lock`, and the generated bindings (`app/src/main/uniffi/com/bucks/crypto/bucks_crypto.kt`,
  `ios/Sources/BucksCrypto/BucksCrypto.swift`). They are text, small, and reviewable in a diff, and they let both apps compile without
  Rust. `crypto-ci.yml` fails if they drift from `src/`.
- Not committed: the native libraries. The Android `.so` files are ~2.5 MB per ABI, the iOS static libraries ~55 MB per architecture
  (the xcframework is ~210 MB), the repo is public, and CI builds them reliably (`.github/actions/crypto`, cached). The cost: every
  Android and iOS build job needs Rust, and a local build without running the scripts has no encrypted chats (the apps then show
  "Encrypted message, update Bucks to read it" and never start one).
