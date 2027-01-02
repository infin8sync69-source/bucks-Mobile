import SwiftUI
import BucksCore
#if canImport(UIKit)
import UIKit
#endif

private let homeShopColor = BucksColor.shopLive
private let homeServiceColor = BucksColor.serviceLive
private let homeVehicleColor = BucksColor.vehicleLive

private let homeVehicleRegex = try? NSRegularExpression(pattern: "\\b(auto|autos|rickshaw|cab|cabs|taxi|ride|bike|scooter|commute|vehicle|vehicles|tempo|van|parcel)\\b", options: .caseInsensitive)
private let homeNonRideRegex = try? NSRegularExpression(pattern: "\\b(repair|service|mechanic|wash|parts|showroom|tyre|puncture|spare|accessories|helmet|rental|shop|store)\\b", options: .caseInsensitive)

private func isRideKeyword(_ q: String) -> Bool {
    let range = NSRange(q.startIndex..., in: q)
    guard homeVehicleRegex?.firstMatch(in: q, range: range) != nil else { return false }
    return homeNonRideRegex?.firstMatch(in: q, range: range) == nil
}

private func inferredVehicleKind(_ q: String) -> VehicleKind? {
    let l = q.lowercased()
    if l.contains("auto") || l.contains("rickshaw") { return .auto }
    if l.contains("cab") || l.contains("taxi") { return .cab }
    if l.contains("bike") || l.contains("scooter") || l.contains("parcel") { return .bike }
    return nil
}

/// Ensures map highlight badges keep spatial separation so adjacent pins never overlap.
func shouldShowSpacedBadge(_ pt: LatLng, badged: inout [LatLng], mePt: LatLng, maxBadges: Int, minGapKm: Double, minFromMeKm: Double = 0.22) -> Bool {
    guard badged.count < maxBadges else { return false }
    if minFromMeKm > 0, Geo.distanceKm(pt, mePt) < minFromMeKm { return false }
    guard !badged.contains(where: { Geo.distanceKm($0, pt) < minGapKm }) else { return false }
    badged.append(pt)
    return true
}

/// Map-first Home screen: full-bleed map highlighting live online shops (emerald), online services (indigo),
/// and online vehicles (amber), "Search this area", tapped pin preview card, and a live docked
/// keyword search bar with on-device recent search history and a synced horizontal showcase carousel.
struct HomeScreen: View {
    @Environment(AppSession.self) private var session
    @Environment(Router.self) private var router
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.bucksCartAction) private var cart

    @State private var cmds = MapCommands()
    @State private var locating = false
    @State private var showOnline = false
    @State private var showActivity = false
    @State private var keyword = ""
    @State private var keywordHits: [SearchHit] = []
    @State private var keywordPoints: [String: LatLng] = [:]
    @State private var keywordVehicles: [RideOption] = []
    @State private var liveVehicles: [RideOption] = []
    @State private var searchingKeyword = false
    @FocusState private var searchFocused: Bool

    @State private var mapHits: [SearchHit] = []
    @State private var mapPoints: [String: LatLng] = [:]
    /// Every page on Bucks, wherever it is (map_overview.sql). Home opens framed on them; it moves to me only when I tap My location.
    @State private var overview: [MapSpot] = []
    @State private var overviewDone = false
    @State private var userMoved = false
    @State private var loadingMap = false
    @State private var staleArea = false
    @State private var lastLoadedCenter: LatLng?
    @State private var selectedHit: SearchHit?
    @State private var selectedDriver: Driver?
    @State private var areaReload = 0
    @State private var topChromeHeight: CGFloat = 74
    @State private var showAssistant = false
    @State private var assistantListening = false
    @State private var assistantSeed = ""
    /// The nudge card, until Not now or one of its buttons this launch.
    @State private var nudgeOpen = true
    /// QA BUG-079 follow-up: "Book ride" follows which ride services are open here, like the Auto and Cab tiles on Services. With
    /// neither open it shows a padlock and opens the lock sheet (Notify me, List it); with only one open it books that one. Same as Android.
    @State private var rideLock: ServiceDef?
    private func rideClosed(_ key: String) -> Bool { session.cloud && ServiceGate.closed(session.services.state(key), loaded: session.services.loaded) }
    private var rideGate: ServiceGate.Ride {
        ServiceGate.ride(current: session.rideKind == .cab ? "TAXI" : "AUTO", autoClosed: rideClosed("AUTO"), cabClosed: rideClosed("TAXI"))
    }
    private var rideSpotKey: String { session.hereKnown ? "\(Int(session.here.lat * 200)),\(Int(session.here.lng * 200))" : "none" }

    private var d: Dispatch { session.dispatch }

    var body: some View {
        Group {
            if let dr = d.driverRide, dr.status != .ringing { DriverTripScreen() } else { home }
        }
        .bucksBackground()
        .bucksHideNavigationBar()
        .task {
            await d.refreshVehicles()
            await d.syncPresenceFromServer()
            if session.cloud, session.me != nil {
                session.listings.refresh()
                session.commerce.refreshMyOrders(quiet: true)
                session.listings.refreshBookings()
            }
        }
        .onChange(of: scenePhase) { _, p in
            if p == .active {
                Task {
                    await d.refreshVehicles()
                    await d.syncPresenceFromServer()
                    if session.cloud, session.me != nil {
                        session.listings.refresh()
                        session.commerce.refreshMyOrders(quiet: true)
                        session.listings.refreshBookings()
                    }
                }
            }
        }
        .task(id: session.me?.id) {
            guard session.cloud, session.me != nil else { return }
            session.commerce.refreshMyOrders(quiet: true)
            session.listings.refreshBookings()
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 20_000_000_000)
                if Task.isCancelled { return }
                let hasLiveOrders = session.commerce.myOrders.contains { orderLive($0.status) }
                if hasLiveOrders {
                    session.commerce.refreshMyOrders(quiet: true)
                    session.listings.refreshBookings()
                }
            }
        }
        .task(id: "\(session.cloud)-\(areaReload)-\(Int(session.mePos.lat * 100))-\(Int(session.mePos.lng * 100))") {
            await loadMapListings(near: lastLoadedCenter ?? session.mePos)
        }
        .task(id: "\(trimmedKeyword)|\(areaReload)") {
            await loadKeywordMatches()
        }
        .task(id: session.cloud) { await loadOverview() }
        .onChange(of: session.hereKnown) { _, known in
            // Without an overview (demo, offline, an older server) the map centres on me, as it did before.
            if known, overviewDone, overview.isEmpty, !userMoved { cmds.moveTo(session.mePos, zoom: 15) }
        }
    }

    private var home: some View {
        ZStack {
            BucksMap(
                pins: pins,
                circle: homeAccuracyRing,
                commands: cmds,
                onUserMove: {
                    userMoved = true
                    if let b = cmds.bounds(), let last = lastLoadedCenter {
                        let c = LatLng((b.s + b.n) / 2, (b.w + b.e) / 2)
                        if Geo.distanceKm(c, last) > 0.45 { staleArea = true }
                    } else {
                        staleArea = true
                    }
                },
                recentre: !session.hereKnown,
                onPinTap: { id in handlePinTap(id) },
                followMe: false
            )
            .ignoresSafeArea()

            VStack(spacing: BucksSpace.s) {
                topCapsules
                    .background(GeometryReader { g in Color.clear.preference(key: HomeTopChromeHeightKey.self, value: g.size.height) })
                // While location is off (pilot feedback 30): what it is for, and one tap to turn it on.
                if !session.locationGranted { locationBanner }
                if staleArea || loadingMap {
                    Button {
                        if let b = cmds.bounds() {
                            lastLoadedCenter = LatLng((b.s + b.n) / 2, (b.w + b.e) / 2)
                        } else {
                            lastLoadedCenter = session.mePos
                        }
                        staleArea = false
                        areaReload += 1
                    } label: {
                        HStack(spacing: 6) {
                            if loadingMap { ProgressView().controlSize(.small) } else { Image(systemName: "arrow.clockwise") }
                            Text(loadingMap ? "Updating area…" : "Search this area").bucks(.labelLarge)
                        }
                        .foregroundStyle(BucksColor.onSurface)
                        .padding(.horizontal, 14).padding(.vertical, 8)
                        .background(Capsule().fill(BucksColor.surface).shadow(color: .black.opacity(0.16), radius: 4, y: 1))
                    }.buttonStyle(.plain).disabled(loadingMap)
                }
                Spacer(minLength: 0)
            }

            // My location, full map & zoom controls
            BucksGlassGroup {
                VStack(spacing: 0) {
                    mapControl("location", "My location", busy: locating) { locate() }
                    Rectangle().fill(BucksColor.onSurface.opacity(0.12)).frame(width: 24, height: 1)
                    mapControl("arrow.up.left.and.arrow.down.right", "Full map") { router.push(.maps) }
                    Rectangle().fill(BucksColor.onSurface.opacity(0.12)).frame(width: 24, height: 1)
                    mapControl("plus", "Zoom in") { cmds.zoomIn() }
                    mapControl("minus", "Zoom out") { cmds.zoomOut() }
                }
                .padding(.vertical, 4)
                .bucksGlass(.clear, in: Capsule(style: .continuous))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
            .padding(.trailing, BucksSpace.edge).padding(.top, max(topChromeHeight + BucksSpace.s, 74))
            .onPreferenceChange(HomeTopChromeHeightKey.self) { h in if h > 0 { topChromeHeight = h } }

            VStack(spacing: 0) {
                Spacer(minLength: 64)
                // The nudge (pilot feedback 26): only when it is this launch's one prompt (BucksCore/FirstRun.swift).
                if nudgeOpen && LaunchPrompt.shared.current == .nudge { nudgeCard.padding(.horizontal, BucksSpace.s).padding(.bottom, BucksSpace.s) }
                let activity = activityItems(session)
                if !activity.isEmpty || session.providerOnline {
                    HStack(alignment: .bottom, spacing: 0) {
                        if !activity.isEmpty {
                            ActivityFab(items: activity) {
                                if activity.count == 1 { router.push(activity[0].route) } else { showActivity = true }
                            }
                            .padding(.bottom, session.providerOnline ? 16 : 4)
                        }
                        Spacer(minLength: 0)
                        if session.providerOnline { OnlineFab(live: true) { showOnline = true } }
                    }
                    .padding(.horizontal, BucksSpace.edge)
                    .padding(.bottom, BucksSpace.s)
                }
                if !keywordActive {
                    if let hit = selectedHit { pinPreviewCard(hit).padding(.horizontal, BucksSpace.s).padding(.bottom, BucksSpace.s) }
                    else if let drv = selectedDriver { driverPreviewCard(drv).padding(.horizontal, BucksSpace.s).padding(.bottom, BucksSpace.s) }
                }
                homeDock
            }
        }
        .onAppear { d.mapShown(); d.startDriversFeed() }
        .onDisappear { d.mapHidden() }
        .sheet(isPresented: $showOnline) { OnlineSheet(onEarnings: { router.push(.vehicleStats) }) }
        .task(id: "services-\(rideSpotKey)") { if session.cloud && session.hereKnown { session.services.refresh() } }
        .sheet(item: $rideLock) { def in
            ServiceLockSheet(def: def, onDismiss: { rideLock = nil },
                             onList: { rideLock = nil; router.push(.vehicles) },
                             onRecommend: { rideLock = nil; router.push(.recommendScan) })
        }
        .sheet(isPresented: $showActivity) { ActivitySheet(items: activityItems(session)) { item in showActivity = false; router.push(item.route) } }
        .sheet(isPresented: $showAssistant) {
            HomeAssistantSheet(
                startListening: assistantListening,
                initialQuery: assistantSeed,
                onMapResults: { hits, pts in
                    mapHits = hits
                    for (k, v) in pts { mapPoints[k] = v }
                    if let first = hits.first, let pt = pts[first.id] {
                        selectedHit = first
                        selectedDriver = nil
                        cmds.moveTo(pt, zoom: 15)
                    }
                },
                onDismiss: {
                    showAssistant = false
                    assistantSeed = ""
                    assistantListening = false
                }
            )
        }
    }

    // MARK: first-run

    private var locationBanner: some View {
        HStack(spacing: 8) {
            Image(systemName: "location.slash.fill").font(.system(size: 13)).foregroundStyle(BucksColor.onSurfaceVariant)
            Text("Turn on location to see what's near you").bucks(.bodySmall).foregroundStyle(BucksColor.onSurface).lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button("Turn on") {
                // Asked once by iOS; after that only Settings can turn it on.
                if session.location.notDetermined { session.location.requestPermission() }
                else {
                    #if canImport(UIKit)
                    driverOpenURL(UIApplication.openSettingsURLString)
                    #endif
                }
            }
            .buttonStyle(.plain).font(.bucks(.labelLarge)).fontWeight(.bold).foregroundStyle(BucksColor.primary)
            .padding(.horizontal, 8).frame(minHeight: 44).contentShape(Rectangle())
        }
        .padding(.leading, 14).padding(.trailing, 4)
        .bucksGlass(.regular, in: Capsule(style: .continuous))
        .padding(.horizontal, BucksSpace.edge)
    }

    private var nudgeCard: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Run a shop or drive? Open your business page or add your vehicle. It's free.").bucks(.bodyMedium).foregroundStyle(BucksColor.onSurface)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 0) {
                Spacer(minLength: 0)
                nudgeButton("Not now", muted: true) { nudgeOpen = false; FirstRunStore.nudgeDismissals += 1 }
                nudgeButton("Add a vehicle") { nudgeOpen = false; router.push(.vehicleEdit(nil)) }
                nudgeButton("Open a page") { nudgeOpen = false; router.push(.myListings) }
            }
        }
        .padding(.leading, 16).padding(.trailing, 6).padding(.top, 14).padding(.bottom, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(BucksColor.surface).shadow(color: .black.opacity(0.14), radius: 6, y: 2))
    }

    private func nudgeButton(_ title: String, muted: Bool = false, action: @escaping () -> Void) -> some View {
        Button(title, action: action).buttonStyle(.plain).font(.bucks(.labelLarge)).fontWeight(muted ? .semibold : .bold)
            .foregroundStyle(muted ? BucksColor.onSurfaceVariant : BucksColor.primary)
            .padding(.horizontal, 10).frame(minHeight: 44).contentShape(Rectangle())
    }

    // MARK: top bar

    private var topCapsules: some View {
        VStack(spacing: BucksSpace.s) {
            HStack(spacing: BucksSpace.s) {
                let hasLivePro = session.listings.pendingCount > 0 || session.listings.activity.contains { $0.ordersWaiting > 0 } || session.providerOnline || session.dispatch.driverRide != nil
                ProHubButton(dot: hasLivePro, photoUrl: session.me?.photoUrl, name: session.me?.name ?? session.user?.name ?? "") { if router.path.last != .proHub { router.push(.proHub) } }
                    .tourTarget(.hub)

                if let loc = session.hereLabel ?? session.me?.area, !loc.isEmpty {
                    let badge = session.herePincode.map { "\(loc) · \($0)" } ?? loc
                    Button { locate() } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "location.fill").font(.system(size: 11)).foregroundStyle(BucksColor.primary)
                            Text(badge).bucks(.labelLarge).foregroundStyle(BucksColor.onSurface).lineLimit(1)
                        }
                        .padding(.horizontal, 12).frame(minHeight: 44)
                        .bucksGlass(.regular, in: Capsule(style: .continuous))
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Current area: \(badge). Tap to refresh location.")
                }

                Spacer(minLength: 0)
                HStack(spacing: 2) {
                    if let cart {
                        HeaderIconButton("cart", label: cart.count > 0 ? "Cart, \(cart.count) \(cart.count == 1 ? "item" : "items")" : "Cart", dot: cart.count > 0, action: cart.open)
                    }
                    InboxButton()
                }
            }
            if d.online {
                HStack {
                    Button { showOnline = true } label: {
                        HStack(spacing: 10) {
                            Circle().fill(BucksColor.good).frame(width: 10, height: 10).overlay(Circle().stroke(BucksColor.good.opacity(0.25), lineWidth: 4))
                            VStack(alignment: .leading, spacing: 0) {
                                Text("Online").bucks(.titleMedium).fontWeight(.heavy).foregroundStyle(BucksColor.onSurface)
                                Text(d.cloudVehicle.map { "\($0.plate) · \($0.vehicleKind.label)" } ?? "Today ₹\(session.earningsToday)")
                                    .bucks(.bodySmall).foregroundStyle(BucksColor.glassMuted).lineLimit(1)
                            }
                            Text("₹\(session.earningsToday)").bucks(.titleMedium).fontWeight(.heavy).foregroundStyle(BucksColor.onSurface).padding(.leading, 4)
                        }
                        .padding(.horizontal, 14).frame(minHeight: 48).bucksGlass(.regular).contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    Spacer(minLength: 0)
                }
            }
        }
        .padding(.horizontal, BucksSpace.edge).padding(.top, BucksSpace.s)
    }

    // MARK: bottom dock

    private var homeDock: some View {
        VStack(alignment: .leading, spacing: BucksSpace.s) {
            if keywordActive {
                keywordShowcaseSection
            } else if selectedHit == nil && selectedDriver == nil && !Prefs.shared.recentSearches.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        Image(systemName: "clock.arrow.circlepath")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(BucksColor.glassMuted)
                        ForEach(Prefs.shared.recentSearches, id: \.self) { kw in
                            BucksChip(kw, selected: false) {
                                Prefs.shared.recordSearch(kw)
                                keyword = kw
                            }
                            .contextMenu {
                                Button("Remove", role: .destructive) {
                                    Prefs.shared.removeSearch(kw)
                                }
                            }
                        }
                        Button("Clear") { Prefs.shared.clearSearches() }
                            .buttonStyle(.plain)
                            .font(.bucks(.labelMedium))
                            .foregroundStyle(BucksColor.glassMuted)
                            .padding(.horizontal, 8)
                            .frame(minHeight: 36)
                    }
                }
            }
            searchBar.tourTarget(.search)
            HStack(spacing: BucksSpace.s) {
                Text(liveSummaryText).bucks(.labelMedium).foregroundStyle(BucksColor.glassMuted).lineLimit(1)
                Spacer(minLength: 0)
                if !session.providerOnline && session.canGoOnline { goOnlinePill }
                else {
                    let gate = rideGate
                    Button {
                        if gate.closed { rideLock = serviceDef(gate.key) }
                        else { startRide(session, router, kind: gate.key == "TAXI" ? .cab : .auto) }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: gate.closed ? "lock.fill" : "car.fill").font(.system(size: 12))
                            Text("Book ride").bucks(.labelMedium).fontWeight(.bold)
                        }
                        .foregroundStyle(gate.closed ? BucksColor.glassMuted : BucksColor.onSurface)
                        .padding(.horizontal, 12).frame(minHeight: 36)
                        .background(Capsule().fill(BucksColor.glassWash))
                        .frame(minHeight: 44).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                    .accessibilityLabel(gate.closed ? "Book ride, not open near you yet" : "Book ride")
                }
            }.padding(.horizontal, 6)

            if let r = d.ride { ActiveRideCard(ride: r) { if let route = Route.ride(for: r.status) { router.showRide(route) } } }
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .bucksGlass(.thick, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
        .padding(.horizontal, BucksSpace.s).padding(.bottom, BucksSpace.s)
    }

    private var searchBar: some View {
        HStack(spacing: BucksSpace.s) {
            Image(systemName: "magnifyingglass").font(.system(size: 17, weight: .semibold)).foregroundStyle(BucksColor.onSurface)
                .padding(.leading, 14)
            TextField("", text: $keyword, prompt: Text("Search shops, products, services, auto…").foregroundStyle(BucksColor.glassMuted))
                .bucksFont(.bodyMedium).fontWeight(.semibold).foregroundStyle(BucksColor.onSurface).tint(BucksColor.onSurface)
                .focused($searchFocused)
                .submitLabel(.search)
                .onSubmit {
                    searchFocused = false
                    openFullSearch(trimmedKeyword)
                }
                .frame(minHeight: 46)
                .accessibilityLabel("Search shops, products, services, auto")

            if !keyword.isEmpty {
                Button {
                    keyword = ""
                    selectedHit = nil
                    selectedDriver = nil
                } label: {
                    Image(systemName: "xmark").font(.system(size: 12, weight: .bold)).foregroundStyle(BucksColor.onSurface)
                        .frame(width: 30, height: 30).background(Circle().fill(BucksColor.glassWash))
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityLabel("Clear search")

                Button {
                    searchFocused = false
                    openFullSearch(trimmedKeyword)
                } label: {
                    Image(systemName: "arrow.right").font(.system(size: 14, weight: .bold)).foregroundStyle(BucksColor.onPrimary)
                        .frame(width: 36, height: 36).background(Circle().fill(BucksColor.primary))
                }
                .buttonStyle(.plain).accessibilityLabel("All search results").padding(.trailing, 5)
            } else {
                Button {
                    openFullSearch("")
                } label: {
                    Image(systemName: "slider.horizontal.3").font(.system(size: 16, weight: .semibold)).foregroundStyle(BucksColor.onSurfaceVariant)
                        .frame(width: 40, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityLabel("Filters and full search")

                Button {
                    searchFocused = false
                    assistantSeed = ""
                    assistantListening = true
                    showAssistant = true
                } label: {
                    Image(systemName: "mic.fill").font(.system(size: 17, weight: .semibold)).foregroundStyle(BucksColor.onPrimary)
                        .frame(width: 36, height: 36)
                        .background(Circle().fill(BucksColor.primary))
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityLabel("Speak to Bucks").padding(.trailing, 4)
            }
        }
        .frame(minHeight: 52)
        .bucksGlass(.regular, in: Capsule(style: .continuous))
        .overlay(
            Capsule(style: .continuous)
                .strokeBorder(searchFocused || !keyword.isEmpty ? BucksColor.primary : Color.clear, lineWidth: 1.5)
        )
    }

    private var keywordShowcaseSection: some View {
        let total = keywordHits.count + keywordVehicles.count
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                if searchingKeyword { ProgressView().controlSize(.small) }
                Text(searchingKeyword ? "Searching “\(trimmedKeyword)”…" : "\(total) \(total == 1 ? "match" : "matches") for “\(trimmedKeyword)”")
                    .bucks(.labelLarge).foregroundStyle(BucksColor.onSurface).lineLimit(1)
                Spacer(minLength: 0)
                Button("All results") {
                    searchFocused = false
                    openFullSearch(trimmedKeyword)
                }
                .buttonStyle(.plain).font(.bucks(.labelLarge)).foregroundStyle(BucksColor.primary)
                Button("Clear") {
                    keyword = ""
                    selectedHit = nil
                    selectedDriver = nil
                    searchFocused = false
                }
                .buttonStyle(.plain).font(.bucks(.labelLarge)).foregroundStyle(BucksColor.onSurfaceVariant)
            }
            if !searchingKeyword && keywordHits.isEmpty && keywordVehicles.isEmpty {
                HStack(spacing: 8) {
                    Muted("No nearby pins matched “\(trimmedKeyword)”.")
                        .frame(maxWidth: .infinity, alignment: .leading)
                    SmallButton("Search 50 km", tonal: true) {
                        searchFocused = false
                        openFullSearch(trimmedKeyword)
                    }
                }
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(keywordVehicles) { opt in
                            VStack(alignment: .leading, spacing: 6) {
                                HStack(spacing: 6) {
                                    Image(systemName: opt.vehicle.systemImage).foregroundStyle(homeVehicleColor)
                                    Text(opt.model.isEmpty ? opt.vehicle.label : "\(opt.model) · \(opt.plate)")
                                        .bucks(.titleSmall).foregroundStyle(BucksColor.onSurface).lineLimit(1)
                                }
                                Muted("\(opt.minutesAway) min · \(opt.distanceText) · ₹\(opt.base)+₹\(opt.perKm)/km", maxLines: 1)
                                HStack(spacing: 6) {
                                    SmallButton("Book") {
                                        session.setRideKind(opt.vehicle)
                                        session.startRide()
                                        session.dispatch.selectOnly(opt.pick)
                                        router.push(.destination)
                                    }
                                    SmallButton("Ring all", tonal: true) {
                                        session.setRideKind(opt.vehicle)
                                        session.dispatch.clearPicks()
                                        session.startRide()
                                        router.push(.destination)
                                    }
                                }
                            }
                            .padding(10).frame(width: 226, alignment: .leading)
                            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(BucksColor.surface))
                            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(BucksColor.outlineVariant, lineWidth: 1))
                        }

                        ForEach(keywordHits.prefix(15)) { h in
                            let pt = keywordPoints[h.id] ?? mapPoints[h.id]
                            let isSel = selectedHit?.id == h.id
                            let dist = h.distanceM > 0 ? formatDistance(h.distanceM) : ""
                            let sub = h.matchedItem != nil
                                ? [h.title, dist].filter { !$0.isEmpty }.joined(separator: " · ")
                                : [h.category, dist].filter { !$0.isEmpty }.joined(separator: " · ")
                            VStack(alignment: .leading, spacing: 6) {
                                HStack(spacing: 8) {
                                    Circle().fill(h.online ? (h.kind == "SKILL" || h.kind == "SERVICE" ? homeServiceColor : homeShopColor) : BucksColor.outline)
                                        .frame(width: 8, height: 8)
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(h.matchedItem ?? h.title).bucks(.titleSmall).foregroundStyle(BucksColor.onSurface).lineLimit(1)
                                        if !sub.isEmpty { Muted(sub, maxLines: 1) }
                                    }.frame(maxWidth: .infinity, alignment: .leading)
                                    if let p = h.matchedItem != nil ? h.minPrice : nil, p > 0 {
                                        Text("₹\(p)").bucks(.labelLarge).fontWeight(.bold).foregroundStyle(homeShopColor)
                                    }
                                }
                                HStack(spacing: 6) {
                                    SmallButton("Open") { router.push(.listing(h.id)) }
                                    if let pt {
                                        SmallButton("Route", tonal: true) { openMapsTo(router, name: h.title, detail: h.area, at: pt) }
                                    }
                                }
                            }
                            .padding(10).frame(width: 226, alignment: .leading)
                            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(isSel ? BucksColor.primaryContainer.opacity(0.35) : BucksColor.surface))
                            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(isSel ? BucksColor.primary : BucksColor.outlineVariant, lineWidth: isSel ? 2 : 1))
                            .contentShape(Rectangle())
                            .onTapGesture {
                                selectedDriver = nil
                                selectedHit = h
                                if let pt { cmds.moveTo(pt, zoom: 15.2) }
                            }
                        }
                    }
                }
            }
        }
    }

    private func openFullSearch(_ q: String) {
        if !q.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            Prefs.shared.recordSearch(q)
        }
        if session.cloud {
            session.discover.useService(nil)
            session.discover.pendingQuery = q
            router.push(.search)
        } else {
            session.startRide(); router.push(.destination)
        }
    }

    private func pinPreviewCard(_ h: SearchHit) -> some View {
        let isService = h.kind == "SKILL" || h.kind == "SERVICE"
        let accent = isService ? homeServiceColor : homeShopColor
        return BucksCard(padding: 12) {
            HStack(alignment: .top, spacing: 10) {
                Circle().fill(h.online ? accent : BucksColor.outline).frame(width: 10, height: 10).padding(.top, 6)
                VStack(alignment: .leading, spacing: 2) {
                    Text(h.title).bucks(.titleSmall).foregroundStyle(BucksColor.onSurface).lineLimit(1)
                    Muted([h.category, h.online ? "Online now" : "", formatDistance(h.distanceM)].filter { !$0.isEmpty }.joined(separator: " · "), maxLines: 1)
                }.frame(maxWidth: .infinity, alignment: .leading)
                Button { selectedHit = nil } label: {
                    Image(systemName: "xmark").font(.system(size: 13, weight: .semibold)).foregroundStyle(BucksColor.onSurfaceVariant).frame(width: 44, height: 44).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityLabel("Close preview")
            }
            HStack(spacing: 8) {
                SmallButton("Open") { router.push(.listing(h.id)) }
                if let pt = keywordPoints[h.id] ?? mapPoints[h.id] {
                    SmallButton("Route", tonal: true) { openMapsTo(router, name: h.title, detail: h.area, at: pt) }
                }
            }.padding(.top, 8)
        }
    }

    private func driverPreviewCard(_ drv: Driver) -> some View {
        BucksCard(padding: 12) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: drv.vehicle.systemImage).foregroundStyle(homeVehicleColor).font(.system(size: 20)).padding(.top, 2)
                VStack(alignment: .leading, spacing: 2) {
                    Text(drv.vehicle.label + " online").bucks(.titleSmall).foregroundStyle(BucksColor.onSurface)
                    if let at = drv.at { Muted(String(format: "%.1f km away · Ready for rides", Geo.distanceKm(session.mePos, at))) }
                }.frame(maxWidth: .infinity, alignment: .leading)
                Button { selectedDriver = nil } label: {
                    Image(systemName: "xmark").font(.system(size: 13, weight: .semibold)).foregroundStyle(BucksColor.onSurfaceVariant).frame(width: 44, height: 44).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityLabel("Close preview")
            }
            HStack(spacing: 8) {
                SmallButton("Book \(drv.vehicle.label.lowercased())") {
                    session.setRideKind(drv.vehicle)
                    session.startRide()
                    router.push(.destination)
                }
            }.padding(.top, 8)
        }
    }

    // MARK: helpers & pins

    private var myInitials: String { let i = initials(session.me?.name ?? ""); return i.isEmpty ? "?" : i }
    private var homeAccuracyRing: (center: LatLng, meters: Double)? {
        guard session.hereKnown, let acc = session.hereAccuracyM, acc >= 15, acc <= 500 else { return nil }
        return (session.mePos, acc)
    }
    private var onlineRiders: [Driver] { d.drivers.filter { $0.online && $0.at != nil } }
    private var trimmedKeyword: String { keyword.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var keywordActive: Bool { trimmedKeyword.count >= 2 }
    private var isVehicleKeyword: Bool {
        keywordActive && isRideKeyword(trimmedKeyword)
    }

    private var liveSummaryText: String {
        let shopsLive = mapHits.filter { $0.online && $0.kind == "BUSINESS" }.count
        let svcLive = mapHits.filter { $0.online && ($0.kind == "SKILL" || $0.kind == "SERVICE") }.count
        let vehLive = onlineRiders.count
        var parts: [String] = []
        if shopsLive > 0 { parts.append("\(shopsLive) shops") }
        if svcLive > 0 { parts.append("\(svcLive) services") }
        if vehLive > 0 { parts.append("\(vehLive) vehicles") }
        return parts.isEmpty ? "No live pins nearby yet" : parts.joined(separator: " · ") + " online"
    }

    private var pins: [MapPin] {
        let mePt = session.mePos
        var out: [MapPin] = [MapPin(id: "me", at: mePt, title: "You", tint: driverMeColor, isMe: true)]
        var badged: [LatLng] = []

        if keywordActive {
            let sortedHits = keywordHits.sorted { $0.online && !$1.online }
            for h in sortedHits.prefix(25) {
                guard let pt = keywordPoints[h.id] ?? mapPoints[h.id] else { continue }
                let isSvc = h.kind == "SKILL" || h.kind == "SERVICE"
                let tint = h.online ? (isSvc ? homeServiceColor : homeShopColor) : BucksColor.outline
                let isSel = selectedHit?.id == h.id
                let label: String
                if let item = h.matchedItem, let p = h.minPrice, p > 0 {
                    label = "\(item.prefix(10)) · ₹\(p)"
                } else {
                    label = String(h.title.prefix(14))
                }
                let showBadge = isSel || shouldShowSpacedBadge(pt, badged: &badged, mePt: mePt, maxBadges: 8, minGapKm: 0.14, minFromMeKm: 0)
                out.append(MapPin(id: "h-\(h.id)", at: pt, title: h.title, tint: tint, badge: showBadge ? label : nil, selected: isSel,
                                  avatar: true, photo: Backend.shared.listingPhoto(h.photoUrl)))
            }
            if isVehicleKeyword {
                let wanted = inferredVehicleKind(trimmedKeyword)
                let matchedRiders = onlineRiders.filter { wanted == nil || $0.vehicle == wanted }
                for (i, r) in matchedRiders.prefix(15).enumerated() {
                    guard let at = r.at else { continue }
                    let opt = keywordVehicles.filter { $0.vehicle == r.vehicle }[safe: i]
                        ?? liveVehicles.filter { $0.vehicle == r.vehicle }[safe: i]
                    let isSel = selectedDriver?.id == r.id
                    let label = opt.map { "\(r.vehicle.label) · ₹\($0.base)+\($0.perKm)" } ?? r.vehicle.label
                    let showBadge = isSel || shouldShowSpacedBadge(at, badged: &badged, mePt: mePt, maxBadges: 8, minGapKm: 0.14, minFromMeKm: 0)
                    out.append(MapPin(id: "d-\(r.id)", at: at, title: r.vehicle.label, tint: homeVehicleColor, badge: showBadge ? label : nil, selected: isSel))
                }
            }
            return out
        }

        // Ambient Browse Mode: max 3 spatially separated badges + selected pin
        for h in mapHits.sorted(by: { $0.online && !$1.online }).prefix(25) {
            guard let pt = mapPoints[h.id] else { continue }
            let isSvc = h.kind == "SKILL" || h.kind == "SERVICE"
            let tint = h.online ? (isSvc ? homeServiceColor : homeShopColor) : BucksColor.outline
            let isSel = selectedHit?.id == h.id
            let showBadge = isSel || (h.online && shouldShowSpacedBadge(pt, badged: &badged, mePt: mePt, maxBadges: 3, minGapKm: 0.45))
            out.append(MapPin(id: "h-\(h.id)", at: pt, title: h.title, tint: tint, badge: showBadge ? String(h.title.prefix(14)) : nil, selected: isSel,
                              avatar: true, photo: Backend.shared.listingPhoto(h.photoUrl)))
        }
        // Then every other page on Bucks, so the overview shows them all; only the chosen one gets a label.
        let shown = Set(out.map(\.id))
        for o in overview.prefix(300) where !shown.contains("h-\(o.id)") {
            let online = o.online ?? false
            let isSvc = o.kind == "SKILL" || o.kind == "SERVICE"
            let tint = online ? (isSvc ? homeServiceColor : homeShopColor) : BucksColor.outline
            let isSel = selectedHit?.id == o.id
            out.append(MapPin(id: "h-\(o.id)", at: o.at, title: o.title, tint: tint, badge: isSel ? String(o.title.prefix(14)) : nil, selected: isSel,
                              avatar: true, photo: Backend.shared.listingPhoto(o.photoUrl)))
        }
        for (i, r) in onlineRiders.prefix(15).enumerated() {
            guard let at = r.at else { continue }
            let opt = liveVehicles.filter { $0.vehicle == r.vehicle }[safe: i]
            let isSel = selectedDriver?.id == r.id
            let label = opt.map { "\(r.vehicle.label) · ₹\($0.base)+\($0.perKm)" } ?? r.vehicle.label
            out.append(MapPin(id: "d-\(r.id)", at: at, title: r.vehicle.label, tint: homeVehicleColor, badge: isSel ? label : nil, selected: isSel))
        }
        return out
    }

    private func handlePinTap(_ id: String) {
        if id.hasPrefix("h-"), let h = (keywordHits + mapHits).first(where: { "h-" + $0.id == id }) ?? overview.first(where: { "h-" + $0.id == id })?.hit {
            selectedHit = h; selectedDriver = nil
            if let pt = keywordPoints[h.id] ?? mapPoints[h.id] ?? overview.first(where: { $0.id == h.id })?.at { cmds.moveTo(pt) }
        } else if id.hasPrefix("d-"), let drv = onlineRiders.first(where: { "d-" + $0.id == id }) {
            selectedDriver = drv; selectedHit = nil
            if let at = drv.at { cmds.moveTo(at) }
        }
    }

    /// The overview: frame every page once as Home opens. Without one the map centres on me as before.
    private func loadOverview() async {
        let spots: [MapSpot] = session.cloud ? ((try? await Backend.shared.mapOverview()) ?? []) : []
        if Task.isCancelled { return }
        overview = spots
        overviewDone = true
        guard !userMoved else { return }
        let frame = overviewFrame(spots.map(\.at))
        if frame.isEmpty { cmds.moveTo(session.mePos, zoom: 14.2) } else { cmds.fitPoints(frame, maxZoom: 14) }
    }

    private func loadMapListings(near: LatLng) async {
        guard session.cloud else { return }
        loadingMap = true; defer { loadingMap = false }
        if let hits = try? await Backend.shared.search("", at: near, radiusM: 10_000) {
            let nonDrivers = hits.filter { $0.kind != "DRIVER" }
            let pts = (try? await Backend.shared.listingPoints(nonDrivers.prefix(40).map(\.id))) ?? [:]
            if Task.isCancelled { return }
            mapHits = nonDrivers
            mapPoints = pts
            lastLoadedCenter = near
            staleArea = false
        }
        if let opts = try? await Backend.shared.rideOptions(near, kind: nil), !Task.isCancelled {
            liveVehicles = opts
        }
    }

    private func loadKeywordMatches() async {
        let q = trimmedKeyword
        guard session.cloud, q.count >= 2 else {
            keywordHits = []; keywordPoints = [:]; keywordVehicles = []; searchingKeyword = false
            return
        }
        searchingKeyword = true
        try? await Task.sleep(nanoseconds: 280_000_000)
        if Task.isCancelled { return }
        let center = lastLoadedCenter ?? session.mePos
        let hits = ((try? await Backend.shared.search(q, at: center, radiusM: 15_000)) ?? []).filter { $0.kind != "DRIVER" }
        let pts = (try? await Backend.shared.listingPoints(hits.prefix(30).map(\.id))) ?? [:]
        let opts: [RideOption] = isVehicleKeyword ? ((try? await Backend.shared.rideOptions(center, kind: inferredVehicleKind(q))) ?? []) : []
        if Task.isCancelled { return }
        keywordHits = hits
        keywordPoints = pts
        keywordVehicles = opts
        searchingKeyword = false
        let nearbyPts = hits.prefix(15).compactMap { pts[$0.id] }.filter { Geo.distanceKm(center, $0) <= 20 }
        var fitTargets = nearbyPts.isEmpty ? hits.prefix(1).compactMap { pts[$0.id] } : nearbyPts
        if !fitTargets.isEmpty {
            if session.hereKnown, Geo.distanceKm(center, session.mePos) <= 20, fitTargets.contains(where: { Geo.distanceKm(session.mePos, $0) <= 20 }) {
                fitTargets.append(session.mePos)
            }
            cmds.fitPoints(fitTargets, maxZoom: 15.5)
        }
    }

    private var goOnlinePill: some View {
        Button { showOnline = true } label: {
            HStack(spacing: BucksSpace.s) {
                Text(d.online ? "Online" : "Go online").font(.bucks(.labelMedium)).fontWeight(.bold).foregroundStyle(BucksColor.onSurface)
                ZStack(alignment: d.online ? .trailing : .leading) {
                    Capsule().fill(d.online ? BucksColor.good : BucksColor.onSurface.opacity(0.22)).frame(width: 40, height: 24)
                    Circle().fill(.white).frame(width: 18, height: 18).shadow(color: .black.opacity(0.25), radius: 1.5, y: 1).padding(3)
                }
            }
            .padding(.leading, 12).padding(.trailing, 6).frame(minHeight: 36)
            .background(Capsule().fill(BucksColor.glassWash))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func mapControl(_ icon: String, _ label: String, busy: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            ZStack {
                if busy { ProgressView().controlSize(.small) }
                else { Image(systemName: icon).font(.system(size: 18, weight: .medium)).foregroundStyle(BucksColor.glassInk) }
            }
            .frame(width: 48, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain).disabled(busy).accessibilityLabel(label)
    }

    private func locate() {
        let loc = session.location
        if loc.notDetermined { loc.requestPermission(); return }
        guard loc.hasPermission else { cmds.moveTo(session.mePos, zoom: 15); session.toast("Location is off for Bucks. Turn it on in Settings."); return }
        locating = true
        Task {
            let ok = await session.refreshLocation()
            locating = false
            let target = ok ? session.here : session.mePos
            cmds.moveTo(target, zoom: 15)
            lastLoadedCenter = target
            areaReload += 1
        }
    }
}

private struct ActiveRideCard: View {
    let ride: Ride
    var onReturn: () -> Void
    private var detail: String? {
        switch ride.status {
        case .searching: return "Looking for a nearby \(ride.kind.label.lowercased()) driver"
        case .noDriver: return "Nobody accepted yet. Return to ring again."
        case .matched:
            let first = ride.driver?.name.components(separatedBy: " ").first.flatMap { $0.isEmpty ? nil : "\($0) is on the way" } ?? "Your driver is on the way"
            let eta = ride.etaMin < 0 ? nil : (ride.etaMin == 0 ? "under a minute" : "\(ride.etaMin) min")
            return first + (eta.map { " · \($0) away" } ?? "")
        case .arrived: return "Your driver is here. Share PIN \(ride.pin) to start."
        case .inRide: return "On the way to \(ride.dest.name)"
        case .completed: return "Trip finished. Pay ₹\(ride.fare) to close it."
        case .paid: return "Paid. Rate your ride, or skip it."
        case .cancelled: return nil
        }
    }
    var body: some View {
        if let detail {
            BucksCard(tint: true, padding: 14) {
                HStack {
                    VStack(alignment: .leading, spacing: 0) {
                        Text("Ride in progress").bucks(.titleMedium).foregroundStyle(BucksColor.onSurface)
                        Muted(detail)
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(.trailing, 10)
                    SmallButton("Return", action: onReturn).fixedSize()
                }
            }
        }
    }
}

private struct HomeTopChromeHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}
