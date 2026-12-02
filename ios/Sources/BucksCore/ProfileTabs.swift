import Foundation

/// The universal profile's tabs (board "Universal profile system"; handoff §6a): always Feed · About · Media first and Recommendations
/// last; in between, a business has Products · Services · Jobs and a skill page Services, and a person nothing. A type tab with nothing
/// in it is hidden (no Jobs tab when not hiring); the shared tabs are never hidden or reordered.
public enum ProfileTabs {
    public static func of(kind: String, hasProducts: Bool, hasServices: Bool, hasJobs: Bool) -> [(key: String, label: String)] {
        var middle: [(key: String, label: String)] = []
        switch kind {
        case "BUSINESS":
            if hasProducts { middle.append(("products", "Products")) }
            if hasServices { middle.append(("services", "Services")) }
            if hasJobs { middle.append(("jobs", "Jobs")) }
        case "SKILL":
            if hasServices { middle.append(("services", "Services")) }
        default: break
        }
        return [("feed", "Feed"), ("about", "About"), ("media", "Media")] + middle + [("recommendations", "Recommendations")]
    }
}
