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
    public static let ink = Color(hex: 0x15111C)

    /// The theme colour (Settings › Theme). It appears in three places only: the selected tab, the one commit button per screen
    /// (`PrimaryButton`) and the person's own map pin. Everything else is neutral ink on glass, whatever the theme.
    public static let accent = Color(tones: [(0x811FF0, 0xA874FF), (0x1D4ED8, 0x8FB0FF), (0x0A7A5A, 0x5FD3A8), (0xBE185D, 0xFF8FB8), (0x26262C, 0xD6D6DE)])
    public static let onAccent = Color(tones: [(0xFFFFFF, 0x23074F), (0xFFFFFF, 0x0A2463), (0xFFFFFF, 0x033526), (0xFFFFFF, 0x4F0625), (0xFFFFFF, 0x1A1A1F)])

    // Neutral roles: the Glass palette of the design boards (ink #15111C on #FAF9FC). They no longer change with the theme.
    /// Ink: links, icons, toggles and the "primary" of older screens. Not the theme colour (that is `accent`).
    public static let primary = Color(light: 0x15111C, dark: 0xEFEBF6)
    public static let onPrimary = Color(light: 0xFFFFFF, dark: 0x15111C)
    public static let primaryContainer = Color(light: 0xEDEAF3, dark: 0x2A2533)
    public static let onPrimaryContainer = Color(light: 0x15111C, dark: 0xEFEBF6)
    /// Dark buttons: ink in light mode, near-white in dark mode.
    public static let secondary = Color(light: 0x15111C, dark: 0xEFEBF6)
    public static let onSecondary = Color(light: 0xFFFFFF, dark: 0x15111C)
    public static let secondaryContainer = Color(light: 0xE9E6EE, dark: 0x2A2533)
    public static let onSecondaryContainer = Color(light: 0x15111C, dark: 0xEFEBF6)
    public static let background = Color(light: 0xFAF9FC, dark: 0x0F0C14)
    public static let surface = Color(light: 0xFFFFFF, dark: 0x15111C)
    public static let surfaceVariant = Color(light: 0xF3F1F7, dark: 0x1E1926)
    public static let surfaceContainerLow = Color(light: 0xFBFAFD, dark: 0x17131F)
    public static let surfaceContainer = Color(light: 0xF6F4F9, dark: 0x1B1723)
    public static let surfaceContainerHigh = Color(light: 0xF0EDF4, dark: 0x221D2C)
    public static let onSurface = Color(light: 0x15111C, dark: 0xEFEBF6)
    /// Secondary text: #4A4458 as on the boards (4.5:1 on Regular glass), lighter in dark mode.
    public static let onSurfaceVariant = Color(light: 0x4A4458, dark: 0xB2ABBF)
    public static let outline = Color(light: 0xE4E0EB, dark: 0x2E2838)
    public static let outlineVariant = Color(light: 0xEDEAF1, dark: 0x241F2D)
    public static let error = Color(light: 0xB42323, dark: 0xF09393)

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

    // Status colours: foreground and pill tint.
    public static let good = Color(light: 0x117A47, dark: 0x6FD39B)
    public static let goodTint = Color(light: 0xE6F4EC, dark: 0x12301F)
    public static let warn = Color(light: 0x9A6A12, dark: 0xE8B962)
    public static let warnTint = Color(light: 0xFBF3E2, dark: 0x3A2E12)
    public static let bad = Color(light: 0xB42323, dark: 0xF09393)
    public static let badTint = Color(light: 0xFBEAEA, dark: 0x3A1717)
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
