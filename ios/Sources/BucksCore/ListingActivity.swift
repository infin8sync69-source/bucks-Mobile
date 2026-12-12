import Foundation

/// One page I run, as the Studio's Activity section sees it (my_listings_activity, listing_activity.sql): what needs me now and the last 7 days.
public struct ListingActivity: Codable, Hashable, Sendable, Identifiable {
    public var listingId: String
    public var title: String
    public var kind: String
    public var status: String
    public var online: Bool
    public var ordersWaiting: Int, ordersActive: Int, applicationsNew: Int, followRequests: Int, docsAttention: Int
    public var ordersWeek: Int, salesWeek: Int, recsWeek: Int, reviewsUpWeek: Int, reviewsDownWeek: Int
    public var lastActivity: String?
    public var id: String { listingId }
    public init(listingId: String, title: String, kind: String = "BUSINESS", status: String = "LIVE", online: Bool = true, ordersWaiting: Int = 0, ordersActive: Int = 0,
                applicationsNew: Int = 0, followRequests: Int = 0, docsAttention: Int = 0, ordersWeek: Int = 0, salesWeek: Int = 0, recsWeek: Int = 0,
                reviewsUpWeek: Int = 0, reviewsDownWeek: Int = 0, lastActivity: String? = nil) {
        self.listingId = listingId; self.title = title; self.kind = kind; self.status = status; self.online = online
        self.ordersWaiting = ordersWaiting; self.ordersActive = ordersActive; self.applicationsNew = applicationsNew; self.followRequests = followRequests
        self.docsAttention = docsAttention; self.ordersWeek = ordersWeek; self.salesWeek = salesWeek; self.recsWeek = recsWeek
        self.reviewsUpWeek = reviewsUpWeek; self.reviewsDownWeek = reviewsDownWeek; self.lastActivity = lastActivity
    }
}

/// Something that happened on one of my pages (my_listings_feed): ORDER, REVIEW, RECOMMEND, APPLICATION, FOLLOW_REQUEST or DOCUMENT.
public struct ActivityEvent: Codable, Hashable, Sendable, Identifiable {
    public var at: String
    public var listingId: String
    public var listingTitle: String
    public var kind: String
    public var ref: String?
    public var who: String?
    public var detail: String?
    public var amount: Int?
    public var id: String { "\(kind)-\(ref ?? "")-\(listingId)-\(at)-\(who ?? "")" }
}

/// One thing that needs me, worked out from the activity rows: what it is, which page, how many, and where it leads.
public struct ActivityTodo: Hashable, Sendable, Identifiable {
    public enum Target: Hashable, Sendable { case orders, jobs, docs, page }
    public var listingId: String, title: String, count: Int, target: Target
    public var id: String { "\(listingId)-\(target)" }
    /// "2 orders waiting", "1 new application", ...
    public var line: String {
        switch target {
        case .orders: count == 1 ? "1 order waiting for you" : "\(count) orders waiting for you"
        case .jobs: count == 1 ? "1 new job application" : "\(count) new job applications"
        case .page: count == 1 ? "1 follow request" : "\(count) follow requests"
        case .docs: count == 1 ? "1 document needed to go live" : "\(count) documents needed to go live"
        }
    }
}

public extension Array where Element == ListingActivity {
    /// Orders first (a customer is waiting), then applications, follow requests and documents; within each, the page with the most.
    var todos: [ActivityTodo] {
        let rank: [ActivityTodo.Target: Int] = [.orders: 0, .jobs: 1, .page: 2, .docs: 3]
        return flatMap { a -> [ActivityTodo] in
            [ActivityTodo(listingId: a.listingId, title: a.title, count: a.ordersWaiting, target: .orders),
             ActivityTodo(listingId: a.listingId, title: a.title, count: a.applicationsNew, target: .jobs),
             ActivityTodo(listingId: a.listingId, title: a.title, count: a.followRequests, target: .page),
             ActivityTodo(listingId: a.listingId, title: a.title, count: a.docsAttention, target: .docs)].filter { $0.count > 0 }
        }.sorted { (rank[$0.target]!, -$0.count, $0.title) < (rank[$1.target]!, -$1.count, $1.title) }
    }
}

public extension ActivityEvent {
    /// "Deepa ordered ₹450", "Kiran left a 👍 review", ... (the page's name goes on the second line).
    var line: String {
        let name = who ?? "Someone"
        switch kind {
        case "ORDER":
            switch detail {
            case "PLACED": return "\(name) ordered ₹\(amount ?? 0)"
            case "DELIVERED": return "\(name)'s ₹\(amount ?? 0) order was delivered"
            case "CANCELLED", "REJECTED": return "\(name)'s ₹\(amount ?? 0) order was cancelled"
            default: return "\(name)'s ₹\(amount ?? 0) order is in progress"
            }
        case "REVIEW": return (amount ?? 0) >= 0 ? "\(name) left a good review" : "\(name) left a bad review"
        case "RECOMMEND": return "\(name) recommended you"
        case "APPLICATION": return "\(name) applied for \(detail ?? "a job")"
        case "FOLLOW_REQUEST": return "\(name) asked to follow"
        case "DOCUMENT":
            switch detail { case "VERIFIED": return "\(name) was checked"; case "REJECTED": return "\(name) was rejected"; default: return "\(name) expired" }
        default: return name
        }
    }
}
