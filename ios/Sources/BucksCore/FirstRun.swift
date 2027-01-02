import Foundation
import Observation

/// First-run guidance (pilot feedback 1, 2, 3, 8, 26 and 30): intro cards before sign-in, a Home tour, a nudge to open a page or add a
/// vehicle, and the launch prompts (update, location, notifications). At most one launch prompt per launch, in this order: update,
/// location, notifications. Then Home has its turn: the tour on the first Home visit (after the launch prompt has closed), or else the
/// nudge when no launch prompt showed. The rules are pure functions here; the screens ask `LaunchPrompt` before showing.
/// Android: data/FirstRun.kt.
public enum FirstRun {
    public enum Prompt: Sendable, Equatable { case update, location, notifications, tour, nudge, none }

    public static let dayS: TimeInterval = 86_400
    public static let locationEveryDays = 3.0
    public static let nudgeEveryDays = 7.0
    public static let nudgeMaxDismissals = 3

    /// The location explainer on launch: never shown yet, or not in the last 3 days.
    public static func locationDue(lastAsked: TimeInterval, now: TimeInterval) -> Bool {
        lastAsked <= 0 || now - lastAsked >= locationEveryDays * dayS
    }

    /// The nudge: for someone with no page and no vehicle, from the second launch, at most once a week, until dismissed 3 times.
    public static func nudgeDue(launches: Int, lastShown: TimeInterval, dismissals: Int, now: TimeInterval, hasPageOrVehicle: Bool) -> Bool {
        !hasPageOrVehicle && launches >= 2 && dismissals < nudgeMaxDismissals && (lastShown <= 0 || now - lastShown >= nudgeEveryDays * dayS)
    }

    /// The launch prompt, decided once the update check has answered: the first one due, in priority order.
    public static func launchPick(update: Bool, location: Bool, notifications: Bool) -> Prompt {
        if update { return .update }
        if location { return .location }
        if notifications { return .notifications }
        return .none
    }

    /// Home's turn, once `launch` is decided: the tour on the first Home visit whatever the launch prompt was; the nudge only when none showed.
    public static func homePick(launch: Prompt, tourSeen: Bool, nudgeDue: Bool) -> Prompt {
        if !tourSeen { return .tour }
        if launch == .none && nudgeDue { return .nudge }
        return .none
    }

    /// True when this build came from TestFlight or Xcode: those have their own updater, so the App Store check is skipped.
    public static var isTestBuild: Bool {
        #if DEBUG
        return true
        #else
        return Bundle.main.appStoreReceiptURL?.lastPathComponent == "sandboxReceipt"
        #endif
    }

    /// A newer version on the App Store than `current`, from the public lookup. No backend involved; nil on any failure.
    public static func storeVersion(bundleId: String, current: String) async -> String? {
        var c = URLComponents(string: "https://itunes.apple.com/lookup")!
        // The store front of this phone's region (an app missing from the US store answers nothing there); the hour defeats a stale CDN copy.
        var items = [URLQueryItem(name: "bundleId", value: bundleId), URLQueryItem(name: "t", value: String(Int(Date().timeIntervalSince1970 / 3600)))]
        if let region = Locale.current.region?.identifier { items.append(URLQueryItem(name: "country", value: region.lowercased())) }
        c.queryItems = items
        guard let url = c.url else { return nil }
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 5)
        req.httpMethod = "GET"
        guard let (data, resp) = try? await URLSession.shared.data(for: req), (resp as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return newerStoreVersion(data, current: current)
    }

    /// The App Store version in a lookup answer when it is newer than `current`.
    public static func newerStoreVersion(_ data: Data, current: String) -> String? {
        struct Answer: Decodable { struct R: Decodable { let version: String? }; let results: [R] }
        guard let a = try? JSONDecoder().decode(Answer.self, from: data), let v = a.results.first?.version, !v.isEmpty else { return nil }
        return VersionGate.code(from: v) > VersionGate.code(from: current) ? v : nil
    }
}

/// What the first-run guidance remembers on this phone (UserDefaults, like Android's Prefs).
public enum FirstRunStore {
    private static var d: UserDefaults { .standard }
    public static var introCardsSeen: Bool { get { d.bool(forKey: "fr_intro_seen") } set { d.set(newValue, forKey: "fr_intro_seen") } }
    public static var tourSeen: Bool { get { d.bool(forKey: "fr_tour_seen") } set { d.set(newValue, forKey: "fr_tour_seen") } }
    public static var locationAskedAt: TimeInterval { get { d.double(forKey: "fr_loc_asked") } set { d.set(newValue, forKey: "fr_loc_asked") } }
    public static var notifAskedOnLaunch: Bool { get { d.bool(forKey: "fr_notif_asked") } set { d.set(newValue, forKey: "fr_notif_asked") } }
    public static var nudgeShownAt: TimeInterval { get { d.double(forKey: "fr_nudge_shown") } set { d.set(newValue, forKey: "fr_nudge_shown") } }
    public static var nudgeDismissals: Int { get { d.integer(forKey: "fr_nudge_dismissed") } set { d.set(newValue, forKey: "fr_nudge_dismissed") } }
    public static var launches: Int { d.integer(forKey: "fr_launches") }
    nonisolated(unsafe) private static var counted = false
    /// Once per process.
    public static func countLaunch() {
        guard !counted else { return }
        counted = true; d.set(launches + 1, forKey: "fr_launches")
    }
}

/// This launch's prompts: nil until decided. The screens show theirs only when it is this.
@MainActor @Observable
public final class LaunchPrompt {
    public static let shared = LaunchPrompt()
    /// The launch prompt: update, location, notifications or none.
    public var current: FirstRun.Prompt?
    /// Home's turn: the tour or the nudge.
    public var home: FirstRun.Prompt?
    /// Help → "Show the app tour": the tour shows on Home now, whatever this launch already showed.
    public var tourRequested = false
}
