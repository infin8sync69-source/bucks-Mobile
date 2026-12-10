import Foundation

/// The universal profile's tabs (board "Universal profile system"; handoff §6a). Feed · About first and Recommendations last on every
/// profile. In between:
/// - a person: Media · Files (photos and videos apart from documents);
/// - a business: Products · Services · Jobs, with no Media tab (its photos sit at the top of About). Products and Services are hidden
///   when empty; Jobs is always there, so people can see whether it is hiring;
/// - a skill page: Media · Services (Services hidden when empty).
public enum ProfileTabs {
    public static func of(kind: String, hasProducts: Bool, hasServices: Bool, hasJobs: Bool) -> [(key: String, label: String)] {
        var middle: [(key: String, label: String)] = []
        switch kind {
        case "BUSINESS":
            if hasProducts { middle.append(("products", "Products")) }
            if hasServices { middle.append(("services", "Services")) }
            middle.append(("jobs", "Jobs"))
        case "SKILL":
            // Fixed at Feed · About · Services · Jobs · Recommendations (QA BUG-060); its photos and files close About.
            middle += [("services", "Services"), ("jobs", "Jobs")]
        case "PERSON":
            middle += [("media", "Media"), ("files", "Files")]
        default:
            middle.append(("media", "Media"))
        }
        return [("feed", "Feed"), ("about", "About")] + middle + [("recommendations", "Recommendations")]
    }
}
