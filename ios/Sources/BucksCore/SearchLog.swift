import Foundation

/// What people search for and what they open next, sent to log_discovery (supabase/migrations/discovery_log.sql). The server's nightly
/// job learns from it: searches that keep finding nothing, and the words people rephrase to, become new lexicon words a person reviews.
/// Only when "Help improve Bucks" is on (Prefs.shareUsage); the server also drops anyone under 18 or whose age isn't known.
/// Fire and forget: a failure never reaches the screen.
public enum SearchLog {
    /// Logs one search and returns its id, which the result opens refer to; nil when nothing is logged.
    @MainActor @discardableResult
    public static func query(_ q: String, at: LatLng?, radiusM: Int, results: Int, ms: Int, ranker: String, surface: String = "SEARCH") -> String? {
        let text = q.trimmingCharacters(in: .whitespacesAndNewlines)
        guard Prefs.shared.shareUsage, !text.isEmpty else { return nil }
        let id = UUID().uuidString.lowercased()
        var e: [String: Any] = ["t": "QUERY", "id": id, "surface": surface, "q": String(text.prefix(100)), "radius_m": radiusM, "n": results, "ms": ms,
                                "app": "ios \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "")", "ranker": ranker]
        if let at { e["lat"] = at.lat; e["lng"] = at.lng }
        send(e)
        return id
    }

    /// A result of that search was opened, at `position` (from 0) in what was shown.
    @MainActor public static func open(queryId: String?, listingId: String, position: Int) {
        guard let queryId, Prefs.shared.shareUsage else { return }
        send(["t": "OPEN", "query_id": queryId, "subject_type": "LISTING", "subject_id": listingId, "position": position])
    }

    /// "Help improve Bucks" switched off: the person's search rows go now (discovery_forget_me).
    public static func forgetMe() { Task.detached { try? await Backend.shared.rpcVoid("discovery_forget_me") } }

    private static func send(_ e: [String: Any]) {
        nonisolated(unsafe) let events: [Any] = [e]
        Task.detached { try? await Backend.shared.rpcVoid("log_discovery", ["p_events": events]) }
    }
}
