import Foundation
import Testing
@testable import BucksCore

/// Scam Shield: every case in testdata/scam_shield_vectors.json, the same file Android's ScamShieldTest runs.
struct ScamShieldTests {
    private struct Vector: Decodable { var lang: String; var text: String; var flagged: Bool; var reason: String? }
    private struct File: Decodable { var cases: [Vector] }

    private func vectors() throws -> [Vector] {
        // ios/Tests/BucksCoreTests/ScamShieldTests.swift -> repo root
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let data = try Data(contentsOf: root.appendingPathComponent("testdata/scam_shield_vectors.json"))
        return try JSONDecoder().decode(File.self, from: data).cases
    }

    @Test func sharedVectors() throws {
        let cases = try vectors()
        #expect(cases.count >= 60)
        let failures = cases.compactMap { c -> String? in
            let got = ScamShield.check(c.text)?.rawValue
            let ok = c.flagged ? (got != nil && (c.reason == nil || c.reason == got)) : got == nil
            return ok ? nil : "[\(c.lang)] \"\(c.text)\": expected \(c.flagged ? c.reason ?? "flagged" : "not flagged"), got \(got ?? "not flagged")"
        }
        #expect(failures.isEmpty, "\(failures.joined(separator: "\n"))")
    }

    @Test func emptyAndDigits() {
        #expect(ScamShield.check(nil) == nil); #expect(ScamShield.check("   ") == nil)
        #expect(ScamShield.normalize("OTP ४८२१") == "otp 4821")
        #expect(ScamShield.osa("phonpe", "phonepe") == 1); #expect(ScamShield.osa("flipkrat", "flipkart") == 1)
    }
}
