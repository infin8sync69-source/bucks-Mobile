import Foundation

// Encrypted direct chats, Phase E1 (docs/E2EE_ARCHITECTURE.md §3): the pure parts, the same as Android's data/e2ee. Nothing here touches
// the network, the keychain or the crypto core, so it is unit tested on its own (E2eeLogicTests).

/// `messages.body` of an encrypted message: "mls1:" and the MLS message in standard base64, nothing else.
public enum E2eeEnvelope {
    public static let prefix = "mls1:"

    public static func encode(_ mls: Data) -> String { prefix + mls.base64EncodedString() }

    /// True for a well-formed envelope (the same shape the server's e2ee_envelope() accepts).
    public static func isEnvelope(_ body: String) -> Bool { decode(body) != nil }

    /// The MLS bytes of an envelope, or nil when `body` is readable text.
    public static func decode(_ body: String) -> Data? {
        guard body.hasPrefix(prefix) else { return nil }
        let b64 = body.dropFirst(prefix.count)
        guard !b64.isEmpty, b64.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "+" || $0 == "/" || $0 == "=") }) else { return nil }
        return Data(base64Encoded: String(b64))
    }
}

/// What travels inside the MLS message, as UTF-8 JSON: `{"v":1,"text":"…","card":{"kind","id"},"file":{…}}`. Unknown keys are ignored.
public struct E2eePayload: Codable, Hashable, Sendable {
    public struct Card: Codable, Hashable, Sendable {
        public var kind: String
        public var id: String
        public init(kind: String, id: String) { self.kind = kind; self.id = id.lowercased() }
    }
    /// A file in the chat-e2ee bucket, sealed with AES-256-GCM under `key` and `nonce` (base64; the tag is appended to the bytes).
    public struct File: Codable, Hashable, Sendable {
        public var path: String
        public var name: String
        public var mime: String
        public var size: Int
        public var width: Int?
        public var height: Int?
        public var key: String
        public var nonce: String
        public init(path: String, name: String, mime: String, size: Int, width: Int? = nil, height: Int? = nil, key: String, nonce: String) {
            self.path = path; self.name = name; self.mime = mime; self.size = size; self.width = width; self.height = height; self.key = key; self.nonce = nonce
        }
    }

    public static let maxBytes = 8000

    public var v: Int
    public var text: String
    public var card: Card?
    public var file: File?

    public init(text: String, card: Card? = nil, file: File? = nil) { v = 1; self.text = text; self.card = card; self.file = file }

    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: K.self)
        v = (try? c.decodeIfPresent(Int.self, forKey: .v)) ?? 1
        text = (try? c.decodeIfPresent(String.self, forKey: .text)) ?? ""
        card = try? c.decodeIfPresent(Card.self, forKey: .card)
        file = try? c.decodeIfPresent(File.self, forKey: .file)
    }
    private enum K: String, CodingKey { case v, text, card, file }

    public enum TooLong: Error { case tooLong }

    /// The bytes to encrypt; throws when they are over `maxBytes`.
    public func encoded() throws -> Data {
        let e = JSONEncoder(); e.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let d = try e.encode(self)
        if d.count > Self.maxBytes { throw TooLong.tooLong }
        return d
    }

    /// Nil for anything that isn't a payload (v must be 1 or later).
    public static func decoded(_ d: Data) -> E2eePayload? {
        guard let p = try? JSONDecoder().decode(E2eePayload.self, from: d), p.v >= 1 else { return nil }
        return p
    }
}

/// The English copy, the same as Android's strings_e2ee.xml.
public enum E2eeCopy {
    public static let cantReadUpdate = "Encrypted message, update Bucks to read it"
    public static let cantReadHere = "Encrypted message this phone can't read"
    public static let inboxPreview = "Encrypted message"
    public static let pushText = "New encrypted message"
    public static let header = "End-to-end encrypted"
    public static let settingUp = "Setting up encryption. Try again in a moment."
    public static let updateToSend = "This chat is end-to-end encrypted. Update Bucks to send messages here."
    public static let safetyTitle = "Safety number"
    public static func safetyExplain(_ name: String) -> String {
        "Compare this number with \(name)'s phone, in person or by scanning their code. If they match, nobody else can read this chat."
    }
    public static let historyWarning = "Messages are stored only on this phone. If you lose it or reinstall Bucks, your encrypted chat history can't be recovered."
    public static let scan = "Scan their code"
    public static let match = "Numbers match"
    public static func mismatch(_ name: String) -> String { "Numbers don't match. \(name) may have a new phone, or someone may be in the middle." }
    public static let notACode = "That isn't a Bucks safety number code."
    public static let tooLong = "This message is too long to send encrypted. Split it into shorter messages."
}

/// The rules both apps follow.
public enum E2eeRules {
    /// Whether a chat should be encrypted: a direct chat, the switch on, this build carries the crypto core, and both people have a
    /// registered phone (i.e. run a build that can read it).
    public static func shouldEncrypt(kind: String, switchOn: Bool, nativeAvailable: Bool, meHasDevice: Bool, peerHasDevice: Bool) -> Bool {
        kind == "DIRECT" && switchOn && nativeAvailable && meHasDevice && peerHasDevice
    }

    /// What a message shows when this phone can't decrypt it: a build without the core asks for an update; otherwise the key isn't here.
    public static func unreadableText(nativeAvailable: Bool) -> String { nativeAvailable ? E2eeCopy.cantReadHere : E2eeCopy.cantReadUpdate }

    /// The inbox line for a last message: an envelope says "Encrypted message".
    public static func inboxPreview(_ lastBody: String?) -> String? {
        guard let b = lastBody else { return nil }
        return b.hasPrefix(E2eeEnvelope.prefix) ? E2eeCopy.inboxPreview : b
    }

    /// A push body that carries an envelope (an older server) is never shown as such.
    public static func pushBody(_ body: String) -> String { body.hasPrefix(E2eeEnvelope.prefix) ? E2eeCopy.pushText : body }

    /// The server's refusals, in words; nil for anything else.
    public static func sendError(code: String?) -> String? {
        switch code {
        case "BK_E2EE_REQUIRED": E2eeCopy.updateToSend
        case "BK_E2EE_NOT_ON", "BK_E2EE_NOT_IN", "BK_E2EE_EPOCH": E2eeCopy.settingUp
        default: nil
        }
    }
}

/// The 60-digit safety number as people read it, and the QR code that carries it.
public enum SafetyNumber {
    public static let qrPrefix = "bucks-sn:1:"

    /// 12 groups of 5 digits; empty unless `digits` is exactly 60 digits.
    public static func groups(_ digits: String) -> [String] {
        guard isValid(digits) else { return [] }
        let a = Array(digits)
        return stride(from: 0, to: 60, by: 5).map { String(a[$0..<$0 + 5]) }
    }
    public static func isValid(_ digits: String) -> Bool { digits.count == 60 && digits.allSatisfy { $0.isASCII && $0.isNumber } }
    public static func qrPayload(_ digits: String) -> String { qrPrefix + digits }

    /// The digits in a scanned code (spaces allowed), or nil when it isn't one.
    public static func parse(_ scanned: String) -> String? {
        let s = scanned.trimmingCharacters(in: .whitespacesAndNewlines)
        guard s.hasPrefix(qrPrefix) else { return nil }
        let d = String(s.dropFirst(qrPrefix.count).filter { !$0.isWhitespace })
        return isValid(d) ? d : nil
    }

    /// nil: not a safety number code; true/false: it matches mine or not.
    public static func compare(mine: String, scanned: String) -> Bool? { parse(scanned).map { $0 == mine } }
}
