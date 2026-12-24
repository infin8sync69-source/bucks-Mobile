import Foundation

/// The universal profile's tabs (standardized with Android `UniversalProfile.kt`): Feed · About first and Recommendations last on every
/// profile. In between:
/// - a person: Media (photos, videos & attachments together, matching Android);
/// - a business: Media · Products · Services · Jobs (Products and Services hidden when empty);
/// - a skill page: Services · Jobs (its photos and files close About).
public enum ProfileTabs {
    public static func of(kind: String, hasProducts: Bool, hasServices: Bool, hasJobs: Bool) -> [(key: String, label: String)] {
        if kind == "SKILL" {
            return [("feed", "Feed"), ("about", "About"), ("services", "Services"), ("jobs", "Jobs"), ("recommendations", "Recommendations")]
        }
        var middle: [(key: String, label: String)] = [("media", "Media")]
        if kind == "BUSINESS" {
            if hasProducts { middle.append(("products", "Products")) }
            if hasServices { middle.append(("services", "Services")) }
            if hasJobs { middle.append(("jobs", "Jobs")) }
        }
        return [("feed", "Feed"), ("about", "About")] + middle + [("recommendations", "Recommendations")]
    }
}
