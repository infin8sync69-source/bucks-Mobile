import SwiftUI
import BucksCore

/// "People you may know" inside Explore › All (PEOPLE_DISCOVERY_AUDIT B2, QA BUG-086): a row of cards above the posts with photo, name,
/// "N mutual" (or nothing: suggest_people has no radius, so it never claims someone lives near you), Sync, and Not now. Same as Android.
/// Who shows is decided by ExplorePeople.pick.
struct ExplorePeopleRow: View {
    @Environment(AppSession.self) private var session
    @Environment(Router.self) private var router
    let people: [PersonSuggestion]
    let onNotNow: (String) -> Void
    @State private var sent: Set<String> = []

    private var social: SocialStore { session.social }

    private enum State_ { case none, sent, incoming, synced }
    private func state(_ id: String) -> State_ {
        if social.synced.contains(where: { $0.id == id }) { return .synced }
        if social.incoming.contains(where: { $0.id == id }) { return .incoming }
        return sent.contains(id) ? .sent : .none
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("People you may know").bucks(.titleMedium).foregroundStyle(BucksColor.onSurface)
                .padding(.horizontal, Gutter).padding(.top, 6).padding(.bottom, 8).accessibilityAddTraits(.isHeader)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) { ForEach(people) { p in card(p) } }.padding(.horizontal, Gutter)
            }
        }
        .padding(.bottom, 10)
    }

    private func card(_ p: PersonSuggestion) -> some View {
        let st = state(p.id)
        let filled = st == .none || st == .incoming
        let label = switch st { case .synced: "Synced"; case .sent: "Requested"; case .incoming: "Accept"; case .none: "Sync" }
        return VStack(spacing: 0) {
            Button { router.push(.person(p.id)) } label: {
                VStack(spacing: 0) {
                    Avatar(initials: initials(p.name), size: 64, photoUrl: social.photoOf(p.id))
                    Text(p.name).font(.bucks(.labelLarge)).fontWeight(.semibold).foregroundStyle(BucksColor.onSurface)
                        .lineLimit(1).multilineTextAlignment(.center).padding(.top, 8)
                    Text(p.mutual > 0 ? "\(p.mutual) mutual" : " ").font(.bucks(.labelMedium)).foregroundStyle(BucksColor.onSurfaceVariant).lineLimit(1)
                }
                .frame(maxWidth: .infinity).contentShape(Rectangle())
            }
            .buttonStyle(.plain).accessibilityElement(children: .combine)
            Button {
                if st == .incoming { social.acceptSync(p.id) } else { sent.insert(p.id); social.syncWith(p.id, name: p.name) }
            } label: {
                Text(label).font(.bucks(.labelLarge)).fontWeight(.heavy)
                    .foregroundStyle(filled ? BucksColor.surface : BucksColor.onSurface)
                    .frame(maxWidth: .infinity, minHeight: 40)
                    .background(Capsule().fill(filled ? BucksColor.onSurface : BucksColor.surfaceContainerHigh))
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain).disabled(!filled).padding(.top, 10)
            .accessibilityLabel(filled ? "\(label): \(p.name)" : "\(label), \(p.name)")
        }
        .padding(12).frame(width: 156)
        .background(RoundedRectangle(cornerRadius: BucksCorner.card, style: .continuous).fill(BucksColor.surfaceContainer))
        .overlay(alignment: .topTrailing) {
            Button { onNotNow(p.id) } label: {
                Image(systemName: "xmark").font(.system(size: 13, weight: .semibold)).foregroundStyle(BucksColor.onSurfaceVariant)
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain).accessibilityLabel("Not now: \(p.name)")
        }
    }
}
