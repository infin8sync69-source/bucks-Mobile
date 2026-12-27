import Testing
@testable import BucksCore

/// Feed · About first and Recommendations last everywhere; the middle depends on the kind of profile.
struct ProfileTabsTests {
    private func keys(_ k: String, _ p: Bool, _ s: Bool, _ j: Bool) -> [String] { ProfileTabs.of(kind: k, hasProducts: p, hasServices: s, hasJobs: j).map(\.key) }

    @Test func tabOrderByKind() {
        #expect(keys("PERSON", true, true, true) == ["feed", "about", "media", "files", "recommendations"])
        #expect(keys("BUSINESS", true, true, true) == ["feed", "about", "media", "files", "products", "services", "jobs", "recommendations"])
        #expect(keys("BUSINESS", true, false, false) == ["feed", "about", "media", "files", "products", "recommendations"])
        #expect(keys("SKILL", true, true, true) == ["feed", "about", "media", "files", "services", "jobs", "recommendations"])
        #expect(keys("SKILL", false, false, false) == ["feed", "about", "media", "files", "services", "jobs", "recommendations"])
        #expect(keys("ASSET", false, false, false) == ["feed", "about", "media", "files", "recommendations"])
        #expect(ProfileTabs.of(kind: "BUSINESS", hasProducts: false, hasServices: false, hasJobs: false).map(\.label) == ["Feed", "About", "Media", "Files", "Recommendations"])
        #expect(ProfileTabs.of(kind: "PERSON", hasProducts: false, hasServices: false, hasJobs: false).map(\.label) == ["Feed", "About", "Media", "Files", "Recommendations"])
    }
}
