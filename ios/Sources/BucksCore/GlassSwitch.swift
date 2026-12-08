import Foundation

/// The remote switch for the glass redesign (handoff §6c): off by default, with the old UI kept as the fallback for one release.
///
/// The server's `settings` row `glass_ui_ios` holds a rollout percentage, 0–100 (no row = 0 = off). A signed-in account is in the
/// rollout when its stable bucket (0–99, from its id) is below that number, so staff and pilot accounts can be let in at a low
/// percentage by bucket and the share raised to 10, 50 and 100 without a release. The answer is cached and takes effect at the next
/// launch: the UI never swaps under someone mid-session. `settings` is readable by any signed-in account; no new server call or table.
public enum GlassSwitch {
    static let cacheKey = "glass_ui_on"
    public static let settingKey = "glass_ui_ios"

    /// This launch's answer: the cached value from the last check, off when there is none.
    public static let isOn: Bool = UserDefaults.standard.bool(forKey: cacheKey)

    /// 0–99 for an account id, the same on every phone and every launch (FNV-1a; Swift's own hash changes per launch).
    public static func bucket(_ id: String) -> Int {
        var h: UInt64 = 0xcbf29ce484222325
        for b in id.lowercased().utf8 { h ^= UInt64(b); h = h &* 0x100000001b3 }
        return Int(h % 100)
    }

    /// In the rollout at this percentage? 0 is nobody, 100 everybody.
    public static func included(_ id: String, percent: Double) -> Bool {
        percent >= 100 || (percent > 0 && Double(bucket(id)) < percent)
    }

    /// Reads the percentage and stores the answer for the next launch. A failed read keeps the last answer.
    public static func refresh(userId: String, defaults: UserDefaults = .standard) async {
        do {
            let percent = try await Backend.shared.settingValue(settingKey) ?? 0
            defaults.set(included(userId, percent: percent), forKey: cacheKey)
        } catch {}
    }
}
