import SwiftUI
import BucksCore

/// "Recommended by 5 people · See who" under a post (Android's RecommendersLink). Hidden before the first ↑.
struct RecommendersLink: View {
    let up: Int
    let onOpen: () -> Void
    var body: some View {
        if up > 0 {
            Button(action: onOpen) {
                Text("Recommended by \(up) \(up == 1 ? "person" : "people") · See who").bucks(.labelLarge).foregroundStyle(BucksColor.primary)
                    .padding(.vertical, 6).contentShape(Rectangle())
            }.buttonStyle(.plain)
        }
    }
}

/// Who recommended a post: the people I sync with by name (post_recommenders), me, and a count of everyone else.
struct RecommendersSheet: View {
    @Environment(AppSession.self) private var session
    @Environment(\.openPerson) private var openPerson
    @Environment(\.dismiss) private var dismiss
    let postId: String
    let up: Int
    let myVote: Int
    @State private var rows: [Recommender]?
    @State private var failed = false

    var body: some View {
        let meId = session.me?.id
        VStack(alignment: .leading, spacing: 8) {
            Text("Recommended by").font(.bucks(.titleLarge)).foregroundStyle(BucksColor.onSurface).padding(.horizontal, 20).padding(.top, 20)
            if let list = rows {
                let others = list.filter { $0.id != meId }
                ScrollView {
                    LazyVStack(spacing: 0) {
                        if myVote == 1, let me = session.me {
                            ListRow("You") { Avatar(initials: initials(me.name), size: 40, photoUrl: me.photoUrl) } trailing: { EmptyView() }
                        }
                        ForEach(others) { r in
                            ListRow(r.name, onTap: { dismiss(); openPerson?(r.id) }) {
                                Avatar(initials: initials(r.name), size: 40, photoUrl: r.photoUrl)
                            } trailing: { EmptyView() }
                        }
                    }
                }
                let rest = recommendersOthersCount(up: up, named: others.count, iRecommended: myVote == 1)
                if rest > 0 { Muted("and \(rest) other \(rest == 1 ? "person" : "people") on Bucks").padding(.horizontal, 20) }
                Muted(failed ? "Couldn't load who recommended this. Try again later." : "Only people you sync with are named.").padding(.horizontal, 20).padding(.bottom, 20)
            } else {
                ProgressView().frame(maxWidth: .infinity).padding(24)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .bucksBackground()
        .task(id: postId) {
            do { rows = try await Backend.shared.postRecommenders(postId) } catch { failed = true; rows = [] }
        }
    }
}
