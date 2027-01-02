import SwiftUI
import BucksCore

private let bizServiceKeys = ["VEGETABLES", "MEAT", "GROCERY", "FOOD", "SHOPPING", "LOCAL_SERVICES", "BIZ_PRO", "COMMUNITY", "INSTITUTIONS", "PROPERTIES"]

/// Unified Services hub: quick search pill, Vehicles & Rides strip (Auto, Cab, Send / Parcel, Rent vehicle,
/// Attach vehicle), live Businesses & Categories in your locality, and Skills / Jobs / Spaces directory.
struct ServicesScreen: View {
    @Environment(AppSession.self) private var session
    @Environment(Router.self) private var router
    @Environment(\.openBucksMenu) private var openMenu
    @State private var bizCat = "ALL"
    @State private var localAll: [SearchHit] = []
    @State private var localCat: [SearchHit]? = nil
    @State private var loading = false
    @State private var loadError: String? = nil
    @State private var refreshTick = 0
    @State private var sheetFor: ServiceDef?
    @State private var parcelSoon = false
    @State private var showMoreDirs = false

    private struct Spot: Hashable { var lat: Int; var lng: Int }
    private var spot: Spot? { session.hereKnown ? Spot(lat: Int(session.here.lat * 200), lng: Int(session.here.lng * 200)) : nil }
    private var spotKey: String {
        guard let s = spot else { return "none-\(refreshTick)" }
        return "\(s.lat),\(s.lng)-\(refreshTick)"
    }
    private var catKey: String { "\(bizCat)-\(spotKey)" }

    /// QA BUG-079: which services are open where I am (services_near). A closed one shows dimmed with a padlock and opens the lock
    /// sheet (Notify me, List it) instead of a search with nothing in it or a ride nobody can take. Same as Android.
    private func closed(_ key: String) -> Bool { session.cloud && ServiceGate.closed(session.services.state(key), loaded: session.services.loaded) }
    private func showLock(_ key: String) { if let def = serviceDef(key) { parcelSoon = false; sheetFor = def } }

    private var locality: String? {
        let raw = session.hereLabel ?? session.me?.area
        let part = raw?.split(separator: ",").first.map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
        return (part?.isEmpty == false) ? part : nil
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: BucksSpace.l) {
                GlassHeader(large: "Services", onPro: openMenu, proDot: session.listings.pendingCount > 0 || session.providerOnline) {
                    // No search icon here (Brief 5): the full-width search pill right below is the one way in.
                    HStack(spacing: 2) {
                        if session.commerce.count > 0 {
                            HeaderIconButton("cart", label: "Cart, \(session.commerce.count) items", dot: true) { router.push(.cart) }
                        }
                        InboxButton()
                    }
                }
                .padding(.horizontal, -BucksSpace.edge)

                SearchPill(hint: "Search shops, services, auto, parcel…") {
                    session.discover.useService(nil)
                    router.push(.search)
                }

                vehiclesSection
                businessesSection
                directorySection
            }
            .padding(.horizontal, Gutter)
            .padding(.bottom, BucksSpace.xl)
        }
        .refreshable { refreshTick += 1 }
        .bucksBackground()
        .bucksHideNavigationBar()
        .onAppear {
            if let svc = session.discover.service, bizServiceKeys.contains(svc) {
                bizCat = svc
            }
        }
        .onChange(of: session.discover.service) { _, next in
            if let next, bizServiceKeys.contains(next) { bizCat = next }
        }
        .task(id: spotKey) { await loadAllBusinesses() }
        .task(id: "services-\(spotKey)") { if session.cloud && session.hereKnown { session.services.refresh() } }
        .task(id: catKey) { await loadCategoryBusinesses() }
        .sheet(item: $sheetFor, onDismiss: { parcelSoon = false }) { def in
            ServiceLockSheet(
                def: def,
                onDismiss: { sheetFor = nil },
                onList: { sheetFor = nil; listService(def.key) },
                onRecommend: { sheetFor = nil; router.push(.recommendScan) },
                soon: parcelSoon && def.key == "PARCEL"
            )
        }
    }


    // MARK: - 1. Vehicles & Rides Hub

    @ViewBuilder private var vehiclesSection: some View {
        let autoCount = session.onlineCount(.auto)
        let cabCount = session.onlineCount(.cab)
        let bikeCount = session.onlineCount(.bike)
        let totalOnline = session.dispatch.drivers.filter { $0.online && $0.at != nil }.count
        let bookingsOn = Features.shared.isOn(.bookings)

        VStack(alignment: .leading, spacing: BucksSpace.s) {
            HStack {
                SectionTitle("Vehicles & Rides")
                Spacer(minLength: 8)
                HStack(spacing: 6) {
                    Circle().fill(totalOnline > 0 ? BucksColor.good : BucksColor.outline).frame(width: 8, height: 8)
                    Muted(totalOnline > 0 ? "\(totalOnline) online nearby" : "Rides & vehicles")
                }
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    // Brief 5: vector icons on every tile in this row (Glass: photos only when every item in a list has one).
                    VehicleQuickTile(
                        icon: "car.side.fill",
                        title: "Auto",
                        sub: autoCount > 0 ? "\(autoCount) online · ₹\(VehicleKind.auto.farePerKm)/km+" : "Book · ₹\(VehicleKind.auto.farePerKm)/km+",
                        locked: closed("AUTO")
                    ) { if closed("AUTO") { showLock("AUTO") } else { startRide(session, router, kind: .auto) } }

                    VehicleQuickTile(
                        icon: "car.fill",
                        title: "Cab",
                        sub: cabCount > 0 ? "\(cabCount) online · ₹\(VehicleKind.cab.farePerKm)/km+" : "Book · ₹\(VehicleKind.cab.farePerKm)/km+",
                        locked: closed("TAXI")
                    ) { if closed("TAXI") { showLock("TAXI") } else { startRide(session, router, kind: .cab) } }

                    VehicleQuickTile(
                        icon: "shippingbox.fill",
                        title: "Send parcel",
                        sub: bikeCount > 0 ? "\(bikeCount) bikes · Pickup & drop" : "Bike pickup & drop",
                        locked: closed("PARCEL")
                    ) { if closed("PARCEL") { showLock("PARCEL") } else { sendParcel() } }

                    if bookingsOn {
                        VehicleQuickTile(
                            icon: "key.car.fill",
                            title: "Rent vehicle",
                            sub: "Cars, SUVs & vans"
                        ) { router.push(.send("RENT")) }
                    }

                    VehicleQuickTile(
                        icon: "scooter",
                        title: "Attach vehicle",
                        sub: "Manage & go online"
                    ) { router.push(.vehicles) }
                }
            }

            if bookingsOn {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        BucksChip("My bookings", selected: false, systemImage: "list.bullet.rectangle") { router.push(.myBookings) }
                        BucksChip("Attach or drive", selected: false, systemImage: "checkmark.shield") { router.push(.vehicles) }
                    }
                }
            }
        }
    }

    // MARK: - 2. Businesses & Categories in Locality

    private func serviceKeyOf(_ hit: SearchHit) -> String {
        if let k = PageTypes.of(hit)?.service, bizServiceKeys.contains(k) { return k }
        return serviceForCategory(hit.category)
    }

    @ViewBuilder private var businessesSection: some View {
        let counts = Dictionary(grouping: localAll, by: serviceKeyOf).mapValues(\.count)
        let shown = bizCat == "ALL" ? localAll : (localCat ?? [])

        VStack(alignment: .leading, spacing: BucksSpace.s) {
            SectionTitle(locality.map { "Businesses in \($0)" } ?? "Local businesses & services")
            Muted(locality.map { "Vegetables, meat, grocery, food, local shops & more in \($0)" }
                  ?? "Browse vegetables, meat, grocery, food and services near you")

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    let allLabel = localAll.isEmpty ? "All" : "All (\(localAll.count))"
                    BucksChip(allLabel, selected: bizCat == "ALL") { bizCat = "ALL" }
                    ForEach(bizServiceKeys, id: \.self) { key in
                        if let def = serviceDef(key) {
                            let n = counts[key] ?? 0
                            if closed(key) {
                                BucksChip(def.label, systemImage: "lock.fill") { showLock(key) }
                                    .accessibilityLabel("\(def.label), not open near you yet")
                            } else {
                                BucksChip(n > 0 ? "\(def.label) (\(n))" : def.label, selected: bizCat == key, systemImage: def.icon) {
                                    bizCat = key
                                }
                            }
                        }
                    }
                }
            }

            if !session.hereKnown && session.cloud {
                BucksCard {
                    Text("Turn on location to see businesses in your locality.").bucks(.titleSmall).foregroundStyle(BucksColor.onSurface)
                    #if canImport(UIKit)
                    SmallButton("Turn on location") { driverOpenURL(UIApplication.openSettingsURLString) }.padding(.top, 8)
                    #endif
                }
            } else if loading && shown.isEmpty {
                SkeletonLines(lines: 4)
            } else if let e = loadError, shown.isEmpty {
                LoadError(e) { refreshTick += 1 }
            } else if shown.isEmpty {
                BucksCard {
                    let catLabel = bizCat == "ALL" ? nil : serviceDef(bizCat)?.label
                    Text(emptyBizTitle(catLabel: catLabel, locality: locality))
                        .bucks(.titleSmall).foregroundStyle(BucksColor.onSurface)
                    Muted("List your business in your locality so nearby customers can order or book directly.")
                        .padding(.top, 4).padding(.bottom, 10)
                    PrimaryButton("List your business") {
                        if bizCat == "ALL" { router.push(.listingEdit(id: nil, kind: "BUSINESS", service: nil)) }
                        else { listService(bizCat) }
                    }
                }
            } else {
                VStack(spacing: 10) {
                    ForEach(shown) { hit in
                        DiscoverListingCard(hit: hit)
                    }
                    BucksCard(onTap: {
                        if bizCat == "ALL" { router.push(.listingEdit(id: nil, kind: "BUSINESS", service: nil)) }
                        else { listService(bizCat) }
                    }, padding: 14) {
                        HStack(spacing: 12) {
                            RowIcon("storefront")
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Run a shop or local service?").bucks(.titleSmall).foregroundStyle(BucksColor.onSurface)
                                Muted("List your business page so nearby neighbours can find you")
                            }.frame(maxWidth: .infinity, alignment: .leading)
                            Image(systemName: "chevron.right").foregroundStyle(BucksColor.onSurfaceVariant)
                        }
                    }
                }
            }
        }
    }

    private func emptyBizTitle(catLabel: String?, locality: String?) -> String {
        if let catLabel, let locality { return "No \(catLabel) shop in \(locality) yet" }
        if let catLabel { return "No \(catLabel) businesses listed nearby yet." }
        return "No businesses listed in your locality yet."
    }

    // MARK: - 3. Skills, Jobs & Spaces

    @ViewBuilder private var directorySection: some View {
        let dense = localAll.count >= 5
        VStack(alignment: .leading, spacing: BucksSpace.s) {
            SectionTitle(dense ? "Skills, Jobs & Spaces" : "More local listings")
            BucksCard(padding: 0) {
                VStack(spacing: 0) {
                    directoryRow("Hire any skill", subtitle: "Plumber, electrician, tutor, repair & local pros", icon: "wrench.and.screwdriver", key: "GIGS") { open("GIGS") }
                    if dense || showMoreDirs {
                        Divider().padding(.leading, 56)
                        directoryRow("Jobs near you", subtitle: "Open roles at local businesses · apply in a tap", icon: "briefcase", key: "JOBS") { router.push(.jobsNear) }
                        Divider().padding(.leading, 56)
                        directoryRow("Rent, lease or buy a space", subtitle: "Homes, shops, offices and land", icon: "building.2", key: "PROPERTIES") { router.push(.spaces(deal: "RENT", type: nil)) }
                    } else {
                        Divider().padding(.leading, 56)
                        Button { withAnimation(.easeOut(duration: 0.2)) { showMoreDirs = true } } label: {
                            HStack(spacing: 8) {
                                Text("Show Jobs & Spaces").bucks(.labelLarge).foregroundStyle(BucksColor.primary)
                                Image(systemName: "chevron.down").font(.system(size: 12, weight: .semibold)).foregroundStyle(BucksColor.primary)
                            }
                            .frame(maxWidth: .infinity, minHeight: 48).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                }
            }
        }
    }

    /// A row of the directory; a closed service reads "Not here yet" with a padlock and opens the lock sheet.
    private func directoryRow(_ title: String, subtitle: String, icon: String, key: String, open: @escaping () -> Void) -> some View {
        let locked = closed(key)
        return ListRow(
            title,
            subtitle: locked ? "Not here yet" : subtitle,
            onTap: { if locked { showLock(key) } else { open() } },
            leading: { RowIcon(icon).opacity(locked ? 0.5 : 1) },
            trailing: { Image(systemName: locked ? "lock.fill" : "chevron.right").foregroundStyle(BucksColor.onSurfaceVariant) }
        )
        .accessibilityLabel(locked ? "\(title), not open near you yet" : title)
    }

    // MARK: - Actions & Loading

    private func loadAllBusinesses() async {
        guard session.cloud, session.hereKnown else { return }
        loading = true; loadError = nil
        do {
            localAll = try await Backend.shared.search("", at: session.here, radiusM: 10_000, kinds: ["BUSINESS"])
        } catch is CancellationError {
            return   // switching category cancels the old load: the new one takes over, with nothing to report
        } catch {
            loadError = friendlyError(error)
        }
        loading = false
    }

    private func loadCategoryBusinesses() async {
        guard session.cloud, session.hereKnown else { return }
        if bizCat == "ALL" { localCat = nil; return }
        localCat = nil; loading = true; loadError = nil
        do {
            localCat = try await Backend.shared.search("", at: session.here, radiusM: 10_000, kinds: ["BUSINESS"], services: [bizCat])
        } catch is CancellationError {
            return   // switching category cancels the old load: the new one takes over, with nothing to report
        } catch {
            loadError = friendlyError(error)
        }
        loading = false
    }

    private func sendParcel() {
        if Features.shared.isOn(.bookings) { router.push(.send("GOODS")) }
        else if let def = serviceDef("PARCEL") { parcelSoon = true; sheetFor = def }
    }

    private func open(_ key: String) {
        if key == "TAXI" { startRide(session, router, kind: .cab); return }
        if key == "AUTO" { startRide(session, router, kind: .auto); return }
        if key == "JOBS" { router.push(.jobsNear); return }
        session.discover.useService(key, radiusM: session.services.state(key)?.radiusM)
        router.push(.search)
    }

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

private struct VehicleQuickTile: View {
    var icon: String? = nil
    var artworkKind: String? = nil
    let title: String
    let sub: String
    var locked = false
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 6) {
                if let artworkKind {
                    VehicleArtwork(kind: artworkKind, size: CGSize(width: 46, height: 34), framed: false)
                } else if let icon {
                    ZStack {
                        RoundedRectangle(cornerRadius: 10, style: .continuous).fill(BucksColor.secondaryContainer)
                        Image(systemName: icon).font(.system(size: 18, weight: .semibold)).foregroundStyle(BucksColor.onSecondaryContainer)
                    }.frame(width: 36, height: 36)
                }
                Text(title).bucks(.titleSmall).foregroundStyle(locked ? BucksColor.onSurfaceVariant : BucksColor.onSurface).lineLimit(1)
                if locked {
                    HStack(spacing: 4) {
                        Image(systemName: "lock.fill").font(.system(size: 10, weight: .semibold))
                        Text("Not here yet").bucks(.labelSmall).lineLimit(1)
                    }.foregroundStyle(BucksColor.onSurfaceVariant)
                } else {
                    Text(sub).bucks(.labelSmall).foregroundStyle(BucksColor.onSurfaceVariant).lineLimit(2).multilineTextAlignment(.leading)
                }
            }
            .padding(12)
            .frame(width: 136, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(BucksColor.surfaceContainerHigh))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(BucksColor.outlineVariant, lineWidth: 1))
            .contentShape(Rectangle())
        }.buttonStyle(.plain)
        .accessibilityLabel(locked ? "\(title), not open near you yet" : title)
    }
}

/// Unified frosted-glass search pill matching Android `SearchBar` and Home's docked searchbar.
struct SearchPill: View {
    var hint: String
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").font(.system(size: 17, weight: .semibold)).foregroundStyle(BucksColor.onSurface)
                Text(hint).bucks(.bodyMedium).fontWeight(.medium).foregroundStyle(BucksColor.glassMuted).lineLimit(1)
                Spacer(minLength: 0)
                Image(systemName: "slider.horizontal.3").font(.system(size: 16, weight: .semibold)).foregroundStyle(BucksColor.onSurfaceVariant)
            }
            .padding(.leading, 16).padding(.trailing, 14).frame(height: 52).frame(maxWidth: .infinity)
            .bucksGlass(.regular, in: Capsule(style: .continuous))
            .contentShape(Capsule())
        }.buttonStyle(.plain).accessibilityLabel(hint)
    }
}

