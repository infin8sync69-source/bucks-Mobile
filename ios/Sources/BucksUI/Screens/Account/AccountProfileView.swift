import SwiftUI
import BucksCore

/// The You tab: my own profile on the universal profile (`UniversalProfile`). Settings and the Bucks Pro menu on glass over the cover;
/// name with area and Bucks ID; stats (Syncs · Contacts: each opens its list, Contacts being the phonebook on this phone); Edit
/// profile, Create a post and Share; then bio and "My pages"; tabs Feed · About · Media · Files · Recommendations. Files also holds the files from my
/// chats (only I see this view). No person "% recommend": person trust is never computed (handoff §6a, B5).
struct AccountProfileView: View {
    @Environment(AppSession.self) private var session
    @Environment(Router.self) private var router
    let model: AccountModel
    /// Opens the Account tab's Settings page.
    var onSettings: () -> Void = {}
    /// Returns to the You hub screen.
    var onHub: (() -> Void)? = nil
    @State private var tab = PreviewHooks.profileTab ?? "feed"
    @State private var posts: [PostRow]?
    @State private var failed = false
    @State private var votes: [String: Int] = [:]
    @State private var deleting: PostRow?
    /// How many people are in the phonebook (read on this phone, never uploaded); nil until it's read or when contacts aren't allowed.
    @State private var contactCount: Int?
    /// Phase 1b (B5): my own "% recommend", only when the server says `shown`.
    @State private var trust: PersonTrust?
    @State private var pickingType = false
    /// Changing my profile photo or cover (QA BUG-038): which one, the picker or camera, and whether an upload is running.
    @State private var mediaSlot: ProfileMediaSlot?
    /// The slot the open picker or camera is for; kept apart from mediaSlot, which the dialog clears as it closes.
    @State private var target: ProfileMediaSlot = .photo
    @State private var choosingPhoto = false
    @State private var takingPhoto = false
    @State private var mediaBusy = false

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

    /// The inbox on my cover, beside Settings: the same behaviour as InboxButton on the other tabs.
    private var inboxCover: ProfileCoverButton {
        let chats = session.chat.unread, alerts = session.chat.notesUnread, total = chats + alerts
        return ProfileCoverButton(systemImage: "tray", label: total > 0 ? "Inbox, \(total) new" : "Inbox", dot: total > 0) {
            router.push(chats == 0 && alerts > 0 ? .notifications : .messages)
        }
    }

    var body: some View {
        UniversalProfile(
            coverPhoto: session.me?.coverUrl.flatMap { URL(string: $0) },
            coverButtons: [ProfileCoverButton(systemImage: "gearshape", label: "Settings", action: onSettings), inboxCover],
            initials: initials(name), photo: session.me?.photoUrl.flatMap { URL(string: $0) }, name: name,
            line: [area.isEmpty ? nil : area, session.me.map { "Bucks ID \(BucksIdCode.pretty($0.shortCode))" }].compactMap { $0 }.joined(separator: " · "),
            stats: [ProfileStat(value: "\(model.syncedCount)", label: model.syncedCount == 1 ? "Sync" : "Syncs", go: { router.push(.sync) })]
                + (posts.map { [ProfileStat(value: "\($0.count)", label: $0.count == 1 ? "post" : "posts", go: { tab = "feed" })] } ?? [])
                + [ProfileStat(value: contactCount.map { "\($0)" } ?? "Add", label: "Contacts", go: { router.push(.contacts) })]
                + (trust?.shown == true ? trust?.pct.map { [ProfileStat(value: "\($0)%", label: "recommend")] } ?? [] : []),
            actions: [],
            tabs: ProfileTabs.of(kind: "PERSON", hasProducts: false, hasServices: false, hasJobs: false), tab: $tab,
            onEditPhoto: session.me == nil || mediaBusy ? nil : { mediaSlot = .photo }, onEditCover: session.me == nil || mediaBusy ? nil : { mediaSlot = .cover },
            hasMoments: session.me.map { me in session.feed.tray.contains { $0.authorId == me.id } } ?? false,
            onOpenMoments: session.me.map { me in { router.push(.moments(me.id)) } },
            bottomEnd: {
                HStack(spacing: 8) {
                    Button { router.push(.editProfile) } label: {
                        Text("Edit profile")
                            .font(.bucks(.bodyMedium)).fontWeight(.bold)
                            .foregroundStyle(BucksColor.onSurface)
                            .padding(.horizontal, 16).frame(minHeight: 44)
                            .background(Capsule().fill(BucksColor.surface))
                            .overlay(Capsule().strokeBorder(BucksColor.outline, lineWidth: 1))
                            .contentShape(Capsule())
                    }.buttonStyle(.plain)
                    ShareLink(item: shareText) {
                        Image(systemName: "square.and.arrow.up")
                            .font(.system(size: 17, weight: .medium))
                            .foregroundStyle(BucksColor.onSurface)
                            .frame(width: 44, height: 44)
                            .background(Circle().fill(BucksColor.surface))
                            .overlay(Circle().strokeBorder(BucksColor.outline, lineWidth: 1))
                            .contentShape(Circle())
                    }.accessibilityLabel("Share profile")
                }
            },
            extra: {
                VStack(alignment: .leading, spacing: BucksSpace.s) {
                    if !bio.isEmpty { Text(bio).glass(.body).foregroundStyle(BucksColor.onSurface).fixedSize(horizontal: false, vertical: true) }
                    // Composer bar right below bio; business/Pro pages live under the top-left Bucks Pro hub.
                    HStack(spacing: 10) {
                        Avatar(initials: initials(name), size: 40, photoUrl: session.me?.photoUrl)
                        Button { router.push(.createPost) } label: {
                            HStack {
                                Muted("Share a post, question, or recommendation…", maxLines: 2)
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 14).frame(maxWidth: .infinity, minHeight: 44)
                            .background(Capsule().fill(BucksColor.surface))
                            .overlay(Capsule().strokeBorder(BucksColor.outline, lineWidth: 1))
                            .contentShape(Capsule())
                        }.buttonStyle(.plain).accessibilityLabel("Create a post")
                        Button { router.push(.createPost) } label: {
                            Image(systemName: "plus").font(.system(size: 19, weight: .semibold)).foregroundStyle(BucksColor.onSurface)
                                .frame(width: 44, height: 44).contentShape(Rectangle())
                        }.buttonStyle(.plain).accessibilityLabel("New post")
                    }
                    .padding(.top, 2)
                }
            },
            content: { key in
                switch key {
                case "about":
                    VStack(alignment: .leading, spacing: 12) {
                        if !bio.isEmpty { Text(bio).bucks(.bodyLarge).foregroundStyle(BucksColor.onSurface) }
                        if !area.isEmpty { Muted("Based in \(area)") }
                        if let code = session.me?.shortCode { Muted("Bucks ID \(BucksIdCode.pretty(code))") }
                        GhostButton("Open Pro profile (CV)") { router.push(.proProfile) }.padding(.top, 4)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, Gutter).padding(.top, BucksSpace.m)
                case "media":
                    AccountMediaTab(posts: posts, failed: failed, emptyText: "Photos and videos you add to posts collect here.", part: .visual)
                case "files":
                    AccountMediaTab(posts: posts, failed: failed, emptyText: "Documents and files you attach to posts collect here.", part: .files)
                case "recommendations": AccountRecommendationsTab()
                default: feedTab
                }
            })
        .task(id: session.me?.id) { await load() }
        .bucksConfirm(isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), title: "Delete this post?", confirmTitle: "Delete", destructive: true) {
            if let p = deleting { Task { await delete(p) } }
        }
        .confirmationDialog(mediaSlot == .cover ? "Cover photo" : "Profile photo", isPresented: Binding(get: { mediaSlot != nil }, set: { if !$0 { mediaSlot = nil } }), titleVisibility: .visible) {
            Button("Choose from photos") { target = mediaSlot ?? .photo; choosingPhoto = true }
            Button("Take a photo") { target = mediaSlot ?? .photo; takingPhoto = true }
            if let slot = mediaSlot, current(slot) != nil { Button("Remove", role: .destructive) { Task { await clearPicture(slot) } } }
            Button("Cancel", role: .cancel) {}
        }
        .bucksPhotoPicker(isPresented: $choosingPhoto) { picked in if let p = picked.first { let slot = target; Task { await setPicture(slot, p) } } }
        .bucksCamera(isPresented: $takingPhoto) { p in let slot = target; Task { await setPicture(slot, p) } }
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
                    AccountPostCard(post: p, name: name, photoUrl: session.me?.photoUrl, myVote: votes[p.id] ?? 0, onVote: { v in Task { await vote(p, v) } },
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

    private func current(_ slot: ProfileMediaSlot) -> String? { slot == .photo ? session.me?.photoUrl : session.me?.coverUrl }

    private func setPicture(_ slot: ProfileMediaSlot, _ picked: Picked) async {
        guard let me = session.me else { return }
        mediaBusy = true; defer { mediaBusy = false }
        do {
            let url = try await Backend.shared.setMyPicture(profileId: me.id, slot: slot, picked: picked, previous: current(slot))
            if slot == .photo { session.me?.photoUrl = url; session.photos[me.id] = url } else { session.me?.coverUrl = url }
            session.toast(slot == .photo ? "Profile photo updated" : "Cover photo updated")
        } catch { session.toast("Couldn't save the photo. Check your connection and try again.") }
    }

    private func clearPicture(_ slot: ProfileMediaSlot) async {
        guard let me = session.me else { return }
        mediaBusy = true; defer { mediaBusy = false }
        do {
            try await Backend.shared.clearMyPicture(profileId: me.id, slot: slot, previous: current(slot))
            if slot == .photo { session.me?.photoUrl = nil; session.photos[me.id] = .some(nil) } else { session.me?.coverUrl = nil }
        } catch { session.toast("Couldn't remove the photo. Check your connection and try again.") }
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
        if PhoneContacts.access == .granted { contactCount = await PhoneContacts.load().count }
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

/// One of my posts: time, text, photos and videos (full width, as in the Feed), votes, comments, share and (long-press or menu) delete.
private struct AccountPostCard: View {
    let post: PostRow, name: String
    /// My profile picture (Brief 5: my own posts on my profile showed initials only).
    var photoUrl: String? = nil
    let myVote: Int
    let onVote: (Int) -> Void, onComments: () -> Void, onDelete: () -> Void

    private var shareText: String { "\(name) on Bucks: \(post.body)" }

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 10) {
                    Avatar(initials: initials(name), size: 40, photoUrl: photoUrl)
                    VStack(alignment: .leading, spacing: 0) {
                        HStack(spacing: 0) { Text(name).bucks(.titleMedium).foregroundStyle(BucksColor.onSurface); Muted("  ·  You") }
                        Muted([accountAgo(post.createdAt), post.visibility == "SYNCED" ? "Synced only" : post.visibility == "PUBLIC" ? "Public" : nil].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    Menu { Button("Delete post", role: .destructive, action: onDelete) } label: {
                        Image(systemName: "ellipsis").foregroundStyle(BucksColor.onSurfaceVariant).frame(width: 44, height: 44)
                    }.accessibilityLabel("More")
                }
                if !post.body.isEmpty { Text(post.body).bucks(.bodyMedium).foregroundStyle(BucksColor.onSurface).padding(.top, 10) }
                // The same media as in the Feed: one photo or video fills the card's width, several scroll sideways.
                PostMediaView(media: post.media)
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
