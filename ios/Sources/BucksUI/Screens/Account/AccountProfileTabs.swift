import SwiftUI
import BucksCore

private struct OpenFile: Identifiable { let bucket: String, path: String, mime: String; var id: String { bucket + path } }

/// Which attachments a tab shows: photos and videos, files (documents), or both (a page's Media tab).
enum MediaPart { case all, visual, files }

/// The universal profile's Media and Files tab bodies: photos and videos from posts, three to a row (tap for full size or to play), and
/// files attached to posts as rows. A person's profile shows them as two tabs (`part` .visual and .files); a page's Media tab shows both.
/// Works for my posts (PostRow) and anyone's (FeedRow).
struct AccountMediaTab: View {
    /// Every attachment of the posts, in order; nil while loading.
    let media: [JSONValue]?
    let failed: Bool
    var emptyText = "Photos, videos and files added to posts collect here."
    var part: MediaPart = .all
    @State private var open: OpenFile?
    @State private var opening: AttachmentRef?

    init(posts: [PostRow]?, failed: Bool, emptyText: String? = nil, part: MediaPart = .all) {
        media = posts.map { $0.flatMap(\.media) }; self.failed = failed; self.part = part
        if let emptyText { self.emptyText = emptyText }
    }
    init(feed: [FeedRow]?, failed: Bool, emptyText: String? = nil, part: MediaPart = .all) {
        media = feed.map { $0.flatMap(\.media) }; self.failed = failed; self.part = part
        if let emptyText { self.emptyText = emptyText }
    }

    private var all: [(path: String, mime: String)] {
        (media ?? []).compactMap { m -> (String, String)? in
            guard let path = m["path"]?.string, !path.isEmpty else { return nil }
            return (path, m["mime"]?.string ?? "")
        }
    }
    private static func isVideo(_ path: String, _ mime: String) -> Bool { mime.hasPrefix("video/") || path.lowercased().hasSuffix(".mp4") || path.lowercased().hasSuffix(".mov") }
    private static func isImage(_ path: String, _ mime: String) -> Bool {
        if mime.hasPrefix("image/") { return true }
        if !mime.isEmpty { return false }
        let ext = path.split(separator: ".").last.map { $0.lowercased() } ?? ""
        return ["jpg", "jpeg", "png", "heic", "webp", "gif"].contains(ext)
    }
    private var items: [(path: String, mime: String)] { part == .files ? [] : all.filter { Self.isVideo($0.path, $0.mime) || Self.isImage($0.path, $0.mime) } }
    private var files: [(path: String, mime: String)] { part == .visual ? [] : all.filter { !Self.isVideo($0.path, $0.mime) && !Self.isImage($0.path, $0.mime) } }

    var body: some View {
        Group {
            if media == nil && !failed { BucksLoader().frame(maxWidth: .infinity).padding(.top, 40) }
            else if failed { LoadError("Check your connection and try again.", title: "Couldn't load media") {}.padding(Gutter) }
            else if items.isEmpty && files.isEmpty {
                StateView(icon: part == .files ? "doc" : "photo.on.rectangle", title: part == .files ? "No files yet" : "No media yet", message: emptyText).padding(Gutter)
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    if !items.isEmpty {
                        let rows = stride(from: 0, to: items.count, by: 3).map { Array(items[$0..<min($0 + 3, items.count)]) }
                        VStack(spacing: 6) {
                            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                                HStack(spacing: 6) {
                                    ForEach(Array(row.enumerated()), id: \.offset) { _, it in tile(it.path, it.mime) }
                                    ForEach(0..<(3 - row.count), id: \.self) { _ in Color.clear.aspectRatio(1, contentMode: .fit) }
                                }
                            }
                        }.padding(.horizontal, Gutter).padding(.vertical, 12)
                    }
                    if !files.isEmpty {
                        if part == .all { GlassSectionLabel("Files").padding(.horizontal, Gutter) } else { Spacer().frame(height: 8) }
                        ForEach(Array(files.enumerated()), id: \.offset) { _, f in
                            let name = String(f.path.split(separator: "/").last ?? Substring(f.path))
                            ListRow(name, subtitle: f.mime.isEmpty ? nil : f.mime, onTap: { opening = AttachmentRef(bucket: "posts", path: f.path, name: name, mime: f.mime) },
                                    leading: { RowIcon(f.mime == "application/pdf" ? "doc.richtext" : "doc") })
                        }
                    }
                }
            }
        }
        .bucksFullScreenCover(isPresented: Binding(get: { open != nil }, set: { if !$0 { open = nil } })) {
            if let o = open { AccountAttachmentViewer(bucket: o.bucket, path: o.path, mime: o.mime) { open = nil } }
        }
        .bucksAttachmentViewer(item: $opening)
    }

    private func tile(_ path: String, _ mime: String) -> some View {
        let video = Self.isVideo(path, mime)
        return Button { open = OpenFile(bucket: "posts", path: path, mime: video ? "video/mp4" : "image/jpeg") } label: {
            ZStack {
                if video { Color.black; Image(systemName: "play.fill").font(.system(size: 28)).foregroundStyle(.white) }
                else { SignedImage(bucket: "posts", path: path) }
            }
            .aspectRatio(1, contentMode: .fit).frame(maxWidth: .infinity)
            .clipShape(RoundedRectangle(cornerRadius: BucksRadius.small, style: .continuous))
        }.buttonStyle(.plain).accessibilityLabel(video ? "Video" : "Photo")
    }
}

/// Files and photos shared in my chats, sent or received; tap opens it.
struct AccountFilesTab: View {
    @Environment(AppSession.self) private var session
    @State private var files: [MessageRow]?
    @State private var failed = false
    @State private var viewing: OpenFile?

    var body: some View {
        Group {
            if files == nil && !failed { BucksLoader().frame(maxWidth: .infinity).padding(.top, 40) }
            else if failed { Muted("Couldn't load your files. Check your connection and open this tab again.").padding(Gutter) }
            else if (files ?? []).isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("No files yet").bucks(.titleMedium).foregroundStyle(BucksColor.onSurface)
                    Muted("Photos, videos and documents you send or receive in chats collect here.")
                }.padding(Gutter).frame(maxWidth: .infinity, alignment: .leading)
            } else {
                VStack(spacing: 0) { ForEach(files ?? []) { m in if let a = m.attachment { row(m, a) } } }
            }
        }
        .task(id: session.me?.id) { await load() }
        .bucksFullScreenCover(isPresented: Binding(get: { viewing != nil }, set: { if !$0 { viewing = nil } })) {
            if let o = viewing { AccountAttachmentViewer(bucket: o.bucket, path: o.path, mime: o.mime) { viewing = nil } }
        }
    }

    private func row(_ m: MessageRow, _ a: JSONValue) -> some View {
        let path = a["path"]?.string ?? "", mime = a["mime"]?.string ?? ""
        let name = (a["name"]?.string).flatMap { $0.isEmpty ? nil : $0 } ?? "File"
        let size = a["size"]?.int ?? a["size"]?.string.flatMap(Int.init) ?? 0
        let mine = m.senderId == session.me?.id
        let sub = [size > 0 ? accountHumanBytes(size) : nil, mine ? "Sent by you" : "From \(session.names[m.senderId] ?? "")", accountAgo(m.createdAt)].compactMap { $0 }.joined(separator: " · ")
        let icon = mime.hasPrefix("image/") ? "photo" : mime.hasPrefix("video/") ? "video.fill" : mime == "application/pdf" ? "doc.richtext.fill" : "doc.fill"
        return VStack(spacing: 0) {
            ListRow(name, subtitle: sub, onTap: { open(path: path, mime: mime, name: name) }, leading: { Avatar(systemImage: icon, size: 40) })
            BucksDivider()
        }
    }

    private func open(path: String, mime: String, name: String) {
        if mime.hasPrefix("image/") || mime.hasPrefix("video/") { viewing = OpenFile(bucket: "chat", path: path, mime: mime); return }
        session.toast("Opening…")
        Task {
            guard let url = try? await Backend.shared.signedURL(bucket: "chat", path: path) else { session.toast("No app on this phone can open that file, or the download failed."); return }
            openSystemURL(url.absoluteString) { ok in if !ok { session.toast("No app on this phone can open that file, or the download failed.") } }
        }
    }

    private func load() async {
        do {
            let rows = try await Backend.shared.accountChatFiles()
            let missing = Array(Set(rows.map(\.senderId)).filter { session.names[$0] == nil })
            if !missing.isEmpty, let ps = try? await Backend.shared.profiles(missing) { for p in ps { session.names[p.id] = p.name } }
            files = rows; failed = false
        } catch { if files == nil { failed = true } }
    }
}

/// Recommendations: locals I recommended, reviews I gave, and how many people recommended my own listings.
struct AccountRecommendationsTab: View {
    @Environment(AppSession.self) private var session
    @Environment(Router.self) private var router
    @State private var mine: [ListingRow] = []
    @State private var counts: [String: Int] = [:]
    @State private var given: [(RecGiven, ListingRow?)]?
    @State private var reviews: [(ReviewRow, ListingRow?)]?
    @State private var failed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionTitle("For my listings").padding(.horizontal, Gutter).padding(.top, 14).padding(.bottom, 4)
            if mine.isEmpty { Muted("When you list a business, skill or asset, the people who recommend it show here.").padding(.horizontal, Gutter) }
            ForEach(mine) { l in
                let n = counts[l.id]
                VStack(spacing: 0) {
                    ListRow(l.title, subtitle: [n.map { "\($0) \($0 == 1 ? "person" : "people") recommended" }, l.status == "LIVE" ? "Live" : "Not live yet"].compactMap { $0 }.joined(separator: " · "),
                            onTap: { router.push(.studio(l.id)) }, leading: { Avatar(systemImage: "hand.thumbsup.fill", size: 40) }, trailing: { TrustBadge(up: l.trustUp, down: l.trustDown, compact: true) })
                    BucksDivider()
                }
            }
            SectionTitle("Locals I recommended").padding(.horizontal, Gutter).padding(.top, 18).padding(.bottom, 4)
            if let given {
                if given.isEmpty { Muted("Scan someone's code in person (Menu > Recommend a local) to vouch for a shop, skill or driver you know.").padding(.horizontal, Gutter) }
                ForEach(Array(given.enumerated()), id: \.offset) { _, pair in
                    let (r, l) = pair
                    VStack(spacing: 0) {
                        ListRow(l?.title ?? "A listing", subtitle: [l.flatMap { $0.category.isEmpty ? nil : $0.category }, l.flatMap { $0.area.isEmpty ? nil : $0.area }, accountAgo(r.createdAt)].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "),
                                onTap: l.map { x in { router.push(.listing(x.id)) } }, leading: { Avatar(systemImage: "checkmark.seal.fill", size: 40) })
                        BucksDivider()
                    }
                }
            } else if failed { Muted("Couldn't load your recommendations. Open this tab again.").padding(.horizontal, Gutter) }
            else { BucksLoader().frame(maxWidth: .infinity).padding(.top, 20) }
            SectionTitle("Reviews I gave").padding(.horizontal, Gutter).padding(.top, 18).padding(.bottom, 4)
            if let reviews {
                if reviews.isEmpty { Muted("After an order, visit or trip you can review it from its page.").padding(.horizontal, Gutter) }
                ForEach(Array(reviews.enumerated()), id: \.offset) { _, pair in
                    let (r, l) = pair
                    VStack(spacing: 0) {
                        ListRow(l?.title ?? "A listing", subtitle: [String(r.comment.prefix(70)), accountAgo(r.createdAt)].filter { !$0.isEmpty }.joined(separator: " · "),
                                onTap: l.map { x in { router.push(.listing(x.id)) } },
                                leading: {
                                    Image(systemName: r.vote > 0 ? "arrowshape.up.fill" : "arrowshape.down.fill").foregroundStyle(BucksColor.onSurface)
                                        .frame(width: 40, height: 40).accessibilityLabel(r.vote > 0 ? "Recommended" : "Not recommended")
                                })
                        BucksDivider()
                    }
                }
            }
        }
        .padding(.bottom, 12)
        .task(id: session.me?.id) { await load() }
    }

    private func load() async {
        guard let me = session.me?.id else { return }
        do { given = try await Backend.shared.accountRecommendationsIGave(me: me); failed = false } catch { failed = true }
        reviews = try? await Backend.shared.accountReviewsIWrote(me: me)
        if let l = try? await Backend.shared.accountMyListings(me: me) {
            mine = l
            if let c = try? await Backend.shared.accountRecommendationCounts(l.map(\.id)) { counts = Dictionary(uniqueKeysWithValues: l.map { ($0.id, c[$0.id] ?? 0) }) }
        }
    }
}
