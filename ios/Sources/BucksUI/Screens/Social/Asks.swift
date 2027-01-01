import SwiftUI
import BucksCore

// Social wave 1, Brief 2: Ask my Syncs (docs/SOCIAL_WAVE.md; contract docs/SOCIAL_WAVE_CONTRACT.md). Every entry point here is hidden
// while social_asks_on is 0. Shared screens call in through small hooks: AskBadge (post cards), AskGate (the comments sheet),
// AskComposerToggle (the post composer), AskFromSearch (empty search) and AskAlertsToggle (notification settings).
// Same copy as Android (res/values/strings_asks.xml).

@MainActor private var asksOn: Bool { Features.shared.isOn(.socialAsks) }

/// Which posts on screen are asks, from ask_state (feed_v2 has fixed columns). Cards ask for their post; the ids that arrive together
/// go in one call, so a page of the Feed or a profile's posts costs one request. A state is asked again after a minute.
@MainActor @Observable
final class AskStates {
    static let shared = AskStates()
    private(set) var states: [String: AskState] = [:]
    @ObservationIgnored private var askedAt: [String: Date] = [:]
    @ObservationIgnored private var pending: [String] = []
    @ObservationIgnored private var flushing = false
    private init() {}

    func want(_ postId: String) {
        guard asksOn else { return }
        pending.append(postId)
        guard !flushing else { return }
        flushing = true
        Task {
            try? await Task.sleep(nanoseconds: 60_000_000)
            let ids = Asks.due(pending, askedAt: askedAt, now: Date(), ttl: 60)
            pending.removeAll(); flushing = false
            await load(ids)
        }
    }

    /// Asks now (the post screen, before its comments open). Never throws; a failure is asked again next time.
    func load(_ ids: [String]) async {
        guard asksOn, !ids.isEmpty else { return }
        let now = Date(); ids.forEach { askedAt[$0] = now }
        do {
            let rows = try await Backend.shared.askState(ids)
            let got = Dictionary(rows.map { ($0.postId, $0) }, uniquingKeysWith: { a, _ in a })
            for id in ids { states[id] = got[id] }
        } catch { ids.forEach { askedAt.removeValue(forKey: $0) } }
    }

    func set(_ postId: String, answers: Int? = nil, solved: String?? = .none) {
        guard var s = states[postId] else { return }
        if let answers { s.answers = max(0, answers) }
        if case .some(let v) = solved { s.solvedCommentId = v }
        states[postId] = s
    }
}

/// On a post card: "Ask · 3 answers · Solved" when the post is an ask. Nothing otherwise, or while the switch is off.
struct AskBadge: View {
    let postId: String
    var body: some View {
        if asksOn {
            Group {
                if let st = AskStates.shared.states[postId] {
                    HStack(spacing: 6) {
                        Label("Ask", systemImage: "questionmark.bubble").labelStyle(.titleAndIcon).bucksFont(.labelMedium).fontWeight(.semibold)
                            .foregroundStyle(BucksColor.onSurface).padding(.horizontal, 10).padding(.vertical, 4)
                            .background(Capsule().fill(BucksColor.surfaceContainer))
                        Muted(Asks.answersText(st.answers))
                        if st.solved {
                            Muted("·")
                            Label("Solved", systemImage: "checkmark.circle.fill").bucksFont(.labelMedium).fontWeight(.semibold).foregroundStyle(BucksColor.onSurface)
                        }
                    }
                    .padding(.top, 8)
                    .accessibilityElement(children: .combine)
                }
            }
            .task(id: postId) { AskStates.shared.want(postId) }
        }
    }
}

/// In the composer: the "Ask my Syncs" choice (personal posts only). Hidden while the switch is off.
struct AskComposerToggle: View {
    @Binding var isAsk: Bool
    let asPage: Bool
    var body: some View {
        if asksOn && !asPage {
            VStack(alignment: .leading, spacing: 4) {
                BucksChip("Ask my Syncs", selected: isAsk, systemImage: "questionmark.bubble") { isAsk.toggle() }
                if isAsk { Muted("Whoever can see this post can answer. Syncs who turned on ask alerts get a notification.") }
            }.padding(.top, 10)
        }
    }
}

/// Notification settings: the opt-in ask alert (user_settings.notify.asks; an unset key is off).
struct AskAlertsToggle: View {
    let on: Binding<Bool>
    var body: some View {
        if asksOn { SettingsToggleRow("Asks from my Syncs", detail: "At most one a day. Off unless you turn it on.", on: on) }
    }
}

/// A page my Syncs recommended for the question: a count of them, never names (and never from one person).
private struct SuggestionRow: View {
    let s: AskSuggestion
    let onOpen: (String) -> Void
    var body: some View {
        Button { onOpen(s.listingId) } label: {
            HStack(spacing: 12) {
                Avatar(initials: initials(s.title), size: 40, photoUrl: s.photoUrl)
                VStack(alignment: .leading, spacing: 0) {
                    Text(s.title).bucks(.titleSmall).foregroundStyle(BucksColor.onSurface).lineLimit(2)
                    let line = [s.category, s.area].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
                    if !line.isEmpty { Muted(line, maxLines: 1) }
                    if let n = Asks.syncsShown(s.syncsUp) { Muted("↑ by \(n) of your Syncs") }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.padding(.vertical, 8).frame(minHeight: 56).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}

/// Empty search: pages my Syncs recommended for the words (if any), and "Ask my Syncs" with the words filled in.
struct AskFromSearch: View {
    @Environment(AppSession.self) private var session
    @Environment(Router.self) private var router
    let query: String
    @State private var compose = false
    @State private var suggestions: [AskSuggestion] = []
    private var q: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        if asksOn && session.me != nil && q.count >= 2 {
            VStack(spacing: 8) {
                if !suggestions.isEmpty {
                    VStack(alignment: .leading, spacing: 0) {
                        FieldLabel("Recommended by your Syncs")
                        ForEach(suggestions) { s in SuggestionRow(s: s) { router.push(.listing($0)) } }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
                Muted("Nothing listed yet? Your Syncs may know someone.", align: .center)
                SmallButton("Ask my Syncs") { compose = true }
            }
            .padding(.top, 16)
            .task(id: q) {
                try? await Task.sleep(nanoseconds: 250_000_000)
                suggestions = (try? await Backend.shared.askSuggestions(q, at: session.here)) ?? []
            }
            .sheet(isPresented: $compose) { SheetBody { NewPostForm(showTitle: true, initialText: q, asAsk: true) { compose = false } }.feedSheetStyle() }
        }
    }
}

/// The comments sheet's hook: when the post is an ask (and the switch is on), its answers show instead. The state is asked for if it
/// isn't known yet; until then the ordinary comments show.
struct AskGate<Comments: View>: View {
    let postId: String
    @ViewBuilder let comments: () -> Comments
    var body: some View {
        if asksOn, AskStates.shared.states[postId] != nil { AskAnswersView(postId: postId) }
        else { comments().task(id: postId) { if asksOn { AskStates.shared.want(postId) } } }
    }
}

/// An ask's answers: my Syncs' recommended pages first, then the answers in the server's order, and the answer composer.
struct AskAnswersView: View {
    @Environment(AppSession.self) private var session
    @Environment(Router.self) private var router
    @Environment(\.dismiss) private var dismiss
    let postId: String
    @State private var post: PostRow?
    @State private var rows: [AskAnswer] = []
    @State private var loaded = false
    @State private var failed = false
    @State private var suggestions: [AskSuggestion] = []
    @State private var tick = 0
    @State private var note = ""
    @State private var card: (ref: CardRef, title: String)?
    @State private var picking = false
    @State private var sending = false
    @State private var removing: AskAnswer?
    @State private var reporting: ReportTarget?
    @State private var notifying = false
    @State private var notified = false
    @State private var cards = CardCache()

    private var me: String? { session.me?.id }
    private var asker: Bool { post != nil && post?.authorId == me }

    /// Closes the sheet, then opens `route` underneath.
    private func open(_ route: Route) {
        dismiss()
        Task { @MainActor in try? await Task.sleep(nanoseconds: 350_000_000); router.push(route) }
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                SheetBody {
                    Text("Answers").bucks(.titleLarge).foregroundStyle(BucksColor.onSurface)
                        .sheet(item: $reporting) { ReportSheet(target: $0) }
                    if let b = post?.body, !b.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Text(b).bucks(.bodyLarge).foregroundStyle(BucksColor.onSurface).lineLimit(6).padding(.top, 6)
                    }
                    if !suggestions.isEmpty {
                        VStack(alignment: .leading, spacing: 0) {
                            FieldLabel("Recommended by your Syncs")
                            ForEach(suggestions) { s in SuggestionRow(s: s) { open(.listing($0)) } }
                            BucksDivider()
                        }.padding(.top, 14)
                    }
                    if failed && rows.isEmpty {
                        Muted("Couldn't load the answers. Check your connection and try again.").padding(.vertical, 12)
                    } else if loaded && rows.isEmpty {
                        emptyState
                    }
                    ForEach(rows) { a in answerRow(a); BucksDivider() }
                }
            }
            composer
        }
        .background(BucksColor.surface.ignoresSafeArea())
        .task(id: postId) {
            post = try? await Backend.shared.postById(postId)
            let q = post?.body.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if q.count > 1 { suggestions = (try? await Backend.shared.askSuggestions(q, at: session.here)) ?? [] }
        }
        .task(id: tick) { await loadAnswers() }
        .sheet(isPresented: $picking) { AskCardPicker { ref, title in card = (ref, title); picking = false }.feedSheetStyle() }
        .confirmationDialog("Delete answer", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }), titleVisibility: .visible, presenting: removing) { a in
            Button("Delete", role: .destructive) {
                Task { if await session.feed.deleteComment(postId: postId, a.commentId) { AskStates.shared.set(postId, answers: rows.count - 1); tick += 1 } }
            }
        } message: { a in Text(a.note) }
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 10) {
            Muted("No answers yet. Your Syncs see your ask in their Feed.")
            let q = Asks.notifyQuery(post?.body ?? "")
            if me != nil && q.count > 1 {
                SmallButton(notified ? "We'll tell you when one joins nearby." : "Tell me when one joins", tonal: true, enabled: !notifying && !notified) {
                    notifying = true
                    Task {
                        defer { notifying = false }
                        do { _ = try await Backend.shared.wantNotify(q: q, lat: session.here.lat, lng: session.here.lng, radiusM: 25_000); notified = true; session.toast("We'll tell you when one joins nearby.") }
                        catch { session.toast(friendlyError(error)) }
                    }
                }
            }
        }.padding(.vertical, 12)
    }

    private func answerRow(_ a: AskAnswer) -> some View {
        let name = a.authorName ?? session.feed.nameOf(a.authorId)
        let mine = a.authorId == me
        let canRemove = asker || mine
        return HStack(alignment: .top, spacing: 10) {
            Avatar(initials: initials(name), size: 34, photoUrl: a.authorPhoto).opensProfile(a.authorId, name: name, inSheet: true)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    (Text(name).font(.bucks(.titleSmall)).foregroundColor(BucksColor.onSurface) + Text("  \(feedAgo(a.createdAt))").font(.bucks(.bodySmall)).foregroundColor(BucksColor.onSurfaceVariant))
                    if a.solved { Label("Solved", systemImage: "checkmark.circle.fill").bucksFont(.labelMedium).fontWeight(.semibold).foregroundStyle(BucksColor.onSurface) }
                }
                if !a.note.isEmpty { Text(a.note).bucks(.bodyMedium).foregroundStyle(BucksColor.onSurface) }
                if let ref = a.cardRef {
                    ChatCardView(ref: ref, card: cards.resolved[ref], fg: BucksColor.onSurface, onOpen: { open($0) }, onVoted: { cards.refresh(ref) }).padding(.top, 2)
                }
                // How many of my Syncs ↑ what the card points at: a count from 2 up, never names; ↓ is never shown.
                if let n = Asks.syncsShown(a.syncsUp) { Muted("↑ by \(n) of your Syncs") }
                if asker {
                    Button(a.solved ? "Not solved" : "Mark solved") { solve(a) }.buttonStyle(.plain).bucksFont(.labelLarge).foregroundStyle(BucksColor.primary).frame(minHeight: 44)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
            if canRemove || !mine {
                Menu {
                    if canRemove { Button("Delete answer", systemImage: "trash", role: .destructive) { removing = a } }
                    if !mine { Button("Report answer", systemImage: "flag", role: .destructive) { reporting = ReportTarget(kind: "COMMENT", targetId: a.commentId, ownerId: a.authorId, ownerName: name) } }
                } label: {
                    Image(systemName: "ellipsis").font(.system(size: 16)).foregroundStyle(BucksColor.onSurfaceVariant).frame(width: 44, height: 44).contentShape(Rectangle())
                }.menuIndicator(.hidden).buttonStyle(.plain).fixedSize().accessibilityLabel("More")
            }
        }.padding(.vertical, 10)
    }

    /// A note, and optionally a card (needs cards switched on: the server refuses one otherwise).
    private var composer: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let c = card {
                HStack(spacing: 6) {
                    Muted(cardKindLabel(c.ref.kind))
                    Text(c.title).bucks(.titleSmall).foregroundStyle(BucksColor.onSurface).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                    Button { card = nil } label: { Image(systemName: "xmark").frame(width: 44, height: 44).contentShape(Rectangle()) }.buttonStyle(.plain).accessibilityLabel("Remove card")
                }
                .padding(.leading, 12)
                .background(RoundedRectangle(cornerRadius: BucksRadius.medium, style: .continuous).fill(BucksColor.surfaceContainer))
            } else if Features.shared.isOn(.socialCards) {
                Button("Add a page, product, job or post") { picking = true }.buttonStyle(.plain).bucksFont(.labelLarge).foregroundStyle(BucksColor.primary).frame(minHeight: 44)
            }
            HStack(spacing: 8) {
                TextField("", text: $note, prompt: Text("Answer with a note").foregroundStyle(BucksColor.onSurfaceVariant), axis: .vertical)
                    .lineLimit(1...4).font(.bucks(.bodyLarge)).foregroundStyle(BucksColor.onSurface)
                    .padding(.horizontal, 14).padding(.vertical, 14)
                    .background(RoundedRectangle(cornerRadius: BucksRadius.medium, style: .continuous).fill(BucksColor.surface))
                    .overlay(RoundedRectangle(cornerRadius: BucksRadius.medium, style: .continuous).strokeBorder(BucksColor.outline, lineWidth: 1))
                    .onChange(of: note) { _, v in if v.count > 1000 { note = String(v.prefix(1000)) } }
                let ok = me != nil && !sending && Asks.canSend(note: note, card: card?.ref)
                Button(action: send) {
                    Image(systemName: "paperplane.fill").font(.system(size: 18)).foregroundStyle(BucksColor.onPrimary).frame(width: 48, height: 48)
                        .background(Circle().fill(ok ? BucksColor.primary : BucksColor.onSurface.opacity(0.12)))
                }.buttonStyle(.plain).disabled(!ok).accessibilityLabel("Send")
            }
        }.padding(.horizontal, 20).padding(.bottom, 24).padding(.top, 8)
    }

    private func loadAnswers() async {
        do {
            let got = try await Backend.shared.askAnswers(postId)
            rows = got; failed = false
            cards.want(got.compactMap(\.cardRef))
            AskStates.shared.set(postId, answers: got.count, solved: .some(got.first(where: \.solved)?.commentId))
        } catch { failed = true }
        loaded = true
    }

    private func send() {
        guard let me, Asks.canSend(note: note, card: card?.ref), !sending else { return }
        sending = true
        let body = Asks.answerBody(note: note, card: card?.ref, cardTitle: card?.title ?? ""), ref = card?.ref
        Task {
            defer { sending = false }
            do {
                try await Backend.shared.answerAsk(postId, me: me, body: body, card: ref)
                note = ""; card = nil; AskStates.shared.set(postId, answers: rows.count + 1); tick += 1; session.toast("Answer sent.")
            } catch { session.toast(friendlyError(error)) }
        }
    }

    private func solve(_ a: AskAnswer) {
        let to: String? = a.solved ? nil : a.commentId
        Task {
            do {
                try await Backend.shared.markSolved(postId, commentId: to)
                AskStates.shared.set(postId, solved: .some(to)); tick += 1
                session.toast(to == nil ? "No longer marked solved." : "Marked as solved.")
            } catch { session.toast(friendlyError(error)) }
        }
    }
}

/// Choose what an answer points at: search pages (search_listings), or paste a bucks.app link to a page, product, job or post.
struct AskCardPicker: View {
    @Environment(AppSession.self) private var session
    let onPick: (CardRef, String) -> Void
    @State private var q = ""
    @State private var hits: [SearchHit] = []
    @State private var searched = false
    @State private var link = ""
    @State private var checking = false

    var body: some View {
        ScrollView {
            SheetBody {
                Text("Add to your answer").bucks(.titleLarge).foregroundStyle(BucksColor.onSurface)
                BucksField($q, placeholder: "Search pages").padding(.top, 12)
                ForEach(hits) { h in
                    Button { onPick(CardRef("listing", h.id), h.title) } label: {
                        HStack(spacing: 10) {
                            Avatar(initials: initials(h.title), size: 32, photoUrl: h.photoUrl)
                            VStack(alignment: .leading, spacing: 0) {
                                Text(h.title).bucks(.titleSmall).foregroundStyle(BucksColor.onSurface).lineLimit(1)
                                let line = [h.category, h.area].filter { !$0.isEmpty }.joined(separator: " · ")
                                if !line.isEmpty { Muted(line, maxLines: 1) }
                            }.frame(maxWidth: .infinity, alignment: .leading)
                        }.padding(.vertical, 6).frame(minHeight: 48).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
                if searched && hits.isEmpty { Muted("No pages match.").padding(.vertical, 6) }
                BucksField($link, placeholder: "Or paste a bucks.app link").padding(.top, 12)
                SmallButton("Use link", enabled: !link.trimmingCharacters(in: .whitespaces).isEmpty && !checking) { useLink() }.padding(.top, 8)
            }
        }
        .background(BucksColor.surface.ignoresSafeArea())
        .task(id: q) {
            let t = q.trimmingCharacters(in: .whitespacesAndNewlines)
            guard t.count >= 2 else { hits = []; searched = false; return }
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard !Task.isCancelled else { return }
            var seen = Set<String>()
            hits = Array(((try? await Backend.shared.search(t, at: session.here, radiusM: 50_000)) ?? []).filter { seen.insert($0.id).inserted }.prefix(8))
            searched = true
        }
    }

    private func useLink() {
        guard let ref = Asks.cardFromLink(link) else { session.toast("That isn't a link to a page, product, job or post on Bucks."); return }
        checking = true
        Task {
            defer { checking = false }
            // The server checks what I can see; a card I can't see (or that was removed) isn't offered.
            do {
                if let c = try await Backend.shared.resolveCards([ref]).first, c.available, let t = c.title { onPick(ref, t) }
                else { session.toast("No longer available") }
            } catch { session.toast(friendlyError(error)) }
        }
    }
}
