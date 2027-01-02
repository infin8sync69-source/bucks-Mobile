import SwiftUI
import BucksCore

// Phase 2 (docs/backend/PHASE_2.md): bookings with owners' offers, behind the `bookings` switch (off by default). Today's instant
// rides and deliveries are unchanged. No escrow and no Bucks Protect: the customer pays the owner directly; nothing here says Bucks
// holds the money (spec v1.2).

/// A place picked for a booking: from my location or a place search.
struct BookingPlace: Hashable { var label: String; var at: LatLng }

/// Board "Send, any size" (and hire by offer): what to move or hire, from where to where, when, then See offers.
struct BookingFormScreen: View {
    @Environment(AppSession.self) private var session
    @Environment(Router.self) private var router
    @State private var use: BookingUse
    @State private var kinds: Set<String> = []
    @State private var pickup: BookingPlace?
    @State private var drop: BookingPlace?
    @State private var picking: Bool? // true = pickup, false = drop
    @State private var size = "M"
    @State private var weight = ""
    @State private var what = ""
    @State private var passengers = 1
    @State private var hours = "4"
    @State private var later = false
    @State private var when = Date().addingTimeInterval(3600)
    @State private var loadingHelp = false
    @State private var notes = ""
    @State private var busy = false

    init(use: String) { _use = State(initialValue: BookingUse(rawValue: use) ?? .goods) }

    private var needsDrop: Bool { use == .people || use == .goods }
    private var km: Double {
        guard let p = pickup, let d = drop else { return 0 }
        // Road distance is longer than the straight line; the server accepts 1× to 4× the straight line.
        return max(1, (Geo.distanceKm(p.at, d.at) * 1.3 * 10).rounded() / 10)
    }
    private var ready: Bool { pickup != nil && (!needsDrop || drop != nil) && (use != .goods || !what.trimmingCharacters(in: .whitespaces).isEmpty) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: BucksSpace.m) {
                SegmentedControl(BookingUse.allCases.map { (value: $0, label: $0.label) }, selection: $use)
                GlassSectionLabel("Vehicle")
                FilterChips(FleetKind.forUse(use).map(FleetKind.label), selected: Set(kinds.map(FleetKind.label))) { label in
                    guard let k = FleetKind.all.first(where: { $0.label == label })?.key else { return }
                    if kinds.contains(k) { kinds.remove(k) } else { kinds.insert(k) }
                }
                Muted(kinds.isEmpty ? "Any vehicle that fits. Pick some to narrow the offers." : "Only these vehicle types make offers.")
                GlassSectionLabel(needsDrop ? "Route" : "Where")
                placeRow(needsDrop ? "Pick-up" : "Where it's needed", pickup?.label ?? "Choose", icon: "circle.fill") { picking = true }
                if needsDrop { placeRow("Drop", drop?.label ?? "Choose", icon: "square.fill") { picking = false } }
                if km > 0 { Muted("About \(String(format: "%.1f", km)) km by road") }
                switch use {
                case .goods:
                    GlassSectionLabel("What you're sending")
                    SegmentedControl([(value: "S", label: "Small"), (value: "M", label: "Medium"), (value: "L", label: "Large"), (value: "XL", label: "Very large")], selection: $size)
                    BucksField($what, label: "What is it?", placeholder: "Item details")
                    BucksField($weight, label: "About how heavy (kg)", placeholder: "180", keyboard: .number)
                    SettingsToggleRow("Help with loading", on: $loadingHelp)
                case .people:
                    GlassSectionLabel("People")
                    Stepper("\(passengers) \(passengers == 1 ? "person" : "people")", value: $passengers, in: 1...100).font(.bucks(.bodyLarge))
                case .rent, .equipment:
                    GlassSectionLabel("How long")
                    BucksField($hours, label: "Hours", placeholder: "4", keyboard: .number)
                }
                GlassSectionLabel("When")
                Toggle(isOn: $later) { Text("Later").bucks(.bodyLarge) }.tint(BucksColor.onSurface)
                if later {
                    DatePicker("Date and time", selection: $when, in: Date()...Date().addingTimeInterval(30 * 86400)).font(.bucks(.bodyLarge))
                }
                BucksField($notes, label: "Notes for the owner (optional)", placeholder: "Notes", singleLine: false, minLines: 2)
                Muted("Each owner sets their own price. You pay the owner directly; Bucks doesn't hold the money.")
            }
            .padding(.horizontal, Gutter).padding(.bottom, 120)
        }
        .safeAreaInset(edge: .top, spacing: 0) { GlassHeader(title, onBack: { router.pop() }).background(BucksColor.background.opacity(0.92).ignoresSafeArea(edges: .top)) }
        .pinnedActionBar { PrimaryButton(busy ? "Finding offers…" : "See offers", enabled: ready && !busy) { submit() } }
        .bucksBackground().bucksHideNavigationBar()
        .sheet(isPresented: Binding(get: { picking != nil }, set: { if !$0 { picking = nil } })) {
            PlacePickerSheet { p in if picking == true { pickup = p } else { drop = p }; picking = nil }.bucksSheet(.large)
        }
        .onAppear { if pickup == nil && session.locationGranted { pickup = BookingPlace(label: "My location", at: session.here) } }
    }

    private var title: String { switch use { case .goods: "Send"; case .people: "Book a vehicle"; case .rent: "Rent a vehicle"; case .equipment: "Hire equipment" } }

    private func placeRow(_ label: String, _ value: String, icon: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon).font(.system(size: 10)).foregroundStyle(BucksColor.onSurface).frame(width: 16).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 0) {
                    Text(label).font(.bucks(.labelMedium)).foregroundStyle(BucksColor.onSurfaceVariant)
                    Text(value).glass(.body).foregroundStyle(BucksColor.onSurface).lineLimit(2)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(BucksColor.onSurfaceVariant).accessibilityHidden(true)
            }
            .padding(.horizontal, 14).frame(minHeight: 56)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(BucksColor.surface))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityLabel("\(label): \(value)")
    }

    private func submit() {
        guard let p = pickup else { return }
        var b: [String: Any] = [
            "use": use.rawValue, "km": km, "notes": notes.trimmingCharacters(in: .whitespacesAndNewlines),
            "pickup": ["lat": p.at.lat, "lng": p.at.lng, "label": p.label, "country": "IN"],
        ]
        if !kinds.isEmpty { b["kinds"] = Array(kinds) }
        if let d = drop, needsDrop { b["drop"] = ["lat": d.at.lat, "lng": d.at.lng, "label": d.label, "country": "IN"] }
        if later { b["scheduled_at"] = ISO8601DateFormatter().string(from: when) }
        switch use {
        case .goods:
            var g: [String: Any] = ["size": size, "description": what.trimmingCharacters(in: .whitespacesAndNewlines)]
            if let w = Int(weight), w > 0 { g["weight_kg"] = w }
            b["goods"] = g; b["loading_help"] = loadingHelp
        case .people: b["passengers"] = passengers
        case .rent, .equipment: b["hours"] = Double(hours) ?? 1
        }
        busy = true
        Task {
            defer { busy = false }
            do { let booking = try await Backend.shared.createBooking(b); router.push(.bookingOffers(booking.id)) }
            catch { session.toast(friendlyError(error)) }
        }
    }
}

/// Picks a place: my location, or a search of the map's places.
struct PlacePickerSheet: View {
    var onPick: (BookingPlace) -> Void
    @Environment(AppSession.self) private var session
    @State private var q = ""
    @State private var hits: [MapServices.PlaceHit] = []
    var body: some View {
        VStack(alignment: .leading, spacing: BucksSpace.m) {
            BucksField($q, label: "Search a place", placeholder: "Street, area or landmark")
            if session.locationGranted {
                ListRow("My location", onTap: { onPick(BookingPlace(label: "My location", at: session.here)) }, leading: { RowIcon("location") })
            }
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(hits, id: \.self) { h in
                        ListRow(h.name, subtitle: h.detail, onTap: { onPick(BookingPlace(label: h.name, at: h.at)) }, leading: { RowIcon("mappin.and.ellipse") })
                    }
                }
            }
        }
        .padding(Gutter)
        .task(id: q) {
            let t = q.trimmingCharacters(in: .whitespaces)
            guard t.count >= 3 else { hits = []; return }
            try? await Task.sleep(nanoseconds: 400_000_000); if Task.isCancelled { return }
            hits = await MapServices.search(t, near: session.here)
        }
    }
}

/// Board "Offers from owners": each owner's own price for this job, sortable; book one or the best match.
struct BookingOffersScreen: View {
    let id: String
    @Environment(AppSession.self) private var session
    @Environment(Router.self) private var router
    @State private var offers: [BookingOffer]?
    @State private var failed = false
    @State private var sort = "BEST"
    @State private var picked: String?
    @State private var busy = false

    private var shown: [BookingOffer] {
        let o = offers ?? []
        switch sort {
        case "CHEAPEST": return o.sorted { $0.price < $1.price }
        case "RECOMMENDED": return o.sorted { pct($0) > pct($1) }
        default: return o // the server's best-match order
        }
    }
    private func pct(_ o: BookingOffer) -> Int { let v = o.ownerTrustUp + o.ownerTrustDown; return v == 0 ? -1 : o.ownerTrustUp * 100 / v }
    private var chosen: BookingOffer? { offers?.first { $0.vehicleId == picked } ?? offers?.first { $0.best } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                SegmentedControl([(value: "BEST", label: "Best"), (value: "CHEAPEST", label: "Cheapest"), (value: "RECOMMENDED", label: "Recommended")], selection: $sort)
                Muted("Each owner sets their own price. You pay the owner directly.")
                if let offers {
                    if offers.isEmpty {
                        StateView(icon: "truck.box", title: "No offers yet", message: "No owner nearby covers this job right now. Try other vehicle types, or a later time.",
                                  primary: (title: "Change the request", action: { router.pop() }))
                    }
                    ForEach(shown) { o in offerCard(o) }
                } else if failed {
                    LoadError("Check your connection and try again.", title: "Couldn't load offers") { Task { await load() } }
                } else {
                    ForEach(0..<3, id: \.self) { _ in SkeletonBox(radius: 22).frame(height: 110) }
                }
            }
            .padding(.horizontal, Gutter).padding(.bottom, 120)
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            GlassHeader(offers.map { "\($0.count) offer\($0.count == 1 ? "" : "s")" } ?? "Offers", onBack: { router.pop() })
                .background(BucksColor.background.opacity(0.92).ignoresSafeArea(edges: .top))
        }
        .pinnedActionBar {
            PrimaryButton(chosen.map { "Book \($0.ownerName.split(separator: " ").first.map(String.init) ?? "") · \(Money.format($0.price, currency: $0.currency))" } ?? "Book",
                          enabled: chosen != nil && !busy) { book() }
        }
        .bucksBackground().bucksHideNavigationBar()
        .task(id: id) { await load() }
    }

    private func offerCard(_ o: BookingOffer) -> some View {
        let on = o.vehicleId == (picked ?? offers?.first { $0.best }?.vehicleId)
        let p = pct(o)
        return Button { picked = o.vehicleId } label: {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 12) {
                    VehicleArtwork(kind: o.kind, size: CGSize(width: 56, height: 40))
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(o.ownerName).glass(.body).fontWeight(.heavy).foregroundStyle(BucksColor.onSurface).lineLimit(1)
                            if o.best { Text("Best match").font(.bucks(.labelSmall)).fontWeight(.heavy).foregroundStyle(BucksColor.onSurface)
                                .padding(.horizontal, 8).padding(.vertical, 2).background(Capsule().fill(BucksColor.surfaceVariant)) }
                        }
                        Text([p >= 0 ? "\(p)% recommend" : "New owner", FleetKind.label(o.kind) + (o.model.isEmpty ? "" : " · \(o.model)"), o.areaLabel.isEmpty ? nil : o.areaLabel]
                                .compactMap { $0 }.joined(separator: " · "))
                            .font(.bucks(.labelMedium)).foregroundStyle(BucksColor.onSurfaceVariant).lineLimit(2)
                    }
                    Spacer(minLength: 0)
                    Text(Money.format(o.price, currency: o.currency)).glass(.bodyStrong).foregroundStyle(BucksColor.onSurface)
                }
                if let line = partsLine(o) { Text(line).font(.bucks(.labelMedium)).foregroundStyle(BucksColor.onSurfaceVariant) }
            }
            .padding(14)
            .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(BucksColor.surface))
            .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(on ? BucksColor.onSurface : BucksColor.outlineVariant, lineWidth: on ? 2 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
    }

    /// The pieces of the price the server sends (base, distance, night, minimum fare, tolls).
    private func partsLine(_ o: BookingOffer) -> String? {
        guard case let .object(p) = o.parts else { return nil }
        func num(_ k: String) -> Double? { if case let .number(n)? = p[k] { return n }; if case let .string(s)? = p[k] { return Double(s) }; return nil }
        var out: [String] = []
        if let b = num("base"), b > 0 { out.append("Base \(Money.format(b, currency: o.currency))") }
        if let d = num("distance"), d > 0 { out.append("Distance \(Money.format(d, currency: o.currency))") }
        if let n = num("night"), n > 0 { out.append("Night \(Money.format(n, currency: o.currency))") }
        if case .bool(true)? = p["min_fare_applied"] { out.append("Minimum fare") }
        if case .string("CUSTOMER")? = p["tolls"] { out.append("Tolls extra") } else if case .string("INCLUDED")? = p["tolls"] { out.append("Tolls included") }
        return out.isEmpty ? nil : out.joined(separator: " · ")
    }

    private func load() async {
        do { offers = try await Backend.shared.bookingOffers(id); failed = false } catch { if offers == nil { failed = true } }
    }

    private func book() {
        busy = true
        Task {
            defer { busy = false }
            do { _ = try await Backend.shared.chooseOffer(id, vehicle: picked); router.push(.booking(id)) }
            catch { session.toast(friendlyError(error)) }
        }
    }
}

/// One booking as the customer sees it: where it stands, the price, the owner's number once booked, cancel, and ↑/↓ when done.
struct BookingScreen: View {
    let id: String
    @Environment(AppSession.self) private var session
    @Environment(Router.self) private var router
    @State private var booking: Booking?
    /// A failed read keeps the booking on screen and says so with Try again, never an endless skeleton.
    @State private var failed = false
    @State private var phone: String?
    @State private var rated = false
    @State private var confirmCancel = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: BucksSpace.m) {
                if failed { LoadFailedBar(kept: booking != nil) { Task { await load() } } }
                if let b = booking {
                    Text(b.statusLabel).glass(.section).foregroundStyle(BucksColor.onSurface).accessibilityAddTraits(.isHeader)
                    Muted([BookingUse(rawValue: b.use)?.label, b.pickupLabel.isEmpty ? nil : b.pickupLabel, b.dropLabel.isEmpty ? nil : "→ \(b.dropLabel)"].compactMap { $0 }.joined(separator: " · "))
                    if let price = b.finalPrice ?? b.price {
                        Text(Money.format(price, currency: b.currency)).glass(.title).foregroundStyle(BucksColor.onSurface)
                        Muted(b.finalPrice != nil ? "Final price, with waiting and tolls. Pay the owner directly." : "The owner's price. Pay the owner directly.")
                    }
                    if b.status == "OFFERED" { Notice("The owner has 15 minutes to accept. If they don't, the job opens to the other offers.") }
                    if let phone, ["BOOKED", "IN_PROGRESS"].contains(b.status) {
                        Link(destination: URL(string: "tel:\(phone)") ?? URL(string: "tel:")!) {
                            Label("Call the owner", systemImage: "phone").font(.bucks(.labelLarge)).frame(maxWidth: .infinity, minHeight: 48)
                                .foregroundStyle(BucksColor.onSurface).background(Capsule().fill(BucksColor.surfaceVariant))
                        }
                    }
                    if b.status == "OPEN" { SmallButton("See offers") { router.push(.bookingOffers(id)) }.fixedSize() }
                    if b.status == "COMPLETED" && !rated {
                        GlassSectionLabel("How was it?")
                        HStack(spacing: 8) {
                            RateButton(up: true, mine: false) { rate(1) }
                            RateButton(up: false, mine: false) { rate(-1) }
                        }
                    }
                    if ["OPEN", "OFFERED", "BOOKED"].contains(b.status) {
                        Button("Cancel this booking", role: .destructive) { confirmCancel = true }.buttonStyle(.plain)
                            .font(.bucks(.labelLarge)).foregroundStyle(BucksColor.bad).frame(minHeight: 44)
                    }
                } else if !failed {
                    ForEach(0..<2, id: \.self) { _ in SkeletonBox(radius: 20).frame(height: 80) }
                }
            }
            .padding(Gutter)
        }
        .safeAreaInset(edge: .top, spacing: 0) { GlassHeader("Booking", onBack: { router.pop() }).background(BucksColor.background.opacity(0.92).ignoresSafeArea(edges: .top)) }
        .bucksBackground().bucksHideNavigationBar()
        .task(id: id) { await load() }
        .refreshable { await load() }
        .bucksConfirm(isPresented: $confirmCancel, title: "Cancel this booking?", confirmTitle: "Cancel booking", destructive: true) {
            Task { do { booking = try await Backend.shared.cancelBooking(id) } catch { session.toast(friendlyError(error)) } }
        }
    }

    private func load() async {
        do { booking = try await Backend.shared.myBookings().first { $0.id == id } ?? booking; failed = false }
        catch is CancellationError { return } catch { failed = true }
        if let b = booking, ["BOOKED", "IN_PROGRESS"].contains(b.status) { phone = (try? await Backend.shared.contactForBooking(id)) ?? nil }
    }

    /// ↓ needs a reason on the server; one-tap ↓ sends OTHER.
    private func rate(_ v: Int) {
        Task {
            do { try await Backend.shared.rateBooking(id, vote: v, comment: "", reason: v < 0 ? "OTHER" : nil); rated = true; session.toast("Thanks.") }
            catch { session.toast(friendlyError(error)) }
        }
    }
}

/// My bookings, newest first.
struct MyBookingsScreen: View {
    @Environment(Router.self) private var router
    @State private var rows: [Booking]?
    @State private var failed = false
    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                if failed { LoadFailedBar(kept: false) { Task { await load() } } }
                if let rows {
                    if rows.isEmpty { StateView(icon: "shippingbox", title: "No bookings yet", message: "Send something or hire a vehicle from Services.") }
                    ForEach(rows) { b in
                        ListRow([BookingUse(rawValue: b.use)?.label ?? b.use, b.dropLabel.isEmpty ? b.pickupLabel : "→ \(b.dropLabel)"].joined(separator: " "),
                                subtitle: [b.statusLabel, (b.finalPrice ?? b.price).map { Money.format($0, currency: b.currency) }].compactMap { $0 }.joined(separator: " · "),
                                onTap: { router.push(.booking(b.id)) }, leading: { RowIcon(b.use == "PEOPLE" ? "car" : "shippingbox") })
                    }
                } else if !failed { BucksLoader().frame(maxWidth: .infinity).padding(.top, 40) }
            }
            .padding(.horizontal, Gutter)
        }
        .safeAreaInset(edge: .top, spacing: 0) { GlassHeader("My bookings", onBack: { router.pop() }).background(BucksColor.background.opacity(0.92).ignoresSafeArea(edges: .top)) }
        .bucksBackground().bucksHideNavigationBar()
        .task { await load() }
    }

    /// A failed read is "couldn't load" with Try again, never "no bookings yet".
    private func load() async {
        do { rows = try await Backend.shared.myBookings(); failed = false }
        catch is CancellationError {} catch { failed = true }
    }
}
