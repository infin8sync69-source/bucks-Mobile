import SwiftUI
import BucksCore

/// The Feed tab (glass board "Feed"): large title with New post on glass, the Moments row, then the posts. With the feed_v2 switch on
/// (Phase 1b, B1–B2) the Feed is synced-only, newest first. The sort and kind chips above the Moments row were removed (QA BUG-074).
struct FeedScreen: View {
    @Environment(AppSession.self) private var session
    @Environment(Router.self) private var router
    @Environment(\.openBucksMenu) private var openMenu
    @State private var compose = false
    @State private var commentsFor: String?
    @State private var muteFor: TrayRow?
    @State private var showMuted = false

    private var feed: FeedStore { session.feed }

    var body: some View {
        VStack(spacing: 0) {
            GlassHeader(large: "Feed", onPro: openMenu, proDot: session.listings.pendingCount > 0 || session.providerOnline) {
                GlassIconButton("plus", label: "New post") { compose = true }
                InboxButton()
            }
            ScrollView {
                LazyVStack(spacing: 0) {
                    MomentsTray(tray: feed.tray, myName: session.me?.name ?? "You", myPhoto: session.me?.photoUrl, photoOf: { session.social.photoOf($0) },
                                onOpen: { router.push(.moments($0)) }, onNew: { router.push(.momentNew) }, onMute: { muteFor = $0 }, onMore: { showMuted = true })
                    if feed.feed.isEmpty {
                        if feed.syncedOnly && feed.kind != .all {
                            StateView(icon: "line.3.horizontal.decrease.circle", title: "No \(feed.kind.label.lowercased()) yet",
                                      message: "Nobody you sync with has posted \(feed.kind.label.lowercased()) yet.",
                                      primary: (title: "Show everything", action: { feed.kind = .all; Task { await feed.refreshFeed() } }))
                                .padding(Gutter)
                        } else { FeedColdStart() }
                    }
                    ForEach(feed.feed) { p in
                        PostCard(post: p, onVote: { v in Task { await feed.vote(p.id, v) } }, onComments: { commentsFor = p.id }, onDelete: { Task { await feed.deletePost(p.id) } })
                    }
                    if !feed.feed.isEmpty && !feed.feedEnd {
                        Button("Load more") { Task { await feed.loadMoreFeed() } }.buttonStyle(.plain).bucksFont(.labelLarge).foregroundStyle(BucksColor.primary)
                            .frame(maxWidth: .infinity, minHeight: 48).padding(8)
                    }
                    Color.clear.frame(height: 24)
                }
            }
            .refreshable { await feed.refreshFeed() }
        }
        .bucksBackground()
        .bucksHideNavigationBar()
        .task(id: session.me?.id) { if session.me != nil { await feed.refreshFeed() } }
        .sheet(isPresented: $compose) { SheetBody { NewPostForm(showTitle: true) { compose = false } }.feedSheetStyle() }
        .sheet(item: Binding(get: { commentsFor.map(IDItem.init) }, set: { commentsFor = $0?.id })) { item in CommentsSheet(postId: item.id).feedSheetStyle() }
        .sheet(isPresented: $showMuted) { MutedMomentsSheet().feedSheetStyle() }
        .bucksConfirm(isPresented: Binding(get: { muteFor != nil }, set: { if !$0 { muteFor = nil } }),
                      title: "Hide \(muteFor?.authorName.split(separator: " ").first.map(String.init) ?? "")'s moments?",
                      message: "Their moments leave this row. You stay synced and can still message each other. Unmute any time from the More button at the end of the row.",
                      confirmTitle: "Mute") {
            if let t = muteFor { Task { await feed.muteMoments(t.authorId, on: true) } }
        }
    }
}

private struct IDItem: Identifiable { let id: String }

// MARK: - Moments row

/// The row of circles at the top of the feed: me first (with a + to add), then people with unseen moments ringed. Long-press someone to mute them; the last circle lists who's muted.
struct MomentsTray: View {
    let tray: [TrayRow]
    let myName: String
    /// Profile pictures for the tiles (Brief 5): my own, and a person's by id. A page's moments keep the page's initials.
    var myPhoto: String? = nil
    var photoOf: (String) -> String? = { _ in nil }
    let onOpen: (String) -> Void
    let onNew: () -> Void
    var onMute: ((TrayRow) -> Void)?
    var onMore: (() -> Void)?

    var body: some View {
        let mine = tray.first { $0.isMe }
        let others = tray.filter { !$0.isMe }
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .top, spacing: 14) {
                VStack(spacing: 4) {
                    ZStack(alignment: .bottomTrailing) {
                        Button {
                            if let mine { onOpen(mine.authorId) } else { onNew() }
                        } label: {
                            MomentStack(initials: initials(myName), count: mine?.moments ?? 0, unseen: false, photoUrl: myPhoto)
                                .frame(width: 64, height: 64)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(mine != nil ? "Your Moment" : "Add moment")

                        Button(action: onNew) {
                            Image(systemName: "plus").font(.system(size: 11, weight: .bold)).foregroundStyle(BucksColor.onPrimary)
                                .frame(width: 22, height: 22).background(Circle().fill(BucksColor.primary))
                                .overlay(Circle().strokeBorder(BucksColor.surface, lineWidth: 2))
                                .frame(width: 30, height: 30).contentShape(Circle())
                        }.buttonStyle(.plain).zIndex(2).accessibilityLabel("Add a moment")
                    }.frame(width: 64, height: 64).clipped()
                    // My tile grows to fit its label, so "Your Moment" is never cut to "Your mome…" (Brief 5).
                    Text(mine != nil ? "Your Moment" : "Add moment").bucks(.labelSmall).foregroundStyle(BucksColor.onSurface).lineLimit(1).fixedSize()
                }.frame(minWidth: 68)
                ForEach(others) { t in
                    Button { onOpen(t.authorId) } label: {
                        VStack(spacing: 4) {
                            MomentStack(initials: initials(t.listingTitle ?? t.authorName), count: t.moments, unseen: t.unseen > 0, photoUrl: t.listingTitle == nil ? photoOf(t.authorId) : nil)
                            Text(t.listingTitle ?? t.authorName.split(separator: " ").first.map(String.init) ?? t.authorName)
                                .bucks(.labelSmall).foregroundStyle(BucksColor.onSurface).lineLimit(1)
                        }
                        .frame(width: 68)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        if let onMute { Button("Mute moments", systemImage: "eye.slash") { onMute(t) } }
                    }
                    .accessibilityElement(children: .combine).accessibilityAddTraits(.isButton)
                }
                if let onMore {
                    Button(action: onMore) {
                        VStack(spacing: 4) {
                            MomentRing(unseen: false, has: false) { Avatar(systemImage: "ellipsis", size: 56, tinted: false) }
                            Text("More").bucks(.labelSmall).foregroundStyle(BucksColor.onSurface)
                        }.frame(width: 68)
                    }.buttonStyle(.plain)
                }
            }
            .padding(.horizontal, Gutter).padding(.vertical, 10)
        }
    }
}

/// One person's moments as a small square card (QA BUG-071): a card peeks out behind it for each further moment, up to two, and a
/// count shows when there is more than one. Unseen ones get the bright edge; seen ones a plain outline; none yet (my "add" card) no edge.
private struct MomentStack: View {
    let initials: String
    let count: Int
    let unseen: Bool
    var photoUrl: String? = nil
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        ZStack(alignment: .topLeading) {
            ForEach(Array((1...max(1, min(count - 1, 2))).reversed()), id: \.self) { i in
                if count - 1 >= i {
                    shape.fill(BucksColor.surfaceContainerHigh).overlay(shape.strokeBorder(BucksColor.outline, lineWidth: 1))
                        .frame(width: 52, height: 52).offset(x: CGFloat(6 + 5 * i), y: CGFloat(6 - 5 * i))
                }
            }
            ZStack {
                if unseen { shape.fill(LinearGradient(colors: [BucksColor.primary, Color(hex: 0xFF4D8D)], startPoint: .topLeading, endPoint: .bottomTrailing)) }
                else if count > 0 { shape.fill(BucksColor.outline) }
                RoundedRectangle(cornerRadius: 12, style: .continuous).fill(BucksColor.surface).padding(count > 0 || unseen ? 2.5 : 0)
                RoundedRectangle(cornerRadius: 11, style: .continuous).fill(BucksColor.primaryContainer).padding(count > 0 || unseen ? 4.5 : 2)
                Text(initials).bucks(.titleMedium).foregroundStyle(BucksColor.onPrimaryContainer)
                // The picture covers the initials once it loads; the initials stay if it can't.
                if let url = photoUrl.flatMap({ URL(string: $0) }) {
                    CachedImage(url: url) { phase in
                        if case .success(let image) = phase { Color.clear.overlay { image.resizable().scaledToFill() }.clipped() }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous)).padding(count > 0 || unseen ? 4.5 : 2)
                }
            }.frame(width: 52, height: 52).offset(x: 6, y: 6)
            if count > 1 {
                Text("\(count)").bucks(.labelSmall).foregroundStyle(BucksColor.surface)
                    .padding(.horizontal, 6).padding(.vertical, 1).background(Capsule().fill(BucksColor.onSurface)).padding(.top, 2)
                    .accessibilityLabel("\(count) moments")
            }
        }.frame(width: 64, height: 64, alignment: .topLeading)
    }
}

private struct MomentRing<Content: View>: View {
    let unseen: Bool
    let has: Bool
    @ViewBuilder var content: Content
    var body: some View {
        ZStack {
            if unseen {
                RoundedRectangle(cornerRadius: 17, style: .continuous).fill(AngularGradient(colors: [BucksColor.primary, Color(hex: 0xFF4D8D), BucksColor.primary], center: .center))
            } else if has {
                RoundedRectangle(cornerRadius: 17, style: .continuous).fill(BucksColor.outline)
            }
            if unseen || has { RoundedRectangle(cornerRadius: 15, style: .continuous).fill(BucksColor.surface).frame(width: 58, height: 58) }
            content
        }.frame(width: 64, height: 64)
    }
}

/// Who I've muted from the Moments row, with a way back. Reached from the row's More circle.
struct MutedMomentsSheet: View {
    @Environment(AppSession.self) private var session
    var body: some View {
        let feed = session.feed
        ScrollView {
            SheetBody {
                Text("Muted moments").bucks(.titleLarge).foregroundStyle(BucksColor.onSurface)
                Muted("People here stay synced with you; only their moments are hidden from the row.").padding(.top, 4).padding(.bottom, 10)
                if feed.mutedMoments.isEmpty {
                    Muted("Nobody is muted. Press and hold someone's circle in the Moments row to hide their moments.").padding(.vertical, 12)
                } else {
                    ForEach(feed.mutedMoments) { p in
                        HStack(spacing: 0) {
                            Avatar(initials: initials(p.name), size: 40, photoUrl: p.photoUrl)
                            VStack(alignment: .leading, spacing: 0) {
                                Text(p.name).bucks(.titleMedium).foregroundStyle(BucksColor.onSurface)
                                Muted(p.area.isEmpty ? BucksIdCode.pretty(p.shortCode) : p.area)
                            }.padding(.horizontal, 12).frame(maxWidth: .infinity, alignment: .leading)
                            SmallButton("Unmute", tonal: true) { Task { await feed.muteMoments(p.id, on: false) } }
                        }.padding(.vertical, 8)
                        BucksDivider()
                    }
                }
            }
        }
        .background(BucksColor.surface.ignoresSafeArea())
        .task { await feed.refreshMutedMoments() }
    }
}

// MARK: - Posts

struct PostCard: View {
    @Environment(AppSession.self) private var session
    let post: FeedRow
    let onVote: (Int) -> Void
    let onComments: () -> Void
    let onDelete: () -> Void

    @Environment(\.openPerson) private var openPerson
    @Environment(\.openListing) private var openListing
    @State private var confirmDelete = false
    @State private var showRecommenders = false
    /// QA BUG-041: my post's words can be changed; the card shows the new words at once wherever it is listed.
    @State private var edited: String?
    @State private var editing = false
    @State private var draft = ""

    private var mine: Bool { post.authorId == session.me?.id }
    private var text: String { edited ?? post.body }
    /// Share opens the Bucks share drawer (social wave 1), or the phone's share sheet while the drawer is switched off.
    private var shareTarget: ShareTarget { .post(id: post.id, who: post.listingTitle ?? post.authorName, body: text, visibility: post.visibility) }

    /// The post's ⋯ menu (QA BUG-052): share and copy for every post; delete, after a confirm, on mine; profile, report and block on others'.
    @ViewBuilder private var menuItems: some View {
        BucksShareButton(target: shareTarget) { Label("Share", systemImage: "square.and.arrow.up") }
        if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            Button("Copy text", systemImage: "doc.on.doc") { copyToClipboard(text); session.toast("Copied.") }
        }
        if mine {
            Button("Edit post", systemImage: "pencil") { draft = text; editing = true }
            Button("Delete post", systemImage: "trash", role: .destructive) { confirmDelete = true }
        } else {
            if let lid = post.listingId, !lid.isEmpty, let openListing {
                Button("View \(post.listingTitle ?? "page")", systemImage: "storefront") { openListing(lid) }
            }
            if let openPerson { Button("View profile", systemImage: "person") { openPerson(post.authorId) } }
            Button("Report post", systemImage: "flag", role: .destructive, action: report)
            Button("Block \(post.authorName.split(separator: " ").first.map(String.init) ?? post.authorName)", systemImage: "nosign", role: .destructive) {
                session.social.block(post.authorId); Task { await session.feed.refreshFeed() }
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                header
                AskBadge(postId: post.id) // Ask my Syncs (Brief 2): "Ask · answers · Solved" on an ask
                if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    TranslatableText(id: post.id, text: text) { Text($0).bucks(.bodyMedium).foregroundStyle(BucksColor.onSurface).padding(.top, 10).frame(maxWidth: .infinity, alignment: .leading) } // Translate (wave 2)
                }
                PostMediaView(media: post.media)
                // Brief 5: the balanced action bar (↑ | ↓, comments, Save, Send) and a slim comment row, in PostActionBar.swift.
                RecommendersLink(up: post.up) { showRecommenders = true }.padding(.top, 4)
                    .sheet(isPresented: $showRecommenders) { RecommendersSheet(postId: post.id, up: post.up, myVote: post.myVote ?? 0).presentationDetents([.medium, .large]).presentationDragIndicator(.visible) }
                PostActionBar(post: post, shareTarget: shareTarget, onVote: onVote, onComments: onComments)
                CommentPreviewRow(comments: post.comments, onComments: onComments)
            }
            .padding(.horizontal, Gutter).padding(.vertical, 14)
            .contextMenu { menuItems }
            .confirmationDialog("Delete this post?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Delete", role: .destructive, action: onDelete)
            } message: { Text("It's removed from everyone's feed and your profile. This can't be undone.") }
            .sheet(isPresented: $editing) { editSheet }
            BucksDivider()
        }
    }

    private var editSheet: some View {
        let t = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        return SheetBody {
            Text("Edit post").bucks(.titleLarge).foregroundStyle(BucksColor.onSurface)
            BucksField($draft, label: "", placeholder: "What's happening nearby?", singleLine: false, minLines: 4).padding(.top, 12)
            PrimaryButton("Save", enabled: !t.isEmpty || !post.media.isEmpty) {
                editing = false
                guard t != text else { return }
                Task { if await session.feed.editPost(post.id, body: t) { edited = t } }
            }.padding(.top, 14)
            GhostButton("Cancel") { editing = false }.padding(.top, 6)
        }
        .presentationDetents([.medium, .large])
        .onChange(of: draft) { _, v in if v.count > 2000 { draft = String(v.prefix(2000)) } }
    }

    private var header: some View {
        let hasPage = !(post.listingId?.isEmpty ?? true)
        return HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                if hasPage, let lid = post.listingId {
                    HStack(spacing: 10) {
                        Avatar(initials: initials(post.listingTitle ?? post.authorName), size: 40, photoUrl: session.social.photoOf(post.authorId))
                        VStack(alignment: .leading, spacing: 0) {
                            (Text(post.listingTitle ?? post.authorName).font(.bucks(.titleMedium)).foregroundColor(BucksColor.onSurface)
                             + Text(mine ? "  ·  You" : (post.synced ? "  ·  Synced" : "")).font(.bucks(.bodySmall)).foregroundColor(BucksColor.onSurfaceVariant)).lineLimit(1)
                            if !post.authorName.isEmpty {
                                Button { openPerson?(post.authorId) } label: {
                                    Text("by \(post.authorName)").bucks(.labelSmall).foregroundStyle(BucksColor.primary)
                                }.buttonStyle(.plain).accessibilityHint("Opens \(post.authorName)'s profile")
                            }
                            Muted([feedAgo(post.createdAt), post.area.isEmpty ? nil : post.area, post.visibility == "SYNCED" ? "Synced only" : (post.visibility == "PUBLIC" ? "Public" : nil)].compactMap { $0 }.joined(separator: " · "))
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }.opensListing(lid, title: post.listingTitle ?? "")
                } else {
                    HStack(spacing: 10) {
                        Avatar(initials: initials(post.authorName), size: 40, photoUrl: session.social.photoOf(post.authorId))
                        VStack(alignment: .leading, spacing: 0) {
                            (Text(post.authorName).font(.bucks(.titleMedium)).foregroundColor(BucksColor.onSurface)
                             + Text(mine ? "  ·  You" : (post.synced ? "  ·  Synced" : "")).font(.bucks(.bodySmall)).foregroundColor(BucksColor.onSurfaceVariant)).lineLimit(1)
                            Muted([feedAgo(post.createdAt), post.area.isEmpty ? nil : post.area, post.visibility == "SYNCED" ? "Synced only" : (post.visibility == "PUBLIC" ? "Public" : nil)].compactMap { $0 }.joined(separator: " · "))
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }.opensProfile(post.authorId, name: post.authorName)
                }
            }
            Menu { menuItems } label: {
                Image(systemName: "ellipsis").font(.system(size: 18)).foregroundStyle(BucksColor.onSurface).frame(width: 44, height: 44).contentShape(Rectangle())
            }.menuIndicator(.hidden).buttonStyle(.plain).fixedSize().accessibilityLabel("More")
        }
    }

    private func report() { session.reportTarget = ReportTarget(kind: "POST", targetId: post.id, ownerId: post.authorId, ownerName: post.authorName) }
}

// MARK: - Comments

struct CommentsSheet: View {
    @Environment(AppSession.self) private var session
    @Environment(\.openPerson) private var openPerson
    @Environment(\.dismiss) private var dismissSheet
    /// Closes the comments, then opens the commenter's profile underneath.
    private func openFromSheet(_ id: String) {
        guard let openPerson else { return }
        dismissSheet()
        Task { @MainActor in try? await Task.sleep(nanoseconds: 350_000_000); openPerson(id) }
    }
    @State private var reporting: ReportTarget?
    let postId: String
    @State private var rows: [CommentRow] = []
    @State private var reply = ""
    @State private var tick = 0
    @State private var sending = false
    /// QA BUG-041: my comment, or any comment on my post, can be removed (after a confirm).
    @State private var removing: CommentRow?
    private func canRemove(_ c: CommentRow) -> Bool {
        c.authorId == session.me?.id || session.feed.feed.first(where: { $0.id == postId })?.authorId == session.me?.id
    }

    /// An ask opens its answers instead (Brief 2).
    var body: some View { AskGate(postId: postId) { comments } }

    private var comments: some View {
        let feed = session.feed
        return VStack(spacing: 0) {
            ScrollView {
                SheetBody {
                    Text("Comments").bucks(.titleLarge).foregroundStyle(BucksColor.onSurface)
                        .sheet(item: $reporting) { ReportSheet(target: $0) }
                    if rows.isEmpty { Muted("Be the first to reply.").padding(.vertical, 12) }
                    ForEach(rows) { c in
                        let commenter = feed.nameOf(c.authorId)
                        HStack(alignment: .top, spacing: 10) {
                            Button { openFromSheet(c.authorId) } label: {
                                Avatar(initials: initials(commenter), size: 34, photoUrl: session.photos[c.authorId] ?? nil)
                            }.buttonStyle(.plain).accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 2) {
                                Button { openFromSheet(c.authorId) } label: {
                                    (Text(commenter).font(.bucks(.titleSmall)).foregroundColor(BucksColor.onSurface) + Text("  \(feedAgo(c.createdAt))").font(.bucks(.bodySmall)).foregroundColor(BucksColor.onSurfaceVariant))
                                }.buttonStyle(.plain).accessibilityHint("Opens \(commenter)'s profile")
                                TranslatableText(id: c.id, text: c.body) { Text($0).bucks(.bodyMedium).foregroundStyle(BucksColor.onSurface) } // Translate (wave 2)
                            }.frame(maxWidth: .infinity, alignment: .leading)
                            if canRemove(c) {
                                Button { removing = c } label: {
                                    Image(systemName: "trash").font(.system(size: 15)).foregroundStyle(BucksColor.onSurfaceVariant).frame(width: 44, height: 44).contentShape(Rectangle())
                                }.buttonStyle(.plain).accessibilityLabel("Delete comment")
                            }
                        }.padding(.vertical, 10).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                        // This sheet is already on screen, so the report opens from here rather than from the app's root.
                        .contextMenu {
                            if canRemove(c) { Button("Delete comment", systemImage: "trash", role: .destructive) { removing = c } }
                            if c.authorId != session.me?.id {
                                Button("Report comment", role: .destructive) { reporting = ReportTarget(kind: "COMMENT", targetId: c.id, ownerId: c.authorId, ownerName: feed.nameOf(c.authorId)) }
                            }
                        }
                        BucksDivider()
                    }
                }
            }
            HStack(spacing: 8) {
                TextField("", text: $reply, prompt: Text("Reply").foregroundStyle(BucksColor.onSurfaceVariant))
                    .font(.bucks(.bodyLarge)).foregroundStyle(BucksColor.onSurface).submitLabel(.send).onSubmit(send)
                    .padding(.horizontal, 14).frame(height: 56)
                    .background(RoundedRectangle(cornerRadius: BucksRadius.medium, style: .continuous).fill(BucksColor.surface))
                    .overlay(RoundedRectangle(cornerRadius: BucksRadius.medium, style: .continuous).strokeBorder(BucksColor.outline, lineWidth: 1))
                Button(action: send) {
                    Image(systemName: "paperplane.fill").font(.system(size: 18)).foregroundStyle(BucksColor.onPrimary).frame(width: 48, height: 48)
                        .background(Circle().fill(reply.trimmingCharacters(in: .whitespaces).isEmpty ? BucksColor.onSurface.opacity(0.12) : BucksColor.primary))
                }.buttonStyle(.plain).disabled(reply.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty).accessibilityLabel("Send")
            }.padding(.horizontal, 20).padding(.bottom, 24).padding(.top, 8)
        }
        .background(BucksColor.surface.ignoresSafeArea())
        .task(id: tick) { rows = (try? await feed.comments(postId)) ?? [] }
        .confirmationDialog("Delete this comment?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }), titleVisibility: .visible, presenting: removing) { c in
            Button("Delete", role: .destructive) { Task { if await feed.deleteComment(postId: postId, c.id) { rows.removeAll { $0.id == c.id } } } }
        } message: { c in Text(c.body) }
    }

    private func send() {
        let t = reply.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, !sending else { return }
        sending = true
        Task { defer { sending = false }; if await session.feed.comment(postId, t) { reply = ""; tick += 1 } }
    }
}
