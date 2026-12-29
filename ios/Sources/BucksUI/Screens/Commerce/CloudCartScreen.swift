import SwiftUI
import BucksCore

/// Cart and checkout (CloudCartScreen.kt): one section per shop, each its own order with its own delivery mode, fee and payment.
/// Local delivery (a Bucks rider or the shop's own) only inside the shop's delivery radius; farther away a shop that ships can send it to
/// an address from the address book; pick-up works from anywhere. The server prices every line and adds the fees.
struct CloudCartScreen: View {
    @Environment(AppSession.self) private var session
    @Environment(Router.self) private var router
    @EnvironmentObject private var toasts: ToastCenter
    @State private var modes: [String: String] = [:]
    @State private var payments: [String: String] = [:]
    @State private var hasRiders: [String: Bool] = [:]
    @State private var points: [String: LatLng] = [:]
    /// Per shop: its store riders, and the delivery agents (bikes) online near it now. Missing = not known, and then nothing is said.
    @State private var riderIds: [String: Set<String>] = [:]
    @State private var agents: [String: Set<String>] = [:]
    @State private var readiness: [String: ShopDeliveryReadiness] = [:]
    @State private var reportedGapIds: Set<String> = []
    @State private var dropLabel = ""
    @State private var confirmClear = false
    @State private var seeded = false
    @State private var addressId: String?
    @State private var addressSheet = false
    @State private var modeSheetFor: CommerceStore.StoreCart?
    @State private var paySheetFor: CommerceStore.StoreCart?

    private var commerce: CommerceStore { session.commerce }
    private var stores: [CommerceStore.StoreCart] { commerce.stores }
    /// The phone's real position, nil until a fix arrives.
    private var here: LatLng? { session.hereKnown ? session.here : nil }

    var body: some View {
        ContentColumn {
            VStack(spacing: 0) {
                BucksTopBar(title: "Cart", onBack: { router.pop() }) {
                    if !stores.isEmpty {
                        Button { confirmClear = true } label: {
                            Image(systemName: "trash").font(.system(size: 19)).foregroundStyle(BucksColor.onSurface).frame(width: 44, height: 44).contentShape(Rectangle())
                        }.buttonStyle(.plain).accessibilityLabel("Empty the cart")
                    }
                }
                if stores.isEmpty { empty } else { cart }
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .bucksBackground().bucksHideNavigationBar()
        .bucksConfirm(isPresented: $confirmClear, title: "Empty the cart?",
                      message: stores.count > 1 ? "Everything from all \(stores.count) shops will be removed." : "Everything from \(stores.first?.listing.title ?? "this shop") will be removed.",
                      confirmTitle: "Empty it", cancelTitle: "Keep", destructive: true) { commerce.clear() }
        .onAppear {
            if !seeded {
                seeded = true
                if let a = address {
                    addressId = a.id
                    dropLabel = String(a.oneLine.prefix(250))
                } else {
                    dropLabel = session.me?.area ?? ""
                }
            }
        }
        .task { await commerce.refreshCart() }
        .onDisappear { commerce.clearCartNotes() }
        .task(id: stores.map(\.listing.id)) {
            for id in stores.map(\.listing.id) {
                if hasRiders[id] == nil { let r = await commerce.storeRiderIds(id); if let r { riderIds[id] = r }; hasRiders[id] = !(r ?? []).isEmpty }
                if points[id] == nil, let p = try? await Backend.shared.listingPoint(id) { points[id] = p }
                if agents[id] == nil, let at = points[id], let a = await commerce.agentsOnlineNear(at) { agents[id] = a }
                if readiness[id] == nil, let sr = await Backend.shared.shopDeliveryReadiness(listingId: id) {
                    readiness[id] = sr
                    if sr.marketplaceState != "AVAILABLE", let at = points[id], !reportedGapIds.contains(id) {
                        reportedGapIds.insert(id)
                        await Backend.shared.reportSupplyGap(kind: "DELIVERY", lat: at.lat, lng: at.lng)
                    }
                }
            }
            commerce.loadAddresses()
        }
        .onChange(of: commerce.addresses.map(\.id)) { _, _ in
            guard let a = address else { return }
            if addressId == nil { addressId = a.id }
            let cur = dropLabel.trimmingCharacters(in: .whitespacesAndNewlines)
            let area = (session.me?.area ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if cur.isEmpty || cur == area {
                dropLabel = String(a.oneLine.prefix(250))
            }
        }
        .sheet(isPresented: $addressSheet) {
            AddressSheet(selectedId: address?.id, startNew: commerce.addresses.isEmpty, onPick: { picked in
                addressId = picked.id
                dropLabel = String(picked.oneLine.prefix(250))
            }, onDismiss: { addressSheet = false })
        }
        .sheet(item: $modeSheetFor) { st in
            let shop = st.listing, mode = modeOf(st), freeDelivery = shop.details.flag("free_delivery")
            VStack(alignment: .leading, spacing: 10) {
                Text("How do you want it?").bucks(.titleLarge).foregroundStyle(BucksColor.onSurface).padding(.bottom, 4)
                if ships(st) { cartOptionRow("truck.box.fill", "Ship to my address", shipFee(st) == 0 ? "Free shipping" : "Shipping \(rupees(shipFee(st)))", selected: mode == "SHIP") { modes[shop.id] = "SHIP"; modeSheetFor = nil } }
                if near(st) {
                    let mpReason = modeUnavailableReason(st, mode: "MARKETPLACE")
                    let mpSub = mpReason ?? (isAutoOnly(st) ? "No bikes online · Auto fallback (voluntary upfront quote)" : (freeDelivery ? "Free delivery" : "₹20 + ₹8/km · paid at door"))
                    cartOptionRow("bicycle", "Delivery by a Bucks driver", mpSub, selected: mode == "MARKETPLACE", enabled: mpReason == nil) { modes[shop.id] = "MARKETPLACE"; modeSheetFor = nil }
                    if hasRiders[shop.id] == true || (readiness[shop.id]?.storeRidersTotal ?? 0) > 0 {
                        let srReason = modeUnavailableReason(st, mode: "STORE_RIDER")
                        cartOptionRow("storefront.fill", "Store's own driver", srReason ?? (freeDelivery ? "Free delivery" : "₹20 + ₹8/km · with order"), selected: mode == "STORE_RIDER", enabled: srReason == nil) { modes[shop.id] = "STORE_RIDER"; modeSheetFor = nil }
                    }
                    cartOptionRow("figure.walk", "I'll pick up", "No delivery fee · collect when ready", selected: mode == "PICKUP") { modes[shop.id] = "PICKUP"; modeSheetFor = nil }
                }
                Spacer(minLength: 0)
            }
            .padding(Gutter).padding(.top, 16)
            .background(BucksColor.surface.ignoresSafeArea())
            .presentationDetents([.medium])
        }
        .sheet(item: $paySheetFor) { st in
            let shop = st.listing, payment = paymentOf(st)
            VStack(alignment: .leading, spacing: 10) {
                Text("Pay \(shop.title) with").bucks(.titleLarge).foregroundStyle(BucksColor.onSurface).padding(.bottom, 4)
                cartOptionRow("qrcode", "Pay online (UPI)", "GPay, PhonePe, Paytm or BHIM · 0% fee", selected: payment == "UPI") { payments[shop.id] = "UPI"; paySheetFor = nil }
                cartOptionRow("banknote", "Cash on delivery", "Pay cash when your order arrives", selected: payment == "COD") { payments[shop.id] = "COD"; paySheetFor = nil }
                Spacer(minLength: 0)
            }
            .padding(Gutter).padding(.top, 16)
            .background(BucksColor.surface.ignoresSafeArea())
            .presentationDetents([.medium])
        }
    }

    private var empty: some View {
        VStack(spacing: 0) {
            Avatar(systemImage: "bag.fill", size: 72)
            Text("Your cart is empty").bucks(.titleLarge).foregroundStyle(BucksColor.onSurface).padding(.top, 16)
            Muted("Open a shop and tap Add on what you need. You can mix shops: each shop's items become their own order, delivered separately.", align: .center).padding(.top, 6)
            SmallButton("Find shops") { router.pop() }.fixedSize().padding(.top, 18)
        }
        .frame(maxWidth: .infinity).padding(Gutter).padding(.top, 60)
    }

    // MARK: rules per store

    /// What to warn about when a shop's delivery may find nobody, or nil. `agents` is everyone online on a bike near the shop now (nil:
    /// not known, say nothing). A Bucks rider delivery can go to any of them; a store-rider delivery only to the shop's own riders among
    /// them. With no agent online the shop's own riders aren't online either (they are counted in `agents`), so only pick-up is offered.
    private func noRiderWarning(_ shop: String, mode: String, near: Bool, riderIds: Set<String>?, agents: Set<String>?) -> String? {
        guard near, let agents else { return nil }
        switch mode {
        case "MARKETPLACE":
            return agents.isEmpty ? "No Bucks delivery agent is online within \(commerce.deliveryRadiusLabel) of \(shop) right now, so this delivery may find nobody. Agents can come online at any time. I'll pick up works without a driver." : nil
        case "STORE_RIDER":
            guard let riderIds, !riderIds.contains(where: agents.contains) else { return nil }
            return "None of \(shop)'s own drivers is online right now, so this delivery may wait or find nobody. I'll pick up works without a driver."
        default: return nil
        }
    }

    /// A shop is "near" when it is inside its own delivery radius (5 km when it hasn't set one); farther away only shipping works.
    /// Until the position or the shop's location is known, treat it as near so the usual options show.
    private func near(_ st: CommerceStore.StoreCart) -> Bool {
        guard let here, let at = points[st.listing.id] else { return true }
        let radius = st.listing.details.str("delivery_radius_km").flatMap(Double.init) ?? 5
        return Geo.distanceKm(here, at) <= max(radius, 1)
    }
    private func ships(_ st: CommerceStore.StoreCart) -> Bool { st.listing.details.flag("ships_india") }
    private func num(_ st: CommerceStore.StoreCart, _ key: String) -> Int { st.listing.details.str(key).flatMap(Double.init).map { Int($0) } ?? 0 }
    /// What the shop charges to ship this part of the cart: its flat fee, free once the items reach its free-shipping line.
    private func shipFee(_ st: CommerceStore.StoreCart) -> Int {
        let above = num(st, "free_ship_above")
        return above > 0 && st.amount >= above ? 0 : num(st, "ship_fee")
    }
    private func marketplaceAvailable(_ r: ShopDeliveryReadiness) -> Bool {
        r.marketplaceState == "AVAILABLE" || r.marketplaceState == "AUTO_ONLY"
    }
    private func isAutoOnly(_ st: CommerceStore.StoreCart) -> Bool {
        guard near(st), let r = readiness[st.listing.id] else { return false }
        return r.marketplaceState == "AUTO_ONLY"
    }
    private func isLargeOrder(_ st: CommerceStore.StoreCart) -> Bool {
        st.count >= 8 || st.amount >= 1500
    }
    private func autoSuggestionReason(_ st: CommerceStore.StoreCart) -> String? {
        guard near(st), modeOf(st) == "MARKETPLACE" else { return nil }
        let r = readiness[st.listing.id]
        let noBike = r.map { $0.bikesOnline == 0 && $0.autosOnline > 0 } ?? false
        let serverAuto = r?.autoSuggested == true
        let serverReason = r?.autoSuggestReason
        if isAutoOnly(st) || noBike || serverReason == "NO_BIKE" {
            let n = r?.autosOnline ?? 0
            return "No bike riders are online right now, but \(n) auto\(n == 1 ? "" : "s") are nearby. Bikes stay first priority; after placing the order, you can voluntarily approve Auto delivery at an upfront quoted price (never forced)."
        }
        if serverAuto || serverReason == "LARGE_ORDER" || isLargeOrder(st) {
            return "Large order (\(st.count) items · \(rupees(st.amount))). Bike riders stay first priority; if your order needs more space, you can optionally approve Auto delivery at an upfront quote on the order screen."
        }
        return nil
    }
    private func modeUnavailableReason(_ st: CommerceStore.StoreCart, mode: String) -> String? {
        guard near(st), let r = readiness[st.listing.id] else { return nil }
        let km = max(1, r.deliveryRadiusM / 1000)
        switch mode {
        case "MARKETPLACE":
            if r.marketplaceState == "NO_LOCAL_SUPPLY" { return "No delivery riders registered within \(km) km yet" }
            if r.marketplaceState == "OFFLINE_NOW" { return "Delivery riders here are offline right now" }
            return nil
        case "STORE_RIDER":
            if r.storeRiderState == "NO_LOCAL_SUPPLY" { return "No store riders assigned yet" }
            if r.storeRiderState == "OFFLINE_NOW" { return "Store riders are offline right now" }
            return nil
        default: return nil
        }
    }

    private func modeOf(_ st: CommerceStore.StoreCart) -> String {
        let id = st.listing.id
        let r = readiness[id]
        let m = modes[id] ?? ((!near(st) && ships(st)) ? "SHIP" : "MARKETPLACE")
        let candidate: String
        if m == "SHIP" && !ships(st) { candidate = "MARKETPLACE" }
        else if m == "STORE_RIDER" && hasRiders[id] != true && (r?.storeRidersTotal ?? 0) == 0 { candidate = "MARKETPLACE" }
        else if m != "SHIP" && !near(st) && ships(st) { candidate = "SHIP" }
        else { candidate = m }
        if candidate == "MARKETPLACE", near(st), let r, !marketplaceAvailable(r) {
            if r.storeRiderState == "AVAILABLE" { return "STORE_RIDER" }
            if ships(st) { return "SHIP" }
            return "PICKUP"
        }
        if candidate == "STORE_RIDER", near(st), let r, r.storeRiderState != "AVAILABLE" {
            if marketplaceAvailable(r) { return "MARKETPLACE" }
            if ships(st) { return "SHIP" }
            return "PICKUP"
        }
        return candidate
    }
    private func paymentOf(_ st: CommerceStore.StoreCart) -> String {
        let p = payments[st.listing.id] ?? "UPI"
        let codOk = ["STORE_RIDER", "SHIP"].contains(modeOf(st)) && st.listing.details.flag("cod")
        return p == "COD" && !codOk ? "UPI" : p
    }
    /// A store that is too far and does not ship cannot be ordered from at all.
    private func blocked(_ st: CommerceStore.StoreCart) -> Bool { !near(st) && !ships(st) }
    private var address: AddressRow? {
        let list = commerce.addresses
        return list.first { $0.id == addressId } ?? list.first { $0.isDefault } ?? list.first
    }
    private var needsDrop: Bool { stores.contains { ["MARKETPLACE", "STORE_RIDER"].contains(modeOf($0)) } }
    private var needsAddress: Bool { stores.contains { modeOf($0) == "SHIP" } }
    /// Local delivery fee estimate using the server default rule (₹20 + ₹8/km × 1.3 road factor); 0 when shop pays or pickup/ship.
    private func localFee(_ st: CommerceStore.StoreCart) -> Int? {
        guard ["MARKETPLACE", "STORE_RIDER"].contains(modeOf(st)), !st.listing.details.flag("free_delivery") else { return 0 }
        guard let at = points[st.listing.id], let drop = here else { return nil }
        let roadKm = (Geo.distanceKm(drop, at) * 1.3 * 10).rounded() / 10.0
        return Int(20 + 8 * roadKm)
    }
    private var localFees: [Int?] { stores.map { localFee($0) } }
    private var feeUnknown: Bool { localFees.contains { $0 == nil } }
    private var grand: Int {
        commerce.subtotal
            + stores.filter { modeOf($0) == "SHIP" }.reduce(0) { $0 + shipFee($1) }
            + localFees.reduce(0) { $0 + ($1 ?? 0) }
    }

    // MARK: the cart

    private var cart: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(commerce.cartNotes, id: \.self) { Notice($0).padding(.bottom, 8) }
                    if stores.count > 1 {
                        Notice("\(stores.count) shops, so \(stores.count) separate orders and deliveries. Each has its own delivery fee, payment and time.").padding(.bottom, 12)
                    }
                    ForEach(Array(stores.enumerated()), id: \.element.id) { i, st in storeSection(st, index: i) }
                    if needsAddress {
                        Text("Ship to").bucks(.titleMedium).foregroundStyle(BucksColor.onSurface).padding(.bottom, 6).accessibilityAddTraits(.isHeader)
                        AddressCard(a: address) { addressSheet = true }
                        Spacer().frame(height: 14)
                    }
                    // Delivery needs the phone's real position AND a saved address (matching Android) so local drivers can reach the exact door.
                    if needsDrop {
                        Text("Delivery address").bucks(.titleMedium).foregroundStyle(BucksColor.onSurface).padding(.bottom, 6).accessibilityAddTraits(.isHeader)
                        AddressCard(a: address) { addressSheet = true }
                        Spacer().frame(height: 8)
                        if !commerce.addresses.isEmpty {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 8) {
                                    ForEach(commerce.addresses.prefix(5), id: \.self) { a in
                                        BucksChip(a.label.isEmpty ? String(a.line1.prefix(16)) : a.label, selected: address?.id == a.id) {
                                            addressId = a.id
                                            dropLabel = String(a.oneLine.prefix(250))
                                        }
                                    }
                                }
                            }.padding(.bottom, 8)
                        }
                        BucksField(Binding(get: { dropLabel }, set: { dropLabel = String($0.prefix(250)) }), label: "Delivery note / landmark", placeholder: "Add flat, floor, or landmark note")
                        if here == nil {
                            Notice("Turn on location to get it delivered. The driver needs your exact drop point, and the fee is worked out from it. You can still choose \"I'll pick up\".").padding(.bottom, 14)
                        } else if address == nil {
                            Notice("Add or pick a saved delivery address so the driver can reach you without delays.").padding(.bottom, 14)
                        } else {
                            Muted("Please enter your full address & landmark so the delivery driver can reach you without delays.").padding(.bottom, 14)
                        }
                    }
                    Spacer().frame(height: 12)
                }.padding(Gutter)
            }
            .scrollDismissesKeyboard(.interactively)
            VStack(spacing: 0) {
                let totalStr = (feeUnknown && needsDrop) ? "About \(rupees(grand))" : rupees(grand)
                PrimaryButton(commerce.placing ? "Placing…" : stores.count == 1 ? "Place order · \(totalStr)" : "Place \(stores.count) orders · \(totalStr)", enabled: canPlace) { place() }
                Muted(footNote, align: .center).frame(maxWidth: .infinity).padding(.top, 8)
            }
            .padding(.horizontal, Gutter).padding(.vertical, 12)
            .background(BucksColor.surface.shadow(.drop(color: .black.opacity(0.12), radius: 8, y: -2)), ignoresSafeAreaEdges: .bottom)
        }
    }

    private func storeSection(_ st: CommerceStore.StoreCart, index: Int) -> some View {
        let shop = st.listing, mode = modeOf(st), payment = paymentOf(st)
        let codAllowed = ["STORE_RIDER", "SHIP"].contains(mode) && shop.details.flag("cod")
        let freeDelivery = shop.details.flag("free_delivery")
        return VStack(alignment: .leading, spacing: 0) {
            Text(stores.count > 1 ? "Order \(index + 1) of \(stores.count)" : "Your order").bucks(.labelMedium).foregroundStyle(BucksColor.onSurfaceVariant).accessibilityAddTraits(.isHeader)
            ListRow(shop.title, subtitle: [shop.category, shop.area].filter { !$0.isEmpty }.joined(separator: " · ")) {
                Avatar(systemImage: "storefront.fill", tinted: false)
            } trailing: { TrustBadge(up: shop.trustUp, down: shop.trustDown, compact: true) }
            BucksCard {
                ForEach(st.lines) { l in line(shop, l) }
                BucksDivider()
                HStack {
                    Text("Items from \(shop.title)").bucks(.titleMedium).foregroundStyle(BucksColor.onSurface).frame(maxWidth: .infinity, alignment: .leading)
                    Text(rupees(st.amount)).bucks(.titleLarge).foregroundStyle(BucksColor.onSurface)
                }.padding(.top, 8)
            }.padding(.top, 6)

            if blocked(st) { Notice("\(shop.title) is too far for local delivery and doesn't ship. Remove it from the cart, or ask them to switch on shipping.").padding(.top, 10) }
            let modeTitle = mode == "SHIP" ? "Ship to my address" : mode == "STORE_RIDER" ? "Store's own driver" : mode == "PICKUP" ? "I'll pick up" : "Delivery by a Bucks driver"
            let modeSub = mode == "SHIP" ? (shipFee(st) == 0 ? "Free shipping" : "Shipping \(rupees(shipFee(st)))") : mode == "PICKUP" ? (shop.area.isEmpty ? "No delivery fee" : shop.area) : (mode == "MARKETPLACE" && isAutoOnly(st)) ? "Auto fallback · voluntary upfront quote" : (freeDelivery ? "Free delivery" : (localFee(st).map { "\(rupees($0)) delivery" } ?? "₹20 + ₹8/km · paid at door"))
            let modeIcon = mode == "SHIP" ? "truck.box.fill" : mode == "STORE_RIDER" ? "storefront.fill" : mode == "PICKUP" ? "figure.walk" : "bicycle"
            VStack(spacing: 0) {
                Button { modeSheetFor = st } label: {
                    HStack(spacing: 12) {
                        Image(systemName: modeIcon).font(.system(size: 18)).foregroundStyle(BucksColor.primary).frame(width: 24)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(modeTitle).bucks(.titleSmall).foregroundStyle(BucksColor.onSurface)
                            Muted(modeSub, maxLines: 1)
                        }.frame(maxWidth: .infinity, alignment: .leading)
                        Text("Change").bucks(.labelLarge).foregroundStyle(BucksColor.primary)
                    }.padding(.horizontal, 14).frame(minHeight: 56).contentShape(Rectangle())
                }.buttonStyle(.plain)
                BucksDivider()
                Button { if codAllowed { paySheetFor = st } } label: {
                    HStack(spacing: 12) {
                        Image(systemName: payment == "COD" ? "banknote" : "qrcode").font(.system(size: 18)).foregroundStyle(BucksColor.primary).frame(width: 24)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(payment == "COD" ? "Cash on delivery" : "Pay online (UPI)").bucks(.titleSmall).foregroundStyle(BucksColor.onSurface)
                            Muted(payment == "COD" ? "Pay cash on arrival" : "GPay, PhonePe, Paytm · 0% fee", maxLines: 1)
                        }.frame(maxWidth: .infinity, alignment: .leading)
                        if codAllowed { Text("Change").bucks(.labelLarge).foregroundStyle(BucksColor.primary) }
                    }.padding(.horizontal, 14).frame(minHeight: 56).contentShape(Rectangle())
                }.buttonStyle(.plain).disabled(!codAllowed)
            }
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(BucksColor.surface))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(BucksColor.outlineVariant, lineWidth: 1))
            .padding(.top, 12)
            if let autoMsg = autoSuggestionReason(st) {
                Notice(autoMsg).padding(.top, 10)
            }
            // Surface real local delivery supply gap even after auto-switching safely to Pick-up.
            let mpGap = modeUnavailableReason(st, mode: "MARKETPLACE")
            let riderWarn = (mode == "MARKETPLACE" && isAutoOnly(st)) ? nil : noRiderWarning(shop.title, mode: mode, near: near(st), riderIds: riderIds[shop.id], agents: agents[shop.id])
            if let gapMsg = mpGap ?? riderWarn {
                Notice("\(gapMsg). Order for pick-up or invite a rider to unlock delivery here.").padding(.top, 10).padding(.bottom, 4)
                ShareSmallButton(title: "Invite a delivery rider", text: Invite.shareText(Invite.deliveryAgent(near: shop.area.isEmpty ? shop.title : shop.area)), tonal: true)
                    .fixedSize().padding(.bottom, 6)
            } else if isAutoOnly(st) {
                ShareSmallButton(title: "Invite a delivery rider", text: Invite.shareText(Invite.deliveryAgent(near: shop.area.isEmpty ? shop.title : shop.area)), tonal: true)
                    .fixedSize().padding(.top, 6).padding(.bottom, 6)
            }
            // Each shop is its own cart (QA BUG-062/063): with more than one, any shop can be checked out on its own; the rest stay here.
            if stores.count > 1 {
                let oneTotal = st.amount + (mode == "SHIP" ? shipFee(st) : (localFee(st) ?? 0))
                GhostButton(commerce.placing ? "Placing…" : "Check out \(shop.title) only · \(rupees(oneTotal))", enabled: canPlace(st)) { place(only: st) }
                    .padding(.top, 14)
            }
            if index < stores.count - 1 { BucksDivider().padding(.top, 20) }
        }.padding(.bottom, 20)
    }

    private func line(_ shop: ListingRow, _ l: CommerceStore.Line) -> some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                Text(l.item.name).bucks(.bodyLarge).foregroundStyle(BucksColor.onSurface)
                Muted(([rupees(l.item.price)] + (l.item.unit.isEmpty ? [] : [l.item.unit])).joined(separator: " · "))
            }.frame(maxWidth: .infinity, alignment: .leading)
            AddStepper(qty: l.qty) { d in commerce.add(shop, l.item, d) }
            Button {
                if let id = l.item.id {
                    let qty = l.qty, item = l.item
                    commerce.remove(id)
                    toasts.show("Removed \(item.name)", actionTitle: "Undo") { commerce.add(shop, item, qty) }
                }
            } label: {
                Image(systemName: "xmark").font(.system(size: 14, weight: .semibold)).foregroundStyle(BucksColor.onSurfaceVariant).frame(width: 44, height: 44).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityLabel("Remove \(l.item.name)")
            Text(rupees(l.amount)).bucks(.titleSmall).foregroundStyle(BucksColor.onSurface).frame(minWidth: 56, alignment: .trailing)
        }.padding(.vertical, 6)
    }

    private func modeNotice(_ st: CommerceStore.StoreCart, mode: String, freeDelivery: Bool) -> String {
        let shop = st.listing
        if mode == "SHIP" {
            let fee = shipFee(st), above = num(st, "free_ship_above")
            let days = shop.details.str("dispatch_days").map { $0.trimmingCharacters(in: .whitespaces) }.flatMap { $0.isEmpty ? nil : " Ships in \($0) days." } ?? ""
            return "Shipping \(fee == 0 ? "is free" : rupees(fee))" + (above > 0 && fee > 0 ? ", free above \(rupees(above))" : "") + "." + days
                + " \(shop.title) has 24 hours to accept, then ships it with a tracking number."
        }
        if mode == "PICKUP" { return "No delivery fee. Collect it from \(shop.title)" + (shop.area.isEmpty ? "" : " in \(shop.area)") + " once they mark it ready." }
        if freeDelivery { return "Free delivery: \(shop.title) pays the driver's fee on this order. You pay for the items only." }
        if mode == "STORE_RIDER" { return "Delivery fee is ₹20 + ₹8 per km from the shop to your drop point. It goes to \(shop.title) with the items, since it's their driver." }
        return "Delivery fee is ₹20 + ₹8 per km from the shop to your drop point. You pay it to the Bucks driver at the door (UPI or cash); the order page shows the amount."
    }

    private func payNote(mode: String, payment: String, freeDelivery: Bool) -> String {
        if payment == "COD" { return mode == "SHIP" ? "Pay the courier in cash when it arrives." : "Pay the store's driver in cash when it arrives." }
        if mode == "MARKETPLACE" && !freeDelivery { return "You pay the shop for the items through your UPI app from the order page; the shop's QR is filled in for you. The driver's fee is paid to the driver." }
        return "You pay the shop through your UPI app from the order page; the shop's QR is filled in for you."
    }

    private func cartOptionRow(_ icon: String, _ title: String, _ subtitle: String, selected: Bool, enabled: Bool = true, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon).font(.system(size: 18)).foregroundStyle(enabled ? BucksColor.primary : BucksColor.onSurfaceVariant).frame(width: 24)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).bucks(.titleSmall).foregroundStyle(enabled ? BucksColor.onSurface : BucksColor.onSurfaceVariant)
                    Muted(subtitle)
                }.frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: selected ? "largecircle.fill.circle" : "circle").foregroundStyle(selected ? BucksColor.primary : BucksColor.outline)
            }
            .padding(.horizontal, 14).padding(.vertical, 12).frame(minHeight: 52)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(selected ? BucksColor.primary.opacity(0.08) : BucksColor.surface))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(selected ? BucksColor.primary : BucksColor.outlineVariant, lineWidth: selected ? 1.5 : 1))
            .opacity(enabled ? 1.0 : 0.55)
        }.buttonStyle(.plain).disabled(!enabled)
    }

    private var footNote: String {
        if stores.count > 1 { return "Each shop accepts its own order (local shops within 5 minutes, shops that ship within 24 hours). If one doesn't, only that order is cancelled; nothing is charged." }
        guard let only = stores.first else { return "" }
        return modeOf(only) == "SHIP" ? "\(only.listing.title) has 24 hours to accept. If they don't, nothing is charged and you can try another shop."
            : "\(only.listing.title) has 5 minutes to accept. If they don't, nothing is charged and you can try another shop."
    }

    private var hasDropAddress: Bool { address != nil && !dropLabel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private var canPlace: Bool {
        !commerce.placing && !stores.contains(where: blocked)
            && !stores.contains(where: { modeUnavailableReason($0, mode: modeOf($0)) != nil })
            && (!needsDrop || (hasDropAddress && here != nil))
            && (!needsAddress || address != nil)
    }

    /// One shop's checkout can go when that shop can be reached and has what its own delivery mode needs.
    private func canPlace(_ st: CommerceStore.StoreCart) -> Bool {
        let m = modeOf(st)
        return !commerce.placing && !blocked(st)
            && modeUnavailableReason(st, mode: m) == nil
            && (!["MARKETPLACE", "STORE_RIDER"].contains(m) || (hasDropAddress && here != nil))
            && (m != "SHIP" || address != nil)
    }

    /// Places every shop's order, or with `only` just that shop's; its order page then opens over the cart, which keeps the other shops.
    private func place(only: CommerceStore.StoreCart? = nil) {
        var choices: [String: CommerceStore.Choice] = [:]
        for st in stores where only == nil || only?.id == st.id {
            let m = modeOf(st)
            choices[st.listing.id] = CommerceStore.Choice(mode: m, payment: paymentOf(st), dropLabel: m == "PICKUP" ? st.listing.area : dropLabel, address: m == "PICKUP" ? nil : address)
        }
        commerce.checkoutAll(choices: choices, drop: here) { ids in
            if only != nil, let id = ids.first { router.push(.order(id)); return }
            // The cart page is replaced by the order (or, for several shops, My orders), so back goes to where the cart was opened from.
            router.path.removeAll { $0 == .cart }
            router.push(ids.count == 1 ? .order(ids[0]) : .myOrders)
        }
    }
}

extension View {
    /// The cart used to ask before mixing shops; it no longer does (each shop is its own order), so this changes nothing. Kept so screens
    /// that attach it still compile (Android keeps CartSwitchDialog the same way).
    func cartSwitchDialog() -> some View { self }
}
