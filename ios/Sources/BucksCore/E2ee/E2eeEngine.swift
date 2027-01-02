import Foundation
#if canImport(BucksCrypto)
import BucksCrypto
#endif

public enum E2eeError: Error, Equatable {
    /// This build has no crypto core, or the chat's group isn't on this phone yet.
    case notReady
    case tooLong
}

/// A send refused for an encrypted-chat reason, with the sentence to show.
public struct E2eeSendError: Error, Sendable { public let text: String }

#if canImport(BucksCrypto)
/// The MLS side, one call at a time (an actor): one MlsClient per signed-in profile, its state sealed to disk after every change.
/// Follows docs/E2EE_ARCHITECTURE.md §3.4; the server side is chat_e2ee.sql.
actor E2eeEngine {
    private let vault: E2eeVault
    private let db = Backend.shared
    private var client: MlsClient?
    private var profile: String?
    private(set) var deviceId: String?
    private var registered = false

    init(vault: E2eeVault) { self.vault = vault }

    private func b64(_ d: Data) -> String { d.base64EncodedString() }

    private func load(_ me: String) throws -> MlsClient {
        if let c = client, profile == me { return c }
        let c: MlsClient
        if let s = vault.loadState(profile: me), let r = try? MlsClient.restore(state: s), r.profileId() == me { c = r }
        else { c = try MlsClient(profileId: me); try vault.saveState(c.exportState(), profile: me) }
        client = c; profile = me; registered = false
        // The device id belongs to this identity only: a new identity registers again.
        let saved = UserDefaults.standard.string(forKey: "e2ee.device.\(me)")?.split(separator: "|").map(String.init)
        deviceId = saved?.count == 2 && saved?[0] == b64(c.identityKey()) ? saved?[1] : nil
        return c
    }
    private func save() { if let c = client, let p = profile { try? vault.saveState(c.exportState(), profile: p) } }

    /// Puts this phone in the key directory (once per app run; the key package is refreshed each time).
    func register(_ me: String, label: String) async throws {
        let c = try load(me)
        if registered && deviceId != nil { return }
        let id = try await db.e2eeRegisterDevice(identityKey: b64(c.identityKey()), keyPackage: b64(try c.keyPackage()), label: label)
        save()
        deviceId = id; registered = true
        UserDefaults.standard.set("\(b64(c.identityKey()))|\(id)", forKey: "e2ee.device.\(me)")
    }

    private func peer(_ d: E2eeDeviceRow) -> PeerKeyPackage? {
        guard let k = Data(base64Encoded: d.identityKey), let kp = Data(base64Encoded: d.keyPackage) else { return nil }
        return PeerKeyPackage(profileId: d.profileId, identityKey: k, keyPackage: kp)
    }

    /// Brings the chat's group up to date on this phone, starting it when there is none and everyone has a phone that can read it.
    /// Answers the group id when this phone is in the group, nil otherwise.
    func prepare(_ conv: String, me: String, members: [String], mayStart: Bool) async throws -> Data? {
        let c = try load(me)
        for attempt in 0..<2 {
            if let st = try await db.e2eeState(conv), st.active, let gidB64 = st.mlsGroupId, let gid = Data(base64Encoded: gidB64) {
                try await sync(conv, gid: gid, gidB64: gidB64, allowed: members)
                guard c.hasGroup(groupId: gid) else { return nil }
                try await reconcile(conv, gid: gid, gidB64: gidB64, st: st, members: members)
                return gid
            }
            guard mayStart, attempt == 0, let dev = deviceId else { return nil }
            let dir = try await db.e2eeKeyPackages(members)
            let peers = dir.filter { $0.deviceId != dev }
            guard members.filter({ $0 != me }).allSatisfy({ m in peers.contains { $0.profileId == m } }) else { return nil }
            let start = try c.createGroup(peers: peers.compactMap(peer))
            do {
                _ = try await db.e2eeStartGroup(conv, device: dev, groupId: b64(start.groupId), welcome: b64(start.welcome), recipients: peers.map(\.deviceId))
                _ = try c.confirm(groupId: start.groupId); save()
                return start.groupId
            } catch {
                try? c.abandon(groupId: start.groupId); save()
                // Someone else's group got there first: join theirs on the next pass.
                guard errorCode(error) == "BK_E2EE_EXISTS" else { throw error }
            }
        }
        return nil
    }

    /// Joins from my Welcome if this phone has no group yet, then applies the commits from my epoch on.
    private func sync(_ conv: String, gid: Data, gidB64: String, allowed: [String]) async throws {
        guard let c = client else { return }
        if !c.hasGroup(groupId: gid) {
            guard let dev = deviceId else { return }
            let log = try await db.e2eeHandshakes(conv, groupId: gidB64)
            for w in log.reversed() where w.kind == "WELCOME" && w.recipients.contains(dev) {
                if let data = Data(base64Encoded: w.payload), (try? c.join(welcome: data, allowedProfiles: allowed)) != nil { save(); break }
            }
        }
        guard c.hasGroup(groupId: gid), let ep = try? c.epoch(groupId: gid) else { return }
        let commits = try await db.e2eeHandshakes(conv, groupId: gidB64, fromEpoch: Int(ep)).filter { $0.kind == "COMMIT" }
        for cm in commits {
            guard let data = Data(base64Encoded: cm.payload) else { break }
            do { _ = try c.processCommit(groupId: gid, commit: data, allowedProfiles: allowed); save() } catch { break }
            if !c.hasGroup(groupId: gid) { return }   // this phone was removed
        }
    }

    /// Adds the chat's phones missing from the group and removes the ones no longer in the directory, in one commit.
    private func reconcile(_ conv: String, gid: Data, gidB64: String, st: ConversationE2eeRow, members: [String]) async throws {
        guard let c = client, let dev = deviceId, st.mlsDevices.contains(dev) else { return }
        for _ in 0..<2 {
            let dir = try await db.e2eeKeyPackages(members).filter { members.contains($0.profileId) }
            let inGroup = try c.members(groupId: gid)
            let groupKeys = Set(inGroup.map(\.identityKey))
            let dirKeys = Set(dir.compactMap { Data(base64Encoded: $0.identityKey) })
            let add = dir.filter { d in Data(base64Encoded: d.identityKey).map { !groupKeys.contains($0) } ?? false }
            let remove = inGroup.filter { !$0.isMe && !dirKeys.contains($0.identityKey) }.map(\.identityKey)
            guard !add.isEmpty || !remove.isEmpty else { return }
            let removedIds = st.mlsDevices.filter { id in id != dev && !dir.contains { $0.deviceId == id } }
            let out = try c.commitChanges(groupId: gid, add: add.compactMap(peer), removeIdentityKeys: remove)
            do {
                _ = try await db.e2eeCommit(conv, device: dev, groupId: gidB64, fromEpoch: Int(out.fromEpoch), commit: b64(out.commit),
                                            welcome: out.welcome.map(b64), added: add.map(\.deviceId), removed: removedIds)
                _ = try c.confirm(groupId: gid); save()
                return
            } catch {
                try? c.discard(groupId: gid); save()
                guard errorCode(error) == "BK_E2EE_EPOCH" else { return }
                try await sync(conv, gid: gid, gidB64: gidB64, allowed: members)
            }
        }
    }

    /// Decrypts what isn't in the plaintext cache yet, oldest first; the MLS sender must be the message's sender.
    func decrypt(_ conv: String, rows: [MessageRow], me: String, members: [String]) async {
        guard let c = try? load(me) else { return }
        var gid: Data?, gidB64: String?
        var synced = false
        for m in rows.sorted(by: { $0.createdAt < $1.createdAt }) where m.deletedAt == nil && m.senderId != me && vault.plain(message: m.id) == nil {
            guard let ct = E2eeEnvelope.decode(m.body) else { continue }
            if gid == nil {
                guard let st = try? await db.e2eeState(conv), let g = st.mlsGroupId, let d = Data(base64Encoded: g) else { return }
                gid = d; gidB64 = g
            }
            guard let gid, let gidB64 else { return }
            var out = try? c.decrypt(groupId: gid, ciphertext: ct)
            if out == nil && !synced {
                // Probably a newer epoch: catch up with the log, then try once more.
                synced = true
                try? await sync(conv, gid: gid, gidB64: gidB64, allowed: members)
                out = try? c.decrypt(groupId: gid, ciphertext: ct)
            }
            save()
            guard let d = out, d.senderProfileId == m.senderId, let p = E2eePayload.decoded(d.plaintext) else { continue }
            vault.savePlain(p, message: m.id)
        }
    }

    func encrypt(_ conv: String, gid: Data, me: String, payload: E2eePayload) throws -> String {
        let c = try load(me)
        guard c.hasGroup(groupId: gid) else { throw E2eeError.notReady }
        let bytes: Data
        do { bytes = try payload.encoded() } catch { throw E2eeError.tooLong }
        guard let ct = try? c.encrypt(groupId: gid, plaintext: bytes) else { throw E2eeError.notReady }
        save()
        return E2eeEnvelope.encode(ct)
    }

    func safetyNumber(gid: Data, me: String, peer: String) throws -> String? {
        let c = try load(me)
        let theirs = try c.members(groupId: gid).filter { $0.profileId == peer }.map(\.identityKey)
        guard !theirs.isEmpty else { return nil }
        return try BucksCrypto.safetyNumber(myProfileId: me, myIdentityKeys: [c.identityKey()], theirProfileId: peer, theirIdentityKeys: theirs)
    }

    func exportSecret(gid: Data, me: String, label: String, context: Data, length: Int) throws -> Data {
        try load(me).exportSecret(groupId: gid, label: label, context: context, length: UInt32(length))
    }
}
#endif
