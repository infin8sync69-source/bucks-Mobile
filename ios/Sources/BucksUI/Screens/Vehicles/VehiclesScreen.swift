import SwiftUI
import BucksCore

/// Unified Vehicle Hub tab.
enum VehicleHubTab: String, CaseIterable {
    case vehicles = "Vehicles"
    case jobs = "Jobs"
    case earnings = "Earnings"
}

private func vehicleStatusPill(_ v: VehicleRow) -> Pill {
    switch v.status {
    case "ACTIVE": PillGood("Active")
    case "SUSPENDED": PillBad("Suspended")
    default: PillWarn("Documents being checked")
    }
}

private struct DriversTarget: Hashable, Identifiable { let id: String }

/// Combined Vehicle, Jobs, Earnings, and Fleet Hub (mirrors Android's VehicleHubScreen).
struct VehiclesScreen: View {
    var initialTab: VehicleHubTab = .vehicles
    @Environment(AppSession.self) private var session
    @Environment(Router.self) private var router
    @State private var store = VehicleStore()
    @State private var driversFor: DriversTarget?
    @State private var tab: VehicleHubTab = .vehicles
    @State private var deliveryTasks: [TaskGeoRow] = []
    @State private var tasksLoaded = false
    @State private var bookings: [VehicleBooking] = []
    @State private var fleetDrivers: [FleetDriver] = []
    @State private var fleetPayouts: [FleetPayout] = []
    /// A failed read keeps what was shown and says "couldn't load" with Try again, never "no jobs yet".
    @State private var jobsFailed = false
    @State private var fleetFailed = false
    @State private var started = false

    private var fleetEnabled: Bool { Features.shared.isOn(.fleet) }
    private var d: Dispatch { session.dispatch }

    var body: some View {
        ContentColumn {
            VStack(spacing: 0) {
                GlassHeader("Vehicle Hub", onBack: { router.pop() }) {
                    IconAction("arrow.clockwise", "Refresh") { Task { await reload() } }
                    IconAction("plus", "Attach vehicle") { router.push(.vehicleEdit(nil)) }
                }
                if store.loading && !store.loaded { ProgressView().progressViewStyle(.linear).tint(BucksColor.primary) }
                ScrollView {
                    LazyVStack(spacing: 12) {
                        dutyControlCard
                        kpiStrip
                        tabBar
                        switch tab {
                        case .vehicles: vehiclesTab
                        case .jobs: jobsTab
                        case .earnings: earningsTab
                        }
                        Spacer().frame(height: 24)
                    }.padding(Gutter)
                }
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .bucksBackground().bucksHideNavigationBar()
        .task {
            if !started { started = true; tab = initialTab }
            await reload()
        }
        .navigationDestination(item: $driversFor) { VehicleDriversScreen(vehicleId: $0.id) }
    }

    private func reload() async {
        await store.refresh()
        await store.refreshStats()
        if let me = session.me?.id {
            var jobs = false, fleet = false
            do { deliveryTasks = try await Backend.shared.myDeliveryTasks(me: me, limit: 40) } catch is CancellationError { return } catch { jobs = true }
            if fleetEnabled {
                do { bookings = try await Backend.shared.vehicleBookings() } catch is CancellationError { return } catch { jobs = true }
                do { fleetDrivers = try await Backend.shared.fleetDrivers() } catch is CancellationError { return } catch { fleet = true }
                do { fleetPayouts = try await Backend.shared.fleetPayouts() } catch is CancellationError { return } catch { fleet = true }
            }
            jobsFailed = jobs; fleetFailed = fleet
        }
        tasksLoaded = true
    }

    private var dutyControlCard: some View {
        let dr = d.driverRide
        let activeVehicle = d.vehicle ?? store.vehicles.first { $0.status == "ACTIVE" }
        let lead = activeVehicle ?? store.vehicles.first
        return BucksCard(tint: d.online || dr != nil) {
            if let dr {
                HStack(spacing: 12) {
                    Avatar(systemImage: "bicycle", size: 44)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Live delivery in progress").bucks(.titleSmall).foregroundStyle(BucksColor.onSurface)
                        Muted("\(dr.dropAt.isEmpty ? dr.pickupAt : dr.dropAt) · ₹\(dr.fare)")
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    SmallButton("Resume") { router.select(.home) }
                }
            } else {
                HStack(spacing: 12) {
                    Image(systemName: lead.map { vehicleSymbol($0.kind) } ?? "bicycle")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(d.online ? BucksColor.good : BucksColor.onSurfaceVariant)
                        .frame(width: 44, height: 44)
                        .background(Circle().fill(d.online ? BucksColor.goodTint : BucksColor.surfaceContainerHigh))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(lead.map { "\($0.model.isEmpty ? vehicleKindLabel($0.kind) : $0.model) · \($0.plate)" } ?? "Attach vehicle")
                            .bucks(.titleSmall).foregroundStyle(BucksColor.onSurface).lineLimit(1)
                        Muted(d.online ? "Online · Ready for deliveries & rides"
                              : activeVehicle != nil ? "Offline · Go online to get alerts"
                              : lead != nil ? "Documents being checked"
                              : "Attach a vehicle to start earning")
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    if let activeVehicle {
                        if d.online {
                            SmallButton("Go offline", tonal: true) { Task { _ = await session.setOnline(false, plate: nil) } }
                        } else {
                            SmallButton("Go online") { Task { _ = await session.setOnline(true, plate: activeVehicle.plate) } }
                        }
                    } else if lead == nil {
                        SmallButton("Attach") { router.push(.vehicleEdit(nil)) }
                    } else {
                        PillWarn("Pending")
                    }
                }
            }
        }
    }

    private var kpiStrip: some View {
        let earned = store.stats.reduce(0) { $0 + $1.earnings }
        let trips = store.stats.reduce(0) { $0 + $1.completed }
        let km = store.stats.reduce(0.0) { $0 + $1.km }
        let accepted = store.stats.reduce(0) { $0 + $1.accepted }
        let rejected = store.stats.reduce(0) { $0 + $1.rejected }
        return BucksCard {
            HStack {
                statCell("₹\(earned)", "30d earned")
                statCell("\(trips)", "Trips")
                statCell(String(format: "%.1f km", km), "Distance")
            }
            if accepted + rejected > 0 {
                BucksDivider().padding(.vertical, 8)
                Muted("\(accepted) accepted · \(rejected) missed")
            }
        }
    }

    private func statCell(_ value: String, _ label: String) -> some View {
        VStack(spacing: 2) {
            Text(value).bucks(.titleLarge).fontWeight(.semibold).foregroundStyle(BucksColor.onSurface)
            Muted(label, align: .center)
        }.frame(maxWidth: .infinity)
    }

    private var tabBar: some View {
        let liveJobCount = (d.driverRide != nil ? 1 : 0) + deliveryTasks.count + bookings.count
        return HStack(spacing: 8) {
            ForEach(VehicleHubTab.allCases, id: \.self) { t in
                let count = t == .vehicles ? store.vehicles.count : (t == .jobs ? liveJobCount : 0)
                BucksChip(count > 0 ? "\(t.rawValue) (\(count))" : t.rawValue, selected: tab == t) { tab = t }
            }
            Spacer(minLength: 0)
        }
    }

    @ViewBuilder private var vehiclesTab: some View {
        if let err = store.error, !store.loaded, store.vehicles.isEmpty {
            LoadError(err) { Task { await reload() } }
        } else if store.vehicles.isEmpty && store.loaded {
            BucksCard {
                Text("No vehicles yet").bucks(.titleMedium).foregroundStyle(BucksColor.onSurface)
                Muted("Attach your bike, auto or cab with its RC, insurance and driving licence photos. Once verified, go online for local deliveries and rides.").padding(.top, 4)
                PrimaryButton("Attach vehicle") { router.push(.vehicleEdit(nil)) }.padding(.top, 12)
            }
        } else {
            ForEach(store.vehicles) { v in vehicleCard(v) }
            GhostButton("Attach another vehicle") { router.push(.vehicleEdit(nil)) }
        }
    }

    private func vehicleCard(_ v: VehicleRow) -> some View {
        let owner = v.ownerId == session.me?.id
        let docs = store.docs[v.id] ?? []
        let st = store.stats.first { $0.vehicleId == v.id }
        return BucksCard {
            HStack(alignment: .top, spacing: 14) {
                VehicleArtwork(kind: v.kind, size: CGSize(width: 64, height: 46))
                VStack(alignment: .leading, spacing: 2) {
                    Text(v.model.isEmpty ? vehicleKindLabel(v.kind) : v.model).bucks(.titleMedium).foregroundStyle(BucksColor.onSurface).lineLimit(1)
                    Muted("\(vehicleKindLabel(v.kind)) · \(v.plate)")
                    HStack(spacing: 6) {
                        vehicleStatusPill(v)
                        if !owner { PillGrey("Driver") }
                    }.padding(.top, 4)
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack(spacing: 6) {
                if v.basePrice != nil || v.perKmPrice != nil {
                    PillGrey("₹\(v.basePrice ?? 20) + ₹\(v.perKmPrice ?? 8)/km")
                }
                PillGrey("\(docs.count) docs")
                if let st, st.completed > 0 { PillGood("\(st.completed) trips · ₹\(st.earnings)") }
            }.padding(.top, 8)
            HStack(spacing: 8) {
                if owner { SmallButton("Edit", tonal: true) { router.push(.vehicleEdit(v.id)) } }
                SmallButton("Drivers", tonal: true) { driversFor = DriversTarget(id: v.id) }
                if owner && fleetEnabled { SmallButton("Offers", tonal: true) { router.push(.vehicleRates(v.id)) } }
            }.padding(.top, 10)
        }
    }

    @ViewBuilder private var jobsTab: some View {
        if jobsFailed { LoadFailedBar(kept: !deliveryTasks.isEmpty || !bookings.isEmpty) { Task { await reload() } } }
        if let dr = d.driverRide {
            SectionTitle("Active & incoming")
            BucksCard(tint: true, onTap: { router.select(.home) }) {
                HStack(spacing: 12) {
                    Avatar(systemImage: "bicycle", size: 42)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(dr.dropAt.isEmpty ? "Delivery" : dr.dropAt).bucks(.titleSmall).foregroundStyle(BucksColor.onSurface).lineLimit(1)
                        Muted("Live · ₹\(dr.fare)")
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    SmallButton("Resume") { router.select(.home) }
                }
            }
        }
        if !bookings.isEmpty {
            SectionTitle("Vehicle bookings")
            ForEach(bookings) { b in
                BucksCard(onTap: { router.push(.vehicleJobs) }) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(b.plate.isEmpty ? "Booking" : b.plate) · \(b.status.capitalized)").bucks(.titleSmall).foregroundStyle(BucksColor.onSurface)
                            Muted("\(b.pickupLabel) → \(b.dropLabel)", maxLines: 1)
                        }.frame(maxWidth: .infinity, alignment: .leading)
                        if let amt = b.finalPrice ?? b.price { Text("₹\(Int(amt))").bucks(.titleSmall).foregroundStyle(BucksColor.onSurface) }
                    }
                }
            }
        }
        if !tasksLoaded {
            ProgressView().frame(maxWidth: .infinity).padding(.vertical, 24)
        } else if !jobsFailed && deliveryTasks.isEmpty && d.driverRide == nil && bookings.isEmpty {
            BucksCard {
                Text("No delivery trips yet").bucks(.titleMedium).foregroundStyle(BucksColor.onSurface)
                Muted("Go online once a vehicle is active to start receiving local delivery and ride alerts.").padding(.top, 4)
            }
        } else if !deliveryTasks.isEmpty {
            SectionTitle("Recent trips")
            ForEach(deliveryTasks) { t in
                BucksCard {
                    HStack {
                        Pill(t.type == "DELIVERY" ? "Delivery" : "Ride", bg: BucksColor.primaryContainer, fg: BucksColor.onPrimaryContainer)
                        Muted("\(String(format: "%.1f", t.km)) km").frame(maxWidth: .infinity, alignment: .leading)
                        Text("₹\(t.fare)").bucks(.titleMedium).fontWeight(.semibold).foregroundStyle(BucksColor.onSurface)
                    }
                    RoutePoints(pickup: t.pickupLabel.isEmpty ? "Pickup" : t.pickupLabel, drop: t.dropLabel.isEmpty ? "Drop" : t.dropLabel)
                        .padding(.top, 8)
                    HStack {
                        if t.status == "COMPLETED" || t.status == "PAID" { PillGood(t.status.capitalized) }
                        else if t.status == "CANCELLED" || t.status == "NO_DRIVER" { PillBad(t.status.capitalized) }
                        else { PillWarn(t.status.capitalized) }
                        Spacer()
                    }.padding(.top, 6)
                }
            }
        }
    }

    @ViewBuilder private var earningsTab: some View {
        if fleetFailed { LoadFailedBar(kept: !fleetDrivers.isEmpty || !fleetPayouts.isEmpty) { Task { await reload() } } }
        let rows = store.stats
        BucksCard(tint: true) {
            Muted("Last 30 days, all vehicles")
            Text("₹\(rows.reduce(0) { $0 + $1.earnings })").bucks(.displaySmall).foregroundStyle(BucksColor.onSurface)
            Muted("\(rows.reduce(0) { $0 + $1.completed }) trips completed · \(String(format: "%.1f", rows.reduce(0) { $0 + $1.km })) km · 0% commission")
        }
        if !rows.isEmpty {
            SectionTitle("By vehicle")
            ForEach(rows) { s in
                BucksCard {
                    HStack(spacing: 12) {
                        VehicleArtwork(kind: s.kind, size: CGSize(width: 52, height: 38))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(s.model.isEmpty ? vehicleKindLabel(s.kind) : s.model).bucks(.titleSmall).foregroundStyle(BucksColor.onSurface)
                            Muted("\(s.plate) · \(s.completed) trips · \(String(format: "%.1f", s.km)) km")
                        }.frame(maxWidth: .infinity, alignment: .leading)
                        Text("₹\(s.earnings)").bucks(.titleMedium).fontWeight(.semibold).foregroundStyle(BucksColor.onSurface)
                    }
                }
            }
        }
        if !store.vehicles.isEmpty {
            SectionTitle("Vehicle documents")
            ForEach(store.vehicles) { v in
                BucksCard(onTap: { router.push(.vehicleEdit(v.id)) }) {
                    HStack {
                        Image(systemName: "checkmark.shield").foregroundStyle(BucksColor.primary)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(v.model.isEmpty ? vehicleKindLabel(v.kind) : v.model) · \(v.plate)").bucks(.titleSmall).foregroundStyle(BucksColor.onSurface)
                            Muted("\((store.docs[v.id] ?? []).count) documents uploaded")
                        }.frame(maxWidth: .infinity, alignment: .leading)
                        vehicleStatusPill(v)
                    }
                }
            }
        }
        if fleetEnabled && !fleetDrivers.isEmpty {
            SectionTitle("Drivers on your vehicles")
            ForEach(Array(fleetDrivers.enumerated()), id: \.offset) { _, drv in
                BucksCard {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(drv.name).bucks(.titleSmall).foregroundStyle(BucksColor.onSurface)
                            Muted("\(drv.plate) · \(drv.role.lowercased())" + (drv.online ? " · online" : ""))
                        }.frame(maxWidth: .infinity, alignment: .leading)
                        Text("\(drv.jobs30d) trips").bucks(.labelLarge).foregroundStyle(BucksColor.onSurface)
                    }
                }
            }
        }
        if fleetEnabled && !fleetPayouts.isEmpty {
            SectionTitle("Collected this month")
            Muted("What each vehicle and driver collected directly from customers. Bucks holds no money.")
            ForEach(Array(fleetPayouts.enumerated()), id: \.offset) { _, p in
                BucksCard {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(p.driverName.isEmpty ? p.plate : p.driverName).bucks(.titleSmall).foregroundStyle(BucksColor.onSurface)
                            Muted("\(p.plate) · \(p.jobs) jobs")
                        }.frame(maxWidth: .infinity, alignment: .leading)
                        Text("\(p.currency) \(String(format: "%.0f", p.gross))").bucks(.titleMedium).foregroundStyle(BucksColor.onSurface)
                    }
                }
            }
        }
    }
}

/// Opens the unified Vehicle Hub directly on the Earnings tab.
struct VehicleStatsScreen: View {
    var body: some View { VehiclesScreen(initialTab: .earnings) }
}
