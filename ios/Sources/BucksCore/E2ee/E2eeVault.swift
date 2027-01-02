import Foundation
import CryptoKit
import Security

/// Where the wrapping key lives. The app uses the Keychain; tests use memory.
public protocol E2eeKeyStore: Sendable {
    /// The 256-bit wrapping key, made on first use.
    func wrappingKey() throws -> SymmetricKey
}

public enum E2eeVaultError: Error { case keychain(OSStatus), corrupt }

/// A random 256-bit key in the Keychain: this device only, after first unlock (so background sync works), never synchronised to iCloud
/// and not in backups. It seals everything E2EE keeps on disk. Losing it (a reinstall wipes nothing from the Keychain, but a new
/// phone has none) loses the encrypted history, as the Safety number screen says.
public struct E2eeKeychainKey: E2eeKeyStore {
    public static let shared = E2eeKeychainKey()
    private let service = "com.bucksios.e2ee"
    private let account = "wrap_v1"
    public init() {}

    public func wrappingKey() throws -> SymmetricKey {
        var q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account,
                                kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne]
        #if os(macOS)
        q[kSecUseDataProtectionKeychain as String] = true
        #endif
        var out: CFTypeRef?
        let st = SecItemCopyMatching(q as CFDictionary, &out)
        if st == errSecSuccess, let d = out as? Data, d.count == 32 { return SymmetricKey(data: d) }
        if st != errSecItemNotFound && st != errSecSuccess { throw E2eeVaultError.keychain(st) }
        let key = SymmetricKey(size: .bits256)
        let raw = key.withUnsafeBytes { Data($0) }
        var add: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account,
                                  kSecValueData as String: raw, kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
                                  kSecAttrSynchronizable as String: false]
        #if os(macOS)
        add[kSecUseDataProtectionKeychain as String] = true
        #endif
        let s = SecItemAdd(add as CFDictionary, nil)
        if s == errSecDuplicateItem { return try wrappingKey() }
        guard s == errSecSuccess else { throw E2eeVaultError.keychain(s) }
        return key
    }
}

/// An in-memory key, for tests and the preview harness.
public final class E2eeMemoryKey: E2eeKeyStore, @unchecked Sendable {
    private let key = SymmetricKey(size: .bits256)
    public init() {}
    public func wrappingKey() throws -> SymmetricKey { key }
}

/// Files sealed with AES-256-GCM under the wrapping key: the exported MLS state of each signed-in profile, and the plaintext of each
/// message this phone decrypted or sent (MLS decrypts a message only once). Kept in Application Support/e2ee, excluded from backup.
public final class E2eeVault: @unchecked Sendable {
    private let keys: E2eeKeyStore
    private let root: URL
    private let lock = NSLock()

    public init(keys: E2eeKeyStore = E2eeKeychainKey.shared, root: URL? = nil) {
        self.keys = keys
        self.root = root ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("e2ee", isDirectory: true)
    }

    public static func seal(_ data: Data, key: SymmetricKey) throws -> Data {
        guard let c = try AES.GCM.seal(data, using: key).combined else { throw E2eeVaultError.corrupt }
        return c
    }
    public static func open(_ sealed: Data, key: SymmetricKey) throws -> Data { try AES.GCM.open(AES.GCM.SealedBox(combined: sealed), using: key) }

    private func dir(_ sub: String) throws -> URL {
        var d = root.appendingPathComponent(sub, isDirectory: true)
        if !FileManager.default.fileExists(atPath: d.path) {
            try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
            var rv = URLResourceValues(); rv.isExcludedFromBackup = true
            try? d.setResourceValues(rv)
            var r = root; try? r.setResourceValues(rv)
        }
        return d
    }
    private static func safe(_ s: String) -> String { String(s.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) || $0 == "-" }.map(Character.init)) }

    private func write(_ data: Data, to url: URL) throws {
        let sealed = try Self.seal(data, key: try keys.wrappingKey())
        try sealed.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
    private func read(_ url: URL) throws -> Data? {
        guard let sealed = try? Data(contentsOf: url) else { return nil }
        return try Self.open(sealed, key: try keys.wrappingKey())
    }

    // MARK: MLS state

    public func saveState(_ state: Data, profile: String) throws {
        lock.lock(); defer { lock.unlock() }
        try write(state, to: try dir("state").appendingPathComponent(Self.safe(profile) + ".bin"))
    }
    public func loadState(profile: String) -> Data? {
        lock.lock(); defer { lock.unlock() }
        return try? read(try dir("state").appendingPathComponent(Self.safe(profile) + ".bin"))
    }
    public func deleteState(profile: String) {
        lock.lock(); defer { lock.unlock() }
        if let u = try? dir("state").appendingPathComponent(Self.safe(profile) + ".bin") { try? FileManager.default.removeItem(at: u) }
    }

    // MARK: plaintext cache

    public func savePlain(_ p: E2eePayload, message: String) {
        lock.lock(); defer { lock.unlock() }
        guard let d = try? JSONEncoder().encode(p), let u = try? dir("msg").appendingPathComponent(Self.safe(message)) else { return }
        try? write(d, to: u)
    }
    public func plain(message: String) -> E2eePayload? {
        lock.lock(); defer { lock.unlock() }
        guard let u = try? dir("msg").appendingPathComponent(Self.safe(message)), let d = try? read(u) else { return nil }
        return E2eePayload.decoded(d)
    }
}

/// Attachments in encrypted chats: a random 256-bit key and 96-bit nonce per file, AES-256-GCM, the tag appended. The key and nonce go
/// inside the MLS message; the bucket only ever holds the sealed bytes.
public enum E2eeFiles {
    public static let bucket = "chat-e2ee"

    public struct Sealed: Sendable { public var bytes: Data; public var key: String; public var nonce: String }

    public static func seal(_ data: Data) throws -> Sealed {
        let key = SymmetricKey(size: .bits256)
        let nonce = AES.GCM.Nonce()
        let box = try AES.GCM.seal(data, using: key, nonce: nonce)
        return Sealed(bytes: Data(box.ciphertext) + Data(box.tag), key: key.withUnsafeBytes { Data($0) }.base64EncodedString(), nonce: Data(nonce).base64EncodedString())
    }

    public static func open(_ sealed: Data, key: String, nonce: String) throws -> Data {
        guard let k = Data(base64Encoded: key), k.count == 32, let n = Data(base64Encoded: nonce), n.count == 12, sealed.count >= 16 else { throw E2eeVaultError.corrupt }
        let box = try AES.GCM.SealedBox(nonce: AES.GCM.Nonce(data: n), ciphertext: Data(sealed.dropLast(16)), tag: Data(sealed.suffix(16)))
        return try AES.GCM.open(box, using: SymmetricKey(data: k))
    }
}
