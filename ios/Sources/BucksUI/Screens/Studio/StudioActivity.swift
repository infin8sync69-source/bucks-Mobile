import SwiftUI
import BucksCore

/// The Studio's Activity section (QA BUG-075): across every page I run, what needs me now, the last 7 days, and what happened lately.
/// Each row goes straight to where it is handled: orders, job applications, documents, or the page's dashboard.
struct StudioActivity: View {
    @Environment(Router.self) private var router
    let activity: [ListingActivity]
    let feed: [ActivityEvent]
    @State private var showAll = false

    var body: some View {
        let todos = activity.todos
        VStack(alignment: .leading, spacing: 12) {
            BucksCard {
                Text("Needs you").bucks(.titleSmall).foregroundStyle(BucksColor.onSurface)
                if todos.isEmpty {
                    Muted("Nothing waiting. You're all caught up.").padding(.top, 4)
                } else {
                    VStack(spacing: 0) {
                        ForEach(todos.prefix(6)) { t in
                            row(icon: icon(t.target), title: t.line, detail: activity.count > 1 ? t.title : nil, trailing: nil, urgent: t.target == .orders) { go(t) }
                        }
                    }.padding(.top, 4)
                }
            }
            week
            if !feed.isEmpty {
                BucksCard {
                    HStack {
                        Text("Recent activity").bucks(.titleSmall).foregroundStyle(BucksColor.onSurface)
                        Spacer()
                        if feed.count > 5 { Button(showAll ? "Show less" : "See all") { showAll.toggle() }.font(.bucks(.labelLarge)).foregroundStyle(BucksColor.primary) }
                    }
                    VStack(spacing: 0) {
                        ForEach(feed.prefix(showAll ? 30 : 5)) { e in
                            row(icon: icon(e), title: e.line, detail: activity.count > 1 ? e.listingTitle : nil, trailing: Studio.ago(e.at), urgent: false) { go(e) }
                        }
                    }.padding(.top, 4)
                }
            }
        }
    }

    /// Totals of the last 7 days over every page; only the ones with something in them.
    private var week: some View {
        let orders = activity.reduce(0) { $0 + $1.ordersWeek }, sales = activity.reduce(0) { $0 + $1.salesWeek }
        let recs = activity.reduce(0) { $0 + $1.recsWeek }, up = activity.reduce(0) { $0 + $1.reviewsUpWeek }, down = activity.reduce(0) { $0 + $1.reviewsDownWeek }
        let tiles: [(String, String)] = [("Orders", "\(orders)"), ("Delivered sales", "₹\(sales)"), ("Recommended", "\(recs)"), ("Reviews", "\(up) 👍  \(down) 👎")]
        return VStack(alignment: .leading, spacing: 8) {
            Text("Last 7 days").bucks(.titleSmall).foregroundStyle(BucksColor.onSurface)
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                ForEach(tiles, id: \.0) { t in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(t.1).bucks(.titleMedium).foregroundStyle(BucksColor.onSurface)
                        Muted(t.0)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading).padding(12)
                    .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(BucksColor.surfaceVariant.opacity(0.5)))
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }

    private func row(icon: String, title: String, detail: String?, trailing: String?, urgent: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon).font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(urgent ? BucksColor.onPrimary : BucksColor.onSurface)
                    .frame(width: 34, height: 34).background(Circle().fill(urgent ? BucksColor.primary : BucksColor.surfaceVariant))
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).bucks(.bodyMedium).foregroundStyle(BucksColor.onSurface).lineLimit(2)
                    if let detail { Muted(detail) }
                }.frame(maxWidth: .infinity, alignment: .leading)
                if let trailing { Muted(trailing) }
                Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(BucksColor.onSurfaceVariant)
            }
            .padding(.vertical, 8).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    private func icon(_ t: ActivityTodo.Target) -> String {
        switch t { case .orders: "bag.fill"; case .jobs: "person.text.rectangle"; case .page: "person.badge.plus"; case .docs: "doc.text.magnifyingglass" }
    }
    private func icon(_ e: ActivityEvent) -> String {
        switch e.kind {
        case "ORDER": "bag"; case "REVIEW": (e.amount ?? 0) >= 0 ? "hand.thumbsup" : "hand.thumbsdown"; case "RECOMMEND": "star"
        case "APPLICATION": "person.text.rectangle"; case "FOLLOW_REQUEST": "person.badge.plus"; case "DOCUMENT": "doc.text"; default: "circle"
        }
    }
    private func go(_ t: ActivityTodo) {
        switch t.target {
        case .orders: router.push(.vendorOrders(t.listingId))
        case .jobs: router.push(.listingJobs(t.listingId))
        case .docs: router.push(.listingDocs(t.listingId))
        case .page: router.push(.studio(t.listingId))
        }
    }
    private func go(_ e: ActivityEvent) {
        switch e.kind {
        case "ORDER": router.push(.vendorOrders(e.listingId))
        case "APPLICATION": if let j = e.ref { router.push(.job(j)) } else { router.push(.listingJobs(e.listingId)) }
        case "DOCUMENT": router.push(.listingDocs(e.listingId))
        case "REVIEW": router.push(.listing(e.listingId))
        default: router.push(.studio(e.listingId))
        }
    }
}
