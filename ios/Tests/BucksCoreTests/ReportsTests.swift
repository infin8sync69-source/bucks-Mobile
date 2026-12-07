import Foundation
import Testing
@testable import BucksCore

/// Reports and moderation: what the report calls put on the wire (supabase/migrations/reports.sql, Android data/BackendReports.kt),
/// what the reporter stops seeing, and the staff queue.
@MainActor @Suite(.serialized) struct ReportsTests {
    func boot(_ handler: @escaping (String, String, [String: Any]) -> (Int, Any)) {
        FakeServer.handler = handler; FakeServer.log = []; FakeServer.calls = []; FakeServer.prefer = [:]
        Backend.shared.configure(BackendConfig(url: "https://x.supabase.co", anonKey: "anon"), identity: FakeIdentity())
        Backend.shared.useProtocolClasses([FakeServer.self])
    }
    func wait(timeout: Double = 4, _ cond: () -> Bool) async -> Bool {
        let end = Date().addingTimeInterval(timeout)
        while Date() < end { if cond() { return true }; try? await Task.sleep(nanoseconds: 50_000_000) }
        return cond()
    }
    private func call(_ path: String) -> [(method: String, path: String, query: String, body: [String: Any])] { FakeServer.calls.filter { $0.path == path } }
    private func signedIn() -> AppSession { let s = AppSession(); s.me = ProfileRow(id: "me", shortCode: "ME"); return s }

    @Test func reportingAPostSendsItAndHidesItAtOnce() async throws {
        boot { path, _, _ in
            switch path {
            case "/rest/v1/rpc/report": return (200, "r-1")
            case "/rest/v1/rpc/feed", "/rest/v1/rpc/moments_tray": return (200, [])
            default: return (404, ["message": "no stub for \(path)"])
            }
        }
        let s = signedIn(); var toasts: [String] = []; s.toastHandler = { toasts.append($0) }
        let t = ReportTarget(type: "POST", id: "p-1", what: "post", authorId: "ann", authorName: "Ann")
        s.reports.ask(t)
        #expect(s.reports.asking == t)
        let sent = await s.reports.send(t, reason: "SPAM", note: "  selling followers \n", alsoBlock: false)
        #expect(sent)
        let c = try #require(call("/rest/v1/rpc/report").first)
        #expect(c.method == "POST")
        #expect(c.body["p_type"] as? String == "POST"); #expect(c.body["p_target"] as? String == "p-1")
        #expect(c.body["p_reason"] as? String == "SPAM"); #expect(c.body["p_note"] as? String == "selling followers")
        #expect(s.reports.hidden.contains("p-1")); #expect(s.reports.asking == nil)
        #expect(toasts == ["Thanks. Bucks will look at it and tell you what we decide."])
        #expect(!call("/rest/v1/rpc/feed").isEmpty, "the feed is read again without the post")
    }

    @Test func aRefusedReportKeepsTheSheetOpenAndSaysWhy() async throws {
        boot { path, _, _ in
            if path == "/rest/v1/rpc/report" { return (400, ["message": "you cannot report your own post"]) }
            return (404, ["message": "no stub for \(path)"])
        }
        let s = signedIn(); var toasts: [String] = []; s.toastHandler = { toasts.append($0) }
        let t = ReportTarget(type: "POST", id: "p-2", what: "post")
        s.reports.ask(t)
        let sent = await s.reports.send(t, reason: "SPAM", note: "", alsoBlock: false)
        #expect(!sent); #expect(s.reports.asking == t); #expect(!s.reports.hidden.contains("p-2"))
        #expect(toasts == ["You cannot report your own post"])
    }

    @Test func messagesProfilesListingsAndJobsStayInListsAfterAReport() async throws {
        boot { path, _, _ -> (Int, Any) in if path == "/rest/v1/rpc/report" { return (200, "r") }; return (404, ["message": "no stub for \(path)"]) }
        let s = signedIn()
        for type in ["MESSAGE", "PROFILE", "LISTING", "JOB"] { await s.reports.send(ReportTarget(type: type, id: "x-\(type)", what: "it"), reason: "SCAM", note: "", alsoBlock: false) }
        #expect(s.reports.hidden.isEmpty)
        for type in ["COMMENT", "MOMENT", "REVIEW"] { await s.reports.send(ReportTarget(type: type, id: "x-\(type)", what: "it"), reason: "SCAM", note: "", alsoBlock: false) }
        #expect(s.reports.hidden == ["x-COMMENT", "x-MOMENT", "x-REVIEW"])
        #expect(ReportsStore.hidesForReporter == ["POST", "COMMENT", "MOMENT", "REVIEW"])
    }

    @Test func alsoBlockBlocksTheAuthorInsteadOfTheThanks() async throws {
        boot { path, _, _ in
            switch path {
            case "/rest/v1/rpc/report": return (200, "r")
            case "/rest/v1/blocks": return (201, [])
            case "/rest/v1/syncs", "/rest/v1/profiles", "/rest/v1/rpc/inbox", "/rest/v1/rpc/blocked_people": return (200, [])
            default: return (200, [])
            }
        }
        let s = signedIn(); var toasts: [String] = []; s.toastHandler = { toasts.append($0) }
        await s.reports.send(ReportTarget(type: "MESSAGE", id: "m-1", what: "message", authorId: "ann", authorName: "Ann"), reason: "HARASSMENT", note: "", alsoBlock: true)
        #expect(await wait { toasts.contains("Blocked. They can't message you, sync with you or see your posts.") })
        #expect(!toasts.contains("Thanks. Bucks will look at it and tell you what we decide."))
    }

    @Test func myReportsAndTheStaffQueueDecode() async throws {
        boot { path, _, _ in
            switch path {
            case "/rest/v1/rpc/my_reports":
                return (200, [["id": "r-1", "target_type": "POST", "target_id": "p-1", "reason": "SPAM", "status": "ACTIONED",
                               "outcome": "We removed this post. Thanks for telling us.", "summary": "buy my followers", "created_at": "2026-12-01T10:00:00+00:00", "resolved_at": "2026-12-02T10:00:00+00:00"]])
            case "/rest/v1/rpc/reports_to_review":
                return (200, [["target_type": "COMMENT", "target_id": "c-1", "author_id": "ann", "author_name": "Ann", "reports": 3, "reasons": ["CHILD_SAFETY", "SPAM"],
                               "notes": ["please look"], "snapshot": ["body": "a nasty comment", "post_id": "p-2"], "media": ["posts/ann/p.jpg"], "held": true, "priority": 3,
                               "first_at": "2026-12-01T10:00:00+00:00", "last_at": "2026-12-01T11:00:00+00:00"]])
            default: return (404, ["message": "no stub for \(path)"])
            }
        }
        let s = signedIn()
        s.reports.loadMine()
        #expect(await wait { s.reports.mineLoaded })
        let r = try #require(s.reports.mine.first)
        #expect(r.status == "ACTIONED"); #expect(r.summary == "buy my followers"); #expect(r.resolvedAt != nil)
        s.reports.loadQueue()
        #expect(await wait { s.reports.queueLoaded })
        let c = try #require(s.reports.queue.first)
        #expect(c.id == "COMMENT:c-1"); #expect(c.text == "a nasty comment"); #expect(c.reports == 3); #expect(c.held); #expect(c.priority == 3)
        #expect(c.media == ["posts/ann/p.jpg"]); #expect(c.reasons.map(reportReasonLabel) == ["Puts a child at risk", "Spam"])
    }

    @Test func resolvingSendsTheActionAndTakesTheCaseOffTheQueue() async throws {
        boot { path, _, _ in
            switch path {
            case "/rest/v1/rpc/reports_to_review":
                return (200, [["target_type": "LISTING", "target_id": "L1", "author_name": "Ann", "reports": 1, "reasons": ["SCAM"], "snapshot": ["title": "Ann Stores"]],
                              ["target_type": "POST", "target_id": "p-1", "author_name": "Ann", "reports": 2, "reasons": ["SPAM"], "snapshot": [:]]])
            case "/rest/v1/rpc/resolve_report": return (200, 1)
            default: return (404, ["message": "no stub for \(path)"])
            }
        }
        let s = signedIn(); var toasts: [String] = []; s.toastHandler = { toasts.append($0) }
        s.reports.loadQueue()
        #expect(await wait { s.reports.queue.count == 2 })
        await s.reports.resolve(s.reports.queue[0], action: "REMOVE", note: " fake shop ")
        let c = try #require(call("/rest/v1/rpc/resolve_report").first)
        #expect(c.body["p_type"] as? String == "LISTING"); #expect(c.body["p_target"] as? String == "L1")
        #expect(c.body["p_action"] as? String == "REMOVE"); #expect(c.body["p_note"] as? String == "fake shop")
        #expect(s.reports.queue.map(\.targetId) == ["p-1"]); #expect(toasts == ["Listing suspended."])
        #expect(s.reports.queue[0].text == "")
    }

    @Test func signingOutForgetsReports() async throws {
        boot { path, _, _ -> (Int, Any) in if path == "/rest/v1/rpc/report" { return (200, "r") }; return (404, ["message": "no stub"]) }
        let s = signedIn()
        await s.reports.send(ReportTarget(type: "REVIEW", id: "rv", what: "review"), reason: "SPAM", note: "", alsoBlock: false)
        s.reports.ask(ReportTarget(type: "JOB", id: "j", what: "job"))
        s.reports.signedOut()
        #expect(s.reports.hidden.isEmpty); #expect(s.reports.asking == nil); #expect(!s.reports.mineLoaded); #expect(!s.reports.queueLoaded)
    }

    @Test func aBannedProfileDecodesAndReportRoutesAreSafe() throws {
        let banned = try Backend.decoder.decode(ProfileRow.self, from: Data(#"{"id":"u1","short_code":"AB","status":"BANNED"}"#.utf8))
        #expect(banned.banned)
        let plain = try Backend.decoder.decode(ProfileRow.self, from: Data(#"{"id":"u2","short_code":"CD"}"#.utf8))
        #expect(plain.status == "ACTIVE"); #expect(!plain.banned)
        #expect(Push.safeRoute("my/reports") == "my/reports")
        #expect(reportReasons.count == 12); #expect(reportReasonLabel("OTHER") == "Something else"); #expect(reportTypeLabel("MOMENT") == "Moment")
    }
}
