import SwiftUI
import BucksCore

private let rideWords = try? NSRegularExpression(pattern: "\\b(auto|cab|taxi|ride|rickshaw)\\b", options: .caseInsensitive)

private struct AskAiSeed: Identifiable { let id = UUID(); let query: String; var spoken = false }

/// Home's search bar mic: Search opens already listening (set by Home, taken once here).
@MainActor enum SearchHandoff { static var listen = false }

/// Cloud search over live listings near me. Typing searches after a 300 ms pause; an empty query browses
/// everything nearby. Kind chips (All / Shops / Pros / Drivers) and radius chips (3 / 10 / 25 km) search at once.
struct CloudSearchScreen: View {
    @Environment(AppSession.self) private var session
    @Environment(Router.self) private var router
    @FocusState private var focused: Bool
    @State private var started = false
    @State private var places: [MapServices.PlaceHit] = []
    @State private var people: [PersonHit] = []
    @State private var aiSeed: AskAiSeed?
    @State private var recognizer = VoiceRecognizer()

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
                    GlassIconButton("chevron.left", label: "Back") { router.pop() }
                    field(query: $d.query)
                }
                .padding(.horizontal, Gutter).padding(.top, 8).padding(.bottom, 12)
                kindChips
                if let st = d.service.flatMap({ session.services.state($0) }), st.delivery, !st.deliveryNow {
                    Notice("No Bucks drivers are online near you right now. Order for pickup, or from shops with their own drivers.").padding(.horizontal, Gutter).padding(.top, 10)
                }
                radiusChips
                // Fixed-height slot so the list doesn't jump while a search runs.
                ZStack { if d.searching { ProgressView().progressViewStyle(.linear).tint(BucksColor.onSurface) } }
                    .frame(height: 12).padding(.horizontal, Gutter).padding(.vertical, 4)
                results
            }
            .frame(maxHeight: .infinity, alignment: .top)
        }
        .bucksBackground()
        .bucksHideNavigationBar()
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

    /// Filter chips wrap onto a second line instead of scrolling sideways.
    private var kindChips: some View {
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
        .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, Gutter)
    }

    private var radiusChips: some View {
        HStack(spacing: 8) {
            Text("Within").bucks(.bodySmall).foregroundStyle(BucksColor.onSurfaceVariant).fixedSize()
            FlowLayout(spacing: 8) {
                ForEach(radiusChoices, id: \.self) { km in BucksChip("\(km) km", selected: d.radiusKm == km) { d.setRadius(km) } }
                // Phase 1b (D4, search_v2 switch): pages whose owner has them open right now.
                if Features.shared.isOn(.searchV2) {
                    BucksChip("Open now", selected: d.openNow, systemImage: "clock") { d.openNow.toggle(); d.search() }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, Gutter)
    }

    private var results: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if !session.locationGranted {
                    Notice("Turn on location to see what's near you. Until then, results are around Jayanagar.").padding(.horizontal, Gutter).padding(.vertical, 4)
                }
                if wantsRide { RideBanner { startRide(session, router, kind: $0) } }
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

    private func hits(_ g: ResultGroup) -> [SearchHit] {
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
                ForEach(d.results) { h in DiscoverListingCard(hit: h).padding(.horizontal, Gutter).padding(.bottom, 12) }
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

private struct RideBanner: View {
    var onRide: (VehicleKind) -> Void
    var body: some View {
        BucksCard {
            Text("Need a ride now?").bucks(.titleMedium).foregroundStyle(BucksColor.onSurface)
            Muted("Bucks rings the nearest online driver. Pay after the trip, cash or UPI.").padding(.top, 2)
            HStack(spacing: 8) {
                SmallButton("Book an auto") { onRide(.auto) }.fixedSize()
                SmallButton("Book a cab", tonal: true) { onRide(.cab) }.fixedSize()
            }.padding(.top, 10)
        }.padding(.horizontal, Gutter).padding(.vertical, 4)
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
