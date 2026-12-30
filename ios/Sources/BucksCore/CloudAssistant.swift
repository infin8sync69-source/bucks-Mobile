import Foundation

// Port of ai/CloudAssistant.kt: the assistant's cloud tiers through the `assistant` Supabase Edge Function
// (supabase/functions/assistant, supabase/migrations/ai_cloud.sql). No AI key is in the app. Gemini (lite route, free) takes lines
// the phone could not place, Indian-language lines first; Claude (reason route) takes questions, several steps and price or time
// limits and counts against the daily quota (5 free, 50 with an active provider licence, reset at midnight IST).
// The cloud only answers in text (with result cards the server fills from the database) or proposes one of `Tools`; the app checks
// that proposal (`CloudAssistant.accept`) and runs it through its own confirmation step.

/// The switch, consent and today's quota (ai_quota()).
public struct CloudQuota: Decodable, Equatable, Sendable {
    public var enabled: Bool = false
    public var adult: Bool = true
    public var consented: Bool = false
    public var consentVersion: Int = 1
    public var pro: Bool = false
    public var limit: Int = 5
    public var remaining: Int = 0
    /// Gemini is on: it takes single commands and stands in for Claude once today's questions are used up.
    public var gemini: Bool = false

    public init(enabled: Bool = false, adult: Bool = true, consented: Bool = false, consentVersion: Int = 1, pro: Bool = false,
                limit: Int = 5, remaining: Int = 0, gemini: Bool = false) {
        self.enabled = enabled; self.adult = adult; self.consented = consented; self.consentVersion = consentVersion
        self.pro = pro; self.limit = limit; self.remaining = remaining; self.gemini = gemini
    }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        enabled = (try? c.decode(Bool.self, forKey: .enabled)) ?? false
        adult = (try? c.decode(Bool.self, forKey: .adult)) ?? true
        consented = (try? c.decode(Bool.self, forKey: .consented)) ?? false
        consentVersion = (try? c.decode(Int.self, forKey: .consentVersion)) ?? 1
        pro = (try? c.decode(Bool.self, forKey: .pro)) ?? false
        limit = (try? c.decode(Int.self, forKey: .limit)) ?? 5
        remaining = (try? c.decode(Int.self, forKey: .remaining)) ?? 0
        gemini = (try? c.decode(Bool.self, forKey: .gemini)) ?? false
    }
    private enum Keys: String, CodingKey { case enabled, adult, consented, consentVersion, pro, limit, remaining, gemini }

    /// Switched on, an adult, agreed.
    public var usable: Bool { enabled && adult && consented }
    public func canAsk(_ route: CloudRoute) -> Bool {
        guard usable else { return false }
        switch route { case .reason: return remaining > 0 || gemini; case .lite: return gemini }
    }
}

/// Which cloud model a line needs. The server may still move a reason question to Gemini (vernacular switch, quota used up).
public enum CloudRoute: String, Sendable { case reason, lite }

public struct CloudCard: Decodable, Equatable, Sendable { public var id: String; public var kind: String; public var title: String; public var detail: String }

public struct CloudReply: Sendable {
    /// ok | off | consent | minor | quota | busy | slow | blocked | unavailable | unauthorized
    public var status: String
    public var route: String = ""
    /// Which cloud backend answered ("anthropic" or "gemini"), when reported by the server.
    public var provider: String?
    /// Asked for reason, answered by a lighter model because today's questions are used up.
    public var quotaOut = false
    public var text = ""
    public var action: ParsedIntent?
    public var cards: [CloudCard] = []
    public var remaining: Int?
    public var limit: Int?
    public var pro: Bool?
    public var needsClarification = false
    public var choices: [String] = []
}

public enum CloudAssistant {
    public static let source = "cloud"
    public static var available: Bool { Backend.shared.enabled }

    public static func quota() async -> CloudQuota? { remember(try? await Backend.shared.rpc("ai_quota")) }
    public static func giveConsent(version: Int) async -> CloudQuota? { remember(try? await Backend.shared.rpc("ai_consent_give", ["p_version": version])) }
    public static func withdrawConsent() async -> CloudQuota? { remember(try? await Backend.shared.rpc("ai_consent_withdraw")) }

    /// The last quota read, for screens that only show on/off (Settings, the legacy UI).
    public static var lastQuota: CloudQuota? { get { lock.withLock { last } } set { lock.withLock { last = newValue } } }
    private static let lock = NSLock()
    nonisolated(unsafe) private static var last: CloudQuota?
    private static func remember(_ q: CloudQuota?) -> CloudQuota? { if let q { lastQuota = q }; return q }

    /// One question. `area` is the person's area label; `at` is used by the server for the search only, never sent to the model.
    /// Nil when offline or the function could not be reached: the caller stays on the phone's own answer.
    /// With `onDelta`, the reply streams in (each call carries the reply so far, already checked by the server); the result is the final one.
    public static func ask(_ text: String, route: CloudRoute, voice: Bool, area: String?, at: LatLng?, pending: String?, lang: String,
                           extraContext: [String: String] = [:],
                           onProvider: (@Sendable (String) -> Void)? = nil,
                           onDelta: (@Sendable (String) -> Void)? = nil) async -> CloudReply? {
        var ctx: [String: Any] = ["area": area ?? "", "pending": pending ?? "", "lang": lang, "voice_lang": lang]
        for (k, v) in extraContext where !v.isEmpty { ctx[k] = v }
        if let at { ctx["lat"] = at.lat; ctx["lng"] = at.lng }
        let params: [String: Any?] = ["text": text, "route": route.rawValue, "voice": voice, "context": ctx, "stream": onDelta != nil]
        let streamProvider = ProviderBox()
        let j: [String: Any]
        if let onDelta {
            guard let done = try? await Backend.shared.invokeStream("assistant", params, onEvent: { ev, d in
                if ev == "meta", let p = d["provider"] as? String, !p.isEmpty {
                    streamProvider.set(p)
                    onProvider?(p)
                } else if ev == "delta", let t = d["text"] as? String {
                    onDelta(t)
                }
            }) else { return nil }
            j = done
        } else {
            guard let data = try? await Backend.shared.invoke("assistant", params, timeout: 60),
                  let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
            j = o
        }
        var r = CloudReply(status: j["status"] as? String ?? "unavailable")
        r.route = j["route"] as? String ?? ""; r.quotaOut = j["quota_out"] as? Bool ?? false; r.text = j["text"] as? String ?? ""
        r.provider = (j["provider"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? streamProvider.get()
        if let a = j["action"] as? [String: Any], let tool = a["tool"] as? String {
            let args = (a["args"] as? [String: Any] ?? [:]).mapValues { "\($0)" }
            r.action = ParsedIntent(tool: tool, args: args, confidence: 1, source: source)
        }
        r.cards = (j["cards"] as? [[String: Any]] ?? []).compactMap { c in
            guard let id = c["id"] as? String, let title = c["title"] as? String else { return nil }
            return CloudCard(id: id, kind: c["kind"] as? String ?? "", title: title, detail: c["detail"] as? String ?? "")
        }
        r.remaining = j["remaining"] as? Int; r.limit = j["limit"] as? Int; r.pro = j["pro"] as? Bool
        r.needsClarification = j["needs_clarification"] as? Bool ?? false
        r.choices = (j["choices"] as? [String] ?? []).filter { !$0.isEmpty }
        return r
    }

    /// Extra consumer automation tools proposed by Gemini Flash lite (never auto-executed as T2 writes; routed to screens/sheets).
    public static let extraConsumerTools: Set<String> = [
        "set_location", "save_named_address", "add_to_cart", "stage_checkout",
        "reorder_last", "check_order_status", "order_issue_action",
        "want_notify_alert", "send_contextual_invite"
    ]

    /// The same checks as Android's IntentRouter.accept: a known tool (never confirm or help), its required arguments, enum values.
    /// find_content has no iOS screen yet, so it becomes a search for its words.
    public static func accept(_ i: ParsedIntent) -> ParsedIntent? {
        var i = i
        if i.tool == "find_content" { i = ParsedIntent(tool: Tools.search, args: ["query": i.args["query"] ?? ""], confidence: i.confidence, source: i.source) }
        if extraConsumerTools.contains(i.tool) { return i }
        guard Tools.all.contains(i.tool), i.tool != Tools.confirm, i.tool != Tools.help else { return nil }
        func up(_ k: String) -> String { (i.args[k] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).uppercased() }
        func text(_ k: String) -> String { (i.args[k] ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
        switch i.tool {
        case Tools.ride: guard ["BIKE", "AUTO", "CAB"].contains(up("vehicle")) else { return nil }; i.args["vehicle"] = up("vehicle"); i.args["destination"] = text("destination")
        case Tools.sort: guard ["TRUST", "NEAR", "PRICE"].contains(up("by")) else { return nil }; i.args["by"] = up("by")
        case Tools.search, Tools.compare: guard !text("query").isEmpty else { return nil }
        case Tools.postRequest: guard !text("what").isEmpty else { return nil }
        default: break
        }
        return i
    }
}

/// Which tier answers a line (Android CloudGate). Nil: the phone. Commands the rules understood stay on the phone; Claude takes
/// questions, several steps and price or time limits; Gemini takes lines the phone could not place, Indian-language lines first.
public enum CloudGate {
    private static let question = rx("\\?|^(what|which|where|when|how|why|who|whom|is|are|can|could|should|would|does|do|will)\\b|\\b(kya|kaise|kahan|kaha|kaun|kitna|kitne|kitni|kab|kyun|kyon|enna|yenu|yaava|ela|evaru|entha)\\b")
    private static let data = rx("₹\\s?\\d|\\b(rs\\.?|inr|rupees?)\\s?\\d|\\d+\\s?(rs|rupees?|/-)\\b|\\b(under|below|less than|within|max|upto|up to)\\s+₹?\\d|\\bin\\s+\\d+\\s?(min|mins|minutes|hrs?|hours?)\\b|\\b(open now|open late|delivers? (by|before|in))\\b")
    private static let multi = rx("\\b(and then|then|after that|afterwards|also|aur phir|phir|uske baad)\\b")
    private static let romanised = rx("\\b(kya|hai|hain|nahi|chahiye|kahan|kaise|kitna|mujhe|mera|meri|aur|wala|wali|bhai|jaldi|sasta|beku|beda|illa|ide|yenu|venum|vendam|enna|irukka|kavali|ledu|undi|cheppu)\\b")

    /// Indic or Arabic script, romanised Hindi/Kannada/Tamil/Telugu, or an Indian voice language picked.
    public static func isVernacular(_ text: String, lang: String = "en-IN") -> Bool {
        if text.unicodeScalars.contains(where: { (0x0900...0x0DFF).contains($0.value) || (0x0600...0x06FF).contains($0.value) }) { return true }
        if !lang.lowercased().hasPrefix("en") { return true }
        return romanised.matches(text.lowercased())
    }

    /// The rules' leftover-words search (nothing understood the line).
    public static func isClassicSearch(_ i: ParsedIntent) -> Bool { i.source == "rules" && i.tool == Tools.search && i.confidence < 0.9 }

    public static func route(_ text: String, local: ParsedIntent, lang: String = "en-IN") -> CloudRoute? {
        let l = text.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        if local.tool == Tools.confirm || local.tool == Tools.cancel { return nil }
        let classic = isClassicSearch(local)
        let d = data.matches(l), m = multi.matches(l)
        let understood = local.tool != Tools.help && !classic && (local.source != "rules" || local.confidence >= 0.9)
        if understood { return d || m ? .reason : nil }
        if d || m || question.matches(l) { return .reason }
        let words = l.split(whereSeparator: { $0.isWhitespace }).filter { $0.contains(where: \.isLetter) }.count
        if local.tool == Tools.help { return .lite }
        if classic && (words >= 5 || isVernacular(text, lang: lang)) { return .lite }
        return nil
    }
}

private final class ProviderBox: @unchecked Sendable {
    private let lock = NSLock()
    private var value: String?
    func set(_ v: String) { lock.withLock { value = v } }
    func get() -> String? { lock.withLock { value } }
}
