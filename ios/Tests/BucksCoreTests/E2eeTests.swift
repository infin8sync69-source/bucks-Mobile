import Foundation
import Testing
@testable import BucksCore
#if canImport(BucksCrypto)
import BucksCrypto
#endif

/// Encrypted direct chats (E1): the pure rules, the same as Android's E2eeLogicTest, plus the sealed storage and attachments.
struct E2eeTests {
    @Test func envelopeRoundTrip() {
        let bytes = Data((0..<200).map { UInt8($0 % 251) })
        let body = E2eeEnvelope.encode(bytes)
        #expect(body.hasPrefix("mls1:"))
        #expect(E2eeEnvelope.decode(body) == bytes)
        #expect(E2eeEnvelope.isEnvelope(body))
        #expect(!E2eeEnvelope.isEnvelope("hello"))
        #expect(!E2eeEnvelope.isEnvelope("mls1:"))
        #expect(!E2eeEnvelope.isEnvelope("mls1:not base64!"))
        #expect(!E2eeEnvelope.isEnvelope("Look: mls1:AAAA"))
    }

    @Test func payloadRoundTripAndLimit() throws {
        let p = E2eePayload(text: "नमस्ते, see this", card: .init(kind: "listing", id: "0190A1B2-0000-7000-8000-00000000000A"),
                            file: .init(path: "c/f.bin", name: "a.jpg", mime: "image/jpeg", size: 10, width: 4, height: 3, key: "k", nonce: "n"))
        let d = try p.encoded()
        #expect(E2eePayload.decoded(d) == p)
        #expect(p.card?.id == "0190a1b2-0000-7000-8000-00000000000a")
        // Unknown keys are ignored; a missing v counts as 1; v 0 is not a payload.
        #expect(E2eePayload.decoded(Data(#"{"v":1,"text":"hi","later":true}"#.utf8))?.text == "hi")
        #expect(E2eePayload.decoded(Data(#"{"text":"hi"}"#.utf8))?.v == 1)
        #expect(E2eePayload.decoded(Data(#"{"v":0,"text":"hi"}"#.utf8)) == nil)
        #expect(E2eePayload.decoded(Data("not json".utf8)) == nil)
        #expect(throws: E2eePayload.TooLong.self) { try E2eePayload(text: String(repeating: "अ", count: 3000)).encoded() }
        #expect((try? E2eePayload(text: String(repeating: "a", count: 7000)).encoded()) != nil)
    }

    @Test func whenAChatIsEncrypted() {
        #expect(E2eeRules.shouldEncrypt(kind: "DIRECT", switchOn: true, nativeAvailable: true, meHasDevice: true, peerHasDevice: true))
        #expect(!E2eeRules.shouldEncrypt(kind: "GROUP", switchOn: true, nativeAvailable: true, meHasDevice: true, peerHasDevice: true))
        #expect(!E2eeRules.shouldEncrypt(kind: "LISTING", switchOn: true, nativeAvailable: true, meHasDevice: true, peerHasDevice: true))
        #expect(!E2eeRules.shouldEncrypt(kind: "DIRECT", switchOn: false, nativeAvailable: true, meHasDevice: true, peerHasDevice: true))
        #expect(!E2eeRules.shouldEncrypt(kind: "DIRECT", switchOn: true, nativeAvailable: false, meHasDevice: true, peerHasDevice: true))
        #expect(!E2eeRules.shouldEncrypt(kind: "DIRECT", switchOn: true, nativeAvailable: true, meHasDevice: true, peerHasDevice: false))
    }

    @Test func fallbackCopy() {
        #expect(E2eeRules.unreadableText(nativeAvailable: false) == "Encrypted message, update Bucks to read it")
        #expect(E2eeRules.unreadableText(nativeAvailable: true) == "Encrypted message this phone can't read")
        #expect(E2eeRules.inboxPreview("mls1:AAAA") == "Encrypted message")
        #expect(E2eeRules.inboxPreview("hi") == "hi")
        #expect(E2eeRules.inboxPreview(nil) == nil)
        #expect(E2eeRules.pushBody("mls1:AAAA") == "New encrypted message")
        #expect(E2eeRules.sendError(code: "BK_E2EE_REQUIRED") == "This chat is end-to-end encrypted. Update Bucks to send messages here.")
        #expect(E2eeRules.sendError(code: "BK_OTHER") == nil)
    }

    @Test func safetyNumberFormattingAndCompare() {
        let digits = String((0..<60).map { Character(String($0 % 10)) })
        let g = SafetyNumber.groups(digits)
        #expect(g.count == 12 && g.allSatisfy { $0.count == 5 } && g.joined() == digits)
        #expect(SafetyNumber.groups("123").isEmpty)
        let qr = SafetyNumber.qrPayload(digits)
        #expect(qr == "bucks-sn:1:" + digits)
        #expect(SafetyNumber.compare(mine: digits, scanned: qr) == true)
        #expect(SafetyNumber.compare(mine: digits, scanned: " " + qr + "\n") == true)
        var other = Array(digits); other[59] = other[59] == "0" ? "1" : "0"
        #expect(SafetyNumber.compare(mine: digits, scanned: SafetyNumber.qrPayload(String(other))) == false)
        #expect(SafetyNumber.compare(mine: digits, scanned: "https://bucks.app/p/x") == nil)
        #expect(SafetyNumber.compare(mine: digits, scanned: "bucks-sn:1:12345") == nil)
    }

    @Test func vaultSealsStateAndPlaintext() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("e2ee-test-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let vault = E2eeVault(keys: E2eeMemoryKey(), root: dir)
        try vault.saveState(Data("secret state".utf8), profile: "p1")
        #expect(vault.loadState(profile: "p1") == Data("secret state".utf8))
        let onDisk = try Data(contentsOf: dir.appendingPathComponent("state/p1.bin"))
        #expect(onDisk.range(of: Data("secret".utf8)) == nil)
        vault.savePlain(E2eePayload(text: "hello"), message: "m1")
        #expect(vault.plain(message: "m1")?.text == "hello")
        #expect(vault.plain(message: "m2") == nil)
        // Another wrapping key can't open them.
        #expect(E2eeVault(keys: E2eeMemoryKey(), root: dir).loadState(profile: "p1") == nil)
    }

    @Test func attachmentsSealAndOpen() throws {
        let file = Data((0..<5000).map { UInt8($0 % 256) })
        let s = try E2eeFiles.seal(file)
        #expect(s.bytes.count == file.count + 16)
        #expect(try E2eeFiles.open(s.bytes, key: s.key, nonce: s.nonce) == file)
        var bad = s.bytes; bad[10] ^= 1
        #expect(throws: (any Error).self) { try E2eeFiles.open(bad, key: s.key, nonce: s.nonce) }
        #expect(throws: (any Error).self) { try E2eeFiles.open(s.bytes, key: try E2eeFiles.seal(file).key, nonce: s.nonce) }
    }

    #if canImport(BucksCrypto)
    /// The real core through the Swift bindings: Alice starts a group with Bob, they exchange a payload, and both see one safety number.
    @Test func mlsRoundTripThroughTheBindings() throws {
        let a = "0190a1b2-0000-7000-8000-00000000000a", b = "0190a1b2-0000-7000-8000-00000000000b"
        let alice = try MlsClient(profileId: a), bob = try MlsClient(profileId: b)
        let start = try alice.createGroup(peers: [PeerKeyPackage(profileId: b, identityKey: bob.identityKey(), keyPackage: try bob.keyPackage())])
        _ = try alice.confirm(groupId: start.groupId)
        #expect(try bob.join(welcome: start.welcome, allowedProfiles: [a, b]) == start.groupId)
        let p = E2eePayload(text: "hi bob", card: .init(kind: "post", id: "0190a1b2-0000-7000-8000-0000000000ff"))
        let body = E2eeEnvelope.encode(try alice.encrypt(groupId: start.groupId, plaintext: try p.encoded()))
        let got = try bob.decrypt(groupId: start.groupId, ciphertext: E2eeEnvelope.decode(body)!)
        #expect(got.senderProfileId == a)
        #expect(E2eePayload.decoded(got.plaintext) == p)
        // State survives a restore.
        let bob2 = try MlsClient.restore(state: bob.exportState())
        let again = try bob2.decrypt(groupId: start.groupId, ciphertext: try alice.encrypt(groupId: start.groupId, plaintext: Data("two".utf8)))
        #expect(again.plaintext == Data("two".utf8))
        let n1 = try safetyNumber(myProfileId: a, myIdentityKeys: [alice.identityKey()], theirProfileId: b, theirIdentityKeys: [bob.identityKey()])
        let n2 = try safetyNumber(myProfileId: b, myIdentityKeys: [bob.identityKey()], theirProfileId: a, theirIdentityKeys: [alice.identityKey()])
        #expect(n1 == n2 && SafetyNumber.groups(n1).count == 12)
        #expect(E2eeNative.available)
    }
    #endif
}
