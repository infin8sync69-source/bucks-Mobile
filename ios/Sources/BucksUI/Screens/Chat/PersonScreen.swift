import SwiftUI
import BucksCore

/// Someone else's profile on the universal profile (`UniversalProfile`): Sync (or Accept / Requested / Synced), Message and Share, with
/// ⋯ for Close friend, Unsync, Report and Block; tabs Feed · About · Media · Recommendations. Their posts show what I'm allowed to see;
/// a private person I'm not synced with shows only name and Bucks ID. Recommendations are the pages they recommended or not
/// (their public reviews). No person "% recommend" (person trust is never computed), and no synced count (it isn't readable for others).
struct PersonScreen: View {
    let id: String
    @Environment(AppSession.self) private var session
    @Environment(Router.self) private var router
    @State private var person: ProfileRow?
    @State private var missing = false
    @State private var posts: [FeedRow]?
    /// A failed read is "couldn't load" with Try again, never "this profile isn't available" or "nothing to show yet".
    @State private var personFailed = false
    @State private var postsFailed = false
    @State private var requested = false
    @State private var confirmBlock = false
    @State private var commentsFor: String?
    @State private var showMenu = false
    @State private var tab = "feed"
    /// Phase 1b (B5): their "% recommend", only when the server says `shown`.
    @State private var trust: PersonTrust?
    @State private var hasPro = false

    private var social: SocialStore { session.social }
    private var synced: Bool { social.synced.contains { $0.id == id } }
    private var incoming: Bool { social.incoming.contains { $0.id == id } }
    private var close: Bool { social.closeFriends.contains(id) }
    private var firstName: String? { person?.name.split(separator: " ").first.map(String.init) }
    private var name: String { person?.name ?? "" }

    var body: some View {
        UniversalProfile(
            coverPhoto: person?.coverUrl.flatMap { URL(string: $0) },
            onBack: { router.pop() },
            coverButtons: [ProfileCoverButton(systemImage: "ellipsis", label: "More options") { showMenu = true }],
            initials: initials(name.isEmpty ? "?" : name),
            photo: person?.photoUrl.flatMap { URL(string: $0) },
            name: name,
            line: [person.map { "Bucks ID \(BucksIdCode.pretty($0.shortCode))" }, person?.area.isEmpty == false ? person?.area : nil].compactMap { $0 }.joined(separator: " · "),
            stats: (posts.map { [ProfileStat(value: "\($0.count)", label: $0.count == 1 ? "post" : "posts", go: { tab = "feed" })] } ?? [])
                + (trust?.shown == true ? trust?.pct.map { [ProfileStat(value: "\($0)%", label: "recommend")] } ?? [] : []),
            actions: missing ? [] : actions,
            tabs: ProfileTabs.of(kind: "PERSON", hasProducts: false, hasServices: false, hasJobs: false), tab: $tab,
            hasMoments: session.feed.tray.contains { $0.authorId == id },
            onOpenMoments: person != nil ? { router.push(.moments(id)) } : nil,
            extra: {
                VStack(alignment: .leading, spacing: BucksSpace.s) {
                    if let bio = person?.bio, !bio.isEmpty { Text(bio).glass(.body).foregroundStyle(BucksColor.onSurface).fixedSize(horizontal: false, vertical: true) }
                    if personFailed { LoadFailedBar(kept: false) { Task { await load() } } }
                    else if missing { Muted("This profile isn't available.") }
                    else if !synced { Muted(firstName.map { "Sync with \($0) to see what they share with people they know." } ?? "Sync to see what they share with people they know.") }
                }
            },
            content: { key in
                switch key {
                case "about": ProAboutTab(profileId: id, name: firstName ?? "", area: person?.area ?? "", bio: person?.bio ?? "", code: person?.shortCode, mine: false)
                case "media": AccountMediaTab(feed: posts, failed: postsFailed, emptyText: "Photos and videos \(firstName ?? "they") share in posts you can see collect here.", part: .visual)
                case "files": AccountMediaTab(feed: posts, failed: postsFailed, emptyText: "Documents and files \(firstName ?? "they") share in posts you can see collect here.", part: .files)
                case "recommendations": PersonRecommendationsTab(personId: id, firstName: firstName ?? "they")
                default: feedTab
                }
            })
        .bucksBackground().bucksHideNavigationBar()
        .task(id: id) { await load() }
        .sheet(item: Binding(get: { commentsFor.map(IdBox.init) }, set: { commentsFor = $0?.id })) { b in CommentsSheet(postId: b.id) }
        .confirmationDialog(name, isPresented: $showMenu, titleVisibility: .visible) {
            if synced {
                Button(close ? "Remove from close friends" : "Add to close friends") { social.setClose(id, on: !close) }
                Button("Unsync") { social.unsync(id) }
            }
            Button("Report", role: .destructive) { session.reportTarget = ReportTarget(kind: "PROFILE", targetId: id, ownerId: id, ownerName: name) }
            Button("Block", role: .destructive) { confirmBlock = true }
            Button("Close", role: .cancel) {}
        }
        .bucksConfirm(isPresented: $confirmBlock, title: person.map { "Block \($0.name)?" } ?? "Block this person?",
                      message: "They won't be able to find you, message you or see your posts. They aren't told.", confirmTitle: "Block", destructive: true) {
            social.block(id); router.pop()
        }
    }

    /// Sync (or its state) · Message · Share · Pro profile (when visible), matching Android.
    private var actions: [ProfileAction] {
        let sync: ProfileAction
        if synced { sync = ProfileAction(systemImage: "checkmark", label: "Synced", on: true) { showMenu = true } }
        else if incoming { sync = ProfileAction(systemImage: "checkmark", label: "Accept sync") { social.acceptSync(id) } }
        else if requested { sync = ProfileAction(systemImage: "clock", label: "Requested", on: true) }
        else { sync = ProfileAction(systemImage: "arrow.triangle.2.circlepath", label: "Sync") { if person != nil { requested = true; social.syncWith(id, name: name) } } }
        var out = [sync,
                   ProfileAction(systemImage: "message", label: "Message") { Task { if let c = await session.chat.openDirect(id) { router.push(.chat(c)) } } },
                   ProfileAction(systemImage: "square.and.arrow.up", label: "Share", share: "\(name) on Bucks" + (person.map { " · Bucks ID \($0.shortCode)" } ?? ""))]
        if hasPro {
            out.append(ProfileAction(systemImage: "briefcase", label: "Pro profile", on: tab == "about") { withAnimation { tab = "about" } })
        }
        return out
    }

    @ViewBuilder private var feedTab: some View {
        if postsFailed { LoadFailedBar(kept: !(posts ?? []).isEmpty) { Task { await load() } }.padding(.horizontal, Gutter).padding(.vertical, 6) }
        if let posts {
            if posts.isEmpty && !postsFailed { StateView(icon: "square.text.square", title: "Nothing to show yet", message: "Posts \(firstName ?? "they") share with you show here.").padding(Gutter) }
            ForEach(posts) { p in
                PostCard(post: p, onVote: { v in Task { await vote(p, v) } }, onComments: { commentsFor = p.id }, onDelete: {
                    Task {
                        do { try await Backend.shared.deletePost(p.id); self.posts?.removeAll { $0.id == p.id } }
                        catch { session.toast(friendlyError(error)) }
                    }
                })
            }
        } else if !postsFailed {
            ProgressView().frame(maxWidth: .infinity).padding(32)
        }
    }

    private func load() async {
        trust = await loadPersonTrust(id)
        do { person = try await Backend.shared.profiles([id]).first; missing = person == nil; personFailed = false }
        catch is CancellationError { return } catch { personFailed = person == nil }
        if let person { session.names[person.id] = person.name; session.photos[person.id] = person.photoUrl }
        social.refreshSyncs()
        do { posts = try await Backend.shared.postsBy(id); postsFailed = false }
        catch is CancellationError { return } catch { postsFailed = true }
        if let bundle = try? await Backend.shared.proBundle(profileId: id, mine: false) {
            hasPro = bundle.profile != nil || !bundle.experience.isEmpty || !bundle.education.isEmpty || !bundle.skills.isEmpty || !bundle.certifications.isEmpty || !bundle.services.isEmpty
        }
    }

    /// Tapping the vote I already gave takes it back.
    private func vote(_ p: FeedRow, _ v: Int) async {
        guard let me = session.me?.id, let i = posts?.firstIndex(where: { $0.id == p.id }) else { return }
        let prev = p.myVote ?? 0, next = prev == v ? 0 : v
        do { try await Backend.shared.vote(postId: p.id, me: me, vote: next) } catch { session.toast(friendlyError(error)); return }
        posts?[i].myVote = next == 0 ? nil : next
        posts?[i].up += (next == 1 ? 1 : 0) - (prev == 1 ? 1 : 0)
        posts?[i].down += (next == -1 ? 1 : 0) - (prev == -1 ? 1 : 0)
    }
}

private struct IdBox: Identifiable { let id: String }

/// A typed Bucks ID with its spaces or dashes ("h6vf ywyf") goes as the bare code, which the server matches exactly; anything else as typed.
func peopleQuery(_ typed: String) -> String {
    let bare = String(typed.filter { $0.isLetter || $0.isNumber })
    return BucksQr.looksLikeBucksId(bare) ? bare.uppercased() : typed.trimmingCharacters(in: .whitespacesAndNewlines)
}

/// A person in search results, as a card (ui/social/Discover.kt PersonResultCard): picture, name, Bucks ID, area and people in common,
/// with the quick actions under it (Sync or its state, Message once synced, Profile). The whole card opens their profile.
struct PersonResultCard: View {
    @Environment(AppSession.self) private var session
    let hit: PersonHit
    /// SYNCED, INCOMING, SENT or NONE.
    let state: String
    let onOpen: () -> Void, onSync: () -> Void, onMessage: () -> Void

    var body: some View {
        Button(action: onOpen) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 12) {
                    Avatar(initials: initials(hit.name.isEmpty ? "?" : hit.name), size: 48, photoUrl: session.social.photoOf(hit.id))
                    VStack(alignment: .leading, spacing: 0) {
                        Text(hit.name.isEmpty ? "Bucks ID \(hit.shortCode)" : hit.name).bucks(.titleMedium).foregroundStyle(BucksColor.onSurface).lineLimit(1)
                        Text("Bucks ID \(BucksIdCode.pretty(hit.shortCode))").font(.bucks(.labelMedium)).monospaced().foregroundStyle(BucksColor.primary).lineLimit(1)
                        let sub = [hit.area.isEmpty ? nil : hit.area, hit.mutual > 0 ? "\(hit.mutual) mutual" : nil].compactMap { $0 }.joined(separator: " · ")
                        if !sub.isEmpty { Muted(sub, maxLines: 1) }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
                .task(id: hit.id) { await session.social.namesFor([hit.id]) }
                HStack(spacing: 8) {
                    switch state {
                    case "SYNCED": QuickAction("bubble.left", "Message", filled: true, action: onMessage)
                    case "SENT": QuickAction("clock", "Requested", enabled: false) {}
                    case "INCOMING": QuickAction("checkmark", "Accept", filled: true, action: onSync)
                    default: QuickAction("arrow.triangle.2.circlepath", "Sync", filled: true, action: onSync)
                    }
                    QuickAction("person", "Profile", action: onOpen)
                }
            }
            .padding(12).frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: BucksRadius.large, style: .continuous).fill(BucksColor.surfaceContainer))
            .contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}

private struct QuickAction: View {
    let icon: String, label: String; var filled = false; var enabled = true; let action: () -> Void
    init(_ icon: String, _ label: String, filled: Bool = false, enabled: Bool = true, action: @escaping () -> Void) { self.icon = icon; self.label = label; self.filled = filled; self.enabled = enabled; self.action = action }
    var body: some View {
        Button(action: action) {
            Label(label, systemImage: icon).font(.bucks(.labelLarge)).lineLimit(1)
                .foregroundStyle(filled ? BucksColor.onPrimary : BucksColor.onSurface)
                .padding(.horizontal, 14).frame(minHeight: 36)
                .background(Capsule().fill((filled ? BucksColor.primary : BucksColor.surfaceContainerHigh).opacity(enabled ? 1 : 0.5)))
        }.buttonStyle(.plain).disabled(!enabled)
    }
}
