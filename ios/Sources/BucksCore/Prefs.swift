import Foundation
import Observation

/// Which colour theme the colour tables resolve to (the position of `Prefs.accent` in `Prefs.Accent.allCases`). Kept outside the
/// main-actor `Prefs` because colours are resolved wherever the system draws.
public enum AccentState {
    nonisolated(unsafe) public static var index = 0
}

/// Appearance and data preferences (port of data/Prefs.kt). They describe this phone, not the person, so they live in UserDefaults and work
/// signed out. Privacy and notification settings live in Supabase (user_settings) because the server enforces them.
@MainActor @Observable
public final class Prefs {
    public enum Theme: String, CaseIterable, Sendable {
        case system = "SYSTEM", light = "LIGHT", dark = "DARK"
        public var label: String { switch self { case .system: "Match phone"; case .light: "Light"; case .dark: "Dark" } }
    }
    /// The colour theme (Android's `Accent`). Graphite, shown as "Glass", is the default for new installs: Bucks has no brand colour
    /// (glass redesign). People who already chose a theme keep it. The order is the order of the colour tables in BucksColor.
    public enum Accent: String, CaseIterable, Sendable {
        case purple = "PURPLE", sapphire = "SAPPHIRE", emerald = "EMERALD", ruby = "RUBY", graphite = "GRAPHITE"
        public var label: String { switch self { case .purple: "Purple"; case .sapphire: "Sapphire"; case .emerald: "Emerald"; case .ruby: "Ruby"; case .graphite: "Glass" } }
        var index: Int { Accent.allCases.firstIndex(of: self) ?? 0 }
    }
    public enum TextSize: String, CaseIterable, Sendable {
        case small = "SMALL", normal = "NORMAL", large = "LARGE", huge = "HUGE"
        public var label: String { switch self { case .small: "Small"; case .normal: "Normal"; case .large: "Large"; case .huge: "Huge" } }
        public var scale: Double { switch self { case .small: 0.9; case .normal: 1; case .large: 1.15; case .huge: 1.3 } }
    }
    public enum MediaDownload: String, CaseIterable, Sendable {
        case wifi = "WIFI", always = "ALWAYS", never = "NEVER"
        public var label: String { switch self { case .wifi: "Wi-Fi only"; case .always: "Always"; case .never: "Ask each time" } }
    }

    /// Language tag and its own-script name, as in Prefs.LANGUAGES.
    /// Only finished translations are offered (as on Android): a language that changes nothing on screen is worse than not listing it.
    public static let languages: [(tag: String, name: String)] = [("en", "English")]

    public static let shared = Prefs()

    public private(set) var theme: Theme
    public private(set) var accent: Accent
    public private(set) var textSize: TextSize
    public private(set) var mediaDownload: MediaDownload
    public private(set) var reduceMotion: Bool
    public private(set) var dataSaver: Bool
    /// "Help improve Bucks": search logging for the learning loop (SearchLog). On by default, as on Android; off for under-18s on the server.
    public private(set) var shareUsage: Bool
    public private(set) var language: String
    /// On-device MRU search history (never uploaded, max 8 keywords).
    public private(set) var recentSearches: [String]

    private static let maxSearchHistory = 8
    private static let maxSearchLen = 40

    @ObservationIgnored private let defaults: UserDefaults

    /// `glass`: the glass UI is on this launch (GlassSwitch). A new install then starts on Graphite ("Glass"); the old UI keeps Purple.
    public init(defaults: UserDefaults = .standard, glass: Bool = GlassSwitch.isOn) {
        self.defaults = defaults
        theme = Theme(rawValue: defaults.string(forKey: "theme") ?? "") ?? .system
        let chosen = Accent(rawValue: defaults.string(forKey: "accent") ?? "") ?? (glass ? .graphite : .purple)
        accent = chosen
        AccentState.index = chosen.index
        textSize = TextSize(rawValue: defaults.string(forKey: "text") ?? "") ?? .normal
        mediaDownload = MediaDownload(rawValue: defaults.string(forKey: "media") ?? "") ?? .wifi
        reduceMotion = defaults.bool(forKey: "reduceMotion")
        dataSaver = defaults.bool(forKey: "dataSaver")
        shareUsage = defaults.object(forKey: "shareUsage") as? Bool ?? true
        language = defaults.string(forKey: "language") ?? "en"
        recentSearches = (defaults.stringArray(forKey: "recent_searches") ?? [])
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { $0.count >= 2 }
            .prefix(Self.maxSearchHistory)
            .map { $0 }
    }

    /// Records an intentionally submitted search keyword (on-device only, case-insensitive MRU, max 8).
    public func recordSearch(_ raw: String) {
        let collapsed = raw
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        let clean = String(collapsed.prefix(Self.maxSearchLen))
        guard clean.count >= 2 else { return }
        var next = [clean]
        for item in recentSearches where item.lowercased() != clean.lowercased() {
            next.append(item)
        }
        next = Array(next.prefix(Self.maxSearchHistory))
        recentSearches = next
        defaults.set(next, forKey: "recent_searches")
    }

    public func removeSearch(_ keyword: String) {
        let next = recentSearches.filter { $0.lowercased() != keyword.lowercased() }
        recentSearches = next
        defaults.set(next, forKey: "recent_searches")
    }

    public func clearSearches() {
        recentSearches = []
        defaults.removeObject(forKey: "recent_searches")
    }

    public func chooseTheme(_ t: Theme) { theme = t; defaults.set(t.rawValue, forKey: "theme") }
    public func chooseAccent(_ a: Accent) { accent = a; AccentState.index = a.index; defaults.set(a.rawValue, forKey: "accent") }
    public func chooseTextSize(_ t: TextSize) { textSize = t; defaults.set(t.rawValue, forKey: "text") }
    public func chooseMediaDownload(_ m: MediaDownload) { mediaDownload = m; defaults.set(m.rawValue, forKey: "media") }
    public func enableReduceMotion(_ v: Bool) { reduceMotion = v; defaults.set(v, forKey: "reduceMotion") }
    public func enableDataSaver(_ v: Bool) { dataSaver = v; defaults.set(v, forKey: "dataSaver") }
    public func enableShareUsage(_ v: Bool) { shareUsage = v; defaults.set(v, forKey: "shareUsage"); if !v { SearchLog.forgetMe() } }
    public func chooseLanguage(_ tag: String) { language = tag; defaults.set(tag, forKey: "language") }

    /// The text size multiplier (Small 0.9 … Huge 1.3).
    public var textScale: Double { textSize.scale }
    /// True when the phone's own colour scheme is overridden; nil when following the phone.
    public var forcedDark: Bool? { switch theme { case .system: nil; case .light: false; case .dark: true } }
}
