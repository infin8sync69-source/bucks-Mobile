import Foundation

/// Optional soft-upgrade gate backed by `public.settings` (`min_app_version_ios`, encoded as `major * 10000 + minor * 100 + patch`,
/// e.g. `10203` for `1.2.3`). When the setting row is absent or unreachable, no banner is shown so pilot/offline launches are never blocked.
public enum VersionGate {
    public static let settingKey = "min_app_version_ios"

    /// Turns a semantic version string like `"1.2.3"` into a comparable integer (`10203`).
    public static func code(from version: String) -> Int {
        let parts = version.split(separator: ".").compactMap { Int($0) }
        let major = parts.indices.contains(0) ? parts[0] : 0
        let minor = parts.indices.contains(1) ? parts[1] : 0
        let patch = parts.indices.contains(2) ? parts[2] : 0
        return major * 10_000 + minor * 100 + patch
    }

    public static func format(code: Int) -> String {
        guard code > 0 else { return "" }
        return "\(code / 10_000).\((code / 100) % 100).\(code % 100)"
    }

    /// Returns the required version label (e.g. `"1.2.3"`) if this build is older than `settings.min_app_version_ios`, else nil.
    public static func checkUpdateNeeded(currentVersion: String? = nil) async -> String? {
        let version = currentVersion ?? (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.0.0")
        guard let minCodeDouble = (try? await Backend.shared.settingValue(settingKey)) ?? nil else { return nil }
        let minCode = Int(minCodeDouble)
        guard minCode > 0, code(from: version) < minCode else { return nil }
        return format(code: minCode)
    }
}
