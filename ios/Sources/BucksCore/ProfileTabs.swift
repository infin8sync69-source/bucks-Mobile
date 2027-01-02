import Foundation

/// The universal profile's tabs (standardized with Android `UniversalProfile.kt`):
/// Feed · About · Media first and Recommendations last on every profile (SOCIAL_AND_ALGORITHMS_AUDIT §6 #8).
/// Business: Feed · About · Media · Products · Services · Jobs · Recommendations (empty type tabs hidden); its documents
/// live in Media after the gallery ("Media on pages = gallery + showcase files"). Other kinds keep a Files tab.
public enum ProfileTabs {
    public static func of(kind: String, hasProducts: Bool, hasServices: Bool, hasJobs: Bool) -> [(key: String, label: String)] {
        if kind == "SKILL" {
            return [("feed", "Feed"), ("about", "About"), ("media", "Media"), ("files", "Files"), ("services", "Services"), ("jobs", "Jobs"), ("recommendations", "Recommendations")]
        }
        if kind == "BUSINESS" {
            var middle: [(key: String, label: String)] = [("media", "Media")]
            if hasProducts { middle.append(("products", "Products")) }
            if hasServices { middle.append(("services", "Services")) }
            if hasJobs { middle.append(("jobs", "Jobs")) }
            return [("feed", "Feed"), ("about", "About")] + middle + [("recommendations", "Recommendations")]
        }
        return [("feed", "Feed"), ("about", "About"), ("media", "Media"), ("files", "Files"), ("recommendations", "Recommendations")]
    }
}
