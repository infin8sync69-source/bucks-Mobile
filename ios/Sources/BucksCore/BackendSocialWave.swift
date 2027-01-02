import Foundation

// Social wave 1, Brief 1 (docs/SOCIAL_WAVE.md; backend contract docs/SOCIAL_WAVE_CONTRACT.md; migration social_wave.sql): cards in chat,
// Save, and Share to Moment. Each part has its own switch in the `settings` table (Features: .socialCards, .postSaves, .shareToMoment);
// while a switch is 0 the app hides that part and the server refuses it (detail BK_FEATURE_OFF). Same calls as Android's BackendSocialWave.kt.

/// A shared thing, as a message's `card` holds it: exactly {kind, id}. The server resolves everything else when it is shown.
public struct CardRef: Hashable, Sendable, Codable {
    public static let kinds: Set<String> = ["listing", "item", "job", "post", "plan"]
    public var kind: String
    public var id: String
    public init(_ kind: String, _ id: String) { self.kind = kind; self.id = id.lowercased() }
    public init?(_ json: JSONValue?) {
        guard let k = json?["kind"]?.string, let id = json?["id"]?.string, Self.kinds.contains(k), !id.isEmpty else { return nil }
        self.init(k, id)
    }
    public var json: [String: Any] { ["kind": kind, "id": id] }
    /// The web address older builds and push previews open (the fallback line of the message's text).
    public var link: String { "https://bucks.app/\(kind)/\(id)" }
}

/// resolve_cards: one row per card. state OK, SOLD_OUT, CLOSED or UNAVAILABLE (then every other field is nil).
public struct ResolvedCard: Decodable, Hashable, Sendable {
    public var kind: String
    public var id: String
    public var state: String
    public var title: String?
    public var subtitle: String?
    public var thumb: String?
    public var price: Int?
    public var currency: String?
    public var route: String?
    public var up: Int?
    public var myVote: Int?
    public var ref: CardRef { CardRef(kind, id) }
    public var available: Bool { state != "UNAVAILABLE" }
}

/// The text a card message carries for older builds: the note (if any), then "<title> · <link>" on the last line.
public enum CardText {
    public static func body(note: String, title: String, ref: CardRef) -> String {
        let t = String(title.trimmingCharacters(in: .whitespacesAndNewlines).prefix(80))
        let line = [t.isEmpty ? nil : t, ref.link].compactMap { $0 }.joined(separator: " · ")
        let n = note.trimmingCharacters(in: .whitespacesAndNewlines)
        return n.isEmpty ? line : n + "\n" + line
    }
    /// The note alone: the text without its fallback line, when that line is this card's link.
    public static func note(_ body: String, ref: CardRef) -> String {
        // A plan's text is all the server's and the plan card's (title, places, times): nothing of it is a note.
        if ref.kind == "plan" { return "" }
        var lines = body.trimmingCharacters(in: .whitespacesAndNewlines).components(separatedBy: "\n")
        guard let last = lines.last, last.lowercased().contains("bucks.app/\(ref.kind)/") else { return body.trimmingCharacters(in: .whitespacesAndNewlines) }
        lines.removeLast()
        return lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }
    /// The in-app route for a Bucks web address (https://bucks.app/post/<id> ...), or nil for any other address.
    public static func route(for url: URL?) -> String? {
        if let plan = PlanLink.route(url) { return plan }
        guard let url, url.scheme?.lowercased() == "https", let host = url.host?.lowercased(), host == "bucks.app" || host == "www.bucks.app" else { return nil }
        let parts = url.path.split(separator: "/").map(String.init)
        guard parts.count >= 2, parts[1].count == 36, parts[1].allSatisfy({ $0.isHexDigit || $0 == "-" }) else { return nil }
        let id = parts[1].lowercased()
        switch parts[0] { case "post": return "post/\(id)"; case "job": return "job/\(id)"; case "listing": return "listing/\(id)"; default: return nil }
    }
}

/// Something to share: `ref` is what the chat card points at, `title` the words of its fallback line, `external` the text the phone's
/// share sheet gets. `publicPost` is true only for a PUBLIC post (the one kind a Moment can hold).
public struct ShareTarget: Identifiable, Hashable, Sendable {
    public var ref: CardRef; public var title: String; public var external: String; public var publicPost: Bool
    public init(ref: CardRef, title: String, external: String, publicPost: Bool = false) { self.ref = ref; self.title = title; self.external = external; self.publicPost = publicPost }
    public var id: String { ref.kind + "/" + ref.id }
    /// What the phone's share sheet gets: the text and the Bucks link.
    public var externalText: String { external + "\n" + ref.link }
}

public struct SavedPost: Decodable, Hashable, Sendable { public var postId: String; public var savedAt: String }

public extension Backend {
    /// Up to 100 cards in one call; anything malformed is skipped by the server.
    func resolveCards(_ refs: [CardRef]) async throws -> [ResolvedCard] {
        var seen = Set<CardRef>(); let list = refs.filter { seen.insert($0).inserted }.prefix(100)
        if list.isEmpty { return [] }
        return try await rpcList("resolve_cards", ["p_cards": list.map(\.json)])
    }
    /// Sends a card into a chat: `body` is the fallback text from CardText.body.
    func sendCard(_ conversationId: String, me: String, ref: CardRef, body: String) async throws -> MessageRow {
        // An encrypted chat: the {kind, id} goes inside the ciphertext (E2ee.swift).
        if let m = try await E2ee.shared.sendCardIfEncrypted(conversationId, me: me, ref: ref, note: CardText.note(body, ref: ref)) { return m }
        return try await insert("messages", ["conversation_id": conversationId, "sender_id": me, "body": body, "card": ref.json])
    }
    /// Saves or unsaves a post; true when it is saved now.
    func savePost(_ postId: String, on: Bool) async throws -> Bool {
        let v: JSONValue = try await rpc("save_post", ["p_post": postId, "p_on": on]); return v.bool ?? false
    }
    func savedPosts(limit: Int = 30, before: String? = nil) async throws -> [SavedPost] {
        try await rpcList("my_saved_posts", ["lim": limit, "before": before])
    }
    /// The posts behind saved ids, in the order given (row-level security drops any I can no longer see).
    func posts(ids: [String]) async throws -> [PostRow] {
        if ids.isEmpty { return [] }
        let rows: [PostRow] = try await select("posts", filters: [.isIn("id", ids), .raw("deleted_at", "is.null")])
        let by = Dictionary(rows.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        return ids.compactMap { by[$0] }
    }
    /// Which of my saved posts are among `ids` (to show the Save button filled).
    func savedAmong(me: String, ids: [String]) async throws -> Set<String> {
        if ids.isEmpty { return [] }
        struct Row: Decodable { var postId: String }
        let rows: [Row] = try await select("post_saves", columns: "post_id", filters: [.eq("profile_id", me), .isIn("post_id", ids)])
        return Set(rows.map(\.postId))
    }
    /// A Moment made from a PUBLIC post: the phone drew the sticker card into `mediaPath`; `postId` lets new builds link back to it.
    func postMomentFromPost(me: String, mediaPath: String, caption: String, audience: String, postId: String) async throws {
        try await insertVoid("moments", ["author_id": me, "media_path": mediaPath, "media_type": "IMAGE", "caption": caption, "audience": audience, "post_id": postId])
    }
}
