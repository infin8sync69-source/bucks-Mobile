import Foundation

// Calls of backend Phase 1b, Phase 2 and global (claude/backend-phases-81f119, docs/backend/*.md). None of these functions is on the
// live database yet: screens reach them only through `Features` switches (off by default), with today's call as the fallback.

private extension KeyedDecodingContainer {
    func s(_ k: Key, _ d: String = "") -> String { (try? decodeIfPresent(String.self, forKey: k)) ?? d }
    func so(_ k: Key) -> String? { (try? decodeIfPresent(String.self, forKey: k)) ?? nil }
    func i(_ k: Key, _ d: Int = 0) -> Int { (try? decodeIfPresent(Int.self, forKey: k)) ?? d }
    func io(_ k: Key) -> Int? { (try? decodeIfPresent(Int.self, forKey: k)) ?? nil }
    func b(_ k: Key, _ d: Bool = false) -> Bool { (try? decodeIfPresent(Bool.self, forKey: k)) ?? d }
    func list(_ k: Key) -> [String] { (try? decodeIfPresent([String].self, forKey: k)) ?? [] }
    func j(_ k: Key) -> JSONValue { (try? decodeIfPresent(JSONValue.self, forKey: k)) ?? .emptyObject }
    /// numeric columns arrive as JSON numbers, sometimes as strings.
    func n(_ k: Key) -> Double? {
        if let d = (try? decodeIfPresent(Double.self, forKey: k)) ?? nil { return d }
        if let t = (try? decodeIfPresent(String.self, forKey: k)) ?? nil { return Double(t) }
        return nil
    }
}

/// Any key, for the two "…_30d" columns: Foundation's snake-case conversion spells them in a way that's easy to get wrong
/// ("jobs_30d"), so they are found by comparing lowercased names.
private struct AnyKey: CodingKey {
    var stringValue: String; var intValue: Int? { nil }
    init?(stringValue: String) { self.stringValue = stringValue }
    init?(intValue: Int) { nil }
}
private func last30(_ d: Decoder) -> (jobs: Int, earned: JSONValue) {
    guard let c = try? d.container(keyedBy: AnyKey.self) else { return (0, .emptyObject) }
    var jobs = 0, earned = JSONValue.emptyObject
    for k in c.allKeys {
        let low = k.stringValue.lowercased().replacingOccurrences(of: "_", with: "")
        if low == "jobs30d" { jobs = (try? c.decode(Int.self, forKey: k)) ?? 0 }
        if low == "earned30d" { earned = (try? c.decode(JSONValue.self, forKey: k)) ?? .emptyObject }
    }
    return (jobs, earned)
}

// MARK: - Phase 1b

/// "Popular near you" pages (popular_pages_near): never mine, never ones I sync with.
public struct PopularPage: Decodable, Hashable, Sendable, Identifiable {
    public var id: String, kind: String, title: String, category: String, area: String, photoUrl: String?
    public var trustUp: Int, trustDown: Int, distanceM: Double
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: K.self)
        id = try c.decode(String.self, forKey: .id); kind = c.s(.kind); title = c.s(.title); category = c.s(.category); area = c.s(.area); photoUrl = c.so(.photoUrl)
        trustUp = c.i(.trustUp); trustDown = c.i(.trustDown); distanceM = c.n(.distanceM) ?? 0
    }
    private enum K: String, CodingKey { case id, kind, title, category, area, photoUrl, trustUp, trustDown, distanceM }
}

/// my_social_prefs: `canChange` is false for under-18s (both switches stay off and can't be turned on).
public struct SocialPrefs: Decodable, Hashable, Sendable {
    public var syncAutoAccept: Bool, personalise: Bool, canChange: Bool
    public init(syncAutoAccept: Bool = false, personalise: Bool = true, canChange: Bool = true) { self.syncAutoAccept = syncAutoAccept; self.personalise = personalise; self.canChange = canChange }
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: K.self)
        syncAutoAccept = c.b(.syncAutoAccept); personalise = c.b(.personalise, true); canChange = c.b(.canChange)
    }
    private enum K: String, CodingKey { case syncAutoAccept, personalise, canChange }
}

/// Someone waiting to sync with a page I run (page_sync_requests).
public struct PageSyncRequester: Decodable, Hashable, Sendable, Identifiable {
    public var profileId: String, name: String, shortCode: String, area: String, requestedAt: String
    public var id: String { profileId }
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: K.self)
        profileId = try c.decode(String.self, forKey: .profileId); name = c.s(.name); shortCode = c.s(.shortCode); area = c.s(.area); requestedAt = c.s(.requestedAt)
    }
    private enum K: String, CodingKey { case profileId, name, shortCode, area, requestedAt }
}

/// A manual-approval page sync request I have sent that is still pending (my_page_sync_requests).
public struct MyPageSyncRequest: Decodable, Hashable, Sendable, Identifiable {
    public var listingId: String, title: String, kind: String, requestedAt: String
    public var id: String { listingId }
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: K.self)
        listingId = try c.decode(String.self, forKey: .listingId); title = c.s(.title); kind = c.s(.kind); requestedAt = c.s(.requestedAt)
    }
    private enum K: String, CodingKey { case listingId, title, kind, requestedAt }
}

/// person_trust: show "N% recommend" only when `shown` (enough votes; `pct` is nil below the minimum).
public struct PersonTrust: Decodable, Hashable, Sendable {
    public var up: Int, down: Int, votes: Int, pct: Int?, shown: Bool
    public init(up: Int = 0, down: Int = 0, votes: Int = 0, pct: Int? = nil, shown: Bool = false) { self.up = up; self.down = down; self.votes = votes; self.pct = pct; self.shown = shown }
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: K.self)
        up = c.i(.up); down = c.i(.down); votes = c.i(.votes); pct = c.io(.pct); shown = c.b(.shown)
    }
    private enum K: String, CodingKey { case up, down, votes, pct, shown }
    /// What the profile may show: the percentage only when the server says so.
    public var label: String? { shown ? pct.map { "\($0)% recommend" } : nil }
}

public enum FeedSort: String, CaseIterable, Sendable { case newest = "NEWEST", recommended = "RECOMMENDED"
    public var label: String { self == .newest ? "Newest" : "Most recommended" } }
public enum FeedKind: String, CaseIterable, Sendable { case all = "ALL", video = "VIDEO", image = "IMAGE", file = "FILE"
    public var label: String { switch self { case .all: "All"; case .video: "Videos"; case .image: "Images"; case .file: "Files" } } }

public extension Backend {
    /// B1, B2: only me, people and pages I sync with. NEWEST pages by `before`, RECOMMENDED by `offset`.
    func feedV2(sort: FeedSort, kind: FeedKind, before: String? = nil, offset: Int = 0) async throws -> [FeedRow] {
        var p: [String: Any?] = ["p_sort": sort.rawValue, "p_kind": kind.rawValue, "p_offset": offset]
        if let before { p["before"] = before }
        return try await rpcList("feed_v2", p)
    }
    /// B3: RECOMMENDED (today's Explore), NEARBY (posts near me not from syncs), POPULAR (NEARBY with at least one ↑).
    func exploreV2(scope: String, kind: String, q: String, at: LatLng?) async throws -> [FeedRow] {
        let t = q.trimmingCharacters(in: .whitespacesAndNewlines)
        var p: [String: Any?] = ["p_scope": scope, "p_kind": kind, "q": t.isEmpty ? nil : t]
        if let at { p["lat"] = at.lat; p["lng"] = at.lng }
        return try await rpcList("explore_v2", p)
    }
    func popularPagesNear(_ at: LatLng) async throws -> [PopularPage] { try await rpcList("popular_pages_near", ["lat": at.lat, "lng": at.lng]) }

    func mySocialPrefs() async throws -> SocialPrefs? { try await rpcList("my_social_prefs").first }
    func setSocialPrefs(autoAccept: Bool? = nil, personalise: Bool? = nil) async throws -> SocialPrefs? {
        try await rpcList("set_social_prefs", ["p_sync_auto_accept": autoAccept, "p_personalise": personalise]).first
    }
    /// B4: 'ACCEPTED' or 'PENDING' (the page approves by hand).
    func syncPage(_ listing: String) async throws -> String { try await rpc("sync_page", ["p_listing": listing]) }
    func unsyncPage(_ listing: String) async throws { try await rpcVoid("unsync_page", ["p_listing": listing]) }
    func pageSyncState(_ listing: String) async throws -> String { try await rpc("page_sync_state", ["p_listing": listing]) }
    func myPageSyncRequests() async throws -> [MyPageSyncRequest] { try await rpcList("my_page_sync_requests") }
    func pageSyncRequests(_ listing: String) async throws -> [PageSyncRequester] { try await rpcList("page_sync_requests", ["p_listing": listing]) }
    func respondPageSync(_ listing: String, profile: String, accept: Bool) async throws -> String {
        try await rpc("respond_page_sync", ["p_listing": listing, "p_profile": profile, "p_accept": accept])
    }
    /// AUTO or MANUAL; AUTO accepts everyone waiting.
    func setPageSyncApproval(_ listing: String, manual: Bool) async throws -> String {
        try await rpc("set_page_sync_approval", ["p_listing": listing, "p_mode": manual ? "MANUAL" : "AUTO"])
    }
    func personTrust(_ profile: String) async throws -> PersonTrust? { try await rpcList("person_trust", ["p_profile": profile]).first }
    func rateBuyer(_ order: String, vote: Int, comment: String, reason: String?) async throws {
        try await rpcVoid("rate_buyer", ["p_order": order, "p_vote": vote, "p_comment": comment, "p_reason": reason])
    }
    /// D1, D3, D4: search_listings' answer plus section (LOCAL before SHIPS), the open-now filter and why each result is there.
    func searchV2(_ q: String, at: LatLng, radiusM: Int, kinds: [String]?, services: [String]?, openNow: Bool) async throws -> [SearchHit] {
        var p: [String: Any?] = ["q": q, "lat": at.lat, "lng": at.lng, "radius_m": radiusM, "p_open_now": openNow]
        if let kinds { p["kinds"] = kinds }
        if let services { p["services"] = services }
        return try await rpcList("search_v2", p)
    }
}

// MARK: - Phase 2: bookings with owners' offers, rate cards, fleet

public enum BookingUse: String, CaseIterable, Sendable {
    case people = "PEOPLE", goods = "GOODS", rent = "RENT", equipment = "EQUIPMENT"
    public var label: String { switch self { case .people: "People"; case .goods: "Goods"; case .rent: "Rent out"; case .equipment: "Equipment hire" } }
}

/// Every vehicle kind of Phase 2 (vehicle_kinds()), with the words the boards use.
public enum FleetKind {
    public static let all: [(key: String, label: String)] = [
        ("BIKE", "Bike"), ("AUTO", "Auto"), ("CAB", "Car"), ("SUV_VAN", "SUV or van"), ("BUS", "Bus"), ("CARGO_BIKE", "Cargo bike"),
        ("MINI_TRUCK", "Mini truck"), ("PICKUP", "Pickup"), ("TRUCK", "Truck"), ("TRAILER", "Trailer"), ("TRACTOR", "Tractor"),
        ("TOW_TRUCK", "Tow truck"), ("CRANE", "Crane or JCB"), ("AMBULANCE", "Ambulance"), ("OTHER", "Other"),
    ]
    public static func label(_ k: String) -> String { all.first { $0.key == k }?.label ?? k.capitalized }
    /// Kinds that fit a use (used to suggest; the server's offers decide).
    public static func forUse(_ u: BookingUse) -> [String] {
        switch u {
        case .people: ["AUTO", "CAB", "SUV_VAN", "BUS", "AMBULANCE"]
        case .goods: ["BIKE", "CARGO_BIKE", "MINI_TRUCK", "PICKUP", "TRUCK", "TRAILER"]
        case .rent: ["CAB", "SUV_VAN", "BUS", "MINI_TRUCK", "PICKUP", "TRUCK"]
        case .equipment: ["TRACTOR", "TOW_TRUCK", "CRANE"]
        }
    }
}

public struct Booking: Decodable, Hashable, Sendable, Identifiable {
    public var id: String, use: String, kinds: [String], pickupLabel: String, dropLabel: String, km: Double, hours: Double?
    public var scheduledAt: String?, passengers: Int?, goods: JSONValue, notes: String, currency: String, status: String
    public var vehicleId: String?, price: Double?, finalPrice: Double?, respondBy: String?, createdAt: String
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: K.self)
        id = try c.decode(String.self, forKey: .id); use = c.s(.use); kinds = c.list(.kinds); pickupLabel = c.s(.pickupLabel); dropLabel = c.s(.dropLabel)
        km = c.n(.km) ?? 0; hours = c.n(.hours); scheduledAt = c.so(.scheduledAt); passengers = c.io(.passengers); goods = c.j(.goods); notes = c.s(.notes)
        currency = c.s(.currency, "INR"); status = c.s(.status, "OPEN"); vehicleId = c.so(.vehicleId); price = c.n(.price); finalPrice = c.n(.finalPrice)
        respondBy = c.so(.respondBy); createdAt = c.s(.createdAt)
    }
    private enum K: String, CodingKey { case id, use, kinds, pickupLabel, dropLabel, km, hours, scheduledAt, passengers, goods, notes, currency, status, vehicleId, price, finalPrice, respondBy, createdAt }
    public var statusLabel: String {
        switch status {
        case "OPEN": "Looking for offers"; case "OFFERED": "Waiting for the owner"; case "BOOKED": "Booked"; case "IN_PROGRESS": "On the way"
        case "COMPLETED": "Done"; case "CANCELLED": "Cancelled"; case "EXPIRED": "Expired"; default: status.capitalized
        }
    }
    public var active: Bool { ["OPEN", "OFFERED", "BOOKED", "IN_PROGRESS"].contains(status) }
}

/// One owner's offer: their own rate card priced for this booking. `best` marks the best match (same currency, lowest price, trust, nearest).
public struct BookingOffer: Decodable, Hashable, Sendable, Identifiable {
    public var vehicleId: String, kind: String, model: String, seats: Int?, capacityKg: Int?, ownerId: String, ownerName: String
    public var ownerTrustUp: Int, ownerTrustDown: Int, areaLabel: String, scope: String, currency: String, price: Double, parts: JSONValue
    public var distanceM: Double, best: Bool
    public var id: String { vehicleId }
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: K.self)
        vehicleId = try c.decode(String.self, forKey: .vehicleId); kind = c.s(.kind); model = c.s(.model); seats = c.io(.seats); capacityKg = c.io(.capacityKg)
        ownerId = c.s(.ownerId); ownerName = c.s(.ownerName); ownerTrustUp = c.i(.ownerTrustUp); ownerTrustDown = c.i(.ownerTrustDown); areaLabel = c.s(.areaLabel)
        scope = c.s(.scope); currency = c.s(.currency, "INR"); price = c.n(.price) ?? 0; parts = c.j(.parts); distanceM = c.n(.distanceM) ?? 0; best = c.b(.best)
    }
    private enum K: String, CodingKey { case vehicleId, kind, model, seats, capacityKg, ownerId, ownerName, ownerTrustUp, ownerTrustDown, areaLabel, scope, currency, price, parts, distanceM, best }
}

/// A booking for one of my vehicles (vehicle_bookings): what the owner answers and the driver does.
public struct VehicleBooking: Decodable, Hashable, Sendable, Identifiable {
    public var id: String, vehicleId: String, plate: String, status: String, use: String, customerName: String, pickupLabel: String, dropLabel: String
    public var km: Double, hours: Double?, scheduledAt: String?, passengers: Int?, goods: JSONValue, loadingHelp: Bool, helpers: Int, notes: String
    public var currency: String, price: Double?, finalPrice: Double?, respondBy: String?, driverId: String?, createdAt: String
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: K.self)
        id = try c.decode(String.self, forKey: .id); vehicleId = c.s(.vehicleId); plate = c.s(.plate); status = c.s(.status); use = c.s(.use); customerName = c.s(.customerName)
        pickupLabel = c.s(.pickupLabel); dropLabel = c.s(.dropLabel); km = c.n(.km) ?? 0; hours = c.n(.hours); scheduledAt = c.so(.scheduledAt); passengers = c.io(.passengers)
        goods = c.j(.goods); loadingHelp = c.b(.loadingHelp); helpers = c.i(.helpers); notes = c.s(.notes); currency = c.s(.currency, "INR"); price = c.n(.price)
        finalPrice = c.n(.finalPrice); respondBy = c.so(.respondBy); driverId = c.so(.driverId); createdAt = c.s(.createdAt)
    }
    private enum K: String, CodingKey { case id, vehicleId, plate, status, use, customerName, pickupLabel, dropLabel, km, hours, scheduledAt, passengers, goods, loadingHelp, helpers, notes, currency, price, finalPrice, respondBy, driverId, createdAt }
}

/// An owner's price for one vehicle × use × (area or default). Amounts are in the currency's main unit.
public struct VehicleRate: Decodable, Hashable, Sendable, Identifiable {
    public var id: String, vehicleId: String, use: String, areaId: String?, currency: String
    public var base: Double, perKm: Double, perHour: Double, perDay: Double, minFare: Double, waitPerMin: Double, nightPct: Double, emptyReturnPct: Double
    public var tollsToCustomer: Bool, active: Bool
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: K.self)
        id = try c.decode(String.self, forKey: .id); vehicleId = c.s(.vehicleId); use = c.s(.use); areaId = c.so(.areaId); currency = c.s(.currency, "INR")
        base = c.n(.base) ?? 0; perKm = c.n(.perKm) ?? 0; perHour = c.n(.perHour) ?? 0; perDay = c.n(.perDay) ?? 0; minFare = c.n(.minFare) ?? 0
        waitPerMin = c.n(.waitPerMin) ?? 0; nightPct = c.n(.nightPct) ?? 0; emptyReturnPct = c.n(.emptyReturnPct) ?? 0
        tollsToCustomer = c.b(.tollsToCustomer); active = c.b(.active, true)
    }
    private enum K: String, CodingKey { case id, vehicleId, use, areaId, currency, base, perKm, perHour, perDay, minFare, waitPerMin, nightPct, emptyReturnPct, tollsToCustomer, active }
}

public struct VehicleArea: Decodable, Hashable, Sendable, Identifiable {
    public var id: String, vehicleId: String, label: String, scope: String, radiusM: Int, countries: [String], active: Bool
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: K.self)
        id = try c.decode(String.self, forKey: .id); vehicleId = c.s(.vehicleId); label = c.s(.label); scope = c.s(.scope, "CITY"); radiusM = c.i(.radiusM)
        countries = c.list(.countries); active = c.b(.active, true)
    }
    private enum K: String, CodingKey { case id, vehicleId, label, scope, radiusM, countries, active }
    public var scopeLabel: String { switch scope { case "INTERCITY": "Intercity"; case "CROSS_BORDER": "Cross-border"; default: "My city" } }
}

public struct FleetVehicle: Decodable, Hashable, Sendable, Identifiable {
    public var id: String, kind: String, model: String, plate: String, status: String, uses: [String], areas: Int, rates: Int, online: Bool
    public var drivers: Int, jobs30d: Int, earned30d: JSONValue
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: K.self)
        id = try c.decode(String.self, forKey: .id); kind = c.s(.kind); model = c.s(.model); plate = c.s(.plate); status = c.s(.status); uses = c.list(.uses)
        areas = c.i(.areas); rates = c.i(.rates); online = c.b(.online); drivers = c.i(.drivers)
        (jobs30d, earned30d) = last30(d)
    }
    private enum K: String, CodingKey { case id, kind, model, plate, status, uses, areas, rates, online, drivers }
}

public struct FleetDriver: Decodable, Hashable, Sendable, Identifiable {
    public var profileId: String, name: String, vehicleId: String, plate: String, role: String, online: Bool, jobs30d: Int, earned30d: JSONValue
    public var id: String { profileId + vehicleId }
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: K.self)
        profileId = c.s(.profileId); name = c.s(.name); vehicleId = c.s(.vehicleId); plate = c.s(.plate); role = c.s(.role); online = c.b(.online)
        (jobs30d, earned30d) = last30(d)
    }
    private enum K: String, CodingKey { case profileId, name, vehicleId, plate, role, online }
}

public struct FleetJob: Decodable, Hashable, Sendable, Identifiable {
    public var source: String, id: String, vehicleId: String?, plate: String, driverId: String?, driverName: String?
    public var status: String, km: Double?, amount: Double?, currency: String, at: String
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: K.self)
        source = c.s(.source); id = try c.decode(String.self, forKey: .id); vehicleId = c.so(.vehicleId); plate = c.s(.plate)
        driverId = c.so(.driverId); driverName = c.so(.driverName); status = c.s(.status); km = c.n(.km); amount = c.n(.amount)
        currency = c.s(.currency, "INR"); at = c.s(.at)
    }
    private enum K: String, CodingKey { case source, id, vehicleId, plate, driverId, driverName, status, km, amount, currency, at }
}

public struct FleetPayout: Decodable, Hashable, Sendable, Identifiable {
    public var vehicleId: String, plate: String, driverId: String?, driverName: String, currency: String, jobs: Int, gross: Double
    public var id: String { vehicleId + (driverId ?? "") + currency }
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: K.self)
        vehicleId = c.s(.vehicleId); plate = c.s(.plate); driverId = c.so(.driverId); driverName = c.s(.driverName); currency = c.s(.currency, "INR")
        jobs = c.i(.jobs); gross = c.n(.gross) ?? 0
    }
    private enum K: String, CodingKey { case vehicleId, plate, driverId, driverName, currency, jobs, gross }
}

public extension Backend {
    /// `p` follows create_booking's jsonb: use, kinds, pickup/drop {lat, lng, label, country}, km, hours, scheduled_at, passengers, goods, notes…
    func createBooking(_ p: [String: Any]) async throws -> Booking { try await rpc("create_booking", ["p": p]) }
    func bookingOffers(_ booking: String) async throws -> [BookingOffer] { try await rpcList("booking_offers", ["p_booking": booking]) }
    /// nil vehicle = the best match.
    func chooseOffer(_ booking: String, vehicle: String?) async throws -> Booking { try await rpc("choose_offer", ["p_booking": booking, "p_vehicle": vehicle]) }
    func cancelBooking(_ booking: String) async throws -> Booking { try await rpc("cancel_booking", ["p_booking": booking]) }
    func myBookings() async throws -> [Booking] { try await rpcList("my_bookings") }
    func contactForBooking(_ booking: String) async throws -> String? { try await rpc("contact_for_booking", ["p_booking": booking]) }
    func rateBooking(_ booking: String, vote: Int, comment: String, reason: String?) async throws {
        try await rpcVoid("rate_booking", ["p_booking": booking, "p_vote": vote, "p_comment": comment, "p_reason": reason])
    }
    func vehicleBookings() async throws -> [VehicleBooking] { try await rpcList("vehicle_bookings") }
    /// nil driver = me (I must be one of the vehicle's people, and an adult).
    func respondBooking(_ booking: String, accept: Bool, driver: String? = nil) async throws {
        let _: JSONValue = try await rpc("respond_booking", ["p_booking": booking, "p_accept": accept, "p_driver": driver])
    }
    func startBooking(_ booking: String) async throws { let _: JSONValue = try await rpc("start_booking", ["p_booking": booking]) }
    func completeBooking(_ booking: String, waitMin: Int, tolls: Double) async throws {
        let _: JSONValue = try await rpc("complete_booking", ["p_booking": booking, "p_wait_min": waitMin, "p_tolls": tolls])
    }

    func setVehicleProfile(_ vehicle: String, uses: [String]?, seats: Int?, capacityKg: Int?) async throws {
        let _: JSONValue = try await rpc("set_vehicle_profile", ["p_vehicle": vehicle, "p_uses": uses, "p_seats": seats, "p_capacity_kg": capacityKg])
    }
    func vehicleAreas(_ vehicle: String) async throws -> [VehicleArea] { try await select("vehicle_areas", filters: [.eq("vehicle_id", vehicle)]) }
    func setVehicleArea(_ vehicle: String, at: LatLng, radiusM: Int, scope: String, label: String, id: String? = nil) async throws -> String {
        try await rpc("set_vehicle_area", ["p_vehicle": vehicle, "p_lat": at.lat, "p_lng": at.lng, "p_radius_m": radiusM, "p_scope": scope, "p_label": label, "p_id": id])
    }
    func deleteVehicleArea(_ id: String) async throws { try await rpcVoid("delete_vehicle_area", ["p_area": id]) }
    func vehicleRates(_ vehicle: String) async throws -> [VehicleRate] { try await select("vehicle_rates", filters: [.eq("vehicle_id", vehicle)]) }
    func setVehicleRate(_ vehicle: String, rate: [String: Any]) async throws -> String { try await rpc("set_vehicle_rate", ["p_vehicle": vehicle, "p_rate": rate]) }
    func deleteVehicleRate(_ id: String) async throws { try await rpcVoid("delete_vehicle_rate", ["p_rate": id]) }

    func fleetVehicles() async throws -> [FleetVehicle] { try await rpcList("fleet_vehicles") }
    func fleetDrivers() async throws -> [FleetDriver] { try await rpcList("fleet_drivers") }
    func fleetJobs() async throws -> [FleetJob] { try await rpcList("fleet_jobs") }
    func fleetPayouts() async throws -> [FleetPayout] { try await rpcList("fleet_payouts") }
}

// MARK: - Global

public struct CountryInfo: Decodable, Hashable, Sendable, Identifiable {
    public var code: String, name: String, enabled: Bool, dialCode: String, currency: String, minorUnits: Int, currencySymbol: String, addressFormat: JSONValue
    public var id: String { code }
    public init(code: String, name: String, enabled: Bool, dialCode: String, currency: String, minorUnits: Int, currencySymbol: String, addressFormat: JSONValue = .emptyObject) {
        self.code = code; self.name = name; self.enabled = enabled; self.dialCode = dialCode; self.currency = currency; self.minorUnits = minorUnits
        self.currencySymbol = currencySymbol; self.addressFormat = addressFormat
    }
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: K.self)
        code = try c.decode(String.self, forKey: .code); name = c.s(.name); enabled = c.b(.enabled); dialCode = c.s(.dialCode); currency = c.s(.currency, "INR")
        minorUnits = c.i(.minorUnits, 2); currencySymbol = c.s(.currencySymbol); addressFormat = c.j(.addressFormat)
    }
    private enum K: String, CodingKey { case code, name, enabled, dialCode, currency, minorUnits, currencySymbol, addressFormat }
    /// The only country on today (GLOBAL.md: "switch on India only"), bundled so the sign-in screen can show it before sign-in.
    public static let india = CountryInfo(code: "IN", name: "India", enabled: true, dialCode: "+91", currency: "INR", minorUnits: 2, currencySymbol: "₹")
}

public extension Backend {
    func countriesList() async throws -> [CountryInfo] { try await rpcList("countries_list") }
    /// Only before the page's first order, and only the currency of a country that is on.
    func setListingCurrency(_ listing: String, currency: String) async throws -> String { try await rpc("set_listing_currency", ["p_listing": listing, "p_currency": currency]) }
}

/// Prices with their currency (GLOBAL.md: a currency on every price; no conversion anywhere). INR keeps today's "₹1,200".
public enum Money {
    public static func format(_ amount: Double, currency: String, locale: Locale = Locale(identifier: "en_IN")) -> String {
        let f = NumberFormatter()
        f.numberStyle = .currency; f.currencyCode = currency; f.locale = currency == "INR" ? Locale(identifier: "en_IN") : locale
        f.maximumFractionDigits = amount.rounded() == amount ? 0 : 2
        f.minimumFractionDigits = 0
        return f.string(from: NSNumber(value: amount)) ?? "\(currency) \(amount)"
    }
    /// Totals per currency (fleet `earned_30d` is {"INR": 1090.0, …}), never added across currencies.
    public static func totals(_ json: JSONValue) -> String {
        guard case let .object(o) = json, !o.isEmpty else { return "–" }
        return o.keys.sorted().compactMap { k -> String? in
            guard let v = o[k] else { return nil }
            switch v { case .number(let n): return format(n, currency: k); case .string(let s): return Double(s).map { format($0, currency: k) }; default: return nil }
        }.joined(separator: " · ")
    }
}
