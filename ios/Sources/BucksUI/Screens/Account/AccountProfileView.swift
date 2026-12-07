import SwiftUI
import BucksCore

/// The You tab: my own profile on the universal profile (`UniversalProfile`). Settings and the Bucks Pro menu on glass over the cover;
/// name with area and Bucks ID; stats (synced · posts · locals I recommended); Edit profile, Create a post and Share; then bio, the
/// synced and contacts links and "My pages"; tabs Feed · About · Media · Recommendations. Media also holds the files from my chats
/// (only I see this view). No person "% recommend": person trust is never computed (handoff §6a, B5).
struct AccountProfileView: View {
    @Environment(AppSession.self) private var session
    @Environment(Router.self) private var router
    let model: AccountModel
    /// Opens the Account tab's Settings page.
    var onSettings: () -> Void = {}
    /// Returns to the You hub screen.
    var onHub: (() -> Void)? = nil
    @State private var tab = "feed"
    @State private var posts: [PostRow]?
    @State private var failed = false
    @State private var votes: [String: Int] = [:]
    @State private var deleting: PostRow?
    @State private var recommended: Int?
    /// Phase 1b (B5): my own "% recommend", only when the server says `shown`.
    @State private var trust: PersonTrust?
    @State private var pickingType = false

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
        UniversalProfile(
            coverButtons: [ProfileCoverButton(systemImage: "gearshape", label: "Settings", action: onSettings)]
                + (onHub.map { [ProfileCoverButton(systemImage: "square.grid.2x2", label: "Bucks Pro hub", action: $0)] } ?? []),
            initials: initials(name), name: name,
            line: [area.isEmpty ? nil : area, session.me.map { "Bucks ID \(BucksIdCode.pretty($0.shortCode))" }].compactMap { $0 }.joined(separator: " · "),
            stats: [ProfileStat(value: "\(model.syncedCount)", label: "synced", go: { router.push(.sync) }),
                    ProfileStat(value: posts.map { "\($0.count)" } ?? "–", label: posts?.count == 1 ? "post" : "posts", go: { tab = "feed" }),
                    ProfileStat(value: recommended.map { "\($0)" } ?? "–", label: "locals I recommended", go: { tab = "recommendations" })]
                + (trust?.shown == true ? trust?.pct.map { [ProfileStat(value: "\($0)%", label: "recommend")] } ?? [] : []),
            actions: [ProfileAction(systemImage: "square.and.pencil", label: "Edit profile") { router.push(.editProfile) },
                      ProfileAction(systemImage: "plus", label: "Create a post") { router.push(.createPost) },
                      ProfileAction(systemImage: "square.and.arrow.up", label: "Share", share: shareText)],
            tabs: ProfileTabs.of(kind: "PERSON", hasProducts: false, hasServices: false, hasJobs: false), tab: $tab,
            extra: {
                VStack(alignment: .leading, spacing: BucksSpace.s) {
                    if !bio.isEmpty { Text(bio).glass(.body).foregroundStyle(BucksColor.onSurface).fixedSize(horizontal: false, vertical: true) }
                    Button { router.push(.contacts) } label: {
                        HStack(spacing: 4) { Image(systemName: "person.2").font(.system(size: 14)).accessibilityHidden(true); Text("Contacts").bucks(.labelLarge) }
                            .foregroundStyle(BucksColor.onSurfaceVariant).frame(minHeight: 44)
                    }.buttonStyle(.plain)
                    myPages.padding(.horizontal, -Gutter)
                }
            },
            content: { key in
                switch key {
                case "about": PersonAboutTab(name: name, area: area, bio: bio, code: session.me?.shortCode)
                case "media":
                    AccountMediaTab(posts: posts, failed: failed, emptyText: "Photos, videos and files you add to posts collect here.")
                    GlassSectionLabel("Files from your chats").padding(.horizontal, Gutter)
                    AccountFilesTab()
                case "recommendations": AccountRecommendationsTab()
                default: feedTab
                }
            })
        .task(id: session.me?.id) { await load() }
        .bucksConfirm(isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), title: "Delete this post?", confirmTitle: "Delete", destructive: true) {
            if let p = deleting { Task { await delete(p) } }
        }
        .sheet(isPresented: $pickingType) {
            PageTypePickerSheet(
                selected: nil,
                onPick: { t in
                    pickingType = false
                    router.push(.listingEdit(id: nil, kind: "BUSINESS", service: t.service, type: t.key))
                },
                onPickSkill: {
                    pickingType = false
                    router.push(.listingEdit(id: nil, kind: "SKILL", service: nil))
                },
                onDismiss: { pickingType = false }
            )
            .presentationDetents([.large]).presentationDragIndicator(.visible)
        }
    }

    private var shareText: String {
        "\(name) on Bucks" + (session.me.map { " · Bucks ID \($0.shortCode)" } ?? "") + (area.isEmpty ? "" : " · \(area)")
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
                        Button("Business or org") { pickingType = true }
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
        trust = await loadPersonTrust(me)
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
