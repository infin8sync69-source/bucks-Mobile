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
                    RideOptionsList(kind: session.rideKind, km: dest.km) { _ in router.push(.confirmPickup) }.padding(.top, 12)
                    if let problem { Notice(problem).padding(.top, 12) }
                    else { Muted("Compare per-vehicle pricing, book one driver, or ring all nearby. Pay after the trip.").padding(.top, 10) }
                    let hasAny = session.onlineCount(session.rideKind) > 0 || session.dispatch.rideOptions.contains { $0.vehicle == session.rideKind }
                    DarkButton(bookTitle(km: dest.km), enabled: problem == nil && hasAny) { router.push(.confirmPickup) }.padding(.top, 14)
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
        // Load ALL nearby online vehicles (bike, auto, cab) with custom pricing every 15 s.
        .task(id: "\(me.lat)|\(me.lng)") {
            while !Task.isCancelled {
                await session.dispatch.loadRideOptions(at: me, kind: nil)
                autoPickAvailableKind(me: me)
                try? await Task.sleep(nanoseconds: 15_000_000_000)
            }
        }
        .onChange(of: session.dispatch.drivers.map { "\($0.id)|\($0.online)|\($0.vehicle.rawValue)" }) { _, _ in
            autoPickAvailableKind(me: me)
        }
        .onAppear { session.dispatch.mapShown(); autoPickAvailableKind(me: me) }
        .onDisappear { session.dispatch.mapHidden() }
    }

    private func autoPickAvailableKind(me: LatLng) {
        let cur = session.rideKind
        let curAvailable = !session.dispatch.ring(from: me, kind: cur).isEmpty
            || session.dispatch.rideOptions.contains { $0.vehicle == cur }
        guard !curAvailable else { return }
        if let fallback = VehicleKind.passenger.first(where: { k in
            !session.dispatch.ring(from: me, kind: k).isEmpty || session.dispatch.rideOptions.contains { $0.vehicle == k }
        }) {
            session.setRideKind(fallback)
        }
    }

    private func bookTitle(km: Double) -> String {
        let k = session.rideKind
        let all = session.dispatch.rideOptions.filter { $0.vehicle == k }.count
        let picked = session.dispatch.pickedOptions.filter { $0.vehicle == k }
        if picked.count == 1 {
            let one = picked[0]
            return "Ring \(one.plate.isEmpty ? k.label : one.plate) · ₹\(one.fare(km: km))"
        }
        if picked.count > 1 { return "Ring \(picked.count) picked" }
        if all > 0 { return "Ring all \(all) nearby · First to accept" }
        return "Book \(k.label.lowercased())"
    }

    private func row(_ k: VehicleKind, dest: Place, me: LatLng) -> some View {
        let nearest = session.dispatch.ring(from: me, kind: k).first
        let liveOpts = session.dispatch.rideOptions.filter { $0.vehicle == k }
        let count = max(session.dispatch.ring(from: me, kind: k).count, liveOpts.count)
        let cheapest = liveOpts.min { $0.fare(km: dest.km) < $1.fare(km: dest.km) }
        let on = session.rideKind == k
        let f = cheapest?.fare(km: dest.km) ?? session.fare(k, km: dest.km)
        let away = cheapest?.minutesAway ?? nearest.map { max(1, Int($0.distanceKm * 2.5)) }
        let eta = away.map { etaFormatter.string(from: Date().addingTimeInterval(Double(($0 + Int(dest.km * 3)) * 60))).lowercased() }
        let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
        return Button { session.setRideKind(k) } label: {
            HStack(spacing: 12) {
                VehicleArtwork(kind: k.rawValue, size: CGSize(width: 68, height: 48)).opacity(count > 0 ? 1 : 0.45)
                VStack(alignment: .leading, spacing: 2) {
                    Text(count > 0 ? "\(k.label) (\(count))" : k.label).bucks(.titleLarge).foregroundStyle(BucksColor.onSurface)
                    Muted(away.map { "\($0) \($0 == 1 ? "min" : "mins") away · Drop \(eta ?? "")" } ?? "No drivers online nearby", maxLines: 2)
                    Muted(cheapest.map { "From ₹\($0.base) + ₹\($0.perKm)/km" } ?? "Up to \(k.maxPassengers) people", maxLines: 1)
                }.frame(maxWidth: .infinity, alignment: .leading)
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
        }.buttonStyle(.plain).disabled(count == 0)
        .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
    }

    private func routeLine(_ mark: some View, _ text: String) -> some View {
        HStack(spacing: 10) {
            mark.frame(width: 10, height: 10)
            Text(text).bucks(.titleSmall).fontWeight(.bold).foregroundStyle(BucksColor.onSurface).lineLimit(2)
        }.frame(minHeight: 40)
    }
}
