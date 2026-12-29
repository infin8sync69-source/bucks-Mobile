import SwiftUI
import BucksCore

private let myListingTabs = ["Businesses", "Skills", "Driver", "Vehicles"]
private let myListingKinds = ["BUSINESS", "SKILL", "DRIVER"]

/// The owner's hub: everything they run on Bucks, by kind. Pending listings show how many of the recommendations they have and a way to
/// collect more; live ones get the open / online switch.
struct MyListingsScreen: View {
    @Environment(AppSession.self) private var session
    @Environment(Router.self) private var router
    @State private var tab = 0
    @State private var menuFor: ListingRow?

    var body: some View {
        let m = session.listings
        let kind = myListingKinds[min(max(tab, 0), 2)]
        let rows = m.listings.filter { $0.kind == kind }
        // Buyers pay a shop order by UPI to the owner's payment QR; without one the Pay button is off.
        let dispatch: Dispatch = session.dispatch
        let noUpi = session.cloud && dispatch.paymentLinkLoaded && dispatch.paymentLink == nil
        ContentColumn {
            VStack(spacing: 0) {
                BucksTopBar(title: "My listings", onBack: { router.pop() }) {
                    StudioBarIcon(systemImage: "envelope", label: "Invites", badge: m.pendingCount) { router.push(.invites) }
                }
                tabRow
                if m.loading && !m.loaded { StudioBusyBar() }
                ScrollView {
                    LazyVStack(spacing: 12) {
                        // A failed load is not "no business yet": that empty state, with its big Add button, would invite a duplicate listing.
                        if let err = m.error, !m.loaded, rows.isEmpty { ListingsLoadError(message: err) { m.refresh() } }
                        freeOrdersMeter
                        if rows.isEmpty && m.loaded { EmptyListings(kind: kind, needed: m.needed) { create(kind) } }
                        ForEach(rows) { l in
                            ListingManageCard(m: m, l: l, showPaymentQr: noUpi && l.kind == "BUSINESS" && m.isOwner(l.id)) { menuFor = l }
                        }
                        if !rows.isEmpty && kind != "DRIVER" { GhostButton(kind == "BUSINESS" ? "Add another business" : "Add another skill") { create(kind) } }
                        if m.loaded {
                            BucksCard(tint: true) {
                                Text("Recommend a local").bucks(.titleMedium).foregroundStyle(BucksColor.onSurface)
                                Muted("Know a shop, driver or worker nearby who does good work? Scan the code on their phone and help them go live. \(m.needed) recommendations from people nearby take a listing live.").padding(.top, 4)
                                SmallButton("Scan their code") { router.push(.recommendScan) }.padding(.top, 10)
                            }
                        }
                        Spacer().frame(height: 12)
                    }.padding(Gutter)
                }
                .refreshable { await m.refresh().value }
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .bucksBackground().bucksHideNavigationBar()
        .onAppear { m.refresh(); Task { await session.refreshProStatus() }; let d: Dispatch = session.dispatch; if session.cloud && !d.paymentLinkLoaded { d.refreshPaymentLink() } }
        .sheet(item: $menuFor) { l in listingActionsSheet(l, m: m) }
    }

    private func listingActionsSheet(_ l: ListingRow, m: ListingsStore) -> some View {
        let manage = m.canManage(l.id)
        var actions: [BucksSheetAction] = []
        if manage { actions.append(BucksSheetAction(id: "edit", title: "Edit details", systemImage: "pencil") { router.push(.listingEdit(id: l.id, kind: l.kind, service: nil)) }) }
        if manage && l.kind == "BUSINESS" { actions.append(BucksSheetAction(id: "products", title: "Products", systemImage: "shippingbox") { router.push(.itemEdit(listing: l.id, item: nil)) }) }
        if manage && l.kind == "SKILL" { actions.append(BucksSheetAction(id: "services", title: "Services", systemImage: "wrench.and.screwdriver") { router.push(.itemEdit(listing: l.id, item: nil)) }) }
        if manage && l.kind != "DRIVER" { actions.append(BucksSheetAction(id: "docs", title: "Documents", systemImage: "doc.text") { router.push(.listingDocs(l.id)) }) }
        if l.kind != "DRIVER" { actions.append(BucksSheetAction(id: "members", title: "Team / Members", systemImage: "person.2") { router.push(.members(l.id)) }) }
        if manage && l.kind == "BUSINESS" { actions.append(BucksSheetAction(id: "jobs", title: "Jobs", systemImage: "briefcase") { router.push(.listingJobs(l.id)) }) }
        actions.append(BucksSheetAction(id: "profile", title: "View profile", systemImage: "storefront") { router.push(.listing(l.id)) })
        return BucksActionSheet(title: l.title, actions: actions)
    }

    @ViewBuilder private var freeOrdersMeter: some View {
        let pro = session.proAccess
        if session.cloud && !pro.paidActive && pro.ordersUsed > 0 {
            let limit = max(pro.freeOrdersLimit, 1)
            let progress = min(Double(pro.ordersUsed) / Double(limit), 1.0)
            let nearLimit = pro.ordersUsed >= Int(Double(limit) * 0.8)
            let reached = pro.subscriptionRequired || pro.ordersUsed >= limit
            BucksCard(padding: 14) {
                HStack(spacing: 8) {
                    Text(reached ? "100 successful orders reached" : "\(pro.ordersRemaining) / \(limit) orders left")
                        .bucks(.titleSmall).foregroundStyle(reached || nearLimit ? BucksColor.warn : BucksColor.onSurface)
                    Spacer(minLength: 0)
                    Text(reached ? "Pro milestone" : "\(pro.ordersUsed) used")
                        .bucks(.labelSmall).foregroundStyle(BucksColor.onSurfaceVariant)
                }
                ProgressView(value: progress)
                    .tint(reached || nearLimit ? BucksColor.warn : BucksColor.primary)
                    .padding(.top, 8)
                if reached || nearLimit {
                    Muted(reached ? "Your Pro milestone notice is active. Check Bucks ID anytime." : "Counts each completed order toward your \(limit)-order free quota. Check Bucks ID for status.").padding(.top, 6)
                }
            }
        }
    }

    private func create(_ kind: String) { router.push(.listingEdit(id: nil, kind: kind, service: nil)) }

    private var tabRow: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                ForEach(Array(myListingTabs.enumerated()), id: \.offset) { i, l in
                    Button { if i == 3 { router.push(.vehicles) } else { tab = i } } label: {
                        Text(l).bucks(.labelLarge).foregroundStyle(tab == i ? BucksColor.primary : BucksColor.onSurfaceVariant)
                            .frame(maxWidth: .infinity).frame(height: 48)
                            .overlay(alignment: .bottom) { if tab == i { Rectangle().fill(BucksColor.primary).frame(height: 2) } }
                    }.buttonStyle(.plain)
                }
            }
            BucksDivider()
        }.background(BucksColor.surface)
    }
}

private struct EmptyListings: View {
    let kind: String, needed: Int
    let onCreate: () -> Void
    var body: some View {
        BucksCard {
            switch kind {
            case "BUSINESS":
                Text("No business yet").bucks(.titleMedium).foregroundStyle(BucksColor.onSurface)
                Muted("Add your shop, restaurant, pharmacy or any business. Put your products in with prices so customers nearby can order. " + (ListingsStore.GOLIVE_OPEN ? "It goes live as soon as you save it." : "It goes live once \(needed) people nearby recommend it by scanning your QR code in person.")).padding(.top, 4)
                PrimaryButton("Add a business", action: onCreate).padding(.top, 14)
            case "SKILL":
                Text("No skills yet").bucks(.titleMedium).foregroundStyle(BucksColor.onSurface)
                Muted("Add what you do: plumber, electrician, tutor, doctor, carpenter, designer. Each skill is its own listing with services and prices. " + (ListingsStore.GOLIVE_OPEN ? "It goes live as soon as you save it." : "It goes live once \(needed) people nearby recommend you.")).padding(.top, 4)
                PrimaryButton("Add a skill", action: onCreate).padding(.top, 14)
            default:
                Text("No driver profile yet").bucks(.titleMedium).foregroundStyle(BucksColor.onSurface)
                Muted("Create your driver profile to take auto and cab rides or bike deliveries. You have one driver profile; add the vehicles you drive under Vehicles. It goes live once \(needed) people nearby recommend you.").padding(.top, 4)
                PrimaryButton("Create your driver profile", action: onCreate).padding(.top, 14)
            }
        }
    }
}

private struct ListingManageCard: View {
    let m: ListingsStore
    let l: ListingRow
    let showPaymentQr: Bool
    let onMore: () -> Void
    @Environment(Router.self) private var router

    var body: some View {
        let role = m.roleIn(l.id), manage = m.canManage(l.id), recs = m.recommendations[l.id] ?? 0, needed = m.needed
        BucksCard {
            HStack(alignment: .top, spacing: 14) {
                PhotoOrIcon(url: l.photoUrl, systemImage: Studio.listingIcon(l.kind, l.category))
                VStack(alignment: .leading, spacing: 0) {
                    Text(l.title).bucks(.titleMedium).foregroundStyle(BucksColor.onSurface).lineLimit(1)
                    Muted([l.category.isEmpty ? nil : l.category, l.area.isEmpty ? nil : l.area].compactMap { $0 }.joined(separator: " · "), maxLines: 1)
                    HStack(spacing: 6) {
                        switch l.status {
                        case "LIVE": PillGood("Live")
                        case "SUSPENDED": PillBad("Suspended")
                        default: PillWarn("\(recs) of \(needed) recommendations")
                        }
                        if let role, role != "OWNER" { PillGrey(Studio.roleLabel(role, vehicle: false)) }
                    }.padding(.top, 6)
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            switch l.status {
            case "PENDING":
                Muted(recs == 0 ? "Not visible to customers yet. Ask \(needed) people nearby who know your work to scan your code." : "\(max(0, needed - recs)) more people nearby need to scan your code before customers can find you.").padding(.top, 10)
                if manage { PrimaryButton("Get recommended") { router.push(.recommendShow(l.id)) }.padding(.top, 10) }
            case "LIVE":
                HStack {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(Studio.onlineLabel(l.kind, l.online)).bucks(.titleSmall).foregroundStyle(BucksColor.onSurface)
                        Muted(l.online ? "Shown first in search; customers can reach you now." : "Hidden until you switch it on.")
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(.trailing, 12)
                    if manage { ListingSwitch(studioSwitchBinding(l.online) { m.setOnline(l.id, $0) }) }
                }.padding(.top, 10)
            default:
                Notice("This listing is suspended and hidden from customers. Contact Bucks support to sort it out.").padding(.top, 10)
            }
            if showPaymentQr {
                Notice("Add your UPI QR so customers can pay your orders by UPI. Until then they have to pay you directly.").padding(.top, 10)
                SmallButton("Add payment QR") { router.push(.paymentQr) }.padding(.top, 8)
            }
            HStack(spacing: 8) {
                if manage && l.kind == "BUSINESS" {
                    SmallButton("Orders") { router.push(.vendorOrders(l.id)) }.frame(maxWidth: .infinity)
                } else if manage {
                    SmallButton("Edit") { router.push(.listingEdit(id: l.id, kind: l.kind, service: nil)) }.frame(maxWidth: .infinity)
                }
                SmallButton("View profile", tonal: true) { router.push(.listing(l.id)) }.frame(maxWidth: .infinity)
                Button(action: onMore) {
                    Image(systemName: "ellipsis").font(.system(size: 18, weight: .semibold)).foregroundStyle(BucksColor.onSurface)
                        .frame(width: 44, height: 44)
                        .background(Circle().fill(BucksColor.surfaceContainerHigh))
                        .contentShape(Circle())
                }.buttonStyle(.plain).accessibilityLabel("More listing actions")
            }.padding(.top, 12)
        }
    }
}
