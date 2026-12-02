import SwiftUI
import BucksCore

/// A driver accepted: where they are, the PIN to share, contact, and the cancel option until the trip starts.
struct DriverFoundScreen: View {
    @Environment(AppSession.self) private var session
    @Environment(Router.self) private var router
    @State private var cancel = false
    @State private var loader = RoadRouteLoader()

    var body: some View {
        Group { if let r = session.dispatch.ride, let d = r.driver { content(r, d) } else { Color.clear } }
            .bucksBackground()
            .navigationBarBackButtonHidden(true)
            .bucksHideNavigationBar()
    }

    private func content(_ r: Ride, _ d: Driver) -> some View {
        let arrived = r.status == .arrived
        let me = session.mePos
        let car = r.driverPoint ?? me
        let first = d.name.components(separatedBy: " ")[0]
        let cancelling = session.dispatch.cancelling
        let headline = arrived ? "Your driver is here" : (etaText(r.etaMin).map { "Pick-up in \($0)" } ?? "Your driver is on the way")
        // Glass "Driver on the way" board: full-bleed map, back and SOS on glass, the ink status banner, then the trip card.
        return ZStack {
            BucksMap(pins: [MapPin(id: "me", at: me, title: "You", tint: BucksColor.accent, isMe: true), MapPin(id: "car", at: car, title: first, tint: BucksColor.onSurface)],
                     route: MapServices.RoadRoute.line(loader.route, car, me), zoomMeters: 1500)
                .ignoresSafeArea()
            HStack {
                // Back to Home: the ride stays open there ("Ride in progress").
                GlassIconButton("chevron.left", label: "Back to Home") { router.popToRoot() }
                Spacer()
                SosAction(taskId: r.id, here: { session.mePos }, pill: true)
            }
            .padding(.horizontal, BucksSpace.edge).padding(.top, 8)
            .frame(maxHeight: .infinity, alignment: .top)
            VStack(spacing: 0) {
                Spacer(minLength: 0)
                // The banner slides to the new status so "your driver is here" can't be missed.
                HStack(spacing: 10) {
                    Image(systemName: arrived ? "mappin.and.ellipse" : "timer").font(.system(size: 18, weight: .medium)).accessibilityHidden(true)
                    Text(headline).bucks(.titleMedium).fontWeight(.bold).frame(maxWidth: .infinity, alignment: .leading)
                        .id(headline)
                        .transition(.asymmetric(insertion: .move(edge: .bottom).combined(with: .opacity), removal: .move(edge: .top).combined(with: .opacity)))
                        .animation(.easeOut(duration: Motion.medium), value: headline)
                }
                .foregroundStyle(BucksColor.onSecondary)
                .padding(.horizontal, 20).padding(.top, 16).padding(.bottom, 16 + 22)
                .background(UnevenRoundedRectangle(topLeadingRadius: BucksRadius.sheet, topTrailingRadius: BucksRadius.sheet, style: .continuous).fill(BucksColor.secondary))
                .padding(.bottom, -22)
                .accessibilityElement(children: .combine).accessibilityAddTraits(.updatesFrequently)
                Sheet(scrollable: true) {
                    // Plate first: it's what you look for at the kerb. The PIN is neutral: green is kept for verified and protected.
                    HStack(spacing: 8) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(d.plate).glass(.section).foregroundStyle(BucksColor.onSurface)
                            Muted([d.model, d.vehicle.label].filter { !$0.isEmpty }.joined(separator: " · "), maxLines: 2)
                            HStack(spacing: 6) {
                                Text("Share PIN").bucks(.labelMedium).foregroundStyle(BucksColor.onSurfaceVariant)
                                ForEach(Array(r.pin.enumerated()), id: \.offset) { i, c in
                                    Text(String(c)).bucks(.titleSmall).fontWeight(.heavy).foregroundStyle(BucksColor.onSurface)
                                        .frame(minWidth: 24, minHeight: 28).background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(BucksColor.surfaceVariant))
                                        .popIn(index: i)
                                }
                            }
                            .padding(.top, 4)
                            .accessibilityElement(children: .ignore).accessibilityLabel("PIN \(r.pin.map(String.init).joined(separator: " "))")
                        }.frame(maxWidth: .infinity, alignment: .leading)
                        Image(systemName: d.vehicle.systemImage).font(.system(size: 40, weight: .light)).foregroundStyle(BucksColor.onSurface).accessibilityHidden(true)
                    }
                    .padding(14)
                    .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(BucksColor.outlineVariant, lineWidth: 1))
                    HStack(spacing: 12) {
                        Text(initials(d.name).isEmpty ? "?" : initials(d.name)).bucks(.titleMedium).fontWeight(.heavy).foregroundStyle(BucksColor.onSurface)
                            .frame(width: 48, height: 48).background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(BucksColor.surfaceVariant)).accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(d.name).bucks(.titleLarge).foregroundStyle(BucksColor.onSurface).lineLimit(2)
                            TrustBadge(up: d.up, down: d.down, compact: true)
                        }.frame(maxWidth: .infinity, alignment: .leading)
                        roundInk("phone", "Call \(first)") { reach(d, first) { dial($0) } }
                        roundInk("message", "Message \(first)") { reach(d, first) { sms($0) } }
                    }.padding(.top, 14)
                    BucksDivider().padding(.vertical, 14)
                    RoutePoints(pickup: r.pickupLabel.isEmpty ? "Pick-up point" : r.pickupLabel, drop: r.dest.name)
                    HStack(alignment: .firstTextBaseline, spacing: 0) {
                        Text("Total fare").bucks(.titleMedium).foregroundStyle(BucksColor.onSurface)
                        Spacer(minLength: 8)
                        Text("₹\(r.fare)").bucks(.titleLarge).foregroundStyle(BucksColor.onSurface)
                    }.padding(.vertical, 14)
                    // The driver starts the trip once they've entered your PIN.
                    HStack(spacing: 10) {
                        LiveShareAction(taskId: r.id, cloud: session.cloud, fallback: tripShareText(r, d), text: { url in "I'm on a Bucks trip with \(d.name), \(d.model) \(d.plate). Follow it live: \(url)" }, wide: true)
                        Button { cancel = true } label: {
                            Text(cancelling ? "Cancelling…" : "Cancel ride").font(.bucks(.labelLarge)).foregroundStyle(BucksColor.bad)
                                .frame(maxWidth: .infinity, minHeight: 48).background(Capsule().fill(BucksColor.surface))
                                .overlay(Capsule().strokeBorder(BucksColor.outline, lineWidth: 1)).contentShape(Capsule())
                        }.buttonStyle(.plain).disabled(cancelling)
                    }
                }
                .frame(maxHeight: 520)
            }
        }
        // A driver has accepted, so the server needs a reason (cancel_task); the driver is told why.
        .confirmationDialog("Why are you cancelling?", isPresented: $cancel, titleVisibility: .visible) {
            ForEach(CancelReasons.rider) { why in
                Button(why.label) { Task { if await session.cancelRide(reason: why.code) { router.popToRoot() } } }
            }
            Button("Keep ride", role: .cancel) {}
        } message: {
            Text(r.status == .arrived ? "\(first) is waiting at your pickup. Cancelling wastes their trip." : "\(first) is already on the way to you.")
        }
        .task(id: RouteKey(car, me)) { await loader.load(from: car, to: me) }
        .onAppear { session.dispatch.mapShown() }
        .onDisappear { session.dispatch.mapHidden() }
    }

    private func roundInk(_ icon: String, _ label: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 18, weight: .medium)).foregroundStyle(BucksColor.onSecondary)
                .frame(width: 48, height: 48).background(Circle().fill(BucksColor.secondary)).contentShape(Circle())
        }.buttonStyle(.plain).accessibilityLabel(label)
    }

    private func reach(_ d: Driver, _ first: String, _ open: (String) -> Void) {
        if d.phone.isEmpty { session.toast("\(first)'s number isn't available yet. Try again in a moment.") } else { open(d.phone) }
    }
}
