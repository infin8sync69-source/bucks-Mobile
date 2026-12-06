import Foundation
import Testing
@testable import BucksCore

/// Phase 1b, Phase 2 and global client pieces: decoding the new functions' rows, the switches' fallback, money with its currency.
@MainActor struct NextPhasesTests {
    private func decode<T: Decodable>(_ t: T.Type, _ json: Any) throws -> T {
        try Backend.decoder.decode(T.self, from: JSONSerialization.data(withJSONObject: json))
    }

    @Test func newRowsDecode() throws {
        let trust = try decode([PersonTrust].self, [["up": 9, "down": 1, "votes": 10, "pct": 90, "shown": true], ["up": 2, "down": 0, "votes": 2, "pct": NSNull(), "shown": false]])
        #expect(trust[0].label == "90% recommend")
        #expect(trust[1].label == nil)
        let prefs = try decode(SocialPrefs.self, ["sync_auto_accept": false, "personalise": false, "can_change": false])
        #expect(!prefs.canChange && !prefs.personalise)
        let offer = try decode(BookingOffer.self, ["vehicle_id": "v1", "kind": "MINI_TRUCK", "model": "Tata Ace", "owner_id": "o", "owner_name": "Jan", "owner_trust_up": 9,
                                                   "owner_trust_down": 1, "area_label": "City", "scope": "CITY", "currency": "INR", "price": "960.50", "parts": ["base": 300], "distance_m": 1200, "best": true])
        #expect(offer.price == 960.5 && offer.best && FleetKind.label(offer.kind) == "Mini truck")
        let booking = try decode(Booking.self, ["id": "b1", "use": "GOODS", "kinds": ["PICKUP"], "pickup_label": "A", "drop_label": "B", "km": 12.5, "currency": "INR", "status": "OFFERED", "created_at": "2026-12-02"])
        #expect(booking.statusLabel == "Waiting for the owner" && booking.active)
        let fleet = try decode(FleetVehicle.self, ["id": "v", "kind": "TRUCK", "plate": "KA01", "status": "ACTIVE", "uses": ["GOODS"], "areas": 1, "rates": 2, "online": false, "drivers": 2, "jobs_30d": 4, "earned_30d": ["INR": 1090.0]])
        #expect(fleet.jobs30d == 4 && Money.totals(fleet.earned30d) == Money.format(1090, currency: "INR"))
        let job = try decode(FleetJob.self, ["source": "BOOKING", "id": "j1", "plate": "KA01", "driver_name": "Suresh", "status": "COMPLETED", "km": 10.0, "amount": 1090.0, "currency": "INR", "at": "2026-12-02T10:00:00Z"])
        #expect(job.source == "BOOKING" && job.amount == 1090.0)
        let hit = try decode(SearchHit.self, ["id": "l", "kind": "BUSINESS", "title": "Shop", "section": "SHIPS", "synced_recommenders": 2, "why": ["SHIPS", "SYNCED:2"]])
        #expect(hit.section == "SHIPS" && hit.syncedRecommenders == 2 && hit.why.count == 2)
        let req = try decode(MyPageSyncRequest.self, ["listing_id": "l1", "title": "Bakery", "kind": "BUSINESS", "requested_at": "2026-12-02"])
        #expect(req.id == "l1" && req.title == "Bakery")
        let row = try decode(FeedRow.self, ["id": "p", "author_id": "a", "reason": "POPULAR", "distance_m": 800])
        #expect(row.reason == "POPULAR" && row.distanceM == 800)
    }

    @Test func moneyKeepsItsCurrency() {
        #expect(Money.format(1200, currency: "INR").contains("1,200"))
        #expect(Money.format(96, currency: "EUR").contains("96"))
        #expect(Money.totals(.emptyObject) == "–")
    }

    @Test func switchesAreOffByDefaultAndFallBack() async throws {
        let f = Features.shared
        for k in Features.Key.allCases { f.set(k, false) }
        #expect(Features.Key.allCases.allSatisfy { !f.isOn($0) })
        // Off: today's call answers and the new one is never tried.
        var triedNext = false
        let a = try await f.fallback(.feedV2, next: { triedNext = true; return 2 }, today: { 1 })
        #expect(a == 1 && !triedNext)
        // On, but the server has no such function: today's call answers and the switch turns itself off.
        f.set(.feedV2, true)
        let b = try await f.fallback(.feedV2, next: { () async throws -> Int in throw BackendError.http(status: 404, body: "{\"code\":\"PGRST202\"}") }, today: { 1 })
        #expect(b == 1 && !f.isOn(.feedV2))
        #expect(Features.isMissingFunction(BackendError.http(status: 404, body: "")))
        #expect(!Features.isMissingFunction(BackendError.transport("offline")))
    }
}
