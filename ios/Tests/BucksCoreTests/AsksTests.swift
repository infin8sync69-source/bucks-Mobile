import Foundation
import Testing
@testable import BucksCore

/// Social wave 1, Brief 2 (Ask my Syncs): the pure rules. Same cases as Android's AsksTest.
struct AsksTests {
    private let id = "0B3C5D7E-1111-4222-8333-944455556666"

    @Test func aSyncCountShowsOnlyFromTwoPeople() {
        #expect(Asks.syncsShown(0) == nil); #expect(Asks.syncsShown(1) == nil)
        #expect(Asks.syncsShown(2) == 2); #expect(Asks.syncsShown(7) == 7)
    }

    @Test func aPastedLinkBecomesAnAnswerCardButNeverAPlan() {
        #expect(Asks.cardFromLink("https://bucks.app/listing/\(id)") == CardRef("listing", id))
        #expect(Asks.cardFromLink("look: www.bucks.app/post/\(id)?x=1") == CardRef("post", id))
        #expect(Asks.cardFromLink("bucks.app/item/\(id)") == CardRef("item", id))
        #expect(Asks.cardFromLink("HTTPS://BUCKS.APP/job/\(id)") == CardRef("job", id))
        #expect(Asks.cardFromLink("https://bucks.app/plan/\(id)") == nil)
        #expect(Asks.cardFromLink("https://example.com/listing/\(id)") == nil)
        #expect(Asks.cardFromLink("https://bucks.app/listing/not-an-id") == nil)
        #expect(Asks.cardFromLink(nil) == nil)
    }

    @Test func anAnswerWithACardCarriesItsLinkAndGivesBackTheNote() throws {
        let ref = CardRef("listing", id)
        let body = Asks.answerBody(note: " they fixed mine ", card: ref, cardTitle: "Cool Air AC")
        #expect(body == "they fixed mine\nCool Air AC · https://bucks.app/listing/\(id.lowercased())")
        // card_guard needs a link in the body.
        #expect(body.range(of: #"(https?://|bucks\.app/)\S+"#, options: [.regularExpression, .caseInsensitive]) != nil)
        let json = #"{"comment_id":"c","author_id":"a","author_name":null,"author_photo":null,"body":\#(String(data: try JSONEncoder().encode(body), encoding: .utf8)!),"card":{"kind":"listing","id":"\#(id.lowercased())"},"created_at":"t","syncs_up":3,"up":1,"solved":true}"#
        let a = try Backend.decoder.decode(AskAnswer.self, from: Data(json.utf8))
        #expect(a.cardRef == ref); #expect(a.note == "they fixed mine"); #expect(a.syncsUp == 3); #expect(a.solved)
        #expect(Asks.answerBody(note: " just a note ", card: nil, cardTitle: "") == "just a note")
        #expect(Asks.canSend(note: "", card: ref)); #expect(Asks.canSend(note: "hi", card: nil)); #expect(!Asks.canSend(note: "  ", card: nil))
    }

    @Test func tellMeWhenOneJoinsWaitsForTheQuestionsWords() {
        #expect(Asks.notifyQuery("  Who fixes ACs near Kakkanad??  ") == "Who fixes ACs near Kakkanad")
        #expect(Asks.notifyQuery(String(repeating: "a", count: 100)).count == 60)
    }

    @Test func askAlertsAreOffUnlessTurnedOn() {
        #expect(!Asks.alertsOn(.object([:])))
        #expect(!Asks.alertsOn(.object(["messages": .bool(true)])))
        #expect(Asks.alertsOn(.object(["asks": .bool(true)])))
        #expect(!Asks.alertsOn(.object(["asks": .bool(false)])))
        #expect(!Asks.alertsOn(nil))
    }

    @Test func askStateIsAskedOnceAMinuteAtMost200AtATime() {
        let now = Date(timeIntervalSince1970: 1_000)
        #expect(Asks.due(["a", "b", "a", "c"], askedAt: ["b": now.addingTimeInterval(-10)], now: now, ttl: 60) == ["a", "c"])
        #expect(Asks.due(["b"], askedAt: ["b": now.addingTimeInterval(-61)], now: now, ttl: 60) == ["b"])
        #expect(Asks.due((1...300).map { "p\($0)" }, askedAt: [:], now: now, ttl: 60).count == 200)
    }

    @Test func anAskStateDecodesAndKnowsWhenSolved() throws {
        let s = try Backend.decoder.decode(AskState.self, from: Data(#"{"post_id":"p","solved_comment_id":null,"answers":3}"#.utf8))
        #expect(s.answers == 3); #expect(!s.solved)
        var t = s; t.solvedCommentId = "c"; #expect(t.solved)
        #expect(Asks.answersText(0) == "No answers yet"); #expect(Asks.answersText(1) == "1 answer"); #expect(Asks.answersText(4) == "4 answers")
    }
}
