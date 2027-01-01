import Foundation
import Testing
@testable import BucksCore

/// Brief 5: the short Explore recommendation pill. Same cases as Android's FeedPolishTest.
struct FeedPolishTests {
    @Test func oneNamedPersonIsTheirFirstName() {
        #expect(FeedPolish.recommendPill(name: "Zeenath Basheer", count: 1) == "Zeenath")
        #expect(FeedPolish.recommendPill(name: "  Zeenath  ", count: 1) == "Zeenath")
    }
    @Test func moreThanOneAddsTheOthersAsACount() {
        #expect(FeedPolish.recommendPill(name: "Zeenath Basheer", count: 3) == "Zeenath +2")
        #expect(FeedPolish.recommendPill(name: "Zeenath", count: 2) == "Zeenath +1")
    }
    @Test func withoutANameOnlyTheCountShows() {
        #expect(FeedPolish.recommendPill(name: nil, count: 3) == "3")
        #expect(FeedPolish.recommendPill(name: "   ", count: 1) == "1")
    }
    @Test func nobodyMeansNoPill() {
        #expect(FeedPolish.recommendPill(name: "Zeenath", count: 0) == nil)
        #expect(FeedPolish.recommendPill(name: nil, count: -1) == nil)
    }
}
