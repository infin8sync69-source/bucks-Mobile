import Foundation
import Testing
@testable import BucksCore

@Suite struct ListingActivityTests {
    @Test func needsYouPutsWaitingOrdersFirstThenApplicationsFollowsAndDocuments() {
        let rows = [ListingActivity(listingId: "a", title: "Meena Meals", applicationsNew: 1, docsAttention: 1),
                    ListingActivity(listingId: "b", title: "Meena Stores", ordersWaiting: 2, followRequests: 3),
                    ListingActivity(listingId: "c", title: "Quiet page")]
        #expect(rows.todos.map(\.line) == ["2 orders waiting for you", "1 new job application", "3 follow requests", "1 document needed to go live"])
        #expect(rows.todos.map(\.listingId) == ["b", "a", "b", "a"])
    }

    @Test func feedLinesSayWhatHappened() {
        func e(_ kind: String, _ detail: String? = nil, _ amount: Int? = nil, who: String = "Deepa") -> String {
            ActivityEvent(at: "2026-12-12T10:00:00Z", listingId: "l", listingTitle: "Meena Stores", kind: kind, ref: nil, who: who, detail: detail, amount: amount).line
        }
        #expect(e("ORDER", "PLACED", 450) == "Deepa ordered ₹450")
        #expect(e("REVIEW", nil, -1) == "Deepa left a bad review")
        #expect(e("APPLICATION", "Cook") == "Deepa applied for Cook")
        #expect(e("DOCUMENT", "REJECTED", who: "FSSAI licence") == "FSSAI licence was rejected")
    }

    @Test func activityDecodesFromTheServerRow() throws {
        let json = #"[{"listing_id":"x","title":"Shop","kind":"BUSINESS","status":"LIVE","online":true,"orders_waiting":2,"orders_active":0,"applications_new":0,"follow_requests":0,"docs_attention":0,"orders_week":5,"sales_week":1200,"recs_week":1,"reviews_up_week":2,"reviews_down_week":0,"last_activity":null}]"#
        let rows = try Backend.decoder.decode([ListingActivity].self, from: Data(json.utf8))
        #expect(rows.first?.ordersWaiting == 2 && rows.first?.salesWeek == 1200)
    }
}
