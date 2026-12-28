import Foundation

/// Parsed payload from `https://bucks.app/join?ref=...&role=...&area=...` or `bucks://join?...`.
public struct ReferralLink: Equatable, Sendable {
    public let ref: String
    public let role: String
    public let area: String
    public let service: String

    public init(ref: String, role: String = "GENERAL", area: String = "", service: String = "") {
        self.ref = ref; self.role = role; self.area = area; self.service = service
    }

    /// Role-aware destination hint once signed in.
    public var targetHint: String {
        switch role {
        case "DRIVER", "RIDER": "vehicles"
        case "BUSINESS", "SERVICE": "listings"
        default: "referrals"
        }
    }
}

/// Pure parser and session holder for incoming referral deep links (mirror of Android `PendingReferral.kt`).
@MainActor
public final class PendingReferral {
    public static let shared = PendingReferral()
    private static let validRoles: Set<String> = ["RIDER", "DRIVER", "BUSINESS", "STORE_RIDER", "SERVICE", "GENERAL"]

    public private(set) var current: ReferralLink?

    nonisolated public static func parse(_ rawUrl: String?) -> ReferralLink? {
        guard let raw = rawUrl?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty,
              let comps = URLComponents(string: raw) else { return nil }
        let scheme = (comps.scheme ?? "").lowercased()
        let host = (comps.host ?? "").lowercased()
        let path = comps.path.lowercased()
        let isCustomJoin = scheme == "bucks" && host == "join"
        let isWebJoin = (scheme == "https" || scheme == "http") && (host == "bucks.app" || host == "www.bucks.app") && path.hasPrefix("/join")
        guard isCustomJoin || isWebJoin else { return nil }
        let items = comps.queryItems ?? []
        func val(_ name: String) -> String {
            items.first { $0.name.lowercased() == name }?.value?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        }
        let ref = val("ref")
        guard ref.range(of: #"^[A-Za-z0-9-]{6,40}$"#, options: .regularExpression) != nil else { return nil }
        let rawRole = val("role").uppercased()
        let role = validRoles.contains(rawRole) ? rawRole : "GENERAL"
        let area = String(val("area").replacingOccurrences(of: "+", with: " ").prefix(40))
        let service = String(val("service").uppercased().prefix(30))
        return ReferralLink(ref: ref, role: role, area: area, service: service)
    }

    @discardableResult public func capture(_ url: URL) -> ReferralLink? {
        guard let parsed = Self.parse(url.absoluteString) else { return nil }
        current = parsed
        return parsed
    }

    public func take() -> ReferralLink? {
        let out = current
        current = nil
        return out
    }
}
