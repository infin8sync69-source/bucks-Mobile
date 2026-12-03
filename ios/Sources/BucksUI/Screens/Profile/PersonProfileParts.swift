import SwiftUI
import BucksCore

/// A person's About tab: area, Bucks ID and bio. Profiles carry nothing more today.
struct PersonAboutTab: View {
    let name: String, area: String, bio: String, code: String?
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !bio.isEmpty { row("text.quote", "About", bio) }
            if !area.isEmpty { row("mappin.and.ellipse", "Area", area) }
            if let code { row("person.text.rectangle", "Bucks ID", BucksIdCode.pretty(code)) }
            if bio.isEmpty && area.isEmpty && code == nil {
                StateView(icon: "person", title: "Nothing here yet", message: "\(name.isEmpty ? "They" : name) hasn't added an area or a bio.")
            }
        }
        .padding(Gutter).frame(maxWidth: .infinity, alignment: .leading)
    }
    private func row(_ icon: String, _ label: String, _ value: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            RowIcon(icon)
            VStack(alignment: .leading, spacing: 2) {
                Text(label).font(.bucks(.labelMedium)).foregroundStyle(BucksColor.onSurfaceVariant)
                Text(value).glass(.body).foregroundStyle(BucksColor.onSurface).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 8).accessibilityElement(children: .combine)
    }
}

/// Someone else's Recommendations tab: the pages they recommended or not, with their comments. These are their public reviews
/// (`reviews` is readable by everyone signed in, and each one already shows on that page). In-person recommendations are private to
/// the person who gave them (recs_read), so they are not shown here.
struct PersonRecommendationsTab: View {
    let personId: String
    let firstName: String
    @Environment(Router.self) private var router
    @State private var rows: [(ReviewRow, ListingRow?)]?
    @State private var failed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let rows {
                if rows.isEmpty {
                    StateView(icon: "arrow.up.arrow.down", title: "No recommendations yet", message: "Pages \(firstName) recommends or not show here.")
                }
                ForEach(Array(rows.enumerated()), id: \.offset) { _, pair in
                    let (r, l) = pair
                    let up = r.vote > 0
                    ListRow(l?.title ?? "A page", subtitle: [up ? "Recommends" : "Doesn't recommend", r.comment.trimmingCharacters(in: .whitespaces).isEmpty ? nil : r.comment, accountAgo(r.createdAt)]
                                .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "),
                            onTap: l.map { x in { router.push(.listing(x.id)) } },
                            leading: { RowIcon(up ? "arrowshape.up.fill" : "arrowshape.down.fill") })
                    BucksDivider()
                }
            } else if failed {
                LoadError("Check your connection and try again.", title: "Couldn't load recommendations") { Task { await load() } }
            } else {
                BucksLoader().frame(maxWidth: .infinity).padding(.top, 40)
            }
        }
        .padding(Gutter).frame(maxWidth: .infinity, alignment: .leading)
        .task(id: personId) { await load() }
    }

    private func load() async {
        do { rows = try await Backend.shared.accountReviewsIWrote(me: personId); failed = false } catch { if rows == nil { failed = true } }
    }
}
