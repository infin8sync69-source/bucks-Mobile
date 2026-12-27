import Foundation

public struct CallRoomRow: Codable, Hashable, Sendable, Identifiable {
    public let id: String
    public let conversationId: String?
    public let orderId: String?
    public let sourceCallId: String?
    public let hostId: String
    public let roomName: String
    public let mode: String
    public let kind: String
    public let title: String
    public let status: String
    public let waitingRoom: Bool
    public let joinCode: String?
    public let maxParticipants: Int

    public init(
        id: String,
        conversationId: String? = nil,
        orderId: String? = nil,
        sourceCallId: String? = nil,
        hostId: String,
        roomName: String,
        mode: String = "GROUP",
        kind: String = "AUDIO",
        title: String = "",
        status: String = "LIVE",
        waitingRoom: Bool = false,
        joinCode: String? = nil,
        maxParticipants: Int = 12
    ) {
        self.id = id
        self.conversationId = conversationId
        self.orderId = orderId
        self.sourceCallId = sourceCallId
        self.hostId = hostId
        self.roomName = roomName
        self.mode = mode
        self.kind = kind
        self.title = title
        self.status = status
        self.waitingRoom = waitingRoom
        self.joinCode = joinCode
        self.maxParticipants = maxParticipants
    }
}

public struct CallParticipantRow: Codable, Hashable, Sendable {
    public let roomId: String
    public let profileId: String
    public let role: String
    public let state: String
    public let handRaised: Bool
}

public extension Backend {
    func createCallRoom(
        conversationId: String? = nil,
        kind: String = "AUDIO",
        mode: String = "GROUP",
        title: String = "",
        invitees: [String] = [],
        orderId: String? = nil,
        waitingRoom: Bool = false
    ) async throws -> CallRoomRow {
        var params: [String: Any?] = [
            "p_kind": kind,
            "p_mode": mode,
            "p_title": title,
            "p_invitees": invitees,
            "p_waiting_room": waitingRoom,
        ]
        if let conversationId { params["p_conversation"] = conversationId }
        if let orderId { params["p_order"] = orderId }
        return try await rpc("create_call_room", params)
    }

    /// Seamlessly upgrades an active 1:1 call into a multi-party room reusing the exact same LiveKit room_name.
    func promoteCallToRoom(callId: String, invitees: [String]) async throws -> CallRoomRow {
        try await rpc("promote_call_to_room", ["p_call": callId, "p_invitees": invitees])
    }

    func inviteToCallRoom(roomId: String, invitees: [String]) async throws -> Int {
        try await rpc("invite_to_call_room", ["p_room": roomId, "p_invitees": invitees])
    }

    func respondCallRoom(roomId: String, state: String) async throws -> CallParticipantRow {
        try await rpc("respond_call_room", ["p_room": roomId, "p_state": state])
    }

    func endCallRoom(roomId: String) async throws -> CallRoomRow {
        try await rpc("end_call_room", ["p_room": roomId])
    }

    func fetchCallRoomToken(roomId: String) async throws -> CallToken {
        do {
            let data = try await invoke("call-token", ["room_id": roomId], timeout: 15)
            return try Self.decoder.decode(CallToken.self, from: data)
        } catch let BackendError.http(status, body) {
            if let json = try? JSONSerialization.jsonObject(with: Data(body.utf8)) as? [String: Any],
               let msg = json["error"] as? String, !msg.isEmpty {
                throw CallError(msg)
            }
            throw CallError("Could not join call room (\(status)).")
        }
    }
}
