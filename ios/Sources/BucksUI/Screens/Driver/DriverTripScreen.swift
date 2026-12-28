import SwiftUI
import PhotosUI
#if canImport(AudioToolbox)
import AudioToolbox
#endif
import BucksCore

/// Driver's active trip: to pick-up → PIN → drop → payment → rate customer.
struct DriverTripScreen: View {
    @Environment(AppSession.self) private var session
    var body: some View {
        if let dr = session.dispatch.driverRide { TripBody(dr: dr).id(dr.id) }
    }
}

private struct TripBody: View {
    let dr: DriverRide
    @Environment(AppSession.self) private var session
    @Environment(Router.self) private var router
    @State private var pin = ""
    @State private var cash = false
    /// Recommend (1) or not (-1) for the customer: the only rating model (no stars).
    @State private var verdict = 0
    @State private var cancel = false
    @State private var endAsk = false
    @State private var failedAsk = false
    @State private var showProblem = false
    @State private var meta: TaskResilienceMeta?
    @State private var brief: DeliveryBrief?
    @State private var lastOrderStatus = ""
    @State private var checkedItems: Set<Int> = []
    @State private var p1Busy = false
    @State private var proofUploaded = false
    @State private var proofPick: PhotosPickerItem?
    @State private var nowDate = Date()
    @State private var road = DriverRoadRoute()

    private var d: Dispatch { session.dispatch }
    private var delivery: Bool { dr.isDelivery }
    private var working: Bool { d.busy || d.handingBack }

    private var me: LatLng { dr.driver ?? Geo.center }
    private var pickup: LatLng { dr.pickup ?? me }
    private var drop: LatLng { dr.drop ?? me }
    private func lerp(_ a: LatLng, _ b: LatLng, _ t: Double) -> LatLng { LatLng(a.lat + (b.lat - a.lat) * t, a.lng + (b.lng - a.lng) * t) }
    /// From, to and where the car is drawn.
    private var leg: (from: LatLng, to: LatLng, car: LatLng) {
        switch dr.status {
        case .toPickup: (me, pickup, lerp(me, pickup, dr.progress))
        case .arrived: (pickup, pickup, pickup)
        default: (pickup, drop, lerp(pickup, drop, dr.progress))
        }
    }
    private var travelling: Bool { let l = leg; return l.from != l.to && l.car != l.to }

    var body: some View {
        GeometryReader { geo in
            VStack(spacing: 0) {
                if dr.status != .done { mapArea }
                panel(maxHeight: geo.size.height * 0.75)
            }
        }
        .bucksBackground()
        .bucksHideNavigationBar()
        .bucksConfirm(isPresented: $endAsk, title: delivery ? "Hand over the order here?" : "End the ride here?",
                      message: delivery ? "Only end the trip once the customer has their order. Then you collect any payment due." : "The customer is asked to pay ₹\(dr.fare) once you end the ride. Only end it at the drop point.",
                      confirmTitle: delivery ? "Yes, delivered" : "End ride", cancelTitle: "Not yet") { d.driverNext() }
        .bucksConfirm(isPresented: $failedAsk, title: "Mark delivery failed?",
                      message: "The shop and customer will be alerted right away. Return the parcel to the shop.",
                      confirmTitle: "Yes, mark failed", cancelTitle: "Cancel", destructive: true) { Task { await d.markDeliveryFailed() } }
        .task(id: "\(dr.id)-\(dr.status)") {
            if d.enabled { meta = await Backend.shared.taskMeta(taskId: dr.id) }
            guard d.enabled, delivery else { return }
            while !Task.isCancelled && (dr.status == .toPickup || dr.status == .arrived || dr.status == .inRide) {
                if let b = await Backend.shared.deliveryTaskBrief(taskId: dr.id) {
                    if !lastOrderStatus.isEmpty && lastOrderStatus != "READY" && b.orderStatus == "READY" {
                        #if canImport(AudioToolbox)
                        AudioServicesPlaySystemSound(1007)
                        #endif
                        #if os(iOS)
                        UINotificationFeedbackGenerator().notificationOccurred(.success)
                        #endif
                        session.toast("Order #\(b.orderCode) is packed & ready at the counter!")
                    }
                    lastOrderStatus = b.orderStatus
                    brief = b
                    if let p = b.proofPhotoUrl, !p.isEmpty { proofUploaded = true }
                }
                try? await Task.sleep(nanoseconds: 8_000_000_000)
            }
        }
        .task(id: dr.status == .arrived) {
            guard dr.status == .arrived else { return }
            while !Task.isCancelled {
                nowDate = Date()
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
        }
        .onChange(of: proofPick) { _, item in
            guard let item, !p1Busy else { return }
            Task { await uploadProof(item) }
        }
        .sheet(isPresented: $showProblem) { problemSheet }
        // Handing back needs a reason (release_task): the customer or shop hears why, and it counts against the driver's record.
        .confirmationDialog(cancelTitle, isPresented: $cancel, titleVisibility: .visible) {
            ForEach(CancelReasons.driver) { why in
                Button(why.label, role: .destructive) { Task { if await d.driverCancel(reason: why.code) { session.toast("Handed back. Other drivers will be rung for it.") } } }
            }
            Button(delivery ? "Keep delivery" : "Keep ride", role: .cancel) {}
        } message: { Text(cancelMessage + " Choose why.") }
        // The field clears once the trip has really started, so a wrong PIN stays for a retry.
        .onChange(of: dr.status) { _, s in if s == .inRide { pin = "" } }
        .task(id: "\(Int(leg.car.lat * 500)),\(Int(leg.car.lng * 500)),\(Int(leg.to.lat * 500)),\(Int(leg.to.lng * 500)),\(travelling)") {
            await road.load(from: travelling ? leg.car : nil, to: travelling ? leg.to : nil)
        }
    }

    // MARK: map

    private var mapArea: some View {
        let l = leg
        let dashedNext: [LatLng] = (dr.status == .toPickup && dr.pickup != nil && dr.drop != nil) ? [dr.pickup!, dr.drop!] : []
        return ZStack(alignment: .topTrailing) {
            BucksMap(pins: [MapPin(id: "me", at: l.car, title: "You", tint: driverMeColor, isMe: true), MapPin(id: "to", at: l.to, title: "", tint: BucksColor.primary)],
                     route: travelling ? (road.route?.points ?? [l.car, l.to]) : [],
                     secondaryRoute: dashedNext)
            // SOS for drivers and delivery riders too, for the whole trip.
            SosAction(taskId: dr.id) { dr.driver }
                .background(RoundedRectangle(cornerRadius: 16).fill(BucksColor.surface))
                .padding(12).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            // Turn-by-turn inside Bucks (the Maps screen starts guiding straight away with full address & next-leg preview).
            if l.from != l.to {
                SmallButton(road.route.map { "Navigate · \($0.minutes) min" } ?? "Navigate") {
                    let isPickup = dr.status == .toPickup
                    let ctx = DeliveryRouteContext(
                        phase: isPickup ? "PICKUP" : "DROP",
                        customerName: dr.customer,
                        phone: dr.customerPhone,
                        fullAddress: isPickup ? dr.pickupAt : dr.dropAt,
                        pickup: dr.pickup,
                        drop: dr.drop,
                        pickupLabel: dr.pickupAt,
                        dropLabel: dr.dropAt,
                        isDelivery: delivery
                    )
                    openMapsTo(router, name: isPickup ? dr.pickupAt : dr.dropAt, at: l.to, autoStart: true, delivery: ctx)
                }
                    .fixedSize().padding(12)
            }
        }.frame(maxHeight: .infinity)
    }

    // MARK: panel

    /// Natural height (so the map keeps the rest), scrolling when it would not fit (large text, small phones); the payment step fills the screen.
    private func panel(maxHeight: CGFloat) -> some View {
        let body = VStack(spacing: 0) { content }.frame(maxWidth: .infinity).padding(20)
        return Group {
            if dr.status == .done { ScrollView { body }.frame(maxHeight: .infinity, alignment: .top) }
            else { ViewThatFits(in: .vertical) { body; ScrollView { body } }.frame(maxHeight: maxHeight) }
        }
        .frame(maxWidth: .infinity)
        .background(UnevenRoundedRectangle(topLeadingRadius: BucksRadius.sheet, topTrailingRadius: BucksRadius.sheet, style: .continuous)
            .fill(BucksColor.surface).shadow(color: .black.opacity(0.18), radius: 12, y: -2).ignoresSafeArea(edges: .bottom))
    }

    @ViewBuilder private var content: some View {
        switch dr.status {
        case .toPickup: toPickup
        case .arrived: arrived
        case .inRide: inRide
        case .done: CloudPaymentPanel(dr: dr, cash: $cash)
        case .rate: rate
        case .ringing: EmptyView()
        }
    }

    private func noPhone() { session.toast("The customer's number isn't available yet. Try again in a moment.") }
    private func messageBar(party: String = "AUTO") -> some View {
        let hint = (delivery && party == "SHOP") ? "Call / chat shop" : "Message your customer"
        return MessageBar(
            hint: hint,
            onCall: {
                if d.enabled && delivery && CallCenter.shared.available { startMaskedCall(party: party) }
                else { dr.customerPhone.isEmpty ? noPhone() : driverDial(dr.customerPhone) }
            },
            onMessage: {
                if d.enabled && delivery { openMaskedChat(party: party) }
                else { dr.customerPhone.isEmpty ? noPhone() : driverSMS(dr.customerPhone) }
            }
        )
    }
    private func startMaskedCall(party: String) {
        guard !p1Busy else { return }
        p1Busy = true
        Task {
            defer { p1Busy = false }
            do {
                let chat = try await Backend.shared.ensureTaskChat(taskId: dr.id, party: party)
                let label = chat.peerName.isEmpty ? (party == "SHOP" ? "Shop" : dr.customer) : chat.peerName
                await CallCenter.shared.start(conversationId: chat.conversationId, peerName: label, kind: "AUDIO") { session.toast($0) }
            } catch {
                if dr.customerPhone.isEmpty { session.toast(friendlyError(error)) } else { driverDial(dr.customerPhone) }
            }
        }
    }
    private func openMaskedChat(party: String) {
        guard !p1Busy else { return }
        p1Busy = true
        Task {
            defer { p1Busy = false }
            do {
                let chat = try await Backend.shared.ensureTaskChat(taskId: dr.id, party: party)
                router.push(.chat(chat.conversationId))
            } catch {
                if dr.customerPhone.isEmpty { session.toast(friendlyError(error)) } else { driverSMS(dr.customerPhone) }
            }
        }
    }
    private func uploadProof(_ item: PhotosPickerItem) async {
        guard let meId = session.me?.id else { session.toast("Sign in again to upload proof."); return }
        p1Busy = true
        defer { p1Busy = false; proofPick = nil }
        do {
            guard let raw = try await item.loadTransferable(type: Data.self), !raw.isEmpty else {
                session.toast("Could not read that photo.")
                return
            }
            let orderKey = (brief?.orderId.isEmpty == false ? brief!.orderId : dr.id)
            let path = "\(meId)/\(orderKey)_\(UUID().uuidString.replacingOccurrences(of: "-", with: "")).jpg"
            try await Backend.shared.upload(bucket: "delivery-proofs", path: path, data: raw, contentType: "image/jpeg")
            try await Backend.shared.submitDeliveryProof(taskId: dr.id, photoPath: path)
            proofUploaded = true
            brief?.proofPhotoUrl = path
            session.toast("Doorstep photo saved.")
        } catch {
            session.toast(friendlyError(error))
        }
    }
    private func shopWaitSeconds(_ b: DeliveryBrief) -> Int {
        guard let iso = b.arrivedAt else { return b.shopWaitS }
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let dt = f.date(from: iso) { return max(0, Int(nowDate.timeIntervalSince(dt))) }
        f.formatOptions = [.withInternetDateTime]
        if let dt = f.date(from: iso) { return max(0, Int(nowDate.timeIntervalSince(dt))) }
        return b.shopWaitS
    }
    private func textButton(_ title: String, tint: Color = BucksColor.primary, enabled: Bool = true, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Text(title).bucks(.labelLarge).foregroundStyle(enabled ? tint : tint.opacity(0.4)).padding(.horizontal, 12).frame(minHeight: 44).contentShape(Rectangle()) }
            .buttonStyle(.plain).disabled(!enabled)
    }

    private var toPickup: some View {
        let km = driverMetres(dr.pickupKm * (1 - dr.progress))
        let mins = max(1, Int((1 - dr.progress) * dr.pickupKm * 4))
        return VStack(spacing: 0) {
            Text(delivery ? "Delivery for \(driverBeforeDot(dr.pickupAt))" : dr.customer).bucks(.titleMedium).foregroundStyle(BucksColor.onSurface)
            if delivery {
                let rest = driverAfterDot(dr.pickupAt)
                Muted("Order for \(dr.customer)\(rest.trimmingCharacters(in: .whitespaces).isEmpty ? "" : " · \(rest)")").padding(.top, 2)
            }
            HStack(spacing: 20) { Muted("\(mins) min"); Muted("\(delivery ? "Shop" : "Pickup"): \(km)") }.padding(.top, 4).padding(.bottom, 10)
            if delivery, let b = brief {
                HStack(spacing: 8) {
                    if b.orderStatus == "READY" { BrandPill("READY AT COUNTER") } else { PillWarn("PREPARING") }
                    PillGrey("#\(b.orderCode)")
                    Spacer()
                    PillGrey(b.isPrepaid ? "PREPAID" : "COD ₹\(b.collectAmount)")
                }.padding(.bottom, 8)
            }
            if let note = meta?.locationNote, !note.isEmpty { Notice("Landmark: \(note)").padding(.bottom, 10) }
            messageBar(party: delivery ? "SHOP" : "CUSTOMER")
            HStack {
                textButton(delivery ? "Cancel delivery" : "Cancel ride", tint: BucksColor.error, enabled: !working) { cancel = true }
                Spacer()
                textButton(working ? "Working…" : (delivery ? "I'm at the shop" : "I've arrived"), enabled: !working) { d.driverNext() }
            }.padding(.top, 8)
        }
    }

    private var arrived: some View {
        let left = max(pinTries - dr.pinAttempts, 0)
        return VStack(spacing: 0) {
            Text(delivery ? "Enter the pickup PIN" : "Enter customer's PIN").bucks(.titleMedium).foregroundStyle(BucksColor.onSurface)
            if delivery, let b = brief {
                let waitS = shopWaitSeconds(b)
                let canRelease = waitS >= b.shopDelayWaitS
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        if b.orderStatus == "READY" { BrandPill("READY AT COUNTER") } else { PillWarn("PREPARING") }
                        Spacer()
                        Muted(String(format: "Waiting %d:%02d", waitS / 60, waitS % 60))
                    }
                    if !b.items.isEmpty {
                        Text("Order #\(b.orderCode) checklist").bucks(.labelLarge).foregroundStyle(BucksColor.onSurface)
                        ForEach(Array(b.items.enumerated()), id: \.offset) { idx, it in
                            let ok = checkedItems.contains(idx)
                            Button {
                                if ok { checkedItems.remove(idx) } else { checkedItems.insert(idx) }
                            } label: {
                                HStack(spacing: 8) {
                                    Image(systemName: ok ? "checkmark.square.fill" : "square")
                                        .foregroundStyle(ok ? BucksColor.good : BucksColor.onSurfaceVariant)
                                    Text("\(it.qty)× \(it.name)").bucks(.bodySmall).foregroundStyle(BucksColor.onSurface)
                                    Spacer()
                                }.padding(.vertical, 3)
                            }.buttonStyle(.plain)
                        }
                    }
                    if canRelease {
                        textButton("Release penalty-free (10+ min wait)", tint: BucksColor.error, enabled: !working) {
                            Task { await d.shopDelayRelease() }
                        }
                    }
                }
                .padding(12)
                .background(RoundedRectangle(cornerRadius: 16).fill(BucksColor.surfaceContainer))
                .padding(.top, 10)
            }
            // No auto-submit on the fourth digit: a typo would cost one of the five tries. "Confirm PIN" sends it, as Android's keyboard Done / button do.
            PinBoxes(value: Binding(get: { pin }, set: { if !dr.pinLocked { pin = $0 } }))
                .padding(.top, 16).padding(.bottom, 8)
            // Wrong PINs keep the boxes filled and count down; the fifth locks the trip (the server says so) and only a hand-back is left.
            if dr.pinAttempts > 0 {
                Text(dr.pinLocked ? "Too many wrong PINs. This trip is locked: hand it back so another driver can take it." : "That PIN didn't match. \(left) \(left == 1 ? "try" : "tries") left.")
                    .bucks(.bodySmall).foregroundStyle(BucksColor.error).multilineTextAlignment(.center).padding(.bottom, 8)
                    .accessibilityAddTraits(.updatesFrequently)
            }
            Muted(delivery ? "Call the customer for their 4-digit PIN before you leave the shop; it confirms you have their order." : "Ask the customer to read out the 4-digit PIN on their screen.", align: .center).padding(.bottom, 14)
            messageBar(party: delivery ? "SHOP" : "CUSTOMER")
            DarkButton(d.busy ? "Checking…" : "Confirm PIN", enabled: pin.count == 4 && !working && !dr.pinLocked) { d.driverNext(pin: pin) }.padding(.top, 14)
            textButton("Having a problem?", tint: BucksColor.onSurfaceVariant, enabled: !working) { showProblem = true }.padding(.top, 6)
        }
    }

    private var inRide: some View {
        VStack(spacing: 0) {
            Text(dr.customer).bucks(.titleMedium).foregroundStyle(BucksColor.onSurface)
            Muted(dr.progress >= 1 ? "Arrived at destination" : "On the way to \(dr.dropAt)").padding(.top, 4)
            if delivery, let b = brief {
                let hm = b.handoverMode == "LEAVE_AT_DOOR" ? "Leave at door" : (b.handoverMode == "SECURITY" ? "Give to security" : "Hand to customer")
                VStack(alignment: .leading, spacing: 4) {
                    Text(b.isPrepaid ? "PREPAID — ₹0 to collect" : "COLLECT ₹\(b.collectAmount) CASH / UPI")
                        .bucks(.titleSmall).foregroundStyle(b.isPrepaid ? BucksColor.good : BucksColor.onSurface)
                    Muted("\(hm) · \(b.ringBell ? "Ring bell" : "Silent — do not ring bell")")
                    if !b.locationNote.isEmpty { Muted("Landmark: \(b.locationNote)") }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
                .background(RoundedRectangle(cornerRadius: 16).fill(b.isPrepaid ? BucksColor.good.opacity(0.12) : BucksColor.secondaryContainer))
                .padding(.vertical, 8)
            } else if let note = meta?.locationNote, !note.isEmpty {
                Notice("Landmark: \(note)").padding(.top, 6)
            }
            Muted(dr.progress >= 1 ? "Dropping off" : "\(String(format: "%.1f", (1 - dr.progress) * dr.km)) km left").padding(.bottom, 10)
            messageBar(party: "CUSTOMER").padding(.bottom, 10)
            if d.enabled && delivery {
                HStack(spacing: 8) {
                    SmallButton(p1Busy ? "Sending…" : "I'm outside", tonal: true, enabled: !p1Busy) {
                        p1Busy = true
                        Task {
                            defer { p1Busy = false }
                            do { try await Backend.shared.pingCustomerOutside(taskId: dr.id); session.toast("Customer alerted that you're outside!") }
                            catch { session.toast(friendlyError(error)) }
                        }
                    }.frame(maxWidth: .infinity)
                    PhotosPicker(selection: $proofPick, matching: .images) {
                        Text(proofUploaded ? "Proof saved ✓" : "Photo proof")
                            .bucks(.labelLarge)
                            .foregroundStyle(proofUploaded ? BucksColor.onPrimary : BucksColor.onSurface)
                            .frame(maxWidth: .infinity, minHeight: 42)
                            .background(Capsule().fill(proofUploaded ? BucksColor.primary : BucksColor.surfaceContainerHigh))
                    }
                    .disabled(p1Busy)
                }.padding(.bottom, 10)
            }
            DarkButton(working ? "Working…" : (delivery ? "Delivered · end trip" : "End ride"), enabled: !working) { endAsk = true }
            if d.enabled && delivery {
                textButton("Having a problem?", tint: BucksColor.onSurfaceVariant, enabled: !working) { showProblem = true }.padding(.top, 6)
            }
        }
    }

    private var rate: some View {
        VStack(spacing: 0) {
            Text("Would you recommend this customer?").bucks(.titleMedium).foregroundStyle(BucksColor.onSurface).multilineTextAlignment(.center)
            Avatar(initials: initials(dr.customer), size: 48).padding(.top, 8)
            Text(dr.customer).bucks(.bodyMedium).foregroundStyle(BucksColor.onSurface).padding(.top, 6)
            HStack(spacing: 8) {
                RateButton(up: true, mine: verdict == 1) { verdict = 1 }
                RateButton(up: false, mine: verdict == -1) { verdict = -1 }
            }.padding(.vertical, 14)
            // The session closes the trip and keeps no score today (driverRateCustomer ignores its value), so this maps the vote onto
            // the existing call unchanged.
            DarkButton("Submit", enabled: verdict != 0) { session.driverRateCustomer(stars: verdict == 1 ? 5 : 1) }
        }
    }

    // MARK: dialogs

    private var atPickup: Bool { dr.status == .arrived }
    private var cancelTitle: String { atPickup ? "Hand this \(delivery ? "delivery" : "ride") back?" : (delivery ? "Cancel this delivery?" : "Cancel this ride?") }
    private var cancelMessage: String {
        atPickup ? (delivery ? "Use this when you can't collect the order. " : "Use this when the customer isn't there. ") + "It goes to the next driver and you won't be rung for it again."
                 : "The \(delivery ? "order" : "customer") goes to the next driver."
    }

    private var problemSheet: some View {
        var actions: [BucksSheetAction] = []
        if dr.status == .arrived {
            if d.enabled {
                actions.append(BucksSheetAction(
                    id: "delay",
                    title: delivery ? "Shop not ready (10+ min · no penalty)" : "Customer not here (5+ min · no penalty)",
                    systemImage: "hourglass"
                ) { Task { if delivery { await d.shopDelayRelease() } else { await d.riderNoShow() } } })
            }
            actions.append(BucksSheetAction(
                id: "handback",
                title: delivery ? "Can't collect it? Hand back" : "Customer not here? Hand back",
                systemImage: "xmark.circle",
                destructive: true
            ) { cancel = true })
        } else if d.enabled && delivery {
            actions.append(BucksSheetAction(
                id: "failed",
                title: "Customer unreachable · mark failed",
                systemImage: "exclamationmark.triangle",
                destructive: true
            ) { failedAsk = true })
        }
        return BucksActionSheet(title: "Having a problem?", actions: actions)
    }
}
