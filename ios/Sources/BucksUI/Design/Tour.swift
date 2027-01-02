import SwiftUI
import BucksCore

/// Where the things the Home tour points at are on screen (global coordinates), reported by `tourTarget(_:)`.
@MainActor @Observable
final class TourTargets {
    enum Id: Hashable { case search, map, services, hub }
    static let shared = TourTargets()
    var bounds: [Id: CGRect] = [:]
}

extension View {
    /// Marks what a tour step points at.
    func tourTarget(_ id: TourTargets.Id) -> some View {
        onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { TourTargets.shared.bounds[id] = $0 }
    }
}

/// The Home tour (pilot feedback 2 and 3): four steps over the real screen, each a spotlight on one thing and one sentence about it.
/// Skip at any step; Next, then Done. The map step has no spotlight (the whole screen is the map), only its sentence in the middle.
/// A step whose target isn't on screen is passed over. `onDone` runs on Skip and on Done. Android: ui/components/Tour.kt.
struct HomeTour: View {
    var onDone: () -> Void
    @State private var step = 0

    private static let steps: [(target: TourTargets.Id, text: String)] = [
        (.search, "Search for anything: a shop, a plumber, a ride."),
        (.map, "Tap a pin to see the business."),
        (.services, "Book rides, deliveries and professionals."),
        (.hub, "Your profile, pages and vehicles."),
    ]

    var body: some View {
        GeometryReader { geo in
            let origin = geo.frame(in: .global).origin
            let steps = Self.steps.filter { s in s.target == .map || (TourTargets.shared.bounds[s.target].map { $0.width > 0 && $0.height > 0 } ?? false) }
            let i = min(step, max(steps.count - 1, 0))
            let current = steps.isEmpty ? nil : steps[i]
            let hole: CGRect? = current.flatMap { c in
                c.target == .map ? nil : TourTargets.shared.bounds[c.target].map { $0.offsetBy(dx: -origin.x, dy: -origin.y).insetBy(dx: -8, dy: -8) }
            }
            ZStack(alignment: .topLeading) {
                // The scrim with the target cut out; it takes every tap so nothing under it is pressed by mistake.
                Canvas { ctx, size in
                    var p = Path(CGRect(origin: .zero, size: size))
                    if let h = hole { p.addPath(Path(roundedRect: h, cornerRadius: min(h.height / 2, 24))) }
                    ctx.fill(p, with: .color(.black.opacity(0.62)), style: FillStyle(eoFill: true))
                }
                .contentShape(Rectangle()).onTapGesture {}

                if let current {
                    card(text: current.text, index: i, count: steps.count)
                        .frame(maxWidth: min(geo.size.width - 32, 420))
                        .fixedSize(horizontal: false, vertical: true)
                        .position(cardCentre(hole: hole, size: geo.size, safeTop: geo.safeAreaInsets.top, safeBottom: geo.safeAreaInsets.bottom))
                        .id(i)
                        .transition(.opacity)
                }
            }
            .animation(Motion.emphasized(0.25), value: i)
            .onAppear { if steps.isEmpty { onDone() } }
        }
        .ignoresSafeArea()
        .accessibilityAddTraits(.isModal)
    }

    /// Below the target when there is room, above it otherwise; the map step sits in the middle.
    private func cardCentre(hole: CGRect?, size: CGSize, safeTop: CGFloat, safeBottom: CGFloat) -> CGPoint {
        let half: CGFloat = 80
        guard let h = hole else { return CGPoint(x: size.width / 2, y: size.height / 2) }
        let below = h.maxY + 16 + half
        if below + half < size.height - safeBottom { return CGPoint(x: size.width / 2, y: below) }
        return CGPoint(x: size.width / 2, y: max(h.minY - 16 - half, safeTop + half))
    }

    private func card(text: String, index: Int, count: Int) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(text).bucks(.titleMedium).foregroundStyle(BucksColor.onSurface).fixedSize(horizontal: false, vertical: true)
            HStack {
                Text("\(index + 1) of \(count)").bucks(.labelMedium).foregroundStyle(BucksColor.onSurfaceVariant)
                Spacer()
                if index < count - 1 {
                    Button("Skip") { onDone() }.buttonStyle(.plain).font(.bucks(.labelLarge)).foregroundStyle(BucksColor.onSurfaceVariant)
                        .padding(.horizontal, 10).frame(minHeight: 44).contentShape(Rectangle())
                }
                Button(index < count - 1 ? "Next" : "Done") { if index < count - 1 { step = index + 1 } else { onDone() } }
                    .buttonStyle(.plain).font(.bucks(.labelLarge)).fontWeight(.bold).foregroundStyle(BucksColor.primary)
                    .padding(.horizontal, 10).frame(minHeight: 44).contentShape(Rectangle())
            }
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(BucksColor.surface))
        .accessibilityElement(children: .contain)
    }
}
