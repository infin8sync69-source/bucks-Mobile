import Foundation
import Observation

/// Encrypted direct chats on this phone (Phase E1, docs/E2EE_ARCHITECTURE.md): what the chat screens and ChatStore call.
/// - With `chat_e2ee_on` at 0 nothing registers or starts, and sending is readable text as before (the kill switch); envelopes that
///   arrived earlier are still decrypted for display.
/// - A build without the crypto core (`E2eeNative.available` false) shows every envelope as "Encrypted message, update Bucks to read it".
@MainActor @Observable
public final class E2ee {
    public static let shared = E2ee()

    /// Chats whose next message goes out encrypted from this phone (the header shows "End-to-end encrypted").
    public private(set) var encrypted: Set<String> = []
    /// Messages that arrived as envelopes: they can't be edited, and a report attaches their decrypted text.
    @ObservationIgnored private var envelopes: Set<String> = []
    @ObservationIgnored private var groups: [String: Data] = [:]
    @ObservationIgnored private var members: [String: [String]] = [:]
    @ObservationIgnored let vault: E2eeVault
    #if canImport(BucksCrypto)
    @ObservationIgnored private let engine: E2eeEngine
    #endif

    init(vault: E2eeVault = E2eeVault()) {
        self.vault = vault
        #if canImport(BucksCrypto)
        engine = E2eeEngine(vault: vault)
        #endif
    }

    public var available: Bool { E2eeNative.available }
    public var switchOn: Bool { Features.shared.isOn(.chatE2ee) }

    public func isEncrypted(_ conv: String) -> Bool { encrypted.contains(conv) }
    public func isEnvelope(messageId: String) -> Bool { envelopes.contains(messageId) }

    /// Registers this phone when the switch is on (once per app run). Failures are quiet: the next chat open tries again.
    public func start(me: String) async {
        #if canImport(BucksCrypto)
        guard switchOn, available else { return }
        try? await engine.register(me, label: "iPhone")
        #endif
    }

    /// Called when a chat opens: joins, catches up, and for a direct chat starts encryption when both people can read it.
    public func prepare(_ conv: String, kind: String, me: String) async {
        #if canImport(BucksCrypto)
        guard available, kind == "DIRECT" else { encrypted.remove(conv); return }
        let people = await memberIds(conv)
        do {
            if switchOn { try await engine.register(me, label: "iPhone") }
            let gid = try await engine.prepare(conv, me: me, members: people, mayStart: switchOn)
            if let gid { groups[conv] = gid }
            if switchOn, let st = try? await Backend.shared.e2eeState(conv), st.active { encrypted.insert(conv) } else { encrypted.remove(conv) }
        } catch {
            if switchOn, let st = try? await Backend.shared.e2eeState(conv), st.active { encrypted.insert(conv) }
        }
        #else
        encrypted.remove(conv)
        #endif
    }

    private func memberIds(_ conv: String) async -> [String] {
        if let m = members[conv] { return m }
        let rows = (try? await Backend.shared.conversationMembers(conv)) ?? []
        let ids = rows.map(\.profileId)
        if !ids.isEmpty { members[conv] = ids }
        return ids
    }

    /// The rows as this phone shows them: an envelope becomes its decrypted text, card and file, or the fallback line.
    public func reveal(_ rows: [MessageRow], conversation conv: String, me: String?) async -> [MessageRow] {
        guard rows.contains(where: { E2eeEnvelope.decode($0.body) != nil }) else { return rows }
        #if canImport(BucksCrypto)
        if available, let me {
            let people = await memberIds(conv)
            await engine.decrypt(conv, rows: rows, me: me, members: people)
        }
        #endif
        return rows.map(revealOne)
    }

    private func revealOne(_ m: MessageRow) -> MessageRow {
        guard E2eeEnvelope.decode(m.body) != nil else { return m }
        envelopes.insert(m.id)
        var r = m
        r.card = nil; r.attachment = nil
        guard let p = vault.plain(message: m.id) else { r.body = E2eeRules.unreadableText(nativeAvailable: available); return r }
        r.body = p.text
        if let c = p.card { r.card = .object(["kind": .string(c.kind), "id": .string(c.id)]) }
        if let f = p.file {
            var o: [String: JSONValue] = ["path": .string(f.path), "name": .string(f.name), "mime": .string(f.mime), "size": .number(Double(f.size)),
                                          "bucket": .string(E2eeFiles.bucket), "key": .string(f.key), "nonce": .string(f.nonce)]
            if let w = f.width { o["width"] = .number(Double(w)) }
            if let h = f.height { o["height"] = .number(Double(h)) }
            r.attachment = .object(o)
        }
        return r
    }

    /// The body to send in an encrypted chat; throws `notReady` while this phone isn't in the group yet.
    public func seal(_ conv: String, me: String, payload: E2eePayload) async throws -> String {
        #if canImport(BucksCrypto)
        guard let gid = groups[conv] else { throw E2eeError.notReady }
        return try await engine.encrypt(conv, gid: gid, me: me, payload: payload)
        #else
        throw E2eeError.notReady
        #endif
    }

    /// A card shared into a chat that is encrypted: sent inside the ciphertext. Nil when the chat isn't encrypted (send it as today).
    public func sendCardIfEncrypted(_ conv: String, me: String, ref: CardRef, note: String) async throws -> MessageRow? {
        guard switchOn, available, let st = try? await Backend.shared.e2eeState(conv), st.active else { return nil }
        if groups[conv] == nil { await prepare(conv, kind: "DIRECT", me: me) }
        let p = E2eePayload(text: note, card: .init(kind: ref.kind, id: ref.id))
        let body: String
        do { body = try await seal(conv, me: me, payload: p) } catch { throw E2eeSendError(text: error as? E2eeError == .tooLong ? E2eeCopy.tooLong : E2eeCopy.settingUp) }
        return remember(try await Backend.shared.send(conv, me: me, body: body), payload: p)
    }

    /// Keeps what I sent (MLS can't decrypt the sender's own messages), and returns the row as it should show.
    public func remember(_ sent: MessageRow, payload: E2eePayload) -> MessageRow {
        vault.savePlain(payload, message: sent.id)
        return revealOne(sent)
    }

    /// The text this phone decrypted for a message, for a report.
    public func plaintext(messageId: String) -> String? { vault.plain(message: messageId).map(\.text) }

    /// The 60 digits both phones show for this chat, or nil before the group is on this phone.
    public func safetyNumber(_ conv: String, me: String, peer: String) async -> String? {
        #if canImport(BucksCrypto)
        guard let gid = groups[conv] else { return nil }
        return try? await engine.safetyNumber(gid: gid, me: me, peer: peer)
        #else
        return nil
        #endif
    }

    /// Uploads an attachment for an encrypted chat (sealed with a fresh key) and answers the payload's file entry.
    public func sealFile(_ conv: String, _ f: Picked) async throws -> E2eePayload.File {
        let s = try E2eeFiles.seal(f.data)
        let path = "\(conv)/\(UUID().uuidString.lowercased()).bin"
        try await Backend.shared.upload(bucket: E2eeFiles.bucket, path: path, data: s.bytes, contentType: "application/octet-stream")
        return E2eePayload.File(path: path, name: f.name, mime: f.mime, size: f.data.count, key: s.key, nonce: s.nonce)
    }

    /// Downloads and opens an encrypted attachment.
    public func openFile(path: String, key: String, nonce: String) async throws -> Data {
        let url = try await Backend.shared.signedURL(bucket: E2eeFiles.bucket, path: path)
        let (data, resp) = try await URLSession.shared.data(from: url)
        if let http = resp as? HTTPURLResponse, !(200...299).contains(http.statusCode) { throw BackendError.http(status: http.statusCode, body: "") }
        return try E2eeFiles.open(data, key: key, nonce: nonce)
    }

    /// After report_content on an encrypted message: attach the text this phone decrypted. Quiet when there is none.
    public func attachToReport(reportId: String, messageId: String) async {
        guard envelopes.contains(messageId), let t = plaintext(messageId: messageId) else { return }
        try? await Backend.shared.e2eeAttachReportText(report: reportId, text: t)
    }

    public func signedOut() { encrypted = []; envelopes = []; groups = [:]; members = [:] }
}
