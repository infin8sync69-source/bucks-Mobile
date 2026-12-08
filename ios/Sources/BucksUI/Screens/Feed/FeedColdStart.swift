import SwiftUI
import BucksCore

/// Cold start (handoff §6b, board "Feed empty and sync suggestions"): with few syncs the Feed is empty, so it explains how it fills up,
/// offers people and pages to sync with (SyncSuggestionLists), then a way to Explore's popular posts.
struct FeedColdStart: View {
    @Environment(Router.self) private var router
    var body: some View {
        VStack(alignment: .leading, spacing: BucksSpace.m) {
            VStack(spacing: 8) {
                Image(systemName: "person.2").font(.system(size: 28, weight: .regular)).foregroundStyle(BucksColor.onSurface)
                    .frame(width: 64, height: 64).background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(BucksColor.surfaceVariant))
                    .accessibilityHidden(true)
                Text("Your Feed fills up as you sync").glass(.bodyStrong).foregroundStyle(BucksColor.onSurface).multilineTextAlignment(.center)
                    .accessibilityAddTraits(.isHeader)
                Text("Sync with people and pages, and their posts and moments show here.").glass(.body).foregroundStyle(BucksColor.onSurfaceVariant)
                    .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity).padding(20)
            .background(RoundedRectangle(cornerRadius: 24, style: .continuous).fill(BucksColor.surface))
            SyncSuggestionLists()
            Button { router.select(.recommended) } label: {
                HStack(spacing: 8) {
                    Text("See what's popular near you").font(.bucks(.labelLarge)).fontWeight(.heavy)
                    Image(systemName: "chevron.right").font(.system(size: 13, weight: .bold)).accessibilityHidden(true)
                }
                .foregroundStyle(BucksColor.onSurface).frame(maxWidth: .infinity, minHeight: 52)
                .background(Capsule().fill(BucksColor.surface)).overlay(Capsule().strokeBorder(BucksColor.outlineVariant, lineWidth: 1))
                .contentShape(Capsule())
            }
            .buttonStyle(.plain).padding(.top, BucksSpace.s)
        }
        .padding(.horizontal, Gutter).padding(.vertical, BucksSpace.m)
    }
}

/// After sign-up (handoff §6b): one screen of sync suggestions, skippable, shown once. Nothing is synced unless tapped.
struct SyncSuggestionsScreen: View {
    static let pendingKey = "bucks.syncSuggestionsPending"
    var onDone: () -> Void
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Spacer()
                Button("Skip", action: onDone).buttonStyle(.plain).font(.bucks(.labelLarge)).fontWeight(.bold).foregroundStyle(BucksColor.onSurface)
                    .padding(.horizontal, Gutter).frame(minHeight: 44)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: BucksSpace.m) {
                    Text("Sync with people and pages").glass(.title).foregroundStyle(BucksColor.onSurface).accessibilityAddTraits(.isHeader)
                    Text("Their posts and moments show in your Feed. Requests to people wait for them to accept; pages sync at once. You can do this later from Feed or You.")
                        .glass(.body).foregroundStyle(BucksColor.onSurfaceVariant).fixedSize(horizontal: false, vertical: true)
                    SyncSuggestionLists(canOpen: false)
                }
                .padding(.horizontal, Gutter).padding(.bottom, 120)
            }
        }
        .pinnedActionBar { PrimaryButton("Done", action: onDone) }
        .bucksBackground()
    }
}

/// People (`suggest_people`) and pages near me (`suggest_listings`) to sync with, each with Sync and its state. Both calls exist on
/// the server; nothing is described as recommended by a sync unless the server counted it.
struct SyncSuggestionLists: View {
    @Environment(AppSession.self) private var session
    @Environment(Router.self) private var router
    /// False on the sign-up screen, where there is no navigation yet: rows then only sync.
    var canOpen = true
    @State private var pages: [ListingSuggestion] = []
    @State private var requested: Set<String> = []

    private var social: SocialStore { session.social }
    private var d: DiscoverStore { session.discover }

    var body: some View {
        VStack(alignment: .leading, spacing: BucksSpace.m) {
            if !social.suggestions.isEmpty {
                GlassSectionLabel("People you may know")
                ForEach(social.suggestions.prefix(6)) { s in
                    let sent = requested.contains(s.id)
                    row(initials: initials(s.name), square: false, title: s.name,
                        detail: s.mutual > 0 ? "\(s.mutual) mutual sync\(s.mutual == 1 ? "" : "s")" : (s.area.isEmpty ? "Lives near you" : s.area),
                        button: sent ? "Requested" : "Sync", on: sent, busy: false,
                        open: { router.push(.person(s.id)) },
                        action: { if !sent { requested.insert(s.id); social.syncWith(s.id, name: s.name) } })
                }
            }
            if !pages.isEmpty {
                GlassSectionLabel("Pages near you")
                ForEach(pages.prefix(6)) { p in
                    let synced = d.isSynced(p.id) || d.pendingSyncs.contains(p.id)
                    row(initials: initials(p.title), square: p.kind == "BUSINESS" || p.kind == "ASSET", title: p.title,
                        detail: [p.category.isEmpty ? nil : p.category,
                                 p.syncedRecommenders > 0 ? "\(p.syncedRecommenders) you sync with recommend" : nil,
                                 p.distanceM.map { formatDistance($0) }].compactMap { $0 }.joined(separator: " · "),
                        button: d.pendingSyncs.contains(p.id) ? "Requested" : synced ? "Synced" : "Sync", on: synced, busy: d.syncing.contains(p.id),
                        open: { router.push(.listing(p.id)) },
                        action: { if d.pendingSyncs.contains(p.id) { d.withdrawSyncRequest(p.id) } else { d.syncListing(p.id, on: !synced) } })
                }
            }
        }
        .task(id: session.me?.id) {
            guard session.me != nil else { return }
            social.refreshSuggestions()
            d.refreshSyncs()
            pages = (try? await Backend.shared.suggestListings(at: session.here)) ?? []
        }
    }

    private func row(initials: String, square: Bool, title: String, detail: String, button: String, on: Bool, busy: Bool,
                     open: @escaping () -> Void, action: @escaping () -> Void) -> some View {
        HStack(spacing: 12) {
            Button(action: open) {
                HStack(spacing: 12) {
                    Text(initials.isEmpty ? "?" : initials).font(.bucks(.labelLarge)).fontWeight(.heavy)
                        .foregroundStyle(square ? BucksColor.onSecondary : BucksColor.onSurface)
                        .frame(width: 44, height: 44)
                        .background(RoundedRectangle(cornerRadius: square ? 14 : 22, style: .continuous).fill(square ? BucksColor.secondary : BucksColor.surfaceVariant))
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(title).glass(.body).foregroundStyle(BucksColor.onSurface).lineLimit(2)
                        if !detail.isEmpty { Text(detail).font(.bucks(.labelMedium)).foregroundStyle(BucksColor.onSurfaceVariant).lineLimit(2) }
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain).disabled(!canOpen)
            Button(action: action) {
                Group {
                    if busy { ProgressView().controlSize(.small) }
                    else { Text(button).font(.bucks(.labelMedium)).fontWeight(.heavy) }
                }
                .foregroundStyle(on ? BucksColor.onSurface : BucksColor.onSecondary)
                .padding(.horizontal, 14).frame(minHeight: 36)
                .background(Capsule().fill(on ? BucksColor.surfaceVariant : BucksColor.secondary))
                .frame(minHeight: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain).disabled(busy)
            .accessibilityLabel(on ? "\(button), \(title)" : "Sync with \(title)")
        }
        .frame(minHeight: 60)
    }
}
