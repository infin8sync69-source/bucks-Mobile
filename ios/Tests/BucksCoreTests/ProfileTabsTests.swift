import Testing
@testable import BucksCore

/// Same first and last tabs on every profile; only the middle changes, and empty type tabs are hidden.
struct ProfileTabsTests {
    private func keys(_ k: String, _ p: Bool, _ s: Bool, _ j: Bool) -> [String] { ProfileTabs.of(kind: k, hasProducts: p, hasServices: s, hasJobs: j).map(\.key) }

    @Test func tabOrderByKind() {
        #expect(keys("PERSON", true, true, true) == ["feed", "about", "media", "recommendations"])
        #expect(keys("BUSINESS", true, true, true) == ["feed", "about", "media", "products", "services", "jobs", "recommendations"])
        #expect(keys("BUSINESS", true, false, false) == ["feed", "about", "media", "products", "recommendations"])
        #expect(keys("SKILL", true, true, true) == ["feed", "about", "media", "services", "recommendations"])
        #expect(keys("SKILL", false, false, false) == ["feed", "about", "media", "recommendations"])
        #expect(ProfileTabs.of(kind: "BUSINESS", hasProducts: false, hasServices: false, hasJobs: false).map(\.label) == ["Feed", "About", "Media", "Recommendations"])
    }
}
