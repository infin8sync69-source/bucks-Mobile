import SwiftUI
import BucksCore

private let rideWords = try? NSRegularExpression(pattern: "\\b(auto|cab|taxi|ride|rickshaw|bike|scooter|commute|vehicle|tempo|van)\\b", options: .caseInsensitive)

/// How results are ordered: the server's best match, nearest first, lowest price first, or most recommended first.
private enum SearchSort: String, CaseIterable {
    case best, nearest, lowestPrice, recommended
    var label: String {
        switch self {
        case .best: "Best match"
        case .nearest: "Nearest"
        case .lowestPrice: "Lowest price"
        case .recommended: "Most recommended"
        }
    }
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
    @State private var sort: SearchSort = .best
    @State private var filtering = false
    /// List or map (QA BUG-072): on the map every result is a dot, the nearest with a small label; a tap opens its card.
    @State private var onMap = false
    @State private var inviteGap: SearchGap?

    private var d: DiscoverStore { session.discover }
    private var gapArea: String? { session.hereLabel ?? session.me?.area }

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
                    VStack(alignment: .leading, spacing: 6) {
                        Notice("No Bucks drivers are online near you right now. Order for pickup, or from shops with their own drivers.")
                        SmallButton("Invite a delivery rider", tonal: true) {
                            inviteGap = SearchGapClassifier.classify(surface: "DELIVERY", serviceKey: d.service, area: gapArea)
                        }
                    }.padding(.horizontal, Gutter).padding(.top, 10)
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
                focused = true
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
        .sheet(isPresented: $filtering) { ScrollView { filterSheet }.background(BucksColor.surface.ignoresSafeArea()).bucksSheet(.medium) }
        .sheet(item: $inviteGap) { gap in ContextualInviteSheet(gap: gap) }
    }

    private func field(query: Binding<String>) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").font(.system(size: 18, weight: .semibold)).foregroundStyle(BucksColor.onSurface)
            TextField("", text: query, prompt: Text("Search shops, products, services, auto…").foregroundStyle(BucksColor.onSurfaceVariant))
                .bucksFont(.bodyLarge).fontWeight(.semibold).foregroundStyle(BucksColor.onSurface).tint(BucksColor.onSurface).focused($focused)
                .submitLabel(.search).onSubmit { Prefs.shared.recordSearch(d.query); d.search() }
                .accessibilityLabel("Search")
            if !d.query.isEmpty {
                Button { d.clear() } label: {
                    Image(systemName: "xmark").font(.system(size: 13, weight: .bold)).foregroundStyle(BucksColor.onSurface)
                        .frame(width: 36, height: 36).background(Circle().fill(BucksColor.glassWash)).frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityLabel("Clear search")
            }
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
        case .lowestPrice: list.sorted { ($0.matchedPrice ?? $0.minPrice ?? Int.max, $0.distanceM) < ($1.matchedPrice ?? $1.minPrice ?? Int.max, $1.distanceM) }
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
                        area: gapArea,
                        onBookSingle: { opt in
                            session.setRideKind(opt.vehicle)
                            session.startRide()
                            session.dispatch.selectOnly(opt.pick)
                            router.push(.destination)
                        },
                        onRingAll: { kind in
                            startRide(session, router, kind: kind)
                        },
                        onInvite: { inviteGap = $0 }
                    )
                }
                if typed { grouped } else { browse }
            }.padding(.bottom, 24)
        }.scrollDismissesKeyboard(.interactively)
    }

    private var typed: Bool { !d.query.trimmingCharacters(in: .whitespaces).isEmpty }
    private var trimmed: String { d.query.trimmingCharacters(in: .whitespacesAndNewlines) }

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
        if d.searchFailed && !d.searching { LoadFailedBar(kept: false) { d.search() }.padding(.horizontal, Gutter).padding(.bottom, 8) }
        ForEach(groupOrder, id: \.self) { g in
            switch g {
            case .people:
                // People keep their cards (sync and message right there); the section loads itself and reports back for the order.
                PeopleResults(query: d.query) { people = $0 }.padding(.horizontal, Gutter)
            case .places: placesSection
            default: cardRowIfAny(g)
            }
        }
        if d.searched && !d.searching && !d.searchFailed && d.results.isEmpty && people.isEmpty {
            EmptyResults(area: gapArea, suppressInvite: wantsRide) { inviteGap = $0 }
        }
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
        let lowestPrice = g == .products ? list.compactMap { $0.matchedPrice }.filter { $0 > 0 }.min() : nil
        let closestOpenId = g == .products ? list.filter(\.online).min(by: { $0.distanceM < $1.distanceM })?.id : nil
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(title(g)).glass(.bodyStrong).foregroundStyle(BucksColor.onSurface).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                Text(list.count == 1 ? "1 result" : "\(list.count) results").font(.bucks(.labelMedium)).foregroundStyle(BucksColor.onSurfaceVariant)
            }
            .padding(.horizontal, Gutter)
            if g == .products && list.count >= 2 {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        if let lp = lowestPrice { BucksChip("Lowest ₹\(lp)", selected: sort == .lowestPrice) { sort = sort == .lowestPrice ? .best : .lowestPrice } }
                        BucksChip("Nearest", selected: sort == .nearest) { sort = sort == .nearest ? .best : .nearest }
                        BucksChip("Most recommended", selected: sort == .recommended) { sort = sort == .recommended ? .best : .recommended }
                    }
                    .padding(.horizontal, Gutter)
                }
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 10) {
                    ForEach(list) { h in
                        if g == .products {
                            ProductHitCard(
                                hit: h,
                                isLowest: lowestPrice != nil && h.matchedPrice == lowestPrice && list.count >= 2,
                                isClosest: closestOpenId != nil && h.id == closestOpenId && list.count >= 2
                            ) { router.push(.listing(h.id)) }
                        } else {
                            PageHitCard(hit: h) { router.push(.listing(h.id)) }
                        }
                    }
                }
                .padding(.horizontal, Gutter)
            }
            if g == .products && list.count >= 2 {
                Muted("Compare prices across shops — each shop checks out separately.", maxLines: 2)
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
                if d.searchFailed && !d.searching { LoadFailedBar(kept: false) { d.search() }.padding(.horizontal, Gutter).padding(.bottom, 8) }
                ForEach(sorted(d.results)) { h in DiscoverListingCard(hit: h).padding(.horizontal, Gutter).padding(.bottom, 12) }
                if d.searched && !d.searching && !d.searchFailed && d.results.isEmpty {
                    EmptyResults(area: gapArea, suppressInvite: wantsRide) { inviteGap = $0 }
                }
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

/// A matched product or service for side-by-side price comparison across nearby shops (separate checkout per shop).
private struct ProductHitCard: View {
    let hit: SearchHit
    var isLowest = false
    var isClosest = false
    let onTap: () -> Void
    var body: some View {
        let price = hit.matchedPrice.flatMap { $0 > 0 ? $0 : nil }
        let freeDelivery = hit.details.str("free_delivery") == "true" || hit.details["free_delivery"]?.bool == true
        Button(action: onTap) {
            VStack(alignment: .leading, spacing: 0) {
                ZStack(alignment: .topLeading) {
                    ShimmerImage(url: Backend.shared.listingPhoto(hit.photoUrl)).frame(width: 176, height: 96).clipped()
                        .overlay { if hit.photoUrl == nil { Image(systemName: "bag").font(.system(size: 22, weight: .light)).foregroundStyle(BucksColor.onSurfaceVariant) } }
                    if isLowest {
                        Text("Lowest nearby")
                            .font(.bucks(.labelSmall)).foregroundStyle(.white)
                            .padding(.horizontal, 8).padding(.vertical, 3)
                            .background(Capsule().fill(BucksColor.ctaAccept))
                            .padding(6)
                    } else if isClosest {
                        Text("Closest")
                            .font(.bucks(.labelSmall)).foregroundStyle(BucksColor.onPrimary)
                            .padding(.horizontal, 8).padding(.vertical, 3)
                            .background(Capsule().fill(BucksColor.primary))
                            .padding(6)
                    }
                }
                VStack(alignment: .leading, spacing: 3) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(hit.matchedItem ?? hit.title).font(.bucks(.labelLarge)).fontWeight(.heavy).foregroundStyle(BucksColor.onSurface).lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
                        if let price {
                            Text("₹\(price)").font(.bucks(.titleSmall)).fontWeight(.heavy).foregroundStyle(isLowest ? BucksColor.ctaAccept : BucksColor.onSurface).fixedSize()
                        }
                    }
                    Text([hit.title, formatDistance(hit.distanceM)].filter { !$0.isEmpty }.joined(separator: " · ")).font(.bucks(.labelMedium))
                        .foregroundStyle(BucksColor.onSurfaceVariant).lineLimit(1)
                    HStack(spacing: 4) {
                        OnlineDot(online: hit.online)
                        Text(hit.online ? (freeDelivery ? "Open · Free delivery" : "Open now") : "Closed")
                            .font(.bucks(.labelSmall)).foregroundStyle(BucksColor.onSurfaceVariant).lineLimit(1)
                    }
                    Text("View & order ›").font(.bucks(.labelSmall)).fontWeight(.bold).foregroundStyle(BucksColor.primary).padding(.top, 2)
                }
                .padding(.horizontal, 12).padding(.vertical, 10)
            }
            .frame(width: 176, alignment: .leading)
            .background(BucksColor.surface)
            .clipShape(RoundedRectangle(cornerRadius: BucksCorner.card, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: BucksCorner.card, style: .continuous).strokeBorder(isLowest ? BucksColor.ctaAccept.opacity(0.6) : BucksColor.outlineVariant, lineWidth: isLowest ? 1.5 : 1))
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

private enum VehicleSearchSort: String, CaseIterable {
    case nearest = "Nearest"
    case cheapest = "Lowest price"
    case recommended = "Most recommended"
}

private struct NearbyVehiclesSearchCard: View {
    @Environment(AppSession.self) private var session
    let query: String
    let area: String?
    var onBookSingle: (RideOption) -> Void
    var onRingAll: (VehicleKind) -> Void
    var onInvite: (SearchGap) -> Void

    @State private var selectedKind: VehicleKind?
    @State private var sort: VehicleSearchSort = .nearest
    @State private var loading = false
    @State private var readiness: LocalityReadiness?

    private var filtered: [RideOption] {
        let all = session.dispatch.rideOptions.filter(\.vehicle.carriesPassengers)
        let base = selectedKind.map { k in all.filter { $0.vehicle == k } } ?? all
        switch sort {
        case .nearest: return base.sorted { $0.distanceM < $1.distanceM }
        case .cheapest: return base.sorted { ($0.base + $0.perKm * 3, $0.distanceM) < ($1.base + $1.perKm * 3, $1.distanceM) }
        case .recommended: return base.sorted { ($0.up - $0.down, -$0.distanceM) > ($1.up - $1.down, -$1.distanceM) }
        }
    }

    var body: some View {
        let q = query.lowercased()
        let ringKind = selectedKind ?? (q.contains("cab") || q.contains("taxi") ? .cab : .auto)
        let list = filtered
        let picked = session.dispatch.picks.intersection(Set(list.map(\.pick)))
        let kindWord = list.count == 1 ? ringKind.label.lowercased() : ringKind.label.lowercased() + "s"
        return BucksCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(list.isEmpty ? "Nearby online vehicles" : "\(list.count) \(selectedKind == nil ? (list.count == 1 ? "vehicle" : "vehicles") : kindWord) online near you")
                        .bucks(.titleMedium).foregroundStyle(BucksColor.onSurface)
                    Spacer()
                    if !picked.isEmpty {
                        Button("Clear") { session.dispatch.clearPicks() }
                            .buttonStyle(.plain).bucksFont(.labelLarge).foregroundStyle(BucksColor.primary)
                    } else if loading {
                        ProgressView().controlSize(.small)
                    }
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        BucksChip("All", selected: selectedKind == nil) { selectedKind = nil }
                        ForEach(VehicleKind.passenger, id: \.self) { k in
                            let n = session.dispatch.rideOptions.filter { $0.vehicle == k }.count
                            BucksChip(n > 0 ? "\(k.label) (\(n))" : k.label, selected: selectedKind == k) { selectedKind = k }
                        }
                    }
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(VehicleSearchSort.allCases, id: \.self) { s in
                            BucksChip(s.rawValue, selected: sort == s) { sort = s }
                        }
                    }
                }
                if list.isEmpty {
                    let gap = rideGap(kind: selectedKind)
                    VStack(alignment: .leading, spacing: 6) {
                        Muted(gap.headline)
                        Muted(gap.subtitle)
                        SmallButton(gap.ctaLabel, tonal: true) { onInvite(gap) }
                    }
                } else {
                    Muted(picked.isEmpty ? "Tick specific drivers to ring only them, or ring everyone at once." : "Ringing only the \(picked.count) driver\(picked.count == 1 ? "" : "s") you selected.")
                    ForEach(list.prefix(8)) { o in
                        let on = picked.contains(o.pick)
                        HStack(spacing: 10) {
                            Button { session.dispatch.togglePick(o.pick) } label: {
                                ZStack {
                                    RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(BucksColor.onSurface.opacity(on ? 0 : 0.35), lineWidth: 2)
                                    if on {
                                        RoundedRectangle(cornerRadius: 6, style: .continuous).fill(BucksColor.onSurface)
                                        Image(systemName: "checkmark").font(.system(size: 11, weight: .heavy)).foregroundStyle(BucksColor.surface)
                                    }
                                }.frame(width: 22, height: 22).frame(width: 34, height: 44).contentShape(Rectangle())
                            }.buttonStyle(.plain).accessibilityLabel("Select \(o.model.isEmpty ? o.vehicle.label : o.model) \(o.plate)")
                            VehicleArtwork(kind: o.vehicle.rawValue, size: CGSize(width: 34, height: 24), framed: false)
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text(o.model.isEmpty ? o.vehicle.label : o.model).bucks(.titleSmall).foregroundStyle(BucksColor.onSurface).lineLimit(1)
                                    Text(o.plate).bucks(.labelSmall).monospacedDigit().foregroundStyle(BucksColor.onSurfaceVariant)
                                }
                                Text("₹\(o.base) + ₹\(o.perKm)/km · \(o.distanceText) · \(o.minutesAway) min" + (o.up > 0 ? " · \(o.up) 👍" : ""))
                                    .bucks(.bodySmall).foregroundStyle(BucksColor.onSurfaceVariant).lineLimit(1)
                            }.frame(maxWidth: .infinity, alignment: .leading)
                            SmallButton("Ring this") { onBookSingle(o) }
                        }
                        .padding(.vertical, 2)
                        BucksDivider()
                    }
                }
                if !picked.isEmpty {
                    PrimaryButton("Ring \(picked.count) selected \(picked.count == 1 ? ringKind.label.lowercased() : ringKind.label.lowercased() + "s")") {
                        onRingAll(ringKind)
                    }
                } else {
                    PrimaryButton(list.isEmpty ? "Ring all \(ringKind.label.lowercased())s nearby" : "Ring all \(list.count) nearby · First to accept") {
                        session.dispatch.clearPicks()
                        onRingAll(ringKind)
                    }
                }
            }
        }
        .padding(.horizontal, Gutter).padding(.vertical, 4)
        .task(id: "\(Int(session.mePos.lat * 1000))|\(Int(session.mePos.lng * 1000))") {
            loading = true
            async let r = Backend.shared.localityReadiness(lat: session.mePos.lat, lng: session.mePos.lng)
            await session.dispatch.loadRideOptions(at: session.mePos, kind: nil)
            readiness = await r
            loading = false
        }
        .onAppear {
            let low = query.lowercased()
            if selectedKind == nil {
                if low.contains("auto") || low.contains("rickshaw") { selectedKind = .auto }
                else if low.contains("cab") || low.contains("taxi") { selectedKind = .cab }
            }
        }
    }
    private func rideGap(kind: VehicleKind?) -> SearchGap {
        let rideState: String?
        let rideReg: Int
        switch kind {
        case .auto:
            rideState = readiness?.autoRideState
            rideReg = readiness?.autosRegistered ?? 0
        case .cab:
            rideState = readiness?.cabRideState
            rideReg = readiness?.cabsRegistered ?? 0
        default:
            let aReg = readiness?.autosRegistered ?? 0
            let cReg = readiness?.cabsRegistered ?? 0
            rideReg = aReg + cReg
            if let r = readiness {
                if r.autoRideState == "AVAILABLE" || r.cabRideState == "AVAILABLE" { rideState = "AVAILABLE" }
                else if rideReg > 0 { rideState = "OFFLINE_NOW" }
                else { rideState = "NO_LOCAL_SUPPLY" }
            } else {
                rideState = nil
            }
        }
        let filter: String? = switch kind {
        case .auto: "AUTO"
        case .cab: "CAB"
        default: nil
        }
        return SearchGapClassifier.classify(surface: "RIDE", kindFilter: filter, readinessState: rideState, registeredCount: rideReg, area: area)
    }
}

/// No results: says why and offers the next step (widen the radius, drop the kind filter, notify me, or invite).
private struct EmptyResults: View {
    @Environment(AppSession.self) private var session
    let area: String?
    let suppressInvite: Bool
    let onInvite: (SearchGap) -> Void
    @State private var notifying = false
    @State private var notifiedKey = ""

    var body: some View {
        let d: DiscoverStore = session.discover; let wider = d.widerRadius, q = d.query.trimmingCharacters(in: .whitespacesAndNewlines)
        let key = "\(q)|\(d.kind.rawValue)|\(d.service ?? "")|\(d.radiusKm)"
        let kindStr: String = switch d.kind {
        case .all: "ALL"
        case .shops: "SHOPS"
        case .pros: "PROS"
        case .assets: "ASSETS"
        case .drivers: "DRIVERS"
        }
        let gap = SearchGapClassifier.classify(query: q, surface: "SEARCH", kindFilter: kindStr, serviceKey: d.service, area: area)
        let widen: (title: String, action: () -> Void)? = wider.map { w in (title: "Search within \(w) km", action: { d.setRadius(w) }) }
        let allKinds: (title: String, action: () -> Void)? = d.kind != .all ? (title: "Show shops, pros and drivers", action: { d.selectKind(.all) }) : nil
        VStack(spacing: 10) {
            StateView(icon: "magnifyingglass",
                      title: q.isEmpty ? "Nothing listed within \(d.radiusKm) km yet" : "No results for “\(q)” within \(d.radiusKm) km",
                      message: wider != nil ? "Widen the search to see more."
                          : q.isEmpty ? "Be the first: list your shop, skill or vehicle from You."
                          : "Try another word, like the item you need, or a category.",
                      primary: widen, secondary: allKinds)
            if !suppressInvite {
                let notifyAction: (() -> Void)? = (gap.canNotify && session.me != nil) ? {
                    guard let wantQ = gap.sanitizedQuery else { return }
                    Task {
                        notifying = true
                        defer { notifying = false }
                        do {
                            _ = try await Backend.shared.wantNotify(q: wantQ, lat: session.mePos.lat, lng: session.mePos.lng, radiusM: d.radiusKm * 1000)
                            notifiedKey = key
                            session.toast("We'll notify you when \"\(wantQ)\" joins nearby.")
                        } catch {
                            session.toast(friendlyError(error))
                        }
                    }
                } : nil
                SearchGapInviteCard(
                    gap: gap,
                    showHeadline: false,
                    onNotify: notifyAction,
                    notifying: notifying,
                    notified: notifiedKey == key,
                    onInvite: { onInvite(gap) }
                )
            }
            // Ask my Syncs (Brief 2): pages my Syncs recommended for these words, and an ask with the words filled in.
            AskFromSearch(query: q)
        }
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
            let label = h.matchedItem.map { item in (h.matchedPrice ?? h.minPrice).map { "\(item.prefix(14)) · ₹\($0)" } ?? String(item.prefix(18)) } ?? String(h.title.prefix(18))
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
