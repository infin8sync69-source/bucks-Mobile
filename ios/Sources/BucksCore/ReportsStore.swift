import Foundation
import Observation

/// What is being reported: `type` is POST, COMMENT, MOMENT, MESSAGE, PROFILE, LISTING, REVIEW or JOB. `what` names it in the sheet
/// ("post", "Asha"). `authorId` and `authorName`, when known, let the sheet offer to block the person too.
public struct ReportTarget: Hashable, Sendable, Identifiable {
    public var type: String
    public var targetId: String
    public var what: String
    public var authorId: String?
    public var authorName: String?
    public var id: String { "\(type):\(targetId)" }
    public init(type: String, id: String, what: String, authorId: String? = nil, authorName: String? = nil) {
        self.type = type; self.targetId = id; self.what = what; self.authorId = authorId; self.authorName = authorName
    }
}

/// Reports and the staff moderation queue (reports.sql). Port of the Android `Reports` state holder: any screen calls `ask`, the root
/// view shows the report sheet for `asking`. Every action reports a failure as a toast.
@MainActor @Observable
public final class ReportsStore {
    @ObservationIgnored public unowned let session: AppSession
    public init(session: AppSession) { self.session = session }

    /// What the server stops showing the reporter (hidden_for_me): the same set disappears from lists here.
    public static let hidesForReporter: Set<String> = ["POST", "COMMENT", "MOMENT", "REVIEW"]

    /// The thing the report sheet is open for, or nil.
    public var asking: ReportTarget?
    public private(set) var sending = false
    /// Ids reported on this phone since sign-in: lists drop them at once (the server already hides them from me).
    public private(set) var hidden: Set<String> = []
    public private(set) var mine: [MyReportRow] = []
    public private(set) var mineLoaded = false
    public private(set) var queue: [ReportCase] = []
    public private(set) var queueLoaded = false

    private func go(_ block: @escaping @MainActor () async throws -> Void) {
        Task { @MainActor in
            do { try await block() } catch is CancellationError {} catch { session.toast(friendly(error)) }
        }
    }
    private func friendly(_ e: Error) -> String { isServerRefusal(e) ? friendlyError(e) : "Couldn't reach Bucks. Check your connection and try again." }

    public func ask(_ t: ReportTarget) { asking = t }
    public func close() { asking = nil }

    /// Sends the report, then blocks the author if asked. The thing disappears from my lists either way. True when it was sent.
    @discardableResult public func send(_ t: ReportTarget, reason: String, note: String, alsoBlock: Bool) async -> Bool {
        sending = true; defer { sending = false }
        do {
            try await Backend.shared.report(type: t.type, id: t.targetId, reason: reason, note: note.trimmingCharacters(in: .whitespacesAndNewlines))
            if Self.hidesForReporter.contains(t.type) { hidden.insert(t.targetId) }
            asking = nil
            if alsoBlock, let a = t.authorId, a != session.me?.id { session.social.block(a) }
            else { session.toast("Thanks. Bucks will look at it and tell you what we decide.") }
            if t.type == "POST" { await session.feed.refreshFeed() }
            return true
        } catch is CancellationError { return false } catch { session.toast(friendly(error)); return false }
    }

    public func loadMine() { go { [self] in mine = try await Backend.shared.myReports(); mineLoaded = true } }

    // MARK: Bucks staff

    public func loadQueue() { go { [self] in queue = try await Backend.shared.reportsToReview(); queueLoaded = true } }
    public func resolve(_ c: ReportCase, action: String, note: String) async {
        do {
            try await Backend.shared.resolveReport(type: c.targetType, id: c.targetId, action: action, note: note.trimmingCharacters(in: .whitespacesAndNewlines))
            queue.removeAll { $0.id == c.id }
            let said: String = switch action {
                case "DISMISS": "Dismissed. The reporters are told it stays."
                case "BAN": "Taken down and the account is banned."
                default: c.targetType == "LISTING" ? "Listing suspended." : "Taken down. The author is told why."
            }
            session.toast(said)
        } catch is CancellationError {} catch { session.toast(friendly(error)) }
    }

    /// The next account on this phone starts clean.
    public func signedOut() { asking = nil; hidden = []; mine = []; mineLoaded = false; queue = []; queueLoaded = false }
}
