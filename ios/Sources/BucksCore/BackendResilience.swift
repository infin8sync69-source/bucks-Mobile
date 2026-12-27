import Foundation

/// Live nearby delivery supply returned by nearby_delivery_supply().
public struct DeliverySupply: Codable, Hashable, Sendable {
    public var onlineBikes: Int
    public var onlineAutos: Int
    public var nearestKm: Double?
    public var total: Int { onlineBikes + onlineAutos }

    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: K.self)
        onlineBikes = (try? c.decodeIfPresent(Int.self, forKey: .onlineBikes)) ?? 0
        onlineAutos = (try? c.decodeIfPresent(Int.self, forKey: .onlineAutos)) ?? 0
        nearestKm = (try? c.decodeIfPresent(Double.self, forKey: .nearestKm)) ?? nil
    }
    private enum K: String, CodingKey { case onlineBikes, onlineAutos, nearestKm }
}

/// An owner or admin eligible to be assigned an order (team_admins()).
public struct TeamAdmin: Codable, Hashable, Sendable, Identifiable {
    public var profileId: String
    public var name: String
    public var role: String
    public var id: String { profileId }

    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: K.self)
        profileId = try c.decode(String.self, forKey: .profileId)
        name = (try? c.decodeIfPresent(String.self, forKey: .name)) ?? "Team member"
        role = (try? c.decodeIfPresent(String.self, forKey: .role)) ?? "ADMIN"
    }
    private enum K: String, CodingKey { case profileId, name, role }
}

/// Resilience columns on tasks granted for direct select to authenticated.
public struct TaskResilienceMeta: Codable, Hashable, Sendable {
    public var id: String
    public var matchedAt: String?
    public var arrivedAt: String?
    public var boostFee: Int
    public var locationNote: String

    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: K.self)
        id = (try? c.decodeIfPresent(String.self, forKey: .id)) ?? ""
        matchedAt = (try? c.decodeIfPresent(String.self, forKey: .matchedAt)) ?? nil
        arrivedAt = (try? c.decodeIfPresent(String.self, forKey: .arrivedAt)) ?? nil
        boostFee = (try? c.decodeIfPresent(Int.self, forKey: .boostFee)) ?? 0
        locationNote = (try? c.decodeIfPresent(String.self, forKey: .locationNote)) ?? ""
    }
    private enum K: String, CodingKey { case id, matchedAt, arrivedAt, boostFee, locationNote }
}

/// Parsed orders.item_change payload when a shop flags items unavailable.
public struct ItemChangeOffer: Hashable, Sendable {
    public var removedNames: [String]
    public var newSubtotal: Int
    public var keptCount: Int
    public var note: String
}

public extension JSONValue {
    func asItemChangeOffer() -> ItemChangeOffer? {
        guard case .object(let map) = self else { return nil }
        guard let newSub = map["new_subtotal"]?.int else { return nil }
        let names: [String]
        if case .array(let arr) = map["removed_names"] {
            names = arr.compactMap { $0.string }
        } else {
            names = []
        }
        let kept = map["kept_count"]?.int ?? 0
        let note = map["note"]?.string ?? ""
        return ItemChangeOffer(removedNames: names, newSubtotal: newSub, keptCount: kept, note: note)
    }
}

public struct AutoDeliveryQuote: Codable, Hashable, Sendable {
    public var distanceKm: Double
    public var bikeFee: Int
    public var autoFee: Int
    public var extraFee: Int
    public var autosOnline: Int
}

/// RPC wrappers for supabase/migrations/marketplace_resilience.sql (matches BackendResilience.kt).
extension Backend {
    public func nearbyDeliverySupply(listingId: String) async throws -> DeliverySupply? {
        try await rpcList("nearby_delivery_supply", ["p_listing": listingId]).first
    }

    /// Upfront price quote for voluntary Auto delivery when no delivery bikes are nearby.
    public func autoDeliveryQuote(orderId: String) async -> AutoDeliveryQuote? {
        (try? await rpcList("auto_delivery_quote", ["p_order": orderId]) as [AutoDeliveryQuote])?.first
    }

    /// Buyer-only consent to upgrade a waiting delivery to Auto delivery at the upfront quoted price.
    public func buyerChooseAutoDelivery(orderId: String) async throws {
        try await rpcVoid("buyer_choose_auto_delivery", ["p_order": orderId])
    }

    public func acceptOrderSmart(orderId: String, mode: String, riderId: String? = nil) async throws {
        var params: [String: Any?] = ["p_order": orderId, "p_mode": mode]
        if let riderId { params["p_rider"] = riderId }
        try await rpcVoid("accept_order_smart", params)
    }

    public func myDeliveryPin(orderId: String) async -> String? {
        guard let code: String = try? await rpc("my_delivery_pin", ["p_order": orderId]),
              code.count == 4 else { return nil }
        return code
    }

    public func completeSelfDelivery(orderId: String, pin: String) async throws {
        try await rpcVoid("complete_self_delivery", ["p_order": orderId, "p_pin": pin.trimmingCharacters(in: .whitespaces)])
    }

    @discardableResult
    public func respondPickupOffer(orderId: String, accept: Bool) async throws -> String {
        try await rpc("respond_pickup_offer", ["p_order": orderId, "p_accept": accept])
    }

    public func teamAdmins(listingId: String) async throws -> [TeamAdmin] {
        try await rpcList("team_admins", ["p_listing": listingId])
    }

    public func assignOrderHandler(orderId: String, memberId: String) async throws {
        try await rpcVoid("assign_order_handler", ["p_order": orderId, "p_member": memberId])
    }

    public func proposeOrderItemChange(orderId: String, unavailableIds: [String], note: String = "") async throws {
        try await rpcVoid("propose_order_item_change", [
            "p_order": orderId,
            "p_unavailable_ids": unavailableIds,
            "p_note": note.trimmingCharacters(in: .whitespacesAndNewlines),
        ])
    }

    @discardableResult
    public func approveOrderItemChange(orderId: String, accept: Bool) async throws -> String {
        try await rpc("approve_order_item_change", ["p_order": orderId, "p_accept": accept])
    }

    @discardableResult
    public func buyerEscapeOrder(orderId: String, action: String, boost: Int = 0) async throws -> String {
        try await rpc("buyer_escape_order", ["p_order": orderId, "p_action": action, "p_boost": boost])
    }

    public func boostRide(taskId: String, add: Int) async throws -> TaskRow {
        try await rpc("boost_ride", ["p_task": taskId, "p_add": add])
    }

    public func reportOrderIssue(orderId: String, issue: String, note: String = "") async throws {
        try await rpcVoid("report_order_issue", [
            "p_order": orderId,
            "p_issue": issue,
            "p_note": note.trimmingCharacters(in: .whitespacesAndNewlines),
        ])
    }

    public func riderNoShowCancel(taskId: String) async throws -> TaskRow {
        try await rpc("rider_no_show_cancel", ["p_task": taskId])
    }

    public func shopDelayRelease(taskId: String) async throws -> TaskRow {
        try await rpc("shop_delay_release", ["p_task": taskId])
    }

    public func markDeliveryFailed(taskId: String, reason: String = "Customer unreachable") async throws {
        try await rpcVoid("mark_delivery_failed", ["p_task": taskId, "p_reason": reason.trimmingCharacters(in: .whitespacesAndNewlines)])
    }

    public func confirmLocationNote(targetType: String, targetId: String, note: String) async throws {
        try await rpcVoid("confirm_location_note", [
            "p_target_type": targetType,
            "p_target_id": targetId,
            "p_note": note.trimmingCharacters(in: .whitespacesAndNewlines),
        ])
    }

    public func taskMeta(taskId: String) async -> TaskResilienceMeta? {
        let rows: [TaskResilienceMeta]? = try? await select(
            "tasks",
            columns: "id,matched_at,arrived_at,boost_fee,location_note",
            filters: [.eq("id", taskId)],
            limit: 1
        )
        return rows?.first
    }
}
