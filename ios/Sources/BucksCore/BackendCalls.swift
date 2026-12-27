import Foundation
import Observation

/// One row of `public.calls` (supabase/migrations/calls.sql), matching Android's `CallRow`.
public struct CallRow: Codable, Identifiable, Equatable, Sendable {
    public var id: String
    public var conversationId: String
    public var callerId: String
    public var calleeId: String
    public var kind: String
    public var roomName: String
    public var status: String
    public var createdAt: String
    public var answeredAt: String?
    public var endedAt: String?

    public init(
        id: String,
        conversationId: String,
        callerId: String,
        calleeId: String,
        kind: String = "AUDIO",
        roomName: String = "",
        status: String = "RINGING",
        createdAt: String = "",
        answeredAt: String? = nil,
        endedAt: String? = nil
    ) {
        self.id = id
        self.conversationId = conversationId
        self.callerId = callerId
        self.calleeId = calleeId
        self.kind = kind
        self.roomName = roomName
        self.status = status
        self.createdAt = createdAt
        self.answeredAt = answeredAt
        self.endedAt = endedAt
    }

    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: K.self)
        id = try c.decode(String.self, forKey: .id)
        conversationId = (try? c.decodeIfPresent(String.self, forKey: .conversationId)) ?? ""
        callerId = (try? c.decodeIfPresent(String.self, forKey: .callerId)) ?? ""
        calleeId = (try? c.decodeIfPresent(String.self, forKey: .calleeId)) ?? ""
        kind = (try? c.decodeIfPresent(String.self, forKey: .kind)) ?? "AUDIO"
        roomName = (try? c.decodeIfPresent(String.self, forKey: .roomName)) ?? ""
        status = (try? c.decodeIfPresent(String.self, forKey: .status)) ?? "RINGING"
        createdAt = (try? c.decodeIfPresent(String.self, forKey: .createdAt)) ?? ""
        answeredAt = try? c.decodeIfPresent(String.self, forKey: .answeredAt)
        endedAt = try? c.decodeIfPresent(String.self, forKey: .endedAt)
    }

    private enum K: String, CodingKey {
        case id, conversationId, callerId, calleeId, kind, roomName, status, createdAt, answeredAt, endedAt
    }
}

/// Response from Supabase Edge Function `call-token` (`supabase/functions/call-token/index.ts`).
public struct CallToken: Codable, Equatable, Sendable {
    public var url: String
    public var token: String
    public var room: String
    public var kind: String

    public init(url: String, token: String, room: String, kind: String = "AUDIO") {
        self.url = url
        self.token = token
        self.room = room
        self.kind = kind
    }

    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: K.self)
        url = try c.decode(String.self, forKey: .url)
        token = try c.decode(String.self, forKey: .token)
        room = try c.decode(String.self, forKey: .room)
        kind = (try? c.decodeIfPresent(String.self, forKey: .kind)) ?? "AUDIO"
    }

    private enum K: String, CodingKey { case url, token, room, kind }
}

/// Active 1:1 or multi-party call session presented over either UI shell.
public struct ActiveCall: Identifiable, Equatable, Sendable {
    public var row: CallRow
    public var peerName: String
    public var incoming: Bool
    public var roomId: String?
    public var id: String { roomId ?? row.id }

    public init(row: CallRow, peerName: String, incoming: Bool, roomId: String? = nil) {
        self.row = row
        self.peerName = peerName
        self.incoming = incoming
        self.roomId = roomId
    }
}

/// Shared call state so `ChatScreen` (in `BucksUI`) stays free of the iOS-only `LiveKit` SDK.
@MainActor @Observable
public final class CallCenter {
    public static let shared = CallCenter()
    private init() {}

    /// Set to `true` by the iOS app target once `LiveKitCallScreen` is mounted.
    public var available = false
    public var active: ActiveCall?
    public private(set) var starting = false

    public func start(conversationId: String, peerName: String, kind: String, onError: (String) -> Void) async {
        guard available, !starting, active == nil else { return }
        starting = true
        defer { starting = false }
        do {
            let row = try await Backend.shared.startCall(conversationId: conversationId, kind: kind)
            active = ActiveCall(row: row, peerName: peerName, incoming: false)
        } catch is CancellationError {
            return
        } catch {
            onError(friendlyError(error))
        }
    }

    public func startGroup(conversationId: String, title: String, kind: String, onError: (String) -> Void) async {
        guard available, !starting, active == nil else { return }
        starting = true
        defer { starting = false }
        do {
            let room = try await Backend.shared.createCallRoom(conversationId: conversationId, kind: kind, mode: "GROUP", title: title)
            let synth = CallRow(
                id: room.id,
                conversationId: conversationId,
                callerId: room.hostId,
                calleeId: room.hostId,
                kind: room.kind,
                roomName: room.roomName,
                status: "ANSWERED"
            )
            active = ActiveCall(row: synth, peerName: title.isEmpty ? "Group call" : title, incoming: false, roomId: room.id)
        } catch is CancellationError {
            return
        } catch {
            onError(friendlyError(error))
        }
    }

    public func handleIncoming(_ row: CallRow, peerName: String) {
        guard available, active == nil, row.status == "RINGING" else { return }
        if let created = parseCallISO(row.createdAt), Date().timeIntervalSince(created) > 65 { return }
        active = ActiveCall(row: row, peerName: peerName.isEmpty ? "Bucks call" : peerName, incoming: true)
    }

    public func clear() {
        active = nil
    }
}

private func parseCallISO(_ iso: String) -> Date? {
    guard !iso.isEmpty else { return nil }
    let f = ISO8601DateFormatter()
    f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    if let d = f.date(from: iso) { return d }
    f.formatOptions = [.withInternetDateTime]
    return f.date(from: iso)
}

/// Real calling error message so `friendlyError` doesn't hide server / LiveKit errors as connection failures.
public struct CallError: LocalizedError, Sendable {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}

public extension Backend {
    func startCall(conversationId: String, kind: String) async throws -> CallRow {
        try await rpc("start_call", ["p_conversation": conversationId, "p_kind": kind])
    }

    func answerCall(callId: String) async throws -> CallRow {
        try await rpc("answer_call", ["p_call": callId])
    }

    func endCall(callId: String, status: String = "ENDED") async throws -> CallRow {
        try await rpc("end_call", ["p_call": callId, "p_status": status])
    }

    /// Calls `supabase/functions/call-token` with the signed-in Firebase ID token to mint a 15-minute LiveKit JWT.
    func fetchCallToken(callId: String) async throws -> CallToken {
        do {
            let data = try await invoke("call-token", ["call_id": callId], timeout: 15)
            return try Self.decoder.decode(CallToken.self, from: data)
        } catch let BackendError.http(status, body) {
            if let json = try? JSONSerialization.jsonObject(with: Data(body.utf8)) as? [String: Any],
               let msg = json["error"] as? String, !msg.isEmpty {
                throw CallError(msg)
            }
            throw CallError("Could not connect to calling server (\(status)).")
        }
    }

    func fetchCall(id: String) async -> CallRow? {
        try? await selectOne("calls", columns: "*", filters: [.eq("id", id)])
    }

    /// Checks once for any active incoming ringing call (covers calls arriving while Realtime was reconnecting).
    func pendingIncomingCall(myId: String) async -> CallRow? {
        let rows: [CallRow] = (try? await select(
            "calls",
            columns: "*",
            filters: [.eq("callee_id", myId), .eq("status", "RINGING")],
            order: "created_at",
            ascending: false,
            limit: 1
        )) ?? []
        guard let row = rows.first else { return nil }
        if let created = parseCallISO(row.createdAt), Date().timeIntervalSince(created) > 65 { return nil }
        return row
    }

    /// Realtime stream of incoming `RINGING` calls addressed to `myId`.
    func liveIncomingCalls(myId: String) -> AsyncStream<CallRow> {
        let raw = changes(table: "calls", filter: "callee_id=eq.\(myId)", events: ["INSERT"])
        return AsyncStream { cont in
            let task = Task {
                for await ch in raw {
                    guard let data = ch.record, let row = try? Self.decoder.decode(CallRow.self, from: data) else { continue }
                    cont.yield(row)
                }
                cont.finish()
            }
            cont.onTermination = { _ in task.cancel() }
        }
    }

    /// Realtime stream of status updates for one active call.
    func liveCallUpdates(callId: String) -> AsyncStream<CallRow> {
        let raw = changes(table: "calls", filter: "id=eq.\(callId)", events: ["UPDATE"])
        return AsyncStream { cont in
            let task = Task {
                for await ch in raw {
                    guard let data = ch.record, let row = try? Self.decoder.decode(CallRow.self, from: data) else { continue }
                    cont.yield(row)
                }
                cont.finish()
            }
            cont.onTermination = { _ in task.cancel() }
        }
    }
}
