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
    @Environment(\.colorScheme) private var colorScheme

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
        let dark = colorScheme == .dark
        let rim = LinearGradient(
            colors: dark
                ? [.white.opacity(0.28), .white.opacity(0.06), .white.opacity(0.14)]
                : [.white.opacity(0.90), .white.opacity(0.16), .white.opacity(0.36)],
            startPoint: .top, endPoint: .bottom
        )
        switch tier {
        case .clear:
            content.glassEffect(.clear, in: shape)
                .overlay(shape.strokeBorder(rim, lineWidth: 0.75))
        case .regular:
            content.background(shape.fill(BucksColor.surface.opacity(dark ? 0.14 : 0.18)))
                .glassEffect(.regular, in: shape)
                .overlay(shape.strokeBorder(rim, lineWidth: 0.9))
        // Higher-intensity frosted wash under Liquid Glass keeps body copy crisp over busy maps & photos.
        case .thick:
            content.background(shape.fill(BucksColor.surface.opacity(dark ? 0.54 : 0.62)))
                .glassEffect(.regular, in: shape)
                .overlay(shape.strokeBorder(rim, lineWidth: 1))
        }
    }
    #endif

    private func material(_ content: Content) -> some View {
        let dark = colorScheme == .dark
        let frostTop = dark ? Color(hex: 0x22202B).opacity(tier == .thick ? 0.34 : 0.22) : Color.white.opacity(tier == .thick ? 0.42 : 0.28)
        let frostBot = dark ? Color(hex: 0x100F16).opacity(tier == .thick ? 0.22 : 0.12) : BucksColor.surface.opacity(tier == .thick ? 0.24 : 0.10)
        let rim = LinearGradient(
            colors: dark
                ? [.white.opacity(0.30), .white.opacity(0.06), .white.opacity(0.16)]
                : [.white.opacity(0.95), .white.opacity(0.14), .white.opacity(0.45)],
            startPoint: .top, endPoint: .bottom
        )
        return content
            .background {
                shape.fill(materialStyle)
                    .overlay(shape.fill(LinearGradient(colors: [frostTop, frostBot], startPoint: .top, endPoint: .bottom)))
                    .shadow(color: .black.opacity(tier == .thick ? (dark ? 0.48 : 0.18) : (dark ? 0.36 : 0.14)), radius: tier == .thick ? 24 : 16, y: tier == .thick ? -2 : 8)
            }
            // High-intensity specular rim: bright top reflection fading to a subtle bottom glint.
            .overlay(shape.strokeBorder(rim, lineWidth: 1))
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

/// The ink of the Glass theme (`#111318`), used for icons and text on glass. White-ish in dark mode.
public extension BucksColor {
    static let glassInk = Color(light: 0x111318, dark: 0xF2F2F5)
    /// Secondary text on glass (`#46464B` in Stitch): keeps 4.5:1+ on Regular glass.
    static let glassMuted = Color(light: 0x46464B, dark: 0xC6C6CB)
    /// The quiet fill behind segmented controls, the "Now" chip and secondary buttons.
    static let glassWash = Color(light: 0xEEEEF1, dark: 0x242426)
    /// The unread dot (`status-sos` `#D92D4C`). A status colour: it never follows the theme.
    static let unread = Color(light: 0xD92D4C, dark: 0xFFB4AB)
}
