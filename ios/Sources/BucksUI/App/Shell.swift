import SwiftUI
import BucksCore

/// The five bottom-bar destinations (Components.kt `BottomTab`).
public enum BottomTab: CaseIterable, Hashable {
    case home, feed, services, recommended, account
    var label: String { switch self { case .home: "Home"; case .feed: "Feed"; case .services: "Services"; case .recommended: "Explore"; case .account: "You" } }
    /// Outline icons (navigation uses outline, never filled).
    var systemImage: String { switch self { case .home: "house"; case .feed: "play.rectangle"; case .services: "square.grid.2x2"; case .recommended: "safari"; case .account: "person" } }
}

/// The floating glass tab bar of the design: a Regular-glass capsule above the content, the selected tab raised on a white pill
/// in the theme colour (shape and weight change too, so selection never rests on colour alone).
struct BucksBottomBar: View {
    let current: BottomTab
    let onSelect: (BottomTab) -> Void
    /// Space a screen keeps free at its bottom edge so nothing it shows sits under the bar.
    static let reserved: CGFloat = 64 + 12

    var body: some View {
        BucksGlassGroup {
            HStack(spacing: 0) {
                ForEach(BottomTab.allCases, id: \.self) { t in
                    let selected = t == current
                    Button { onSelect(t) } label: {
                        VStack(spacing: 2) {
                            Image(systemName: t.systemImage).font(.system(size: 20, weight: selected ? .semibold : .regular))
                            Text(t.label).font(.bucks(.labelSmall)).fontWeight(selected ? .heavy : .semibold).lineLimit(1).minimumScaleFactor(0.7)
                        }
                        .foregroundStyle(selected ? BucksColor.accent : BucksColor.glassMuted)
                        .frame(maxWidth: .infinity, minHeight: 52)
                        .background { if selected { Capsule().fill(BucksColor.surface.opacity(0.9)) } }
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(t.label).accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
                    .modifier(TourTabMark(on: t == .services))
                }
            }
            .padding(6)
            .frame(minHeight: 64)
            .bucksGlass(.regular, in: Capsule(style: .continuous))
        }
        .padding(.horizontal, BucksSpace.edge).padding(.bottom, 4)
        .accessibilityElement(children: .contain).accessibilityLabel("Main")
    }
}

/// The Services tab is a Home tour step.
private struct TourTabMark: ViewModifier {
    let on: Bool
    func body(content: Content) -> some View { if on { content.tourTarget(.services) } else { content } }
}

extension View {
    /// Keeps the floating tab bar from covering the bottom of a screen that shows it.
    func tabBarSpace(_ on: Bool) -> some View {
        safeAreaInset(edge: .bottom, spacing: 0) { if on { Color.clear.frame(height: BucksBottomBar.reserved) } }
    }
}
