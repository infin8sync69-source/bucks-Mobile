import Testing
@testable import BucksCore

@Suite struct SearchGapTests {
    @Test func sanitizeRejectsPhoneEmailUrlsAndNoise() {
        #expect(SearchGapClassifier.sanitizeQuery("") == nil)
        #expect(SearchGapClassifier.sanitizeQuery("a") == nil)
        #expect(SearchGapClassifier.sanitizeQuery("9876543210") == nil)
        #expect(SearchGapClassifier.sanitizeQuery("user@example.com") == nil)
        #expect(SearchGapClassifier.sanitizeQuery("https://example.com") == nil)
        #expect(SearchGapClassifier.sanitizeQuery("aaaaa") == nil)
        #expect(SearchGapClassifier.sanitizeQuery("  paneer  ") == "paneer")
        #expect(SearchGapClassifier.sanitizeQuery("ac") == "ac")
        #expect(SearchGapClassifier.sanitizeQuery("plumber") == "plumber")
    }

    @Test func autoOfflineVsNoLocalSupplyAreHonest() {
        let absent = SearchGapClassifier.classify(
            query: "", surface: "RIDE", kindFilter: "AUTO",
            readinessState: "NO_LOCAL_SUPPLY", registeredCount: 0, area: "Madikeri, Kodagu"
        )
        #expect(absent.kind == .autoDriver)
        #expect(absent.ctaLabel == "Invite an auto driver")
        #expect(absent.headline.contains("No autos in Madikeri yet"))
        #expect(!absent.canNotify)

        let offline = SearchGapClassifier.classify(
            query: "", surface: "RIDE", kindFilter: "AUTO",
            readinessState: "OFFLINE_NOW", registeredCount: 3, area: "Madikeri"
        )
        #expect(offline.ctaLabel == "Invite more autos")
        #expect(offline.headline.contains("3 autos registered nearby"))
    }

    @Test func peopleExploreAndContactsNeverEchoSearchedName() {
        for surface in ["PEOPLE", "EXPLORE", "CONTACTS"] {
            let gap = SearchGapClassifier.classify(query: "Ravi Kumar", surface: surface, area: "Madikeri")
            let draft = SearchGapClassifier.buildDraft(gap: gap, shortCode: "ABCD1234")
            #expect(!gap.canNotify)
            #expect(gap.sanitizedQuery == nil)
            #expect(!draft.localizedCaseInsensitiveContains("Ravi"))
        }
    }

    @Test func shopDraftIncludesQueryAndHidesUuidUnlessOptedIn() {
        let gap = SearchGapClassifier.classify(query: "paneer", surface: "SEARCH", area: "Madikeri")
        #expect(gap.kind == .shop)
        #expect(gap.canNotify)
        let uuid = "12345678-1234-1234-1234-1234567890ab"
        let withoutUuid = SearchGapClassifier.buildDraft(gap: gap, shortCode: "ABCD1234", uuid: uuid, includeUuid: false)
        #expect(withoutUuid.contains("paneer"))
        #expect(withoutUuid.contains("play.google.com/store/apps/details?id=com.bucks.app&pcampaignid=web_share"))
        #expect(withoutUuid.contains("referrer=ref%3DABCD1234%26role%3DBUSINESS%26area%3DMadikeri"))
        #expect(!withoutUuid.contains(uuid))

        let withUuid = SearchGapClassifier.buildDraft(gap: gap, shortCode: "ABCD1234", uuid: uuid, includeUuid: true)
        #expect(withUuid.contains("referrer=ref%3D\(uuid)%26role%3DBUSINESS"))
        #expect(withUuid.contains("UUID: \(uuid)"))
    }

    @Test func jobsAndServicesClassifyCorrectly() {
        let job = SearchGapClassifier.classify(surface: "JOBS", jobTypeLabel: "Part-time", area: "Mysuru")
        #expect(job.kind == .jobEmployer)
        #expect(job.headline.contains("part-time jobs in Mysuru"))

        let pro = SearchGapClassifier.classify(query: "plumber", surface: "SEARCH", area: "Mysuru")
        #expect(pro.kind == .servicePro)
        #expect(pro.ctaLabel == "Invite a plumber")
        #expect(pro.canNotify)
    }
}
