import SwiftUI
import BucksCore

private let rideWords = try? NSRegularExpression(pattern: "\\b(auto|cab|taxi|ride|rickshaw|bike|scooter|commute|vehicle|tempo|van)\\b", options: .caseInsensitive)

private struct AskAiSeed: Identifiable { let id = UUID(); let query: String; var spoken = false }

/// Home's search bar mic: Search opens already listening (set by Home, taken once here).
@MainActor enum SearchHandoff { static var listen = false }

/// How results are ordered: the server's best match, nearest first, or most recommended first.
private enum SearchSort: String, CaseIterable {
    case best, nearest, recommended
    var label: String { switch self { case .best: "Best match"; case .nearest: "Nearest"; case .recommended: "Most recommended" } }
}

/// Cloud search over live listings near me. Typing searches after a 300 ms pause; an empty query browses everything nearby.
/// Under the field, one line: what the search covers, then Sort (best match, nearest, most recommended) and Filter (kind, distance,
/// open now; a sheet that searches at once). The pills that used to sit here took two rows above the results.
struct CloudSearchScreen: View {
    @Environment(AppSession.self) private var session
    @Environment(Router.self) private var router
    @FocusState private var focused: Bool
    @State private var started = false
    @State private var places: [MapServices.PlaceHit] = []
    @State private var people: [PersonHit] = []
    @State private var aiSeed: AskAiSeed?
    @State private var recognizer = VoiceRecognizer()
    @State private var sort: SearchSort = .best
    @State private var filtering = false
    /// List or map (QA BUG-072): on the map every result is a dot, the nearest with a small label; a tap opens its card.
    @State private var onMap = false

    private var d: DiscoverStore { session.discover }

    private var wantsRide: Bool {
        if d.kind == .drivers { return true }
        let q = d.query
        return rideWords?.firstMatch(in: q, range: NSRange(q.startIndex..., in: q)) != nil
    }

    var body: some View {
        @Bindable var d = session.discover
        // Glass Search (design board "Search"): a back capsule and the field with an ink ring on a frosted bar; under it the filters,
        // then the sections Places, On Bucks, People and Saved.
        ContentColumn {
            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    GlassIconButton("arrow.left", label: "Back") { router.pop() }
                    field(query: $d.query)
                }
                .padding(.horizontal, Gutter).padding(.top, 8).padding(.bottom, 12)
                toolsRow
                if let st = d.service.flatMap({ session.services.state($0) }), st.delivery, !st.deliveryNow {
                    Notice("No Bucks drivers are online near you right now. Order for pickup, or from shops with their own drivers.").padding(.horizontal, Gutter).padding(.top, 10)
                }
                // Fixed-height slot so the list doesn't jump while a search runs.
                ZStack { if d.searching { ProgressView().progressViewStyle(.linear).tint(BucksColor.onSurface) } }
                    .frame(height: 12).padding(.horizontal, Gutter).padding(.vertical, 4)
                if onMap && !d.results.isEmpty { SearchResultsMap(results: d.results, center: session.mePos) } else { results }
            }
            .frame(maxHeight: .infinity, alignment: .top)
        }
        .bucksBackground()
        .bucksHideNavigationBar()
        .onChange(of: d.results.count) { _, n in if PreviewHooks.searchMap && n > 0 { onMap = true } }
        // A query typed on Home or Services arrives through the store; take it once, then it's ours.
        .task(id: d.query) {
            if !started {
                started = true
                if let q = d.takePendingQuery() { d.query = q; return }
                if SearchHandoff.listen { SearchHandoff.listen = false; listen() } else { focused = true }
                d.refreshSyncs()
            }
            if !d.query.isEmpty, d.query.trimmingCharacters(in: .whitespaces).count > 0 { try? await Task.sleep(nanoseconds: 300_000_000); if Task.isCancelled { return } }
            d.search()
        }
        // Places (streets, landmarks, towns) from the map search sit under the same bar; tapping one opens it on the map with directions.
        .task(id: d.query) {
            places = []
            let q = d.query.trimmingCharacters(in: .whitespacesAndNewlines)
            guard q.count >= 3 else { return }
            try? await Task.sleep(nanoseconds: 600_000_000)
            if Task.isCancelled { return }
            places = Array(await MapServices.search(q, near: session.here).prefix(4))
        }
        .sheet(item: $aiSeed) { s in AskAiSheet(initialQuery: s.query, spokenQuery: s.spoken) }
        .sheet(isPresented: $filtering) { ScrollView { filterSheet }.background(BucksColor.surface.ignoresSafeArea()).bucksSheet(.medium) }
    }

    private func field(query: Binding<String>) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").font(.system(size: 18, weight: .semibold)).foregroundStyle(BucksColor.onSurface)
            TextField("", text: query, prompt: Text(recognizer.listening ? (recognizer.partial.isEmpty ? "Listening…" : recognizer.partial) : "Search or ask anything").foregroundStyle(BucksColor.onSurfaceVariant))
                .bucksFont(.bodyLarge).fontWeight(.semibold).foregroundStyle(BucksColor.onSurface).tint(BucksColor.onSurface).focused($focused)
                .submitLabel(.search).onSubmit {
                    let q = d.query.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !q.isEmpty, isAgentQuery(q) { aiSeed = AskAiSeed(query: q) } else { d.search() }
                }
                .accessibilityLabel("Search")
            if !d.query.isEmpty {
                Button { d.clear() } label: {
                    Image(systemName: "xmark").font(.system(size: 13, weight: .bold)).foregroundStyle(BucksColor.onSurface)
                        .frame(width: 36, height: 36).background(Circle().fill(BucksColor.glassWash)).frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityLabel("Clear search")
            }
            // The assistant lives in this bar: the mic is part of it (the phone's own speech recognition; no audio leaves the phone).
            if d.query.isEmpty { VoiceInputButton(recognizer: recognizer) { heard in heardText(heard) } }
        }
        .padding(.leading, 16).padding(.trailing, 4).frame(minHeight: 52)
        .background(Capsule(style: .continuous).fill(BucksColor.surface))
        .overlay(Capsule(style: .continuous).strokeBorder(focused ? BucksColor.onSurface : BucksColor.outline, lineWidth: focused ? 2 : 1))
    }

    /// How many filters differ from the defaults (All, 10 km, any time): shown on the Filter button.
    private var activeFilters: Int {
        (d.kind != .all || d.service != nil ? 1 : 0) + (d.radiusKm != 10 ? 1 : 0) + (d.openNow ? 1 : 0)
    }

    /// One line under the field: what is being searched, then the Sort and Filter buttons.
    private var toolsRow: some View {
        HStack(spacing: 8) {
            Text(scopeText).bucks(.bodySmall).foregroundStyle(BucksColor.onSurfaceVariant).lineLimit(1).minimumScaleFactor(0.85)
                .frame(maxWidth: .infinity, alignment: .leading)
            Menu {
                Picker("Sort", selection: $sort) { ForEach(SearchSort.allCases, id: \.self) { Text($0.label).tag($0) } }
            } label: {
                toolFace("arrow.up.arrow.down", sort == .best ? "Sort" : sort.label, on: sort != .best)
            }
            .accessibilityLabel("Sort, \(sort.label)")
            Button { filtering = true } label: {
                toolFace("line.3.horizontal.decrease", activeFilters > 0 ? "Filter · \(activeFilters)" : "Filter", on: activeFilters > 0)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(activeFilters > 0 ? "Filter, \(activeFilters) on" : "Filter")
            if !d.results.isEmpty {
                Button { onMap.toggle() } label: { toolFace(onMap ? "list.bullet" : "map", onMap ? "List" : "Map", on: onMap) }
                    .buttonStyle(.plain).accessibilityLabel(onMap ? "Show results as a list" : "Show results on the map")
            }
        }
        .padding(.horizontal, Gutter)
    }

    /// "All · 10 km", "Shops · 3 km · open now": short enough to sit beside Sort and Filter on a small phone.
    private var scopeText: String {
        let what = d.service.flatMap(serviceDef)?.label ?? d.kind.label
        return "\(what) · \(d.radiusKm) km" + (d.openNow ? " · open now" : "")
    }

    private func toolFace(_ icon: String, _ text: String, on: Bool) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon).font(.system(size: 14, weight: .semibold)).accessibilityHidden(true)
            Text(text).bucks(.labelLarge).lineLimit(1)
        }
        .foregroundStyle(on ? BucksColor.onSecondary : BucksColor.onSurface)
        .padding(.horizontal, 12).frame(minHeight: 40)
        .background(Capsule().fill(on ? BucksColor.secondary : BucksColor.surface))
        .overlay(Capsule().strokeBorder(on ? Color.clear : BucksColor.outlineVariant, lineWidth: 1))
        .contentShape(Capsule())
    }

    /// The filters, in a sheet: kind, distance and (with search_v2) open now. Each change searches at once.
    private var filterSheet: some View {
        SheetBody {
            HStack {
                Text("Filter").bucks(.headlineSmall).foregroundStyle(BucksColor.onSurface).accessibilityAddTraits(.isHeader)
                Spacer()
                if activeFilters > 0 {
                    Button("Reset") {
                        d.useService(nil); d.selectKind(.all); d.openNow = false
                        if d.radiusKm != 10 { d.setRadius(10) } else { d.search() }
                    }.buttonStyle(.plain).bucksFont(.labelLarge).foregroundStyle(BucksColor.primary)
                }
            }
            GlassSectionLabel("Show").padding(.top, 16).padding(.bottom, 6)
            FlowLayout(spacing: 8) {
                Group {
                    // Opened from a Services tile: that service is the first chip; tapping it widens the search to everything.
                    if let key = d.service, let def = serviceDef(key) {
                        BucksChip("\(def.label) ✕", selected: true, systemImage: def.icon) { d.useService(nil); d.search() }
                    }
                    ForEach(KindFilter.allCases, id: \.self) { k in
                        BucksChip(k.label, selected: d.kind == k && d.service == nil, systemImage: k.kinds?.first.map(kindIcon)) { d.useService(nil); d.selectKind(k); d.search() }
                    }
                }
            }
            GlassSectionLabel("Within").padding(.top, 16).padding(.bottom, 6)
            FlowLayout(spacing: 8) {
                ForEach(radiusChoices, id: \.self) { km in BucksChip("\(km) km", selected: d.radiusKm == km) { d.setRadius(km) } }
            }
            // Phase 1b (D4, search_v2 switch): pages whose owner has them open right now.
            if Features.shared.isOn(.searchV2) {
                GlassSectionLabel("When").padding(.top, 16).padding(.bottom, 6)
                BucksChip("Open now", selected: d.openNow, systemImage: "clock") { d.openNow.toggle(); d.search() }
            }
            PrimaryButton("Show results") { filtering = false }.padding(.top, 24)
        }
    }

    /// The chosen order; best match keeps the server's order.
    private func sorted(_ list: [SearchHit]) -> [SearchHit] {
        switch sort {
        case .best: list
        case .nearest: list.sorted { $0.distanceM < $1.distanceM }
        case .recommended: list.sorted { ($0.trustUp - $0.trustDown, -$0.distanceM) > ($1.trustUp - $1.trustDown, -$1.distanceM) }
        }
    }

    private var results: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if !session.locationGranted {
                    Notice("Turn on location to see what's near you. Until then, results are around Jayanagar.").padding(.horizontal, Gutter).padding(.vertical, 4)
                }
                if wantsRide {
                    NearbyVehiclesSearchCard(
                        query: d.query,
                        onBookSingle: { opt in
                            session.setRideKind(opt.vehicle)
                            session.startRide()
                            session.dispatch.selectOnly(opt.pick)
                            router.push(.destination)
                        },
                        onRingAll: { kind in
                            session.dispatch.clearPicks()
                            startRide(session, router, kind: kind)
                        }
                    )
                }
                // A question or a task: "Ask Bucks" comes first; any other words get it after the results.
                if typed && isAgentQuery(trimmed) { askRow(about: false) }
                if typed { grouped } else { browse }
                if typed && !isAgentQuery(trimmed) && trimmed.count >= 2 { askRow(about: true) }
            }.padding(.bottom, 24)
        }.scrollDismissesKeyboard(.interactively)
    }

    private var typed: Bool { !d.query.trimmingCharacters(in: .whitespaces).isEmpty }
    private var trimmed: String { d.query.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func askRow(about: Bool) -> some View {
        Button { aiSeed = AskAiSeed(query: trimmed) } label: {
            HStack(spacing: 12) {
                Image(systemName: "sparkles").font(.system(size: 16, weight: .semibold)).foregroundStyle(BucksColor.onSurface)
                    .frame(width: 40, height: 40).background(Circle().fill(BucksColor.surfaceVariant))
                VStack(alignment: .leading, spacing: 2) {
                    Text(about ? "Ask Bucks about “\(trimmed)”" : "Ask Bucks: “\(trimmed)”").font(.bucks(.titleSmall)).fontWeight(.bold).foregroundStyle(BucksColor.onSurface).lineLimit(2)
                    Muted("Answers in your language; bookings still need your OK")
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, Gutter).padding(.vertical, 10).contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityLabel(about ? "Ask Bucks about \(trimmed)" : "Ask Bucks: \(trimmed)")
    }

    @MainActor private func listen() {
        recognizer.toggle(lang: VoiceSettings.shared.lang, onResult: { heardText($0) }, onError: { session.toast($0) })
    }

    /// Spoken: a question or a task goes to the assistant (answered aloud); a word or a name fills the bar and searches.
    @MainActor private func heardText(_ heard: String) {
        if isAgentQuery(heard) { aiSeed = AskAiSeed(query: heard, spoken: true) } else { d.query = heard; d.search() }
    }

    // MARK: typed: result cards grouped, groups ordered by best match (Search board; audit §6.5)

    private enum ResultGroup: String, CaseIterable { case products, businesses, pros, drivers, spaces, people, places, ships }

    /// Nearby results; with search_v2 (D3) shipped-only results leave the groups and come last as "Ships to you".
    private var local: [SearchHit] { d.results.filter { $0.section != "SHIPS" } }

    private func hits(_ g: ResultGroup) -> [SearchHit] { sorted(groupHits(g)) }

    private func groupHits(_ g: ResultGroup) -> [SearchHit] {
        switch g {
        case .products: local.filter { $0.matchedItem != nil }
        case .businesses: local.filter { $0.kind == "BUSINESS" }
        case .pros: local.filter { $0.kind == "SKILL" }
        case .drivers: local.filter { $0.kind == "DRIVER" }
        case .spaces: local.filter { $0.kind == "ASSET" }
        case .ships: d.results.filter { $0.section == "SHIPS" }
        case .people, .places: []
        }
    }

    private func best(_ g: ResultGroup) -> Int {
        let q = d.query
        switch g {
        case .products: return hits(g).map { SearchMatch.score(q, [$0.matchedItem ?? ""]) }.max() ?? -1
        case .people: return people.isEmpty ? -1 : people.map { SearchMatch.score(q, [$0.name, $0.shortCode]) }.max() ?? -1
        case .places: return places.isEmpty ? -1 : places.map { SearchMatch.score(q, [$0.name]) }.max() ?? -1
        default: return hits(g).isEmpty ? -1 : hits(g).map { SearchMatch.score(q, [$0.title, $0.category]) }.max() ?? -1
        }
    }

    /// Best match first (audit §6.5); "Ships to you" is always after everything local (D3).
    private var groupOrder: [ResultGroup] { SearchMatch.order(ResultGroup.allCases.filter { $0 != .ships }.map { (key: $0, best: best($0)) }) + [.ships] }

    @ViewBuilder private var grouped: some View {
        ForEach(groupOrder, id: \.self) { g in
            switch g {
            case .people:
                // People keep their cards (sync and message right there); the section loads itself and reports back for the order.
                PeopleResults(query: d.query) { people = $0 }.padding(.horizontal, Gutter)
            case .places: placesSection
            default: cardRowIfAny(g)
            }
        }
        if d.searched && !d.searching && d.results.isEmpty { EmptyResults() }
        savedPlaces
    }

    private func title(_ g: ResultGroup) -> String {
        switch g {
        case .products: "Products and services"; case .businesses: "Businesses"; case .pros: "Professionals"
        case .drivers: "Drivers"; case .spaces: "Spaces"; case .people: "People"; case .places: "Places"; case .ships: "Ships to you"
        }
    }

    @ViewBuilder private func cardRowIfAny(_ g: ResultGroup) -> some View {
        let list = hits(g)
        if !list.isEmpty { cardRow(g, list) }
    }

    private func cardRow(_ g: ResultGroup, _ list: [SearchHit]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(title(g)).glass(.bodyStrong).foregroundStyle(BucksColor.onSurface).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                Text(list.count == 1 ? "1 result" : "\(list.count) results").font(.bucks(.labelMedium)).foregroundStyle(BucksColor.onSurfaceVariant)
            }
            .padding(.horizontal, Gutter)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 10) {
                    ForEach(list) { h in
                        if g == .products { ProductHitCard(hit: h) { router.push(.listing(h.id)) } }
                        else { PageHitCard(hit: h) { router.push(.listing(h.id)) } }
                    }
                }
                .padding(.horizontal, Gutter)
            }
        }
        .padding(.top, 14)
    }

    // MARK: empty query: what's nearby, as before

    @ViewBuilder private var browse: some View {
                HStack(alignment: .firstTextBaseline) {
                    GlassSectionLabel("On Bucks nearby")
                    if !d.results.isEmpty { Text("\(d.results.count) within \(d.radiusKm) km").bucks(.bodySmall).foregroundStyle(BucksColor.onSurfaceVariant).fixedSize() }
                }.padding(.horizontal, Gutter).padding(.bottom, 4)
                ForEach(sorted(d.results)) { h in DiscoverListingCard(hit: h).padding(.horizontal, Gutter).padding(.bottom, 12) }
                if d.searched && !d.searching && d.results.isEmpty { EmptyResults() }
                savedPlaces
    }

    @ViewBuilder private var placesSection: some View {
                // Places: a tap books a ride there (Home › Search a place › Book a ride); the trailing button opens directions instead.
                if !places.isEmpty {
                    GlassSectionLabel("Places").padding(.horizontal, Gutter)
                    ForEach(places, id: \.self) { h in
                        ListRow(h.name, subtitle: h.detail, onTap: { session.startRide(); session.chooseDestPlace(h.name, at: h.at); router.push(.chooseRide) },
                                leading: { RowIcon("mappin.and.ellipse") }, trailing: {
                            Button { MapsPick.place = h; router.push(.maps) } label: {
                                Image(systemName: "arrow.triangle.turn.up.right.diamond").font(.system(size: 17, weight: .medium)).foregroundStyle(BucksColor.onSurface)
                                    .frame(width: 44, height: 44).contentShape(Rectangle())
                            }.buttonStyle(.plain).accessibilityLabel("Directions to \(h.name)")
                        })
                        BucksDivider().padding(.leading, Gutter + 54)
                    }
                }
    }

    /// Places starred in the ride flow; a tap books a ride there.
    @ViewBuilder private var savedPlaces: some View {
        let saved = session.savedPlaces.compactMap { n in Geo.place(named: n).map { (name: n, at: $0) } }
        if !saved.isEmpty {
            GlassSectionLabel("Saved").padding(.horizontal, Gutter)
            ForEach(saved, id: \.name) { p in
                ListRow(p.name, subtitle: "Saved place · " + String(format: "%.1f km", Geo.distanceKm(session.mePos, p.at)),
                        onTap: { session.startRide(); session.chooseDestPlace(p.name, at: p.at); router.push(.chooseRide) },
                        leading: { RowIcon("bookmark") })
            }
        }
    }
}

/// A matched product or service: the page's photo (items have none in search_listings), the item, the page and how far. No price: the
/// search gives the page's cheapest item (min_price), not this item's, so the two are never joined. No item "% recommend" either: that
/// would take one product_ratings_summary call per page.
private struct ProductHitCard: View {
    let hit: SearchHit; let onTap: () -> Void
    var body: some View {
        Button(action: onTap) {
            VStack(alignment: .leading, spacing: 0) {
                ShimmerImage(url: Backend.shared.listingPhoto(hit.photoUrl)).frame(width: 150, height: 96).clipped()
                    .overlay { if hit.photoUrl == nil { Image(systemName: "bag").font(.system(size: 22, weight: .light)).foregroundStyle(BucksColor.onSurfaceVariant) } }
                VStack(alignment: .leading, spacing: 2) {
                    Text(hit.matchedItem ?? hit.title).font(.bucks(.labelLarge)).fontWeight(.heavy).foregroundStyle(BucksColor.onSurface).lineLimit(2)
                    Text([hit.title, formatDistance(hit.distanceM)].filter { !$0.isEmpty }.joined(separator: " · ")).font(.bucks(.labelMedium))
                        .foregroundStyle(BucksColor.onSurfaceVariant).lineLimit(2)
                }
                .padding(.horizontal, 12).padding(.vertical, 10)
            }
            .frame(width: 150, alignment: .leading)
            .background(BucksColor.surface)
            .clipShape(RoundedRectangle(cornerRadius: BucksCorner.card, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: BucksCorner.card, style: .continuous).strokeBorder(BucksColor.outlineVariant, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityElement(children: .combine)
    }
}

/// A business, professional, driver or space: initials or photo, name, category and distance, and its ↑ share with the vote count.
private struct PageHitCard: View {
    let hit: SearchHit; let onTap: () -> Void
    var body: some View {
        let votes = hit.trustUp + hit.trustDown
        Button(action: onTap) {
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: hit.kind == "BUSINESS" || hit.kind == "ASSET" ? 14 : 22, style: .continuous).fill(BucksColor.secondary)
                    if let u = Backend.shared.listingPhoto(hit.photoUrl) { ShimmerImage(url: u) }
                    else { Text(initials(hit.title).isEmpty ? "?" : initials(hit.title)).font(.bucks(.labelLarge)).fontWeight(.heavy).foregroundStyle(BucksColor.onSecondary) }
                }
                .frame(width: 44, height: 44)
                .clipShape(RoundedRectangle(cornerRadius: hit.kind == "BUSINESS" || hit.kind == "ASSET" ? 14 : 22, style: .continuous))
                .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(hit.title).font(.bucks(.labelLarge)).fontWeight(.heavy).foregroundStyle(BucksColor.onSurface).lineLimit(2)
                    Text([hit.category, formatDistance(hit.distanceM)].filter { !$0.isEmpty }.joined(separator: " · ")).font(.bucks(.labelMedium))
                        .foregroundStyle(BucksColor.onSurfaceVariant).lineLimit(2)
                    if let why = whyLine(hit.why) { Text(why).font(.bucks(.labelMedium)).foregroundStyle(BucksColor.onSurfaceVariant).lineLimit(2) }
                    if votes > 0 {
                        HStack(spacing: 3) {
                            Image(systemName: "arrow.up").font(.system(size: 10, weight: .bold)).accessibilityHidden(true)
                            Text("\(hit.trustUp * 100 / votes)% · \(votes)").font(.bucks(.labelMedium)).fontWeight(.bold)
                        }
                        .foregroundStyle(BucksColor.onSurface)
                        .accessibilityElement(children: .ignore).accessibilityLabel("\(hit.trustUp * 100 / votes) percent recommend, \(votes) votes")
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(12).frame(width: 230, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: BucksCorner.card, style: .continuous).fill(BucksColor.surface))
            .overlay(RoundedRectangle(cornerRadius: BucksCorner.card, style: .continuous).strokeBorder(BucksColor.outlineVariant, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityElement(children: .combine)
    }
}

/// search_v2's reasons in words (D1, D4): people I sync with who recommend it, open now. Distance and the matched item already show.
/// Recommendations from under-18s are never counted or named by the server.
func whyLine(_ why: [String]) -> String? {
    let parts: [String] = why.compactMap { w in
        if w == "OPEN_NOW" { return "Open now" }
        if w.hasPrefix("SYNCED:"), let n = Int(w.dropFirst(7)), n > 0 { return n == 1 ? "1 person you sync with recommends" : "\(n) people you sync with recommend" }
        return nil
    }
    return parts.isEmpty ? nil : parts.joined(separator: " · ")
}

private struct NearbyVehiclesSearchCard: View {
    @Environment(AppSession.self) private var session
    let query: String
    var onBookSingle: (RideOption) -> Void
    var onRingAll: (VehicleKind) -> Void

    @State private var selectedKind: VehicleKind?
    @State private var cheapestFirst = false
    @State private var loading = false

    private var filtered: [RideOption] {
        let base = selectedKind.map { k in session.dispatch.rideOptions.filter { $0.vehicle == k } } ?? session.dispatch.rideOptions
        return cheapestFirst
            ? base.sorted { ($0.base + $0.perKm * 3, $0.distanceM) < ($1.base + $1.perKm * 3, $1.distanceM) }
            : base.sorted { $0.distanceM < $1.distanceM }
    }

    var body: some View {
        let q = query.lowercased()
        let ringKind = selectedKind ?? (q.contains("cab") || q.contains("taxi") ? .cab : (q.contains("bike") || q.contains("scooter") ? .bike : .auto))
        let list = filtered
        return BucksCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(list.isEmpty ? "Nearby online vehicles" : "\(list.count) \(list.count == 1 ? "vehicle" : "vehicles") online nearby")
                        .bucks(.titleMedium).foregroundStyle(BucksColor.onSurface)
                    Spacer()
                    if loading { ProgressView().controlSize(.small) }
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        BucksChip("All", selected: selectedKind == nil) { selectedKind = nil }
                        ForEach(VehicleKind.allCases, id: \.self) { k in
                            BucksChip(k.label, selected: selectedKind == k) { selectedKind = k }
                        }
                    }
                }
                HStack(spacing: 6) {
                    BucksChip("Nearest", selected: !cheapestFirst) { cheapestFirst = false }
                    BucksChip("Lowest price", selected: cheapestFirst) { cheapestFirst = true }
                    Spacer()
                }
                if list.isEmpty {
                    Muted("No drivers online in this filter right now. Tap Ring all to notify nearby drivers or pick a destination first.")
                } else {
                    ForEach(list.prefix(8)) { o in
                        HStack(spacing: 10) {
                            Image(systemName: o.vehicle.systemImage).font(.system(size: 18)).foregroundStyle(BucksColor.primary).frame(width: 24)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("\(o.model.isEmpty ? o.vehicle.label : o.model) · \(o.plate)")
                                    .bucks(.titleSmall).foregroundStyle(BucksColor.onSurface).lineLimit(1)
                                Text("₹\(o.base) + ₹\(o.perKm)/km · \(o.distanceText) · \(o.minutesAway) min")
                                    .bucks(.bodySmall).foregroundStyle(BucksColor.onSurfaceVariant).lineLimit(1)
                            }.frame(maxWidth: .infinity, alignment: .leading)
                            SmallButton("Book") { onBookSingle(o) }
                        }
                        .padding(.vertical, 4)
                        BucksDivider()
                    }
                }
                SmallButton("Ring all \(ringKind.label.lowercased())s nearby · First to accept", tonal: true) {
                    onRingAll(ringKind)
                }
            }
        }
        .padding(.horizontal, Gutter).padding(.vertical, 4)
        .task(id: "\(Int(session.mePos.lat * 1000))|\(Int(session.mePos.lng * 1000))") {
            loading = true
            await session.dispatch.loadRideOptions(at: session.mePos, kind: nil)
            loading = false
        }
        .onAppear {
            let low = query.lowercased()
            if selectedKind == nil {
                if low.contains("bike") || low.contains("scooter") { selectedKind = .bike }
                else if low.contains("auto") || low.contains("rickshaw") { selectedKind = .auto }
                else if low.contains("cab") || low.contains("taxi") { selectedKind = .cab }
            }
        }
    }
}

/// No results: says why and offers the next step (widen the radius, drop the kind filter, or list yourself).
private struct EmptyResults: View {
    @Environment(AppSession.self) private var session
    var body: some View {
        let d: DiscoverStore = session.discover; let wider = d.widerRadius, q = d.query.trimmingCharacters(in: .whitespacesAndNewlines)
        let widen: (title: String, action: () -> Void)? = wider.map { w in (title: "Search within \(w) km", action: { d.setRadius(w) }) }
        let allKinds: (title: String, action: () -> Void)? = d.kind != .all ? (title: "Show shops, pros and drivers", action: { d.selectKind(.all) }) : nil
        // "Nothing found" of the States board: why, and the next step (widen the radius, drop the kind filter, or list yourself).
        StateView(icon: "magnifyingglass",
                  title: q.isEmpty ? "Nothing listed within \(d.radiusKm) km yet" : "No results for “\(q)” within \(d.radiusKm) km",
                  message: wider != nil ? "Widen the search to see more."
                      : q.isEmpty ? "Be the first: list your shop, skill or vehicle from You."
                      : "Try another word, like the item you need, or a category.",
                  primary: widen, secondary: allKinds)
        .padding(.horizontal, Gutter).padding(.vertical, 16)
    }
}

/// Search results on a map (QA BUG-072): each result with a place is a dot; the ten nearest carry a small label (name, and the price when a
/// product matched) so the map reads at a glance. Tapping one shows its card at the bottom; the card opens the page. Places come from
/// listing_points in one call; a result without a place (one that only ships) stays in the list.
private struct SearchResultsMap: View {
    let results: [SearchHit]
    let center: LatLng
    @State private var points: [String: LatLng] = [:]
    @State private var loaded = false
    @State private var selected: String?

    var body: some View {
        let shown = results.filter { points[$0.id] != nil }
        let pins = [MapPin(id: "me", at: center, title: "You", tint: BucksColor.onSurface, isMe: true)] + shown.enumerated().map { i, h in
            let label = h.matchedItem.map { item in h.minPrice.map { "\(item.prefix(14)) · ₹\($0)" } ?? String(item.prefix(18)) } ?? String(h.title.prefix(18))
            return MapPin(id: h.id, at: points[h.id]!, title: h.title, badge: i < 10 || h.id == selected ? label : nil, selected: h.id == selected)
        }
        ZStack {
            BucksMap(pins: pins, onPinTap: { id in if id != "me" { selected = id } })
            VStack(spacing: 0) {
                if loaded && shown.count < results.count {
                    let n = results.count - shown.count
                    Text(n == 1 ? "1 result has no place on the map (it ships)" : "\(n) results have no place on the map (they ship)")
                        .bucks(.bodySmall).foregroundStyle(BucksColor.onSurfaceVariant).padding(.horizontal, 12).padding(.vertical, 6)
                        .background(Capsule().fill(BucksColor.surface)).shadow(radius: 3).padding(.top, 10)
                }
                Spacer(minLength: 0)
                if let h = results.first(where: { $0.id == selected }) {
                    ZStack(alignment: .topTrailing) {
                        DiscoverListingCard(hit: h)
                        Button { selected = nil } label: {
                            Image(systemName: "xmark").font(.system(size: 14, weight: .semibold)).foregroundStyle(BucksColor.onSurface).frame(width: 44, height: 44).contentShape(Rectangle())
                        }.buttonStyle(.plain).accessibilityLabel("Close")
                    }
                    .padding(Gutter)
                }
            }
        }
        .task(id: results.map(\.id)) {
            loaded = false; selected = nil
            points = (try? await Backend.shared.listingPoints(results.map(\.id))) ?? [:]
            loaded = true
        }
    }
}
