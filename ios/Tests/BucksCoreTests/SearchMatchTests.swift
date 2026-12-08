import Testing
@testable import BucksCore

/// Search's groups are ordered by their best text match on the phone.
struct SearchMatchTests {
    @Test func scoresAndGroupOrder() {
        #expect(SearchMatch.score("paneer", ["Paneer"]) == 100)
        #expect(SearchMatch.score("paneer", ["Paneer roll"]) == 80)
        #expect(SearchMatch.score("paneer", ["Fresh paneer"]) == 60)
        #expect(SearchMatch.score("neer", ["Paneer roll"]) == 40)
        #expect(SearchMatch.score("roll paneer", ["Paneer roll"]) == 20)
        #expect(SearchMatch.score("dosa", ["Paneer roll", "Masala Dosa"]) == 60)
        #expect(SearchMatch.score("Café", ["cafe corner"]) == 80)
        #expect(SearchMatch.score("  ", ["anything"]) == 0)
        #expect(SearchMatch.order([(key: "products", best: 80), (key: "businesses", best: 100), (key: "people", best: 80), (key: "places", best: 0)])
                == ["businesses", "products", "people", "places"])
    }
}
