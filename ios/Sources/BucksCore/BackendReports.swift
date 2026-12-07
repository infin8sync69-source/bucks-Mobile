import Foundation

// Reports and moderation (supabase/migrations/reports.sql). Anyone reports a post, comment, Moment, message, profile, listing, review
// or job; Bucks staff decide. Port of Android data/BackendReports.kt.

/// A report I filed (my_reports). status: OPEN, ACTIONED, DISMISSED; `outcome` is what Bucks told me.
public struct MyReportRow: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var targetType: String
    public var targetId: String
    public var reason: String
    public var status: String
    public var outcome: String
    public var summary: String
    public var createdAt: String
    public var resolvedAt: String?
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: K.self)
        func s(_ k: K) -> String { (try? c.decodeIfPresent(String.self, forKey: k)) ?? "" }
        id = try c.decode(String.self, forKey: .id); targetType = try c.decode(String.self, forKey: .targetType); targetId = try c.decode(String.self, forKey: .targetId)
        reason = s(.reason); status = (try? c.decodeIfPresent(String.self, forKey: .status)) ?? "OPEN"; outcome = s(.outcome); summary = s(.summary)
        createdAt = s(.createdAt); resolvedAt = (try? c.decodeIfPresent(String.self, forKey: .resolvedAt)) ?? nil
    }
    private enum K: String, CodingKey { case id, targetType, targetId, reason, status, outcome, summary, createdAt, resolvedAt }
}

/// One reported thing waiting for staff (reports_to_review): every open report on it, folded together. priority 3 = a child at risk.
public struct ReportCase: Codable, Hashable, Sendable, Identifiable {
    public var targetType: String
    public var targetId: String
    public var authorId: String?
    public var authorName: String
    public var reports: Int
    public var reasons: [String]
    public var notes: [String]
    public var snapshot: JSONValue
    public var media: [String]
    public var held: Bool
    public var priority: Int
    public var firstAt: String
    public var lastAt: String
    public var id: String { "\(targetType):\(targetId)" }
    /// The reported text as it was when reported: a post or message body, a comment, a review, a name or a title.
    public var text: String {
        ["body", "comment", "caption", "title", "name", "description", "bio", "attachment"].lazy
            .compactMap { self.snapshot[$0]?.string }.first { !$0.trimmingCharacters(in: .whitespaces).isEmpty } ?? ""
    }
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: K.self)
        func s(_ k: K) -> String { (try? c.decodeIfPresent(String.self, forKey: k)) ?? "" }
        targetType = try c.decode(String.self, forKey: .targetType); targetId = try c.decode(String.self, forKey: .targetId)
        authorId = (try? c.decodeIfPresent(String.self, forKey: .authorId)) ?? nil; authorName = s(.authorName)
        reports = (try? c.decodeIfPresent(Int.self, forKey: .reports)) ?? 0
        reasons = (try? c.decodeIfPresent([String].self, forKey: .reasons)) ?? []; notes = (try? c.decodeIfPresent([String].self, forKey: .notes)) ?? []
        snapshot = (try? c.decodeIfPresent(JSONValue.self, forKey: .snapshot)) ?? .emptyObject; media = (try? c.decodeIfPresent([String].self, forKey: .media)) ?? []
        held = (try? c.decodeIfPresent(Bool.self, forKey: .held)) ?? false; priority = (try? c.decodeIfPresent(Int.self, forKey: .priority)) ?? 1
        firstAt = s(.firstAt); lastAt = s(.lastAt)
    }
    private enum K: String, CodingKey { case targetType, targetId, authorId, authorName, reports, reasons, notes, snapshot, media, held, priority, firstAt, lastAt }
}

/// The reasons a person can pick, in the order the sheet shows them; the server checks the same list.
public let reportReasons: [(key: String, label: String)] = [
    ("SPAM", "Spam"), ("SCAM", "Scam or fraud"), ("HARASSMENT", "Harassment or bullying"), ("HATE", "Hate speech"),
    ("SEXUAL", "Nudity or sexual content"), ("CHILD_SAFETY", "Puts a child at risk"), ("VIOLENCE", "Violence or threats"),
    ("SELF_HARM", "Self-harm or suicide"), ("IMPERSONATION", "Pretending to be someone else"), ("ILLEGAL", "Illegal goods or services"),
    ("PRIVACY", "Shares someone's private information"), ("OTHER", "Something else"),
]
public func reportReasonLabel(_ r: String) -> String { reportReasons.first { $0.key == r }?.label ?? r.lowercased().capitalized }
/// "POST" -> "Post", for staff cards and My reports.
public func reportTypeLabel(_ t: String) -> String { t == "MOMENT" ? "Moment" : t.lowercased().capitalized }

extension Backend {
    /// Files the report; reporting the same thing again returns the same report.
    public func report(type: String, id: String, reason: String, note: String) async throws {
        try await rpcVoid("report", ["p_type": type, "p_target": id, "p_reason": reason, "p_note": note])
    }
    public func myReports() async throws -> [MyReportRow] { try await rpcList("my_reports") }
    public func reportsToReview() async throws -> [ReportCase] { try await rpcList("reports_to_review") }
    /// action: DISMISS, REMOVE or BAN.
    public func resolveReport(type: String, id: String, action: String, note: String) async throws {
        try await rpcVoid("resolve_report", ["p_type": type, "p_target": id, "p_action": action, "p_note": note])
    }
}
