import Foundation
import Testing
@testable import BucksCore

/// Call encryption's pure rules. Same cases as Android's CallEncryptionTest.
struct CallEncryptionTests {
    private let fixed = "AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8="

    @Test func aNewKeyIs32RandomBytesInStandardBase64() throws {
        let k = try #require(CallKey.generate())
        #expect(k.count == 44)
        #expect(Data(base64Encoded: k)?.count == 32)
        #expect(CallKey.isValid(k))
        #expect(k != CallKey.generate())
    }

    @Test func theKeyEncodesTheRandomBytesExactly() {
        let key = CallKey.generate { buf in
            for i in buf.indices { buf[i] = UInt8(i) }
            return true
        }
        #expect(key == fixed)
    }

    @Test func noKeyWhenTheSystemRandomFails() {
        #expect(CallKey.generate { _ in false } == nil)
    }

    @Test func onlyWellFormedKeysAreValid() {
        #expect(CallKey.isValid(fixed))
        #expect(!CallKey.isValid(nil))
        #expect(!CallKey.isValid(""))
        #expect(!CallKey.isValid(String(fixed.dropLast())))
        #expect(!CallKey.isValid(fixed.replacingOccurrences(of: "A", with: "-")))
        #expect(!CallKey.isValid(Data(count: 16).base64EncodedString()))
    }

    @Test func theCallerWaitsForTheAnswerUnlessTheOfferWasPlainlyRefused() {
        #expect(CallEncryptionRules.callerWaitsForAnswer(.stored))
        #expect(CallEncryptionRules.callerWaitsForAnswer(.unknown))
        #expect(!CallEncryptionRules.callerWaitsForAnswer(.declined))
        #expect(!CallEncryptionRules.callerWaitsForAnswer(.unsupported))
    }

    @Test func theOfferOutcomeFollowsTheServer() {
        #expect(CallEncryptionRules.offerOutcome(stored: true, error: nil) == .stored)
        #expect(CallEncryptionRules.offerOutcome(stored: false, error: nil) == .declined)
        #expect(CallEncryptionRules.offerOutcome(stored: nil, error: nil) == .declined)
        let missing = BackendError.http(status: 404, body: #"{"code":"PGRST202","message":"Could not find the function public.offer_call_key"}"#)
        #expect(CallEncryptionRules.offerOutcome(stored: nil, error: missing) == .unsupported)
        #expect(CallEncryptionRules.offerOutcome(stored: nil, error: BackendError.transport("timeout")) == .unknown)
    }

    @Test func aKeyFromTheServerIsUsedOnlyWhenWellFormed() throws {
        #expect(try CallEncryptionRules.mediaKey(fixed) == fixed)
        #expect(try CallEncryptionRules.mediaKey(nil) == nil)
        #expect(try CallEncryptionRules.mediaKey("") == nil)
        #expect(throws: CallError.self) { try CallEncryptionRules.mediaKey("garbage") }
    }

    @Test func theLockShowsOnlyForAWorkingEncryptedCall() {
        #expect(CallEncryptionRules.showLock(encryptedRoom: true, decryptTrouble: false))
        #expect(!CallEncryptionRules.showLock(encryptedRoom: true, decryptTrouble: true))
        #expect(!CallEncryptionRules.showLock(encryptedRoom: false, decryptTrouble: false))
    }

    @Test func theCopyMatchesAndroid() throws {
        // ios/Tests/BucksCoreTests/CallEncryptionTests.swift -> repo root
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let xml = try String(contentsOf: root.appendingPathComponent("app/src/main/res/values/strings_call_encryption.xml"), encoding: .utf8)
            .replacingOccurrences(of: "\\'", with: "'")
        for line in [CallEncryptionCopy.lock, CallEncryptionCopy.trouble, CallEncryptionCopy.noAdd] {
            #expect(xml.contains(">\(line)<"), "\(line) is not in strings_call_encryption.xml")
        }
    }
}
