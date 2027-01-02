import Foundation

// Encrypted chats (supabase/migrations/e2ee_keys.sql and chat_e2ee.sql). Keys, Welcomes, commits and messages travel as base64 text.

/// A chat's encryption state; encrypted once `enabled` and `mlsGroupId` is set.
public struct ConversationE2eeRow: Decodable, Hashable, Sendable {
    public var conversationId: String
    public var enabled: Bool
    public var epoch: Int
    public var mlsGroupId: String?
    public var mlsDevices: [String]
    public var active: Bool { enabled && mlsGroupId != nil }
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: K.self)
        conversationId = try c.decode(String.self, forKey: .conversationId)
        enabled = (try? c.decodeIfPresent(Bool.self, forKey: .enabled)) ?? false
        epoch = (try? c.decodeIfPresent(Int.self, forKey: .epoch)) ?? 0
        mlsGroupId = (try? c.decodeIfPresent(String.self, forKey: .mlsGroupId)) ?? nil
        mlsDevices = (try? c.decodeIfPresent([String].self, forKey: .mlsDevices)) ?? []
    }
    private enum K: String, CodingKey { case conversationId, enabled, epoch, mlsGroupId, mlsDevices }
}

/// One entry of a chat's MLS handshake log: a WELCOME (only its recipients' accounts can read it) or a COMMIT.
public struct E2eeHandshakeRow: Decodable, Hashable, Sendable {
    public var id: String
    public var groupId: String
    public var kind: String
    public var epoch: Int
    public var senderDevice: String?
    public var recipients: [String]
    public var payload: String
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: K.self)
        id = try c.decode(String.self, forKey: .id); groupId = try c.decode(String.self, forKey: .groupId); kind = try c.decode(String.self, forKey: .kind)
        epoch = (try? c.decodeIfPresent(Int.self, forKey: .epoch)) ?? 0
        senderDevice = (try? c.decodeIfPresent(String.self, forKey: .senderDevice)) ?? nil
        recipients = (try? c.decodeIfPresent([String].self, forKey: .recipients)) ?? []
        payload = try c.decode(String.self, forKey: .payload)
    }
    private enum K: String, CodingKey { case id, groupId, kind, epoch, senderDevice, recipients, payload }
}

/// A device in the key directory.
public struct E2eeDeviceRow: Decodable, Hashable, Sendable {
    public var deviceId: String
    public var profileId: String
    public var identityKey: String
    public var keyPackage: String
}

extension Backend {
    /// Registers this phone's identity and key package; answers its device id. Retires my other phones (one phone per account in E1).
    public func e2eeRegisterDevice(identityKey: String, keyPackage: String, label: String) async throws -> String {
        try await rpc("e2ee_register_device", ["p_identity_key": identityKey, "p_key_package": keyPackage, "p_device_label": label])
    }
    public func e2eeState(_ conversation: String) async throws -> ConversationE2eeRow? {
        try await selectOne("conversation_e2ee", filters: [.eq("conversation_id", conversation)])
    }
    /// The log of one group, oldest epoch first.
    public func e2eeHandshakes(_ conversation: String, groupId: String, fromEpoch: Int = 0) async throws -> [E2eeHandshakeRow] {
        try await select("e2ee_handshakes", columns: "id,group_id,kind,epoch,sender_device,recipients,payload",
                         filters: [.eq("conversation_id", conversation), .eq("group_id", groupId), .raw("epoch", "gte.\(fromEpoch)")], order: "epoch", ascending: true)
    }
    public func e2eeKeyPackages(_ profiles: [String]) async throws -> [E2eeDeviceRow] {
        try await rpcList("fetch_e2ee_key_packages", ["p_profiles": profiles])
    }
    public func e2eeStartGroup(_ conversation: String, device: String, groupId: String, welcome: String, recipients: [String]) async throws -> Int {
        try await rpc("e2ee_start_group", ["p_conversation": conversation, "p_device": device, "p_group_id": groupId, "p_welcome": welcome, "p_recipients": recipients])
    }
    public func e2eeCommit(_ conversation: String, device: String, groupId: String, fromEpoch: Int, commit: String, welcome: String?,
                           added: [String], removed: [String]) async throws -> Int {
        try await rpc("e2ee_commit", ["p_conversation": conversation, "p_device": device, "p_group_id": groupId, "p_from_epoch": fromEpoch,
                                      "p_commit": commit, "p_welcome": welcome, "p_added": added, "p_removed": removed])
    }
    /// After report_content on an encrypted message: the text this phone decrypted becomes the report's snapshot.
    public func e2eeAttachReportText(report: String, text: String) async throws {
        try await rpcVoid("e2ee_attach_report_text", ["p_report": report, "p_text": text])
    }
}
