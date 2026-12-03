import SwiftUI
import BucksCore
#if canImport(UIKit)
import UIKit
#endif

/// Home: a full-screen map of me and the drivers online nearby, the "Where to?" sheet with the search pill, and for a driver Go online.
/// An accepted driver trip takes Home over until it is closed.
struct HomeScreen: View {
    @Environment(AppSession.self) private var session
    @Environment(Router.self) private var router
    @Environment(\.scenePhase) private var scenePhase
    @State private var showOnline = false
    /// The sheet's handle row: shows the Recommended layer's rows under the search pill.
    @State private var expanded = false
    @Environment(\.openBucksMenu) private var openMenu
    // The map: centred on me once, then mine to move. My location re-centres it; the Recommended layer adds places (RecommendedMap.swift).
    @State private var cmds = MapCommands()
    @State private var rec = RecommendedLayer()
    @State private var locating = false

    private var d: Dispatch { session.dispatch }

    var body: some View {
        Group {
            // An accepted ride takes over Home until it's closed.
            if let dr = d.driverRide, dr.status != .ringing { DriverTripScreen() } else { home }
        }
        .bucksBackground()
        .bucksHideNavigationBar()
        // The button and the "being checked" note follow the server: reload my vehicles whenever Home comes back on screen.
        .task { await d.refreshVehicles() }
        .onChange(of: scenePhase) { _, p in if p == .active { Task { await d.refreshVehicles() } } }
    }

    // Glass Home (design board "Main"): the map runs full-bleed under two glass capsules (You, Inbox), the map controls on the
    // right and a floating thick-glass sheet with "Where to?" and the search pill. The tab bar floats below it.
    private var home: some View {
        ZStack {
            BucksMap(pins: pins + (recommended ? rec.pins : []), commands: cmds, onUserMove: { rec.mapMoved() }, recentre: !session.hereKnown,
                     onPinTap: { id in if let p = rec.place(forPin: id) { rec.selected = p; cmds.moveTo(p.at) } })
                .ignoresSafeArea()
            VStack(spacing: BucksSpace.s) {
                topCapsules
                if recommended { RecommendedControls(layer: rec) }
                Spacer(minLength: 0)
            }
            // My location and zoom, so moving the map never needs a pinch: one Clear-glass column, no text.
            BucksGlassGroup {
                VStack(spacing: 0) {
                    mapControl("location", "My location", busy: locating) { locate() }
                    Rectangle().fill(BucksColor.onSurface.opacity(0.12)).frame(width: 24, height: 1)
                    mapControl("plus", "Zoom in") { cmds.zoomIn() }
                    mapControl("minus", "Zoom out") { cmds.zoomOut() }
                }
                .padding(.vertical, 4)
                .bucksGlass(.clear, in: Capsule(style: .continuous))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
            .padding(.trailing, BucksSpace.edge).padding(.top, recommended ? 150 : 96)
            VStack(spacing: 0) {
                Spacer(minLength: 64)
                homeSheet
            }
        }
        .onAppear {
            d.mapShown(); d.startDriversFeed()
        }
        .onDisappear { d.mapHidden() }
        .sheet(isPresented: $showOnline) { OnlineSheet(onEarnings: { router.push(.vehicleStats) }) }
        .sheet(item: $rec.postsFor) { p in PlacePostsSheet(place: p) }
        .task(id: recommended ? rec.loadKey : "off") { if recommended { await rec.load(cmds) } }
    }

    /// You (my initials; opens the You tab, where the old side menu now lives) and Inbox (Messages + Alerts, with the unread dot).
    private var topCapsules: some View {
        HStack {
            Button { router.select(.account) } label: {
                Text(myInitials).font(.bucks(.labelLarge)).foregroundStyle(BucksColor.onSurface)
                    .frame(width: 36, height: 36).background(Circle().fill(BucksColor.surfaceVariant))
                    .frame(width: 48, height: 48).bucksGlass(.regular, in: Circle()).contentShape(Circle())
            }
            .buttonStyle(.plain).accessibilityLabel("You")
            Spacer(minLength: 0)
            // Driver online (board "Driver"): the status and today's earnings in one Regular-glass capsule; a tap opens the online sheet.
            if d.online {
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
                .buttonStyle(.plain).accessibilityLabel("You're online. Today \(session.earningsToday) rupees").accessibilityHint("Opens your vehicle and earnings")
                Spacer(minLength: 0)
            }
            GlassIconButton("tray", label: inboxCount > 0 ? "Inbox, \(inboxCount) new" : "Inbox", size: 48, dot: inboxCount > 0) { router.push(.messages) }
        }
        .padding(.horizontal, BucksSpace.edge).padding(.top, BucksSpace.s)
    }

    private var myInitials: String { let i = initials(session.me?.name ?? ""); return i.isEmpty ? "?" : i }
    private var inboxCount: Int { session.chat.unread + session.chat.notesUnread }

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

    /// The floating sheet: handle row (shows or hides the extra rows), "Where to?" with Go online (drivers) or the drivers nearby,
    /// the search pill, then the ride in progress, notices and the Recommended layer.
    private var homeSheet: some View {
        VStack(alignment: .leading, spacing: BucksSpace.m) {
            Button { withAnimation(.snappy(duration: 0.25)) { expanded.toggle() } } label: {
                Capsule().fill(BucksColor.onSurface.opacity(0.22)).frame(width: 36, height: 5)
                    .frame(maxWidth: .infinity, minHeight: 28).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(expanded ? "Collapse sheet" : "Show more").accessibilityAddTraits(.isButton)
            .padding(.bottom, -BucksSpace.s)
            HStack(spacing: BucksSpace.s) {
                Text("Where to?").glass(.section).foregroundStyle(BucksColor.onSurface).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                if showFab { goOnlinePill } else { driversNearby }
            }
            .padding(.horizontal, 6).frame(minHeight: 36)
            searchPill
            if let r = d.ride { ActiveRideCard(ride: r) { if let route = Route.ride(for: r.status) { router.showRide(route) } } }
            // A vehicle the server hasn't activated yet: say why there is no Go online, and where to look.
            if let v = d.waitingVehicle, !showFab {
                VStack(alignment: .leading, spacing: 8) {
                    Notice(v.status == "SUSPENDED" ? "Your \(v.model.isEmpty ? "vehicle" : v.model) (\(v.plate)) is suspended, so you can't go online with it. Open Manage listings for details."
                           : "Bucks is still checking your \(v.model.isEmpty ? "vehicle" : v.model) (\(v.plate)). Go online appears here once it's active.")
                    SmallButton("Manage listings", tonal: true) { router.push(.vehicles) }
                }
            }
            if !session.locationGranted && session.location.denied { HomeLocationNotice() }
            // Board "Home", expanded: saved places, then recent destinations (kept on this phone); a tap books a ride there.
            if expanded && d.ride == nil { placeRows }
            if recommended && (expanded || rec.selected != nil) {
                RecommendedSheetContent(layer: rec, me: session.hereKnown ? session.here : nil, onListing: { router.push(.listing($0)) },
                                        onDirections: { p in MapsPick.place = MapServices.PlaceHit(name: p.name, detail: "", at: p.at); router.push(.maps) },
                                        onPost: { router.push(.createPost) })
            }
        }
        .padding(.horizontal, 14).padding(.bottom, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .bucksGlass(.thick, in: RoundedRectangle(cornerRadius: 32, style: .continuous))
        .padding(.horizontal, BucksSpace.s).padding(.bottom, BucksSpace.s)
    }

    @ViewBuilder private var placeRows: some View {
        let saved = session.savedPlaces.compactMap { n in Geo.place(named: n).map { Place(name: n, km: Geo.round1(Geo.distanceKm(session.mePos, $0)), at: $0) } }
        let recent = session.recentPlaces.filter { r in !saved.contains { $0.name == r.name } }
        if !saved.isEmpty || !recent.isEmpty {
            VStack(spacing: 0) {
                ForEach(saved, id: \.name) { p in placeRow(p, icon: "bookmark", kind: "Saved place") }
                ForEach(recent.prefix(3), id: \.name) { p in placeRow(p, icon: "clock", kind: "Recent") }
            }
            .padding(.horizontal, 6)
        }
    }

    private func placeRow(_ p: Place, icon: String, kind: String) -> some View {
        Button { session.startRide(); session.chooseDestPlace(p.name, at: p.at); router.push(.chooseRide) } label: {
            HStack(spacing: 14) {
                Image(systemName: icon).font(.system(size: 16, weight: .medium)).foregroundStyle(BucksColor.onSurface)
                    .frame(width: 40, height: 40).background(Circle().fill(BucksColor.surface)).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(p.name).glass(.body).fontWeight(.bold).foregroundStyle(BucksColor.onSurface).lineLimit(2)
                    Text("\(kind) · \(String(format: "%.1f km", p.km))").font(.bucks(.labelMedium)).foregroundStyle(BucksColor.glassMuted)
                }
                Spacer(minLength: 0)
            }
            .frame(minHeight: 56).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// The search pill: opens Search (places, On Bucks, people). Without the server it opens the destination flow, as before.
    private var searchPill: some View {
        Button {
            if session.cloud { session.discover.useService(nil); router.push(.search) } else { session.startRide(); router.push(.destination) }
        } label: {
            HStack(spacing: BucksSpace.m) {
                Image(systemName: "magnifyingglass").font(.system(size: 20, weight: .semibold)).foregroundStyle(BucksColor.onSurface)
                Text("Search a place").bucks(.bodyLarge).fontWeight(.semibold).foregroundStyle(BucksColor.glassMuted).lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 20).frame(maxWidth: .infinity, minHeight: 60)
            .background(Capsule(style: .continuous).fill(BucksColor.surface).shadow(color: .black.opacity(0.1), radius: 12, y: 8))
            .overlay(Capsule(style: .continuous).strokeBorder(BucksColor.onSurface.opacity(0.08), lineWidth: 1))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain).accessibilityLabel("Search a place")
    }

    /// Drivers: "Go online" with a switch that shows the state; it opens the online sheet (vehicle switch, earnings, QR) as the round
    /// button did. Only offered when the server has a checked vehicle, as before. Online is a status colour, so it is green.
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
            .padding(.vertical, 4).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(d.online ? "You're online" : "Go online").accessibilityHint("Opens your vehicle and earnings")
    }

    private var driversNearby: some View {
        HStack(spacing: 6) {
            Circle().fill(riderCount > 0 ? BucksColor.good : BucksColor.outline).frame(width: 8, height: 8)
            Text(riderCount == 0 ? "No drivers nearby" : riderCount == 1 ? "1 driver nearby" : "\(riderCount) drivers nearby")
                .font(.bucks(.labelMedium)).foregroundStyle(BucksColor.glassMuted).lineLimit(2)
        }
        .accessibilityElement(children: .combine)
    }

    /// The Recommended layer needs the server and a signed-in person.
    private var recommended: Bool { session.cloud && session.me != nil }

    /// The location button: asks for permission if it's missing, takes a fresh fix and centres the map on it.
    private func locate() {
        let loc = session.location
        if loc.notDetermined { loc.requestPermission(); return }
        guard loc.hasPermission else { cmds.moveTo(session.mePos, zoom: 15); session.toast("Location is off for Bucks. Turn it on in Settings."); return }
        locating = true
        Task {
            let ok = await session.refreshLocation()
            locating = false
            cmds.moveTo(ok ? session.here : session.mePos, zoom: 15)
        }
    }

    /// Drivers with a checked vehicle get the button while offline too (it opens the sheet with their vehicle switch).
    private var showFab: Bool { d.online || d.cloudVehicle != nil }

    private var onlineRiders: [Driver] { d.drivers.filter { $0.online && $0.at != nil } }
    private var riderCount: Int { onlineRiders.count }

    private var pins: [MapPin] {
        [MapPin(id: "me", at: session.mePos, title: "You", tint: driverMeColor, isMe: true)]
            + onlineRiders.compactMap { r in r.at.map { MapPin(id: "d-\(r.id)", at: $0, title: "", tint: BucksColor.good) } }
    }

}

/// The customer's unfinished ride, always one tap from Home: leaving a ride screen with Back never cancels it, so this is the way back in
/// until the trip is rated or skipped (the pay and rate screens included).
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

/// Location is off: say so, and offer the settings.
private struct HomeLocationNotice: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Notice("Bucks can't see where you are: location permission is off. Your driver needs your exact pick-up point.")
            #if canImport(UIKit)
            SmallButton("Turn on location") { driverOpenURL(UIApplication.openSettingsURLString) }
            #endif
        }
    }
}
