import SwiftUI
import BucksCore

/// Choose your ride (ride_picker.sql): the free autos or cabs near the pick-up, nearest first, each with its vehicle number (last 4),
/// how far it is, its rate and the fare for this trip. Tick drivers to ring only them; with no ticks the booking rings all of them,
/// and whoever accepts first takes the trip. Shows nothing while the server gives no list (the booking then rings everyone, as before).
struct RideOptionsList: View {
    @Environment(AppSession.self) private var session
    let kind: VehicleKind
    let km: Double

    var body: some View {
        let options = session.dispatch.rideOptions.filter { $0.vehicle == kind }
        let picked = session.dispatch.picks
        if !options.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline) {
                    Text("\(options.count) \(options.count == 1 ? kind.label.lowercased() : kind.label.lowercased() + "s") free near you")
                        .bucks(.titleSmall).fontWeight(.bold).foregroundStyle(BucksColor.onSurface).accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 8)
                    if !picked.isEmpty {
                        Button { session.dispatch.clearPicks() } label: {
                            Text("Clear").bucks(.labelLarge).foregroundStyle(BucksColor.primary).frame(minHeight: 44).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                }
                Text(picked.isEmpty ? "Ring all of them, or tick the ones you want. The first to accept picks you up."
                                    : "Only the \(picked.count) you ticked will be rung. The first to accept picks you up.")
                    .bucks(.bodySmall).foregroundStyle(BucksColor.onSurfaceVariant)
                ScrollView {
                    VStack(spacing: 6) { ForEach(options) { row($0, on: picked.contains($0.pick)) } }
                }
                .frame(maxHeight: options.count > 3 ? 220 : nil)
                .scrollBounceBehavior(.basedOnSize)
            }
        }
    }

    private func row(_ o: RideOption, on: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        let fare = o.fare(km: km)
        return Button { session.dispatch.togglePick(o.pick) } label: {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(BucksColor.onSurface.opacity(on ? 0 : 0.3), lineWidth: 2)
                    if on {
                        RoundedRectangle(cornerRadius: 6, style: .continuous).fill(BucksColor.onSurface)
                        Image(systemName: "checkmark").font(.system(size: 11, weight: .heavy)).foregroundStyle(BucksColor.surface)
                    }
                }.frame(width: 22, height: 22)
                Image(systemName: o.vehicle.systemImage).font(.system(size: 20)).foregroundStyle(BucksColor.onSurface).frame(width: 28)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(o.model.isEmpty ? o.vehicle.label : o.model).bucks(.titleSmall).fontWeight(.semibold).foregroundStyle(BucksColor.onSurface).lineLimit(1)
                        Text(o.plate).bucks(.labelSmall).monospacedDigit().foregroundStyle(BucksColor.onSurfaceVariant)
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(Capsule().fill(BucksColor.onSurface.opacity(0.06)))
                    }
                    Text(detail(o)).bucks(.bodySmall).foregroundStyle(BucksColor.onSurfaceVariant).lineLimit(1)
                }.frame(maxWidth: .infinity, alignment: .leading)
                VStack(alignment: .trailing, spacing: 2) {
                    Text("₹\(fare)").bucks(.titleSmall).fontWeight(.bold).foregroundStyle(BucksColor.onSurface)
                    Text("₹\(o.base) + ₹\(o.perKm)/km").bucks(.labelSmall).foregroundStyle(BucksColor.onSurfaceVariant)
                }
            }
            .padding(.vertical, 10).padding(.horizontal, 12)
            .background(shape.fill(on ? BucksColor.surfaceVariant : .clear))
            .overlay(shape.strokeBorder(on ? BucksColor.onSurface : BucksColor.onSurface.opacity(0.08), lineWidth: on ? 2 : 1))
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(o.model.isEmpty ? o.vehicle.label : o.model), number ending \(o.plate.suffix(4)). \(detail(o)). ₹\(fare) for this trip, ₹\(o.base) plus ₹\(o.perKm) a kilometre.")
        .accessibilityHint(on ? "Double-tap to stop ringing this driver" : "Double-tap to ring only the drivers you tick")
        .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
    }

    private func detail(_ o: RideOption) -> String {
        let trust = o.up > 0 ? "\(o.up) 👍 · " : ""
        return "\(trust)\(o.distanceText) · \(o.minutesAway) \(o.minutesAway == 1 ? "min" : "mins") away"
    }
}
