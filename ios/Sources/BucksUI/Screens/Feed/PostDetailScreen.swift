import SwiftUI
import BucksCore

/// One post with its photos and its comments; where a comment, like or reply notification opens.
struct PostDetailScreen: View {
    let id: String
    @Environment(AppSession.self) private var session
    @Environment(Router.self) private var router
    @State private var post: PostRow?
    @State private var state = "loading"
    @State private var comments = true
    @State private var syncAsked = false

    var body: some View {
        VStack(spacing: 0) {
            BucksTopBar(title: "Post", onBack: { router.pop() }) {
                // Share again from here (a card, a Moment from a public post, Save), social wave 1.
                if let p = post {
                    BucksShareButton(target: .post(id: p.id, who: session.feed.nameOf(p.authorId), body: p.body, visibility: p.visibility)) {
                        Image(systemName: "square.and.arrow.up").font(.system(size: 20)).foregroundStyle(BucksColor.onSurface).frame(width: 44, height: 44).contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityLabel("Share")
                }
            }
            if let p = post { content(p) }
            else if state == "loading" { Spacer(); BucksLoader(); Spacer() }
            else {
                VStack(alignment: .leading, spacing: 4) {
                    Text(state == "error" ? "Couldn't load this post" : "This post is gone").bucks(.titleMedium).foregroundStyle(BucksColor.onSurface)
                    Muted(state == "error" ? "Check your connection and try again." : "It was deleted, or you can no longer see it.")
                }.padding(Gutter).frame(maxWidth: .infinity, alignment: .leading)
                Spacer()
            }
        }
        .bucksBackground()
        .bucksHideNavigationBar()
        .task(id: id) { await load() }
        .sheet(isPresented: Binding(get: { comments && post != nil }, set: { comments = $0 })) { CommentsSheet(postId: id).feedSheetStyle() }
    }

    private func content(_ p: PostRow) -> some View {
        let name = session.feed.nameOf(p.authorId)
        return ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 10) {
                    Avatar(initials: initials(name), size: 40, photoUrl: session.social.photoOf(p.authorId))
                    VStack(alignment: .leading, spacing: 0) {
                        Text(name).bucks(.titleMedium).foregroundStyle(BucksColor.onSurface)
                        Muted(feedAgo(p.createdAt))
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }.opensProfile(p.authorId, name: name)
                // One tap to Sync with the author when I'm not yet (where "View original post" on a shared Moment lands).
                if let me = session.me?.id, p.authorId != me, !session.social.synced.contains(where: { $0.id == p.authorId }) {
                    SmallButton(syncAsked ? "Requested" : "Sync", tonal: syncAsked, enabled: !syncAsked) { syncAsked = true; session.social.syncWith(p.authorId, name: name) }.padding(.top, 10)
                }
                AskBadge(postId: p.id)
                if !p.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    TranslatableText(id: p.id, text: p.body) { Text($0).bucks(.bodyLarge).foregroundStyle(BucksColor.onSurface).padding(.top, 12).frame(maxWidth: .infinity, alignment: .leading) } // Translate (wave 2)
                }
                PostMediaView(media: p.media)
                Muted("\(p.up) recommended · \(p.comments) comment\(p.comments == 1 ? "" : "s")").padding(.top, 12)
                SmallButton("Comments", tonal: true) { comments = true }.padding(.top, 10)
            }.padding(Gutter)
        }
    }

    private func load() async {
        state = "loading"
        do {
            // An ask opens its answers rather than comments (Brief 2), so its state is known before the sheet opens.
            if let p = try await session.feed.post(id: id) { await AskStates.shared.load([p.id]); post = p; state = "ok" } else { state = "gone" }
        } catch { state = "error" }
    }
}
