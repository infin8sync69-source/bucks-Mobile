import SwiftUI
import BucksCore

// The Bucks glass system (design board "Glass system spec"): glass floats over the map and content, content stays solid.
// Screens use `bucksGlass(_:in:)` and never check the iOS version themselves.

/// How much of what is behind shows through.
/// - clear: about 50%. Map buttons only, never text.
/// - regular: about 66%. Tab bar, top capsules, short labels.
/// - thick: about 80%. Sheets and dialogs; body text lives here.
public enum GlassTier: Sendable { case clear, regular, thick }

public extension View {
    /// Puts this view on glass of the given tier, clipped to `shape`.
    /// iOS 26+: Liquid Glass (`glassEffect`). iOS 17–25: system materials. Reduce Transparency: a solid surface.
    func bucksGlass<S: InsettableShape>(_ tier: GlassTier, in shape: S) -> some View { modifier(BucksGlass(tier: tier, shape: shape)) }
    /// Glass in a capsule (pills, round buttons).
    func bucksGlass(_ tier: GlassTier = .regular) -> some View { modifier(BucksGlass(tier: tier, shape: Capsule())) }
}

/// The one glass modifier. Every glass surface in the app goes through here, so the fallbacks are decided in one place.
public struct BucksGlass<S: InsettableShape>: ViewModifier {
    let tier: GlassTier
    let shape: S
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    public init(tier: GlassTier, shape: S) { self.tier = tier; self.shape = shape }

    @ViewBuilder public func body(content: Content) -> some View {
        if reduceTransparency {
            // Solid, as the spec asks: surfaceContainer with a hairline so the edge still reads.
            content
                .background(shape.fill(BucksColor.surfaceContainer))
                .overlay(shape.strokeBorder(BucksColor.outline, lineWidth: 1))
        } else {
            #if compiler(>=6.2)
            if #available(iOS 26, macOS 26, *) { liquid(content) } else { material(content) }
            #else
            material(content)
            #endif
        }
    }

    #if compiler(>=6.2)
    @available(iOS 26, macOS 26, *)
    @ViewBuilder private func liquid(_ content: Content) -> some View {
        switch tier {
        case .clear: content.glassEffect(.clear, in: shape)
        case .regular: content.glassEffect(.regular, in: shape)
        // Liquid Glass has no thicker variant: a surface wash under the text keeps body copy at 4.5:1 over any map colour.
        case .thick: content.background(shape.fill(BucksColor.surface.opacity(0.6))).glassEffect(.regular, in: shape)
        }
    }
    #endif

    private func material(_ content: Content) -> some View {
        content
            .background {
                shape.fill(materialStyle)
                    .shadow(color: .black.opacity(tier == .thick ? 0.16 : 0.12), radius: tier == .thick ? 20 : 14, y: tier == .thick ? -2 : 6)
            }
            // The 1 px top highlight of the boards.
            .overlay(shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.7), .white.opacity(0.15)], startPoint: .top, endPoint: .bottom), lineWidth: 1))
    }

    private var materialStyle: Material {
        switch tier {
        case .clear: .ultraThinMaterial
        case .regular: .regularMaterial
        case .thick: .thickMaterial
        }
    }
}

/// Groups glass shapes that sit close together so iOS 26 can blend them (tab bar, map button stacks only, as the spec says).
/// Earlier systems draw the content unchanged.
public struct BucksGlassGroup<Content: View>: View {
    let spacing: CGFloat
    let content: Content
    public init(spacing: CGFloat = 8, @ViewBuilder content: () -> Content) { self.spacing = spacing; self.content = content() }
    public var body: some View {
        #if compiler(>=6.2)
        if #available(iOS 26, macOS 26, *) { GlassEffectContainer(spacing: spacing) { content } } else { content }
        #else
        content
        #endif
    }
}

// MARK: - Tokens

/// Corners: 12 small, 20 card, 28 sheet; pills use `Capsule()`.
public enum BucksCorner {
    public static let small: CGFloat = 12
    public static let card: CGFloat = 20
    public static let sheet: CGFloat = 28
}

/// Spacing steps 4 · 8 · 12 · 16 · 24 · 32, the screen edge and the smallest tap target.
public enum BucksSpace {
    public static let xs: CGFloat = 4
    public static let s: CGFloat = 8
    public static let m: CGFloat = 12
    public static let l: CGFloat = 16
    public static let xl: CGFloat = 24
    public static let xxl: CGFloat = 32
    public static let edge: CGFloat = 16
    public static let tap: CGFloat = 44
}

/// The six type sizes of the glass system (Manrope): title 32, section 22, body strong 17, body 15, caption 13, tab 11.
public enum GlassType: CaseIterable {
    case title, section, bodyStrong, body, caption, tab
    var style: BucksTextStyle {
        switch self {
        case .title: .displaySmall
        case .section: .headlineSmall
        case .bodyStrong: .titleLarge
        case .body: .titleMedium
        case .caption: .titleSmall
        case .tab: .labelSmall
        }
    }
}

public extension Text {
    /// `Text("Where to?").glass(.section)`
    func glass(_ t: GlassType) -> some View { bucks(t.style) }
}

/// The ink of the Glass theme (`#15111C`), used for icons and text on glass. White-ish in dark mode.
public extension BucksColor {
    static let glassInk = Color(light: 0x15111C, dark: 0xF3F1F7)
    /// Secondary text on glass (`#4A4458` on the boards): darker than onSurfaceVariant so it keeps 4.5:1 on Regular glass.
    static let glassMuted = Color(light: 0x4A4458, dark: 0xC9C3D3)
    /// The quiet fill behind segmented controls, the "Now" chip and secondary buttons (ink at 6–8%).
    static let glassWash = Color(light: 0xECEAF0, dark: 0x2A2731)
    /// The unread dot. A status colour: it never follows the theme.
    static let unread = Color(light: 0xD6336C, dark: 0xF06595)
}
