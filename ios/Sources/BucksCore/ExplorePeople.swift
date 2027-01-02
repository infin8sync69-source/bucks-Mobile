import Foundation

/// Who Explore › All shows under "People you may know" (PEOPLE_DISCOVERY_AUDIT option B2, QA BUG-086). Same rule as Android's ExplorePeople.
/// - adults only: a child, a teen, or someone whose age is not known yet sees no row;
/// - only while I have fewer than 5 syncs, so the row helps a new person and then steps aside;
/// - never someone I already sync with or said "Not now" to; up to 6 people, in the server's order.
public enum ExplorePeople {
    public static let max = 6
    public static let syncLimit = 5

    public static func pick(_ suggestions: [PersonSuggestion], viewerBand: String?, syncedIds: Set<String>, dismissed: Set<String>) -> [PersonSuggestion] {
        guard viewerBand == "ADULT", syncedIds.count < syncLimit else { return [] }
        var seen = Set<String>()
        return Array(suggestions.filter { !syncedIds.contains($0.id) && !dismissed.contains($0.id) && seen.insert($0.id).inserted }.prefix(max))
    }

    // MARK: Not now (kept on this phone only, per signed-in person)

    static let maxDismissed = 200
    private static func key(_ me: String) -> String { "dismissed_people_\(me)" }

    public static func dismissed(me: String, defaults: UserDefaults = .standard) -> Set<String> {
        Set(defaults.stringArray(forKey: key(me)) ?? [])
    }

    public static func dismiss(_ id: String, me: String, defaults: UserDefaults = .standard) {
        var ids = (defaults.stringArray(forKey: key(me)) ?? []).filter { $0 != id }
        ids.append(id)
        defaults.set(Array(ids.suffix(maxDismissed)), forKey: key(me))
    }
}
