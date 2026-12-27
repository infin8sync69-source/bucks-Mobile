import SwiftUI
import BucksCore

private enum RideOptionSort: String, CaseIterable {
    case nearest = "Nearest"
    case cheapest = "Lowest price"
}

/// Nearby online vehicles with live per-vehicle pricing (base + ₹/km) and exact trip fare.
/// Users can sort by Nearest or Lowest price, multi-select preferred drivers, tap Book on one specific
/// vehicle, or leave none selected to ring all nearby vehicles (first to accept picks up).
struct RideOptionsList: View {
    @Environment(AppSession.self) private var session
    let kind: VehicleKind
    let km: Double
    var onBookSingle: ((RideOption) -> Void)? = nil
    @State private var sort: RideOptionSort = .nearest

    var body: some View {
        let raw = session.dispatch.rideOptions.filter { $0.vehicle == kind }
        let picked = session.dispatch.picks
        let options: [RideOption] = sort == .nearest
            ? raw.sorted { $0.distanceM < $1.distanceM }
            : raw.sorted { ($0.fare(km: km), $0.distanceM) < ($1.fare(km: km), $1.distanceM) }
        if !options.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline) {
                    Text("\(options.count) \(options.count == 1 ? kind.label.lowercased() : kind.label.lowercased() + "s") free near you")
                        .bucks(.titleSmall).fontWeight(.bold).foregroundStyle(BucksColor.onSurface).accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 8)
                    if !picked.isEmpty {
                        Button { session.dispatch.clearPicks() } label: {
                            Text("Clear").bucks(.labelLarge).foregroundStyle(BucksColor.primary).frame(minHeight: 40).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                }
                HStack(spacing: 8) {
                    ForEach(RideOptionSort.allCases, id: \.self) { s in
                        BucksChip(s.rawValue, selected: sort == s) { sort = s }
                    }
                    Spacer(minLength: 0)
                }
                Text(picked.isEmpty ? "Ring all of them, or tick / tap Book on the one you prefer."
                                    : "Only the \(picked.count) you picked will be rung. The first to accept picks you up.")
                    .bucks(.bodySmall).foregroundStyle(BucksColor.onSurfaceVariant)
                ScrollView {
                    VStack(spacing: 6) { ForEach(options) { row($0, on: picked.contains($0.pick)) } }
                }
                .frame(maxHeight: options.count > 3 ? 250 : nil)
                .scrollBounceBehavior(.basedOnSize)
            }
        }
    }

    private func row(_ o: RideOption, on: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        let fare = o.fare(km: km)
        return Button { session.dispatch.togglePick(o.pick) } label: {
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(BucksColor.onSurface.opacity(on ? 0 : 0.3), lineWidth: 2)
                    if on {
                        RoundedRectangle(cornerRadius: 6, style: .continuous).fill(BucksColor.onSurface)
                        Image(systemName: "checkmark").font(.system(size: 11, weight: .heavy)).foregroundStyle(BucksColor.surface)
                    }
                }.frame(width: 20, height: 20)
                Image(systemName: o.vehicle.systemImage).font(.system(size: 18)).foregroundStyle(BucksColor.onSurface).frame(width: 24)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(o.model.isEmpty ? o.vehicle.label : o.model).bucks(.titleSmall).fontWeight(.semibold).foregroundStyle(BucksColor.onSurface).lineLimit(1)
                        Text(o.plate).bucks(.labelSmall).monospacedDigit().foregroundStyle(BucksColor.onSurfaceVariant)
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(Capsule().fill(BucksColor.onSurface.opacity(0.06)))
                    }
                    Text(detail(o)).bucks(.bodySmall).foregroundStyle(BucksColor.onSurfaceVariant).lineLimit(1)
                    Text("₹\(o.base) + ₹\(o.perKm)/km").bucks(.labelSmall).foregroundStyle(BucksColor.onSurfaceVariant)
                }.frame(maxWidth: .infinity, alignment: .leading)
                VStack(alignment: .trailing, spacing: 4) {
                    Text("₹\(fare)").bucks(.titleSmall).fontWeight(.bold).foregroundStyle(BucksColor.onSurface)
                    if let onBookSingle {
                        SmallButton("Book") {
                            session.dispatch.selectOnly(o.pick)
                            onBookSingle(o)
                        }
                    }
                }
            }
            .padding(.vertical, 10).padding(.horizontal, 12)
            .background(shape.fill(on ? BucksColor.surfaceVariant : .clear))
            .overlay(shape.strokeBorder(on ? BucksColor.onSurface : BucksColor.onSurface.opacity(0.08), lineWidth: on ? 2 : 1))
            .contentShape(shape)
        }
        .buttonStyle(.plain)
    }

    private func detail(_ o: RideOption) -> String {
        let trust = o.up > 0 ? "\(o.up) 👍 · " : ""
        return "\(trust)\(o.distanceText) · \(o.minutesAway) \(o.minutesAway == 1 ? "min" : "mins") away"
    }
}
