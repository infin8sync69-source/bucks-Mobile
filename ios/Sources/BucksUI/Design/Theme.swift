import SwiftUI
import CoreText
import BucksCore

/// Palette from Theme.kt (Light / Dark colour schemes plus StatusColors), restyled for the glass redesign: neutral roles are fixed,
/// and only `accent` / `onAccent` list one (light, dark) pair per `Prefs.Accent`, in its order: purple, sapphire, emerald, ruby, graphite
/// (the same values as Android's `Accent`).
public enum BucksColor {
    // Fixed brand colours.
    public static let purple = Color(hex: 0x811FF0)
    public static let purpleDeep = Color(hex: 0x4A0AA6)
    public static let purpleTint = Color(hex: 0xEFE6FE)
    public static let ink = Color(hex: 0x111318)

    /// The theme colour (Settings › Theme). It appears in three places only: the selected tab, the one commit button per screen
    /// (`PrimaryButton`) and the person's own map pin. Everything else is neutral ink on glass, whatever the theme.
    public static let accent = Color(tones: [(0x811FF0, 0xA874FF), (0x1D4ED8, 0x8FB0FF), (0x0A7A5A, 0x5FD3A8), (0xBE185D, 0xFF8FB8), (0x26262C, 0xD6D6DE)])
    public static let onAccent = Color(tones: [(0xFFFFFF, 0x23074F), (0xFFFFFF, 0x0A2463), (0xFFFFFF, 0x033526), (0xFFFFFF, 0x4F0625), (0xFFFFFF, 0x1A1A1F)])

    // Brand roles follow the active Accent (Purple #811FF0 / #A874FF default; order matches Prefs.Accent.allCases).
    public static let primary = Color(tones: [(0x811FF0, 0xA874FF), (0x1D4ED8, 0x8FB0FF), (0x0A7A5A, 0x5FD3A8), (0xBE185D, 0xFF8FB8), (0x111318, 0xE2E2E9)])
    public static let onPrimary = Color(tones: [(0xFFFFFF, 0x23074F), (0xFFFFFF, 0x0A2463), (0xFFFFFF, 0x033526), (0xFFFFFF, 0x4F0625), (0xFFFFFF, 0x111318)])
    public static let primaryContainer = Color(tones: [(0xEFE6FE, 0x2A1D45), (0xE4ECFE, 0x1A2847), (0xE2F5EE, 0x113328), (0xFCE4EE, 0x3D1728), (0xEEEEF1, 0x2E3036)])
    public static let onPrimaryContainer = Color(tones: [(0x4A0AA6, 0xD2B8FF), (0x123A9E, 0xB8D0FF), (0x064E3B, 0xA7F3D0), (0x831843, 0xFFC2DA), (0x111318, 0xF0F0F7)])
    /// Dark buttons: ink in light mode, near-white in dark mode.
    public static let secondary = Color(light: 0x5E5E61, dark: 0xC7C6C9)
    public static let onSecondary = Color(light: 0xFFFFFF, dark: 0x1C1B1C)
    public static let secondaryContainer = Color(light: 0xEEEEF1, dark: 0x303033)
    public static let onSecondaryContainer = Color(light: 0x1C1B1C, dark: 0xE4E2E5)
    public static let background = Color(light: 0xF8F9FA, dark: 0x0E0E0E)
    public static let surface = Color(light: 0xFFFFFF, dark: 0x141314)
    public static let surfaceVariant = Color(light: 0xEDEEF1, dark: 0x1C1C1C)
    public static let surfaceContainerLow = Color(light: 0xF4F5F7, dark: 0x1C1C1C)
    public static let surfaceContainer = Color(light: 0xEDEEF1, dark: 0x242426)
    public static let surfaceContainerHigh = Color(light: 0xE4E5E9, dark: 0x2E2E32)
    public static let onSurface = Color(light: 0x111318, dark: 0xF2F2F5)
    /// Secondary text: #46464B on light (4.5:1+ on Regular glass), #C6C6CB in dark mode.
    public static let onSurfaceVariant = Color(light: 0x46464B, dark: 0xC6C6CB)
    public static let outline = Color(light: 0xC6C6CB, dark: 0x46464B)
    public static let outlineVariant = Color(light: 0xD8D9DF, dark: 0x2E2E32)
    public static let error = Color(light: 0xD92D4C, dark: 0xFFB4AB)

    /// One theme's own primary, whatever theme is in use: the swatches of the colour picker.
    public static func swatch(_ accent: Prefs.Accent) -> Color {
        switch accent {
        case .purple: Color(light: 0x811FF0, dark: 0xA874FF)
        case .sapphire: Color(light: 0x1D4ED8, dark: 0x8FB0FF)
        case .emerald: Color(light: 0x0A7A5A, dark: 0x5FD3A8)
        case .ruby: Color(light: 0xBE185D, dark: 0xFF8FB8)
        case .graphite: Color(light: 0x26262C, dark: 0xD6D6DE)
        }
    }
    /// The text colour on that swatch.
    public static func onSwatch(_ accent: Prefs.Accent) -> Color {
        switch accent {
        case .purple: Color(light: 0xFFFFFF, dark: 0x23074F)
        case .sapphire: Color(light: 0xFFFFFF, dark: 0x0A2463)
        case .emerald: Color(light: 0xFFFFFF, dark: 0x033526)
        case .ruby: Color(light: 0xFFFFFF, dark: 0x4F0625)
        case .graphite: Color(light: 0xFFFFFF, dark: 0x1A1A1F)
        }
    }

    // Status colours: foreground and pill tint (darkened for AA contrast on light surfaces).
    public static let good = Color(light: 0x147A49, dark: 0x6FD39B)
    public static let goodTint = Color(light: 0xE6F4EC, dark: 0x12301F)
    public static let warn = Color(light: 0x9A6A12, dark: 0xE8B962)
    public static let warnTint = Color(light: 0xFBF3E2, dark: 0x3A2E12)
    public static let bad = Color(light: 0xD92D4C, dark: 0xFFB4AB)
    public static let badTint = Color(light: 0xFBEAEA, dark: 0x3A1717)

    // Semantic live-map & primary decision tokens (single source instead of scattered hex literals).
    public static let shopLive = Color(hex: 0x15803D)
    public static let serviceLive = Color(hex: 0x4F46E5)
    public static let vehicleLive = Color(hex: 0xD97706)
    public static let ctaAccept = Color(hex: 0x15803D)
    public static let ctaDecline = Color(hex: 0xDC2626)
}

/// `Brand.primary` etc. read the same as Android's `Brand`.
public typealias Brand = BucksColor

/// Glass tokens (`BucksCorner`): 12 controls, menus and fields, 20 cards, 28 sheets; buttons are pills.
public enum BucksRadius {
    public static let small: CGFloat = 12
    public static let medium: CGFloat = 12
    public static let large: CGFloat = 20
    public static let sheet: CGFloat = 28
}

/// Horizontal screen padding: the glass screen edge, 16.
public let Gutter: CGFloat = 16

/// Motion.kt timings, in milliseconds (`seconds` helpers for SwiftUI).
public enum Motion {
    public static let SHORT = 150, MEDIUM = 280, LONG = 450
    public static let short: Double = 0.150, medium: Double = 0.280, long: Double = 0.450
    /// Material "emphasized": quick start, gentle landing.
    public static func emphasized(_ seconds: Double = medium) -> Animation { .timingCurve(0.2, 0, 0, 1, duration: seconds) }
}

/// The Android Typography scale.
public enum BucksTextStyle: CaseIterable {
    case displaySmall, headlineMedium, headlineSmall, titleLarge, titleMedium, titleSmall
    case bodyLarge, bodyMedium, bodySmall, labelLarge, labelMedium, labelSmall

    /// The six glass sizes: 32 title, 22 section, 17 body strong, 15 body, 13 caption, 11 tab (design board "Glass system spec").
    public var size: CGFloat {
        switch self {
        case .displaySmall: 32
        case .headlineMedium, .headlineSmall: 22
        case .titleLarge, .bodyLarge: 17
        case .titleMedium, .bodyMedium, .labelLarge: 15
        case .titleSmall, .bodySmall, .labelMedium: 13
        case .labelSmall: 11
        }
    }
    public var weight: Font.Weight {
        switch self {
        case .displaySmall, .headlineMedium, .headlineSmall: .heavy
        case .titleLarge, .labelLarge: .bold
        case .titleMedium, .titleSmall, .labelMedium, .labelSmall: .semibold
        case .bodyLarge, .bodyMedium, .bodySmall: .medium
        }
    }
    /// Line height in points (nil = font default).
    public var lineHeight: CGFloat? {
        switch self {
        case .displaySmall: 36
        case .headlineMedium, .headlineSmall: 27
        case .titleLarge, .bodyLarge: 22
        case .titleMedium, .bodyMedium: 20
        case .titleSmall, .bodySmall: 18
        default: nil
        }
    }
    public var tracking: CGFloat {
        switch self {
        case .displaySmall: -0.6
        case .headlineMedium, .headlineSmall: -0.4
        case .titleLarge: -0.2
        default: 0
        }
    }
    var relativeTo: Font.TextStyle {
        switch self {
        case .displaySmall: .largeTitle
        case .headlineMedium, .headlineSmall: .title
        case .titleLarge: .title3
        case .titleMedium, .titleSmall, .bodyLarge, .bodyMedium: .body
        case .bodySmall, .labelMedium, .labelSmall: .caption
        case .labelLarge: .body
        }
    }
}

public enum BucksFonts {
    private static let family: String? = {
        guard let url = Bundle.module.url(forResource: "Manrope", withExtension: "ttf") else { return nil }
        // Already registered (second launch of a test host, previews): still resolve the family name.
        var err: Unmanaged<CFError>?
        _ = CTFontManagerRegisterFontsForURL(url as CFURL, .process, &err)
        guard let d = (CTFontManagerCreateFontDescriptorsFromURL(url as CFURL) as? [CTFontDescriptor])?.first else { return nil }
        return CTFontDescriptorCopyAttribute(d, kCTFontFamilyNameAttribute) as? String
    }()

    /// Registers Manrope with the process. Safe to call any number of times.
    @discardableResult public static func register() -> Bool { family != nil }
    static var familyName: String? { family }
}

public extension Font {
    /// Manrope at the Android size and weight, scaling with Dynamic Type; system font if Manrope is missing.
    static func bucks(_ style: BucksTextStyle) -> Font {
        if let f = BucksFonts.familyName {
            return .custom(f, size: style.size, relativeTo: style.relativeTo).weight(style.weight)
        }
        return .system(size: style.size, weight: style.weight)
    }
}

public extension View {
    /// Font plus line height for any view (tracking needs `Text.bucks(_:)`).
    func bucksFont(_ style: BucksTextStyle) -> some View {
        modifier(BucksFontModifier(style: style))
    }
}

private struct BucksFontModifier: ViewModifier {
    let style: BucksTextStyle
    func body(content: Content) -> some View {
        content.font(.bucks(style)).lineSpacing(max(0, (style.lineHeight ?? style.size * 1.3) - style.size * 1.3))
    }
}

public extension Text {
    /// Style with Manrope, tracking and line height: `Text("Hi").bucks(.titleLarge)`.
    func bucks(_ style: BucksTextStyle) -> some View {
        self.font(.bucks(style)).tracking(style.tracking).bucksFont(style)
    }
}
