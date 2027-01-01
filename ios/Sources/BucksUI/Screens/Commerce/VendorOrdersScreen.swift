import SwiftUI
import BucksCore

/// The shop's order inbox: live list of orders for one listing. New orders show a 5-minute countdown with Accept / Reject;
/// accepted ones show their status, "Call customer" and, for pick-up orders, Ready / Collected. Rings when a new order lands.
struct VendorOrdersScreen: View {
    let listingId: String
    @Environment(AppSession.self) private var session
    @Environment(Router.self) private var router
    @State private var filter = "New"
    @State private var rejectFor: CloudOrderRow?
    @State private var shipFor: CloudOrderRow?
    @State private var smartAcceptFor: CloudOrderRow?
    @State private var assignFor: CloudOrderRow?
    @State private var unavailableFor: CloudOrderRow?
    @State private var pinFor: CloudOrderRow?
    @State private var menuFor: CloudOrderRow?
    @State private var supply: DeliverySupply?
    @State private var admins: [TeamAdmin] = []
    @State private var resBusy = false
    @State private var now = Int64(Date().timeIntervalSince1970 * 1000)
    @State private var seenTick = 0
    /// Choosing a rider: to accept with, or to send while nobody has the delivery.
    @State private var choosing: RiderChoice?

    init(listingId: String) { self.listingId = listingId }

    private var commerce: CommerceStore { session.commerce }
    private var title: String { commerce.titleOf(listingId) }

    var body: some View {
        let all = commerce.vendorOrders
        let newOnes = all.filter { $0.status == "PLACED" }
        let active = all.filter { ["FINDING_RIDER", "ACCEPTED", "READY", "PICKED_UP", "SHIPPED"].contains($0.status) }
        let done = all.filter { orderDone($0.status) }
        let shown = filter == "New" ? newOnes : filter == "Active" ? active : done
        return ContentColumn {
            VStack(spacing: 0) {
                BucksTopBar(title: "Orders · \(title)", onBack: { router.pop() }) {
                    Button { commerce.ordersFor(listingId) } label: {
                        Image(systemName: "arrow.clockwise").font(.system(size: 19)).foregroundStyle(BucksColor.onSurface).frame(width: 44, height: 44).contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityLabel("Refresh")
                }
                HStack(spacing: 8) {
                    BucksChip(newOnes.isEmpty ? "New" : "New · \(newOnes.count)", selected: filter == "New", systemImage: "bell.badge.fill") { filter = "New" }
                    BucksChip(active.isEmpty ? "Active" : "Active · \(active.count)", selected: filter == "Active", systemImage: "box.truck.fill") { filter = "Active" }
                    BucksChip("Done", selected: filter == "Done", systemImage: "checkmark") { filter = "Done" }
                    Spacer(minLength: 0)
                }.padding(.horizontal, Gutter).padding(.vertical, 6)
                if supply != nil { DeliverySupplyBanner(supply: supply).padding(.horizontal, Gutter).padding(.vertical, 4) }
                paymentNotice
                if !commerce.vendorLoaded {
                    BucksLoader().frame(maxWidth: .infinity).padding(.top, 80)
                } else if shown.isEmpty {
                    emptyState
                } else {
                    ScrollView {
                        LazyVStack(spacing: 10) {
                            ForEach(shown) { o in card(o) }
                            Spacer().frame(height: 24)
                        }.padding(.horizontal, Gutter).padding(.vertical, 6)
                    }
                }
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .bucksBackground().bucksHideNavigationBar()
        .bucksConfirm(isPresented: Binding(get: { rejectFor != nil }, set: { if !$0 { rejectFor = nil } }), title: "Reject this order?",
                      message: rejectFor.map { "\(commerce.nameOf($0.buyerId)) will be told the shop couldn't take it. Rejecting often lowers how high \(title) shows in search." },
                      confirmTitle: "Reject", cancelTitle: "Keep it", destructive: true) {
            if let o = rejectFor { commerce.respondOrder(o.id, accept: false) }
            rejectFor = nil
        }
        .sheet(item: $shipFor) { o in ShipSheet { c, t, u in shipFor = nil; commerce.shipOrder(o.id, carrier: c, tracking: t, url: u) } }
        .sheet(item: $smartAcceptFor) { o in
            SmartAcceptSheet(supply: supply, busy: resBusy, onChoice: { mode in
                resBusy = true
                Task {
                    defer { resBusy = false }
                    do {
                        try await Backend.shared.acceptOrderSmart(orderId: o.id, mode: mode, riderId: nil)
                        smartAcceptFor = nil; commerce.ordersFor(listingId)
                        session.toast(mode == "FIND_RIDER_FIRST" ? "Finding a rider first — we'll alert you once one accepts."
                                      : mode == "SELF_DELIVERY" ? "Marked as self-delivery. Ask customer for their 4-digit PIN."
                                      : mode == "OFFER_PICKUP" ? "Asked customer to pick up (₹0 fee)." : "Order accepted.")
                    } catch { session.toast(friendlyError(error)) }
                }
            }, onReject: { let target = o; smartAcceptFor = nil; rejectFor = target })
        }
        .sheet(item: $assignFor) { o in
            AssignAdminSheet(admins: admins, currentId: o.assignedTo, busy: resBusy) { a in
                resBusy = true
                Task {
                    defer { resBusy = false }
                    do {
                        try await Backend.shared.assignOrderHandler(orderId: o.id, memberId: a.profileId)
                        assignFor = nil; commerce.ordersFor(listingId)
                        session.toast("Assigned to \(a.name) and sent alert.")
                    } catch { session.toast(friendlyError(error)) }
                }
            }
        }
        .sheet(item: $unavailableFor) { o in
            UnavailableItemsSheet(order: o, busy: resBusy) { ids, note in
                resBusy = true
                Task {
                    defer { resBusy = false }
                    do {
                        try await Backend.shared.proposeOrderItemChange(orderId: o.id, unavailableIds: ids, note: note)
                        unavailableFor = nil; commerce.ordersFor(listingId)
                        session.toast("Sent stock update to customer.")
                    } catch { session.toast(friendlyError(error)) }
                }
            }
        }
        .sheet(item: $pinFor) { o in
            SelfDeliveryPinSheet(busy: resBusy) { pin in
                resBusy = true
                Task {
                    defer { resBusy = false }
                    do {
                        try await Backend.shared.completeSelfDelivery(orderId: o.id, pin: pin)
                        pinFor = nil; commerce.ordersFor(listingId)
                        session.toast("Delivery completed!")
                    } catch { session.toast(friendlyError(error)) }
                }
            }
        }
        .sheet(item: $menuFor) { o in vendorOrderActionsSheet(o) }
        .sheet(item: $choosing) { c in
            RiderSheet(riders: commerce.riders[listingId] ?? [], preselect: UserDefaults.standard.string(forKey: "lastRider.\(listingId)"), accept: c.accept,
                       busy: commerce.isActing(c.order.id), onDismiss: { choosing = nil }) { r in
                UserDefaults.standard.set(r.profileId, forKey: "lastRider.\(listingId)")
                if c.accept { commerce.respondOrder(c.order.id, accept: true, rider: r) { choosing = nil } }
                else { commerce.reassignDelivery(c.order.id, rider: r) { choosing = nil } }
            }
        }
        .onAppear { seenTick = commerce.newOrderTick; commerce.ordersFor(listingId) }
        .onDisappear { commerce.stopOrders() }
        .task(id: listingId) {
            await commerce.titlesFor([listingId])
            if let list = try? await Backend.shared.teamAdmins(listingId: listingId) { admins = list }
        }
        .task(id: "supply-\(listingId)") {
            while !Task.isCancelled {
                if let s = try? await Backend.shared.nearbyDeliverySupply(listingId: listingId) { supply = s }
                try? await Task.sleep(nanoseconds: 30_000_000_000)
            }
        }
        // Buyers pay by UPI to the owner's payment QR; tell the owner when there isn't one.
        .task(id: listingId) { if session.dispatch.enabled && !session.dispatch.paymentLinkLoaded { session.dispatch.refreshPaymentLink() } }
        // The clock for the countdowns, plus a 30-second reload in case the live feed drops.
        .task(id: listingId) {
            var n = 0
            while !Task.isCancelled {
                now = Int64(Date().timeIntervalSince1970 * 1000)
                n += 1
                if n % 30 == 0 { commerce.ordersFor(listingId) }
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
        }
        // Sound and buzz when a new PLACED order arrives while this screen is open (not for the first load).
        .onChange(of: commerce.newOrderTick) { _, tick in
            guard tick != seenTick else { return }
            seenTick = tick; alertNewOrder()
            if filter != "New" { session.toast("New order for \(title).") }
        }
    }

    /// Admins can't add a payment QR for the owner, so only the owner is asked.
    @ViewBuilder private var paymentNotice: some View {
        let d: Dispatch = session.dispatch
        if d.enabled && d.paymentLinkLoaded && d.paymentLink == nil && isOwner {
            VStack(alignment: .leading, spacing: 0) {
                Notice("Customers can't pay these orders by UPI: you haven't added your UPI QR yet. Add it and their Pay button fills in your account and the amount.")
                SmallButton("Add payment QR") { router.push(.paymentQr) }.fixedSize().padding(.top, 8)
            }.padding(.horizontal, Gutter).padding(.vertical, 4)
        }
    }
    /// True when I own this listing (admins and staff do not).
    private var isOwner: Bool { session.listings.listing(listingId).map { $0.ownerId == session.me?.id } ?? false }

    private var emptyState: some View {
        VStack(spacing: 0) {
            Avatar(systemImage: filter == "New" ? "bell" : "shippingbox.fill", size: 72)
            Text(filter == "New" ? "No new orders" : filter == "Active" ? "Nothing in progress" : "No finished orders yet").bucks(.titleLarge).foregroundStyle(BucksColor.onSurface).padding(.top, 16)
            Muted(filter == "New" ? "Keep this screen open while the shop is online: new orders ring here. Local orders must be accepted within 5 minutes, shipped orders within 24 hours."
                  : filter == "Active" ? "Accepted orders stay here until they're delivered or collected." : "Delivered, rejected and cancelled orders are kept here.", align: .center).padding(.top, 6)
        }.frame(maxWidth: .infinity).padding(Gutter).padding(.top, 40)
    }

    // MARK: card

    private func card(_ o: CloudOrderRow) -> some View {
        let buyer = commerce.nameOf(o.buyerId)
        let busy = commerce.isActing(o.id)
        return BucksCard(onTap: { router.push(.order(o.id)) }) {
            HStack(spacing: 0) {
                Avatar(initials: initials(buyer.isEmpty ? "?" : buyer), size: 40, photoUrl: session.social.photoOf(o.buyerId))
                VStack(alignment: .leading, spacing: 0) {
                    Text(buyer).bucks(.titleMedium).foregroundStyle(BucksColor.onSurface)
                    Muted("\(orderAgo(o.createdAt)) · \(shortOrderId(o.id))")
                }.frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 10)
                if o.status == "PLACED" {
                    let left = epochMillis(o.acceptBy) - now
                    if left <= 0 { PillBad("Time's up") }
                    else { Pill("Accept in \(left > 3_600_000 ? "\(left / 3_600_000)h \(left / 60_000 % 60)m" : mmss(left))", bg: left < 60_000 ? BucksColor.badTint : BucksColor.warnTint, fg: left < 60_000 ? BucksColor.bad : BucksColor.warn) }
                } else { OrderStatusPill(o.status, o.deliveryMode) }
            }
            Text(orderLinesSummary(o.lines)).bucks(.bodyMedium).foregroundStyle(BucksColor.onSurface).padding(.top, 10)
            // What the customer pays the shop: a Bucks rider's fee goes to the rider, a store rider's fee comes to the shop.
            HStack(spacing: 0) {
                Text(rupees(o.toShop)).bucks(.titleMedium).foregroundStyle(BucksColor.onSurface)
                if o.deliveryMode != "PICKUP" && o.feePaidBy == "VENDOR" { Muted("  + \(rupees(o.deliveryFee)) driver fee paid by you") }
                else if o.deliveryMode == "STORE_RIDER" && o.deliveryFee > 0 { Muted("  incl. \(rupees(o.deliveryFee)) delivery") }
                Spacer(minLength: 8)
                PillGrey(paymentLabel(o.payment))
            }.padding(.top, 6)
            HStack(spacing: 0) {
                Image(systemName: o.deliveryMode == "SHIP" ? "truck.box.fill" : o.deliveryMode == "PICKUP" ? "figure.walk" : o.deliveryMode == "STORE_RIDER" ? "storefront.fill" : o.deliveryMode == "SELF_DELIVERY" ? "shippingbox.fill" : "bicycle")
                    .font(.system(size: 14)).foregroundStyle(BucksColor.onSurfaceVariant)
                Muted(" \(deliveryModeLabel(o.deliveryMode))" + (o.deliveryMode != "PICKUP" && !o.dropLabel.trimmingCharacters(in: .whitespaces).isEmpty ? " · \(o.dropLabel)" : "")
                      + (o.shipped && !o.carrier.isEmpty ? " · \(o.carrier)" + (o.trackingNo.isEmpty ? "" : " \(o.trackingNo)") : ""), maxLines: 1)
            }.padding(.top, 6)
            if !o.locationNote.isEmpty { Muted("Landmark: \(o.locationNote)", maxLines: 2).padding(.top, 4) }
            if let flag = o.issueFlag, !flag.isEmpty { IssueFlagBanner(issueFlag: flag, issueNote: o.issueNote).padding(.top, 8) }
            if o.shipped && o.status == "ACCEPTED", let acc = o.acceptedAt, (now - epochMillis(acc)) > 48 * 3_600_000 {
                Notice("Shipping overdue (> 48h). Add tracking or call the customer.").padding(.top, 8)
            }
            let d = commerce.deliveries[o.id]
            actions(o, d, busy || resBusy)
            let payRider = o.deliveryMode == "MARKETPLACE" && o.feePaidBy == "VENDOR" ? " Free delivery: pay the driver \(rupees(o.deliveryFee)) when they collect it." : ""
            if o.shipped && o.status == "ACCEPTED" { Muted("Pack it, then tap Mark shipped with the carrier and tracking number.").padding(.top, 8) }
            if ["FINDING_RIDER", "ACCEPTED", "READY", "PICKED_UP"].contains(o.status) && !["PICKUP", "SHIP", "SELF_DELIVERY"].contains(o.deliveryMode) {
                deliveryLine(d).padding(.top, 10)
                if o.status != "PICKED_UP" && !payRider.isEmpty { Muted(payRider.trimmingCharacters(in: .whitespaces)).padding(.top, 6) }
            }
        }
    }

    @ViewBuilder private func actions(_ o: CloudOrderRow, _ d: OrderDelivery?, _ busy: Bool) -> some View {
        let assignedName = admins.first { $0.profileId == o.assignedTo }?.name
        VStack(alignment: .leading, spacing: 6) {
            if let assignedName { Muted("Assigned to \(assignedName)", maxLines: 1) }
            switch o.status {
            case "PLACED":
                let primary = OrderUiState.primaryVendorAction(status: o.status, deliveryMode: o.deliveryMode, shipped: o.shipped, deliveryStatus: d?.status)
                let byRider = primary == .acceptSmart
                HStack(spacing: 8) {
                    SmallButton(busy ? "Working…" : byRider ? "Accept / Deliver" : "Accept", enabled: !busy) {
                        if byRider { smartAcceptFor = o } else { commerce.respondOrder(o.id, accept: true) }
                    }.frame(maxWidth: .infinity)
                    SmallButton("Reject", tonal: true, enabled: !busy) { rejectFor = o }.frame(maxWidth: .infinity)
                    moreButton(o, busy: busy)
                }.padding(.top, 12)
            case "FINDING_RIDER", "ACCEPTED", "READY", "PICKED_UP", "SHIPPED":
                let primary = OrderUiState.primaryVendorAction(status: o.status, deliveryMode: o.deliveryMode, shipped: o.shipped, deliveryStatus: d?.status)
                HStack(spacing: 8) {
                    SmallButton("Call customer", tonal: true) { call(o) }.frame(maxWidth: .infinity)
                    switch primary {
                    case .ringAgain: SmallButton(busy ? "Working…" : "Ring again", enabled: !busy) { commerce.reassignDelivery(o.id, rider: nil) }.frame(maxWidth: .infinity)
                    case .markShipped: SmallButton(busy ? "Working…" : "Mark shipped", enabled: !busy) { shipFor = o }.frame(maxWidth: .infinity)
                    case .markDelivered: SmallButton(busy ? "Working…" : "Mark delivered", enabled: !busy) { commerce.markDelivered(o.id) }.frame(maxWidth: .infinity)
                    case .enterSelfDeliveryPin: SmallButton(busy ? "Working…" : "Enter PIN", enabled: !busy) { pinFor = o }.frame(maxWidth: .infinity)
                    case .markReadyPickup: SmallButton(busy ? "Working…" : "Ready to collect", enabled: !busy) { commerce.updateOrderStatus(o.id, status: "READY") }.frame(maxWidth: .infinity)
                    case .markPacked: SmallButton(busy ? "Working…" : "Packed", enabled: !busy) { commerce.updateOrderStatus(o.id, status: "READY") }.frame(maxWidth: .infinity)
                    case .markCollected: SmallButton(busy ? "Working…" : "Collected", enabled: !busy) { commerce.updateOrderStatus(o.id, status: "DELIVERED") }.frame(maxWidth: .infinity)
                    default: EmptyView()
                    }
                    moreButton(o, busy: busy)
                }.padding(.top, 12)
            default: EmptyView()
            }
        }
    }

    private func moreButton(_ o: CloudOrderRow, busy: Bool) -> some View {
        Button { menuFor = o } label: {
            Image(systemName: "ellipsis").font(.system(size: 18, weight: .semibold)).foregroundStyle(BucksColor.onSurface)
                .frame(width: 44, height: 44)
                .background(Circle().fill(BucksColor.surfaceContainerHigh))
                .contentShape(Circle())
        }.buttonStyle(.plain).disabled(busy).accessibilityLabel("More order actions")
    }

    /// Compact delivery status line (actions live on the card primary button or inside the ••• menu).
    @ViewBuilder private func deliveryLine(_ d: OrderDelivery?) -> some View {
        let rider = d?.riderName.flatMap { $0.split(separator: " ").first.map(String.init) } ?? "The driver"
        let (icon, text): (String, String) = switch d?.status {
        case nil: ("hourglass", "Finding a driver…")
        case "SEARCHING": ("bell.badge.fill", d?.exclusiveUntil != nil ? "Ringing your driver first…" : d?.onlyStoreRiders == true ? "Ringing your drivers…" : "Ringing drivers nearby…")
        case "NO_DRIVER": ("exclamationmark.circle", "No driver took it.")
        case "MATCHED": ("bicycle", d?.vehiclePlate.map { "\(rider) is coming to collect it · \($0)" } ?? "\(rider) is coming to collect it")
        case "ARRIVED": ("storefront.fill", "\(rider) is at the shop")
        case "IN_PROGRESS": ("box.truck.fill", "\(rider) is taking it to the customer")
        case "COMPLETED": ("checkmark", "Delivered")
        default: ("info.circle", "Delivery: \(d?.status.lowercased() ?? "")")
        }
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: icon).font(.system(size: 15)).foregroundStyle(d?.status == "NO_DRIVER" ? BucksColor.bad : BucksColor.primary)
                Text(text).bucks(.bodyMedium).foregroundStyle(BucksColor.onSurface).frame(maxWidth: .infinity, alignment: .leading)
            }
            // The pickup PIN goes with the parcel: the rider enters it when they collect.
            if let d, ["MATCHED", "ARRIVED"].contains(d.status), let pin = d.pin, !pin.isEmpty { Muted("Hand it over with pickup PIN \(pin)").padding(.top, 4) }
        }
    }

    private func vendorOrderActionsSheet(_ o: CloudOrderRow) -> some View {
        let d = commerce.deliveries[o.id]
        let hasRiders = !(commerce.riders[listingId] ?? []).isEmpty
        let byRider = !["PICKUP", "SHIP"].contains(o.deliveryMode)
        let assignedName = admins.first { $0.profileId == o.assignedTo }?.name
        var actions: [BucksSheetAction] = []
        if o.status == "PLACED" && byRider && hasRiders {
            actions.append(BucksSheetAction(id: "send_accept", title: "Accept & send my driver", systemImage: "bicycle") { choosing = RiderChoice(order: o, accept: true) })
        }
        if OrderUiState.canAssignOrFlagStock(status: o.status) && !admins.isEmpty {
            actions.append(BucksSheetAction(id: "assign", title: assignedName.map { "Assigned: \($0) (change)" } ?? "Assign to team member", systemImage: "person.badge.plus") { assignFor = o })
        }
        if OrderUiState.canAssignOrFlagStock(status: o.status) {
            actions.append(BucksSheetAction(id: "stock", title: "Item out of stock?", systemImage: "shippingbox") { unavailableFor = o })
        }
        if let d, d.waiting {
            actions.append(BucksSheetAction(id: "ring", title: "Ring riders again", systemImage: "bell.badge") { commerce.reassignDelivery(o.id, rider: nil) })
            if hasRiders { actions.append(BucksSheetAction(id: "send", title: "Send my driver", systemImage: "bicycle") { choosing = RiderChoice(order: o, accept: false) }) }
        }
        if let d, !d.waiting, let p = d.riderPhone {
            let rName = d.riderName.flatMap { $0.split(separator: " ").first.map(String.init) } ?? "driver"
            actions.append(BucksSheetAction(id: "call_rider", title: "Call \(rName)", systemImage: "phone") { dial(p) })
        }
        actions.append(BucksSheetAction(id: "open", title: "Open order details", systemImage: "arrow.up.right.square") { router.push(.order(o.id)) })
        return BucksActionSheet(title: "Order \(shortOrderId(o.id)) options", actions: actions)
    }

    private func call(_ o: CloudOrderRow) {
        Task {
            let phone = (try? await commerce.contactFor(o.id))?.phone ?? ""
            if phone.trimmingCharacters(in: .whitespaces).isEmpty { session.toast("This customer hasn't shared a phone number.") } else { dial(phone) }
        }
    }
}

/// An order and whether the rider is chosen to accept it with (true) or to send while nobody has the delivery (false).
private struct RiderChoice: Identifiable { let order: CloudOrderRow; let accept: Bool; var id: String { order.id + (accept ? ":a" : ":s") } }

/// The shop's riders, online first, the last one used preselected; one tap on Send confirms.
private struct RiderSheet: View {
    let riders: [StoreRiderRow]
    let preselect: String?
    let accept: Bool
    let busy: Bool
    let onDismiss: () -> Void
    let onPick: (StoreRiderRow) -> Void
    @State private var picked: StoreRiderRow?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text(accept ? "Accept and send your driver" : "Send your driver").bucks(.titleLarge).foregroundStyle(BucksColor.onSurface)
                Muted(accept ? "They get it alone for a minute. If they don't take it, Bucks rings your other drivers (or drivers nearby)."
                      : "They get it alone for a minute. If they don't take it, Bucks rings your other drivers.").padding(.top, 4).padding(.bottom, 8)
                if riders.isEmpty { Muted("You have no store drivers yet. Add one under Team.") }
                ForEach(riders, id: \.profileId) { r in
                    Button { picked = r } label: {
                        HStack(spacing: 10) {
                            Image(systemName: picked?.profileId == r.profileId ? "largecircle.fill.circle" : "circle").font(.system(size: 20)).foregroundStyle(BucksColor.primary)
                            Avatar(initials: initials(r.name), size: 36)
                            VStack(alignment: .leading, spacing: 0) {
                                Text(r.name).bucks(.bodyLarge).foregroundStyle(BucksColor.onSurface)
                                Muted(r.online ? "Online now" : !r.hasBike ? "No approved bike yet. Can't take deliveries." : "Offline. Rung when they come online.")
                            }.frame(maxWidth: .infinity, alignment: .leading)
                            Circle().fill(r.online ? BucksColor.good : BucksColor.outline).frame(width: 10, height: 10)
                        }.padding(.vertical, 8).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
                let first = picked.map { String($0.name.split(separator: " ").first ?? Substring($0.name)) }
                PrimaryButton(busy ? "Working…" : first.map { accept ? "Accept and send \($0)" : "Send \($0)" } ?? "Choose a driver", enabled: !busy && picked != nil) {
                    if let picked { onPick(picked) }
                }.padding(.top, 14)
            }.padding(Gutter).padding(.bottom, 24)
        }
        .background(BucksColor.surface.ignoresSafeArea())
        .presentationDetents([.medium, .large])
        .onAppear { picked = riders.first { $0.profileId == preselect } ?? riders.first(where: \.online) ?? riders.first }
    }
}
