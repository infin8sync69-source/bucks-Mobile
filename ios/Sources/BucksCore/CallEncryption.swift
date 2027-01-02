import Foundation
import Security

/// Call media encryption, phase 1 (docs/E2EE_ARCHITECTURE.md §4, supabase/migrations/call_media_keys.sql). Same rules as Android's
/// CallEncryption.kt.
///
/// The caller's phone makes a random 256-bit key for each 1:1 call and offers it through the backend. The callee's new build answers
/// with answer_call_e2ee, which accepts the key in the same step as the answer; an old build answers with answer_call and the key is
/// never used. The caller connects only once the call is answered, and then asks the backend which key, if any, both phones use.
/// So both phones encrypt or neither does. Group rooms are never encrypted in phase 1.
public enum CallKey {
    public static let bytes = 32

    /// A new key: 32 bytes from the system's secure random (SecRandomCopyBytes), standard base64 (44 characters).
    public static func generate(fill: (inout [UInt8]) -> Bool = CallKey.secureRandom) -> String? {
        var buf = [UInt8](repeating: 0, count: bytes)
        guard fill(&buf) else { return nil }
        return Data(buf).base64EncodedString()
    }

    public static func secureRandom(_ buf: inout [UInt8]) -> Bool {
        let count = buf.count
        return buf.withUnsafeMutableBytes { SecRandomCopyBytes(kSecRandomDefault, count, $0.baseAddress!) } == errSecSuccess
    }

    /// True for exactly what `generate` makes (and what the backend accepts).
    public static func isValid(_ key: String?) -> Bool {
        guard let key, key.count == 44, key.hasSuffix("="),
              key.dropLast().allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "+" || $0 == "/") }),
              let data = Data(base64Encoded: key) else { return false }
        return data.count == bytes
    }
}

/// What the backend said to the caller's offer.
public enum CallKeyOffer: Sendable, Equatable {
    /// Stored: wait for the answer, then ask which key is in use.
    case stored
    /// Switch off, call no longer ringing, or a group room: connect without encryption now.
    case declined
    /// The backend doesn't have call encryption yet: connect without encryption now.
    case unsupported
    /// The offer may or may not have been stored (lost connection): wait for the answer and ask, like `stored`.
    case unknown
}

/// The same English copy as Android's res/values/strings_call_encryption.xml.
public enum CallEncryptionCopy {
    public static let lock = "Encrypted so the call provider can't listen in"
    public static let trouble = "Can't decrypt this call. Hang up and call again."
    public static let noAdd = "You can't add people to an encrypted call yet."
    public static let setupFailed = "Could not set up call encryption. Try again."
}

/// The pure decisions, kept apart from the network so both apps can test the same cases.
public enum CallEncryptionRules {
    /// The caller connects straight away only when it knows for sure no key was stored.
    public static func callerWaitsForAnswer(_ offer: CallKeyOffer) -> Bool { offer == .stored || offer == .unknown }

    public static func offerOutcome(stored: Bool?, error: Error?) -> CallKeyOffer {
        if let error { return Features.isMissingFunction(error) ? .unsupported : .unknown }
        return stored == true ? .stored : .declined
    }

    /// The key the room uses, or nil for an unencrypted room. A malformed key from the server is a failure, never a silent downgrade.
    public static func mediaKey(_ fromServer: String?) throws -> String? {
        guard let fromServer, !fromServer.isEmpty else { return nil }
        guard CallKey.isValid(fromServer) else { throw CallError(CallEncryptionCopy.setupFailed) }
        return fromServer
    }

    /// The lock line shows only while the room really is encrypted and the other phone's media is decrypting.
    public static func showLock(encryptedRoom: Bool, decryptTrouble: Bool) -> Bool { encryptedRoom && !decryptTrouble }
}

/// One call's encryption state on this phone, kept across reconnects so a retry never offers a second key.
public final class CallEncryptionSession: @unchecked Sendable {
    private let callId: String
    private let lock = NSLock()
    private var offer: CallKeyOffer?

    public init(callId: String) { self.callId = callId }

    private struct Offered: Decodable { var stored: Bool? }
    private struct KeyReply: Decodable { var mediaKey: String? }

    /// Caller: offers a key (once per call), then, unless the offer was plainly refused, waits with `awaitAnswered` and returns the key
    /// both phones use, or nil for an unencrypted call. Throws when the answer can't be read (the caller must not guess).
    public func forOutgoing(awaitAnswered: () async throws -> Void) async throws -> String? {
        var outcome = lock.withLock { offer }
        if outcome == nil {
            guard let key = CallKey.generate() else { throw CallError(CallEncryptionCopy.setupFailed) }
            do {
                let r: Offered = try await Backend.shared.rpc("offer_call_key", ["p_call": callId, "p_key": key])
                outcome = CallEncryptionRules.offerOutcome(stored: r.stored, error: nil)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                outcome = CallEncryptionRules.offerOutcome(stored: nil, error: error)
            }
            let settled = outcome
            lock.withLock { offer = settled }
        }
        guard let outcome, CallEncryptionRules.callerWaitsForAnswer(outcome) else { return nil }
        try await awaitAnswered()
        return try await readKey()
    }

    /// Callee: answers the call. A new backend answers and hands over the key in one step; an old one only has answer_call, and the call
    /// stays unencrypted. `alreadyAnswered` is true on a reconnect, when only the key is read again.
    public func forIncoming(alreadyAnswered: Bool) async throws -> String? {
        if alreadyAnswered { return try await readKey() }
        do {
            let r: KeyReply = try await Backend.shared.rpc("answer_call_e2ee", ["p_call": callId])
            return try CallEncryptionRules.mediaKey(r.mediaKey)
        } catch let error where Features.isMissingFunction(error) {
            _ = try await Backend.shared.answerCall(callId: callId)
            return nil
        }
    }

    private func readKey() async throws -> String? {
        do {
            let r: KeyReply = try await Backend.shared.rpc("call_media_key", ["p_call": callId])
            return try CallEncryptionRules.mediaKey(r.mediaKey)
        } catch let error where Features.isMissingFunction(error) {
            return nil
        }
    }
}
