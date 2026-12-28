import SwiftUI
import BucksCore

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
    @Environment(\.openMedia) private var openMedia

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
                            ListRow(name, subtitle: f.mime.isEmpty ? nil : f.mime, onTap: { openMedia?(.attachment(AttachmentRef(bucket: "posts", path: f.path, name: name, mime: f.mime))) },
                                    leading: { RowIcon(f.mime == "application/pdf" ? "doc.richtext" : "doc") })
                        }
                    }
                }
            }
        }
    }

    private func tile(_ path: String, _ mime: String) -> some View {
        let video = Self.isVideo(path, mime)
        return Button { openMedia?(.attachment(AttachmentRef(bucket: "posts", path: path, mime: video ? "video/mp4" : (mime.isEmpty ? "image/jpeg" : mime)))) } label: {
            Color.clear
                .aspectRatio(1, contentMode: .fit)
                .overlay {
                    if video {
                        ZStack { Color.black; Image(systemName: "play.fill").font(.system(size: 28)).foregroundStyle(.white) }
                    } else {
                        SignedImage(bucket: "posts", path: path)
                    }
                }
                .clipped()
                .clipShape(RoundedRectangle(cornerRadius: BucksRadius.small, style: .continuous))
                .contentShape(RoundedRectangle(cornerRadius: BucksRadius.small, style: .continuous))
        }.buttonStyle(.plain).accessibilityLabel(video ? "Video" : "Photo")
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
                                    Image(systemName: r.vote > 0 ? "arrow.up" : "arrow.down").font(.system(size: 16, weight: .bold)).foregroundStyle(BucksColor.onSurface)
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

/// Business Documents tab: onboarding documents (owner-only visibility toggles: Public / On request / Private)
/// plus the public/on-request documents visitors can view or request access to.
struct BusinessDocsTab: View {
    let listingId: String
    let isOwner: Bool
    @Environment(AppSession.self) private var session
    @State private var uploaded: [UploadedListingDoc] = []
    @State private var busyId: String?
    @State private var refreshTick = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if isOwner && !uploaded.isEmpty {
                SectionTitle("Uploaded during setup").padding(.horizontal, Gutter).padding(.top, 12)
                Muted("Choose who can view each business document on your profile. Everything stays private until you share it.")
                    .padding(.horizontal, Gutter)
                ForEach(uploaded) { doc in
                    BucksCard {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(alignment: .top, spacing: 10) {
                                RowIcon("doc.text")
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(doc.label).bucks(.titleSmall).foregroundStyle(BucksColor.onSurface)
                                    let meta = [doc.status.capitalized, doc.number.isEmpty ? nil : doc.number].compactMap { $0 }.joined(separator: " · ")
                                    Muted(meta, maxLines: 1)
                                }.frame(maxWidth: .infinity, alignment: .leading)
                            }
                            if doc.sensitive {
                                Muted("Personal ID / sensitive document — keep Private unless required.")
                                    .foregroundStyle(BucksColor.warn)
                            }
                            HStack(spacing: 8) {
                                visChip(doc, value: "PUBLIC", label: "Public")
                                visChip(doc, value: "ON_REQUEST", label: "On request")
                                visChip(doc, value: "PRIVATE", label: "Private")
                            }
                        }
                    }.padding(.horizontal, Gutter)
                }
            }
            ShowcaseDocsList(listingId: listingId, refreshTick: refreshTick)
        }
        .task(id: "\(listingId)-\(isOwner)-\(refreshTick)") {
            guard isOwner else { return }
            uploaded = (try? await Backend.shared.myListingUploadedDocs(listingId: listingId)) ?? []
        }
    }

    private func visChip(_ doc: UploadedListingDoc, value: String, label: String) -> some View {
        let on = doc.visibility == value
        return BucksChip(label, selected: on) {
            guard busyId == nil, !on else { return }
            busyId = doc.id
            Task {
                defer { busyId = nil }
                do {
                    try await Backend.shared.publishListingDoc(listingDocId: doc.id, visibility: value)
                    refreshTick += 1
                    session.toast(value == "PUBLIC" ? "Now public on your profile." : (value == "ON_REQUEST" ? "Set to view on request." : "Hidden (private)."))
                } catch {
                    session.toast(friendlyError(error))
                }
            }
        }
    }
}

/// Public/shared showcase documents for a business or skill page's Documents/Files tab (matches Android ShowcaseDocsSection).
struct ShowcaseDocsList: View {
    let listingId: String
    var refreshTick: Int = 0
    @Environment(\.openMedia) private var openMedia
    @Environment(AppSession.self) private var session
    @State private var docs: [ShowcaseDoc]?
    @State private var failed = false
    @State private var requestingId: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let docs, !docs.isEmpty {
                SectionTitle("Documents").padding(.horizontal, Gutter).padding(.top, 12)
                ForEach(docs) { d in
                    BucksCard(onTap: d.canOpen ? { openDoc(d) } : nil) {
                        HStack(spacing: 12) {
                            RowIcon(d.isPdf ? "doc.richtext" : "doc.text")
                            VStack(alignment: .leading, spacing: 2) {
                                Text(d.title).bucks(.titleSmall).foregroundStyle(BucksColor.onSurface)
                                let vis = d.visibility == "PUBLIC" ? "Public" : (d.visibility == "PRIVATE" ? "Private" : "On request")
                                let meta = [vis, d.issuer.isEmpty ? nil : d.issuer, d.number.isEmpty ? nil : d.number, d.bucksChecked ? "Checked by Bucks" : nil].compactMap { $0 }.joined(separator: " · ")
                                if !meta.isEmpty { Muted(meta, maxLines: 2) }
                            }.frame(maxWidth: .infinity, alignment: .leading)
                            if d.canOpen {
                                Image(systemName: "chevron.right").foregroundStyle(BucksColor.onSurfaceVariant)
                            } else if d.visibility == "ON_REQUEST" {
                                SmallButton(requestingId == d.id ? "Sending…" : "Request", tonal: true, enabled: requestingId == nil) {
                                    requestAccess(d)
                                }
                            } else {
                                Image(systemName: "lock").foregroundStyle(BucksColor.onSurfaceVariant).accessibilityLabel("Locked")
                            }
                        }
                    }.padding(.horizontal, Gutter)
                }
            } else if failed {
                Muted("Couldn't load documents right now.").padding(.horizontal, Gutter).padding(.top, 12)
            } else if docs != nil {
                Muted("No public or requestable documents shared yet.").padding(.horizontal, Gutter).padding(.top, 12)
            }
        }
        .task(id: "\(listingId)-\(refreshTick)") {
            do { docs = try await Backend.shared.showcaseDocs(listingId: listingId); failed = false }
            catch { failed = true }
        }
    }

    private func requestAccess(_ d: ShowcaseDoc) {
        requestingId = d.id
        Task {
            defer { requestingId = nil }
            do {
                let st = try await Backend.shared.requestDocAccess(docId: d.id)
                session.toast(st == "APPROVED" ? "Access granted — tap to view." : "Access request sent to the business.")
                docs = try? await Backend.shared.showcaseDocs(listingId: listingId)
            } catch {
                session.toast(friendlyError(error))
            }
        }
    }

    private func openDoc(_ d: ShowcaseDoc) {
        Task {
            do {
                let opened = try await Backend.shared.openShowcaseDoc(docId: d.id)
                let name = opened.title.isEmpty ? d.title : opened.title
                openMedia?(.attachment(AttachmentRef(bucket: "docs", path: opened.path, name: name, mime: opened.mime.isEmpty ? d.mime : opened.mime)))
            } catch {
                session.toast(friendlyError(error))
            }
        }
    }
}
