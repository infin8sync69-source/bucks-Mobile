import Foundation
import Testing
@testable import BucksCore

@Suite struct SwotLaunchWinsTests {
    @Test func pendingReferralParsesWebAndCustomSchemeLinks() {
        let web = PendingReferral.parse("https://bucks.app/join?ref=ABCD1234&role=DRIVER&area=Madikeri+Town")
        #expect(web?.ref == "ABCD1234")
        #expect(web?.role == "DRIVER")
        #expect(web?.area == "Madikeri Town")
        #expect(web?.targetHint == "vehicles")

        let custom = PendingReferral.parse("bucks://join?ref=12345678-1234-1234-1234-1234567890ab&role=BUSINESS")
        #expect(custom?.role == "BUSINESS")
        #expect(custom?.targetHint == "listings")

        let unknown = PendingReferral.parse("https://bucks.app/join?ref=ABCD1234&role=WEIRD")
        #expect(unknown?.role == "GENERAL")
        #expect(unknown?.targetHint == "referrals")

        #expect(PendingReferral.parse("https://evil.example/join?ref=ABCD1234") == nil)
        #expect(PendingReferral.parse("https://bucks.app/join?ref=ab") == nil)
        #expect(PendingReferral.parse("https://bucks.app/other?ref=ABCD1234") == nil)
    }

    @Test func starterPacksAreValidNativeCsvs() throws {
        #expect(CatalogueCsv.starterPacks.count == 4)
        let d = JSONDecoder()
        d.keyDecodingStrategy = .convertFromSnakeCase
        for pack in CatalogueCsv.starterPacks {
            let csv = CatalogueCsv.exportStarterPack(pack.key)
            let kind = pack.key == "SALON" ? "SKILL" : "BUSINESS"
            var obj: [String: Any] = [
                "id": "l-test", "kind": kind, "owner_id": "u-1",
                "title": "Test \(pack.key)", "category": pack.key, "status": "LIVE", "online": true,
            ]
            if kind == "BUSINESS" { obj["type_key"] = "RETAIL_SHOP" }
            let listing = try d.decode(ListingRow.self, from: JSONSerialization.data(withJSONObject: obj))
            let plan = CatalogueCsv.parse(rawText: csv, listing: listing, existingItems: [])
            #expect(plan.errors.isEmpty)
            #expect(plan.rows.count == 5)
        }
    }

    @Test func vernacularInviteDraftsIncludeNativeCopyAndLink() {
        let gap = SearchGapClassifier.classify(surface: "RIDE", kindFilter: "AUTO", area: "Madikeri")
        for lang in InviteLang.allCases {
            let draft = SearchGapClassifier.buildDraft(gap: gap, shortCode: "ABCD1234", lang: lang)
            #expect(draft.contains("Madikeri"))
            #expect(draft.contains("referrer=ref%3DABCD1234%26role%3DDRIVER"))
        }
        #expect(SearchGapClassifier.buildDraft(gap: gap, shortCode: "ABCD1234", lang: .kn).contains("ಆಟೋ"))
        #expect(SearchGapClassifier.buildDraft(gap: gap, shortCode: "ABCD1234", lang: .hi).contains("ऑटो"))
    }
}
