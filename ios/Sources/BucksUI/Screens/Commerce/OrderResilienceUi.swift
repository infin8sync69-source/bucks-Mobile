import SwiftUI
import BucksCore

/// Plain-language 4-step visual progress strip (Icon + Color + Text for low-tech accessibility).
struct OrderStepStrip: View {
    let status: String
    let mode: String

    private var failed: Bool { ["REJECTED", "CANCELLED", "DELIVERY_FAILED"].contains(status) }
    private var activeIdx: Int {
        switch status {
        case "PLACED", "FINDING_RIDER": 0
        case "ACCEPTED": 1
        case "READY", "PICKED_UP", "SHIPPED": 2
        case "DELIVERED": 3
        default: -1
        }
    }

    var body: some View {
        let steps: [(String, String, Bool)] = [
            ("doc.text", "1 Ordered", ["PLACED", "FINDING_RIDER", "ACCEPTED", "READY", "PICKED_UP", "SHIPPED", "DELIVERED"].contains(status)),
            ("checkmark.circle", "2 Confirmed", ["ACCEPTED", "READY", "PICKED_UP", "SHIPPED", "DELIVERED"].contains(status)),
            (mode == "PICKUP" ? "storefront" : "bicycle", mode == "PICKUP" ? "3 Ready" : (mode == "SHIP" ? "3 Shipped" : "3 On way"), ["READY", "PICKED_UP", "SHIPPED", "DELIVERED"].contains(status)),
            ("checkmark.circle.fill", "4 Done", status == "DELIVERED"),
        ]
        HStack(spacing: 4) {
            ForEach(Array(steps.enumerated()), id: \.offset) { idx, item in
                let current = idx == activeIdx
                let tint: Color = failed ? BucksColor.bad.opacity(0.7) : current ? BucksColor.primary : item.2 ? BucksColor.good : BucksColor.onSurfaceVariant.opacity(0.45)
                VStack(spacing: 4) {
                    Image(systemName: item.0)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(tint)
                        .frame(width: 34, height: 34)
                        .background(Circle().fill(tint.opacity((current || item.2) ? 0.16 : 0.08)))
                    Text(item.1)
                        .font(.bucks(.labelSmall))
                        .fontWeight(current ? .heavy : .medium)
                        .foregroundStyle(tint)
                        .lineLimit(1)
                }.frame(maxWidth: .infinity)
            }
        }
        .padding(.vertical, 12).padding(.horizontal, 8)
        .background(RoundedRectangle(cornerRadius: 16).fill(BucksColor.surfaceContainerLow))
    }
}

/// Live supply banner for shops so they see nearby bikes/autos before accepting.
struct DeliverySupplyBanner: View {
    let supply: DeliverySupply?
    var body: some View {
        if let supply {
            let hasAny = supply.total > 0
            let bg = hasAny ? BucksColor.goodTint : BucksColor.warnTint
            let fg = hasAny ? BucksColor.good : BucksColor.warn
            let icon = hasAny ? "bicycle" : "exclamationmark.triangle.fill"
            let text: String = {
                if !hasAny { return "No riders online nearby — deliver yourself or ask customer to pick up." }
                var parts: [String] = []
                if supply.onlineBikes > 0 { parts.append("\(supply.onlineBikes) bike\(supply.onlineBikes == 1 ? "" : "s")") }
                if supply.onlineAutos > 0 { parts.append("\(supply.onlineAutos) auto\(supply.onlineAutos == 1 ? "" : "s")") }
                let dist = supply.nearestKm.map { " (\($0) km)" } ?? ""
                return parts.joined(separator: " · ") + " online nearby" + dist
            }()
            HStack(spacing: 8) {
                Image(systemName: icon).font(.system(size: 16)).foregroundStyle(fg)
                Text(text).font(.bucks(.bodySmall)).fontWeight(.semibold).foregroundStyle(fg).frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 12).padding(.vertical, 10)
            .background(RoundedRectangle(cornerRadius: 14).fill(bg))
        }
    }
}

/// Prominent landmark/gate note card shared between customer, shop, and delivery driver/provider.
struct LocationNoteCard: View {
    let note: String
    var canEdit = true
    let onEdit: () -> Void
    var body: some View {
        BucksCard {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "signpost.right.fill").font(.system(size: 20)).foregroundStyle(BucksColor.primary)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Landmark / Gate directions").font(.bucks(.titleSmall)).fontWeight(.bold).foregroundStyle(BucksColor.onSurface)
                    Text(note.isEmpty ? "Add gate colour, floor, or nearby landmark so the driver finds you easily." : note)
                        .bucks(.bodyMedium)
                        .foregroundStyle(note.isEmpty ? BucksColor.onSurfaceVariant : BucksColor.onSurface)
                }.frame(maxWidth: .infinity, alignment: .leading)
                if canEdit {
                    Button(action: onEdit) {
                        Text(note.isEmpty ? "Add" : "Edit").bucks(.labelLarge).foregroundStyle(BucksColor.primary).frame(minHeight: 48)
                    }.buttonStyle(.plain)
                }
            }
        }
    }
}

struct LocationNoteSheet: View {
    let initial: String
    let busy: Bool
    let onSave: (String) -> Void
    @State private var text: String
    init(initial: String, busy: Bool, onSave: @escaping (String) -> Void) {
        self.initial = initial; self.busy = busy; self.onSave = onSave
        _text = State(initialValue: initial)
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Confirm exact location").bucks(.titleLarge).foregroundStyle(BucksColor.onSurface)
            Muted("Write a landmark, gate colour, floor, or call hint. Shared live with the shop and rider.")
            BucksField(Binding(get: { text }, set: { text = String($0.prefix(260)) }),
                       label: "Landmark / gate note", placeholder: "Landmark / gate note", singleLine: false, minLines: 3)
            PrimaryButton(busy ? "Saving…" : "Save directions", enabled: !busy) { onSave(text.trimmingCharacters(in: .whitespacesAndNewlines)) }
                .frame(minHeight: 52)
            Spacer(minLength: 0)
        }
        .padding(Gutter).padding(.top, 16)
        .background(BucksColor.surface.ignoresSafeArea())
        .presentationDetents([.medium])
    }
}

/// Private 4-digit delivery PIN shown ONLY to the buyer for shop self-delivery handover.
struct SelfDeliveryPinCard: View {
    let pin: String
    var body: some View {
        BucksCard {
            HStack(spacing: 12) {
                Image(systemName: "number.square.fill").font(.system(size: 28)).foregroundStyle(BucksColor.primary)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Your delivery PIN").font(.bucks(.titleMedium)).fontWeight(.bold).foregroundStyle(BucksColor.onSurface)
                    Muted("Read this code only when the shop hands over your order.")
                }.frame(maxWidth: .infinity, alignment: .leading)
                Text(pin).font(.bucks(.headlineSmall)).fontWeight(.heavy).kerning(3).foregroundStyle(BucksColor.primary)
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .background(RoundedRectangle(cornerRadius: 12).fill(BucksColor.primary.opacity(0.12)))
            }
        }
    }
}

/// Context-smart Accept sheet: shows the 2 most relevant options first, tucking rare choices behind "More options".
struct SmartAcceptSheet: View {
    let supply: DeliverySupply?
    let busy: Bool
    let onChoice: (String) -> Void
    let onReject: () -> Void
    @State private var showMore = false

    private var noRiders: Bool { (supply?.total ?? 1) == 0 }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                Text("How do you want to deliver?").bucks(.titleLarge).foregroundStyle(BucksColor.onSurface)
                DeliverySupplyBanner(supply: supply)
                if noRiders {
                    choice("shippingbox.fill", "I'll deliver myself", "No riders nearby right now. Ask customer for their 4-digit PIN at handover.", recommended: true) { onChoice("SELF_DELIVERY") }
                    choice("storefront.fill", "Ask customer to pick up (₹0 fee)", "Customer can switch to Self-pickup free or cancel with no penalty.") { onChoice("OFFER_PICKUP") }
                } else {
                    choice("hourglass", "Find a rider first (Best for food)", "We ring riders before you start cooking. Once one accepts, your phone rings.", recommended: true) { onChoice("FIND_RIDER_FIRST") }
                    choice("shippingbox.fill", "I'll deliver myself", "No fleet bike needed. Ask the customer for their 4-digit PIN at the door.") { onChoice("SELF_DELIVERY") }
                }
                Button { withAnimation(.easeOut(duration: 0.2)) { showMore.toggle() } } label: {
                    HStack(spacing: 6) {
                        Text(showMore ? "Hide extra options" : "More delivery options").bucks(.labelLarge)
                        Image(systemName: showMore ? "chevron.up" : "chevron.down").font(.system(size: 12, weight: .semibold))
                    }
                    .foregroundStyle(BucksColor.primary)
                    .frame(maxWidth: .infinity, minHeight: 48)
                }.buttonStyle(.plain)
                if showMore {
                    if noRiders {
                        choice("hourglass", "Wait & find a rider first", "Hold cooking until a rider comes online and accepts.") { onChoice("FIND_RIDER_FIRST") }
                        choice("bicycle", "Accept & keep ringing riders", "Start preparing now while we keep ringing nearby riders.") { onChoice("AUTO_DELIVERY") }
                    } else {
                        choice("bicycle", "Accept & find rider now", "Start preparing immediately while riders are rung.") { onChoice("AUTO_DELIVERY") }
                        choice("storefront.fill", "Ask customer to pick up (₹0 fee)", "Customer can switch to Self-pickup free or cancel with no penalty.") { onChoice("OFFER_PICKUP") }
                    }
                }
                Button(action: onReject) {
                    HStack { Image(systemName: "xmark"); Text("Reject order") }
                        .font(.bucks(.titleSmall)).foregroundStyle(BucksColor.error)
                        .frame(maxWidth: .infinity, minHeight: 52)
                }.buttonStyle(.plain).disabled(busy)
            }.padding(Gutter).padding(.top, 12).padding(.bottom, 28)
        }
        .background(BucksColor.surface.ignoresSafeArea())
        .presentationDetents([.large])
    }

    private func choice(_ icon: String, _ title: String, _ subtitle: String, recommended: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon).font(.system(size: 22)).foregroundStyle(BucksColor.primary).frame(width: 28)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.bucks(.titleSmall)).fontWeight(.bold).foregroundStyle(BucksColor.onSurface)
                    Muted(subtitle)
                }.frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.right").foregroundStyle(BucksColor.onSurfaceVariant)
            }
            .padding(14).frame(minHeight: 56)
            .background(RoundedRectangle(cornerRadius: 16).fill(recommended ? BucksColor.primary.opacity(0.08) : BucksColor.surface))
            .overlay(RoundedRectangle(cornerRadius: 16).stroke(recommended ? BucksColor.primary : BucksColor.outline, lineWidth: recommended ? 2 : 1))
        }.buttonStyle(.plain).disabled(busy)
    }
}

/// Assign an order to any owner or admin on the shop's team.
struct AssignAdminSheet: View {
    let admins: [TeamAdmin]
    let currentId: String?
    let busy: Bool
    let onAssign: (TeamAdmin) -> Void
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                Text("Assign admin to handle").bucks(.titleLarge).foregroundStyle(BucksColor.onSurface)
                Muted("We send them a loud alert so this order doesn't get missed.").padding(.bottom, 4)
                if admins.isEmpty { Muted("No other owners or admins on this shop yet. Add one under Team.") }
                ForEach(admins) { a in
                    let selected = a.profileId == currentId
                    Button { onAssign(a) } label: {
                        HStack(spacing: 12) {
                            Avatar(initials: initials(a.name), size: 38)
                            VStack(alignment: .leading, spacing: 0) {
                                Text(a.name).font(.bucks(.titleSmall)).fontWeight(.bold).foregroundStyle(BucksColor.onSurface)
                                Muted(a.role == "OWNER" ? "Owner" : "Admin")
                            }.frame(maxWidth: .infinity, alignment: .leading)
                            if selected { PillGood("Assigned") } else { Image(systemName: "bell.badge.fill").foregroundStyle(BucksColor.primary) }
                        }
                        .padding(.horizontal, 14).padding(.vertical, 12).frame(minHeight: 52)
                        .overlay(RoundedRectangle(cornerRadius: 14).stroke(selected ? BucksColor.primary : BucksColor.outline, lineWidth: 1))
                    }.buttonStyle(.plain).disabled(busy)
                }
            }.padding(Gutter).padding(.top, 12).padding(.bottom, 28)
        }
        .background(BucksColor.surface.ignoresSafeArea())
        .presentationDetents([.medium, .large])
    }
}

/// Shop flags unavailable items so the buyer can confirm the reduced total or cancel free.
struct UnavailableItemsSheet: View {
    let order: CloudOrderRow
    let busy: Bool
    let onSend: ([String], String) -> Void
    @State private var picked: Set<String> = []
    @State private var note = ""
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                Text("Item not available?").bucks(.titleLarge).foregroundStyle(BucksColor.onSurface)
                Muted("Tap what's out of stock. The customer gets a choice to continue with the lower bill or cancel free.")
                ForEach(Array(order.lines.enumerated()), id: \.offset) { _, ln in
                    let on = picked.contains(ln.itemId)
                    Button {
                        if ln.itemId.isEmpty { return }
                        if on { picked.remove(ln.itemId) } else { picked.insert(ln.itemId) }
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: on ? "checkmark.square.fill" : "square").font(.system(size: 20)).foregroundStyle(on ? BucksColor.primary : BucksColor.onSurfaceVariant)
                            Text("\(ln.qty) × \(ln.name)").bucks(.bodyLarge).foregroundStyle(BucksColor.onSurface).frame(maxWidth: .infinity, alignment: .leading)
                            Text(rupees(ln.price * ln.qty)).bucks(.titleSmall).foregroundStyle(BucksColor.onSurface)
                        }.padding(.vertical, 10).frame(minHeight: 48).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
                BucksField(Binding(get: { note }, set: { note = String($0.prefix(200)) }), label: "Short note (optional)", placeholder: "Short note")
                PrimaryButton(busy ? "Sending…" : "Send update to customer", enabled: !picked.isEmpty && !busy) {
                    onSend(Array(picked), note.trimmingCharacters(in: .whitespacesAndNewlines))
                }.frame(minHeight: 52).padding(.top, 8)
            }.padding(Gutter).padding(.top, 12).padding(.bottom, 28)
        }
        .background(BucksColor.surface.ignoresSafeArea())
        .presentationDetents([.large])
    }
}

/// Shop enters the customer's private 4-digit PIN to complete self-delivery.
struct SelfDeliveryPinSheet: View {
    let busy: Bool
    let onSubmit: (String) -> Void
    @State private var pin = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Enter customer PIN").bucks(.titleLarge).foregroundStyle(BucksColor.onSurface)
            Muted("Ask the customer for the 4-digit code on their order screen.")
            BucksField(Binding(get: { pin }, set: { v in pin = String(v.filter(\.isNumber).prefix(4)) }), label: "4-digit PIN", placeholder: "1234", keyboard: .number)
            PrimaryButton(busy ? "Checking…" : "Complete delivery", enabled: pin.count == 4 && !busy) { onSubmit(pin) }
                .frame(minHeight: 52)
            Spacer(minLength: 0)
        }
        .padding(Gutter).padding(.top, 16)
        .background(BucksColor.surface.ignoresSafeArea())
        .presentationDetents([.medium])
    }
}

/// Buyer action card when the shop asked them to pick up (₹0 delivery fee).
struct PickupOfferBanner: View {
    let busy: Bool
    let onAccept: () -> Void
    let onDecline: () -> Void
    var body: some View {
        BucksCard {
            HStack(spacing: 10) {
                Image(systemName: "storefront.fill").font(.system(size: 24)).foregroundStyle(BucksColor.warn)
                VStack(alignment: .leading, spacing: 2) {
                    Text("No rider nearby — can you pick up?").font(.bucks(.titleMedium)).fontWeight(.bold).foregroundStyle(BucksColor.onSurface)
                    Muted("Switch to Self-pickup with ₹0 delivery fee, or cancel free.")
                }
            }
            HStack(spacing: 8) {
                PrimaryButton("Pick up (₹0)", enabled: !busy, action: onAccept).frame(maxWidth: .infinity, minHeight: 52)
                GhostButton("Cancel free", enabled: !busy, action: onDecline).frame(maxWidth: .infinity, minHeight: 52)
            }.padding(.top, 10)
        }
    }
}

/// Buyer action card when the shop flagged unavailable items.
struct ItemChangeBanner: View {
    let offer: ItemChangeOffer
    let busy: Bool
    let onAccept: () -> Void
    let onCancel: () -> Void
    var body: some View {
        BucksCard {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "shippingbox.fill").font(.system(size: 22)).foregroundStyle(BucksColor.warn)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Item out of stock").font(.bucks(.titleMedium)).fontWeight(.bold).foregroundStyle(BucksColor.onSurface)
                    Text("Unavailable: \(offer.removedNames.joined(separator: ", "))").bucks(.bodyMedium).foregroundStyle(BucksColor.onSurface)
                    if !offer.note.isEmpty { Muted(offer.note).padding(.top, 2) }
                    if offer.keptCount > 0 { Muted("New total for remaining items: \(rupees(offer.newSubtotal))").padding(.top, 4) }
                }
            }
            HStack(spacing: 8) {
                if offer.keptCount > 0 { PrimaryButton("Accept \(rupees(offer.newSubtotal))", enabled: !busy, action: onAccept).frame(maxWidth: .infinity, minHeight: 52) }
                GhostButton("Cancel free", enabled: !busy, action: onCancel).frame(maxWidth: .infinity, minHeight: 52)
            }.padding(.top, 10)
        }
    }
}

/// Buyer escape hatch when waiting too long, no rider found, or shipping overdue.
struct BuyerEscapePanel: View {
    let canBoost: Bool
    let canPickup: Bool
    let boostTotal: Int
    let busy: Bool
    let onBoost: (Int) -> Void
    let onPickup: () -> Void
    let onCancel: () -> Void
    var body: some View {
        BucksCard {
            HStack(spacing: 10) {
                Image(systemName: "headphones.circle.fill").font(.system(size: 24)).foregroundStyle(BucksColor.warn)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Waiting longer than expected?").font(.bucks(.titleMedium)).fontWeight(.bold).foregroundStyle(BucksColor.onSurface)
                    Muted(canBoost ? "Add a quick tip to attract riders, switch to Pickup, or cancel free." : "You can switch to Pickup or cancel free right now.")
                }
            }
            if canBoost {
                HStack(spacing: 8) {
                    ForEach([10, 20, 30], id: \.self) { amt in
                        SmallButton("+₹\(amt)", tonal: true, enabled: !busy && boostTotal + amt <= 150) { onBoost(amt) }.frame(maxWidth: .infinity, minHeight: 48)
                    }
                }.padding(.top, 10)
            }
            HStack(spacing: 8) {
                if canPickup { PrimaryButton("Pickup (₹0)", enabled: !busy, action: onPickup).frame(maxWidth: .infinity, minHeight: 52) }
                BadButton("Cancel free", enabled: !busy, action: onCancel).frame(maxWidth: .infinity, minHeight: 52)
            }.padding(.top, 10)
        }
    }
}

private let issueOptions: [(code: String, label: String)] = [
    ("PAYMENT_ISSUE", "Payment issue"),
    ("DELIVERY_FAILED", "Delivery problem"),
    ("LATE_SHIPMENT", "Shipping late"),
    ("ITEM_UNAVAILABLE", "Item missing / wrong"),
]

struct ReportIssueSheet: View {
    let busy: Bool
    let onSubmit: (String, String) -> Void
    @State private var issue = "PAYMENT_ISSUE"
    @State private var note = ""
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                Text("Report an issue").bucks(.titleLarge).foregroundStyle(BucksColor.onSurface)
                Muted("We notify the other side straight away and flag this order.")
                ForEach(issueOptions, id: \.code) { opt in
                    Button { issue = opt.code } label: {
                        HStack(spacing: 10) {
                            Image(systemName: issue == opt.code ? "largecircle.fill.circle" : "circle").font(.system(size: 20)).foregroundStyle(BucksColor.primary)
                            Text(opt.label).bucks(.bodyLarge).foregroundStyle(BucksColor.onSurface)
                            Spacer()
                        }
                        .padding(.horizontal, 12).padding(.vertical, 10).frame(minHeight: 48)
                        .overlay(RoundedRectangle(cornerRadius: 12).stroke(issue == opt.code ? BucksColor.primary : BucksColor.outline, lineWidth: 1))
                    }.buttonStyle(.plain)
                }
                BucksField(Binding(get: { note }, set: { note = String($0.prefix(300)) }), label: "Tell us briefly (optional)", placeholder: "What happened?")
                PrimaryButton(busy ? "Sending…" : "Send report", enabled: !busy) { onSubmit(issue, note.trimmingCharacters(in: .whitespacesAndNewlines)) }
                    .frame(minHeight: 52).padding(.top, 8)
            }.padding(Gutter).padding(.top, 12).padding(.bottom, 28)
        }
        .background(BucksColor.surface.ignoresSafeArea())
        .presentationDetents([.large])
    }
}

/// Optional note input before calling resolve_order_issue.
struct ResolveIssueSheet: View {
    let busy: Bool
    let onSubmit: (String) -> Void
    @State private var note = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Mark issue resolved").bucks(.titleLarge).foregroundStyle(BucksColor.onSurface)
            Muted("Add an optional note explaining how this issue was resolved.")
            BucksField(Binding(get: { note }, set: { note = String($0.prefix(300)) }),
                       label: "Resolution note (optional)", placeholder: "e.g. Refund sent via UPI", singleLine: false, minLines: 2)
            PrimaryButton(busy ? "Updating…" : "Mark resolved", enabled: !busy) {
                onSubmit(note.trimmingCharacters(in: .whitespacesAndNewlines))
            }.frame(minHeight: 52)
            Spacer(minLength: 0)
        }
        .padding(Gutter).padding(.top, 16)
        .background(BucksColor.surface.ignoresSafeArea())
        .presentationDetents([.medium])
    }
}

/// Displays active order issue banner so both sides see it clearly.
struct IssueFlagBanner: View {
    let issueFlag: String?
    let issueNote: String
    var body: some View {
        if let flag = issueFlag, !flag.isEmpty {
            let title: String = switch flag {
            case "PAYMENT_ISSUE": "Payment issue reported"
            case "DELIVERY_FAILED": "Delivery attempt failed"
            case "LATE_SHIPMENT": "Shipping overdue (> 48h)"
            case "ITEM_UNAVAILABLE": "Item unavailable"
            case "SHOP_NO_RESPONSE": "Shop did not respond in time"
            default: "Order needs attention"
            }
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "exclamationmark.circle.fill").font(.system(size: 18)).foregroundStyle(BucksColor.bad)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.bucks(.titleSmall)).fontWeight(.bold).foregroundStyle(BucksColor.bad)
                    if !issueNote.isEmpty { Text(issueNote).bucks(.bodySmall).foregroundStyle(BucksColor.bad) }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 14).fill(BucksColor.badTint))
        }
    }
}
