import AVFoundation
import SwiftUI
import BucksCore

/*
 * Explore (the tab that was "For you"; ui/screens/ExploreScreen.kt): a search bar, a row of pills, and a page per pill.
 *   All       what the people I'm synced with recommend comes first ("Asha and 22 others recommended"), then public posts;
 *             shops and products they recommend ride in a row at the top.
 *   Videos    only videos, a wide frame then title, author and votes.     Images   only photos, as a grid.
 *   Files     only documents, as a list.                                  Places, Products   what my synced people recommend.
 * Anything opened goes full screen in one viewer that steps (swipe or the side arrows) to the next and previous piece of that page.
 */

private enum ExploreKind: String, CaseIterable {
    case all = "ALL", nearby = "NEARBY", video = "VIDEO", image = "IMAGE", file = "FILE", places = "PLACES", products = "PRODUCTS"
    var label: String { switch self { case .all: "All"; case .nearby: "Nearby"; case .video: "Videos"; case .image: "Images"; case .file: "Files"; case .places: "Places"; case .products: "Products" } }
    var icon: String { switch self { case .all: "sparkles"; case .nearby: "location"; case .video: "play.circle"; case .image: "photo"; case .file: "doc.text"; case .places: "storefront"; case .products: "bag" } }
    /// What the explore() call is asked for; Places and Products use the recommendations instead.
    var postKind: String { switch self { case .video, .image, .file: rawValue; default: "ALL" } }
    /// Nearby (Phase 1b, B3) exists only with the explore_v2 switch: no call today returns exactly those posts.
    @MainActor static var shown: [ExploreKind] { allCases.filter { $0 != .nearby || Features.shared.isOn(.exploreV2) } }
    var placeKind: String? { switch self { case .places: "LISTING"; case .products: "PRODUCT"; default: nil } }
}

private extension PostMediaItem {
    var isImage: Bool { !isVideo && (mime.hasPrefix("image/") || mime.isEmpty) }
    var isFile: Bool { !isVideo && !isImage }
}

/// A piece of content in the viewer's order: its post, which of the post's media it is, and the media.
private struct Flat: Identifiable { let post: FeedRow; let index: Int; let item: PostMediaItem; var id: String { item.path } }

private extension FeedRow {
    var items: [PostMediaItem] { postMediaItems(media) }
    func matches(_ k: ExploreKind) -> Bool {
        switch k { case .video: items.contains { $0.isVideo }; case .image: items.contains { $0.isImage }; case .file: items.contains { $0.isFile }; default: true }
    }
    func headline(_ fallback: String) -> String {
        body.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.first { !$0.isEmpty }.map { String($0.prefix(120)) } ?? fallback
    }
    var who: String { listingTitle ?? authorName }
}

struct ExploreScreen: View {
    @Environment(AppSession.self) private var session
    @Environment(Router.self) private var router
    @Environment(\.openBucksMenu) private var openMenu
    @Environment(\.openMedia) private var openMedia
    @State private var kind: ExploreKind = .all
    @State private var q = ""
    @State private var rows: [FeedRow]?
    @State private var loading = false
    @State private var places: [ForYouItem] = []
    @State private var commentsFor: String?
    @State private var viewing: Int?
    @State private var activeVideo: Flat?
    @State private var videoMinimized = false
    @State private var matchedPeople: [PersonHit] = []
    @State private var inviteGap: SearchGap?
    /// Phase 1b cold start (explore_v2 switch): pages near me that are popular and not mine or synced (popular_pages_near).
    @State private var popularPages: [PopularPage] = []
    /// People I said "Not now" to in the row below; kept on this phone only (ExplorePeople).
    @State private var notNow: Set<String> = []

    /// explore() returns the posts most recommended first (by how many of my synced people voted them up, then newest): the board's
    /// default order. Other sorts are Phase 1b and are not done on the phone.
    private var list: [FeedRow] { rows ?? [] }
    private var flat: [Flat] {
        list.flatMap { p in p.items.enumerated().map { Flat(post: p, index: $0.offset, item: $0.element) } }.filter {
            switch kind { case .video: $0.item.isVideo; case .image: $0.item.isImage; default: $0.item.isVideo || $0.item.isImage }
        }
    }
    private var shownPlaces: [ForYouItem] {
        let t = q.trimmingCharacters(in: .whitespaces)
        let hits = places.filter { (kind.placeKind == nil || $0.kind == kind.placeKind) && (t.isEmpty || $0.title.localizedCaseInsensitiveContains(t) || $0.subtitle.localizedCaseInsensitiveContains(t)) }
        // Most recommended first, as the posts are.
        return hits.enumerated().sorted { a, b in a.element.recommenders != b.element.recommenders ? a.element.recommenders > b.element.recommenders : a.offset < b.offset }.map(\.element)
    }

    /// People you may know (QA BUG-086): a row inside All for adults with fewer than 5 syncs; a failed read leaves it out.
    private var pymk: [PersonSuggestion] {
        ExplorePeople.pick(session.social.suggestions, viewerBand: session.ageBand, syncedIds: Set(session.social.synced.map(\.id)), dismissed: notNow)
    }
    private var showPeople: Bool { kind == .all && !searchingText && !pymk.isEmpty }

    private var showExpandedPlayer: Bool { activeVideo != nil && !videoMinimized && kind == .video }
    private var showMiniBar: Bool { activeVideo != nil && (videoMinimized || kind != .video) }

    var body: some View {
        ZStack(alignment: .bottom) {
            ContentColumn {
                VStack(spacing: 0) {
                    // Glass Explore (board "Explore"): large title with Inbox, the search capsule, then the kinds as one row of chips that
                    // scrolls sideways (Brief 5: they used to wrap onto two rows).
                    GlassHeader(large: "Explore", onPro: openMenu, proDot: session.listings.pendingCount > 0 || session.providerOnline) {
                        InboxButton()
                    }
                    searchField
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) { ForEach(ExploreKind.shown, id: \.self) { k in BucksChip(k.label, selected: kind == k, systemImage: k.icon) { kind = k } } }
                            .padding(.horizontal, Gutter).padding(.vertical, 6)
                    }
                    if loading && kind.placeKind == nil { ProgressView().progressViewStyle(.linear).tint(BucksColor.onSurface).padding(.horizontal, Gutter) }
                    if showExpandedPlayer, let av = activeVideo {
                        let livePost = rows?.first { $0.id == av.post.id } ?? av.post
                        ExplorePinnedPlayer(
                            post: livePost,
                            item: av.item,
                            onMinimize: { videoMinimized = true },
                            onClose: { activeVideo = nil; videoMinimized = false },
                            onFullscreen: {
                                if let idx = flat.firstIndex(where: { $0.item.path == av.item.path }) { viewing = idx }
                            },
                            onVote: { vote(livePost, $0) },
                            onComments: { commentsFor = livePost.id },
                            onPerson: { router.push(.person(livePost.authorId)) },
                            onListing: { router.push(.listing($0)) }
                        )
                    }
                    page.frame(maxHeight: .infinity, alignment: .top)
                }.frame(maxHeight: .infinity, alignment: .top)
            }
            if showMiniBar, let mv = activeVideo {
                miniPlayerBar(mv)
            }
        }
        .bucksBackground().bucksHideNavigationBar()
        .task(id: "\(session.me?.id ?? "")|\(kind.rawValue)|\(q)") { await load() }
        .task(id: session.me?.id) { if session.me != nil { places = (try? await Backend.shared.forYouNamed()) ?? [] } }
        .task { if !session.discover.topLoaded { session.discover.loadTop() } }
        .task(id: session.me?.id) {
            guard let me = session.me?.id else { return }
            notNow = ExplorePeople.dismissed(me: me)
            await session.social.refreshSuggestionsQuietly()
            await session.social.namesFor(session.social.suggestions.map(\.id))
        }
        .task(id: session.me?.id) {
            guard session.me != nil, session.locationGranted, Features.shared.isOn(.exploreV2) else { return }
            popularPages = (try? await Backend.shared.popularPagesNear(session.here)) ?? []
        }
        .sheet(item: Binding(get: { commentsFor.map(ExploreId.init) }, set: { commentsFor = $0?.id })) { b in CommentsSheet(postId: b.id) }
        .sheet(item: $inviteGap) { gap in ContextualInviteSheet(gap: gap) }
        .bucksFullScreenCover(isPresented: Binding(get: { viewing != nil }, set: { if !$0 { viewing = nil } })) {
            if let start = viewing, !flat.isEmpty { ExploreViewer(items: flat, start: min(start, flat.count - 1), votes: { id in list.first { $0.id == id } }, onVote: vote, onClose: { viewing = nil }) }
        }
    }

    private func miniPlayerBar(_ mv: Flat) -> some View {
        let title = mv.post.headline("Video by \(mv.post.who)")
        return Button {
            kind = .video
            videoMinimized = false
        } label: {
            HStack(spacing: 10) {
                Color.clear
                    .frame(width: 64, height: 38)
                    .background(LinearGradient(colors: [Color(hex: 0x2B1B4D), Color(hex: 0x0E0A18)], startPoint: .topLeading, endPoint: .bottomTrailing))
                    .overlay {
                        if !mv.item.poster.isEmpty { SignedImage(bucket: "posts", path: mv.item.poster) }
                        Image(systemName: "play.fill").font(.system(size: 13)).foregroundStyle(.white)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).bucks(.titleSmall).foregroundStyle(BucksColor.onSurface).lineLimit(1)
                    Muted(mv.post.who, maxLines: 1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Button { kind = .video; videoMinimized = false } label: {
                    Image(systemName: "chevron.up").font(.system(size: 14, weight: .semibold)).foregroundStyle(BucksColor.onSurface)
                        .frame(width: 36, height: 36).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityLabel("Expand video")
                Button { activeVideo = nil; videoMinimized = false } label: {
                    Image(systemName: "xmark").font(.system(size: 14, weight: .semibold)).foregroundStyle(BucksColor.onSurfaceVariant)
                        .frame(width: 36, height: 36).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityLabel("Close video")
            }
            .padding(.horizontal, 10).padding(.vertical, 8)
            .bucksGlass(.thick, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .padding(.horizontal, Gutter).padding(.bottom, 10)
        }
        .buttonStyle(.plain)
    }

    private var searchField: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").font(.system(size: 17, weight: .semibold)).foregroundStyle(BucksColor.onSurface)
            TextField("", text: Binding(get: { q }, set: { q = String($0.prefix(60)) }), prompt: Text("Products, businesses, people").foregroundStyle(BucksColor.glassMuted))
                .bucksFont(.bodyMedium).fontWeight(.medium).foregroundStyle(BucksColor.onSurface).tint(BucksColor.primary).submitLabel(.search)
            if !q.isEmpty {
                Button { q = "" } label: { Image(systemName: "xmark").font(.system(size: 12, weight: .bold)).foregroundStyle(BucksColor.onSurface).frame(width: 30, height: 30).background(Circle().fill(BucksColor.glassWash)).frame(width: 44, height: 44) }
                    .buttonStyle(.plain).accessibilityLabel("Clear")
            }
        }
        .padding(.leading, 16).padding(.trailing, 6).frame(minHeight: 52)
        .bucksGlass(.regular, in: Capsule(style: .continuous))
        .padding(.horizontal, Gutter).padding(.bottom, 6)
    }

    @ViewBuilder private var page: some View {
        let searching = !q.trimmingCharacters(in: .whitespaces).isEmpty
        let gap = SearchGapClassifier.classify(surface: "EXPLORE", area: session.hereLabel ?? session.me?.area)
        let empty = { (what: String) in
            ExploreEmpty(text: searching ? "Nothing found for “\(q.trimmingCharacters(in: .whitespaces))”" : what, searching: searching, inviteGap: gap, onFindPeople: { router.push(.sync) }, onInvite: { inviteGap = gap })
        }
        if let pk = kind.placeKind {
            if shownPlaces.isEmpty { empty(pk == "LISTING" ? "No places recommended by people you're synced with yet." : "No products recommended by people you're synced with yet.") }
            else { ScrollView { LazyVStack(spacing: 0) { ForEach(shownPlaces) { r in PlaceRow(item: r) { if let l = r.listingId { router.push(.listing(l)) } } } }.padding(.top, 8).padding(.bottom, showMiniBar ? 88 : 16) } }
        } else if rows == nil {
            Color.clear.frame(height: 1)
        } else {
            switch kind {
            case .video:
                if flat.isEmpty { empty("No videos to show yet.") } else {
                    let queue = showExpandedPlayer ? flat.filter { $0.item.path != activeVideo?.item.path } : flat
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            if showExpandedPlayer && !queue.isEmpty {
                                Text("Up next")
                                    .bucks(.titleMedium).fontWeight(.bold).foregroundStyle(BucksColor.onSurface)
                                    .padding(.horizontal, Gutter).padding(.bottom, 10)
                                    .accessibilityAddTraits(.isHeader)
                            }
                            ForEach(queue) { f in
                                VideoCard(
                                    post: f.post, item: f.item,
                                    onOpen: { activeVideo = f; videoMinimized = false },
                                    onVote: { vote(f.post, $0) },
                                    onPerson: { router.push(.person(f.post.authorId)) },
                                    onComments: { commentsFor = f.post.id }
                                )
                            }
                        }
                        .padding(.top, 10)
                        .padding(.bottom, showMiniBar ? 88 : 16)
                    }
                }
            case .image:
                if flat.isEmpty { empty("No photos to show yet.") } else {
                    ScrollView {
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: 3), spacing: 2) {
                            ForEach(Array(flat.enumerated()), id: \.element.id) { i, f in
                                Button { viewing = i } label: {
                                    Color.clear.aspectRatio(1, contentMode: .fit)
                                        .overlay { SignedImage(bucket: "posts", path: f.item.path) }.clipped()
                                        .overlay(alignment: .bottomLeading) { if f.post.recommenders > 0 { upCount(f.post.recommenders).padding(4) } }
                                }.buttonStyle(.plain).accessibilityLabel("View full screen")
                            }
                        }.padding(.horizontal, 2).padding(.top, 8).padding(.bottom, showMiniBar ? 88 : 16)
                    }
                }
            case .file:
                let files = list.flatMap { p in p.items.filter(\.isFile).map { (p, $0) } }
                if files.isEmpty { empty("No files to show yet.") } else {
                    ScrollView { LazyVStack(spacing: 0) { ForEach(files, id: \.1.path) { p, m in
                        let ext = String((m.path.split(separator: ".").last.map(String.init) ?? "").uppercased().prefix(5))
                        let name = p.headline("Shared by \(p.who)")
                        ListRow(name, subtitle: [ext.isEmpty ? nil : ext, p.who, feedAgo(p.createdAt)].compactMap { $0 }.joined(separator: " · "),
                                onTap: { openMedia?(.attachment(AttachmentRef(bucket: "posts", path: m.path, name: name, mime: m.mime))) },
                                leading: { Avatar(systemImage: m.mime == "application/pdf" ? "doc.richtext" : "doc", size: 44) },
                                trailing: { if p.recommenders > 0 { upCount(p.recommenders, dark: false) } })
                        BucksDivider()
                    } }.padding(.top, 8).padding(.bottom, showMiniBar ? 88 : 16) }
                }
            default:
                if list.isEmpty && shownPlaces.isEmpty && nearHits.isEmpty && !showPeople && !(searchingText && kind == .all) { empty("Public posts, and what the people you're synced with recommend, show up here.") } else {
                    ScrollView { LazyVStack(alignment: .leading, spacing: 0) {
                        if kind == .all && searchingText {
                            PeopleResults(query: q) { matchedPeople = $0 }.padding(.horizontal, Gutter).padding(.bottom, 6)
                        }
                        if kind == .nearby {
                            GlassSectionLabel("Near you · not from your syncs").padding(.horizontal, Gutter)
                        } else {
                            nearYou
                            popularPagesRow
                        }
                        if kind != .nearby && !shownPlaces.isEmpty {
                            Text("Recommended by people you know").bucks(.titleMedium).foregroundStyle(BucksColor.onSurface).padding(.horizontal, Gutter).padding(.top, 6).padding(.bottom, 8)
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 10) { ForEach(shownPlaces) { r in PlaceCard(item: r) { if let l = r.listingId { router.push(.listing(l)) } } } }.padding(.horizontal, Gutter)
                            }.padding(.bottom, 10)
                        }
                        if showPeople {
                            ExplorePeopleRow(people: pymk) { id in
                                if let me = session.me?.id { ExplorePeople.dismiss(id, me: me) }
                                notNow.insert(id)
                            }
                        }
                        if kind == .all && searchingText && list.isEmpty && shownPlaces.isEmpty && nearHits.isEmpty && matchedPeople.isEmpty {
                            empty("Public posts, and what the people you're synced with recommend, show up here.")
                        }
                        // Cold start (handoff §6b): posts no sync recommended come after the recommended ones (explore()'s order) under
                        // "Popular near you", so nothing pretends a sync recommended it.
                        let firstPopular = kind == .nearby ? nil : list.firstIndex { $0.recommenders == 0 }
                        ForEach(Array(list.enumerated()), id: \.element.id) { i, p in
                            if i == firstPopular {
                                VStack(alignment: .leading, spacing: 2) {
                                    GlassSectionLabel("Popular near you")
                                    if i == 0 { Muted("Nobody you sync with has recommended a post yet. These are public posts near you, most recommended first.") }
                                }
                                .padding(.horizontal, Gutter)
                            }
                            if p.recommenders > 0 { RecommendedBy(name: p.recommenderName, count: p.recommenders).padding(.horizontal, Gutter).padding(.top, 12) }
                            PostCard(post: p, onVote: { vote(p, $0) }, onComments: { commentsFor = p.id }, onDelete: {
                                Task {
                                    do { try await Backend.shared.deletePost(p.id); rows?.removeAll { $0.id == p.id } }
                                    catch { session.toast(friendlyError(error)) }
                                }
                            })
                        }
                    }.padding(.top, 8).padding(.bottom, showMiniBar ? 88 : 16) }
                }
            }
        }
    }

    /// "Near you · in minutes": live shops and pros nearby, best reviewed first (the same search the old Recommended tab used).
    private var nearHits: [SearchHit] { searchingText ? [] : Array(session.discover.top.prefix(10)) }
    private var searchingText: Bool { !q.trimmingCharacters(in: .whitespaces).isEmpty }
    @ViewBuilder private var nearYou: some View {
        if !nearHits.isEmpty {
            GlassSectionLabel("Near you · in minutes").padding(.horizontal, Gutter)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(nearHits) { h in
                        Button { router.push(.listing(h.id)) } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                ShimmerImage(url: Backend.shared.listingPhoto(h.photoUrl)).frame(width: 168, height: 112)
                                    .overlay { if h.photoUrl == nil { Text(initials(h.title)).bucks(.headlineSmall).foregroundStyle(BucksColor.onSurfaceVariant) } }
                                    .clipShape(RoundedRectangle(cornerRadius: BucksRadius.small, style: .continuous))
                                Text(h.title).bucks(.titleMedium).foregroundStyle(BucksColor.onSurface).lineLimit(2).padding(.top, 6)
                                Text([h.category, formatDistance(h.distanceM)].filter { !$0.isEmpty }.joined(separator: " · ")).bucks(.bodySmall).foregroundStyle(BucksColor.onSurfaceVariant).lineLimit(2)
                            }
                            .frame(width: 168, alignment: .leading).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain).accessibilityElement(children: .combine)
                    }
                }.padding(.horizontal, Gutter)
            }.padding(.bottom, 10)
        }
    }

    /// "Popular near you · not from your syncs": shown only when nobody I sync with recommends anything yet (cold start).
    @ViewBuilder private var popularPagesRow: some View {
        if !popularPages.isEmpty && !list.contains(where: { $0.recommenders > 0 }) && shownPlaces.isEmpty {
            GlassSectionLabel("Popular near you · not from your syncs").padding(.horizontal, Gutter)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(popularPages) { pg in
                        Button { router.push(.listing(pg.id)) } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(pg.title).font(.bucks(.labelLarge)).fontWeight(.heavy).foregroundStyle(BucksColor.onSurface).lineLimit(2)
                                Text([pg.category, formatDistance(pg.distanceM)].filter { !$0.isEmpty }.joined(separator: " · ")).font(.bucks(.labelMedium))
                                    .foregroundStyle(BucksColor.onSurfaceVariant).lineLimit(2)
                                TrustBadge(up: pg.trustUp, down: pg.trustDown, compact: true).padding(.top, 4)
                            }
                            .padding(12).frame(width: 190, alignment: .leading)
                            .background(RoundedRectangle(cornerRadius: BucksCorner.card, style: .continuous).fill(BucksColor.surface))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain).accessibilityElement(children: .combine)
                    }
                }.padding(.horizontal, Gutter)
            }.padding(.bottom, 10)
        }
    }

    private func upCount(_ n: Int, dark: Bool = true) -> some View {
        HStack(spacing: 2) { Image(systemName: "arrow.up").font(.system(size: 10, weight: .bold)); Text("\(n)").bucks(.labelSmall) }
            .foregroundStyle(dark ? .white : BucksColor.onSurface).padding(.horizontal, 6).padding(.vertical, 2)
            .background(Capsule().fill(dark ? Color.black.opacity(0.55) : BucksColor.surfaceVariant))
            .accessibilityLabel("Recommended by \(n)")
    }

    /// Posts for the chosen pill and the typed words, after a short pause while typing. The old list stays up until the new one arrives.
    private func load() async {
        guard session.me != nil else { return }
        if !q.trimmingCharacters(in: .whitespaces).isEmpty { try? await Task.sleep(nanoseconds: 350_000_000); if Task.isCancelled { return } }
        loading = true
        let k = kind
        let here: LatLng? = session.locationGranted ? session.here : nil
        var got: [FeedRow]
        if k == .nearby {
            // Posts near me from people and pages I don't sync with (explore_v2 NEARBY). Under-18s' posts never reach strangers here.
            got = (try? await Features.shared.fallback(.exploreV2, next: { try await Backend.shared.exploreV2(scope: "NEARBY", kind: "ALL", q: q, at: here) }, today: { [] })) ?? []
        } else {
            got = ((try? await Features.shared.fallback(.exploreV2,
                next: { try await Backend.shared.exploreV2(scope: "RECOMMENDED", kind: k.postKind, q: q, at: here) },
                today: { try await Backend.shared.explore(kind: k.postKind, q: q) })) ?? []).filter { $0.matches(k) }
            // Cold start (handoff §6b): nothing from my syncs, so add the most recommended posts near me, labelled as such.
            if Features.shared.isOn(.exploreV2), !got.contains(where: { $0.recommenders > 0 }), let here {
                let popular = ((try? await Backend.shared.exploreV2(scope: "POPULAR", kind: k.postKind, q: q, at: here)) ?? []).filter { $0.matches(k) }
                let known = Set(got.map(\.id))
                got += popular.filter { !known.contains($0.id) }
            }
        }
        if Task.isCancelled { return }
        rows = got; loading = false; viewing = nil
        // Brief 5: load the authors' pictures too, so Explore's cards show photos, not initials.
        await session.social.namesFor(got.map(\.authorId))
    }

    /// The arrow answers at once; the server call follows, and a failure puts the numbers back. Tapping my vote again takes it back.
    private func vote(_ p: FeedRow, _ v: Int) {
        guard let me = session.me?.id, let cur = rows?.first(where: { $0.id == p.id }) else { return }
        let prev = cur.myVote ?? 0, next = prev == v ? 0 : v
        shift(p.id, prev, next)
        Task { do { try await Backend.shared.vote(postId: p.id, me: me, vote: next) } catch { shift(p.id, next, prev); session.toast(friendlyError(error)) } }
    }
    private func shift(_ id: String, _ from: Int, _ to: Int) {
        guard let i = rows?.firstIndex(where: { $0.id == id }) else { return }
        rows?[i].myVote = to == 0 ? nil : to
        rows?[i].up += (to == 1 ? 1 : 0) - (from == 1 ? 1 : 0)
        rows?[i].down += (to == -1 ? 1 : 0) - (from == -1 ? 1 : 0)
    }
}

private struct ExploreId: Identifiable { let id: String }

/// "Asha and 22 others recommended": one of the people I'm synced with, by name, and how many more. Without a name, the count alone.
struct RecommendedBy: View {
    let name: String?; let count: Int
    var body: some View {
        let first = name?.trimmingCharacters(in: .whitespaces).split(separator: " ").first.map(String.init)
        let text: String = {
            guard let first, !first.isEmpty else { return count == 1 ? "Recommended by 1 person you're synced with" : "Recommended by \(count) people you're synced with" }
            if count == 1 { return "\(first) recommended" }
            return count - 1 == 1 ? "\(first) and 1 other recommended" : "\(first) and \(count - 1) others recommended"
        }()
        // Brief 5: the pill shows "↑ Zeenath" or "↑ Zeenath +2" so it is never clipped; the full sentence is what VoiceOver reads.
        if let short = FeedPolish.recommendPill(name: first, count: count) {
            HStack(spacing: 4) {
                Image(systemName: "arrow.up").font(.system(size: 12, weight: .bold)).foregroundStyle(BucksColor.primary)
                Text(short).bucks(.labelMedium).foregroundStyle(BucksColor.onPrimaryContainer).lineLimit(1).fixedSize()
            }
            .padding(.horizontal, 10).padding(.vertical, 5).background(Capsule().fill(BucksColor.primaryContainer.opacity(0.6)))
            .accessibilityElement(children: .ignore).accessibilityLabel(text)
        }
    }
}

/// In-place pinned 16:9 video stage inside Explore with compact actions and local shop CTA.
private struct ExplorePinnedPlayer: View {
    @Environment(AppSession.self) private var session
    let post: FeedRow, item: PostMediaItem
    let onMinimize: () -> Void, onClose: () -> Void, onFullscreen: () -> Void
    let onVote: (Int) -> Void, onComments: () -> Void, onPerson: () -> Void, onListing: (String) -> Void
    @State private var videoURL: URL?

    var body: some View {
        let lid = post.listingId ?? ""
        let hasPage = !lid.isEmpty
        let title = post.headline("Video by \(post.who)")
        VStack(alignment: .leading, spacing: 0) {
            ZStack(alignment: .topTrailing) {
                Color.clear
                    .aspectRatio(16 / 9, contentMode: .fit)
                    .frame(maxWidth: .infinity)
                    .background(Color.black)
                    .overlay {
                        if let videoURL {
                            MomentVideo(url: videoURL, paused: false, loop: false, showControls: true, onFullscreen: onFullscreen)
                        } else {
                            if !item.poster.isEmpty { SignedImage(bucket: "posts", path: item.poster) }
                            BucksLoader(color: .white)
                        }
                    }
                    .clipped()
                HStack(spacing: 6) {
                    Button(action: onMinimize) {
                        Image(systemName: "chevron.down").font(.system(size: 14, weight: .bold)).foregroundStyle(.white)
                            .frame(width: 34, height: 34).background(Circle().fill(.black.opacity(0.56)))
                    }.buttonStyle(.plain).accessibilityLabel("Minimize player")
                    Button(action: onClose) {
                        Image(systemName: "xmark").font(.system(size: 13, weight: .bold)).foregroundStyle(.white)
                            .frame(width: 34, height: 34).background(Circle().fill(.black.opacity(0.56)))
                    }.buttonStyle(.plain).accessibilityLabel("Close player")
                }
                .padding(8)
            }
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    Button {
                        if hasPage { onListing(lid) } else { onPerson() }
                    } label: {
                        Avatar(initials: initials(post.who.isEmpty ? "?" : post.who), size: 34, photoUrl: session.photos[post.authorId] ?? nil)
                    }.buttonStyle(.plain)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(title).bucks(.titleSmall).fontWeight(.bold).foregroundStyle(BucksColor.onSurface).lineLimit(2)
                        Muted([post.who, feedAgo(post.createdAt), post.area.isEmpty ? nil : post.area].compactMap { $0 }.joined(separator: " · "), maxLines: 1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        VotePill(my: post.myVote ?? 0, up: post.up, down: post.down, onVote: onVote)
                        SmallButton(post.comments > 0 ? "Comments (\(post.comments))" : "Comments", tonal: true, action: onComments)
                        BucksShareButton(target: { var t = ShareTarget.post(id: post.id, who: post.who, body: post.body, visibility: post.visibility); t.external = "\(title) · \(post.who)"; return t }()) {
                            Text("Share").font(.bucks(.labelMedium)).fontWeight(.bold).foregroundStyle(BucksColor.onSecondaryContainer)
                                .padding(.horizontal, 14).frame(minHeight: 38)
                                .background(Capsule().fill(BucksColor.secondaryContainer))
                        }.buttonStyle(.plain)
                        if hasPage {
                            Button { onListing(lid) } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: "storefront").font(.system(size: 13, weight: .semibold))
                                    Text("Open shop").font(.bucks(.labelLarge)).fontWeight(.bold)
                                }
                                .foregroundStyle(BucksColor.onPrimary)
                                .padding(.horizontal, 14).frame(minHeight: 38)
                                .background(Capsule().fill(BucksColor.primary))
                            }.buttonStyle(.plain)
                        }
                    }
                }
            }
            .padding(.horizontal, Gutter).padding(.vertical, 10)
            .background(BucksColor.surface)
            BucksDivider()
        }
        .task(id: item.path) {
            videoURL = nil
            videoURL = try? await Backend.shared.signedURL(bucket: "posts", path: item.path)
        }
    }
}

/// A video the way a video site lists it: 16:9 thumbnail (server poster JPEG, or cached extracted frame fallback), duration pill,
/// play mark, then who posted it, the first line, and the arrows.
private struct VideoCard: View {
    @Environment(AppSession.self) private var session
    @Environment(\.openListing) private var openListing
    let post: FeedRow, item: PostMediaItem
    let onOpen: () -> Void, onVote: (Int) -> Void, onPerson: () -> Void, onComments: () -> Void
    @State private var fallbackPoster: CGImage?
    @State private var duration: String?
    @State private var showRecommenders = false

    var body: some View {
        let hasPage = !(post.listingId?.isEmpty ?? true)
        VStack(alignment: .leading, spacing: 0) {
            Button(action: onOpen) {
                Color.clear
                    .aspectRatio(16 / 9, contentMode: .fit)
                    .frame(maxWidth: .infinity)
                    .background(LinearGradient(colors: [Color(hex: 0x2B1B4D), Color(hex: 0x0E0A18)], startPoint: .topLeading, endPoint: .bottomTrailing))
                    .overlay {
                        if !item.poster.isEmpty {
                            SignedImage(bucket: "posts", path: item.poster)
                        } else if let fallbackPoster {
                            Color.clear.overlay { Image(decorative: fallbackPoster, scale: 1).resizable().scaledToFill() }.clipped()
                        }
                    }
                    .overlay {
                        LinearGradient(colors: [.clear, .black.opacity(0.32)], startPoint: .center, endPoint: .bottom)
                        Image(systemName: "play.fill").font(.system(size: 26)).foregroundStyle(.white)
                            .frame(width: 56, height: 56).background(Circle().fill(.black.opacity(0.58)))
                            .overlay(Circle().strokeBorder(.white.opacity(0.22), lineWidth: 1))
                    }
                    .overlay(alignment: .bottomTrailing) {
                        if let duration {
                            Text(duration).bucks(.labelSmall).fontWeight(.bold).monospacedDigit().foregroundStyle(.white)
                                .padding(.horizontal, 8).padding(.vertical, 3)
                                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(.black.opacity(0.72)))
                                .padding(10)
                        }
                    }
                    .clipped()
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(duration.map { "Play video, \($0)" } ?? "Play video")
            .task(id: item.path) {
                if item.poster.isEmpty { await loadFallbackPoster() }
            }
            HStack(alignment: .top, spacing: 12) {
                Button {
                    if let lid = post.listingId, !lid.isEmpty { openListing?(lid) } else { onPerson() }
                } label: { Avatar(initials: initials(post.who.isEmpty ? "?" : post.who), size: 38, photoUrl: session.photos[post.authorId] ?? nil) }
                    .buttonStyle(.plain).accessibilityLabel("Open \(post.who)")
                VStack(alignment: .leading, spacing: 2) {
                    Button {
                        if let lid = post.listingId, !lid.isEmpty { openListing?(lid) } else { onPerson() }
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(post.headline("Video by \(post.who)")).font(.bucks(.titleSmall)).fontWeight(.semibold).foregroundStyle(BucksColor.onSurface).lineLimit(2).multilineTextAlignment(.leading)
                            Muted([post.who, feedAgo(post.createdAt), post.area.isEmpty ? nil : post.area].compactMap { $0 }.joined(separator: " · "), maxLines: 1)
                        }
                    }.buttonStyle(.plain)
                    if hasPage && !post.authorName.isEmpty {
                        Button(action: onPerson) {
                            Text("by \(post.authorName)").bucks(.labelSmall).foregroundStyle(BucksColor.primary)
                        }.buttonStyle(.plain).accessibilityHint("Opens \(post.authorName)'s profile")
                    }
                    if post.recommenders > 0 { RecommendedBy(name: post.recommenderName, count: post.recommenders).padding(.top, 4) }
                    RecommendersLink(up: post.up) { showRecommenders = true }
                }.frame(maxWidth: .infinity, alignment: .leading)
                .sheet(isPresented: $showRecommenders) { RecommendersSheet(postId: post.id, up: post.up, myVote: post.myVote ?? 0).presentationDetents([.medium, .large]).presentationDragIndicator(.visible) }
            }.padding(.horizontal, Gutter).padding(.top, 10)
            HStack(spacing: 0) {
                VotePill(my: post.myVote ?? 0, up: post.up, down: post.down, onVote: onVote)
                voteButton("bubble.left", "Comments", post.comments, BucksColor.onSurfaceVariant, action: onComments).padding(.leading, 6)
                Spacer(minLength: 0)
            }.padding(.horizontal, Gutter).padding(.top, 6)
        }.padding(.bottom, 20)
    }

    private func voteButton(_ icon: String, _ label: String, _ n: Int, _ color: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 2) { Image(systemName: icon).font(.system(size: 18, weight: .semibold)); Text(" \(n)").bucks(.labelLarge) }
                .foregroundStyle(color).padding(6).frame(minWidth: 48, minHeight: 44).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel("\(label), \(n)")
    }

    private func loadFallbackPoster() async {
        if let hit = VideoPosters.get(item.path) { fallbackPoster = hit.image; duration = hit.duration; return }
        if let disk = VideoPosters.readDisk(item.path) { fallbackPoster = disk; return }
        guard let url = try? await Backend.shared.signedURL(bucket: "posts", path: item.path) else { return }
        let asset = AVURLAsset(url: url)
        let gen = AVAssetImageGenerator(asset: asset)
        gen.appliesPreferredTrackTransform = true
        gen.maximumSize = CGSize(width: 640, height: 640)
        let seconds = (try? await asset.load(.duration)).map(CMTimeGetSeconds) ?? 0
        let at = CMTime(seconds: seconds > 1 ? 0.5 : 0, preferredTimescale: 600)
        let frame = try? await gen.image(at: at).image
        let length = seconds.isFinite && seconds > 0 ? VideoPosters.clock(seconds) : nil
        if Task.isCancelled { return }
        if let frame {
            VideoPosters.put(item.path, image: frame, duration: length)
            VideoPosters.writeDisk(item.path, image: frame)
        }
        fallbackPoster = frame
        duration = length
    }
}

/// A shop, pro or product my people recommend, as a card in the row at the top of Explore.
private struct PlaceCard: View {
    let item: ForYouItem; let onTap: () -> Void
    var body: some View {
        Button(action: onTap) {
            VStack(alignment: .leading, spacing: 0) {
                PlacePicture(item: item).frame(height: 118).frame(maxWidth: .infinity).clipped()
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title).bucks(.titleSmall).foregroundStyle(BucksColor.onSurface).lineLimit(2)
                    Muted(item.subtitle.isEmpty ? " " : item.subtitle, maxLines: 1)
                    RecommendedBy(name: item.recommenderName, count: item.recommenders).padding(.top, 6)
                }.padding(12)
            }
            .frame(width: 232).background(BucksColor.surfaceContainer)
            .clipShape(RoundedRectangle(cornerRadius: BucksRadius.large, style: .continuous))
        }.buttonStyle(.plain)
    }
}

private struct PlaceRow: View {
    let item: ForYouItem; let onTap: () -> Void
    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 14) {
                PlacePicture(item: item).frame(width: 64, height: 64).clipShape(RoundedRectangle(cornerRadius: BucksRadius.medium, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title).bucks(.titleSmall).foregroundStyle(BucksColor.onSurface).lineLimit(2)
                    if !item.subtitle.isEmpty { Muted(item.subtitle, maxLines: 1) }
                    RecommendedBy(name: item.recommenderName, count: item.recommenders).padding(.top, 4)
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.padding(.horizontal, Gutter).padding(.vertical, 10).contentShape(Rectangle())
        }.buttonStyle(.plain)
        BucksDivider()
    }
}

private struct PlacePicture: View {
    let item: ForYouItem
    var body: some View {
        Color.clear
            .background(BucksColor.primaryContainer)
            .overlay {
                Image(systemName: item.kind == "PRODUCT" ? "bag" : "storefront").font(.system(size: 30)).foregroundStyle(BucksColor.onPrimaryContainer)
            }
            .overlay {
                if let s = item.photoUrl, !s.isEmpty, let u = URL(string: s) {
                    CachedImage(url: u) { img in Color.clear.overlay { img.resizable().scaledToFill() }.clipped() } placeholder: { Color.clear }
                }
            }
            .clipped()
            .contentShape(Rectangle())
    }
}

private struct ExploreEmpty: View {
    let text: String; let searching: Bool; let inviteGap: SearchGap; let onFindPeople: () -> Void; let onInvite: () -> Void
    var body: some View {
        VStack(spacing: 4) {
            Image(systemName: searching ? "magnifyingglass" : "safari").font(.system(size: 36)).foregroundStyle(BucksColor.onSurfaceVariant)
            Text(searching ? text : "Nothing here yet").bucks(.titleMedium).foregroundStyle(BucksColor.onSurface).multilineTextAlignment(.center).padding(.top, 12)
            if !searching {
                Muted(text, align: .center)
                SmallButton("Find people to sync with", tonal: true, action: onFindPeople).padding(.top, 14)
            }
            SearchGapInviteCard(gap: inviteGap, showHeadline: false, onInvite: onInvite).padding(.top, 16)
        }.padding(.horizontal, 32).padding(.vertical, 32).frame(maxWidth: .infinity)
    }
}

/// Photos and videos of an Explore page full screen, stepping to the next and previous with a swipe or the side arrows; the arrows at the
/// foot vote on the post the current piece belongs to.
private struct ExploreViewer: View {
    let items: [Flat]
    let votes: (String) -> FeedRow?
    let onVote: (FeedRow, Int) -> Void
    let onClose: () -> Void
    @State private var i: Int
    @State private var zoomed = false

    init(items: [Flat], start: Int, votes: @escaping (String) -> FeedRow?, onVote: @escaping (FeedRow, Int) -> Void, onClose: @escaping () -> Void) {
        self.items = items; self.votes = votes; self.onVote = onVote; self.onClose = onClose; _i = State(initialValue: start)
    }

    var body: some View {
        let f = items[i]
        let post = votes(f.post.id) ?? f.post
        ZStack {
            AttachmentViewer(bucket: "posts", path: f.item.path, name: post.who, mime: f.item.isVideo ? "video/mp4" : (f.item.mime.isEmpty ? "image/jpeg" : f.item.mime),
                             embedded: true, onZoom: { zoomed = $0 }, onClose: onClose)
                .id(f.item.path)
            HStack {
                if i > 0 { stepButton("chevron.left", "Previous") { i -= 1 } }
                Spacer()
                if i < items.count - 1 { stepButton("chevron.right", "Next") { i += 1 } }
            }.padding(.horizontal, 8)
            VStack {
                Spacer()
                HStack(spacing: 18) {
                    Text(post.who).bucks(.titleSmall).foregroundStyle(.white).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                    voteButton("arrow.up", "Recommend", post.up, post.myVote == 1) { onVote(post, 1) }
                    voteButton("arrow.down", "Not recommended", post.down, post.myVote == -1) { onVote(post, -1) }
                }
                .padding(.horizontal, 16).padding(.vertical, 10).background(Color.black.opacity(0.45))
            }
        }
        .gesture(DragGesture(minimumDistance: 40).onEnded { v in
            guard !zoomed, abs(v.translation.width) > abs(v.translation.height) else { return }
            if v.translation.width < -60, i < items.count - 1 { i += 1 } else if v.translation.width > 60, i > 0 { i -= 1 }
        })
        .onChange(of: i) { _, _ in zoomed = false }
        // Swipe down to close, as in Photos; sideways still moves to the next post.
        .swipeToDismiss(enabled: !zoomed, onDismiss: onClose)
    }

    private func stepButton(_ icon: String, _ label: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: icon).font(.system(size: 20, weight: .semibold)).foregroundStyle(.white).frame(width: 44, height: 44).background(Circle().fill(.black.opacity(0.4))) }
            .buttonStyle(.plain).accessibilityLabel(label)
    }
    private func voteButton(_ icon: String, _ label: String, _ n: Int, _ on: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) { Image(systemName: icon).font(.system(size: 18, weight: .bold)); Text("\(n)").bucks(.labelLarge) }
                .foregroundStyle(on ? BucksColor.primary : .white).frame(minHeight: 44)
        }.buttonStyle(.plain).accessibilityLabel("\(label), \(n)")
    }
}
