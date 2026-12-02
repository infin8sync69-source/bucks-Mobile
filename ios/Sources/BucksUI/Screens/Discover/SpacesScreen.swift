import SwiftUI
import BucksCore
#if canImport(UIKit)
import UIKit
#endif

/// Deal types and property types of Spaces, mapped onto what ASSET listings already store (studio.sql): `details.mode`
/// is SELL, RENT, LEASE or PG, and the listing's category is one of the Studio property types.
enum SpaceDeal {
    static let all: [(key: String, label: String)] = [("RENT", "Rent"), ("LEASE", "Lease"), ("SELL", "Buy")]
    /// The board's six types, each covering the Studio categories a lister picks from.
    static let types: [(key: String, label: String, categories: Set<String>)] = [
        ("HOME", "Home", ["House", "Flat", "Villa"]),
        ("ROOM", "Room", ["PG / Room"]),
        ("SHOP", "Shop", ["Shop", "Commercial space"]),
        ("OFFICE", "Office", ["Office"]),
        ("WAREHOUSE", "Warehouse", ["Warehouse"]),
        ("LAND", "Land", ["Plot / Land"]),
    ]
    static let propertyCategories: Set<String> = types.reduce(into: Set<String>()) { $0.formUnion($1.categories) }
    /// Rent also shows PG rooms, which are rented.
    static func matches(mode: String, deal: String) -> Bool { mode == deal || (deal == "RENT" && mode == "PG") }
}

/// Spaces browse (design board "Spaces"): property listings to rent, lease or buy, from owners or agents. It reads the same live
/// listing search as Search (ASSET listings near the place) and narrows by deal and type on the phone; nothing new on the server.
struct SpacesScreen: View {
    @Environment(AppSession.self) private var session
    @Environment(Router.self) private var router
    @State private var deal: String
    @State private var picked: Set<String>
    @State private var query = ""
    @State private var hits: [SearchHit] = []
    @State private var loading = true
    @State private var failed = false

    init(deal: String, type: String?) {
        _deal = State(initialValue: deal)
        _picked = State(initialValue: type.map { [$0] } ?? [])
    }

    private var shown: [SearchHit] {
        hits.filter { h in
            guard SpaceDeal.propertyCategories.contains(h.category) else { return false }
            guard SpaceDeal.matches(mode: h.details.str("mode") ?? "", deal: deal) else { return false }
            if picked.isEmpty { return true }
            return SpaceDeal.types.contains { picked.contains($0.key) && $0.categories.contains(h.category) }
        }
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: BucksSpace.m) {
                filters
                if loading && hits.isEmpty {
                    ForEach(0..<3, id: \.self) { _ in SkeletonBox(radius: BucksRadius.large).frame(height: 240) }
                        .accessibilityElement(children: .ignore).accessibilityLabel("Loading spaces")
                } else if failed {
                    LoadError("Check your connection and try again.", title: "Couldn't load spaces") { Task { await load() } }
                } else if !session.locationGranted && session.location.denied {
                    StateView(icon: "location.slash", title: "Bucks can't see where you are", message: "Turn on location to see spaces near you.",
                              primary: (title: "Turn on location", action: { openAppSettings() }))
                }
                if !loading || !hits.isEmpty {
                    if shown.isEmpty && !failed { empty }
                    ForEach(shown) { h in SpaceCard(hit: h) { router.push(.listing(h.id)) } }
                }
            }
            .padding(.horizontal, Gutter).padding(.bottom, BucksSpace.xl)
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            GlassHeader("Spaces", onBack: { router.pop() }) {
                Button { router.push(.listingEdit(id: nil, kind: "ASSET", service: "PROPERTIES")) } label: {
                    Label("List", systemImage: "plus").font(.bucks(.labelLarge)).foregroundStyle(BucksColor.onSurface)
                        .padding(.horizontal, 14).frame(minHeight: 44).bucksGlass(.regular).contentShape(Capsule())
                }
                .buttonStyle(.plain).accessibilityLabel("List a space")
            }
            .background(BucksColor.background.opacity(0.92).ignoresSafeArea(edges: .top))
        }
        .bucksBackground()
        .bucksHideNavigationBar()
        .task(id: query) {
            if !query.isEmpty { try? await Task.sleep(nanoseconds: 350_000_000); if Task.isCancelled { return } }
            await load()
        }
    }

    private var filters: some View {
        VStack(alignment: .leading, spacing: BucksSpace.m) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").font(.system(size: 17, weight: .semibold)).foregroundStyle(BucksColor.onSurface)
                TextField("", text: $query, prompt: Text("Area, street or building").foregroundStyle(BucksColor.onSurfaceVariant))
                    .bucksFont(.bodyLarge).foregroundStyle(BucksColor.onSurface).tint(BucksColor.onSurface).submitLabel(.search)
                    .accessibilityLabel("Search spaces")
            }
            .padding(.horizontal, 16).frame(minHeight: 52)
            .background(Capsule(style: .continuous).fill(BucksColor.surface))
            .overlay(Capsule(style: .continuous).strokeBorder(BucksColor.outline, lineWidth: 1))
            SegmentedControl(SpaceDeal.all.map { (value: $0.key, label: $0.label) }, selection: $deal)
            FilterChips(SpaceDeal.types.map(\.label), selected: Set(SpaceDeal.types.filter { picked.contains($0.key) }.map(\.label))) { label in
                guard let key = SpaceDeal.types.first(where: { $0.label == label })?.key else { return }
                if picked.contains(key) { picked.remove(key) } else { picked.insert(key) }
            }
        }
        .padding(.top, BucksSpace.xs)
    }

    private var emptyAction: (title: String, action: () -> Void) {
        if picked.isEmpty { return (title: "List a space", action: { router.push(.listingEdit(id: nil, kind: "ASSET", service: "PROPERTIES")) }) }
        return (title: "Clear filters", action: { picked = [] })
    }

    private var empty: some View {
        StateView(icon: "building.2", title: "No spaces here yet",
                  message: picked.isEmpty ? "Nothing listed to \(SpaceDeal.all.first { $0.key == deal }?.label.lowercased() ?? "rent") within 25 km. Own or manage one? List it."
                                          : "Try another type, or clear the filters.",
                  primary: emptyAction)
    }

    private func load() async {
        loading = true; failed = false
        do {
            hits = try await Backend.shared.search(query.trimmingCharacters(in: .whitespacesAndNewlines), at: session.here, radiusM: 25_000, kinds: ["ASSET"])
        } catch is CancellationError {
        } catch { failed = true }
        loading = false
    }
}

/// One space: the photo across the card, the price line, the title and the place.
private struct SpaceCard: View {
    let hit: SearchHit
    let onTap: () -> Void
    var body: some View {
        Button(action: onTap) {
            VStack(alignment: .leading, spacing: 0) {
                ZStack(alignment: .topLeading) {
                    ShimmerImage(url: Backend.shared.listingPhoto(hit.photoUrl))
                        .frame(maxWidth: .infinity).frame(height: 170).clipped()
                        .overlay { if hit.photoUrl == nil { Image(systemName: "building.2").font(.system(size: 30, weight: .light)).foregroundStyle(BucksColor.onSurfaceVariant) } }
                    Text(hit.category).font(.bucks(.labelMedium)).fontWeight(.bold).foregroundStyle(BucksColor.onSurface)
                        .padding(.horizontal, 10).frame(minHeight: 28).bucksGlass(.regular).padding(10)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(assetPriceLine(hit.details)).bucks(.titleLarge).foregroundStyle(BucksColor.onSurface)
                    Text(hit.title).bucks(.titleMedium).foregroundStyle(BucksColor.onSurface).lineLimit(2)
                    Muted([spaceListedBy(hit.details), hit.area.isEmpty ? nil : hit.area, formatDistance(hit.distanceM)].compactMap { $0 }.joined(separator: " · "), maxLines: 2)
                }
                .padding(14)
            }
            .background(BucksColor.surface)
            .clipShape(RoundedRectangle(cornerRadius: BucksRadius.large, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: BucksRadius.large, style: .continuous).strokeBorder(BucksColor.outlineVariant, lineWidth: 1))
            .contentShape(RoundedRectangle(cornerRadius: BucksRadius.large, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
    }
}

/// "Listed by owner" / "Listed by agent" from ASSET details.listed_by; nil for listings saved before the field existed.
func spaceListedBy(_ details: JSONValue) -> String? {
    switch details["listed_by"]?.string { case "OWNER": "Listed by owner"; case "AGENT": "Listed by agent"; default: nil }
}

/// The phone's Settings page for Bucks (location permission lives there).
@MainActor func openAppSettings() {
    #if canImport(UIKit)
    if let u = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(u) }
    #endif
}
