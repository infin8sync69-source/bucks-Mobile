import SwiftUI
import BucksCore

/// The Feed tab (glass board "Feed"): large title with New post on glass, the Moments row, then the posts. With the feed_v2 switch on
/// (Phase 1b, B1–B2) the Feed is synced-only, with the sort (Newest, Most recommended) and kind (Videos, Images, Files) chips; the
/// server does the sorting and filtering. With it off, or when feed_v2 fails, today's Feed shows without chips.
struct FeedScreen: View {
    @Environment(AppSession.self) private var session
    @Environment(Router.self) private var router
    @State private var compose = false
    @State private var commentsFor: String?
    @State private var muteFor: TrayRow?
    @State private var showMuted = false

    private var feed: FeedStore { session.feed }

    var body: some View {
        VStack(spacing: 0) {
            GlassHeader(large: "Feed") {
                GlassIconButton("plus", label: "New post") { compose = true }
            }
            if feed.syncedOnly { filters }
            ScrollView {
                LazyVStack(spacing: 0) {
                    MomentsTray(tray: feed.tray, myName: session.me?.name ?? "You",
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

extension FeedScreen {
    /// Phase 1b chips: one sort and one kind at a time, each answered by feed_v2 on the server (never a client-side stand-in).
    fileprivate var filters: some View {
        VStack(alignment: .leading, spacing: BucksSpace.s) {
            Text("From people and pages you sync with").glass(.caption).foregroundStyle(BucksColor.onSurfaceVariant).padding(.horizontal, Gutter)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: BucksSpace.s) {
                    ForEach(FeedSort.allCases, id: \.self) { o in
                        BucksChip(o.label, selected: feed.sort == o) { feed.sort = o; Task { await feed.refreshFeed() } }
                            .accessibilityAddTraits(feed.sort == o ? .isSelected : [])
                    }
                    ForEach(FeedKind.allCases.filter { $0 != .all }, id: \.self) { k in
                        BucksChip(k.label, selected: feed.kind == k) { feed.kind = feed.kind == k ? .all : k; Task { await feed.refreshFeed() } }
                            .accessibilityAddTraits(feed.kind == k ? .isSelected : [])
                    }
                }
                .padding(.horizontal, Gutter)
            }
        }
        .padding(.bottom, BucksSpace.xs)
        .accessibilityElement(children: .contain).accessibilityLabel("Filter feed")
    }
}

private struct IDItem: Identifiable { let id: String }

// MARK: - Moments row

/// The row of circles at the top of the feed: me first (with a + to add), then people with unseen moments ringed. Long-press someone to mute them; the last circle lists who's muted.
struct MomentsTray: View {
    let tray: [TrayRow]
    let myName: String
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
                        MomentRing(unseen: false, has: mine != nil) { Avatar(initials: initials(myName), size: 56) }
                            .contentShape(Rectangle()).onTapGesture { if let mine { onOpen(mine.authorId) } else { onNew() } }
                        Button(action: onNew) {
                            Image(systemName: "plus").font(.system(size: 11, weight: .bold)).foregroundStyle(BucksColor.onSecondary)
                                .frame(width: 22, height: 22).background(Circle().fill(BucksColor.secondary))
                                .overlay(Circle().strokeBorder(BucksColor.surface, lineWidth: 2))
                        }.buttonStyle(.plain).accessibilityLabel("Add a moment")
                    }.frame(width: 64, height: 64)
                    Text(mine != nil ? "Your moment" : "Add moment").bucks(.labelSmall).foregroundStyle(BucksColor.onSurface).lineLimit(1)
                }.frame(width: 68)
                ForEach(others) { t in
                    VStack(spacing: 4) {
                        MomentRing(unseen: t.unseen > 0, has: true) { Avatar(initials: initials(t.authorName), size: 56) }
                        Text(t.listingTitle ?? t.authorName.split(separator: " ").first.map(String.init) ?? t.authorName).bucks(.labelSmall).foregroundStyle(BucksColor.onSurface).lineLimit(1)
                    }
                    .frame(width: 68).contentShape(Rectangle())
                    .onTapGesture { onOpen(t.authorId) }
                    .onLongPressGesture { onMute?(t) }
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

private struct MomentRing<Content: View>: View {
    let unseen: Bool
    let has: Bool
    @ViewBuilder var content: Content
    var body: some View {
        ZStack {
            // Board "Feed": an ink ring for something new, a light grey one once seen (no brand gradient; shape and weight differ too).
            if unseen {
                Circle().fill(BucksColor.onSurface)
            } else if has {
                Circle().fill(BucksColor.outlineVariant)
            }
            if unseen || has { Circle().fill(BucksColor.surface).frame(width: 58, height: 58) }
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
                            Avatar(initials: initials(p.name), size: 40)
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

    private var mine: Bool { post.authorId == session.me?.id }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                header
                if !post.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text(post.body).bucks(.bodyMedium).foregroundStyle(BucksColor.onSurface).padding(.top, 10).frame(maxWidth: .infinity, alignment: .leading)
                }
                PostMediaView(media: post.media)
                actions
                InlineCommentBox { t in Task { await session.feed.comment(post.id, t) } }.padding(.top, 2)
            }
            .padding(14)
            // Board "Feed": each post is a white card (28 pt corners, hairline edge) with space between cards, not a divided list.
            .background(RoundedRectangle(cornerRadius: BucksCorner.sheet, style: .continuous).fill(BucksColor.surface))
            .overlay(RoundedRectangle(cornerRadius: BucksCorner.sheet, style: .continuous).strokeBorder(BucksColor.outlineVariant, lineWidth: 1))
            .contextMenu { if mine { Button("Delete post", role: .destructive, action: onDelete) } else { Button("Report post", role: .destructive, action: report) } }
        }
        .padding(.horizontal, Gutter).padding(.bottom, BucksSpace.l)
    }

    private var header: some View {
        HStack(spacing: 10) {
            // Picture and name open the author's profile (Android's SocialPostCard header).
            HStack(spacing: 10) {
            Avatar(initials: initials(post.authorName), size: 40)
            VStack(alignment: .leading, spacing: 0) {
                (Text(post.listingTitle ?? post.authorName).font(.bucks(.titleMedium)).foregroundColor(BucksColor.onSurface)
                 + Text(mine ? "  ·  You" : (post.synced ? "  ·  Synced" : "")).font(.bucks(.bodySmall)).foregroundColor(BucksColor.onSurfaceVariant)).lineLimit(1)
                Muted([feedAgo(post.createdAt), post.area.isEmpty ? nil : post.area, post.visibility == "SYNCED" ? "Synced only" : (post.visibility == "PUBLIC" ? "Public" : nil)].compactMap { $0 }.joined(separator: " · "))
            }.frame(maxWidth: .infinity, alignment: .leading)
            }.opensProfile(post.authorId, name: post.authorName)
            if mine {
                Menu { Button("Delete post", role: .destructive, action: onDelete) } label: {
                    Image(systemName: "ellipsis").font(.system(size: 18)).foregroundStyle(BucksColor.onSurface).frame(width: 44, height: 44).contentShape(Rectangle())
                }.accessibilityLabel("More")
            } else {
                Menu { Button("Report post", role: .destructive, action: report) } label: {
                    Image(systemName: "ellipsis").font(.system(size: 18)).foregroundStyle(BucksColor.onSurface).frame(width: 44, height: 44).contentShape(Rectangle())
                }.accessibilityLabel("More")
            }
        }
    }

    private func report() { session.reportTarget = ReportTarget(kind: "POST", targetId: post.id, ownerId: post.authorId, ownerName: post.authorName) }

    private var actions: some View {
        HStack(spacing: 0) {
            VotePill(my: post.myVote ?? 0, up: post.up, down: post.down, onVote: onVote)
            actionButton("bubble.left", "Comments", post.comments > 0 ? " \(post.comments)" : "", BucksColor.onSurfaceVariant, icon: 18, action: onComments).padding(.leading, 6)
            Spacer(minLength: 0)
            ShareLink(item: "\(post.authorName) on Bucks: \(post.body)") {
                Image(systemName: "square.and.arrow.up").font(.system(size: 18)).foregroundStyle(BucksColor.onSurfaceVariant).frame(width: 48, height: 48).contentShape(Rectangle())
            }.accessibilityLabel("Share")
        }.padding(.top, 8)
    }

    private func actionButton(_ icon: String, _ label: String, _ count: String, _ color: Color, icon size: CGFloat, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 0) {
                Image(systemName: icon).font(.system(size: size, weight: .semibold)).foregroundStyle(color)
                Text(count).bucks(.labelLarge).foregroundStyle(color)
            }.padding(6).frame(minWidth: 48, minHeight: 48).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel(label)
    }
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

    var body: some View {
        let feed = session.feed
        VStack(spacing: 0) {
            ScrollView {
                SheetBody {
                    Text("Comments").bucks(.titleLarge).foregroundStyle(BucksColor.onSurface)
                        .sheet(item: $reporting) { ReportSheet(target: $0) }
                    if rows.isEmpty { Muted("Be the first to reply.").padding(.vertical, 12) }
                    ForEach(rows) { c in
                        VStack(alignment: .leading, spacing: 0) {
                            Button { openFromSheet(c.authorId) } label: {
                                (Text(feed.nameOf(c.authorId)).font(.bucks(.titleSmall)).foregroundColor(BucksColor.onSurface) + Text("  \(feedAgo(c.createdAt))").font(.bucks(.bodySmall)).foregroundColor(BucksColor.onSurfaceVariant))
                            }.buttonStyle(.plain).accessibilityHint("Opens \(feed.nameOf(c.authorId))'s profile")
                            Text(c.body).bucks(.bodyMedium).foregroundStyle(BucksColor.onSurface)
                        }.padding(.vertical, 10).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                        // This sheet is already on screen, so the report opens from here rather than from the app's root.
                        .contextMenu {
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
    }

    private func send() {
        let t = reply.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, !sending else { return }
        sending = true
        Task { defer { sending = false }; if await session.feed.comment(postId, t) { reply = ""; tick += 1 } }
    }
}
