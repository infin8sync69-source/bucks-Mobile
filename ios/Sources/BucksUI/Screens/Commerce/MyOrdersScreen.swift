import SwiftUI
import BucksCore

enum ActivityHubFilter: String, CaseIterable {
    case all = "All"
    case orders = "Orders"
    case deliveries = "Deliveries"
}

/// Unified Activity & Orders Hub (mirrors Android's ActivityHubScreen).
struct MyOrdersScreen: View {
    var initialFilter: ActivityHubFilter = .orders
    var embedded = false
    @Environment(AppSession.self) private var session
    @Environment(Router.self) private var router
    @State private var filter: ActivityHubFilter = .all
    @State private var deliveryTasks: [TaskGeoRow] = []
    /// A failed read keeps what was shown and says "couldn't load" with Try again, never "nothing yet".
    @State private var deliveriesFailed = false
    @State private var started = false

    private var commerce: CommerceStore { session.commerce }

    var body: some View {
        Group {
            if embedded {
                content
            } else {
                ContentColumn {
                    VStack(spacing: 0) {
                        BucksTopBar(title: filter == .orders ? "My orders" : "Activity", onBack: { router.pop() }) {
                            Button { Task { await refresh() } } label: {
                                Image(systemName: "arrow.clockwise").font(.system(size: 19)).foregroundStyle(BucksColor.onSurface).frame(width: 44, height: 44).contentShape(Rectangle())
                            }.buttonStyle(.plain).accessibilityLabel("Refresh")
                        }
                        content
                    }
                }
                .frame(maxHeight: .infinity, alignment: .top)
                .bucksBackground().bucksHideNavigationBar()
            }
        }
        .task {
            if !started { started = true; filter = initialFilter }
            while !Task.isCancelled {
                await refresh()
                try? await Task.sleep(nanoseconds: 15_000_000_000)
            }
        }
    }

    private func refresh() async {
        // Quiet: a failure shows as the bar below, not a toast every 15 seconds.
        commerce.refreshMyOrders(quiet: true)
        if session.listings.listings.isEmpty && session.cloud { session.listings.refresh() }
        if let me = session.me?.id {
            do { deliveryTasks = try await Backend.shared.myDeliveryTasks(me: me, limit: 30); deliveriesFailed = false }
            catch is CancellationError {} catch { deliveriesFailed = true }
        }
    }

    private var content: some View {
        let openItems = activityItems(session)
        let myShops = session.listings.listings.filter { $0.kind == "BUSINESS" }
        let liveOrders = commerce.myOrders.filter { orderLive($0.status) }
        let pastOrders = commerce.myOrders.filter { !orderLive($0.status) }
        let deliveriesCount = (session.dispatch.driverRide != nil ? 1 : 0) + deliveryTasks.count
        let ordersFailed = session.cloud && commerce.myOrdersFailed
        let failedHere: Bool = switch filter { case .all: ordersFailed || deliveriesFailed; case .orders: ordersFailed; case .deliveries: deliveriesFailed }
        let kept: Bool = switch filter { case .orders: !commerce.myOrders.isEmpty; case .deliveries: !deliveryTasks.isEmpty; case .all: !commerce.myOrders.isEmpty || !deliveryTasks.isEmpty }

        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    ForEach(ActivityHubFilter.allCases, id: \.self) { f in
                        let c = f == .all ? openItems.count : (f == .orders ? liveOrders.count : deliveriesCount)
                        BucksChip(c > 0 ? "\(f.rawValue) (\(c))" : f.rawValue, selected: filter == f) { filter = f }
                    }
                    Spacer(minLength: 0)
                }
                if failedHere { LoadFailedBar(kept: kept) { Task { await refresh() } } }

                switch filter {
                case .all:
                    if !openItems.isEmpty {
                        SectionTitle("Needs your attention")
                        BucksCard(tint: true) {
                            ForEach(Array(openItems.enumerated()), id: \.element.id) { idx, a in
                                if idx > 0 { BucksDivider().padding(.vertical, 6) }
                                Button { router.push(a.route) } label: {
                                    HStack(spacing: 12) {
                                        Avatar(systemImage: a.icon, size: 36)
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(a.title).bucks(.titleSmall).foregroundStyle(BucksColor.onSurface).lineLimit(1)
                                            Muted(a.status, maxLines: 2)
                                        }.frame(maxWidth: .infinity, alignment: .leading)
                                        Image(systemName: "chevron.right").font(.system(size: 13)).foregroundStyle(BucksColor.onSurfaceVariant)
                                    }
                                }.buttonStyle(.plain)
                            }
                        }
                    }
                    if !myShops.isEmpty {
                        SectionTitle("Shop orders")
                        ForEach(myShops) { shop in shopInboxRow(shop) }
                    }
                    if !commerce.myOrders.isEmpty {
                        SectionTitle("Your orders", action: "See all", onAction: { filter = .orders })
                        ForEach(commerce.myOrders.prefix(4)) { orderRow($0) }
                    }
                    if session.dispatch.driverRide != nil || !deliveryTasks.isEmpty {
                        SectionTitle("Your deliveries", action: "See all", onAction: { filter = .deliveries })
                        if let dr = session.dispatch.driverRide { liveDeliveryCard(dr) }
                        ForEach(deliveryTasks.prefix(3)) { deliveryRow($0) }
                    }
                    if !failedHere && openItems.isEmpty && myShops.isEmpty && commerce.myOrders.isEmpty && deliveryTasks.isEmpty && session.dispatch.driverRide == nil {
                        BucksCard {
                            Text("No activity yet").bucks(.titleMedium).foregroundStyle(BucksColor.onSurface)
                            Muted("No active orders or deliveries right now. Explore nearby shops to get started.").padding(.top, 4)
                            SmallButton("Find a shop") { router.select(.services) }.padding(.top, 10)
                        }
                    }
                    BucksCard(onTap: { router.push(.myApplications) }) {
                        HStack(spacing: 12) {
                            Avatar(systemImage: "briefcase.fill", size: 36, tinted: false)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("My applications").bucks(.titleSmall).foregroundStyle(BucksColor.onSurface)
                                Muted("Jobs you applied to and their status")
                            }.frame(maxWidth: .infinity, alignment: .leading)
                            Image(systemName: "chevron.right").font(.system(size: 13)).foregroundStyle(BucksColor.onSurfaceVariant)
                        }
                    }

                case .orders:
                    if !myShops.isEmpty {
                        SectionTitle("Shop orders")
                        ForEach(myShops) { shop in shopInboxRow(shop) }
                    }
                    if !commerce.myOrdersLoaded {
                        if !ordersFailed { BucksLoader().frame(maxWidth: .infinity).padding(.top, 40) }
                    } else if commerce.myOrders.isEmpty {
                        if !ordersFailed { emptyOrders }
                    } else {
                        if !liveOrders.isEmpty {
                            SectionTitle("In progress")
                            ForEach(liveOrders) { orderRow($0) }
                        }
                        if !pastOrders.isEmpty {
                            SectionTitle("Earlier")
                            ForEach(pastOrders) { orderRow($0) }
                        }
                    }

                case .deliveries:
                    if let dr = session.dispatch.driverRide { liveDeliveryCard(dr) }
                    if !deliveryTasks.isEmpty {
                        ForEach(deliveryTasks) { deliveryRow($0) }
                    } else if session.dispatch.driverRide == nil && !deliveriesFailed {
                        BucksCard {
                            Text("No deliveries yet").bucks(.titleMedium).foregroundStyle(BucksColor.onSurface)
                            Muted("Attach a vehicle or place a local delivery order to see deliveries here.").padding(.top, 4)
                        }
                    }
                }
                Spacer().frame(height: 24)
            }.padding(Gutter)
        }
    }

    private func shopInboxRow(_ shop: ListingRow) -> some View {
        let act = session.listings.activity.first { $0.listingId == shop.id }
        let waiting = act?.ordersWaiting ?? 0
        let active = act?.ordersActive ?? 0
        return BucksCard(tint: waiting > 0, onTap: { router.push(.vendorOrders(shop.id)) }) {
            HStack(spacing: 12) {
                Avatar(systemImage: "storefront.fill", size: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text(shop.title).bucks(.titleSmall).foregroundStyle(BucksColor.onSurface).lineLimit(1)
                    Muted(waiting > 0 || active > 0 ? "\(waiting) awaiting acceptance · \(active) active" : "Open shop inbox")
                }.frame(maxWidth: .infinity, alignment: .leading)
                if waiting > 0 { PillWarn("\(waiting) new") }
                else { Image(systemName: "chevron.right").font(.system(size: 13)).foregroundStyle(BucksColor.onSurfaceVariant) }
            }
        }
    }

    private var emptyOrders: some View {
        VStack(spacing: 0) {
            Avatar(systemImage: "bag.fill", size: 64)
            Text("No orders yet").bucks(.titleMedium).foregroundStyle(BucksColor.onSurface).padding(.top, 12)
            Muted("Search for groceries, food or anything nearby, open a shop and tap Add.", align: .center).padding(.top, 4)
            SmallButton("Find a shop") { router.select(.services) }.fixedSize().padding(.top, 14)
        }.frame(maxWidth: .infinity).padding(.vertical, 32)
    }

    private func orderRow(_ o: OrderRow) -> some View {
        BucksCard(onTap: { router.push(.order(o.id)) }) {
            HStack(spacing: 12) {
                Avatar(systemImage: "storefront.fill", size: 40, tinted: false)
                VStack(alignment: .leading, spacing: 2) {
                    Text(commerce.titleOf(o.listingId)).bucks(.titleSmall).foregroundStyle(BucksColor.onSurface).lineLimit(1)
                    Muted("\(orderAgo(o.createdAt)) · \(deliveryModeLabel(o.deliveryMode)) · \(shortOrderId(o.id))")
                }.frame(maxWidth: .infinity, alignment: .leading)
                VStack(alignment: .trailing, spacing: 4) {
                    Text(rupees(buyerTotal(o.subtotal, o.deliveryFee, o.feePaidBy, (o.deliveryMode == "PICKUP" || o.deliveryMode == "SHIP") ? 0 : o.boostFee))).bucks(.titleMedium).fontWeight(.semibold).foregroundStyle(BucksColor.onSurface)
                    OrderStatusPill(o.status, o.deliveryMode)
                }
            }
        }
    }

    private func liveDeliveryCard(_ dr: DriverRide) -> some View {
        BucksCard(tint: true, onTap: { router.select(.home) }) {
            HStack(spacing: 12) {
                Avatar(systemImage: "bicycle", size: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text(dr.dropAt.isEmpty ? "Delivery" : dr.dropAt).bucks(.titleSmall).foregroundStyle(BucksColor.onSurface).lineLimit(1)
                    Muted("Tap to return to live delivery")
                }.frame(maxWidth: .infinity, alignment: .leading)
                Text("₹\(dr.fare)").bucks(.titleMedium).foregroundStyle(BucksColor.onSurface)
            }
        }
    }

    private func deliveryRow(_ t: TaskGeoRow) -> some View {
        BucksCard {
            HStack(spacing: 12) {
                Avatar(systemImage: "bicycle", size: 40, tinted: false)
                VStack(alignment: .leading, spacing: 2) {
                    Text(t.dropLabel.isEmpty ? t.pickupLabel : t.dropLabel).bucks(.titleSmall).foregroundStyle(BucksColor.onSurface).lineLimit(1)
                    Muted(String(format: "%.1f km", t.km))
                }.frame(maxWidth: .infinity, alignment: .leading)
                VStack(alignment: .trailing, spacing: 4) {
                    Text("₹\(t.fare)").bucks(.titleMedium).fontWeight(.semibold).foregroundStyle(BucksColor.onSurface)
                    if t.status == "COMPLETED" || t.status == "PAID" { PillGood(t.status.capitalized) }
                    else if t.status == "CANCELLED" || t.status == "NO_DRIVER" { PillBad(t.status.capitalized) }
                    else { PillWarn(t.status.capitalized) }
                }
            }
        }
    }
}
