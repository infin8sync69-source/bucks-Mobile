import Foundation

/// The universal profile's tabs (standardized with Android `UniversalProfile.kt`):
/// Feed · About · Media · Files first and Recommendations last on every profile.
/// In between (business): Products · Services · Jobs (Products and Services hidden when empty).
public enum ProfileTabs {
    public static func of(kind: String, hasProducts: Bool, hasServices: Bool, hasJobs: Bool) -> [(key: String, label: String)] {
        if kind == "SKILL" {
            return [("feed", "Feed"), ("about", "About"), ("media", "Media"), ("files", "Files"), ("services", "Services"), ("jobs", "Jobs"), ("recommendations", "Recommendations")]
        }
        if kind == "BUSINESS" {
            var middle: [(key: String, label: String)] = [("files", "Documents")]
            if hasProducts { middle.append(("products", "Products")) }
            if hasServices { middle.append(("services", "Services")) }
            if hasJobs { middle.append(("jobs", "Jobs")) }
            return [("feed", "Feed"), ("about", "About")] + middle + [("recommendations", "Recommendations")]
        }
        return [("feed", "Feed"), ("about", "About"), ("media", "Media"), ("files", "Files"), ("recommendations", "Recommendations")]
    }
}
