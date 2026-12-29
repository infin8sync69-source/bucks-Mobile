import SwiftUI
import BucksCore

/// The order page. For the buyer: lines and totals, a status timeline, pay the shop by UPI, call the shop, track the delivery,
/// cancel while the shop hasn't answered. For the shop owner or an admin opening it from the inbox (the viewer is not the buyer):
/// the same order in the shop's words, with accept / reject / packed / collected, "Call <customer>" and cancel for an accepted
/// order no rider has taken. Follows the row live and also polls every 10 seconds; a failed load keeps retrying.
struct CloudOrderScreen: View {
    let id: String
    @Environment(AppSession.self) private var session
    @Environment(Router.self) private var router
    @State private var missing = false
    /// The last load threw (no signal, timeout, token refresh) and nothing is cached yet: not the same as "no such order".
    @State private var loadFailed = false
    @State private var attempt = 0
    @State private var task: TaskRow?
    @State private var contact: OrderContactRow?
    @State private var confirmCancel = false
    @State private var confirmReject = false
    @State private var showShip = false
    @State private var selfPin: String?
    @State private var returnPin: String?
    @State private var proofURL: URL?
    @State private var showNoteEdit = false
    @State private var showIssue = false
    @State private var showResolveIssue = false
    @State private var showSmartAccept = false
    @State private var showAssign = false
    @State private var showUnavailable = false
    @State private var showPinEntry = false
    @State private var showMore = false
    @State private var showClaimPay = false
    @State private var payRefInput = ""
    @State private var supply: DeliverySupply?
    @State private var admins: [TeamAdmin] = []
    @State private var resBusy = false
    @State private var autoQuote: AutoDeliveryQuote?

    init(id: String) { self.id = id }

    private var commerce: CommerceStore { session.commerce }
    private var o: CloudOrderRow? { commerce.orders[id] }

    var body: some View {
        ContentColumn {
            VStack(spacing: 0) {
                BucksTopBar(title: "Order", onBack: { router.pop() })
                if missing {
                    message("This order isn't here", "It may belong to another account. Your orders are under Account > Activity.", button: "Go back") { router.pop() }
                } else if o == nil && loadFailed {
                    message("Couldn't load this order", "Check your connection. We'll keep trying every few seconds.", button: "Try again") { loadFailed = false; attempt += 1 }
                } else if let o {
                    content(o)
                } else {
                    BucksLoader().frame(maxWidth: .infinity).padding(.top, 80)
                }
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .bucksBackground().bucksHideNavigationBar()
        .task(id: "\(id)#\(attempt)") { await poll() }
        .task(id: id) { for await row in Backend.shared.liveOrder(orderId: id) { commerce.receive(row) } }
        .bucksConfirm(isPresented: $confirmCancel, title: "Cancel this order?", message: cancelMessage, confirmTitle: "Cancel order", cancelTitle: "Keep it", destructive: true) {
            if shopSide { commerce.updateOrderStatus(id, status: "CANCELLED") } else { commerce.cancelOrder(id) }
        }
        .bucksConfirm(isPresented: $confirmReject, title: "Reject this order?", message: "The customer will be told the shop couldn't take it. Rejecting often lowers how high the shop shows in search.",
                      confirmTitle: "Reject", cancelTitle: "Keep it", destructive: true) { commerce.respondOrder(id, accept: false) }
        .sheet(isPresented: $showShip) { ShipSheet { c, t, u in showShip = false; commerce.shipOrder(id, carrier: c, tracking: t, url: u) } }
        .sheet(isPresented: $showNoteEdit) {
            LocationNoteSheet(initial: o?.locationNote ?? "", busy: resBusy) { note in
                resBusy = true
                Task {
                    defer { resBusy = false }
                    do { try await Backend.shared.confirmLocationNote(targetType: "ORDER", targetId: id, note: note); showNoteEdit = false; _ = try? await commerce.order(id); session.toast("Directions saved.") }
                    catch { session.toast(friendlyError(error)) }
                }
            }
        }
        .sheet(isPresented: $showIssue) {
            ReportIssueSheet(busy: resBusy) { issue, note in
                resBusy = true
                Task {
                    defer { resBusy = false }
                    do { try await Backend.shared.reportOrderIssue(orderId: id, issue: issue, note: note); showIssue = false; _ = try? await commerce.order(id); session.toast("Issue reported — the other side was alerted.") }
                    catch { session.toast(friendlyError(error)) }
                }
            }
        }
        .sheet(isPresented: $showResolveIssue) {
            ResolveIssueSheet(busy: resBusy) { note in
                resBusy = true
                Task {
                    defer { resBusy = false }
                    do {
                        try await Backend.shared.resolveOrderIssue(orderId: id, note: note)
                        showResolveIssue = false
                        _ = try? await commerce.order(id)
                        session.toast("Order issue marked resolved.")
                    } catch {
                        session.toast(friendlyError(error))
                    }
                }
            }
        }
        .sheet(isPresented: $showSmartAccept) {
            SmartAcceptSheet(supply: supply, busy: resBusy, onChoice: { mode in
                resBusy = true
                Task {
                    defer { resBusy = false }
                    do { try await Backend.shared.acceptOrderSmart(orderId: id, mode: mode, riderId: nil); showSmartAccept = false; _ = try? await commerce.order(id); session.toast("Order updated.") }
                    catch { session.toast(friendlyError(error)) }
                }
            }, onReject: { showSmartAccept = false; confirmReject = true })
        }
        .sheet(isPresented: $showAssign) {
            AssignAdminSheet(admins: admins, currentId: o?.assignedTo, busy: resBusy) { a in
                resBusy = true
                Task {
                    defer { resBusy = false }
                    do { try await Backend.shared.assignOrderHandler(orderId: id, memberId: a.profileId); showAssign = false; _ = try? await commerce.order(id); session.toast("Assigned to \(a.name).") }
                    catch { session.toast(friendlyError(error)) }
                }
            }
        }
        .sheet(isPresented: $showUnavailable) {
            if let o {
                UnavailableItemsSheet(order: o, busy: resBusy) { ids, note in
                    resBusy = true
                    Task {
                        defer { resBusy = false }
                        do { try await Backend.shared.proposeOrderItemChange(orderId: id, unavailableIds: ids, note: note); showUnavailable = false; _ = try? await commerce.order(id); session.toast("Sent stock update to customer.") }
                        catch { session.toast(friendlyError(error)) }
                    }
                }
            }
        }
        .sheet(isPresented: $showPinEntry) {
            SelfDeliveryPinSheet(busy: resBusy) { pin in
                resBusy = true
                Task {
                    defer { resBusy = false }
                    do { try await Backend.shared.completeSelfDelivery(orderId: id, pin: pin); showPinEntry = false; _ = try? await commerce.order(id); session.toast("Delivery completed!") }
                    catch { session.toast(friendlyError(error)) }
                }
            }
        }
        .sheet(isPresented: $showMore) {
            if let o { orderOptionsSheet(o) }
        }
    }

    private func orderOptionsSheet(_ o: CloudOrderRow) -> some View {
        var actions: [BucksSheetAction] = []
        if shopSide && OrderUiState.canAssignOrFlagStock(status: o.status) && !admins.isEmpty {
            actions.append(BucksSheetAction(id: "assign", title: "Assign admin", systemImage: "person.badge.plus") { showAssign = true })
        }
        if shopSide && OrderUiState.canAssignOrFlagStock(status: o.status) {
            actions.append(BucksSheetAction(id: "stock", title: "Item out of stock?", systemImage: "shippingbox") { showUnavailable = true })
        }
        actions.append(BucksSheetAction(id: "issue", title: "Report an issue", systemImage: "exclamationmark.triangle") { showIssue = true })
        let canCancel = (!shopSide && OrderUiState.canBuyerCancel(status: o.status)) || (shopSide && OrderUiState.canVendorCancel(status: o.status))
        if canCancel {
            actions.append(BucksSheetAction(id: "cancel", title: "Cancel order", systemImage: "xmark.circle", destructive: true) { confirmCancel = true })
        }
        return BucksActionSheet(title: shopSide ? "Order options" : "Need help?", actions: actions)
    }

    // MARK: loading

    /// First load, then a 10-second poll: status, the delivery task once accepted, and contact details while live.
    private func poll() async {
        while !Task.isCancelled {
            var row: CloudOrderRow?
            var failed = false
            do { row = try await commerce.order(id) } catch is CancellationError { return } catch { failed = true }
            // Only a query that worked and found no row means the order is not ours; a failure is retried on the next round.
            if !failed && row == nil && commerce.orders[id] == nil { missing = true; return }
            loadFailed = failed && commerce.orders[id] == nil
            if let cur = row ?? commerce.orders[id] {
                let mine = cur.buyerId == session.me?.id
                if mine && !["PICKUP", "SHIP", "SELF_DELIVERY"].contains(cur.deliveryMode) && ["FINDING_RIDER", "ACCEPTED", "READY", "PICKED_UP", "DELIVERED"].contains(cur.status) && task?.status != "COMPLETED" {
                    if let t = try? await commerce.taskForOrder(id) { task = t }
                }
                if mine && cur.deliveryMode == "MARKETPLACE" && !cur.allowAutoDelivery && ["FINDING_RIDER", "ACCEPTED", "READY"].contains(cur.status) && ["SEARCHING", "NO_DRIVER"].contains(task?.status ?? "") {
                    autoQuote = await Backend.shared.autoDeliveryQuote(orderId: id)
                } else {
                    autoQuote = nil
                }
                if mine && cur.deliveryMode == "SELF_DELIVERY" && ["ACCEPTED", "READY", "PICKED_UP"].contains(cur.status) && selfPin == nil {
                    selfPin = await Backend.shared.myDeliveryPin(orderId: id)
                }
                if !mine && cur.status == "DELIVERY_FAILED" && cur.returnStatus == "RETURNING" && returnPin == nil {
                    returnPin = await Backend.shared.myOrderReturnPin(orderId: id)
                }
                if let path = cur.proofPhotoUrl, !path.isEmpty, proofURL == nil {
                    proofURL = try? await Backend.shared.signedURL(bucket: "delivery-proofs", path: path)
                }
                if !mine && cur.status == "PLACED" && supply == nil {
                    supply = (try? await Backend.shared.nearbyDeliverySupply(listingId: cur.listingId)) ?? nil
                }
                if !mine && admins.isEmpty {
                    admins = (try? await Backend.shared.teamAdmins(listingId: cur.listingId)) ?? []
                }
                if hasContact(cur), let c = try? await commerce.contactFor(id) { contact = c }
                if orderDone(cur.status) && (!hasContact(cur) || contact != nil) { return }
            }
            try? await Task.sleep(nanoseconds: 10_000_000_000)
        }
    }

    /// Contact details are shared while the order is live or delivered, and after the shop cancelled an accepted one (for a refund).
    private func hasContact(_ o: CloudOrderRow) -> Bool { orderLive(o.status) || o.status == "DELIVERED" || (o.status == "CANCELLED" && o.cancelledBy == "SHOP") }

    // MARK: states

    private func message(_ title: String, _ detail: String, button: String, action: @escaping () -> Void) -> some View {
        VStack(spacing: 0) {
            Text(title).bucks(.titleLarge).foregroundStyle(BucksColor.onSurface)
            Muted(detail, align: .center).padding(.top, 6)
            SmallButton(button, action: action).fixedSize().padding(.top, 18)
        }.frame(maxWidth: .infinity).padding(Gutter).padding(.top, 60)
    }

    /// The order as the shop sees it (nil for the buyer): decides which cancel the dialog runs.
    private var shopOrder: CloudOrderRow? { o.flatMap { $0.buyerId != session.me?.id ? $0 : nil } }
    private var shopSide: Bool { shopOrder != nil }
    private var cancelMessage: String {
        guard let s = shopOrder else { return "The shop hasn't accepted it yet, so nothing is charged. Once they accept, it can't be cancelled." }
        let refund = s.payment == "UPI" ? " If they already paid you by UPI, refund them." : ""
        if s.shipped { return "Use this when you can't fulfil the order. The customer is told it was cancelled and the stock goes back." + refund }
        if s.deliveryMode == "PICKUP" { return "Use this when the customer isn't coming to collect it. They'll be told it was cancelled." + refund }
        return "Use this when no driver has taken the delivery; once a driver has it, it can't be cancelled." + (s.payment == "UPI" ? " If the customer already paid you by UPI, refund them." : "")
    }

    private func content(_ o: CloudOrderRow) -> some View {
        let title = commerce.titleOf(o.listingId)
        let acting = commerce.isActing(o.id)
        // Anyone but the buyer who can read the order runs the shop (owner, admin); they get the shop's view.
        let vendor = o.buyerId != session.me?.id
        let name = commerce.nameOf(o.buyerId)
        let customer: String? = (name != "…" && !name.isEmpty) ? name : nil
        return ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Button { router.push(.listing(o.listingId)) } label: {
                    HStack(spacing: 0) {
                        Avatar(systemImage: "storefront.fill", tinted: false)
                        VStack(alignment: .leading, spacing: 0) {
                            Text(title).bucks(.titleLarge).foregroundStyle(BucksColor.onSurface)
                            Muted("Order \(shortOrderId(o.id)) · \(orderAgo(o.createdAt)) · \(deliveryModeLabel(o.deliveryMode))")
                        }.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 14)
                        Image(systemName: "chevron.right").foregroundStyle(BucksColor.onSurfaceVariant).accessibilityLabel("Open shop")
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain)
                if vendor {
                    HStack(spacing: 0) {
                        Image(systemName: "person.fill").font(.system(size: 14)).foregroundStyle(BucksColor.onSurfaceVariant)
                        Text(" For \(customer ?? "a customer")").bucks(.titleSmall).foregroundStyle(BucksColor.onSurface)
                    }.padding(.top, 12)
                }
                HStack(spacing: 8) {
                    OrderStatusPill(o.status, o.deliveryMode)
                    PillGrey(paymentLabel(o.payment))
                    if o.paymentState == "CONFIRMED" { BrandPill("Paid") }
                    else if o.paymentState == "CLAIMED" { PillGrey("Sent · verify") }
                    else if o.paymentState == "DISPUTED" { PillGrey("Not received") }
                }.padding(.top, 12)
                OrderStepStrip(status: o.status, mode: o.deliveryMode).padding(.top, 12)
                if let flag = o.issueFlag, !flag.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        IssueFlagBanner(issueFlag: flag, issueNote: o.issueNote)
                        if flag != "ITEM_UNAVAILABLE" {
                            SmallButton(resBusy ? "Updating…" : "Mark issue resolved", tonal: true, enabled: !resBusy) {
                                showResolveIssue = true
                            }
                        }
                    }.padding(.top, 10)
                } else if let actor = o.resolutionActor, !actor.isEmpty, (!o.issueNote.isEmpty || !["CANCELLED", "REJECTED", "DELIVERY_FAILED"].contains(o.status)) {
                    let who: String = switch actor {
                    case "SHOP": "by the shop"
                    case "BUYER": "by the buyer"
                    case "DRIVER": "by the driver"
                    case "SYSTEM": "automatically"
                    default: ""
                    }
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "checkmark.circle.fill").font(.system(size: 18)).foregroundStyle(BucksColor.good)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(who.isEmpty ? "Issue resolved" : "Issue resolved \(who)").font(.bucks(.titleSmall)).fontWeight(.bold).foregroundStyle(BucksColor.good)
                            if !o.issueNote.isEmpty { Text(o.issueNote).bucks(.bodySmall).foregroundStyle(BucksColor.onSurface) }
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(12)
                    .background(RoundedRectangle(cornerRadius: 14).fill(BucksColor.goodTint))
                    .padding(.top, 10)
                }
                if !vendor && o.deliveryMode == "SELF_DELIVERY" && ["ACCEPTED", "READY", "PICKED_UP"].contains(o.status), let pin = selfPin, !pin.isEmpty {
                    SelfDeliveryPinCard(pin: pin).padding(.top, 10)
                }
                if !vendor && o.pickupOfferedAt != nil && ["PLACED", "FINDING_RIDER", "ACCEPTED"].contains(o.status) {
                    PickupOfferBanner(busy: resBusy, onAccept: {
                        resBusy = true; Task { defer { resBusy = false }; do { _ = try await Backend.shared.respondPickupOffer(orderId: o.id, accept: true); _ = try? await commerce.order(id); session.toast("Switched to Pickup (₹0 fee).") } catch { session.toast(friendlyError(error)) } }
                    }, onDecline: {
                        resBusy = true; Task { defer { resBusy = false }; do { _ = try await Backend.shared.respondPickupOffer(orderId: o.id, accept: false); _ = try? await commerce.order(id); session.toast("Order cancelled free.") } catch { session.toast(friendlyError(error)) } }
                    }).padding(.top, 10)
                }
                if !vendor && ["PLACED", "FINDING_RIDER", "ACCEPTED"].contains(o.status), let offer = o.itemChange?.asItemChangeOffer() {
                    ItemChangeBanner(offer: offer, busy: resBusy, onAccept: {
                        resBusy = true; Task { defer { resBusy = false }; do { _ = try await Backend.shared.approveOrderItemChange(orderId: o.id, accept: true); _ = try? await commerce.order(id); session.toast("Updated order confirmed.") } catch { session.toast(friendlyError(error)) } }
                    }, onCancel: {
                        resBusy = true; Task { defer { resBusy = false }; do { _ = try await Backend.shared.approveOrderItemChange(orderId: o.id, accept: false); _ = try? await commerce.order(id); session.toast("Order cancelled free.") } catch { session.toast(friendlyError(error)) } }
                    }).padding(.top, 10)
                }
                buyerEscapeSection(o, vendor: vendor)

                BucksCard {
                    ForEach(Array(o.lines.enumerated()), id: \.offset) { _, l in OrderLineRow(line: l) }
                    OrderTotals(o: o, forShop: vendor)
                    if !["PICKUP", "SHIP"].contains(o.deliveryMode) && !o.dropLabel.trimmingCharacters(in: .whitespaces).isEmpty {
                        HStack(spacing: 0) {
                            Image(systemName: "mappin.circle.fill").font(.system(size: 14)).foregroundStyle(BucksColor.onSurfaceVariant)
                            Muted(" \(o.dropLabel)")
                        }.padding(.top, 10)
                    }
                }.padding(.top, 14)
                if o.deliveryMode != "PICKUP" {
                    LocationNoteCard(note: o.locationNote, canEdit: orderLive(o.status)) { showNoteEdit = true }.padding(.top, 12)
                }
                if !vendor && !["PICKUP", "SHIP"].contains(o.deliveryMode) && orderLive(o.status) {
                    dropPreferencesCard(o).padding(.top, 10)
                }
                if vendor && o.status == "DELIVERY_FAILED" && o.returnStatus == "RETURNING" {
                    returnToShopCard(o).padding(.top, 10)
                } else if o.status == "DELIVERY_FAILED" && o.returnStatus == "RETURNED" {
                    Notice("Parcel returned to shop and confirmed.").padding(.top, 10)
                }
                if !(o.proofPhotoUrl ?? "").isEmpty {
                    doorstepProofCard.padding(.top, 10)
                }
                ShipToCard(o: o).padding(.top, 12)
                ShipmentCard(o: o).padding(.top, 12)

                SectionTitle("Progress").padding(.top, 22).padding(.bottom, 10)
                OrderTimeline(status: o.status, mode: o.deliveryMode, task: task, forShop: vendor, cancelledBy: o.cancelledBy, carrier: o.carrier, ringWindowS: session.dispatch.ringWindowS)

                if !vendor { buyerActions(o, title) } else { vendorActions(o, acting); vendorPaymentCard(o) }
                if vendor && o.status == "DELIVERED" && Features.shared.isOn(.personTrust) { BuyerVoteCard(orderId: o.id).padding(.top, 14) }
                if hasContact(o) { callButton(vendor: vendor, title: title, customer: customer) }
                Button { showMore = true } label: {
                    Text(vendor ? "More order options" : "Need help?").bucks(.labelLarge).foregroundStyle(BucksColor.primary).frame(maxWidth: .infinity, minHeight: 48)
                }.buttonStyle(.plain).padding(.top, 6)
                Spacer().frame(height: 24)
            }.padding(Gutter)
        }
    }

    @ViewBuilder private func buyerActions(_ o: CloudOrderRow, _ title: String) -> some View {
        // The shop is paid for what it sells (and its own rider's fee); a Bucks rider's fee goes to the rider at the door.
        let payable = o.payment == "UPI" && ["ACCEPTED", "READY", "PICKED_UP", "SHIPPED", "DELIVERED"].contains(o.status)
        let riderNote = o.feeAtDoor > 0 ? " The driver's \(rupees(o.feeAtDoor)) fee is paid to the driver at the door, not here." : ""
        if payable {
            let upi = contact?.upiUri
            PrimaryButton("Pay \(rupees(o.toShop)) by UPI", enabled: upi != nil) {
                guard let upi else { return }
                openUpi(upiPayLink(base: upi, amountRupees: o.toShop, note: "Bucks order \(shortOrderId(o.id))")) { ok in
                    if !ok { session.toast("No UPI app found on this phone. Pay the shop directly.") }
                }
            }.padding(.top, 18)
            Muted(upi != nil ? "Opens your UPI app with \(title)'s QR and the amount filled in.\(riderNote)"
                  : contact == nil ? "Getting the shop's payment details…"
                  : "\(title) hasn't added a UPI QR yet. Pay them directly when you receive the order.\(riderNote)", align: .center)
                .frame(maxWidth: .infinity).padding(.top, 6)
            if o.paymentState == "CONFIRMED" {
                Notice("Payment confirmed by \(title).").padding(.top, 10)
            } else if o.paymentState == "CLAIMED" {
                let refNote = (o.paymentRef ?? "").isEmpty ? "" : " (Ref: \(o.paymentRef ?? ""))"
                Notice("Payment marked sent\(refNote) — waiting for \(title) to confirm.").padding(.top, 10)
            } else if o.paymentState == "DISPUTED" {
                Notice("\(title) hasn't received payment yet. Check your UPI app or call the shop.").padding(.top, 10)
            }
            if o.paymentState != "CONFIRMED" {
                SmallButton(resBusy ? "Updating…" : (o.paymentState == "CLAIMED" ? "Update payment reference" : "I've paid"), tonal: true, enabled: !resBusy) {
                    payRefInput = o.paymentRef ?? ""
                    showClaimPay = true
                }
                .frame(maxWidth: .infinity).padding(.top, 8)
                .alert("Confirm payment sent", isPresented: $showClaimPay) {
                    TextField("Reference / UTR (optional)", text: $payRefInput)
                    Button("Mark as paid") {
                        guard !resBusy else { return }
                        resBusy = true
                        Task {
                            defer { resBusy = false }
                            do {
                                _ = try await Backend.shared.buyerClaimPayment(o.id, ref: String(payRefInput.prefix(64)))
                                _ = try? await commerce.order(id)
                                session.toast("Shop alerted to confirm payment.")
                            } catch { session.toast(friendlyError(error)) }
                        }
                    }
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text("Add your UPI transaction reference so the shop can verify quickly (optional).")
                }
            }
        } else if o.payment == "UPI" && o.status == "PLACED" {
            Muted("You can pay by UPI once \(title) accepts.\(riderNote)", align: .center).frame(maxWidth: .infinity).padding(.top, 18)
        } else if o.payment == "COD" && orderLive(o.status) {
            Notice("Keep \(rupees(o.total)) in cash ready for the store's driver.").padding(.top, 18)
        }
        if o.shipped && o.status == "SHIPPED" { PrimaryButton("I received it") { commerce.markDelivered(o.id) }.padding(.top, 10) }
        if orderDone(o.status) && !o.lines.isEmpty {
            TintButton("Order again") {
                commerce.reorder(o) { _ in router.push(.cart) }
            }.padding(.top, 10)
        }
        if let t = task, t.status != "COMPLETED", t.status != "PAID", t.status != "CANCELLED" {
            TintButton("Track delivery") { router.push(.deliveryTrack(t.id)) }.padding(.top, 10)
        }
    }

    @ViewBuilder private func buyerEscapeSection(_ o: CloudOrderRow, vendor: Bool) -> some View {
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        let placedAgeS = (nowMs - epochMillis(o.createdAt)) / 1000
        let taskWaitS = task.map { (nowMs - epochMillis($0.statusAt.isEmpty ? $0.createdAt : $0.statusAt)) / 1000 } ?? 0
        let shipAgeS = o.acceptedAt.map { (nowMs - epochMillis($0)) / 1000 } ?? 0
        let canEscape = !vendor && (
            (o.status == "PLACED" && placedAgeS >= 180) ||
            o.status == "FINDING_RIDER" ||
            (["ACCEPTED", "READY"].contains(o.status) && task.map { ["NO_DRIVER", "SEARCHING"].contains($0.status) } == true && taskWaitS >= 90) ||
            (o.deliveryMode == "SHIP" && o.status == "ACCEPTED" && shipAgeS >= 48 * 3600)
        )
        let canAutoOffer = !vendor && o.deliveryMode == "MARKETPLACE" && ["FINDING_RIDER", "ACCEPTED", "READY"].contains(o.status) && task.map { ["SEARCHING", "NO_DRIVER"].contains($0.status) } == true
        if canAutoOffer && o.allowAutoDelivery {
            Muted("Auto delivery approved — ringing nearby autos alongside bikes.").padding(.top, 10)
        } else if canAutoOffer, let q = autoQuote, q.autoFee > 0, q.autosOnline > 0 {
            let totalQty = o.lines.reduce(0) { $0 + $1.qty }
            let isLarge = q.autoSuggestReason == "LARGE_ORDER" || totalQty >= 8 || o.subtotal >= 1500
            let cardTitle = isLarge ? "Large order — optional Auto delivery" : "No bike rider nearby — voluntary Auto delivery"
            BucksCard {
                Text(cardTitle).bucks(.titleSmall).foregroundStyle(BucksColor.onSurface)
                Muted("Upfront price: ₹\(q.autoFee) (\(q.extraFee > 0 ? "+₹\(q.extraFee) vs bike ₹\(q.bikeFee)" : "same as bike")) · \(q.distanceKm) km · \(q.autosOnline) auto\(q.autosOnline == 1 ? "" : "s") online. Bikes stay first priority; we only switch if you approve.")
                    .padding(.top, 4)
                SmallButton(resBusy ? "Updating…" : "Approve Auto delivery · ₹\(q.autoFee)") {
                    guard !resBusy else { return }
                    resBusy = true
                    Task {
                        defer { resBusy = false }
                        do {
                            try await Backend.shared.buyerChooseAutoDelivery(orderId: o.id)
                            autoQuote = nil
                            _ = try? await commerce.order(id)
                            if let t = try? await commerce.taskForOrder(id) { task = t }
                            session.toast("Auto delivery approved at ₹\(q.autoFee) — ringing nearby autos!")
                        } catch {
                            session.toast(friendlyError(error))
                        }
                    }
                }
                .padding(.top, 10)
            }
            .padding(.top, 10)
        }
        if canEscape {
            let canBoost = task.map { ["SEARCHING", "NO_DRIVER"].contains($0.status) } == true
            let canPickup = ["MARKETPLACE", "STORE_RIDER", "SELF_DELIVERY"].contains(o.deliveryMode)
            BuyerEscapePanel(
                canBoost: canBoost, canPickup: canPickup, boostTotal: o.boostFee, busy: resBusy,
                onBoost: { amt in
                    resBusy = true
                    Task { defer { resBusy = false }; do { _ = try await Backend.shared.buyerEscapeOrder(orderId: o.id, action: "BOOST", boost: amt); _ = try? await commerce.order(id); if let t = try? await commerce.taskForOrder(id) { task = t }; session.toast("Added +₹\(amt) — ringing riders again!") } catch { session.toast(friendlyError(error)) } }
                },
                onPickup: {
                    resBusy = true
                    Task { defer { resBusy = false }; do { _ = try await Backend.shared.buyerEscapeOrder(orderId: o.id, action: "PICKUP", boost: 0); _ = try? await commerce.order(id); session.toast("Switched to Pickup (₹0 fee).") } catch { session.toast(friendlyError(error)) } }
                },
                onCancel: {
                    resBusy = true
                    Task { defer { resBusy = false }; do { _ = try await Backend.shared.buyerEscapeOrder(orderId: o.id, action: "CANCEL", boost: 0); _ = try? await commerce.order(id); session.toast("Order cancelled free.") } catch { session.toast(friendlyError(error)) } }
                }
            ).padding(.top, 10)
        }
    }

    @ViewBuilder private func vendorPaymentCard(_ o: CloudOrderRow) -> some View {
        if !["CANCELLED", "REJECTED"].contains(o.status) {
            if o.paymentState == "CONFIRMED" {
                let refNote = (o.paymentRef ?? "").isEmpty ? "" : " (Ref: \(o.paymentRef ?? ""))"
                Notice("Payment confirmed\(refNote).").padding(.top, 10)
            } else if o.status != "PLACED" || o.paymentState == "CLAIMED" {
                BucksCard {
                    Text(o.paymentState == "CLAIMED" ? "Customer says they paid \(rupees(o.toShop))"
                         : o.paymentState == "DISPUTED" ? "Payment not verified yet"
                         : "Payment confirmation (\(paymentLabel(o.payment)))")
                        .bucks(.titleSmall).foregroundStyle(BucksColor.onSurface)
                    let refTxt = o.paymentRef ?? ""
                    Muted(!refTxt.isEmpty ? "Reference: \(refTxt) · check your bank/UPI app before confirming."
                          : "Confirm once you receive \(rupees(o.payment == "COD" ? o.total : o.toShop)).")
                        .padding(.top, 2)
                    HStack(spacing: 8) {
                        SmallButton(resBusy ? "Saving…" : "Payment received", enabled: !resBusy) {
                            guard !resBusy else { return }
                            resBusy = true
                            Task {
                                defer { resBusy = false }
                                do {
                                    _ = try await Backend.shared.vendorConfirmPayment(o.id, received: true)
                                    _ = try? await commerce.order(id)
                                    session.toast("Payment confirmed.")
                                } catch { session.toast(friendlyError(error)) }
                            }
                        }.frame(maxWidth: .infinity)
                        if o.paymentState == "CLAIMED" {
                            SmallButton("Not received", tonal: true, enabled: !resBusy) {
                                guard !resBusy else { return }
                                resBusy = true
                                Task {
                                    defer { resBusy = false }
                                    do {
                                        _ = try await Backend.shared.vendorConfirmPayment(o.id, received: false)
                                        _ = try? await commerce.order(id)
                                        session.toast("Customer notified to check payment.")
                                    } catch { session.toast(friendlyError(error)) }
                                }
                            }.frame(maxWidth: .infinity)
                        }
                    }.padding(.top, 10)
                }.padding(.top, 10)
            }
        }
    }

    @ViewBuilder private func vendorActions(_ o: CloudOrderRow, _ acting: Bool) -> some View {
        switch o.status {
        case "PLACED":
            let byRider = ["MARKETPLACE", "STORE_RIDER"].contains(o.deliveryMode)
            VStack(alignment: .leading, spacing: 8) {
                if byRider { DeliverySupplyBanner(supply: supply) }
                HStack(spacing: 8) {
                    SmallButton(acting || resBusy ? "Working…" : (byRider ? "Accept / Deliver" : "Accept"), enabled: !acting && !resBusy) {
                        if byRider { showSmartAccept = true } else { commerce.respondOrder(o.id, accept: true) }
                    }.frame(maxWidth: .infinity)
                    SmallButton("Reject", tonal: true, enabled: !acting && !resBusy) { confirmReject = true }.frame(maxWidth: .infinity)
                }
            }.padding(.top, 18)
        case "FINDING_RIDER":
            Notice("Finding a delivery rider first. We'll ring you as soon as one confirms.").padding(.top, 18)
        case "ACCEPTED":
            VStack(alignment: .leading, spacing: 8) {
                if o.shipped {
                    PrimaryButton(acting ? "Working…" : "Mark shipped", enabled: !acting) { showShip = true }
                } else if o.deliveryMode == "SELF_DELIVERY" {
                    PrimaryButton(resBusy ? "Working…" : "Enter customer PIN to finish", enabled: !resBusy) { showPinEntry = true }
                } else {
                    PrimaryButton(acting ? "Working…" : (o.deliveryMode == "PICKUP" ? "Ready to collect" : "Packed"), enabled: !acting) { commerce.updateOrderStatus(o.id, status: "READY") }
                }
            }.padding(.top, 18)
        case "SHIPPED":
            if o.shipped { PrimaryButton(acting ? "Working…" : "Mark delivered", enabled: !acting) { commerce.markDelivered(o.id) }.padding(.top, 18) }
        case "READY":
            if o.deliveryMode == "PICKUP" {
                PrimaryButton(acting ? "Working…" : "Collected", enabled: !acting) { commerce.updateOrderStatus(o.id, status: "DELIVERED") }.padding(.top, 18)
            } else if o.deliveryMode == "SELF_DELIVERY" {
                PrimaryButton(resBusy ? "Working…" : "Enter customer PIN to finish", enabled: !resBusy) { showPinEntry = true }.padding(.top, 18)
            }
        default: EmptyView()
        }
    }

    private func dropPreferencesCard(_ o: CloudOrderRow) -> some View {
        let choices: [(String, String)] = [("HAND_TO_ME", "Hand to me"), ("LEAVE_AT_DOOR", "Doorstep"), ("SECURITY", "Security")]
        return BucksCard {
            Text("Drop preferences").bucks(.titleSmall).foregroundStyle(BucksColor.onSurface)
            HStack(spacing: 8) {
                ForEach(choices, id: \.0) { code, label in
                    BucksChip(label, selected: o.handoverMode == code) {
                        guard !resBusy else { return }
                        resBusy = true
                        Task {
                            defer { resBusy = false }
                            do { try await Backend.shared.setDropInstructions(orderId: o.id, handover: code, ringBell: o.ringBell); _ = try? await commerce.order(id); session.toast("Drop preference saved.") }
                            catch { session.toast(friendlyError(error)) }
                        }
                    }
                }
            }.padding(.top, 8)
            Toggle(isOn: Binding(get: { o.ringBell }, set: { next in
                guard !resBusy else { return }
                resBusy = true
                Task {
                    defer { resBusy = false }
                    do { try await Backend.shared.setDropInstructions(orderId: o.id, handover: o.handoverMode, ringBell: next); _ = try? await commerce.order(id) }
                    catch { session.toast(friendlyError(error)) }
                }
            })) {
                Text("Ring doorbell").bucks(.bodySmall).foregroundStyle(BucksColor.onSurface)
            }.padding(.top, 6)
        }
    }

    private func returnToShopCard(_ o: CloudOrderRow) -> some View {
        BucksCard {
            Text("Return to shop").bucks(.titleSmall).foregroundStyle(BucksColor.onSurface)
            Muted(returnPin.map { "Share return PIN \($0) with the rider, or tap below once you receive the parcel." } ?? "Confirm below once the rider returns the parcel.")
                .padding(.top, 4)
            SmallButton(resBusy ? "Confirming…" : "Confirm parcel returned", enabled: !resBusy) {
                resBusy = true
                Task {
                    defer { resBusy = false }
                    do { try await Backend.shared.confirmDeliveryReturn(orderId: o.id); returnPin = nil; _ = try? await commerce.order(id); session.toast("Parcel return confirmed.") }
                    catch { session.toast(friendlyError(error)) }
                }
            }.padding(.top, 10)
        }
    }

    private var doorstepProofCard: some View {
        BucksCard {
            HStack {
                Image(systemName: "camera.fill").foregroundStyle(BucksColor.good)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Doorstep photo proof").bucks(.titleSmall).foregroundStyle(BucksColor.onSurface)
                    Muted("Uploaded by your delivery rider.")
                }
                Spacer()
                if let proofURL {
                    Link(destination: proofURL) {
                        Text("View").bucks(.labelLarge).foregroundStyle(BucksColor.primary)
                    }
                }
            }
        }
    }

    private func callButton(vendor: Bool, title: String, customer: String?) -> some View {
        let phone = contact?.phone
        let who: String
        if vendor { who = (phone != nil ? customer : nil) ?? "customer" } else { who = phone != nil ? title : "shop" }
        return GhostButton("Call \(who)", enabled: phone != nil) { if let phone { dial(phone) } }.padding(.top, 10)
    }
}

private let buyerVoteReasons: [(code: String, label: String)] = [
    ("LATE", "Late"), ("QUALITY", "Quality"), ("PRICE", "Price"), ("BEHAVIOUR", "Behaviour"), ("SAFETY", "Safety"), ("OTHER", "Other")
]

/// Phase 1b (B5): the shop's ↑/↓ on a customer after a delivered order (rate_buyer). A ↓ requires a reason.
private struct BuyerVoteCard: View {
    let orderId: String
    @Environment(AppSession.self) private var session
    @State private var vote = 0
    @State private var reason: String?
    @State private var comment = ""
    @State private var busy = false
    @State private var done = false

    var body: some View {
        BucksCard {
            Text("How was this customer?").bucks(.titleMedium).foregroundStyle(BucksColor.onSurface)
            if done {
                Muted("Thanks. Your vote is saved.").padding(.top, 6)
            } else {
                Muted("Recommend or not. It counts toward their profile once enough people have voted; they don't see who voted.").padding(.top, 4)
                HStack(spacing: 8) {
                    RateButton(up: true, mine: vote == 1) { vote = vote == 1 ? 0 : 1 }
                    RateButton(up: false, mine: vote == -1) { vote = vote == -1 ? 0 : -1 }
                }.padding(.top, 10)
                if vote == -1 {
                    FlowLayout(spacing: 6) {
                        ForEach(buyerVoteReasons, id: \.code) { r in
                            BucksChip(r.label, selected: reason == r.code) { reason = reason == r.code ? nil : r.code }
                        }
                    }.padding(.top, 10)
                }
                if vote != 0 {
                    BucksField(Binding(get: { comment }, set: { comment = String($0.prefix(300)) }),
                               label: "Comment (optional)", placeholder: "Add a short note", singleLine: false, minLines: 2)
                        .padding(.top, 10)
                    PrimaryButton(busy ? "Saving…" : "Submit", enabled: !busy && (vote == 1 || reason != nil)) { submit() }
                        .padding(.top, 8)
                }
            }
        }
    }

    private func submit() {
        busy = true
        let text = comment.trimmingCharacters(in: .whitespacesAndNewlines)
        Task {
            defer { busy = false }
            do { try await Backend.shared.rateBuyer(orderId, vote: vote, comment: text, reason: vote == -1 ? reason : nil); done = true }
            catch { session.toast(friendlyError(error)) }
        }
    }
}
