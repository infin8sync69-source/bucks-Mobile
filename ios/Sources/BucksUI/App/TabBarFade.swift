import SwiftUI

/// A soft fade behind the floating tab bar (social wave 1, Brief 5): lists scroll on under the glass bar, so the screen's own
/// background rises behind it and text never meets the bar's edge sharply. Not on Home, where the map runs under the bar.
/// Android: FadedBottomBar in ui/components/TabBarFade.kt.
struct TabBarFade: View {
    var body: some View {
        LinearGradient(stops: [
            .init(color: BucksColor.background.opacity(0), location: 0),
            .init(color: BucksColor.background.opacity(0.7), location: 0.4),
            .init(color: BucksColor.background.opacity(0.92), location: 1),
        ], startPoint: .top, endPoint: .bottom)
        .frame(height: BucksBottomBar.reserved + 24)
        .frame(maxHeight: .infinity, alignment: .bottom)
        .ignoresSafeArea(edges: .bottom)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
