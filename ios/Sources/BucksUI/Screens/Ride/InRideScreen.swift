import SwiftUI
import BucksCore

/// The trip itself: the car on the road to the destination, distance left, SOS and share.
struct InRideScreen: View {
    @Environment(AppSession.self) private var session
    @State private var loader = RoadRouteLoader()

    var body: some View {
        Group { if let r = session.dispatch.ride, let d = r.driver { content(r, d) } else { Color.clear } }
            .bucksBackground()
            .navigationBarBackButtonHidden(true)
            .bucksHideNavigationBar()
    }

    private func content(_ r: Ride, _ d: Driver) -> some View {
        let car = r.driverPoint ?? session.mePos
        let left = String(format: "%.1f", (1 - r.progress) * r.dest.km)
        // Glass trip: full-bleed map with SOS on glass; the thick sheet with the progress, "Are you OK?" and Share trip.
        return ZStack {
            BucksMap(pins: [MapPin(id: "dest", at: r.dest.at, title: r.dest.name, tint: BucksColor.onSurface), MapPin(id: "car", at: car, title: "You", tint: BucksColor.accent, isMe: true)],
                     route: MapServices.RoadRoute.line(loader.route, car, r.dest.at), zoomMeters: 1500)
                .ignoresSafeArea()
            SosAction(taskId: r.id, here: { car }, pill: true)
                .padding(.horizontal, BucksSpace.edge).padding(.top, 8)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
            VStack(spacing: 0) {
                Spacer(minLength: 0)
                Sheet {
                    Text("On the way to \(r.dest.name)").glass(.section).foregroundStyle(BucksColor.onSurface).accessibilityAddTraits(.isHeader)
                    Muted("\(left) km left · \(d.name) · \(d.plate)", maxLines: 2)
                    GeometryReader { g in
                        ZStack(alignment: .leading) {
                            Capsule().fill(BucksColor.outline)
                            Capsule().fill(BucksColor.onSurface).frame(width: g.size.width * min(1, max(0, r.progress)))
                        }
                    }
                    .frame(height: 6).padding(.vertical, 14)
                    .accessibilityElement().accessibilityLabel("Trip progress").accessibilityValue("\(Int(min(1, max(0, r.progress)) * 100)) percent")
                    RideCheckCard(taskId: r.id) { car }
                    LiveShareAction(taskId: r.id, cloud: session.cloud, fallback: tripShareText(r, d), text: { url in "I'm on a Bucks trip with \(d.name), \(d.model) \(d.plate). Follow it live: \(url)" }, wide: true)
                        .padding(.top, 12)
                }
            }
        }
        .task(id: RouteKey(car, r.dest.at)) { await loader.load(from: car, to: r.dest.at) }
        .onAppear { session.dispatch.mapShown() }
        .onDisappear { session.dispatch.mapHidden() }
    }
}
