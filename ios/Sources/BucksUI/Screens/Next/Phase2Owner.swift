import SwiftUI
import BucksCore

// Phase 2, the owner's and driver's side (docs/backend/PHASE_2.md), behind the `fleet` switch (jobs also with `bookings`).
// Vehicle checks are today's: only an ACTIVE vehicle gets offers; only adults drive or accept jobs (the server enforces both).

/// Bookings for my vehicles: answer within 15 minutes (accept as the driver, or decline), then start and complete.
struct VehicleJobsScreen: View {
    @Environment(AppSession.self) private var session
    @Environment(Router.self) private var router
    @State private var rows: [VehicleBooking]?
    /// A failed refresh keeps the jobs on screen, with Try again above them; never "no jobs yet".
    @State private var failed = false
    @State private var completing: VehicleBooking?
    @State private var waitMin = ""
    @State private var tolls = ""
    @State private var drivers: [String: String] = [:]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                if failed { LoadFailedBar(kept: !(rows ?? []).isEmpty) { Task { await load() } } }
                if let rows {
                    if rows.isEmpty && !failed { StateView(icon: "tray", title: "No jobs yet", message: "When a customer picks one of your vehicles, the job shows here for you to accept.") }
                    ForEach(rows) { j in card(j) }
                } else if !failed { BucksLoader().frame(maxWidth: .infinity).padding(.top, 40) }
            }
            .padding(.horizontal, Gutter).padding(.bottom, 24)
        }
        .safeAreaInset(edge: .top, spacing: 0) { GlassHeader("Vehicle jobs", onBack: { router.pop() }).background(BucksColor.background.opacity(0.92).ignoresSafeArea(edges: .top)) }
        .bucksBackground().bucksHideNavigationBar()
        .task {
            await load()
            if session.listings.vehicles.isEmpty { session.listings.refresh() }
            else { session.listings.loadAllVehicleMembers() }
        }
        .onChange(of: session.listings.vehicles.count) { _, n in if n > 0 { session.listings.loadAllVehicleMembers() } }
        .refreshable { await load() }
        .sheet(item: $completing) { j in
            VStack(alignment: .leading, spacing: BucksSpace.m) {
                Text("Complete the job").glass(.section).foregroundStyle(BucksColor.onSurface)
                BucksField($waitMin, label: "Minutes the customer kept you waiting", placeholder: "0", keyboard: .number)
                BucksField($tolls, label: "Tolls and permits paid (\(j.currency))", placeholder: "0", keyboard: .decimal)
                Muted("Waiting is charged at your rate card's per-minute price; tolls only when your rate says the customer pays them.")
                PrimaryButton("Complete") { act(j) { try await Backend.shared.completeBooking(j.id, waitMin: Int(waitMin) ?? 0, tolls: Double(tolls) ?? 0) }; completing = nil }
            }.padding(Gutter).bucksSheet(.medium)
        }
    }

    private func card(_ j: VehicleBooking) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("\(BookingUse(rawValue: j.use)?.label ?? j.use) · \(j.plate)").glass(.body).fontWeight(.heavy).foregroundStyle(BucksColor.onSurface)
                Spacer(minLength: 8)
                if let p = j.finalPrice ?? j.price { Text(Money.format(p, currency: j.currency)).glass(.bodyStrong).foregroundStyle(BucksColor.onSurface) }
            }
            Muted([j.customerName, j.pickupLabel, j.dropLabel.isEmpty ? nil : "→ \(j.dropLabel)", j.km > 0 ? String(format: "%.0f km", j.km) : nil].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "), maxLines: 3)
            if !j.notes.isEmpty { Text(j.notes).bucks(.bodySmall).foregroundStyle(BucksColor.onSurface) }
            let members = session.listings.vehicleMembers[j.vehicleId] ?? []
            if j.status == "OFFERED" && members.count > 1 {
                DropdownField("Driver",
                              options: members.map { m in
                                  let n = session.names[m.profileId] ?? ""
                                  return (value: m.profileId, label: n.isEmpty ? "Driver" : n)
                              },
                              selection: Binding<String?>(get: { drivers[j.id] ?? session.me?.id }, set: { if let v = $0 { drivers[j.id] = v } }))
            }
            HStack(spacing: 8) {
                switch j.status {
                case "OFFERED":
                    SmallButton("Accept") { act(j) { try await Backend.shared.respondBooking(j.id, accept: true, driver: drivers[j.id] ?? session.me?.id) } }.fixedSize()
                    SmallButton("Decline", tonal: true) { act(j) { try await Backend.shared.respondBooking(j.id, accept: false) } }.fixedSize()
                case "BOOKED":
                    if j.driverId == session.me?.id { SmallButton("Start") { act(j) { try await Backend.shared.startBooking(j.id) } }.fixedSize() }
                    else { Muted("Booked") }
                    SmallButton("Call", tonal: true) { callCustomer(j) }.fixedSize()
                case "IN_PROGRESS":
                    if j.driverId == session.me?.id { SmallButton("Complete") { waitMin = ""; tolls = ""; completing = j }.fixedSize() } else { Muted("On the way") }
                default: Muted(j.status == "COMPLETED" ? "Done" : j.status.capitalized)
                }
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(BucksColor.surface))
    }

    private func act(_ j: VehicleBooking, _ call: @escaping () async throws -> Void) {
        Task { do { try await call(); await load() } catch { session.toast(friendlyError(error)) } }
    }

    private func load() async {
        do { rows = try await Backend.shared.vehicleBookings(); failed = false }
        catch is CancellationError {} catch { failed = true }
    }

    private func callCustomer(_ j: VehicleBooking) {
        Task {
            if let phone = try? await Backend.shared.contactForBooking(j.id), !phone.trimmingCharacters(in: .whitespaces).isEmpty {
                dial(phone)
            } else {
                session.toast("No contact number available yet.")
            }
        }
    }
}

/// Board "Add a vehicle", step 2: what the vehicle is used for, where it runs, and the owner's own price per use and area.
/// "Bucks never changes it for you."
struct VehicleRatesScreen: View {
    let vehicleId: String
    @Environment(AppSession.self) private var session
    @Environment(Router.self) private var router
    @State private var uses: Set<String> = []
    @State private var areas: [VehicleArea] = []
    @State private var rates: [VehicleRate] = []
    @State private var editing: String? // use being edited
    @State private var radiusKm = "15"
    @State private var scope = "CITY"
    @State private var currency = "INR"
    /// A failed read says so with Try again, never "no price yet" for prices that may exist.
    @State private var loadFailed = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: BucksSpace.m) {
                if loadFailed { LoadFailedBar(kept: !areas.isEmpty || !rates.isEmpty) { Task { await load() } } }
                GlassSectionLabel("Used for")
                FilterChips(BookingUse.allCases.map(\.label), selected: Set(uses.compactMap { BookingUse(rawValue: $0)?.label })) { label in
                    guard let u = BookingUse.allCases.first(where: { $0.label == label }) else { return }
                    if uses.contains(u.rawValue) { uses.remove(u.rawValue) } else { uses.insert(u.rawValue) }
                    Task { do { try await Backend.shared.setVehicleProfile(vehicleId, uses: Array(uses), seats: nil, capacityKg: nil) } catch { session.toast(friendlyError(error)) } }
                }
                GlassSectionLabel("Where it runs")
                ForEach(areas) { a in
                    ListRow(a.label.isEmpty ? a.scopeLabel : a.label, subtitle: "\(a.scopeLabel) · \(a.radiusM / 1000) km around the centre", leading: { RowIcon("map") }) {
                        Button { Task { try? await Backend.shared.deleteVehicleArea(a.id); await load() } } label: {
                            Image(systemName: "trash").foregroundStyle(BucksColor.onSurfaceVariant).frame(width: 44, height: 44)
                        }.buttonStyle(.plain).accessibilityLabel("Remove \(a.label)")
                    }
                }
                SegmentedControl([(value: "CITY", label: "My city"), (value: "INTERCITY", label: "Intercity")], selection: $scope)
                HStack(spacing: 8) {
                    BucksField($radiusKm, label: "Around my location (km)", placeholder: "15", keyboard: .number)
                    SmallButton("Add area", enabled: session.locationGranted) { addArea() }.fixedSize().padding(.top, 18)
                }
                if !session.locationGranted { Muted("Turn on location to set an area around where you are.") }
                GlassSectionLabel("Your prices")
                Muted("Set one per use. Bucks never changes it for you.")
                ForEach(uses.sorted(), id: \.self) { u in
                    let r = rates.first { $0.use == u && $0.areaId == nil }
                    ListRow(BookingUse(rawValue: u)?.label ?? u, subtitle: r.map(summary) ?? "No price yet", onTap: { editing = u }, leading: { RowIcon("indianrupeesign") })
                }
            }
            .padding(.horizontal, Gutter).padding(.bottom, 24)
        }
        .safeAreaInset(edge: .top, spacing: 0) { GlassHeader("Prices and areas", onBack: { router.pop() }).background(BucksColor.background.opacity(0.92).ignoresSafeArea(edges: .top)) }
        .bucksBackground().bucksHideNavigationBar()
        .task(id: vehicleId) { await load() }
        .sheet(item: Binding(get: { editing.map(UseBox.init) }, set: { editing = $0?.use })) { box in
            RateEditor(vehicleId: vehicleId, use: box.use, currency: currency, existing: rates.first { $0.use == box.use && $0.areaId == nil }) { editing = nil; Task { await load() } }
                .bucksSheet(.large)
        }
    }

    private struct UseBox: Identifiable { let use: String; var id: String { use } }

    private func summary(_ r: VehicleRate) -> String {
        let c = r.currency
        var parts: [String] = []
        if r.base > 0 { parts.append("\(Money.format(r.base, currency: c)) base") }
        if r.perKm > 0 { parts.append("\(Money.format(r.perKm, currency: c))/km") }
        if r.perHour > 0 { parts.append("\(Money.format(r.perHour, currency: c))/hour") }
        if r.perDay > 0 { parts.append("\(Money.format(r.perDay, currency: c))/day") }
        return parts.isEmpty ? "Set" : parts.joined(separator: " + ")
    }

    private func load() async {
        var bad = false
        do { areas = try await Backend.shared.vehicleAreas(vehicleId) } catch is CancellationError { return } catch { bad = true }
        do { rates = try await Backend.shared.vehicleRates(vehicleId) } catch is CancellationError { return } catch { bad = true }
        loadFailed = bad
        if let c = (try? await Backend.shared.countriesList())?.first?.currency, !c.isEmpty { currency = c }
        if uses.isEmpty, let v = try? await Backend.shared.fleetVehicles().first(where: { $0.id == vehicleId }) { uses = Set(v.uses) }
    }

    private func addArea() {
        let km = max(1, Int(radiusKm) ?? 15)
        Task {
            do { _ = try await Backend.shared.setVehicleArea(vehicleId, at: session.here, radiusM: km * 1000, scope: scope, label: scope == "CITY" ? "My city" : "Intercity"); await load() }
            catch { session.toast(friendlyError(error)) }
        }
    }
}

/// One use's rate card: base and per km (people and goods) or per hour and day (rent and equipment hire), then the optional charges.
private struct RateEditor: View {
    let vehicleId: String, use: String, currency: String
    let existing: VehicleRate?
    var onDone: () -> Void
    @Environment(AppSession.self) private var session
    @State private var base = ""
    @State private var perKm = ""
    @State private var perHour = ""
    @State private var perDay = ""
    @State private var minFare = ""
    @State private var waitPerMin = ""
    @State private var nightPct = ""
    @State private var emptyReturnPct = ""
    @State private var tolls = false

    private var timed: Bool { use == "RENT" || use == "EQUIPMENT" }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: BucksSpace.m) {
                Text("Your price · \(BookingUse(rawValue: use)?.label ?? use)").glass(.section).foregroundStyle(BucksColor.onSurface)
                HStack(spacing: 10) {
                    BucksField($base, label: "Base (\(activeCurrency))", placeholder: "150", keyboard: .decimal)
                    if timed { BucksField($perHour, label: "Per hour (\(activeCurrency))", placeholder: "400", keyboard: .decimal) }
                    else { BucksField($perKm, label: "Per km (\(activeCurrency))", placeholder: "18", keyboard: .decimal) }
                }
                if timed { BucksField($perDay, label: "Per day (\(activeCurrency), optional)", placeholder: "3000", keyboard: .decimal) }
                GlassSectionLabel("More charges (optional)")
                HStack(spacing: 10) {
                    BucksField($minFare, label: "Minimum fare (\(activeCurrency))", placeholder: "250", keyboard: .decimal)
                    BucksField($waitPerMin, label: "Waiting, per min (\(activeCurrency))", placeholder: "3", keyboard: .decimal)
                }
                if !timed {
                    HStack(spacing: 10) {
                        BucksField($nightPct, label: "Night extra (%)", placeholder: "15", keyboard: .number)
                        BucksField($emptyReturnPct, label: "Empty return (%)", placeholder: "30", keyboard: .number)
                    }
                    SettingsToggleRow("Tolls and permits paid by customer", on: $tolls)
                }
                if let ex = example { Muted(ex) }
                PrimaryButton("Save price") { save() }
            }.padding(Gutter)
        }
        .onAppear {
            guard let r = existing else { return }
            func s(_ v: Double) -> String { v == 0 ? "" : (v.rounded() == v ? String(Int(v)) : String(v)) }
            base = s(r.base); perKm = s(r.perKm); perHour = s(r.perHour); perDay = s(r.perDay); minFare = s(r.minFare); waitPerMin = s(r.waitPerMin)
            nightPct = s(r.nightPct); emptyReturnPct = s(r.emptyReturnPct); tolls = r.tollsToCustomer
        }
    }

    private func d(_ t: String) -> Double { Double(t.replacingOccurrences(of: ",", with: ".")) ?? 0 }

    private var activeCurrency: String { existing?.currency ?? currency }

    /// A worked example, as on the board ("10 km trip: ₹330"); the server's preview_rate prices real trips.
    private var example: String? {
        if timed { let h = d(base) + d(perHour) * 4; return h > 0 ? "4 hours: \(Money.format(max(h, d(minFare)), currency: activeCurrency))" : nil }
        let t = d(base) + d(perKm) * 10
        return t > 0 ? "10 km trip: \(Money.format(max(t, d(minFare)), currency: activeCurrency))" : nil
    }

    private func save() {
        let rate: [String: Any] = ["use": use, "currency": activeCurrency, "base": d(base), "per_km": d(perKm), "per_hour": d(perHour), "per_day": d(perDay),
                                   "min_fare": d(minFare), "wait_per_min": d(waitPerMin), "night_pct": d(nightPct), "empty_return_pct": d(emptyReturnPct),
                                   "tolls_to_customer": tolls, "active": true]
        Task {
            do { _ = try await Backend.shared.setVehicleRate(vehicleId, rate: rate); onDone() }
            catch { session.toast(friendlyError(error)) }
        }
    }
}

/// The fleet dashboard (vehicles I own): each vehicle's status, uses, areas and prices, jobs and money in the last 30 days per
/// currency, the drivers, and this month's statement. Bucks pays nothing out because it holds nothing.
struct FleetScreen: View {
    @Environment(Router.self) private var router
    @State private var vehicles: [FleetVehicle]?
    @State private var drivers: [FleetDriver] = []
    @State private var jobs: [FleetJob] = []
    @State private var payouts: [FleetPayout] = []
    @State private var tab = "vehicles"
    /// A failed read says so with Try again, never "no drivers" / "no jobs yet".
    @State private var failed = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: BucksSpace.m) {
                SegmentedControl([(value: "vehicles", label: "Vehicles"), (value: "drivers", label: "Drivers"), (value: "jobs", label: "Jobs"), (value: "money", label: "Collected")], selection: $tab)
                if failed { LoadFailedBar(kept: vehicles != nil) { Task { await load() } } }
                switch tab {
                case "drivers":
                    if drivers.isEmpty && !failed { StateView(icon: "person.2", title: "No drivers yet", message: "Invite drivers from a vehicle's page.") }
                    ForEach(drivers) { dr in
                        ListRow(dr.name.isEmpty ? "Driver" : dr.name, subtitle: "\(dr.plate) · \(dr.jobs30d) jobs · \(Money.totals(dr.earned30d))\(dr.online ? " · online" : "")", leading: { RowInitials(dr.name) })
                    }
                case "jobs":
                    if jobs.isEmpty && !failed { StateView(icon: "doc.plaintext", title: "No jobs yet", message: "Completed and active rides and bookings show here.") }
                    ForEach(jobs) { j in
                        let sub = [j.driverName, j.km.map { String(format: "%.0f km", $0) }, String(j.at.prefix(10))].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
                        ListRow("\(j.plate) · \(j.status)", subtitle: sub, leading: { RowIcon(j.source == "BOOKING" ? "calendar" : "car") }) {
                            if let a = j.amount { Text(Money.format(a, currency: j.currency)).bucks(.titleSmall).foregroundStyle(BucksColor.onSurface) }
                        }
                    }
                case "money":
                    Muted("What each vehicle and driver collected this month, per currency. Customers pay owners directly; Bucks holds nothing.")
                    if payouts.isEmpty && !failed { StateView(icon: "doc.text", title: "Nothing yet this month", message: "Completed rides, deliveries and bookings add up here.") }
                    ForEach(payouts) { p in
                        ListRow("\(p.plate) · \(p.driverName.isEmpty ? "Owner" : p.driverName)", subtitle: "\(p.jobs) jobs · \(Money.format(p.gross, currency: p.currency))", leading: { RowIcon("indianrupeesign") })
                    }
                default:
                    if let vehicles {
                        if vehicles.isEmpty && !failed { StateView(icon: "truck.box", title: "No vehicles yet", message: "Add a vehicle to get offers and jobs.", primary: (title: "Add a vehicle", action: { router.push(.vehicleEdit(nil)) })) }
                        ForEach(vehicles) { v in
                            ListRow("\(vehicleKindLabel(v.kind)) · \(v.plate)",
                                    subtitle: [v.status == "ACTIVE" ? (v.online ? "Online" : "Active") : "Waiting for checks", "\(v.areas) areas · \(v.rates) prices", "\(v.jobs30d) jobs · \(Money.totals(v.earned30d))"].joined(separator: " · "),
                                    onTap: { router.push(.vehicleRates(v.id)) }, leading: { RowIcon(vehicleSymbol(v.kind)) })
                        }
                    } else if !failed { BucksLoader().frame(maxWidth: .infinity).padding(.top, 40) }
                }
            }
            .padding(.horizontal, Gutter).padding(.bottom, 24)
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            GlassHeader("Fleet", onBack: { router.pop() }) {
                GlassIconButton("tray", label: "Vehicle jobs") { router.push(.vehicleJobs) }
            }.background(BucksColor.background.opacity(0.92).ignoresSafeArea(edges: .top))
        }
        .bucksBackground().bucksHideNavigationBar()
        .task { await load() }
    }

    private func load() async {
        var bad = false
        do { vehicles = try await Backend.shared.fleetVehicles() } catch is CancellationError { return } catch { bad = true }
        do { drivers = try await Backend.shared.fleetDrivers() } catch is CancellationError { return } catch { bad = true }
        do { jobs = try await Backend.shared.fleetJobs() } catch is CancellationError { return } catch { bad = true }
        do { payouts = try await Backend.shared.fleetPayouts() } catch is CancellationError { return } catch { bad = true }
        failed = bad
    }
}
