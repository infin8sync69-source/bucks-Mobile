import Foundation
import Testing
@testable import BucksCore

/// Social wave 1: the text a card message carries for older builds, and the Bucks links the app opens. Same cases as Android's SocialCardsTest.
struct SocialCardsTests {
    private let id = "0B3C5D7E-1111-4222-8333-944455556666"

    @Test func aCardIsKindAndLowerCaseIdOnly() {
        let ref = CardRef(.object(["kind": .string("post"), "id": .string(id)]))
        #expect(ref?.kind == "post"); #expect(ref?.id == id.lowercased())
        #expect(Set(ref?.json.keys.map { $0 } ?? []) == ["kind", "id"])
        #expect(CardRef(.object(["kind": .string("person"), "id": .string(id)])) == nil)
        #expect(CardRef(.object(["kind": .string("post")])) == nil)
        #expect(CardRef(nil) == nil)
    }

    @Test func theFallbackTextEndsWithTheLinkAndTheNoteComesBack() {
        let ref = CardRef("listing", id)
        let body = CardText.body(note: "  try this place ", title: "Asha's Kitchen", ref: ref)
        #expect(body == "try this place\nAsha's Kitchen · https://bucks.app/listing/\(id.lowercased())")
        // The server's card_guard needs a link in the body.
        #expect(body.range(of: #"(https?://|bucks\.app/)\S+"#, options: [.regularExpression, .caseInsensitive]) != nil)
        #expect(CardText.note(body, ref: ref) == "try this place")
        #expect(CardText.note(CardText.body(note: "", title: "Asha's Kitchen", ref: ref), ref: ref) == "")
        #expect(CardText.note("just words", ref: ref) == "just words")
    }

    @Test func bucksLinksOpenTheirScreen() {
        let l = id.lowercased()
        #expect(CardText.route(for: URL(string: "https://bucks.app/post/\(l)")) == "post/\(l)")
        #expect(CardText.route(for: URL(string: "https://www.bucks.app/listing/\(l)?utm=x")) == "listing/\(l)")
        #expect(CardText.route(for: URL(string: "https://bucks.app/job/\(l)/")) == "job/\(l)")
        #expect(CardText.route(for: URL(string: "https://bucks.app/join/ABC123")) == nil)
        #expect(CardText.route(for: URL(string: "https://evil.example/post/\(l)")) == nil)
        #expect(CardText.route(for: URL(string: "https://bucks.app.evil.example/post/\(l)")) == nil)
        #expect(CardText.route(for: nil) == nil)
        // Every route a link opens is one a push may open too.
        #expect(Push.safeRoute("post/\(l)") != nil && Push.safeRoute("listing/\(l)") != nil && Push.safeRoute("job/\(l)") != nil)
    }
}
