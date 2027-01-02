// swift-tools-version:5.10
import Foundation
import PackageDescription

// BucksCore: Foundation-only logic (models, Supabase REST, dispatch state machine). BucksUI: the SwiftUI screens.
// Both build on macOS as well as iOS so they can be compiled and tested without an iOS SDK. The app target (ios/App)
// adds Firebase sign-in and the iOS entry point; see ios/README.md.
//
// Encrypted chats (docs/E2EE_ARCHITECTURE.md): BucksCrypto is the Rust core (crypto/) through its UniFFI Swift bindings, linked from
// Frameworks/BucksCryptoFFI.xcframework. That framework is built, not committed (scripts/crypto/build-apple.sh; CI builds it first).
// Without it the package still builds: BucksCore checks `canImport(BucksCrypto)` and encrypted chats report "unavailable".
let cryptoFramework = "Frameworks/BucksCryptoFFI.xcframework"
let hasCrypto = FileManager.default.fileExists(atPath: URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent(cryptoFramework).path)

var targets: [Target] = [
    .target(name: "BucksCore", dependencies: hasCrypto ? ["BucksCrypto"] : []),
    .target(name: "BucksUI", dependencies: ["BucksCore"], resources: [.process("Resources")]),
    // macOS-only harness: runs the real screens against an in-process fake Supabase so they can be exercised and screenshotted without Xcode.
    .executableTarget(name: "BucksMacPreview", dependencies: ["BucksCore", "BucksUI"]),
    .testTarget(name: "BucksCoreTests", dependencies: ["BucksCore"]),
]
if hasCrypto {
    targets += [
        .binaryTarget(name: "BucksCryptoFFI", path: cryptoFramework),
        .target(name: "BucksCrypto", dependencies: ["BucksCryptoFFI"], path: "Sources/BucksCrypto"),
    ]
}

let package = Package(
    name: "Bucks",
    defaultLocalization: "en",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "BucksCore", targets: ["BucksCore"]),
        .library(name: "BucksUI", targets: ["BucksUI"]),
    ],
    targets: targets
)
