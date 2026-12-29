import SwiftUI
import BucksCore
#if canImport(UIKit)
import UIKit
#endif

extension Dispatch {
    /// The vehicle the online switch drives: the one on duty, else my first checked (ACTIVE) one.
    var cloudVehicle: VehicleRow? { (online ? vehicle : nil) ?? vehicles.first { $0.status == "ACTIVE" } }
    /// A vehicle the server hasn't activated yet (nothing checked to go online with), so Home can say why there is no button.
    var waitingVehicle: VehicleRow? { vehicles.isEmpty || vehicles.contains { $0.status == "ACTIVE" } ? nil : vehicles.first }
}

/// Round "bucks" button shown on Home for a driver; the rings around it say "you're live and receiving".
struct OnlineFab: View {
    var live: Bool
    var action: () -> Void
    var body: some View {
        Group {
            if live { PulseRings(periodMs: 2600) { core } } else { core }
        }.frame(width: 104, height: 104)
    }
    private var core: some View {
        Button(action: action) {
            BucksWordmark(color: BucksColor.onPrimary, height: 15)
                .frame(width: 72, height: 72).background(Circle().fill(BucksColor.primary)).shadow(color: .black.opacity(0.28), radius: 8, y: 4)
        }.buttonStyle(.plain).accessibilityLabel("Go online")
    }
}

/// Going online or offline with my checked vehicle, today's earnings, and the payment QR.
struct OnlineSheet: View {
    var onEarnings: () -> Void
    @Environment(AppSession.self) private var session
    @Environment(Router.self) private var router
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var alertProblem: RingAlert.Problem?
    @State private var switching = false
    @State private var showJobs = false

    private var d: Dispatch { session.dispatch }

    var body: some View {
        let liveListings = session.listings.listings.filter { $0.status == "LIVE" && ($0.kind == "BUSINESS" || $0.kind == "SKILL") }
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text(session.providerOnline ? "You're online" : "You're offline").bucks(.titleLarge).foregroundStyle(BucksColor.onSurface)
                Muted("Only online listings receive rides, orders and service requests.")
                VStack(alignment: .leading, spacing: 10) {
                    if let cv = d.cloudVehicle { vehicleRow(cv) }
                    ForEach(liveListings) { l in listingRow(l) }
                }.padding(.vertical, 14)
                if session.mockLocation { Notice("Mock location is on. Turn it off to take rides.").padding(.bottom, 10) }
                // A request rings a driver outside the app only through a notification: say so when they can't.
                if d.online, let p = alertProblem {
                    VStack(alignment: .leading, spacing: 8) {
                        Notice(p.message)
                        #if canImport(UIKit)
                        SmallButton("Notification settings", tonal: true) { driverOpenURL(UIApplication.openSettingsURLString) }
                        #endif
                    }.padding(.bottom, 10)
                }
                let statsEarned = session.listings.stats.reduce(0) { $0 + $1.earnings }
                let statsTrips = session.listings.stats.reduce(0) { $0 + $1.completed }
                let shownEarned = (session.cloud && !session.listings.stats.isEmpty) ? statsEarned : session.earningsToday
                let shownSub = (session.cloud && statsTrips > 0) ? "\(statsTrips) trips · 0% commission" : (session.cloud ? "30d · 0% commission" : "Today")
                BucksCard(onTap: { dismiss(); onEarnings() }, padding: 14) {
                    Text("₹\(shownEarned)").bucks(.titleLarge).foregroundStyle(BucksColor.onSurface)
                    Muted(shownSub, maxLines: 1)
                }
                if d.cloudVehicle != nil { availableJobsRow.padding(.top, 12) }
                if d.cloudVehicle != nil { paymentQrRow.padding(.top, 12) }
            }
            .padding(.horizontal, 20).padding(.top, 24).padding(.bottom, 28)
        }
        .bucksSheet(.medium)
        .sheet(isPresented: $showJobs) { AvailableJobsSheet(online: d.online, onAccepted: { showJobs = false; dismiss() }) }
        .task {
            await refreshAlert()
            if !d.paymentLinkLoaded { d.refreshPaymentLink() }
            if session.cloud && session.listings.stats.isEmpty { session.listings.refreshStats() }
        }
        .onChange(of: scenePhase) { _, p in if p == .active { Task { await refreshAlert() } } }
    }

    private func refreshAlert() async { alertProblem = await RingAlert.problem() }

    private func listingRow(_ l: ListingRow) -> some View {
        HStack(spacing: 12) {
            Avatar(systemImage: Studio.icon(l), size: 44)
            VStack(alignment: .leading, spacing: 0) {
                Text(l.title).bucks(.titleSmall).foregroundStyle(BucksColor.onSurface).lineLimit(1)
                Muted(Studio.onlineLabel(l.kind, l.online))
            }.frame(maxWidth: .infinity, alignment: .leading)
            ListingSwitch(Binding(get: { l.online }, set: { session.listings.setOnline(l.id, $0) }))
        }
    }

    private func vehicleRow(_ v: VehicleRow) -> some View {
        let k = v.vehicleKind
        let detail = d.online ? (k == .bike ? "Receiving delivery requests" : "Receiving ride requests") : (switching ? "Going online…" : "Offline")
        return HStack(spacing: 12) {
            VehicleArtwork(kind: v.kind, size: CGSize(width: 56, height: 40))
            VStack(alignment: .leading, spacing: 0) {
                Text("\(v.model.isEmpty ? k.label : v.model) · \(v.plate)").bucks(.titleSmall).foregroundStyle(BucksColor.onSurface).lineLimit(2)
                Muted(detail)
            }.frame(maxWidth: .infinity, alignment: .leading)
            ListingSwitch(Binding(get: { d.online }, set: { on in
                guard on != d.online else { return }
                switching = on
                Task { await session.setOnline(on, plate: v.plate); switching = false }
            }))
        }
    }

    private var availableJobsRow: some View {
        Button { showJobs = true } label: {
            HStack(spacing: 12) {
                Image(systemName: "bicycle").font(.system(size: 20, weight: .semibold)).foregroundStyle(BucksColor.primary)
                VStack(alignment: .leading, spacing: 0) {
                    Text("Available deliveries & rides").bucks(.titleSmall).foregroundStyle(BucksColor.onSurface)
                    Muted(d.online ? "Browse and accept waiting requests nearby." : "Go online first to see waiting requests.")
                }.frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.right").foregroundStyle(BucksColor.onSurfaceVariant)
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: BucksRadius.small, style: .continuous).fill(BucksColor.surfaceContainer))
            .contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    /// Drivers are paid through the UPI QR they upload; the customer's app opens it with the fare filled in.
    private var paymentQrRow: some View {
        let link = d.paymentLink
        let text = link == nil && !d.paymentLinkLoaded ? "Checking…"
            : link == nil ? "Not set. Customers pay in cash until you add one."
            : (link.flatMap { upiPayee($0) }.map { "Customers pay \($0.name) by UPI" } ?? "UPI set up")
        return Button { dismiss(); router.push(.paymentQr) } label: {
            HStack(spacing: 12) {
                Image(systemName: "qrcode").font(.system(size: 22)).foregroundStyle(BucksColor.onSurface)
                VStack(alignment: .leading, spacing: 0) {
                    Text("Payment QR").bucks(.titleSmall).foregroundStyle(BucksColor.onSurface)
                    Muted(text)
                }.frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.right").foregroundStyle(BucksColor.onSurfaceVariant)
            }
            .padding(12).background(RoundedRectangle(cornerRadius: BucksRadius.small, style: .continuous).fill(BucksColor.surfaceContainer))
            .contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}

private struct AvailableJobsSheet: View {
    var online: Bool
    var onAccepted: () -> Void
    @Environment(AppSession.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var jobs: [TaskRow] = []
    @State private var loading = true
    @State private var loadError: String?
    @State private var claiming: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    if !online {
                        Notice("Go online with an active vehicle and GPS on to see and accept waiting orders.")
                    } else if loading {
                        ProgressView().frame(maxWidth: .infinity).padding(24)
                    } else if let loadError {
                        VStack(alignment: .leading, spacing: 8) {
                            Notice("Couldn't load waiting jobs: \(loadError)")
                            SmallButton("Retry", tonal: true) { Task { await load() } }
                        }
                    } else if jobs.isEmpty {
                        Muted("No open deliveries or rides in your area right now. Keep Bucks online to get rung immediately.")
                    } else {
                        ForEach(jobs) { t in
                            let isDel = t.type == "DELIVERY"
                            VStack(alignment: .leading, spacing: 8) {
                                HStack {
                                    BrandPill(isDel ? "DELIVERY" : t.vehicleKind)
                                    Spacer()
                                    Text("₹\(t.fare)").bucks(.titleMedium).fontWeight(.bold).foregroundStyle(BucksColor.onSurface)
                                }
                                RoutePoints(
                                    pickup: t.pickupLabel.isEmpty ? (isDel ? "Shop" : "Pickup") : t.pickupLabel,
                                    drop: t.dropLabel.isEmpty ? "Drop" : t.dropLabel
                                )
                                HStack {
                                    Muted("\(t.km) km")
                                    Spacer()
                                    SmallButton(claiming == t.id ? "Accepting…" : "Accept ₹\(t.fare)") {
                                        guard claiming == nil else { return }
                                        claiming = t.id
                                        session.dispatch.acceptOpenJob(t) { ok in
                                            claiming = nil
                                            if ok { onAccepted() } else { Task { await load() } }
                                        }
                                    }
                                }
                            }
                            .padding(14)
                            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(BucksColor.surfaceContainer))
                            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(BucksColor.outlineVariant, lineWidth: 1))
                        }
                    }
                }
                .padding(16)
            }
            .navigationTitle("Available requests")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Refresh") { Task { await load() } } }
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .task(id: online) { await load() }
    }

    private func load() async {
        loading = true
        loadError = nil
        switch await session.dispatch.openJobsResult() {
        case .success(let rows): jobs = rows
        case .failure(let err): loadError = friendlyError(err)
        }
        loading = false
    }
}
