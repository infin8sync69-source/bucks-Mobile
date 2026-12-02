import Foundation

/// How well a result's text matches what was typed, for ordering Search's groups (owner decision, SOCIAL_AND_ALGORITHMS_AUDIT §6.5:
/// result cards grouped, groups ordered by best match). The server ranks within each search; this only compares groups on the phone.
/// 100 the whole text, 80 it starts with the query, 60 a word starts with it, 40 it appears inside, 20 every typed word appears; else 0.
public enum SearchMatch {
    public static func score(_ query: String, _ texts: [String]) -> Int {
        let q = norm(query)
        guard !q.isEmpty else { return 0 }
        let words = q.split(separator: " ").map(String.init)
        return texts.map { raw -> Int in
            let t = norm(raw)
            if t.isEmpty { return 0 }
            if t == q { return 100 }
            if t.hasPrefix(q) { return 80 }
            if t.split(separator: " ").contains(where: { $0.hasPrefix(q) }) { return 60 }
            if t.contains(q) { return 40 }
            if words.count > 1 && words.allSatisfy({ t.contains($0) }) { return 20 }
            return 0
        }.max() ?? 0
    }

    /// Group keys ordered by their best score, highest first; ties keep the given order.
    public static func order<Key>(_ groups: [(key: Key, best: Int)]) -> [Key] {
        groups.enumerated().sorted { a, b in a.element.best != b.element.best ? a.element.best > b.element.best : a.offset < b.offset }.map(\.element.key)
    }

    private static func norm(_ s: String) -> String {
        s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }
}
