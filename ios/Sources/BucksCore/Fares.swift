import Foundation

/// The platform fares, as the server prices a ride (`request_ride`: `dispatch_cfg('fare_base') + dispatch_cfg('fare_<kind>_per_km') × km`).
/// Read from `settings` after sign-in (readable by any signed-in account); until then, or if the read fails, the server's own
/// defaults (fare_base 20, bike 8, auto 12, cab 18 per km) stand in, which are also what dispatch_cfg falls back to.
public enum Fares {
    nonisolated(unsafe) public static var base: Double = 20
    nonisolated(unsafe) public static var perKm: [VehicleKind: Double] = [.bike: 8, .auto: 12, .cab: 18]
    nonisolated(unsafe) public static private(set) var loaded = false

    public static func perKm(_ k: VehicleKind) -> Double { perKm[k] ?? Double(k.farePerKm) }

    /// The fare for a trip of `km`, rounded as the server rounds it.
    public static func fare(_ k: VehicleKind, km: Double) -> Int { Int((base + perKm(k) * km).rounded()) }

    /// "₹20 + ₹12/km": the rate itself, never an invented example trip.
    public static func rateLine(_ k: VehicleKind) -> String { "₹\(fmt(base)) + ₹\(fmt(perKm(k)))/km" }

    private static func fmt(_ v: Double) -> String { v.rounded() == v ? String(Int(v)) : String(format: "%.1f", v) }

    public static func refresh() async {
        struct Row: Decodable { var key: String; var value: Double }
        let keys = ["fare_base", "fare_bike_per_km", "fare_auto_per_km", "fare_cab_per_km"]
        guard let rows: [Row] = try? await Backend.shared.select("settings", filters: [.isIn("key", keys)]) else { return }
        for r in rows {
            switch r.key {
            case "fare_base": base = r.value
            case "fare_bike_per_km": perKm[.bike] = r.value
            case "fare_auto_per_km": perKm[.auto] = r.value
            case "fare_cab_per_km": perKm[.cab] = r.value
            default: break
            }
        }
        loaded = true
    }
}
