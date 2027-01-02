import Foundation
import Testing
@testable import BucksCore

/// Who Explore › All shows under "People you may know" (QA BUG-086). Same cases as Android's ExplorePeopleTest.
struct ExplorePeopleTests {
    private func people(_ ids: [String]) -> [PersonSuggestion] {
        let json = "[" + ids.map { "{\"id\":\"\($0)\",\"name\":\"P \($0)\",\"mutual\":1}" }.joined(separator: ",") + "]"
        return try! JSONDecoder().decode([PersonSuggestion].self, from: Data(json.utf8))
    }
    private func ids(_ p: [PersonSuggestion]) -> [String] { p.map(\.id) }

    @Test func adultsWithFewSyncsSeeUpToSix() {
        let got = ExplorePeople.pick(people((1...9).map(String.init)), viewerBand: "ADULT", syncedIds: [], dismissed: [])
        #expect(ids(got) == ["1", "2", "3", "4", "5", "6"])
    }

    @Test func minorsAndUnknownAgesSeeNone() {
        let all = people(["a", "b"])
        for band in ["CHILD", "TEEN", "UNKNOWN", nil] as [String?] {
            #expect(ExplorePeople.pick(all, viewerBand: band, syncedIds: [], dismissed: []).isEmpty)
        }
    }

    @Test func fiveSyncsHideTheRow() {
        let all = people(["a", "b"])
        #expect(ExplorePeople.pick(all, viewerBand: "ADULT", syncedIds: ["s1", "s2", "s3", "s4", "s5"], dismissed: []).isEmpty)
        #expect(ids(ExplorePeople.pick(all, viewerBand: "ADULT", syncedIds: ["s1", "s2", "s3", "s4"], dismissed: [])) == ["a", "b"])
    }

    @Test func syncedAndNotNowAreLeftOutInOrder() {
        let got = ExplorePeople.pick(people(["a", "b", "c", "d"]), viewerBand: "ADULT", syncedIds: ["b"], dismissed: ["c"])
        #expect(ids(got) == ["a", "d"])
    }

    @Test func duplicatesShowOnce() {
        #expect(ids(ExplorePeople.pick(people(["a", "a", "b"]), viewerBand: "ADULT", syncedIds: [], dismissed: [])) == ["a", "b"])
    }

    @Test func notNowIsKeptPerPersonOnThisPhone() {
        let d = UserDefaults(suiteName: "explore-people-tests")!
        d.removePersistentDomain(forName: "explore-people-tests")
        ExplorePeople.dismiss("x", me: "me1", defaults: d); ExplorePeople.dismiss("y", me: "me1", defaults: d)
        #expect(ExplorePeople.dismissed(me: "me1", defaults: d) == ["x", "y"])
        #expect(ExplorePeople.dismissed(me: "me2", defaults: d).isEmpty)
        for i in 0..<(ExplorePeople.maxDismissed + 5) { ExplorePeople.dismiss("z\(i)", me: "me1", defaults: d) }
        #expect(ExplorePeople.dismissed(me: "me1", defaults: d).count == ExplorePeople.maxDismissed)
    }
}
