import Foundation

/// One priced line of an order, as place_order stored it.
public struct OrderLine: Codable, Hashable, Sendable {
    public var itemId: String
    public var name: String
    public var price: Int
    public var qty: Int
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: K.self)
        itemId = try c.decodeIfPresent(String.self, forKey: .itemId) ?? ""; name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        price = try c.decodeIfPresent(Int.self, forKey: .price) ?? 0; qty = try c.decodeIfPresent(Int.self, forKey: .qty) ?? 1
    }
    private enum K: String, CodingKey { case itemId, name, price, qty }
}

/// Items plus the delivery fee when the buyer pays it, plus any voluntary rider boost; the same rule for [CloudOrderRow] and [OrderRow] lists.
public func buyerTotal(_ subtotal: Int, _ deliveryFee: Int, _ feePaidBy: String, _ boostFee: Int = 0) -> Int {
    subtotal + (feePaidBy == "BUYER" ? deliveryFee : 0) + max(boostFee, 0)
}

/// An orders row including its lines; `OrderRow` leaves them out.
public struct CloudOrderRow: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var listingId: String
    public var buyerId: String
    public var lines: [OrderLine]
    public var subtotal: Int
    public var deliveryFee: Int
    public var feePaidBy: String
    public var deliveryMode: String
    public var payment: String
    public var dropLabel: String
    public var status: String
    public var acceptBy: String
    public var createdAt: String
    /// BUYER or SHOP once the order is CANCELLED (see commerce.sql); nil otherwise and on older rows.
    public var cancelledBy: String?
    /// Shipped orders (delivery_mode SHIP, ecommerce.sql): who it goes to, the carrier and tracking the shop entered, and when.
    public var shipTo: JSONValue?
    public var carrier: String
    public var trackingNo: String
    public var trackingUrl: String
    public var shippedAt: String?
    public var deliveredAt: String?
    public var acceptedAt: String?
    public var assignedTo: String?
    public var boostFee: Int
    public var allowAutoDelivery: Bool
    public var pickupOfferedAt: String?
    public var itemChange: JSONValue?
    public var issueFlag: String?
    public var issueNote: String
    public var locationNote: String
    public var resolutionActor: String?
    public var handoverMode: String
    public var ringBell: Bool
    public var proofPhotoUrl: String?
    public var returnStatus: String?
    public var paymentState: String
    public var paymentRef: String?
    public var paymentClaimedAt: String?
    public var paymentConfirmedAt: String?
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: K.self)
        id = try c.decode(String.self, forKey: .id); listingId = try c.decode(String.self, forKey: .listingId); buyerId = try c.decode(String.self, forKey: .buyerId)
        lines = (try? c.decodeIfPresent([OrderLine].self, forKey: .lines)) ?? []
        subtotal = try c.decode(Int.self, forKey: .subtotal); deliveryFee = (try? c.decodeIfPresent(Int.self, forKey: .deliveryFee)) ?? 0
        feePaidBy = (try? c.decodeIfPresent(String.self, forKey: .feePaidBy)) ?? "BUYER"; deliveryMode = (try? c.decodeIfPresent(String.self, forKey: .deliveryMode)) ?? "MARKETPLACE"
        payment = (try? c.decodeIfPresent(String.self, forKey: .payment)) ?? "UPI"; dropLabel = (try? c.decodeIfPresent(String.self, forKey: .dropLabel)) ?? ""
        status = try c.decode(String.self, forKey: .status); acceptBy = try c.decode(String.self, forKey: .acceptBy); createdAt = try c.decode(String.self, forKey: .createdAt)
        cancelledBy = (try? c.decodeIfPresent(String.self, forKey: .cancelledBy)) ?? nil
        shipTo = (try? c.decodeIfPresent(JSONValue.self, forKey: .shipTo)) ?? nil
        carrier = (try? c.decodeIfPresent(String.self, forKey: .carrier)) ?? ""
        trackingNo = (try? c.decodeIfPresent(String.self, forKey: .trackingNo)) ?? ""
        trackingUrl = (try? c.decodeIfPresent(String.self, forKey: .trackingUrl)) ?? ""
        shippedAt = (try? c.decodeIfPresent(String.self, forKey: .shippedAt)) ?? nil
        deliveredAt = (try? c.decodeIfPresent(String.self, forKey: .deliveredAt)) ?? nil
        acceptedAt = (try? c.decodeIfPresent(String.self, forKey: .acceptedAt)) ?? nil
        assignedTo = (try? c.decodeIfPresent(String.self, forKey: .assignedTo)) ?? nil
        boostFee = (try? c.decodeIfPresent(Int.self, forKey: .boostFee)) ?? 0
        allowAutoDelivery = (try? c.decodeIfPresent(Bool.self, forKey: .allowAutoDelivery)) ?? false
        pickupOfferedAt = (try? c.decodeIfPresent(String.self, forKey: .pickupOfferedAt)) ?? nil
        itemChange = (try? c.decodeIfPresent(JSONValue.self, forKey: .itemChange)) ?? nil
        issueFlag = (try? c.decodeIfPresent(String.self, forKey: .issueFlag)) ?? nil
        issueNote = (try? c.decodeIfPresent(String.self, forKey: .issueNote)) ?? ""
        locationNote = (try? c.decodeIfPresent(String.self, forKey: .locationNote)) ?? ""
        resolutionActor = (try? c.decodeIfPresent(String.self, forKey: .resolutionActor)) ?? nil
        handoverMode = (try? c.decodeIfPresent(String.self, forKey: .handoverMode)) ?? "HAND_TO_ME"
        ringBell = (try? c.decodeIfPresent(Bool.self, forKey: .ringBell)) ?? true
        proofPhotoUrl = (try? c.decodeIfPresent(String.self, forKey: .proofPhotoUrl)) ?? nil
        returnStatus = (try? c.decodeIfPresent(String.self, forKey: .returnStatus)) ?? nil
        paymentState = (try? c.decodeIfPresent(String.self, forKey: .paymentState)) ?? "UNPAID"
        paymentRef = (try? c.decodeIfPresent(String.self, forKey: .paymentRef)) ?? nil
        paymentClaimedAt = (try? c.decodeIfPresent(String.self, forKey: .paymentClaimedAt)) ?? nil
        paymentConfirmedAt = (try? c.decodeIfPresent(String.self, forKey: .paymentConfirmedAt)) ?? nil
    }
    private enum K: String, CodingKey {
        case id, listingId, buyerId, lines, subtotal, deliveryFee, feePaidBy, deliveryMode, payment, dropLabel, status, acceptBy, createdAt, cancelledBy
        case shipTo, carrier, trackingNo, trackingUrl, shippedAt, deliveredAt
        case acceptedAt, assignedTo, boostFee, allowAutoDelivery, pickupOfferedAt, itemChange, issueFlag, issueNote, locationNote, resolutionActor
        case handoverMode, ringBell, proofPhotoUrl, returnStatus
        case paymentState, paymentRef, paymentClaimedAt, paymentConfirmedAt
    }

    public var shipped: Bool { deliveryMode == "SHIP" }
    /// The address as the shop reads it on a label: name, phone, lines, city, state, pincode.
    public var shipToText: String {
        guard let a = shipTo else { return "" }
        func f(_ k: String) -> String { (a[k]?.string ?? "").trimmingCharacters(in: .whitespaces) }
        let place = [f("city"), f("state")].filter { !$0.isEmpty }.joined(separator: ", ") + " " + f("pincode")
        return [f("name"), f("phone"), f("line1"), f("line2"), place.trimmingCharacters(in: .whitespaces)].filter { !$0.isEmpty }.joined(separator: "\n")
    }

    /// Everything the buyer pays for this order: items plus the rider's fee (unless the shop offers free delivery) plus any voluntary rider boost.
    public var total: Int { buyerTotal(subtotal, deliveryFee, feePaidBy, (deliveryMode == "PICKUP" || deliveryMode == "SHIP") ? 0 : boostFee) }
    /// The part of `total` the buyer pays the Bucks rider directly at the door (UPI or cash): the fee and any boost of a marketplace delivery.
    /// The rider is independent of the shop and collects their own fare, so it never goes into the shop's UPI amount. With free delivery and no boost it is 0.
    public var feeAtDoor: Int { deliveryMode == "MARKETPLACE" ? ((feePaidBy == "BUYER" ? deliveryFee : 0) + max(boostFee, 0)) : 0 }
    /// What the buyer pays the shop: items, plus the delivery fee and boost only when the shop's own rider delivers (the shop pays that rider).
    public var toShop: Int { total - feeAtDoor }
}

/// Counterparty details while an order is live: the buyer gets the shop owner's phone and UPI link, the shop gets the buyer's phone.
public struct OrderContactRow: Codable, Hashable, Sendable {
    public var phone: String?
    public var upiUri: String?
    public var name: String?
}

/// Commerce calls of Backend.kt / BackendCommerce.kt: place_order, the buyer's and the shop's order lists, order detail with its lines,
/// and the functions from supabase/migrations/commerce.sql (contact_for_order, cancel_order, update_order_status).
extension Backend {
    /// The server prices the lines and adds the delivery fee; returns the new order's id. `ref` is this checkout attempt's own id
    /// (checkout_safety.sql): sending the same one again answers the same order instead of placing a second.
    public func placeOrder(ref: String, listingId: String, lines: [(itemId: String, qty: Int)], drop: LatLng, dropLabel: String, payment: String, mode: String) async throws -> String {
        let params: [String: Any?] = [
            "p_listing": listingId,
            "p_lines": lines.map { ["item_id": $0.itemId, "qty": $0.qty] as [String: Any] },
            "p_lat": drop.lat, "p_lng": drop.lng, "p_drop_label": dropLabel, "p_payment": payment, "p_mode": mode,
        ]
        return try await once("place_order", ref: ref, params)
    }

    /// Calls `<name>_once` with the request id; a database that doesn't have it yet (404) gets the plain call, as before.
    private func once(_ name: String, ref: String, _ params: [String: Any?]) async throws -> String {
        var withRef = params; withRef["p_ref"] = ref
        do { return try await rpc(name + "_once", withRef) }
        catch BackendError.http(status: 404, body: _) { return try await rpc(name, params) }
    }
    public func myOrders(me: String) async throws -> [OrderRow] {
        try await select("orders", filters: [.eq("buyer_id", me)], order: "created_at", ascending: false)
    }
    /// Accept (with `rider`, one of the shop's riders rung first and alone) or reject.
    public func respondOrder(_ id: String, accept: Bool, rider: String? = nil) async throws {
        var p: [String: Any?] = ["p_order": id, "p_accept": accept]
        if let rider { p["p_rider"] = rider }
        try await rpcVoid("respond_order", p)
    }
    /// Ring again (rider nil: the usual riders) or send one of the shop's riders, while nobody has taken the delivery.
    public func reassignDelivery(_ orderId: String, rider: String?) async throws { try await rpcVoid("reassign_delivery", ["p_order": orderId, "p_rider": rider]) }
    public func orderDelivery(_ orderId: String) async throws -> OrderDelivery? { (try await rpcList("order_delivery", ["p_order": orderId]) as [OrderDelivery]).first }

    public func orderDetail(_ id: String) async throws -> CloudOrderRow? { try await selectOne("orders", filters: [.eq("id", id)]) }
    public func vendorOrders(listingId: String) async throws -> [CloudOrderRow] {
        try await select("orders", filters: [.eq("listing_id", listingId)], order: "created_at", ascending: false)
    }
    public func listingsByIds(_ ids: [String]) async throws -> [ListingRow] {
        ids.isEmpty ? [] : try await select("listings", filters: [.isIn("id", ids)])
    }
    /// listing_members of a shop (readable by everyone): STORE_RIDER rows are its own delivery riders.
    public func shopMembers(_ listingId: String) async throws -> [MemberRow] { try await select("listing_members", filters: [.eq("listing_id", listingId)]) }
    /// The shop's store riders with who is online now and who has a checked bike (`store_riders`, owners and admins only).
    public func storeRiders(_ listingId: String) async throws -> [StoreRiderRow] { try await rpcList("store_riders", ["p_listing": listingId]) }

    /// The delivery task an accepted delivery order created; readable by the buyer (requester) and the rider who took it.
    /// Read through `tasks_geo`: the API may not read `tasks.pin` directly (dispatch.sql), the view gives it to the buyer only.
    public func taskForOrder(_ orderId: String) async throws -> TaskRow? {
        (try await select("tasks_geo", filters: [.eq("order_id", orderId)], order: "created_at", ascending: false, limit: 1) as [TaskRow]).first
    }
    public func contactForOrder(_ orderId: String) async throws -> OrderContactRow? {
        (try await rpcList("contact_for_order", ["p_order": orderId]) as [OrderContactRow]).first
    }
    /// Buyer cancels while the order is still PLACED.
    public func cancelOrder(_ orderId: String) async throws { try await rpcVoid("cancel_order", ["p_order": orderId]) }
    /// Vendor marks an accepted order READY, a pick-up order DELIVERED once collected, or CANCELLED when no rider has it (or the buyer never came).
    public func updateOrderStatus(_ orderId: String, status: String) async throws { try await rpcVoid("update_order_status", ["p_order": orderId, "p_status": status]) }

    /// Inserts and updates on a shop's orders as they happen (row-level security still applies). Cancel the consuming task to close it.
    public func liveOrders(listingId: String) -> AsyncStream<CloudOrderRow> { liveOrderRows(filter: "listing_id=eq.\(listingId)", events: ["INSERT", "UPDATE"]) }
    /// Status changes on one order, for the buyer's order page.
    public func liveOrder(orderId: String) -> AsyncStream<CloudOrderRow> { liveOrderRows(filter: "id=eq.\(orderId)", events: ["UPDATE"]) }

    private func liveOrderRows(filter: String, events: Set<String>) -> AsyncStream<CloudOrderRow> {
        AsyncStream { cont in
            let pump = Task {
                for await change in changes(table: "orders", filter: filter, events: Array(events)) {
                    guard events.contains(change.event), let data = change.record, let row = try? Backend.decoder.decode(CloudOrderRow.self, from: data) else { continue }
                    cont.yield(row)
                }
                cont.finish()
            }
            cont.onTermination = { _ in pump.cancel() }
        }
    }
}

// MARK: - Shipping: orders to an address anywhere, the address book (migration ecommerce.sql)

/// A saved delivery address; the server checks the mobile number (10 digits) and the pincode (6 digits) again at checkout.
public struct AddressRow: Codable, Hashable, Sendable, Identifiable {
    public var id: String?
    public var label: String
    public var name: String
    public var phone: String
    public var line1: String
    public var line2: String
    public var city: String
    public var state: String
    public var pincode: String
    public var isDefault: Bool
    public var lat: Double?
    public var lng: Double?
    public var pin: LatLng? { guard let lat, let lng else { return nil }; return LatLng(lat, lng) }
    public init(id: String? = nil, label: String = "", name: String, phone: String, line1: String, line2: String = "", city: String, state: String, pincode: String, isDefault: Bool = false, lat: Double? = nil, lng: Double? = nil) {
        self.id = id; self.label = label; self.name = name; self.phone = phone; self.line1 = line1; self.line2 = line2; self.city = city; self.state = state; self.pincode = pincode; self.isDefault = isDefault; self.lat = lat; self.lng = lng
    }
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: K.self)
        func s(_ k: K) -> String { (try? c.decodeIfPresent(String.self, forKey: k)) ?? "" }
        id = (try? c.decodeIfPresent(String.self, forKey: .id)) ?? nil
        label = s(.label); name = s(.name); phone = s(.phone); line1 = s(.line1); line2 = s(.line2); city = s(.city); state = s(.state); pincode = s(.pincode)
        isDefault = (try? c.decodeIfPresent(Bool.self, forKey: .isDefault)) ?? false
        lat = try? c.decodeIfPresent(Double.self, forKey: .lat)
        lng = try? c.decodeIfPresent(Double.self, forKey: .lng)
    }
    private enum K: String, CodingKey { case id, label, name, phone, line1, line2, city, state, pincode, isDefault, lat, lng }

    public var oneLine: String { [line1, line2, "\(city), \(state) \(pincode)"].filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.joined(separator: ", ") }
    /// What place_order_ship takes as p_address.
    public var json: [String: Any] { ["name": name, "phone": phone, "line1": line1, "line2": line2, "city": city, "state": state, "pincode": pincode] }
}

extension Backend {
    public func addresses() async throws -> [AddressRow] { try await select("addresses", order: "created_at", ascending: false) }
    /// Saves a new address (no id) or edits one; returns the stored row.
    public func saveAddress(me: String, _ a: AddressRow) async throws -> AddressRow {
        var body: [String: Any?] = ["label": a.label, "name": a.name, "phone": a.phone, "line1": a.line1, "line2": a.line2, "city": a.city, "state": a.state, "pincode": a.pincode, "is_default": a.isDefault]
        if let lat = a.lat, let lng = a.lng { body["lat"] = lat; body["lng"] = lng }
        if let id = a.id {
            guard let r = try await update("addresses", body, filters: [.eq("id", id)], returning: AddressRow.self) else { throw BackendError.decoding("addresses: empty update") }
            return r
        }
        var row = body; row["profile_id"] = me
        return try await insert("addresses", row)
    }
    public func deleteAddress(_ id: String) async throws { try await delete("addresses", filters: [.eq("id", id)]) }

    /// Orders from a shop that ships: the address is checked on the server, the shipping fee comes from the shop's own rule.
    public func placeShipOrder(ref: String, listingId: String, lines: [(itemId: String, qty: Int)], address: [String: Any], payment: String) async throws -> String {
        let params: [String: Any?] = [
            "p_listing": listingId,
            "p_lines": lines.map { ["item_id": $0.itemId, "qty": $0.qty] as [String: Any] },
            "p_address": address, "p_payment": payment,
        ]
        return try await once("place_order_ship", ref: ref, params)
    }
    /// The shop hands an accepted shipped order to a carrier ("Self delivery" is fine) with an optional tracking number and link.
    public func shipOrder(_ orderId: String, carrier: String, tracking: String, url: String) async throws {
        try await rpcVoid("ship_order", ["p_order": orderId, "p_carrier": carrier, "p_tracking": tracking, "p_url": url])
    }
    /// The buyer received it, or the shop delivered it itself.
    public func markDelivered(_ orderId: String) async throws { try await rpcVoid("mark_delivered", ["p_order": orderId]) }
    /// Live PLACED orders across all shops where the signed-in user is owner, admin, or assigned handler.
    public func pendingShopOrders() async throws -> [PendingShopOrder] { try await rpcList("pending_shop_orders", [:]) }
    /// Buyer marks a UPI order as paid with an optional UTR / transaction reference.
    public func buyerClaimPayment(_ orderId: String, ref: String = "") async throws -> String {
        try await rpc("buyer_claim_payment", ["p_order": orderId, "p_ref": ref.trimmingCharacters(in: .whitespacesAndNewlines)])
    }
    /// Shop owner/admin confirms payment received (true) or not received yet (false).
    public func vendorConfirmPayment(_ orderId: String, received: Bool) async throws -> String {
        try await rpc("vendor_confirm_payment", ["p_order": orderId, "p_received": received])
    }
}

/// Compact row returned by `pending_shop_orders()` for the global in-app order ring banner.
public struct PendingShopOrder: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var listingId: String
    public var listingTitle: String
    public var buyerId: String
    public var buyerName: String
    public var subtotal: Int
    public var deliveryFee: Int
    public var deliveryMode: String
    public var payment: String
    public var status: String
    public var acceptBy: String?
    public var createdAt: String
    public var assignedTo: String?
    public var linesSummary: String
}
