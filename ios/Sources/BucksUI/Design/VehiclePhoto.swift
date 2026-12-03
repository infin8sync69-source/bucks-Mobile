import SwiftUI
import BucksCore
#if canImport(UIKit)
import UIKit
#endif

/// The studio render of a vehicle (boards "Book a ride", "Services", "Driver on the way"): ride_bike, ride_auto, ride_cab in the app's
/// asset catalog, with their white background cut away so they sit on light and dark surfaces. The spec allows photos only where every
/// item in the list has one; all three kinds have one. Where the image isn't bundled (the macOS preview harness), the outline icon shows.
struct VehiclePhoto: View {
    let kind: VehicleKind
    var width: CGFloat = 66
    var dimmed = false

    private var name: String { "ride_\(kind.rawValue.lowercased())" }

    var body: some View {
        Group {
            #if canImport(UIKit)
            if let img = UIImage(named: name) {
                Image(uiImage: img).resizable().scaledToFit()
            } else { fallback }
            #else
            fallback
            #endif
        }
        .frame(width: width, height: width * 2 / 3)
        .opacity(dimmed ? 0.5 : 1)
        .accessibilityHidden(true)
    }

    private var fallback: some View {
        Image(systemName: kind.systemImage).font(.system(size: width * 0.34, weight: .medium)).foregroundStyle(BucksColor.onSurface)
    }
}
