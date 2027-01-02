import Foundation
import Testing
@testable import BucksCore

/// Social wave 2, Translate: switches, target and when to offer it. Android runs the same cases in TranslateTest.kt.
struct TranslateTests {
    private let hiEn: Set<String> = ["translate_on", "translate_hi", "translate_en"]

    @Test func switchNames() {
        #expect(Translate.master == "translate_on")
        #expect(Translate.switchFor("hi") == "translate_hi")
        #expect(Translate.switches == ["translate_on", "translate_en", "translate_hi"])
        // Hindi first on iOS; every switch is also a Features key, so it is read with the others.
        #expect(Translate.switches.allSatisfy { Features.Key(rawValue: $0) != nil })
        #expect(!Translate.languages.contains("ml"))
    }

    @Test func normalize() {
        #expect(Translate.normalize("hi-IN") == "hi")
        #expect(Translate.normalize("en_GB") == "en")
        #expect(Translate.normalize("TA") == "ta")
        #expect(Translate.normalize("hi-Latn") == nil)
        #expect(Translate.normalize("und") == nil)
        #expect(Translate.normalize("") == nil)
        #expect(Translate.normalize(nil) == nil)
    }

    @Test func languageNeedsMasterAndItsOwnSwitch() {
        #expect(Translate.usable("hi", on: hiEn))
        #expect(!Translate.usable("hi", on: ["translate_hi", "translate_en"]))
        #expect(!Translate.usable("ta", on: hiEn.union(["translate_ta"])), "not on iOS yet")
        #expect(!Translate.usable("hi", on: []))
    }

    @Test func targetIsAppLanguageElsePhone() {
        #expect(Translate.target(app: "en", device: "hi-IN", on: hiEn) == "en")
        #expect(Translate.target(app: nil, device: "hi-IN", on: hiEn) == "hi")
        #expect(Translate.target(app: "", device: "hi-IN", on: hiEn) == "hi")
        #expect(Translate.target(app: "ta", device: "hi-IN", on: hiEn) == nil, "the chosen language is off: nothing")
        #expect(Translate.target(app: nil, device: "ml-IN", on: hiEn.union(["translate_ml"])) == nil)
        #expect(Translate.target(app: "en", device: "en", on: ["translate_en", "translate_hi"]) == nil)
    }

    @Test func whenToOffer() {
        #expect(Translate.canOffer(text: "नमस्ते", source: "hi", target: "en", on: hiEn))
        #expect(!Translate.canOffer(text: "hello", source: "en", target: "en", on: hiEn), "same language")
        #expect(!Translate.canOffer(text: "नमस्ते", source: "hi", target: "en", on: ["translate_hi", "translate_en"]), "master off")
        #expect(!Translate.canOffer(text: "ok", source: nil, target: "en", on: hiEn))
        #expect(!Translate.canOffer(text: "नमस्ते", source: "hi", target: nil, on: hiEn))
        #expect(!Translate.canOffer(text: "  ", source: "hi", target: "en", on: hiEn))
        #expect(!Translate.canOffer(text: "नमस्ते", source: "hi", target: "en", on: hiEn, card: true))
        #expect(!Translate.canOffer(text: "नमस्ते", source: "hi", target: "en", on: hiEn, deleted: true))
        #expect(!Translate.canOffer(text: "नमस्ते", source: "hi", target: "en", on: hiEn, call: true))
    }

    @Test func detectsHindiOnThePhone() {
        #expect(Translate.detect("नमस्ते, आप कैसे हैं? आज शाम को मिलते हैं।") == "hi")
        #expect(Translate.detect("See you at the shop this evening, it opens at six.") == "en")
        #expect(Translate.name("hi") == "Hindi")
    }
}
