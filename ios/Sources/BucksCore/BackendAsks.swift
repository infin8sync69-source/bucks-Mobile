import Foundation

// Social wave 1, Brief 2: Ask my Syncs (docs/SOCIAL_WAVE.md; contract docs/SOCIAL_WAVE_CONTRACT.md "Ask my Syncs"; social_wave.sql).
// An ask is a post with is_ask = true; an answer is a comment with an optional card. Behind the switch social_asks_on
// (Features .socialAsks). The server ranks answers and decides what each viewer may see (blocks, minors, personal ranking off); the app
// keeps its order. Same calls and rules as Android's BackendAsks.kt.

/// ask_state: only the asks among the ids come back.
public struct AskState: Decodable, Hashable, Sendable {
    public var postId: String
    public var solvedCommentId: String?
    public var answers: Int
    public init(postId: String, solvedCommentId: String? = nil, answers: Int = 0) { self.postId = postId; self.solvedCommentId = solvedCommentId; self.answers = answers }
    public var solved: Bool { !(solvedCommentId ?? "").isEmpty }
}

/// ask_answers: best first (the solved one, then how many of my Syncs ↑ what the card points at, then public ↑).
public struct AskAnswer: Decodable, Hashable, Sendable, Identifiable {
    public var commentId: String
    public var authorId: String
    public var authorName: String?
    public var authorPhoto: String?
    public var body: String
    public var card: JSONValue?
    public var createdAt: String
    public var syncsUp: Int
    public var up: Int
    public var solved: Bool
    public var id: String { commentId }
    public var cardRef: CardRef? { CardRef(card) }
    /// The note alone, without the fallback line older builds show.
    public var note: String { cardRef.map { CardText.note(body, ref: $0) } ?? body.trimmingCharacters(in: .whitespacesAndNewlines) }
}

/// ask_suggestions: pages at least 2 of my Syncs ↑ for the question (a count only).
public struct AskSuggestion: Decodable, Hashable, Sendable, Identifiable {
    public var listingId: String
    public var title: String
    public var category: String?
    public var photoUrl: String?
    public var area: String?
    public var distanceM: Double?
    public var syncsUp: Int
    public var id: String { listingId }
}

/// The pure rules of Ask my Syncs, the same as Android's `Asks`.
public enum Asks {
    /// A count of my Syncs is shown only from 2 people up, so it never points at one person's vote (locked rule, audit §6).
    public static let minCount = 2
    public static func syncsShown(_ n: Int) -> Int? { n >= minCount ? n : nil }

    /// The kinds an answer's card may be (never a plan).
    public static let answerKinds: Set<String> = ["listing", "item", "job", "post"]

    /// The card a pasted bucks.app link points at (a page, product, job or post), or nil for anything else.
    public static func cardFromLink(_ text: String?) -> CardRef? {
        guard let text = text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        let pattern = #"(?i)(?:https?://)?(?:www\.)?bucks\.app/(post|listing|item|job|plan)/([0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12})"#
        guard let re = try? NSRegularExpression(pattern: pattern),
              let m = re.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let k = Range(m.range(at: 1), in: text), let i = Range(m.range(at: 2), in: text) else { return nil }
        let kind = text[k].lowercased()
        return answerKinds.contains(kind) ? CardRef(kind, String(text[i])) : nil
    }

    /// The answer's text: the note alone, or with a card the note plus the fallback line (the server needs its link).
    public static func answerBody(note: String, card: CardRef?, cardTitle: String) -> String {
        guard let card else { return note.trimmingCharacters(in: .whitespacesAndNewlines) }
        return CardText.body(note: note, title: cardTitle, ref: card)
    }
    public static func canSend(note: String, card: CardRef?) -> Bool { card != nil || !note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    /// What "Tell me when one joins" waits for: the question's words, short enough for want_notify.
    public static func notifyQuery(_ question: String) -> String {
        let spaced = question.replacingOccurrences(of: #"[?!.,;:]+"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        return String(spaced.trimmingCharacters(in: .whitespaces).prefix(60)).trimmingCharacters(in: .whitespaces)
    }

    /// Ask alerts are opt-in: an unset key means off (the server reads coalesce(notify.asks, false)).
    public static func alertsOn(_ notify: JSONValue?) -> Bool { notify?["asks"]?.bool ?? false }

    /// Which ids to ask ask_state about: the ones never asked, or asked longer than `ttl` seconds ago. At most 200 (the server's cap).
    public static func due(_ ids: [String], askedAt: [String: Date], now: Date, ttl: TimeInterval) -> [String] {
        var seen = Set<String>()
        return Array(ids.filter { seen.insert($0).inserted }.filter { id in askedAt[id].map { now.timeIntervalSince($0) > ttl } ?? true }.prefix(200))
    }

    /// "3 answers", "1 answer", "No answers yet".
    public static func answersText(_ n: Int) -> String { n == 0 ? "No answers yet" : (n == 1 ? "1 answer" : "\(n) answers") }
}

public extension Backend {
    func askState(_ ids: [String]) async throws -> [AskState] {
        if ids.isEmpty { return [] }
        return try await rpcList("ask_state", ["p_posts": Array(ids.prefix(200))])
    }
    func askAnswers(_ postId: String) async throws -> [AskAnswer] { try await rpcList("ask_answers", ["p_post": postId]) }
    func askSuggestions(_ q: String, at: LatLng) async throws -> [AskSuggestion] {
        try await rpcList("ask_suggestions", ["q": String(q.trimmingCharacters(in: .whitespacesAndNewlines).prefix(200)), "lat": at.lat, "lng": at.lng])
    }
    /// The asker marks `commentId` as the answer, or clears it with nil.
    func markSolved(_ postId: String, commentId: String?) async throws { try await rpcVoid("mark_solved", ["p_post": postId, "p_comment": commentId]) }
    /// An answer: a comment with an optional card; `body` comes from Asks.answerBody.
    func answerAsk(_ postId: String, me: String, body: String, card: CardRef?) async throws {
        var row: [String: Any?] = ["post_id": postId, "author_id": me, "body": body]
        if let card { row["card"] = card.json }
        try await insertVoid("post_comments", row)
    }
}
