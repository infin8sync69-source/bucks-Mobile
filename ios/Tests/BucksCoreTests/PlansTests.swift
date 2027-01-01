import Foundation
import Testing
@testable import BucksCore

/// Social wave 1, Brief 3: the rules of a plan. Same cases as Android's PlansTest.
@MainActor struct PlansTests {
    private let now = PlanRules.parseDate("2027-01-01T10:00:00Z")!
    private let later = PlanRules.parseDate("2027-01-02T14:00:00Z")!   // Sat 2 Jan, 7:30 PM in India
    private let ist = TimeZone(identifier: "Asia/Kolkata")!
    private let id = "0B3C5D7E-1111-4222-8333-944455556666"

    @Test func onlyChatsWithPeopleTakePlans() {
        #expect(PlanRules.canPlan("DIRECT")); #expect(PlanRules.canPlan("GROUP"))
        #expect(!PlanRules.canPlan("LISTING")); #expect(!PlanRules.canPlan(nil))
    }

    @Test func aDraftNeedsATitleOneToThreePlacesAndTimesStillToCome() {
        let ok = PlanDraftOption(place: "Asha's Kitchen", at: later)
        func with(_ f: (inout PlanDraftOption) -> Void) -> PlanDraftOption { var o = ok; f(&o); return o }
        #expect(PlanRules.problem(title: "Dinner", options: [ok], now: now) == nil)
        #expect(PlanRules.problem(title: "   ", options: [ok], now: now) == .title)
        #expect(PlanRules.problem(title: String(repeating: "x", count: 81), options: [ok], now: now) == .title)
        #expect(PlanRules.problem(title: String(repeating: "x", count: 80), options: [ok], now: now) == nil)
        #expect(PlanRules.problem(title: "Dinner", options: [], now: now) == .optionCount)
        #expect(PlanRules.problem(title: "Dinner", options: Array(repeating: ok, count: 4), now: now) == .optionCount)
        #expect(PlanRules.problem(title: "Dinner", options: Array(repeating: ok, count: 3), now: now) == nil)
        #expect(PlanRules.problem(title: "Dinner", options: [ok, with { $0.place = "  " }], now: now) == .place)
        #expect(PlanRules.problem(title: "Dinner", options: [with { $0.place = String(repeating: "p", count: 121) }], now: now) == .place)
        #expect(PlanRules.problem(title: "Dinner", options: [with { $0.at = nil }], now: now) == .time)
        #expect(PlanRules.problem(title: "Dinner", options: [with { $0.at = now }], now: now) == .time)
        #expect(PlanRules.problem(title: "Dinner", options: [with { $0.at = now.addingTimeInterval(-60) }], now: now) == .time)
        #expect(PlanRules.problem(title: "Dinner", options: [with { $0.at = now.addingTimeInterval(366 * 86_400) }], now: now) == .time)
    }

    @Test func anOptionSendsOnlyAPlaceATimeAndAPagesOwnPosition() {
        let typed = PlanDraftOption(place: " Beach ", at: later).option.json
        #expect(Set(typed.keys) == ["place", "at"])
        #expect(typed["place"] as? String == "Beach"); #expect(typed["at"] as? String == "2027-01-02T14:00:00Z")
        let page = PlanDraftOption(place: "Asha's Kitchen", at: later, listingId: id.lowercased(), listingTitle: "Asha's Kitchen", lat: 12.93, lng: 77.59).option.json
        #expect(Set(page.keys) == ["place", "at", "listing_id", "lat", "lng"])
        // Half a position is never sent.
        #expect(Set(PlanDraftOption(place: "x", at: later, lat: 12.9).option.json.keys) == ["place", "at"])
    }

    @Test func theFallbackGivesLocalTimesAndTheirZone() {
        let opts = [PlanOption(place: "Asha's Kitchen", at: PlanRules.iso(later)), PlanOption(place: "Beach", at: "2027-01-03T03:00:00+00:00")]
        #expect(PlanRules.fallback(opts, zone: ist) == "1. Asha's Kitchen · Sat 2 Jan, 7:30 PM\n2. Beach · Sun 3 Jan, 8:30 AM\nTimes are GMT+5:30.")
        #expect(PlanRules.fallback([PlanOption(place: "Beach", at: PlanRules.iso(later))], zone: TimeZone(identifier: "UTC")!) == "1. Beach · Sat 2 Jan, 2:00 PM\nTimes are GMT.")
        #expect(PlanRules.offsetText(later, zone: TimeZone(identifier: "America/New_York")!) == "GMT-5")
        #expect(PlanRules.fallback(Array(repeating: PlanOption(place: String(repeating: "p", count: 120), at: PlanRules.iso(later)), count: 3), zone: ist).count <= 300)
        #expect(PlanRules.fallback([], zone: ist) == "")
    }

    @Test func theServersTimesParse() {
        #expect(PlanRules.parseDate("2027-01-02T14:00:00+00:00") == later)
        #expect(PlanRules.parseDate("2027-01-02T19:30:00+05:30") == later)
        #expect(abs((PlanRules.parseDate("2027-01-02T14:00:00.123+00:00")?.timeIntervalSince(later) ?? 0) - 0.123) < 0.001)
        #expect(PlanRules.parseDate("2027-01-02 14:00:00+00") == later)
        #expect(PlanRules.parseDate("soon") == nil); #expect(PlanRules.parseDate(nil) == nil)
    }

    private func plan(_ choice: Int?, cancelled: Bool = false) -> PlanView {
        PlanView(id: id, conversationId: "c1", createdBy: "me", title: "Dinner",
                 options: [PlanOption(place: "A", at: PlanRules.iso(later)), PlanOption(place: "B", at: PlanRules.iso(later.addingTimeInterval(86_400)))],
                 cancelledAt: cancelled ? PlanRules.iso(now) : nil, myChoice: choice,
                 replies: [PlanReply(profileId: "u1", name: "Asha", choice: 0), PlanReply(profileId: "u2", choice: 0), PlanReply(profileId: "u3", choice: -1)])
    }

    @Test func theReminderRingsAnHourBeforeMyPick() {
        #expect(PlanRules.reminderAt(later, now: now) == later.addingTimeInterval(-3600))
        #expect(PlanRules.reminderAt(now.addingTimeInterval(1800), now: now) == nil)   // less than an hour to go: no reminder
        #expect(PlanRules.reminder(for: plan(0), now: now)?.choice == 0)
        #expect(PlanRules.reminder(for: plan(0), now: now)?.at == later.addingTimeInterval(-3600))
        #expect(PlanRules.reminder(for: plan(1), now: now)?.at == later.addingTimeInterval(86_400 - 3600))
        #expect(PlanRules.reminder(for: plan(-1), now: now) == nil)              // "Can't"
        #expect(PlanRules.reminder(for: plan(nil), now: now) == nil)             // not answered
        #expect(PlanRules.reminder(for: plan(0, cancelled: true), now: now) == nil)
        #expect(PlanRules.reminder(for: plan(2), now: now) == nil)               // no such option
    }

    @Test func theCardCountsPicksWithoutNames() {
        #expect(plan(0).counts == [2, 0])
    }

    @Test func planViewDecodesFromTheServer() throws {
        let json = #"[{"id":"\#(id.lowercased())","conversation_id":"c1","created_by":"me","title":"Dinner","options":[{"place":"A","at":"2027-01-02T14:00:00+00:00","listing_id":"l1","lat":12.9,"lng":77.6}],"cancelled_at":null,"created_at":"2027-01-01T10:00:00+00:00","my_choice":0,"replies":[{"profile_id":"u1","name":null,"choice":0}]}]"#
        let rows = try Backend.decoder.decode([PlanView].self, from: Data(json.utf8))
        #expect(rows.first?.options.first?.listingId == "l1"); #expect(rows.first?.options.first?.date == later)
        #expect(rows.first?.myChoice == 0); #expect(rows.first?.replies.first?.profileId == "u1")
    }

    @Test func planLinksOpenThePlan() {
        let l = id.lowercased()
        #expect(CardText.route(for: URL(string: "https://bucks.app/plan/\(id)")) == "plan/\(l)")
        #expect(CardText.route(for: URL(string: "https://www.bucks.app/plan/\(l)?x=1")) == "plan/\(l)")
        #expect(PlanLink.id("bucks.app/plan/\(l)") == l)
        #expect(PlanLink.url(id) == "https://bucks.app/plan/\(l)")
        #expect(PlanLink.id("https://bucks.app/plan/nope") == nil); #expect(PlanLink.id("https://evil.example/plan/\(l)") == nil)
        #expect(PlanLink.fromCardRoute("chat/c1?plan=\(l)")?.conversation == "c1"); #expect(PlanLink.fromCardRoute("chat/c1?plan=\(l)")?.plan == l)
        #expect(PlanLink.fromCardRoute("chat/c1") == nil)
        #expect(Push.safeRoute("plan/\(l)") == "plan/\(l)")
    }

    @Test func aPlanCardShowsNoNote() {
        let ref = CardRef("plan", id)
        #expect(CardText.note("📅 Plan: Dinner · A · bucks.app/plan/\(id.lowercased())\n1. A · Sat 2 Jan, 7:30 PM", ref: ref) == "")
    }

    @Test func aPlanLinkOrReminderFocusesItsChatOnce() throws {
        let json = #"{"id":"m1","conversation_id":"c1","sender_id":"me","body":"x","created_at":"2027-01-01T10:00:00Z","card":{"kind":"plan","id":"\#(id.lowercased())"}}"#
        let m = try Backend.decoder.decode(MessageRow.self, from: Data(json.utf8))
        let f = PlanFocus()
        f.open(conversation: "c1", plan: id)
        #expect(f.target("c2", messages: [m]) == nil)   // another chat leaves it waiting
        #expect(f.target("c1", messages: [m]) == "m1")
        #expect(f.target("c1", messages: [m]) == nil)   // taken once
    }

    @Test func aRealtimeChangeNamesItsPlan() {
        let ins = RealtimeChange(event: "INSERT", record: Data(#"{"plan_id":"ABC","profile_id":"u1","choice":0}"#.utf8))
        #expect(planIdOf(ins, key: "plan_id") == "abc")
        let del = RealtimeChange(event: "DELETE", record: Data("{}".utf8), oldRecord: Data(#"{"plan_id":"abc","profile_id":"u1"}"#.utf8))
        #expect(planIdOf(del, key: "plan_id") == "abc")
        #expect(planIdOf(RealtimeChange(event: "DELETE", record: nil), key: "plan_id") == nil)
    }
}
