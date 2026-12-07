import Foundation
import Testing
@testable import BucksCore

/// Consent to the privacy policy and terms (supabase/migrations/consent.sql, Android ui/Legal.kt): when the consent screen shows, what
/// accepting sends, and that a failed check never locks anyone out.
@MainActor @Suite(.serialized) struct LegalTests {
    func boot(_ handler: @escaping (String, String, [String: Any]) -> (Int, Any)) {
        FakeServer.handler = handler; FakeServer.log = []; FakeServer.calls = []; FakeServer.prefer = [:]
        Backend.shared.configure(BackendConfig(url: "https://x.supabase.co", anonKey: "anon"), identity: FakeIdentity())
        Backend.shared.useProtocolClasses([FakeServer.self])
    }
    private func call(_ path: String) -> [(method: String, path: String, query: String, body: [String: Any])] { FakeServer.calls.filter { $0.path == path } }
    private func signedIn() -> AppSession { let s = AppSession(); s.me = ProfileRow(id: "me", shortCode: "ME"); return s }

    @Test func someoneWhoHasNotAcceptedSeesTheConsentScreenUntilTheyAgree() async throws {
        var accepted = 0
        boot { path, _, body -> (Int, Any) in
            switch path {
            case "/rest/v1/rpc/legal_status": return (200, [["required": 2, "accepted": accepted]])
            case "/rest/v1/rpc/accept_legal": accepted = (body["p_version"] as? Int) ?? 0; return (204, "")
            default: return (404, ["message": "no stub for \(path)"])
            }
        }
        let s = signedIn()
        await s.legal.check()
        #expect(s.legal.required == 2)
        await s.legal.accept()
        let c = try #require(call("/rest/v1/rpc/accept_legal").first)
        #expect(c.body["p_version"] as? Int == 2)
        #expect(s.legal.required == nil)
        await s.legal.check()
        #expect(s.legal.required == nil, "accepted the current version: nothing to ask")
    }

    @Test func aFailedCheckOrAnUpToDatePersonIsNeverBlocked() async throws {
        boot { path, _, _ -> (Int, Any) in path == "/rest/v1/rpc/legal_status" ? (503, ["message": "down"]) : (404, ["message": "no stub"]) }
        let s = signedIn()
        await s.legal.check()
        #expect(s.legal.required == nil)
        boot { path, _, _ -> (Int, Any) in path == "/rest/v1/rpc/legal_status" ? (200, [["required": 1, "accepted": 1]]) : (404, ["message": "no stub"]) }
        await s.legal.check()
        #expect(s.legal.required == nil)
        FakeServer.calls = []
        let out = AppSession()   // nobody signed in: never asks
        await out.legal.check()
        #expect(call("/rest/v1/rpc/legal_status").isEmpty)
    }

    @Test func aRefusedAcceptToastsAndAsksAgain() async throws {
        boot { path, _, _ -> (Int, Any) in
            switch path {
            case "/rest/v1/rpc/legal_status": return (200, [["required": 3, "accepted": 2]])
            case "/rest/v1/rpc/accept_legal": return (400, ["message": "the terms have changed; please read the latest version"])
            default: return (404, ["message": "no stub"])
            }
        }
        let s = signedIn(); var toasts: [String] = []; s.toastHandler = { toasts.append($0) }
        await s.legal.check(); #expect(s.legal.required == 3)
        await s.legal.accept()
        #expect(s.legal.required == 3); #expect(!s.legal.accepting)
        #expect(toasts == ["Couldn't save that. Check your connection and try again."])
        s.legal.signedOut(); #expect(s.legal.required == nil)
    }

    @Test func thePagesLiveOnTheBucksSite() {
        #expect(LegalStore.privacy == "https://gen-lang-client-0213345088.web.app/privacy")
        #expect(LegalStore.terms.hasSuffix("/terms")); #expect(LegalStore.grievance.hasSuffix("/privacy#grievance"))
        #expect(LegalStore.points.count == 5)
    }
}
