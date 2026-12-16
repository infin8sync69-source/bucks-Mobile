import SwiftUI
import BucksCore

/// "Skills A to Z": the first 18 of Bucks' skill list.
private let skillChips = ["Plumber", "Electrician", "Doctor", "Gym trainer", "Photographer", "Software developer", "Carpenter", "Painter", "Tutor", "Yoga instructor", "Lawyer", "Accountant",
                          "Mechanic", "AC technician", "Beautician", "Driver (hire)", "Cook", "Tailor"]

/// The six tiles of the Services tab (design board "Services"): do something now. Each opens a panel of what exists today.
enum ServiceTab: String, CaseIterable, Identifiable {
    case ride, send, shop, skills, jobs, spaces
    var id: String { rawValue }
    var label: String { switch self { case .ride: "Ride"; case .send: "Send"; case .shop: "Shop"; case .skills: "Skills"; case .jobs: "Jobs"; case .spaces: "Spaces" } }
    /// Filled icons: Services tiles are the one place filled icons are used.
    var icon: String {
        switch self {
        case .ride: "car.fill"; case .send: "shippingbox.fill"; case .shop: "bag.fill"; case .skills: "wrench.and.screwdriver.fill"
        case .jobs: "briefcase.fill"; case .spaces: "building.2.fill"
        }
    }
}

/// The Services tab: a large title, six filled tiles (Ride, Send, Shop, Skills, Jobs, Spaces) and one white panel for the chosen
/// tile with its single ink button. Every row goes to a flow that already exists; the server still decides which services are
/// open here (a locked one explains what unlocks it).
struct ServicesScreen: View {
    @Environment(AppSession.self) private var session
    @Environment(Router.self) private var router
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var sheetFor: ServiceDef?
    /// The sheet is for Send a parcel while there is no parcel request yet (QA BUG-036).
    @State private var parcelSoon = false
    @AppStorage("services.tab") private var tabRaw = ServiceTab.ride.rawValue
    @State private var shipped = false
    @State private var deal = "RENT"

    private var tab: ServiceTab { ServiceTab(rawValue: tabRaw) ?? .ride }
    private struct Spot: Hashable { var lat: Int; var lng: Int }
    /// Which services are open here is read when the screen opens and whenever I move a real distance (the counts are per place).
    private var spot: Spot? { session.hereKnown ? Spot(lat: Int(session.here.lat * 200), lng: Int(session.here.lng * 200)) : nil }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: BucksSpace.l) {
                GlassHeader(large: "Services") {
                    HStack(spacing: 8) {
                        GlassIconButton("magnifyingglass", label: "Search services") { session.discover.useService(nil); router.push(.search) }
                        GlassIconButton("tray", label: inboxCount > 0 ? "Inbox, \(inboxCount) new" : "Inbox", dot: inboxCount > 0) { router.push(.messages) }
                    }
                }
                .padding(.horizontal, -BucksSpace.edge)
                tiles
                if !session.hereKnown { Muted("Turn on location to see which services are open near you.") }
                else if session.cloud { Muted(openText) }
                panel
                // Everything the catalog offers stays one tap away, as on Android (QA BUG-050).
                SectionTitle("All services").padding(.top, BucksSpace.s)
                allServices
                if let e = session.services.error { Muted("Couldn't check which services are open here. \(e)") }
            }
            .padding(.horizontal, Gutter).padding(.bottom, BucksSpace.xl)
        }
        .bucksBackground()
        .bucksHideNavigationBar()
        .task(id: spot) { if spot != nil { session.services.refresh() } }
        .sheet(item: $sheetFor, onDismiss: { parcelSoon = false }) { def in
            ServiceLockSheet(def: def, onDismiss: { sheetFor = nil },
                             onList: { sheetFor = nil; listService(def.key) },
                             onRecommend: { sheetFor = nil; router.push(.recommendScan) },
                             soon: parcelSoon && def.key == "PARCEL")
        }
    }

    private var inboxCount: Int { session.chat.unread + session.chat.notesUnread }

    /// "8 of 13 open near you", or how many are open with nobody online right now (Android's servicesOpenText).
    private var openText: String {
        let usable = serviceCatalog.compactMap { d in session.services.state(d.key).flatMap { $0.usable ? $0 : nil } }
        let quiet = usable.filter { $0.state == "QUIET" }.count, open = usable.count - quiet
        if quiet == 0 { return "\(open) of \(serviceCatalog.count) open near you" }
        if open == 0 { return "\(quiet) available here, but nobody is online right now" }
        return "\(open) open now · \(quiet) with nobody online right now"
    }

    /// Every service in the catalog, four across; a locked one opens what unlocks it here.
    private var allServices: some View {
        let cols = Array(repeating: GridItem(.flexible(), spacing: 8), count: typeSize.isAccessibilitySize ? 3 : 4)
        return LazyVGrid(columns: cols, spacing: 10) {
            ForEach(Array(serviceCatalog.enumerated()), id: \.element.key) { i, def in
                ServiceTile(def: def, state: session.services.state(def.key), index: i) { open(def.key) }
            }
        }
    }

    // MARK: tiles

    /// Spec v1.1: two rows of three; two across at the accessibility text sizes so the labels still fit.
    private var tiles: some View {
        let cols = Array(repeating: GridItem(.flexible(), spacing: BucksSpace.m), count: typeSize.isAccessibilitySize ? 2 : 3)
        return LazyVGrid(columns: cols, spacing: BucksSpace.m) {
            ForEach(ServiceTab.allCases) { t in
                let on = t == tab
                Button { withAnimation(.snappy(duration: 0.2)) { tabRaw = t.rawValue } } label: {
                    VStack(spacing: 8) {
                        Image(systemName: t.icon).font(.system(size: 24)).accessibilityHidden(true)
                        Text(t.label).font(.bucks(.labelLarge)).fontWeight(on ? .heavy : .bold).lineLimit(2).multilineTextAlignment(.center)
                    }
                    .foregroundStyle(on ? BucksColor.onSecondary : BucksColor.onSurface)
                    .padding(.vertical, 14).padding(.horizontal, 6).frame(maxWidth: .infinity, minHeight: 88)
                    .background(RoundedRectangle(cornerRadius: BucksCorner.card, style: .continuous).fill(on ? BucksColor.secondary : BucksColor.surface)
                        .shadow(color: .black.opacity(on ? 0.22 : 0.05), radius: on ? 10 : 4, y: on ? 8 : 3))
                    .overlay(RoundedRectangle(cornerRadius: BucksCorner.card, style: .continuous).strokeBorder(on ? Color.clear : BucksColor.outlineVariant, lineWidth: 1))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(t.label).accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
            }
        }
    }

    // MARK: panel

    private var panel: some View {
        VStack(alignment: .leading, spacing: BucksSpace.l) {
            switch tab {
            case .ride: ridePanel
            case .send: sendPanel
            case .shop: shopPanel
            case .skills: skillsPanel
            case .jobs: jobsPanel
            case .spaces: spacesPanel
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: BucksRadius.sheet, style: .continuous).fill(BucksColor.surface).shadow(color: .black.opacity(0.06), radius: 16, y: 12))
        .overlay(RoundedRectangle(cornerRadius: BucksRadius.sheet, style: .continuous).strokeBorder(BucksColor.outlineVariant, lineWidth: 1))
        .animation(.snappy(duration: 0.2), value: tab)
    }

    private func panelTitle(_ t: String) -> some View {
        Text(t).glass(.section).foregroundStyle(BucksColor.onSurface).accessibilityAddTraits(.isHeader).fixedSize(horizontal: false, vertical: true)
    }

    /// Bike, auto and cab are outline icons: vehicle photos are not in the app yet, and a list uses photos only when every row has one.
    @ViewBuilder private var ridePanel: some View {
        let near = session.dispatch.drivers.filter { $0.online && $0.at != nil }.count
        HStack {
            panelTitle("Ride")
            Spacer(minLength: 8)
            HStack(spacing: 6) {
                Circle().fill(near > 0 ? BucksColor.good : BucksColor.outline).frame(width: 8, height: 8)
                Text(near == 1 ? "1 driver nearby" : "\(near) drivers nearby").bucks(.bodySmall).foregroundStyle(BucksColor.onSurfaceVariant)
            }.accessibilityElement(children: .combine)
        }
        Button { session.startRide(); router.push(.destination) } label: {
            HStack(spacing: BucksSpace.m) {
                Image(systemName: "magnifyingglass").font(.system(size: 18, weight: .semibold))
                Text("Where to?").bucks(.bodyLarge).fontWeight(.semibold)
                Spacer(minLength: 0)
            }
            .foregroundStyle(BucksColor.onSurface).padding(.horizontal, 18).frame(maxWidth: .infinity, minHeight: 52)
            .background(Capsule(style: .continuous).fill(BucksColor.surfaceVariant)).contentShape(Capsule())
        }.buttonStyle(.plain)
        VStack(spacing: 0) {
            ForEach(VehicleKind.passenger, id: \.self) { k in
                let key = k == .cab ? "TAXI" : "AUTO"
                serviceRow(key, title: k.label, subtitle: rideSubtitle(k), icon: k.systemImage)
            }
        }.padding(.horizontal, -Gutter)
        DarkButton("Choose a ride") { session.startRide(); router.push(.destination) }
        if Features.shared.isOn(.bookings) { bookingLinks([("Book a vehicle by offer", "PEOPLE"), ("Rent a vehicle", "RENT"), ("Hire equipment", "EQUIPMENT")]) }
    }

    /// Phase 2 (bookings switch): jobs priced by owners' own rate cards, with offers to compare.
    @ViewBuilder private func bookingLinks(_ items: [(String, String)]) -> some View {
        VStack(spacing: 0) {
            ForEach(items, id: \.1) { title, use in
                ListRow(title, subtitle: "Owners' own prices, compare offers", onTap: { router.push(.send(use)) }, leading: { VehicleArtwork(kind: use == "EQUIPMENT" ? "CRANE" : use == "GOODS" ? "PICKUP" : "CAB", size: CGSize(width: 56, height: 40)) })
            }
            ListRow("My bookings", onTap: { router.push(.myBookings) }, leading: { RowIcon("list.bullet.rectangle") })
        }.padding(.horizontal, -Gutter)
    }
    private func rideSubtitle(_ k: VehicleKind) -> String {
        let n = session.onlineCount(k)
        return (n == 0 ? "None online nearby" : "\(n) online nearby") + " · up to \(k.maxPassengers) people"
    }

    /// Send a parcel is a pickup → drop request, never a shop search (QA BUG-036). With bookings on (Phase 2) it opens the goods
    /// booking; until then nobody can take a parcel from one person to another, so it says so.
    private func sendParcel() {
        if Features.shared.isOn(.bookings) { router.push(.send("GOODS")) }
        else if let def = serviceDef("PARCEL") { parcelSoon = true; sheetFor = def }
    }

    /// Send any size is Phase 2 (it needs a goods booking on the server). Today Bucks sends small parcels by bike.
    @ViewBuilder private var sendPanel: some View {
        panelTitle("Send a parcel")
        Muted("A driver on a bike picks it up and drops it nearby. Pay after the trip, cash or UPI.")
        VStack(spacing: 0) { serviceRow("PARCEL", title: "Small parcel", subtitle: "By bike, nearby", icon: "shippingbox", onTap: sendParcel) }.padding(.horizontal, -Gutter)
        DarkButton("Send a parcel", action: sendParcel)
        if Features.shared.isOn(.bookings) {
            VStack(spacing: 0) { ListRow("My bookings", onTap: { router.push(.myBookings) }, leading: { RowIcon("list.bullet.rectangle") }) }.padding(.horizontal, -Gutter)
        }
    }

    /// Nearby shops deliver in minutes; some shops also ship to an address (chosen at checkout where a shop offers it).
    @ViewBuilder private var shopPanel: some View {
        panelTitle("Shop")
        SegmentedControl([(value: false, label: "Nearby · minutes"), (value: true, label: "Anywhere · shipped")], selection: $shipped)
        if shipped {
            Muted("Some shops also ship to an address in another city. Open a shop and choose Shipped at checkout where it's offered.")
            DarkButton("See all shops") { session.discover.useService(nil); session.discover.selectKind(.shops); router.push(.search) }
        } else {
            Muted("Stores around you, delivered to your door in minutes.")
            VStack(spacing: 0) {
                ForEach(["FOOD", "GROCERY", "VEGETABLES", "MEAT", "SHOPPING"], id: \.self) { key in
                    if let def = serviceDef(key) { serviceRow(key, title: def.label, subtitle: def.categories.prefix(3).joined(separator: ", "), icon: outline(def.icon)) }
                }
            }.padding(.horizontal, -Gutter)
            SectionTitle("Organizations & local services").padding(.top, 8)
            VStack(spacing: 0) {
                ForEach(["LOCAL_SERVICES", "BIZ_PRO", "COMMUNITY", "INSTITUTIONS"], id: \.self) { key in
                    if let def = serviceDef(key) { serviceRow(key, title: def.label, subtitle: def.categories.prefix(3).joined(separator: ", "), icon: outline(def.icon)) }
                }
            }.padding(.horizontal, -Gutter)
            DarkButton("See all stores") { session.discover.useService(nil); session.discover.selectKind(.shops); router.push(.search) }
        }
    }

    @ViewBuilder private var skillsPanel: some View {
        panelTitle("Hire any skill")
        Muted("From a plumber nearby to a professional who works remotely.")
        FlowChips(skillChips) { openQuery(session, router, $0.lowercased()) }
        ListRow("Offer your own skills", onTap: { router.push(.listingEdit(id: nil, kind: "SKILL", service: nil)) },
                leading: { RowIcon("plus") }, trailing: { Image(systemName: "chevron.right").foregroundStyle(BucksColor.onSurfaceVariant) })
            .padding(.horizontal, -Gutter)
        DarkButton("Find a professional") { open("GIGS") }
    }

    @ViewBuilder private var jobsPanel: some View {
        panelTitle("Jobs near you")
        Muted("Open jobs at businesses on Bucks. Apply in a tap; the business messages you.")
        VStack(spacing: 0) {
            ListRow("My applications", onTap: { router.push(.myApplications) }, leading: { RowIcon("doc.text") },
                    trailing: { Image(systemName: "chevron.right").foregroundStyle(BucksColor.onSurfaceVariant) })
            ListRow("Post a job from your business", onTap: { router.push(.myListings) }, leading: { RowIcon("plus") },
                    trailing: { Image(systemName: "chevron.right").foregroundStyle(BucksColor.onSurfaceVariant) })
        }.padding(.horizontal, -Gutter)
        DarkButton("See all jobs") { open("JOBS") }
    }

    /// Spaces are property listings (ASSET) with a deal type of Rent, Lease or Sell, listed by owners or agents.
    @ViewBuilder private var spacesPanel: some View {
        panelTitle("Rent, lease or buy a space")
        Muted("Homes, shops, offices and land to rent, lease or buy, listed by owners and agents.")
        SegmentedControl(SpaceDeal.all.map { (value: $0.key, label: $0.label) }, selection: $deal)
        FlowChips(SpaceDeal.types.map(\.label)) { label in
            router.push(.spaces(deal: deal, type: SpaceDeal.types.first { $0.label == label }?.key))
        }
        DarkButton("Browse spaces") { router.push(.spaces(deal: deal, type: nil)) }
        GhostButton("List a space") { router.push(.listingEdit(id: nil, kind: "ASSET", service: "PROPERTIES")) }
    }

    /// One service row: open services go in; locked ones explain what unlocks them here.
    private func serviceRow(_ key: String, title: String, subtitle: String, icon: String, onTap: (() -> Void)? = nil) -> some View {
        let st = session.services.state(key)
        let locked = !(st?.usable ?? false)
        return ListRow(title, subtitle: locked ? (st?.state == "SOON" ? "Coming soon" : "Not open near you yet") : subtitle,
                       onTap: { if let onTap { onTap() } else { open(key) } }, leading: { if key == "AUTO" || key == "TAXI" || key == "PARCEL" { VehicleArtwork(kind: key == "AUTO" ? "AUTO" : key == "PARCEL" ? "BIKE" : "CAB", size: CGSize(width: 56, height: 40)) } else { RowIcon(icon) } }, trailing: {
            Image(systemName: locked ? "lock" : "chevron.right").font(.system(size: 14, weight: .semibold)).foregroundStyle(BucksColor.onSurfaceVariant)
        })
        .accessibilityHint(locked ? "Explains what opens it here" : "")
    }

    private func outline(_ icon: String) -> String { icon.replacingOccurrences(of: ".fill", with: "") }

    private func open(_ key: String) {
        guard let def = serviceDef(key) else { return }
        tapped(def, session.services.state(key))
    }

    private func tapped(_ def: ServiceDef, _ st: ServiceState?) {
        guard let st, st.usable else { sheetFor = def; return }
        if st.state == "QUIET" && st.minOnline > 0 {
            session.toast(st.delivery ? "Most \(st.supplyNoun) near you are closed right now." : "No \(st.supplyNoun) online near you right now. Try again in a few minutes.")
        }
        openService(def.key)
    }

    /// An open (or quiet) service: taxi and auto book a ride of that kind, jobs open jobs near me, the rest search that service.
    private func openService(_ key: String) {
        switch key {
        case "TAXI": startRide(session, router, kind: .cab)
        case "AUTO": startRide(session, router, kind: .auto)
        case "JOBS": openQuery(session, router, "jobs")
        default: session.discover.useService(key, radiusM: session.services.state(key)?.radiusM); router.push(.search)
        }
    }

    /// "List it" on a locked tile: the supply side of that service signs up.
    private func listService(_ key: String) {
        switch key {
        case "TAXI", "AUTO", "PARCEL": router.push(.vehicles)
        case "GIGS": router.push(.listingEdit(id: nil, kind: "SKILL", service: nil))
        case "JOBS": router.push(.myListings)
        case "LOCAL_SERVICES": router.push(.listingEdit(id: nil, kind: "BUSINESS", service: key, type: "LOCAL_SERVICE"))
        case "BIZ_PRO": router.push(.listingEdit(id: nil, kind: "BUSINESS", service: key, type: "IT_COMPANY"))
        case "COMMUNITY": router.push(.listingEdit(id: nil, kind: "BUSINESS", service: key, type: "NGO_CHARITY"))
        case "INSTITUTIONS": router.push(.listingEdit(id: nil, kind: "BUSINESS", service: key, type: "SCHOOL_COLLEGE"))
        default: router.push(.listingEdit(id: nil, kind: "BUSINESS", service: key))
        }
    }
}

/// The search pill that opens the search screen (Android's SearchBar).
struct SearchPill: View {
    var hint: String
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 16) {
                Image(systemName: "magnifyingglass").font(.system(size: 20)).foregroundStyle(BucksColor.onSurface)
                Text(hint).bucks(.bodyLarge).foregroundStyle(BucksColor.onSurface).lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 20).frame(height: 56).frame(maxWidth: .infinity)
            .background(RoundedRectangle(cornerRadius: BucksRadius.medium, style: .continuous).fill(BucksColor.surfaceContainer))
            .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel(hint)
    }
}

