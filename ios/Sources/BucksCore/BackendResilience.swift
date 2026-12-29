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
    public var autoSuggested: Bool
    public var autoSuggestReason: String?

    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: K.self)
        distanceKm = (try? c.decodeIfPresent(Double.self, forKey: .distanceKm)) ?? 0
        bikeFee = (try? c.decodeIfPresent(Int.self, forKey: .bikeFee)) ?? 0
        autoFee = (try? c.decodeIfPresent(Int.self, forKey: .autoFee)) ?? 0
        extraFee = (try? c.decodeIfPresent(Int.self, forKey: .extraFee)) ?? 0
        autosOnline = (try? c.decodeIfPresent(Int.self, forKey: .autosOnline)) ?? 0
        autoSuggested = (try? c.decodeIfPresent(Bool.self, forKey: .autoSuggested)) ?? false
        autoSuggestReason = (try? c.decodeIfPresent(String.self, forKey: .autoSuggestReason)) ?? nil
    }
    private enum K: String, CodingKey {
        case distanceKm, bikeFee, autoFee, extraFee, autosOnline, autoSuggested, autoSuggestReason
    }
}

public struct DeliveryBriefItem: Codable, Hashable, Sendable, Identifiable {
    public var name: String
    public var qty: Int
    public var note: String
    public var id: String { "\(qty)x-\(name)-\(note)" }

    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: K.self)
        name = (try? c.decodeIfPresent(String.self, forKey: .name)) ?? "Item"
        qty = (try? c.decodeIfPresent(Int.self, forKey: .qty)) ?? 1
        note = (try? c.decodeIfPresent(String.self, forKey: .note)) ?? ""
    }
    private enum K: String, CodingKey { case name, qty, note }
}

public struct DeliveryBrief: Codable, Hashable, Sendable {
    public var orderId: String
    public var orderCode: String
    public var orderStatus: String
    public var deliveryMode: String
    public var isPrepaid: Bool
    public var collectAmount: Int
    public var payment: String
    public var items: [DeliveryBriefItem]
    public var handoverMode: String
    public var ringBell: Bool
    public var locationNote: String
    public var proofPhotoUrl: String?
    public var returnStatus: String?
    public var arrivedAt: String?
    public var shopWaitS: Int
    public var shopDelayWaitS: Int
    public var buyerUnreachableWaitS: Int
    public var buyerName: String
    public var shopName: String
    public var listingId: String

    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: K.self)
        orderId = (try? c.decodeIfPresent(String.self, forKey: .orderId)) ?? ""
        orderCode = (try? c.decodeIfPresent(String.self, forKey: .orderCode)) ?? ""
        orderStatus = (try? c.decodeIfPresent(String.self, forKey: .orderStatus)) ?? ""
        deliveryMode = (try? c.decodeIfPresent(String.self, forKey: .deliveryMode)) ?? "MARKETPLACE"
        isPrepaid = (try? c.decodeIfPresent(Bool.self, forKey: .isPrepaid)) ?? true
        collectAmount = (try? c.decodeIfPresent(Int.self, forKey: .collectAmount)) ?? 0
        payment = (try? c.decodeIfPresent(String.self, forKey: .payment)) ?? "UPI"
        items = (try? c.decodeIfPresent([DeliveryBriefItem].self, forKey: .items)) ?? []
        handoverMode = (try? c.decodeIfPresent(String.self, forKey: .handoverMode)) ?? "HAND_TO_ME"
        ringBell = (try? c.decodeIfPresent(Bool.self, forKey: .ringBell)) ?? true
        locationNote = (try? c.decodeIfPresent(String.self, forKey: .locationNote)) ?? ""
        proofPhotoUrl = (try? c.decodeIfPresent(String.self, forKey: .proofPhotoUrl)) ?? nil
        returnStatus = (try? c.decodeIfPresent(String.self, forKey: .returnStatus)) ?? nil
        arrivedAt = (try? c.decodeIfPresent(String.self, forKey: .arrivedAt)) ?? nil
        shopWaitS = (try? c.decodeIfPresent(Int.self, forKey: .shopWaitS)) ?? 0
        shopDelayWaitS = (try? c.decodeIfPresent(Int.self, forKey: .shopDelayWaitS)) ?? 600
        buyerUnreachableWaitS = (try? c.decodeIfPresent(Int.self, forKey: .buyerUnreachableWaitS)) ?? 300
        buyerName = (try? c.decodeIfPresent(String.self, forKey: .buyerName)) ?? ""
        shopName = (try? c.decodeIfPresent(String.self, forKey: .shopName)) ?? ""
        listingId = (try? c.decodeIfPresent(String.self, forKey: .listingId)) ?? ""
    }
    private enum K: String, CodingKey {
        case orderId, orderCode, orderStatus, deliveryMode, isPrepaid, collectAmount, payment, items
        case handoverMode, ringBell, locationNote, proofPhotoUrl, returnStatus, arrivedAt
        case shopWaitS, shopDelayWaitS, buyerUnreachableWaitS, buyerName, shopName, listingId
    }
}

public struct TaskChat: Codable, Hashable, Sendable {
    public var conversationId: String
    public var peerId: String
    public var peerName: String
    public var party: String
}

public struct LocalityReadiness: Codable, Hashable, Sendable {
    public var bikesRegistered: Int
    public var bikesOnline: Int
    public var autosRegistered: Int
    public var autosOnline: Int
    public var cabsRegistered: Int
    public var cabsOnline: Int
    public var deliveryState: String
    public var bikeRideState: String
    public var autoRideState: String
    public var cabRideState: String
    public var deliveryRadiusM: Int

    public func rideState(_ kind: VehicleKind) -> String {
        switch kind {
        case .bike: bikeRideState
        case .auto: autoRideState
        case .cab: cabRideState
        }
    }
}

public struct ShopDeliveryReadiness: Codable, Hashable, Sendable {
    public var bikesRegistered: Int
    public var bikesOnline: Int
    public var autosOnline: Int
    public var storeRidersTotal: Int
    public var storeRidersOnline: Int
    public var marketplaceState: String
    public var storeRiderState: String
    public var shipsIndia: Bool
    public var deliveryRadiusM: Int
    public var autoSuggested: Bool
    public var autoSuggestReason: String?

    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: K.self)
        bikesRegistered = (try? c.decodeIfPresent(Int.self, forKey: .bikesRegistered)) ?? 0
        bikesOnline = (try? c.decodeIfPresent(Int.self, forKey: .bikesOnline)) ?? 0
        autosOnline = (try? c.decodeIfPresent(Int.self, forKey: .autosOnline)) ?? 0
        storeRidersTotal = (try? c.decodeIfPresent(Int.self, forKey: .storeRidersTotal)) ?? 0
        storeRidersOnline = (try? c.decodeIfPresent(Int.self, forKey: .storeRidersOnline)) ?? 0
        marketplaceState = (try? c.decodeIfPresent(String.self, forKey: .marketplaceState)) ?? "NO_LOCAL_SUPPLY"
        storeRiderState = (try? c.decodeIfPresent(String.self, forKey: .storeRiderState)) ?? "NO_LOCAL_SUPPLY"
        shipsIndia = (try? c.decodeIfPresent(Bool.self, forKey: .shipsIndia)) ?? false
        deliveryRadiusM = (try? c.decodeIfPresent(Int.self, forKey: .deliveryRadiusM)) ?? 6000
        autoSuggested = (try? c.decodeIfPresent(Bool.self, forKey: .autoSuggested)) ?? false
        autoSuggestReason = (try? c.decodeIfPresent(String.self, forKey: .autoSuggestReason)) ?? nil
    }
    private enum K: String, CodingKey {
        case bikesRegistered, bikesOnline, autosOnline, storeRidersTotal, storeRidersOnline
        case marketplaceState, storeRiderState, shipsIndia, deliveryRadiusM
        case autoSuggested, autoSuggestReason
    }
}

public struct InviteLink: Codable, Hashable, Sendable {
    public var id: String
    public var code: String
    public var role: String
    public var area: String
    public var url: String
}

public struct InviteProgress: Codable, Hashable, Sendable {
    public var code: String
    public var role: String
    public var serviceKey: String
    public var areaLabel: String
    public var signups: Int
    public var createdAt: String
}

public struct ReferralPreview: Codable, Hashable, Sendable {
    public var valid: Bool = false
    public var reason: String? = nil
    public var referrerId: String? = nil
    public var displayName: String? = nil
    public var area: String = ""
    public var source: String = ""
    public var role: String = ""
}

public struct ReferralClaimResult: Codable, Hashable, Sendable {
    public var ok: Bool = false
    public var alreadyClaimed: Bool = false
    public var referrerId: String? = nil
    public var displayName: String? = nil
    public var source: String = ""
    public var status: String = "JOINED"
}

public struct ReferralEntry: Codable, Hashable, Sendable, Identifiable {
    public var displayName: String = "Bucks member"
    public var area: String = ""
    public var source: String = ""
    public var status: String = "JOINED"
    public var claimedAt: String = ""
    public var id: String { "\(displayName)-\(claimedAt)" }
}

public struct ReferralHub: Codable, Hashable, Sendable {
    public var myUuid: String = ""
    public var myShortCode: String = ""
    public var totalJoined: Int = 0
    public var totalQualified: Int = 0
    public var canClaim: Bool = false
    public var alreadyClaimed: Bool = false
    public var claimedByName: String? = nil
    public var claimedByArea: String? = nil
    public var recent: [ReferralEntry] = []
}

/// RPC wrappers for supabase/migrations/marketplace_resilience.sql, delivery_p1.sql, locality_readiness.sql, referral_invites.sql, and referral_engine.sql (matches BackendResilience.kt).
extension Backend {
    public func previewReferral(_ ref: String) async throws -> ReferralPreview {
        try await rpc("preview_referral", ["p_ref": ref.trimmingCharacters(in: .whitespacesAndNewlines)])
    }

    public func claimReferral(_ ref: String, source: String = "MANUAL") async throws -> ReferralClaimResult {
        try await rpc("claim_referral", ["p_ref": ref.trimmingCharacters(in: .whitespacesAndNewlines), "p_source": source])
    }

    public func myReferralHub() async -> ReferralHub? {
        try? await rpc("my_referral_hub")
    }
    public func createInviteLink(role: String, service: String = "", area: String = "", lat: Double? = nil, lng: Double? = nil, listingId: String? = nil) async -> InviteLink? {
        var params: [String: Any?] = ["p_role": role, "p_service": service, "p_area": area]
        if let lat { params["p_lat"] = lat }
        if let lng { params["p_lng"] = lng }
        if let listingId { params["p_listing"] = listingId }
        return try? await rpc("create_invite_link", params)
    }

    public func claimInvite(code: String) async throws {
        try await rpcVoid("claim_invite", ["p_code": code.trimmingCharacters(in: .whitespacesAndNewlines)])
    }

    public func myInviteProgress() async -> [InviteProgress] {
        (try? await rpcList("my_invite_progress")) ?? []
    }
    public func localityReadiness(lat: Double, lng: Double) async -> LocalityReadiness? {
        (try? await rpcList("locality_readiness", ["p_lat": lat, "p_lng": lng]) as [LocalityReadiness])?.first
    }

    public func shopDeliveryReadiness(listingId: String) async -> ShopDeliveryReadiness? {
        (try? await rpcList("shop_delivery_readiness", ["p_listing": listingId]) as [ShopDeliveryReadiness])?.first
    }

    public func reportSupplyGap(kind: String, lat: Double, lng: Double) async {
        try? await rpcVoid("report_supply_gap", ["p_kind": kind, "p_lat": lat, "p_lng": lng])
    }

    /// Existing demand_loop.sql RPC: notify when a matching live listing joins within radiusM.
    public func wantNotify(q: String, lat: Double, lng: Double, radiusM: Int = 10_000) async throws -> String {
        let clamped = min(max(radiusM, 1_000), 50_000)
        return try await rpc("want_notify", ["q": q.trimmingCharacters(in: .whitespacesAndNewlines), "lat": lat, "lng": lng, "radius_m": clamped])
    }
    public func deliveryTaskBrief(taskId: String) async -> DeliveryBrief? {
        try? await rpc("delivery_task_brief", ["p_task": taskId])
    }

    public func setDropInstructions(orderId: String, handover: String, ringBell: Bool, note: String? = nil) async throws {
        var params: [String: Any?] = ["p_order": orderId, "p_handover": handover, "p_ring_bell": ringBell]
        if let note { params["p_note"] = note.trimmingCharacters(in: .whitespacesAndNewlines) }
        try await rpcVoid("set_drop_instructions", params)
    }

    public func pingCustomerOutside(taskId: String) async throws {
        try await rpcVoid("ping_customer_outside", ["p_task": taskId])
    }

    public func submitDeliveryProof(taskId: String, photoPath: String) async throws {
        try await rpcVoid("submit_delivery_proof", ["p_task": taskId, "p_photo_path": photoPath.trimmingCharacters(in: .whitespacesAndNewlines)])
    }

    public func myOrderReturnPin(orderId: String) async -> String? {
        guard let code: String = try? await rpc("my_order_return_pin", ["p_order": orderId]),
              code.count == 4 else { return nil }
        return code
    }

    public func confirmDeliveryReturn(orderId: String, pin: String? = nil) async throws {
        var params: [String: Any?] = ["p_order": orderId]
        if let pin, !pin.isEmpty { params["p_pin"] = pin.trimmingCharacters(in: .whitespaces) }
        try await rpcVoid("confirm_delivery_return", params)
    }

    public func ensureTaskChat(taskId: String, party: String = "AUTO") async throws -> TaskChat {
        try await rpc("ensure_task_chat", ["p_task": taskId, "p_party": party])
    }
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

    public func resolveOrderIssue(orderId: String, note: String = "") async throws {
        try await rpcVoid("resolve_order_issue", [
            "p_order": orderId,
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
