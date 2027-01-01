import SwiftUI
import BucksCore

/// Cards seen on one screen, resolved in batches with resolve_cards (one call for everything not yet known). The server decides what
/// each viewer may see, so a card shows today's price and state, or "No longer available". Same as Android's CardCache.
@MainActor @Observable
final class CardCache {
    private(set) var resolved: [CardRef: ResolvedCard] = [:]
    @ObservationIgnored private var asked = Set<CardRef>()
    func want(_ refs: [CardRef]) {
        let fresh = refs.filter { asked.insert($0).inserted }
        guard !fresh.isEmpty else { return }
        Task {
            do { for r in try await Backend.shared.resolveCards(fresh) { resolved[r.ref] = r } }
            catch { fresh.forEach { asked.remove($0) } }
        }
    }
    /// Asks again (after my vote on a post card).
    func refresh(_ ref: CardRef) { asked.remove(ref); want([ref]) }
}

/// The screen for a card's route (resolve_cards: listing/<id>[?item=<id>], job/<id>, post/<id>, chat/<id>?plan=<id>).
func cardRoute(_ route: String?) -> Route? {
    guard let r = route?.trimmingCharacters(in: .whitespaces), let slash = r.firstIndex(of: "/") else { return nil }
    let id = String(r[r.index(after: slash)...].prefix { $0 != "?" })
    guard !id.isEmpty else { return nil }
    switch r[..<slash] { case "listing": return .listing(id); case "job": return .job(id); case "post": return .post(id); case "chat": return .chat(id); default: return nil }
}

func cardKindLabel(_ kind: String) -> String {
    switch kind { case "listing": "Page"; case "item": "Product"; case "job": "Job"; case "plan": "Plan"; default: "Post" }
}
private func cardOpenLabel(_ kind: String) -> String {
    switch kind { case "listing": "Open page"; case "item": "View product"; case "job": "View job"; case "plan": "Open plan"; default: "View post" }
}
private func cardIcon(_ kind: String) -> String {
    switch kind { case "listing": "storefront"; case "item": "shippingbox"; case "job": "briefcase"; case "plan": "calendar"; default: "text.quote" }
}

/// The card inside a chat bubble: what it is, a picture, today's title and state, one action, and ↑ on a post.
struct ChatCardView: View {
    @Environment(AppSession.self) private var session
    let ref: CardRef
    let card: ResolvedCard?
    let fg: Color
    let onOpen: (Route) -> Void
    let onVoted: () -> Void
    /// A long press still opens the message's actions (reply, report, delete), also on a card with no note.
    var onLongPress: () -> Void = {}

    var body: some View {
        let available = card?.available ?? true
        VStack(alignment: .leading, spacing: 0) {
            if let thumb = card?.thumb, available, !thumb.isEmpty, ![".mp4", ".mov", ".pdf"].contains(where: { thumb.lowercased().split(separator: "?").first?.hasSuffix($0) ?? false }) {
                Group {
                    if thumb.hasPrefix("http") {
                        Color.clear.overlay { CachedImage(url: URL(string: thumb)) { p in if case .success(let i) = p { i.resizable().scaledToFill() } else { BucksColor.surfaceContainer } } }.clipped()
                    } else { SignedImage(bucket: "posts", path: thumb) }
                }
                .frame(height: 140).frame(maxWidth: .infinity)
                .clipShape(UnevenRoundedRectangle(topLeadingRadius: 14, topTrailingRadius: 14, style: .continuous))
            }
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 4) {
                    Image(systemName: cardIcon(ref.kind)).font(.system(size: 11, weight: .semibold))
                    Text(cardKindLabel(ref.kind)).bucks(.labelSmall)
                    if card?.state == "SOLD_OUT" { chip("Sold out") } else if card?.state == "CLOSED" { chip("Closed") }
                }.foregroundStyle(fg.opacity(0.75))
                if let card {
                    if !available || (card.state == "CLOSED" && card.title == nil) {
                        Text("No longer available").bucks(.titleSmall).foregroundStyle(fg.opacity(0.8)).padding(.top, 4)
                    } else {
                        if let t = card.title { Text(t).bucks(.titleSmall).fontWeight(.semibold).foregroundStyle(fg).lineLimit(2).padding(.top, 4) }
                        if let s = card.subtitle, !s.isEmpty { Text(s).bucks(.bodySmall).foregroundStyle(fg.opacity(0.8)).lineLimit(3).padding(.top, 2) }
                        if let p = card.price { Text(card.currency.map { Money.format(Double(p), currency: $0) } ?? rupees(p)).bucks(.titleSmall).foregroundStyle(fg).padding(.top, 4) }
                        HStack {
                            if ref.kind == "post" { upButton(card) }
                            Spacer(minLength: 0)
                            Text(cardOpenLabel(ref.kind)).bucks(.labelLarge).fontWeight(.semibold).foregroundStyle(fg)
                        }.padding(.top, 8)
                    }
                } else {
                    Text("…").bucks(.titleSmall).foregroundStyle(fg).padding(.top, 4)
                }
            }.padding(.horizontal, 12).padding(.vertical, 10)
        }
        .frame(minWidth: 220, maxWidth: 280, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(fg.opacity(0.10)))
        .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .onTapGesture { if let card, card.available, let r = cardRoute(card.route) { onOpen(r) } }
        .onLongPressGesture { onLongPress() }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isButton)
        .accessibilityHint(cardOpenLabel(ref.kind))
    }

    private func chip(_ t: String) -> some View {
        Text(t).bucks(.labelSmall).foregroundStyle(fg).padding(.horizontal, 8).padding(.vertical, 2).background(Capsule().fill(fg.opacity(0.16))).padding(.leading, 4)
    }

    private func upButton(_ card: ResolvedCard) -> some View {
        let mine = card.myVote == 1
        return Button {
            guard let me = session.me?.id else { return }
            Task {
                do { try await Backend.shared.vote(postId: ref.id, me: me, vote: mine ? 0 : 1); onVoted() } catch { session.toast(friendlyError(error)) }
            }
        } label: {
            HStack(spacing: 2) {
                Image(systemName: "arrow.up").font(.system(size: 15, weight: .bold))
                if let up = card.up, up > 0 { Text("\(up)").bucks(.labelLarge).fontWeight(mine ? .bold : .regular) }
            }
            .foregroundStyle(fg).padding(.horizontal, 8).padding(.vertical, 4)
            .background(Capsule().fill(mine ? fg.opacity(0.18) : .clear))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Recommend").accessibilityAddTraits(mine ? .isSelected : [])
    }
}
