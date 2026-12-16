import SwiftUI
import BucksCore

private let etaFormatter: DateFormatter = {
    let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "h:mma"; return f
}()

/// Pick the vehicle type: the platform fare, the nearest driver's distance and ETA, and why a trip can't be booked.
struct ChooseRideScreen: View {
    @Environment(AppSession.self) private var session
    @Environment(Router.self) private var router
    @State private var loader = RoadRouteLoader()

    var body: some View {
        Group { if let dest = session.rideDest { content(dest) } else { Color.clear } }
            .bucksBackground()
            .navigationBarBackButtonHidden(true)
            .bucksHideNavigationBar()
    }

    private func content(_ dest: Place) -> some View {
        let me = session.pickupAt
        let road = loader.route
        var pins = [MapPin(id: "me", at: me, title: "You", tint: BucksColor.accent, isMe: true),
                    MapPin(id: "dest", at: dest.at, title: dest.name, tint: BucksColor.primary)]
        pins += session.dispatch.drivers.filter(\.online).compactMap { d in d.at.map { MapPin(id: "d-\(d.id)", at: $0, tint: BucksColor.good) } }
        let problem = session.bookingProblem(dest)
        // Glass "Book a ride" board: full-bleed map, a glass top row (back, the route, trip safety), the thick sheet with the vehicles.
        return ZStack {
            BucksMap(pins: pins, route: MapServices.RoadRoute.line(road, me, dest.at))
                .ignoresSafeArea()
            HStack(alignment: .top, spacing: 8) {
                GlassIconButton("arrow.left", label: "Back") { router.pop() }
                // The route: tap to change the destination (adding stops or swapping is not supported yet).
                Button { router.pop() } label: {
                    VStack(alignment: .leading, spacing: 0) {
                        routeLine(Circle().fill(BucksColor.good), session.ridePickup?.name ?? "Current location")
                        Rectangle().fill(BucksColor.onSurface.opacity(0.08)).frame(height: 1)
                        routeLine(RoundedRectangle(cornerRadius: 2).fill(BucksColor.onSurface), dest.name)
                    }
                    .padding(.leading, 14).padding(.trailing, 8).padding(.vertical, 2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .bucksGlass(.regular, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityLabel("Route from \(session.ridePickup?.name ?? "current location") to \(dest.name). Change destination")
                GlassIconButton("checkmark.shield", label: "Trip safety") { router.push(.settingsSafety) }
            }
            .padding(.horizontal, BucksSpace.edge).padding(.top, 8)
            .frame(maxHeight: .infinity, alignment: .top)
            VStack(spacing: 0) {
                Spacer(minLength: 0)
                Sheet {
                    HStack(alignment: .firstTextBaseline) {
                        Text("Choose a ride").glass(.section).foregroundStyle(BucksColor.onSurface).accessibilityAddTraits(.isHeader)
                        Spacer(minLength: 8)
                        Text(String(format: "%.1f km", dest.km)).bucks(.bodySmall).foregroundStyle(BucksColor.onSurfaceVariant)
                    }
                    VStack(spacing: 6) { ForEach(VehicleKind.passenger, id: \.self) { row($0, dest: dest, me: me) } }.padding(.top, 12)
                    // Choose your ride: the free vehicles of this kind with their price; tick some to ring only them, or ring all.
                    RideOptionsList(kind: session.rideKind, km: dest.km).padding(.top, 12)
                    // Fares are estimates until the server prices the trip; a trip the server would refuse is stopped here with the reason.
                    if let problem { Notice(problem).padding(.top, 12) }
                    else { Muted("Bucks sets the fare from the distance; there's no bidding. Pay the driver after the trip.").padding(.top, 10) }
                    DarkButton(bookTitle, enabled: problem == nil && (session.onlineCount(session.rideKind) > 0 || !session.dispatch.rideOptions.isEmpty)) { router.push(.confirmPickup) }.padding(.top, 14)
                }
            }
        }
        // The server-configured fares (fare_base, fare_<kind>_per_km) replace fallback constants when available.
        .task { await session.refreshFareConfig() }
        // The road distance replaces the straight-line one for the fare once the route arrives.
        .task(id: RouteKey(me, dest.at)) {
            await loader.load(from: me, to: dest.at)
            if let r = loader.route { session.setDestKm(r.km) }
        }
        // The picker's list follows the pick-up and the vehicle type, and refreshes while the screen is open.
        .task(id: "\(session.rideKind.rawValue)|\(me.lat)|\(me.lng)") {
            while !Task.isCancelled {
                await session.dispatch.loadRideOptions(at: me, kind: session.rideKind)
                try? await Task.sleep(nanoseconds: 15_000_000_000)
            }
        }
        .onAppear { session.dispatch.mapShown() }
        .onDisappear { session.dispatch.mapHidden() }
    }

    /// "Ring all 4 autos", "Ring 2 picked", or the plain "Book auto" when the server gives no list.
    private var bookTitle: String {
        let k = session.rideKind, all = session.dispatch.rideOptions.count, n = session.dispatch.pickedOptions.count
        if n > 0 { return "Ring \(n) picked" }
        if all > 0 { return all == 1 ? "Ring the \(k.label.lowercased()) nearby" : "Ring all \(all) \(k.label.lowercased())s" }
        return "Book \(k.label.lowercased())"
    }

    private func row(_ k: VehicleKind, dest: Place, me: LatLng) -> some View {
        let nearest = session.dispatch.ring(from: me, kind: k).first
        let on = session.rideKind == k
        let f = session.fare(k, km: dest.km)
        let away = nearest.map { max(1, Int($0.distanceKm * 2.5)) }
        let eta = away.map { etaFormatter.string(from: Date().addingTimeInterval(Double(($0 + Int(dest.km * 3)) * 60))).lowercased() }
        let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
        return Button { session.setRideKind(k) } label: {
            // Radio row: the chosen one gets a ring and a filled tick, not only a different colour. Outline icons: no vehicle photos yet.
            HStack(spacing: 12) {
                VehicleArtwork(kind: k.rawValue, size: CGSize(width: 68, height: 48)).opacity(nearest != nil ? 1 : 0.45)
                VStack(alignment: .leading, spacing: 2) {
                    Text(k.label).bucks(.titleLarge).foregroundStyle(BucksColor.onSurface)
                    Muted(away.map { "\($0) \($0 == 1 ? "min" : "mins") away · Drop \(eta ?? "")" } ?? "No drivers online nearby", maxLines: 2)
                    Muted("Up to \(k.maxPassengers) people", maxLines: 1)
                }.frame(maxWidth: .infinity, alignment: .leading)
                // Spec v1.2 (H5): Phase 1 fares are platform-set, so one exact fare, never "from" or a range.
                Text("₹\(f)").bucks(.titleLarge).foregroundStyle(BucksColor.onSurface)
                ZStack {
                    Circle().strokeBorder(BucksColor.onSurface.opacity(on ? 0 : 0.25), lineWidth: 2)
                    if on { Circle().fill(BucksColor.onSurface); Image(systemName: "checkmark").font(.system(size: 11, weight: .heavy)).foregroundStyle(BucksColor.surface) }
                }.frame(width: 22, height: 22).accessibilityHidden(true)
            }
            .padding(.vertical, 8).padding(.leading, 8).padding(.trailing, 14)
            .background(shape.fill(on ? BucksColor.surfaceVariant : .clear))
            .overlay(shape.strokeBorder(on ? BucksColor.onSurface : .clear, lineWidth: 2))
            .contentShape(shape)
        }.buttonStyle(.plain).disabled(nearest == nil)
        .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
    }

    private func routeLine(_ mark: some View, _ text: String) -> some View {
        HStack(spacing: 10) {
            mark.frame(width: 10, height: 10)
            Text(text).bucks(.titleSmall).fontWeight(.bold).foregroundStyle(BucksColor.onSurface).lineLimit(2)
        }.frame(minHeight: 40)
    }
}
