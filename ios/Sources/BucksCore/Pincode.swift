import Foundation

/// City, state and post-office locality details for a 6-digit Indian pincode (India Post's public directory),
/// cached in memory so delivery addresses fill cleanly. Best effort: offline or unknown returns nil.
public struct PincodeInfo: Hashable, Sendable {
    public var city: String
    public var state: String
    public var area: String
    public var offices: [String]
    public init(city: String, state: String, area: String = "", offices: [String] = []) {
        self.city = city; self.state = state; self.area = area; self.offices = offices
    }
}

public enum Pincode {
    private static let cache = Memo<PincodeInfo>(max: 80, ttl: 24 * 3600)

    public static func lookupDetails(_ pin: String) async -> PincodeInfo? {
        guard pin.range(of: "^[1-9][0-9]{5}$", options: .regularExpression) != nil,
              let url = URL(string: "https://api.postalpincode.in/pincode/\(pin)") else { return nil }
        return await cache.of(pin) {
            var req = URLRequest(url: url); req.timeoutInterval = 8
            guard let (data, resp) = try? await URLSession.shared.data(for: req),
                  (resp as? HTTPURLResponse)?.statusCode == 200,
                  let arr = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]],
                  let list = arr.first?["PostOffice"] as? [[String: Any]],
                  let first = list.first,
                  let city = first["District"] as? String,
                  let state = first["State"] as? String,
                  !city.isEmpty, !state.isEmpty else { return nil }
            var seen = Set<String>()
            let offices = list.compactMap { ($0["Name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty && seen.insert($0).inserted }
            return PincodeInfo(city: city, state: state, area: offices.first ?? "", offices: offices)
        }
    }

    public static func lookup(_ pin: String) async -> (city: String, state: String)? {
        guard let info = await lookupDetails(pin) else { return nil }
        return (info.city, info.state)
    }
}
