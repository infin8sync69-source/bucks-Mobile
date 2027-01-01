import Foundation
import Observation
#if canImport(UserNotifications)
import UserNotifications
#endif

// Social wave 1, Brief 3: Plans (docs/SOCIAL_WAVE.md; backend contract "Plans (Brief 3)" in docs/SOCIAL_WAVE_CONTRACT.md).
// A plan is a title and one to three options (a place and a time still to come) in a direct or group chat. create_plan writes the chat
// message itself; members pick an option or "Can't"; the creator can cancel. Behind the switch chat_plans_on (Features .chatPlans).
// Same rules and words as Android's data/Plans.kt.

/// One option: a place to meet (typed, or a Bucks page with that page's own stored position) and a time. Never a person's position.
public struct PlanOption: Codable, Hashable, Sendable {
    public var place: String
    public var at: String
    public var listingId: String?
    public var lat: Double?
    public var lng: Double?
    public init(place: String, at: String, listingId: String? = nil, lat: Double? = nil, lng: Double? = nil) {
        self.place = place; self.at = at; self.listingId = listingId; self.lat = lat; self.lng = lng
    }
    public var date: Date? { PlanRules.parseDate(at) }
    public var json: [String: Any] {
        var o: [String: Any] = ["place": place.trimmingCharacters(in: .whitespacesAndNewlines), "at": at]
        if let listingId { o["listing_id"] = listingId }
        if let lat, let lng { o["lat"] = lat; o["lng"] = lng }
        return o
    }
}

public struct PlanReply: Codable, Hashable, Sendable {
    public var profileId: String
    public var name: String?
    public var choice: Int
    public init(profileId: String, name: String? = nil, choice: Int) { self.profileId = profileId; self.name = name; self.choice = choice }
}

/// plan_view: the plan, everyone's replies, and mine (nil: not answered; -1: "Can't").
public struct PlanView: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var conversationId: String
    public var createdBy: String
    public var title: String
    public var options: [PlanOption]
    public var cancelledAt: String?
    public var createdAt: String?
    public var myChoice: Int?
    public var replies: [PlanReply]
    public init(id: String, conversationId: String, createdBy: String, title: String, options: [PlanOption], cancelledAt: String? = nil, createdAt: String? = nil, myChoice: Int? = nil, replies: [PlanReply] = []) {
        self.id = id; self.conversationId = conversationId; self.createdBy = createdBy; self.title = title; self.options = options
        self.cancelledAt = cancelledAt; self.createdAt = createdAt; self.myChoice = myChoice; self.replies = replies
    }
    public var cancelled: Bool { cancelledAt != nil }
    /// How many picked each option. Counts only, never who: the card doesn't name anyone.
    public var counts: [Int] { options.indices.map { i in replies.filter { $0.choice == i }.count } }
}

/// What is wrong with a plan before it is sent, in the order the sheet shows them.
public enum PlanProblem: Sendable {
    case title, optionCount, place, time
    public var message: String {
        switch self {
        case .title: "Give the plan a title (up to 80 characters)."
        case .optionCount: "A plan has one to three options."
        case .place: "Each option needs a place."
        case .time: "Each option needs a time that is still to come."
        }
    }
}

/// A draft option in the sheet: `at` nil until a date and time are picked.
public struct PlanDraftOption: Hashable, Sendable, Identifiable {
    public var id = UUID()
    public var place = ""
    public var at: Date?
    public var listingId: String?
    public var listingTitle: String?
    public var lat: Double?
    public var lng: Double?
    public init(place: String = "", at: Date? = nil, listingId: String? = nil, listingTitle: String? = nil, lat: Double? = nil, lng: Double? = nil) {
        self.place = place; self.at = at; self.listingId = listingId; self.listingTitle = listingTitle; self.lat = lat; self.lng = lng
    }
    public var option: PlanOption {
        PlanOption(place: place.trimmingCharacters(in: .whitespacesAndNewlines), at: PlanRules.iso(at ?? Date(timeIntervalSince1970: 0)), listingId: listingId, lat: lat, lng: lng)
    }
}

/// The pure rules of a plan, shared word for word with Android (PlanRules in data/Plans.kt) and covered by PlansTests.
public enum PlanRules {
    public static let titleMax = 80
    public static let placeMax = 120
    public static let maxOptions = 3
    /// The reminder comes this long before the option's time.
    public static let reminderLead: TimeInterval = 3600
    private static let year: TimeInterval = 365 * 86_400

    /// Plans are for chats with people: direct and group chats, never a page's inbox.
    public static func canPlan(_ kind: String?) -> Bool { kind == "DIRECT" || kind == "GROUP" }

    /// The first problem with a draft, or nil when it can be sent (the server checks the same again).
    public static func problem(title: String, options: [PlanDraftOption], now: Date) -> PlanProblem? {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty || t.count > titleMax { return .title }
        if options.isEmpty || options.count > maxOptions { return .optionCount }
        if options.contains(where: { let p = $0.place.trimmingCharacters(in: .whitespacesAndNewlines); return p.isEmpty || p.count > placeMax }) { return .place }
        if options.contains(where: { guard let at = $0.at else { return true }; return at <= now || at > now.addingTimeInterval(year) }) { return .time }
        return nil
    }

    private static func formatter(_ pattern: String, _ zone: TimeZone) -> DateFormatter {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = zone; f.dateFormat = pattern; return f
    }
    /// An option's time as the card and the fallback text show it: "Sat 2 Jan, 7:30 PM".
    public static func whenText(_ at: Date, zone: TimeZone = .current) -> String { formatter("EEE d MMM, h:mm a", zone).string(from: at) }
    public static func clockText(_ at: Date, zone: TimeZone = .current) -> String { formatter("h:mm a", zone).string(from: at) }

    /// "GMT+5:30", "GMT-4", "GMT": the zone the fallback's times are in.
    public static func offsetText(_ at: Date, zone: TimeZone) -> String {
        let secs = zone.secondsFromGMT(for: at)
        if secs == 0 { return "GMT" }
        let sign = secs > 0 ? "+" : "-", a = abs(secs), h = a / 3600, m = (a % 3600) / 60
        return "GMT\(sign)\(h)" + (m != 0 ? String(format: ":%02d", m) : "")
    }

    /// The text after the server's first line (which carries the title, places and link) for older builds and push previews: each
    /// option with its time in the person's own time zone, then which zone that is. The server keeps at most 300 characters.
    public static func fallback(_ options: [PlanOption], zone: TimeZone = .current) -> String {
        let times = options.compactMap(\.date)
        guard let first = times.first else { return "" }
        var lines: [String] = []
        for (i, o) in options.enumerated() {
            guard let d = o.date else { continue }
            lines.append("\(i + 1). \(String(o.place.trimmingCharacters(in: .whitespacesAndNewlines).prefix(60))) · \(whenText(d, zone: zone))")
        }
        lines.append("Times are \(offsetText(first, zone: zone)).")
        return String(lines.joined(separator: "\n").prefix(300))
    }

    /// When the reminder for `at` should ring: an hour before, or nil when that moment has passed.
    public static func reminderAt(_ at: Date, now: Date) -> Date? {
        let r = at.addingTimeInterval(-reminderLead); return r > now ? r : nil
    }

    /// The reminder this person should have for a plan: the option they picked and when, or nil (none, "Can't", cancelled, passed).
    public static func reminder(for plan: PlanView, now: Date) -> (choice: Int, at: Date)? {
        guard !plan.cancelled, let c = plan.myChoice, c >= 0, c < plan.options.count, let at = plan.options[c].date, let r = reminderAt(at, now: now) else { return nil }
        return (c, r)
    }

    public static func iso(_ d: Date) -> String {
        let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime]; return f.string(from: d)
    }
    public static func parseDate(_ s: String?) -> Date? {
        guard var t = s?.trimmingCharacters(in: .whitespaces), !t.isEmpty else { return nil }
        t = t.replacingOccurrences(of: " ", with: "T")
        if t.range(of: #"[+-]\d\d$"#, options: .regularExpression) != nil { t += ":00" }
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = f.date(from: t) { return d }
        f.formatOptions = [.withInternetDateTime]
        return f.date(from: t)
    }
}

/// bucks.app/plan/<id> links, and the chat route resolve_cards gives a plan card (chat/<conversation>?plan=<id>).
public enum PlanLink {
    public static func url(_ planId: String) -> String { "https://bucks.app/plan/\(planId.lowercased())" }
    private static func isId(_ s: Substring) -> Bool { s.count == 36 && s.allSatisfy { $0.isHexDigit || $0 == "-" } }
    /// The plan id in a Bucks plan link ("https://bucks.app/plan/<id>", www., or the bare "bucks.app/plan/<id>" the server writes), or nil.
    public static func id(_ raw: String?) -> String? {
        guard var s = raw?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !s.isEmpty else { return nil }
        for p in ["https://", "http://"] where s.hasPrefix(p) { s.removeFirst(p.count) }
        if s.hasPrefix("www.") { s.removeFirst(4) }
        guard s.hasPrefix("bucks.app/plan/") else { return nil }
        let rest = s.dropFirst("bucks.app/plan/".count)
        let id = rest.prefix { $0 != "/" && $0 != "?" && $0 != "#" }
        return isId(id) ? String(id) : nil
    }
    public static func id(_ url: URL?) -> String? {
        guard let url, url.scheme?.lowercased() == "https" else { return nil }
        return id(url.absoluteString)
    }
    /// The in-app route a plan link opens: "plan/<id>" (that screen finds the plan's chat).
    public static func route(_ url: URL?) -> String? { id(url).map { "plan/\($0)" } }
    /// (conversation, plan) from "chat/<conversation>?plan=<id>", or nil.
    public static func fromCardRoute(_ route: String?) -> (conversation: String, plan: String)? {
        guard let r = route?.trimmingCharacters(in: .whitespaces), r.hasPrefix("chat/"), let q = r.firstIndex(of: "?") else { return nil }
        let conv = String(r[r.index(r.startIndex, offsetBy: 5)..<q])
        let pairs = r[r.index(after: q)...].split(separator: "&")
        guard !conv.isEmpty, let p = pairs.first(where: { $0.hasPrefix("plan=") })?.dropFirst(5), isId(p) else { return nil }
        return (conv, p.lowercased())
    }
}

/// Which plan a chat should bring into view when it opens: set by a plan link or a reminder, taken by that chat once.
@MainActor @Observable
public final class PlanFocus {
    public static let shared = PlanFocus()
    public private(set) var pending: (conversation: String, plan: String)?
    /// Changes whenever `pending` does (a tuple can't drive onChange).
    public private(set) var stamp = 0
    public init() {}
    public func open(conversation: String, plan: String) { pending = (conversation, plan.lowercased()); stamp += 1 }
    public func take(_ conversation: String) -> String? {
        guard let p = pending, p.conversation == conversation else { return nil }
        pending = nil; stamp += 1; return p.plan
    }
    /// The message to bring into view in `conversation`: taken once, when that plan's message is loaded.
    public func target(_ conversation: String, messages: [MessageRow]) -> String? {
        guard let p = pending, p.conversation == conversation,
              let m = messages.first(where: { $0.deletedAt == nil && CardRef($0.card).map { $0.kind == "plan" && $0.id == p.plan } == true }) else { return nil }
        _ = take(conversation); return m.id
    }
}

/// A destination for the ride screen to start from, taken once (DestinationScreen reads it as its search text).
@MainActor public enum PlanRide {
    private static var query: String?
    public static func offer(_ q: String) { query = q }
    public static func take() -> String? { defer { query = nil }; return query }
}

/// Plans (Brief 3): a reminder on this phone about an hour before the option I picked. No server cron: a local notification
/// (UNUserNotificationCenter), moved when I pick another option and taken away for "Can't", a cancelled plan or one I can no longer
/// see. A refused permission just means no reminder.
public enum PlanReminders {
    /// False in unit tests, where there is no app bundle for the notification centre to attach to.
    nonisolated(unsafe) public static var enabled = true
    public static func identifier(_ planId: String) -> String { "bucks.plan.\(planId.lowercased())" }

    /// Sets, moves or clears this plan's reminder to match `plan`.
    public static func sync(_ plan: PlanView, now: Date = Date(), zone: TimeZone = .current) {
        guard let r = PlanRules.reminder(for: plan, now: now), let at = plan.options[r.choice].date else { cancel(plan.id); return }
        let o = plan.options[r.choice]
        schedule(plan.id, title: "Plan in an hour", body: "\(plan.title) · \(o.place) at \(PlanRules.clockText(at, zone: zone))", at: r.at)
    }

    private static func schedule(_ planId: String, title: String, body: String, at: Date) {
        #if canImport(UserNotifications)
        guard enabled else { return }
        let c = UNUserNotificationCenter.current()
        Task {
            let s = await c.notificationSettings()
            var allowed = s.authorizationStatus == .authorized || s.authorizationStatus == .provisional
            #if os(iOS)
            if s.authorizationStatus == .ephemeral { allowed = true }
            #endif
            if s.authorizationStatus == .notDetermined { allowed = (try? await c.requestAuthorization(options: [.alert, .sound, .badge])) ?? false }
            guard allowed else { return }
            let content = UNMutableNotificationContent()
            content.title = title; content.body = body; content.sound = .default
            content.userInfo = ["route": "plan/\(planId.lowercased())"]
            let secs = max(1, at.timeIntervalSinceNow)
            let req = UNNotificationRequest(identifier: identifier(planId), content: content, trigger: UNTimeIntervalNotificationTrigger(timeInterval: secs, repeats: false))
            try? await c.add(req)
        }
        #endif
    }

    public static func cancel(_ planId: String) {
        #if canImport(UserNotifications)
        guard enabled else { return }
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [identifier(planId)])
        #endif
    }
}

public extension Backend {
    /// Makes a plan and posts its card into the chat; the server writes the message. Returns the plan id.
    func createPlan(_ conversationId: String, title: String, options: [PlanOption], fallback: String) async throws -> String {
        let v: JSONValue = try await rpc("create_plan", ["p_conv": conversationId, "p_title": title.trimmingCharacters(in: .whitespacesAndNewlines),
                                                          "p_options": options.map(\.json), "p_fallback": fallback])
        return v.string ?? ""
    }
    /// 0–2 picks an option, -1 is "Can't".
    func replyPlan(_ planId: String, choice: Int) async throws { try await rpcVoid("reply_plan", ["p_plan": planId, "p_choice": choice]) }
    /// The creator only.
    func cancelPlan(_ planId: String) async throws { try await rpcVoid("cancel_plan", ["p_plan": planId]) }
    /// The plan, or nil when I can't see it (not in its chat any more, its message removed, a block in a direct chat).
    func planView(_ planId: String) async throws -> PlanView? {
        let rows: [PlanView] = try await rpcList("plan_view", ["p_plan": planId]); return rows.first
    }
}

/// Reads the plan id a realtime change on chat_plans (`id`) or chat_plan_replies (`plan_id`) is about. A DELETE carries only ids and
/// skips row-level security, so it is just a nudge to load the plan again.
public func planIdOf(_ change: RealtimeChange, key: String) -> String? {
    for data in [change.record, change.oldRecord].compactMap({ $0 }) {
        if let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let id = o[key] as? String, !id.isEmpty { return id.lowercased() }
    }
    return nil
}
