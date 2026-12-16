import SwiftUI
import BucksCore

/// One open item for the Home Activity pill: instant ride, buyer order, shop/vendor order, Phase 2 booking/vehicle job, or invite.
struct ActivityItem: Identifiable, Hashable {
    let id: String
    let icon: String
    let title: String
    let status: String
    let route: Route
    var needsYou: Bool = false
}

private let openOrderStatuses: Set<String> = ["PLACED", "ACCEPTED", "READY", "PICKED_UP", "SHIPPED"]
private let openBookingStatuses: Set<String> = ["OPEN", "OFFERED", "BOOKED", "IN_PROGRESS"]
private let openVehicleJobStatuses: Set<String> = ["OFFERED", "BOOKED", "IN_PROGRESS"]

/// True when a buyer order is active and (if `PLACED`) its accept window hasn't lapsed yet.
func isOrderStillWaiting(status: String, acceptBy: String, nowMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)) -> Bool {
    guard openOrderStatuses.contains(status) else { return false }
    if status != "PLACED" { return true }
    let ms = epochMillis(acceptBy)
    return ms == 0 || ms >= nowMs
}

func isBookingActive(_ status: String) -> Bool { openBookingStatuses.contains(status) }
func isVehicleJobActive(_ status: String) -> Bool { openVehicleJobStatuses.contains(status) }

/// Collects every open ride, buyer order, vendor order, Phase 2 booking/job, and pending invite for Home's Activity pill.
@MainActor
func activityItems(_ session: AppSession) -> [ActivityItem] {
    var items: [ActivityItem] = []
    let me = session.me?.id
    if let r = session.dispatch.ride, let route = Route.ride(for: r.status) {
        let text: String? = switch r.status {
        case .searching: "Finding a driver"
        case .noDriver: "No driver yet"
        case .matched: "Driver on the way · \(max(0, r.etaMin)) min"
        case .arrived: "Your driver is here"
        case .inRide: "On your trip"
        case .completed: "Pay ₹\(r.fare)"
        default: nil
        }
        if let text {
            items.append(ActivityItem(
                id: "ride",
                icon: r.kind.systemImage,
                title: "Ride to \(r.dest.name)",
                status: text,
                route: route,
                needsYou: r.status == .arrived || r.status == .completed
            ))
        }
    }

    let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
    for o in session.commerce.myOrders where (me == nil || o.buyerId == me) && isOrderStillWaiting(status: o.status, acceptBy: o.acceptBy, nowMs: nowMs) {
        let shop = session.commerce.titleOf(o.listingId)
        let pickup = o.deliveryMode == "PICKUP"
        let text: String = switch o.status {
        case "PLACED": "Waiting for \(shop) to accept"
        case "ACCEPTED": o.deliveryMode == "SHIP" ? "Accepted, getting ready to ship" : "Accepted, being prepared"
        case "READY": pickup ? "Ready to collect" : "Ready, driver on the way"
        case "PICKED_UP": "On its way to you"
        case "SHIPPED": "Shipped"
        default: o.status.lowercased()
        }
        items.append(ActivityItem(
            id: "order-\(o.id)",
            icon: "storefront.fill",
            title: "Order from \(shop)",
            status: text,
            route: .order(o.id),
            needsYou: o.status == "READY" && pickup
        ))
    }

    for a in session.listings.activity where a.ordersWaiting > 0 || a.ordersActive > 0 {
        let text: String
        if a.ordersWaiting > 0 && a.ordersActive > 0 {
            text = "\(a.ordersWaiting) waiting · \(a.ordersActive) active"
        } else if a.ordersWaiting > 0 {
            text = "\(a.ordersWaiting) waiting to accept"
        } else {
            text = "\(a.ordersActive) active \(a.ordersActive == 1 ? "order" : "orders")"
        }
        items.append(ActivityItem(
            id: "vendor-\(a.listingId)",
            icon: "bag.fill",
            title: a.title,
            status: text,
            route: .vendorOrders(a.listingId),
            needsYou: a.ordersWaiting > 0
        ))
    }

    for b in session.listings.bookings where isBookingActive(b.status) {
        let dest = !b.dropLabel.isEmpty ? b.dropLabel : (!b.pickupLabel.isEmpty ? b.pickupLabel : b.use)
        items.append(ActivityItem(
            id: "booking-\(b.id)",
            icon: "shippingbox.fill",
            title: "Booking · \(dest)",
            status: b.status.lowercased().replacingOccurrences(of: "_", with: " "),
            route: .booking(b.id),
            needsYou: b.status == "OFFERED"
        ))
    }

    for j in session.listings.vehicleJobs where isVehicleJobActive(j.status) {
        let label = !j.plate.isEmpty ? j.plate : j.use
        items.append(ActivityItem(
            id: "vjob-\(j.id)",
            icon: "car.fill",
            title: "Vehicle job · \(label)",
            status: j.status.lowercased().replacingOccurrences(of: "_", with: " "),
            route: .vehicleJobs,
            needsYou: j.status == "OFFERED"
        ))
    }

    if session.listings.pendingCount > 0 {
        let n = session.listings.pendingCount
        items.append(ActivityItem(
            id: "invites",
            icon: "envelope.fill",
            title: "Team invites",
            status: "\(n) awaiting your response",
            route: .invites,
            needsYou: true
        ))
    }

    return items
}

/// Docked Activity pill on Home: summarizes what is open and opens it (or `ActivitySheet` when multiple exist).
struct ActivityFab: View {
    let items: [ActivityItem]
    let action: () -> Void

    var body: some View {
        if let first = items.first {
            let one = items.count == 1
            let title = one ? first.title : "Your activity"
            let sub = one ? first.status : "\(items.count) in progress"
            Button(action: action) {
                HStack(spacing: 10) {
                    Image(systemName: first.icon)
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(BucksColor.onPrimaryContainer)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(title).bucks(.labelLarge).foregroundStyle(BucksColor.onPrimaryContainer).lineLimit(1)
                        Text(sub).bucks(.labelSmall).foregroundStyle(BucksColor.onPrimaryContainer.opacity(0.85)).lineLimit(1)
                    }
                }
                .padding(.horizontal, 16).padding(.vertical, 10)
                .frame(maxWidth: 236, minHeight: 56, alignment: .leading)
                .background(Capsule(style: .continuous).fill(BucksColor.primaryContainer))
                .shadow(color: .black.opacity(0.24), radius: 8, y: 4)
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .breathe(items.contains { $0.needsYou }, amount: 0.03, period: 1.2)
            .accessibilityLabel(one ? "\(first.title), \(first.status)" : "\(items.count) activities in progress")
        }
    }
}

/// Every open ride, order, booking, vehicle job, and invite; tap any row to open it.
struct ActivitySheet: View {
    let items: [ActivityItem]
    let onOpen: (ActivityItem) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Muted("Tap any item to see where it stands.").padding(.bottom, 10)
                    ForEach(items) { a in
                        Button { onOpen(a) } label: {
                            HStack(spacing: 12) {
                                Avatar(systemImage: a.icon, size: 44)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(a.title).bucks(.titleSmall).foregroundStyle(BucksColor.onSurface).lineLimit(1)
                                    Muted(a.status, maxLines: 2)
                                }.frame(maxWidth: .infinity, alignment: .leading)
                                Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(BucksColor.onSurfaceVariant)
                            }
                            .padding(.vertical, 10)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        BucksDivider()
                    }
                }
                .padding(.horizontal, Gutter).padding(.bottom, 24)
            }
            .navigationTitle("Your activity")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
        }
        .bucksSheet(.medium)
    }
}
