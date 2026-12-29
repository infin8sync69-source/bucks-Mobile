import SwiftUI
import BucksCore

extension Prefs {
    /// The scheme the person forced, or nil to follow the phone. Apply with `.preferredColorScheme(Prefs.shared.colorScheme)` at the app root.
    var colorScheme: ColorScheme? { forcedDark.map { $0 ? .dark : .light } }

    /// The Dynamic Type size for the person's text size (Small, Normal, Large, Huge). Apply with `.dynamicTypeSize(Prefs.shared.dynamicTypeSize)`.
    var dynamicTypeSize: DynamicTypeSize {
        switch textSize { case .small: .small; case .normal: .large; case .large: .xLarge; case .huge: .xxxLarge }
    }
}

/// Appearance and data: theme, text size, motion, media downloads, data saver and language. Stored on this phone (Prefs).
struct AppearanceScreen: View {
    @Environment(Router.self) private var router
    private var prefs: Prefs { Prefs.shared }

    var body: some View {
        ContentColumn {
            VStack(spacing: 0) {
                BucksTopBar(title: "Appearance and data", onBack: { router.pop() })
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        // Theme (board "Theme"): a live preview, the colour list with Glass first, then System / Light / Dark.
                        themePreview
                        GlassSectionLabel("Colour")
                        accentPicker
                        GlassSectionLabel("Appearance")
                        SegmentedControl([(value: Prefs.Theme.system, label: "System"), (value: Prefs.Theme.light, label: "Light"), (value: Prefs.Theme.dark, label: "Dark")],
                                         selection: Binding(get: { prefs.theme }, set: { prefs.chooseTheme($0) }))
                            .padding(.bottom, 22)
                        AccountChoiceGroup(title: "Text size", options: Prefs.TextSize.allCases.map { ($0, $0.label) }, selected: prefs.textSize) { prefs.chooseTextSize($0) }
                        AccountToggleRow(label: "Reduce motion", detail: "Turns off pulses and other looping animations.",
                                         isOn: Binding(get: { prefs.reduceMotion }, set: { prefs.enableReduceMotion($0) }))
                        AccountChoiceGroup(title: "Download photos and files", detail: "Applies to chats and Moments on mobile data.",
                                           options: Prefs.MediaDownload.allCases.map { ($0, $0.label) }, selected: prefs.mediaDownload) { prefs.chooseMediaDownload($0) }
                        AccountToggleRow(label: "Data saver", detail: "Lighter maps and smaller images.",
                                         isOn: Binding(get: { prefs.dataSaver }, set: { prefs.enableDataSaver($0) }))
                        AccountToggleRow(label: "Help improve Bucks", detail: "Share anonymous usage stats (what people search for and open, where they get stuck). Never your posts, messages or contacts. Always off for people under 18.",
                                         isOn: Binding(get: { prefs.shareUsage }, set: { prefs.enableShareUsage($0) }))
                        AccountChoiceGroup(title: "App language", detail: "Menus and buttons. Translations are being added; English is complete.",
                                           options: Prefs.languages.map { ($0.tag, $0.name) }, selected: prefs.language) { prefs.chooseLanguage($0) }
                    }.padding(Gutter)
                }
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .bucksBackground().bucksHideNavigationBar()
    }

    /// Purple first (default minimalist accent on frosted glass), then optional tints. Glass is always on everywhere.
    private static let order: [Prefs.Accent] = [.purple, .sapphire, .emerald, .ruby, .graphite]

    private var accentPicker: some View {
        VStack(spacing: 0) {
            ForEach(Self.order, id: \.self) { a in
                let on = a == prefs.accent
                let mono = a == .graphite
                Button { prefs.chooseAccent(a) } label: {
                    HStack(spacing: 14) {
                        Circle().fill(mono ? AnyShapeStyle(LinearGradient(colors: [Color(hex: 0x46464B), Color(hex: 0x111318)], startPoint: .topLeading, endPoint: .bottomTrailing)) : AnyShapeStyle(BucksColor.swatch(a)))
                            .overlay(Circle().strokeBorder(BucksColor.onSurface.opacity(0.12), lineWidth: 1))
                            .frame(width: 32, height: 32).accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 0) {
                            Text(a == .purple ? "\(a.label) (Default)" : a.label).bucks(.titleMedium).fontWeight(.bold).foregroundStyle(BucksColor.onSurface)
                            Text(mono ? "Minimalist neutral ink on frosted glass" : "Minimalist accent on frosted glass").bucks(.bodySmall).foregroundStyle(BucksColor.onSurfaceVariant)
                        }.frame(maxWidth: .infinity, alignment: .leading)
                        ZStack {
                            Circle().strokeBorder(BucksColor.onSurface.opacity(on ? 0 : 0.25), lineWidth: 2)
                            if on {
                                Circle().fill(BucksColor.swatch(a))
                                Image(systemName: "checkmark").font(.system(size: 11, weight: .heavy)).foregroundStyle(BucksColor.onSwatch(a))
                            }
                        }.frame(width: 24, height: 24).accessibilityHidden(true)
                    }
                    .padding(.horizontal, 16).padding(.vertical, 8).frame(minHeight: 56).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(a.label).accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
                if a != Self.order.last { BucksDivider().padding(.leading, 16) }
            }
        }
        .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(BucksColor.surface))
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .padding(.bottom, 4)
    }

    /// What the theme changes, live: my pin, the selected tab and the commit button. Nothing else recolours.
    private var themePreview: some View {
        ZStack {
            Color(light: 0xE6EAE3, dark: 0x1F2420)
            Rectangle().fill(Color.white.opacity(0.8)).frame(height: 10).offset(y: -38)
            Circle().fill(BucksColor.accent.opacity(0.16)).frame(width: 44, height: 44).offset(x: -60, y: -38)
            Circle().fill(BucksColor.accent).frame(width: 16, height: 16).overlay(Circle().stroke(.white, lineWidth: 3)).offset(x: -60, y: -38)
            Text("Book").font(.bucks(.labelMedium)).fontWeight(.heavy).foregroundStyle(BucksColor.onAccent)
                .padding(.horizontal, 16).frame(minHeight: 36).background(Capsule().fill(BucksColor.accent))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing).padding(12)
            HStack(spacing: 0) {
                Text("Home").fontWeight(.heavy).foregroundStyle(BucksColor.accent).frame(maxWidth: .infinity, minHeight: 42).background(Capsule().fill(BucksColor.surface.opacity(0.92)))
                Text("Services").foregroundStyle(BucksColor.glassMuted).frame(maxWidth: .infinity)
                Text("You").foregroundStyle(BucksColor.glassMuted).frame(maxWidth: .infinity)
            }
            .font(.bucks(.labelSmall)).padding(5).bucksGlass(.regular, in: Capsule())
            .frame(maxHeight: .infinity, alignment: .bottom).padding(12)
        }
        .frame(height: 196)
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .accessibilityElement(children: .ignore).accessibilityLabel("Preview of the \(prefs.accent.label) theme")
        .padding(.bottom, 4)
    }
}
