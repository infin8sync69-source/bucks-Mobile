import SwiftUI
import BucksCore

/// The You tab (design board "You tab = public social profile"): my public profile, restyled in glass. A neutral cover band with the
/// Settings and Bucks Pro menu buttons on clear glass, the avatar, Edit profile and Share, name, area and bio, a stats strip, "My pages"
/// (my business and skill pages, plus New), Create a post, then the Feed / Media / Files / Recommended tabs with ±1 votes on posts.
/// The person's own trust line is left out: iOS has no read of `profile_votes` totals, and Phase 1 adds no server calls.
struct AccountProfileView: View {
    @Environment(AppSession.self) private var session
    @Environment(Router.self) private var router
    @Environment(\.openBucksMenu) private var openMenu
    let model: AccountModel
    /// Opens the Account tab's Settings page.
    var onSettings: () -> Void = {}
    @State private var tab = 0
    @State private var posts: [PostRow]?
    @State private var failed = false
    @State private var votes: [String: Int] = [:]
    @State private var deleting: PostRow?
    @State private var recommended: Int?

    private var name: String { session.me.flatMap { $0.name.isEmpty ? nil : $0.name } ?? session.user?.name ?? "" }
    private var area: String { session.me.flatMap { $0.area.isEmpty ? nil : $0.area } ?? session.user?.area ?? "" }
    private var bio: String { session.me.flatMap { $0.bio.isEmpty ? nil : $0.bio } ?? session.user?.bio ?? "" }
    /// My business and skill pages, live ones first.
    private var pages: [ListingRow] {
        session.listings.listings.filter { $0.kind == "BUSINESS" || $0.kind == "SKILL" }.sorted { a, b in
            if (a.status == "LIVE") != (b.status == "LIVE") { return a.status == "LIVE" }
            return a.title.lowercased() < b.title.lowercased()
        }
    }

    var body: some View {
        ContentColumn {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    AccountProfileCover(initials: initials(name))
                    header
                    stats.padding(.horizontal, Gutter).padding(.top, BucksSpace.m)
                    myPages.padding(.top, BucksSpace.m)
                    composer
                    tabRow
                    switch tab {
                    case 0: feedTab
                    case 1: AccountMediaTab(posts: posts, failed: failed)
                    case 2: AccountFilesTab()
                    default: AccountRecommendationsTab()
                    }
                    Spacer(minLength: 24)
                }
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .background(BucksColor.surfaceVariant.ignoresSafeArea())
        .overlay(alignment: .topTrailing) {
            // Board: Settings and the Bucks Pro menu float over the cover on glass. Messages and alerts live in Inbox (Home).
            HStack(spacing: BucksSpace.s) {
                GlassIconButton("gearshape", label: "Settings", action: onSettings)
                GlassIconButton("line.3.horizontal", label: "Bucks Pro menu", action: openMenu)
            }
            .padding(.trailing, Gutter).padding(.top, BucksSpace.s)
        }
        .task(id: session.me?.id) { await load() }
        .bucksConfirm(isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), title: "Delete this post?", confirmTitle: "Delete", destructive: true) {
            if let p = deleting { Task { await delete(p) } }
        }
    }

    // MARK: header

    private var header: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: BucksSpace.s) {
                Spacer(minLength: 0)
                Button { router.push(.editProfile) } label: {
                    Text("Edit profile").font(.bucks(.labelLarge)).fontWeight(.bold).foregroundStyle(BucksColor.onSurface)
                        .padding(.horizontal, 14).frame(minHeight: 44)
                        .background(Capsule().fill(BucksColor.surface)).overlay(Capsule().strokeBorder(BucksColor.outlineVariant, lineWidth: 1))
                        .contentShape(Capsule())
                }.buttonStyle(.plain)
                ShareLink(item: shareText) {
                    Image(systemName: "square.and.arrow.up").font(.system(size: 16, weight: .medium)).foregroundStyle(BucksColor.onSurface)
                        .frame(width: 44, height: 44)
                        .background(Circle().fill(BucksColor.surface)).overlay(Circle().strokeBorder(BucksColor.outlineVariant, lineWidth: 1))
                        .contentShape(Circle())
                }.buttonStyle(.plain).accessibilityLabel("Share profile")
            }
            .padding(.top, -48)
            Text(name).glass(.section).foregroundStyle(BucksColor.onSurface).padding(.top, BucksSpace.s).accessibilityAddTraits(.isHeader)
            Muted([area.isEmpty ? nil : area, session.me.map { "Bucks ID \($0.shortCode)" }].compactMap { $0 }.joined(separator: " · "), maxLines: 2)
            if !bio.isEmpty { Text(bio).glass(.body).foregroundStyle(BucksColor.onSurface).padding(.top, 6).fixedSize(horizontal: false, vertical: true) }
            HStack(spacing: 16) {
                Button { router.push(.sync) } label: {
                    HStack(alignment: .lastTextBaseline, spacing: 0) { Text("\(model.syncedCount)").bucks(.titleSmall).foregroundStyle(BucksColor.onSurface); Muted(" synced") }
                        .frame(minHeight: 44)
                }.buttonStyle(.plain)
                Button { router.push(.contacts) } label: {
                    HStack(spacing: 4) { Image(systemName: "person.2").font(.system(size: 14)).accessibilityHidden(true); Text("Contacts").bucks(.labelLarge) }
                        .foregroundStyle(BucksColor.onSurfaceVariant).frame(minHeight: 44)
                }.buttonStyle(.plain)
            }
        }
        .padding(.horizontal, Gutter)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var shareText: String {
        "\(name) on Bucks" + (session.me.map { " · Bucks ID \($0.shortCode)" } ?? "") + (area.isEmpty ? "" : " · \(area)")
    }

    /// Posts and the locals I recommended in person. No "% recommend" for the person: see the type's note.
    private var stats: some View {
        HStack(spacing: 0) {
            stat(posts.map { "\($0.count)" } ?? "–", posts?.count == 1 ? "post" : "posts")
            Rectangle().fill(BucksColor.outlineVariant).frame(width: 1).padding(.vertical, 4)
            stat(recommended.map { "\($0)" } ?? "–", "locals I recommended")
        }
        .padding(.vertical, 12).padding(.horizontal, 6)
        .background(RoundedRectangle(cornerRadius: BucksCorner.card, style: .continuous).fill(BucksColor.surface))
    }

    private func stat(_ value: String, _ label: String) -> some View {
        VStack(spacing: 2) {
            Text(value).glass(.bodyStrong).foregroundStyle(BucksColor.onSurface).monospacedDigit()
            Text(label).glass(.caption).foregroundStyle(BucksColor.onSurfaceVariant).multilineTextAlignment(.center).lineLimit(2)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    /// "My pages": my business and skill pages as they look to others, then New (business, skill, space or vehicle).
    private var myPages: some View {
        VStack(alignment: .leading, spacing: 6) {
            GlassSectionLabel("My pages").padding(.horizontal, Gutter)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: BucksSpace.s) {
                    ForEach(pages) { l in
                        Button { router.push(.listing(l.id)) } label: {
                            HStack(spacing: 8) {
                                Text(initials(l.title).isEmpty ? "?" : initials(l.title)).font(.bucks(.labelSmall)).fontWeight(.heavy).foregroundStyle(BucksColor.onSurface)
                                    .frame(width: 28, height: 28)
                                    .background(RoundedRectangle(cornerRadius: l.kind == "BUSINESS" ? 8 : 14, style: .continuous).fill(BucksColor.surfaceVariant))
                                    .accessibilityHidden(true)
                                Text(l.title).font(.bucks(.labelLarge)).fontWeight(.bold).foregroundStyle(BucksColor.onSurface).lineLimit(1)
                                if l.status != "LIVE" { Text("not live").glass(.caption).foregroundStyle(BucksColor.onSurfaceVariant) }
                            }
                            .padding(.leading, 6).padding(.trailing, 12).frame(minHeight: 44)
                            .background(Capsule().fill(BucksColor.surface)).overlay(Capsule().strokeBorder(BucksColor.outlineVariant, lineWidth: 1))
                            .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("\(l.title), \(Studio.kindLabel(l.kind))\(l.status == "LIVE" ? "" : ", not live yet")")
                    }
                    Menu {
                        Button("Business page") { router.push(.listingEdit(id: nil, kind: "BUSINESS", service: nil)) }
                        Button("Skill page") { router.push(.listingEdit(id: nil, kind: "SKILL", service: nil)) }
                        Button("List a space") { router.push(.listingEdit(id: nil, kind: "ASSET", service: "PROPERTIES")) }
                        Button("Add a vehicle") { router.push(.vehicles) }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "plus").font(.system(size: 14, weight: .bold)).accessibilityHidden(true)
                            Text("New").font(.bucks(.labelLarge)).fontWeight(.bold)
                        }
                        .foregroundStyle(BucksColor.onSurface).padding(.horizontal, 12).frame(minHeight: 44)
                        .background(Capsule().fill(BucksColor.surface)).overlay(Capsule().strokeBorder(BucksColor.outlineVariant, lineWidth: 1))
                        .contentShape(Capsule())
                    }
                    .accessibilityLabel("New page")
                }
                .padding(.horizontal, Gutter)
            }
        }
    }

    private var composer: some View {
        Button { router.push(.createPost) } label: {
            HStack(spacing: 10) {
                Avatar(initials: initials(name), size: 36)
                Text("Create a post").glass(.body).foregroundStyle(BucksColor.onSurfaceVariant).frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "plus").font(.system(size: 18, weight: .medium)).foregroundStyle(BucksColor.onSurface).accessibilityHidden(true)
            }
            .padding(.horizontal, 12).frame(minHeight: 56)
            .background(RoundedRectangle(cornerRadius: BucksCorner.card, style: .continuous).fill(BucksColor.surface))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Create a post")
        .padding(.horizontal, Gutter).padding(.vertical, BucksSpace.m)
    }

    /// Feed · Media · Files · Recommended: ink text and an ink underline on the open one (never colour alone: it is also heavier).
    private var tabRow: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                ForEach(Array(["Feed", "Media", "Files", "Recommended"].enumerated()), id: \.offset) { i, l in
                    Button { tab = i } label: {
                        VStack(spacing: 0) {
                            Text(l).font(.bucks(.labelLarge)).fontWeight(tab == i ? .heavy : .semibold).lineLimit(1).minimumScaleFactor(0.8)
                                .foregroundStyle(tab == i ? BucksColor.onSurface : BucksColor.onSurfaceVariant)
                                .frame(maxWidth: .infinity, minHeight: 44)
                            Rectangle().fill(tab == i ? BucksColor.onSurface : .clear).frame(height: 2)
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityAddTraits(tab == i ? .isSelected : [])
                }
            }
            BucksDivider()
        }
        .padding(.horizontal, Gutter)
    }

    // MARK: feed

    @ViewBuilder private var feedTab: some View {
        if let posts {
            if session.me != nil, posts.isEmpty {
                StateView(icon: "square.and.pencil", title: "No posts yet",
                          message: "Share a recommendation, a deal or a question. People nearby see it in their Feed.",
                          primary: (title: "Create a post", action: { router.push(.createPost) }))
                    .padding(.horizontal, Gutter).padding(.top, BucksSpace.m)
            }
            VStack(spacing: BucksSpace.s) {
                ForEach(posts) { p in
                    AccountPostCard(post: p, name: name, myVote: votes[p.id] ?? 0, onVote: { v in Task { await vote(p, v) } },
                                    onComments: { router.push(.post(p.id)) }, onDelete: { deleting = p })
                }
            }
            .padding(.horizontal, Gutter).padding(.top, BucksSpace.m)
        } else if failed {
            LoadError("Check your connection and try again.", title: "Couldn't load your posts") { Task { await load() } }
                .padding(Gutter)
        } else {
            VStack(spacing: BucksSpace.s) { ForEach(0..<2, id: \.self) { _ in SkeletonBox(radius: BucksCorner.card).frame(height: 120) } }
                .padding(Gutter).accessibilityElement(children: .ignore).accessibilityLabel("Loading your posts")
        }
    }

    private func load() async {
        guard let me = session.me?.id else { return }
        session.listings.refresh()
        await model.loadSynced()
        do {
            let rows = try await Backend.shared.accountMyPosts(me: me)
            posts = rows; failed = false
            votes = (try? await Backend.shared.accountMyVotes(me: me, postIds: rows.map(\.id))) ?? [:]
        } catch { if posts == nil { failed = true } }
        if let given = try? await Backend.shared.accountRecommendationsIGave(me: me) { recommended = given.count }
    }

    private func vote(_ p: PostRow, _ v: Int) async {
        guard let me = session.me?.id, let i = posts?.firstIndex(where: { $0.id == p.id }) else { return }
        let prev = votes[p.id] ?? 0, next = prev == v ? 0 : v
        do {
            try await Backend.shared.accountVote(postId: p.id, me: me, vote: next)
            votes[p.id] = next
            posts?[i].up += (next == 1 ? 1 : 0) - (prev == 1 ? 1 : 0)
            posts?[i].down += (next == -1 ? 1 : 0) - (prev == -1 ? 1 : 0)
        } catch { session.toast(friendlyError(error)) }
    }

    private func delete(_ p: PostRow) async {
        do { try await Backend.shared.accountDeletePost(p.id); posts?.removeAll { $0.id == p.id } }
        catch { session.toast(friendlyError(error)) }
    }
}

/// One of my posts: time, text, photos, votes, comments, share and (long-press or menu) delete.
private struct AccountPostCard: View {
    let post: PostRow, name: String, myVote: Int
    let onVote: (Int) -> Void, onComments: () -> Void, onDelete: () -> Void

    private var shareText: String { "\(name) on Bucks: \(post.body)" }

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 10) {
                    Avatar(initials: initials(name), size: 40)
                    VStack(alignment: .leading, spacing: 0) {
                        HStack(spacing: 0) { Text(name).bucks(.titleMedium).foregroundStyle(BucksColor.onSurface); Muted("  ·  You") }
                        Muted([accountAgo(post.createdAt), post.visibility == "SYNCED" ? "Synced only" : post.visibility == "PUBLIC" ? "Public" : nil].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    Menu { Button("Delete post", role: .destructive, action: onDelete) } label: {
                        Image(systemName: "ellipsis").foregroundStyle(BucksColor.onSurfaceVariant).frame(width: 44, height: 44)
                    }.accessibilityLabel("More")
                }
                if !post.body.isEmpty { Text(post.body).bucks(.bodyMedium).foregroundStyle(BucksColor.onSurface).padding(.top, 10) }
                let paths = post.media.compactMap { $0["path"]?.string }.filter { !$0.isEmpty }
                if !paths.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(paths, id: \.self) { path in
                                let mime = post.media.first { $0["path"]?.string == path }?["mime"]?.string ?? ""
                                if mime.hasPrefix("video/") || path.lowercased().hasSuffix(".mp4") {
                                    ZStack { Color.black; Image(systemName: "play.fill").foregroundStyle(.white) }
                                        .frame(width: 140, height: 140).clipShape(RoundedRectangle(cornerRadius: BucksRadius.small, style: .continuous))
                                } else {
                                    SignedImage(bucket: "posts", path: path).frame(width: 140, height: 140).clipShape(RoundedRectangle(cornerRadius: BucksRadius.small, style: .continuous))
                                }
                            }
                        }
                    }.padding(.top, 8)
                }
                HStack(spacing: 0) {
                    VotePill(my: myVote, up: post.up, down: post.down, onVote: onVote)
                    Spacer()
                    Button(action: onComments) {
                        HStack(spacing: 4) { Image(systemName: "bubble.left").font(.system(size: 16)); Text(" \(post.comments)").bucks(.labelLarge) }
                            .foregroundStyle(BucksColor.onSurfaceVariant).padding(6).frame(minHeight: 44)
                    }.buttonStyle(.plain).accessibilityLabel("Comments")
                    ShareLink(item: shareText) { Image(systemName: "square.and.arrow.up").font(.system(size: 17)).foregroundStyle(BucksColor.onSurfaceVariant).frame(width: 44, height: 44) }
                        .accessibilityLabel("Share")
                }.padding(.top, 8)
            }.padding(14)
        }
        .background(RoundedRectangle(cornerRadius: BucksCorner.card, style: .continuous).fill(BucksColor.surface))
        .contextMenu { Button("Delete post", role: .destructive, action: onDelete) }
    }
}
