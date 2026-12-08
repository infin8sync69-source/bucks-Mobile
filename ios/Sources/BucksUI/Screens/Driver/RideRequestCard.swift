import SwiftUI
import BucksCore

/// The incoming request card, shown over whichever screen a driver on duty is on. Accept before the countdown runs out; the bar on the
/// button drains with it while the label stays a solid, readable colour. The request details are announced when they appear; the
/// countdown is not (it would be read every second). `busy`: the claim is with the server.
struct RideRequestCard: View {
    var dr: DriverRide
    var busy: Bool
    var onAccept: () -> Void
    var onDecline: () -> Void

    private var urgent: Bool { dr.secondsLeft <= 5 }
    /// Bikes carry goods only, so a bike request is always a delivery: pick up at the shop, drop at the customer.
    private var delivery: Bool { dr.kind == .bike }
    private var summary: String { delivery ? "New delivery request" : "New \(dr.kind.label) ride request" }

    // Glass "ride request" board: a solid white card at the bottom (body text never sits on clear glass), the countdown ring, the
    // fare, the route, then Decline and Accept (the commit button, in the theme colour), Accept twice as wide.
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                countdown
                VStack(alignment: .leading, spacing: 2) {
                    Text(summary).glass(.bodyStrong).foregroundStyle(BucksColor.onSurface).fixedSize(horizontal: false, vertical: true)
                    Muted("\(delivery ? "Shop" : "Pickup") \(driverMetres(dr.pickupKm)) away · drop \(dr.km) km", maxLines: 2)
                }.frame(maxWidth: .infinity, alignment: .leading)
                AnimatedAmount(dr.fare, prefix: "₹", style: .headlineSmall)
            }
            // Never taller than the screen: the details scroll, the buttons stay put.
            ViewThatFits(in: .vertical) {
                details
                ScrollView { details }
            }
            HStack(spacing: 10) {
                Button(action: onDecline) {
                    Text("Decline").font(.bucks(.labelLarge)).fontWeight(.heavy).foregroundStyle(BucksColor.onSecondaryContainer)
                        .frame(maxWidth: .infinity, minHeight: 56).background(Capsule().fill(BucksColor.secondaryContainer)).contentShape(Capsule())
                }
                .buttonStyle(.plain).frame(maxWidth: .infinity).layoutPriority(1)
                .accessibilityLabel("Decline this request")
                acceptButton.frame(maxWidth: .infinity).layoutPriority(2)
                    .frame(minWidth: 0)
            }
        }
        .padding(18)
        .background(RoundedRectangle(cornerRadius: 32, style: .continuous).fill(BucksColor.surface).shadow(color: .black.opacity(0.2), radius: 20, y: -8))
        .frame(maxWidth: 520)
        .padding(.horizontal, BucksSpace.s).padding(.bottom, BucksSpace.s)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        .popIn()
        .onAppear { announce() }
    }

    /// Seconds left inside a ring that empties with them (15 s per request).
    private var countdown: some View {
        let frac = CGFloat(min(max(Double(dr.secondsLeft) / 15, 0), 1))
        return ZStack {
            Circle().stroke(BucksColor.outlineVariant, lineWidth: 5)
            Circle().trim(from: 0, to: frac).stroke(urgent ? BucksColor.bad : BucksColor.onSurface, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                .rotationEffect(.degrees(-90)).animation(.linear(duration: 1), value: dr.secondsLeft)
            Text("\(dr.secondsLeft)s").bucks(.titleSmall).fontWeight(.heavy).foregroundStyle(BucksColor.onSurface).monospacedDigit()
        }
        .frame(width: 52, height: 52)
        .accessibilityHidden(true)
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 0) {
            if delivery { Text("Delivery for \(driverBeforeDot(dr.pickupAt))").bucks(.titleSmall).foregroundStyle(BucksColor.onSurface).padding(.bottom, 8) }
            RoutePoints(pickup: delivery ? "Collect at \(dr.pickupAt)" : dr.pickupAt, drop: delivery ? "Deliver to \(dr.dropAt)" : dr.dropAt)
            HStack(spacing: 10) {
                Avatar(initials: initials(dr.customer), size: 36)
                VStack(alignment: .leading, spacing: 0) {
                    Text(dr.customer).bucks(.titleSmall).foregroundStyle(BucksColor.onSurface)
                    TrustBadge(up: dr.customerTrust.up, down: dr.customerTrust.down, compact: true)
                }
            }.padding(.top, 10)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(summary)
    }

    private var acceptButton: some View {
        Button {
            Haptics.tap(); onAccept()
        } label: {
            Text(busy ? "Accepting…" : delivery ? "Accept delivery" : "Accept ride").font(.bucks(.labelLarge)).fontWeight(.heavy).foregroundStyle(BucksColor.onAccent)
                .lineLimit(2).multilineTextAlignment(.center)
                .frame(maxWidth: .infinity, minHeight: 56)
                .background(Capsule().fill(BucksColor.accent))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain).disabled(busy)
        .breathe(amount: urgent ? 0.035 : 0.015, period: urgent ? 0.45 : 0.9)
        .accessibilityLabel(busy ? "Accepting" : "Accept this request, \(dr.secondsLeft) seconds left")
    }

    private func announce() {
        AccessibilityNotification.Announcement(summary).post()
    }
}
