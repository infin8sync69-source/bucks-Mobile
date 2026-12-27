import Foundation
import CoreLocation

/// Place search, address lookup and road routes for the live map (same providers, order and fall-backs as MapServices.kt):
///  - Mapbox (when a token is built in, `MapServices.token`): forward geocoding v6 for search, Directions v5 for routes with turn-by-turn steps.
///  - Photon (photon.komoot.io): search as you type when Mapbox is unavailable, and "what's at this point".
///  - Nominatim: the fall-back search when Photon can't be reached.
///  - OSRM (router.project-osrm.org, routing.openstreetmap.de for bike and foot): routes without Mapbox.
/// Every call fails soft (nil / empty), so the app falls back to straight lines and the built-in place list.
public enum MapServices {
    public struct PlaceHit: Hashable, Sendable {
        public var name: String; public var detail: String; public var at: LatLng; public var source: String
        public init(name: String, detail: String, at: LatLng, source: String = "MAP") { self.name = name; self.detail = detail; self.at = at; self.source = source }
    }
    public struct GeoAddress: Hashable, Sendable {
        public var line1: String; public var line2: String; public var city: String; public var state: String; public var pincode: String
        public init(line1: String = "", line2: String = "", city: String = "", state: String = "", pincode: String = "") {
            self.line1 = line1; self.line2 = line2; self.city = city; self.state = state; self.pincode = pincode
        }
    }
    /// One instruction of a route: what to do, how long the step is, where the maneuver happens, and its type and modifier (for the arrow).
    public struct Step: Hashable, Sendable { public var text: String; public var metres: Double; public var at: LatLng; public var type: String; public var modifier: String }
    public struct RoadRoute: Hashable, Sendable {
        public var km: Double; public var minutes: Int; public var points: [LatLng]; public var steps: [Step] = []
    }

    /// Mapbox public token (pk.*, made to ship inside apps), set at launch from Info.plist (MapboxToken). Empty: OpenStreetMap servers only.
    nonisolated(unsafe) public static var token = ""

    // The same pin, search and route are not asked for (and billed) again for a while; see Memo.
    private static let labels = Memo<String>(max: 200, ttl: 24 * 3600)
    private static let areas = Memo<String>(max: 100, ttl: 24 * 3600)
    private static let reverseAddresses = Memo<GeoAddress>(max: 120, ttl: 24 * 3600)
    private static let searches = Memo<[PlaceHit]>(max: 60, ttl: 600)
    private static let routes = Memo<RoadRoute>(max: 40, ttl: 600)
    private static let liveRoutes = Memo<RoadRoute>(max: 20, ttl: 120)   // driving-traffic: the minutes change with the traffic
    /// `at` to about 11 m (4 places) or 1 km (2): close enough to be the same answer.
    static func cell(_ at: LatLng, places: Int = 4) -> String { String(format: "%.\(places)f,%.\(places)f", locale: Locale(identifier: "en_US_POSIX"), at.lat, at.lng) }

    private static let userAgent = "Bucks-iOS/1.0 (com.bucksios.app)"
    private static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral; c.timeoutIntervalForRequest = 10; c.timeoutIntervalForResource = 15
        return URLSession(configuration: c)
    }()

    private static func get(_ url: String) async -> Any? {
        guard let u = URL(string: url) else { return nil }
        var req = URLRequest(url: u)
        req.setValue(userAgent, forHTTPHeaderField: "User-Agent"); req.setValue("application/json", forHTTPHeaderField: "Accept")
        guard let (data, resp) = try? await session.data(for: req), (resp as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return try? JSONSerialization.jsonObject(with: data)
    }
    private static func enc(_ s: String) -> String { s.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed.subtracting(CharacterSet(charactersIn: "&=+#"))) ?? s }
    private static func str(_ o: [String: Any], _ k: String) -> String? { (o[k] as? String).flatMap { $0.isEmpty ? nil : $0 } }

    private static func hit(of f: [String: Any]) -> PlaceHit? {
        guard let c = (f["geometry"] as? [String: Any])?["coordinates"] as? [Double], c.count >= 2, let p = f["properties"] as? [String: Any] else { return nil }
        let street = [str(p, "housenumber"), str(p, "street")].compactMap { $0 }.joined(separator: " ")
        let streetOrNil = street.isEmpty ? nil : street
        guard let name = str(p, "name") ?? streetOrNil ?? str(p, "district") ?? str(p, "city") else { return nil }
        var seen = Set<String>()
        let detail = [streetOrNil.flatMap { $0 != name ? $0 : nil }, str(p, "locality") ?? str(p, "district"), str(p, "city"), str(p, "state")]
            .compactMap { $0 }.filter { $0 != name && seen.insert($0).inserted }.joined(separator: ", ")
        return PlaceHit(name: name, detail: detail, at: LatLng(c[1], c[0]))
    }

    /// Nominatim (OpenStreetMap's own search) result row, used when Photon can't be reached.
    private static func nominatimHit(_ o: [String: Any]) -> PlaceHit? {
        guard let lat = str(o, "lat").flatMap(Double.init), let lon = str(o, "lon").flatMap(Double.init), let full = str(o, "display_name") else { return nil }
        let name = str(o, "name") ?? full.components(separatedBy: ",")[0].trimmingCharacters(in: .whitespaces)
        let rest = full.components(separatedBy: ",").dropFirst().map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.prefix(3).joined(separator: ", ")
        return PlaceHit(name: name, detail: rest, at: LatLng(lat, lon))
    }

    private static func dedupedNearestFirst(_ hits: [PlaceHit], near: LatLng) -> [PlaceHit] {
        var seen = Set<String>()
        return hits.filter { seen.insert($0.name + $0.detail).inserted }.sorted { Geo.distanceKm(near, $0.at) < Geo.distanceKm(near, $1.at) }
    }

    /// Places matching `query`, nearest to `near` first. Nil when no search server could be reached (so "offline" isn't shown as "no places").
    private static func mapboxHit(_ f: [String: Any]) -> PlaceHit? {
        guard let c = (f["geometry"] as? [String: Any])?["coordinates"] as? [Double], c.count >= 2, let p = f["properties"] as? [String: Any],
              let name = str(p, "name") else { return nil }
        return PlaceHit(name: name, detail: str(p, "place_formatted") ?? "", at: LatLng(c[1], c[0]))
    }
    private static func deduped(_ hits: [PlaceHit]) -> [PlaceHit] { var seen = Set<String>(); return hits.filter { seen.insert($0.name + $0.detail).inserted } }

    public static func searchOrNull(_ query: String, near: LatLng) async -> [PlaceHit]? {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard q.count >= 3 else { return [] }
        // Bucks' own places first (live pages, areas, dropped pins, India Post pincodes & villages), matching Android.
        let ours = Backend.shared.enabled ? (try? await Backend.shared.searchPlaces(q, near: near)) : nil
        let theirs = await searches.of(q.lowercased() + "@" + cell(near, places: 2)) { await searchNow(q, near: near) }
        guard let ours else { return theirs }
        var seen = Set<String>()
        return (ours + (theirs ?? [])).filter {
            let k = "\($0.name.lowercased())@\((($0.at.lat * 500).rounded())),\((($0.at.lng * 500).rounded()))"
            return seen.insert(k).inserted
        }
    }
    private static func searchNow(_ q: String, near: LatLng) async -> [PlaceHit]? {
        if !token.isEmpty {
            // Mapbox answered: its answer stands, even with no places (it already ranks by relevance and proximity). Only an unreachable
            // Mapbox falls through to the public servers, which don't allow an app's production traffic.
            if let m = await get("https://api.mapbox.com/search/geocode/v6/forward?q=\(enc(q))&proximity=\(near.lng),\(near.lat)&limit=8&language=en&access_token=\(token)") as? [String: Any] {
                return deduped((m["features"] as? [[String: Any]])?.compactMap(mapboxHit) ?? [])
            }
        }
        let photon = await get("https://photon.komoot.io/api/?q=\(enc(q))&lat=\(near.lat)&lon=\(near.lng)&limit=8&lang=en") as? [String: Any]
        let a = (photon?["features"] as? [[String: Any]])?.compactMap(hit(of:))
        if let a, !a.isEmpty { return dedupedNearestFirst(a, near: near) }
        let nom = await get("https://nominatim.openstreetmap.org/search?format=jsonv2&limit=8&q=\(enc(q))") as? [[String: Any]]
        if let b = nom?.compactMap(nominatimHit) { return dedupedNearestFirst(b, near: near) }
        return a != nil ? [] : nil
    }
    /// Places matching `query`, nearest first; empty when offline.
    public static func search(_ query: String, near: LatLng) async -> [PlaceHit] { await searchOrNull(query, near: near) ?? [] }

    /// A short name for the point: "12th Main, Indiranagar" or a landmark; nil when offline. Mapbox when a token is built in (the public
    /// Photon server is only a fallback: it is not meant for an app's traffic, and this runs every time a pick-up pin settles).
    public static func label(at: LatLng) async -> String? { await labels.of(cell(at)) { await labelNow(at: at) } }
    private static func labelNow(at: LatLng) async -> String? {
        let found: PlaceHit?
        if !token.isEmpty, let places = await mapboxPlaces(at: at) { found = places.first } else { found = await photonPlace(at: at) }
        guard let h = found else { return nil }
        let area = h.detail.components(separatedBy: ", ").first { !$0.isEmpty }
        return [h.name, area.flatMap { $0 != h.name ? $0 : nil }].compactMap { $0 }.joined(separator: ", ")
    }
    /// Neighbourhood, locality or town around `at` (never a street or house number).
    public static func areaName(at: LatLng) async -> String? { await areas.of(cell(at, places: 3)) { await areaNameNow(at: at) } }
    private static func areaNameNow(at: LatLng) async -> String? {
        if !token.isEmpty,
           let o = await get("https://api.mapbox.com/search/geocode/v6/reverse?longitude=\(at.lng)&latitude=\(at.lat)&types=neighborhood,locality,place&limit=1&language=en&access_token=\(token)") as? [String: Any],
           let feats = o["features"] as? [[String: Any]],
           let p = feats.first?["properties"] as? [String: Any],
           let n = str(p, "name") {
            return n
        }
        guard let o = await get("https://photon.komoot.io/reverse?lat=\(at.lat)&lon=\(at.lng)&limit=1&lang=en") as? [String: Any],
              let p = (o["features"] as? [[String: Any]])?.first?["properties"] as? [String: Any] else { return nil }
        return str(p, "district") ?? str(p, "locality") ?? str(p, "city") ?? str(p, "county")
    }

    /// Full street address + 6-digit Indian pincode at `at`, cached per ~11 m cell.
    /// 4-tier waterfall: Mapbox -> Apple CLGeocoder -> Photon -> Nominatim (when pincode is missing) -> India Post enrichment.
    public static func reverseAddress(at: LatLng) async -> GeoAddress? {
        await reverseAddresses.of(cell(at)) { await reverseAddressNow(at: at) }
    }
    private static func extractIndianPincode(_ raw: String?) -> String {
        let digits = (raw ?? "").filter(\.isNumber)
        if digits.count >= 6 {
            let candidate = String(digits.prefix(6))
            if candidate.range(of: "^[1-9][0-9]{5}$", options: .regularExpression) != nil { return candidate }
        }
        return ""
    }

    private static func mergeAddr(_ primary: GeoAddress?, _ fallback: GeoAddress?) -> GeoAddress? {
        guard let primary else { return fallback }
        guard let fallback else { return primary }
        return GeoAddress(
            line1: primary.line1.isEmpty ? fallback.line1 : primary.line1,
            line2: primary.line2.isEmpty ? fallback.line2 : primary.line2,
            city: primary.city.isEmpty ? fallback.city : primary.city,
            state: primary.state.isEmpty ? fallback.state : primary.state,
            pincode: primary.pincode.isEmpty ? fallback.pincode : primary.pincode
        )
    }
    private static func nativeReverseAddress(at: LatLng) async -> GeoAddress? {
        let loc = CLLocation(latitude: at.lat, longitude: at.lng)
        guard let pm = try? await CLGeocoder().reverseGeocodeLocation(loc, preferredLocale: Locale(identifier: "en_IN")).first else { return nil }
        let street = [pm.subThoroughfare, pm.thoroughfare].compactMap { $0 }.joined(separator: " ")
        let name = pm.name.flatMap { n in (n != pm.postalCode && n != street && n.range(of: "^[0-9]+$", options: .regularExpression) == nil) ? n : nil }
        var seen = Set<String>()
        let line1 = [name, street.isEmpty ? nil : street].compactMap { $0 }.filter { !$0.isEmpty && seen.insert($0).inserted }.joined(separator: ", ")
        let line2 = pm.subLocality ?? pm.subAdministrativeArea ?? ""
        let city = pm.locality ?? pm.subAdministrativeArea ?? ""
        let state = pm.administrativeArea ?? ""
        let pin = extractIndianPincode(pm.postalCode)
        let out = GeoAddress(line1: line1, line2: line2, city: city, state: state, pincode: pin)
        return (!out.line1.isEmpty || !out.city.isEmpty || !out.pincode.isEmpty) ? out : nil
    }
    private static func nominatimReverseAddress(at: LatLng) async -> GeoAddress? {
        guard let o = await get("https://nominatim.openstreetmap.org/reverse?format=jsonv2&lat=\(at.lat)&lon=\(at.lng)&zoom=18&addressdetails=1") as? [String: Any],
              let a = o["address"] as? [String: Any] else { return nil }
        let road = [str(a, "house_number"), str(a, "road")].compactMap { $0 }.joined(separator: " ")
        var seen = Set<String>()
        let line1 = [str(o, "name").flatMap { $0 != road ? $0 : nil }, road.isEmpty ? nil : road, str(a, "neighbourhood")]
            .compactMap { $0 }.filter { !$0.isEmpty && seen.insert($0).inserted }.joined(separator: ", ")
        let line2 = str(a, "suburb") ?? str(a, "village") ?? str(a, "hamlet") ?? str(a, "county") ?? ""
        let city = str(a, "city") ?? str(a, "town") ?? str(a, "state_district") ?? str(a, "county") ?? str(a, "village") ?? ""
        let state = str(a, "state") ?? ""
        let pin = extractIndianPincode(str(a, "postcode"))
        let out = GeoAddress(line1: line1, line2: line2, city: city, state: state, pincode: pin)
        return (!out.line1.isEmpty || !out.city.isEmpty || !out.pincode.isEmpty) ? out : nil
    }
    private static func reverseAddressNow(at: LatLng) async -> GeoAddress? {
        var acc: GeoAddress?
        // 1. Mapbox
        if !token.isEmpty,
           let o = await get("https://api.mapbox.com/search/geocode/v6/reverse?longitude=\(at.lng)&latitude=\(at.lat)&types=address,street,neighborhood,locality,postcode,place,region&limit=1&language=en&access_token=\(token)") as? [String: Any],
           let props = (o["features"] as? [[String: Any]])?.first?["properties"] as? [String: Any] {
            let ctx = props["context"] as? [String: Any]
            func cName(_ k: String) -> String { (ctx?[k] as? [String: Any]).flatMap { str($0, "name") } ?? "" }
            let street = str(props, "name") ?? cName("street")
            var seen = Set<String>()
            let line1 = [street, cName("neighborhood")].filter { !$0.isEmpty && seen.insert($0).inserted }.joined(separator: ", ")
            let line2 = cName("locality")
            let place = cName("place")
            let city = place.isEmpty ? line2 : place
            let state = cName("region")
            let pin = extractIndianPincode(cName("postcode"))
            let mb = GeoAddress(line1: line1, line2: line2, city: city, state: state, pincode: pin)
            if !mb.line1.isEmpty || !mb.city.isEmpty || !mb.pincode.isEmpty { acc = mb }
        }
        // 2. Apple native CLGeocoder
        if acc == nil || acc?.pincode.count != 6 || (acc?.line1.isEmpty ?? true) {
            acc = mergeAddr(acc, await nativeReverseAddress(at: at))
        }
        // 3. Photon reverse fallback
        if acc == nil || (acc?.line1.isEmpty ?? true) || (acc?.city.isEmpty ?? true) {
            if let o = await get("https://photon.komoot.io/reverse?lat=\(at.lat)&lon=\(at.lng)&limit=1&lang=en") as? [String: Any],
               let p = (o["features"] as? [[String: Any]])?.first?["properties"] as? [String: Any] {
                let street = [str(p, "housenumber"), str(p, "street")].compactMap { $0 }.joined(separator: " ")
                let line1 = [str(p, "name").flatMap { $0 != street ? $0 : nil }, street.isEmpty ? nil : street].compactMap { $0 }.joined(separator: ", ")
                let line2 = str(p, "district") ?? str(p, "locality") ?? ""
                let city = str(p, "city") ?? str(p, "county") ?? str(p, "locality") ?? ""
                let state = str(p, "state") ?? ""
                let pin = extractIndianPincode(str(p, "postcode"))
                let ph = GeoAddress(line1: line1, line2: line2, city: city, state: state, pincode: pin)
                if !ph.line1.isEmpty || !ph.city.isEmpty || !ph.pincode.isEmpty { acc = mergeAddr(acc, ph) }
            }
        }
        // 4. Nominatim reverse (fills Indian postcodes missed in small towns / rural areas)
        if acc == nil || acc?.pincode.count != 6 {
            acc = mergeAddr(acc, await nominatimReverseAddress(at: at))
        }
        // 5. India Post enrichment when we have a 6-digit pincode but blank city/state
        if let cur = acc, cur.pincode.count == 6, (cur.city.isEmpty || cur.state.isEmpty),
           let info = await Pincode.lookupDetails(cur.pincode) {
            acc = GeoAddress(line1: cur.line1, line2: cur.line2, city: cur.city.isEmpty ? info.city : cur.city, state: cur.state.isEmpty ? info.state : cur.state, pincode: cur.pincode)
        }
        return acc
    }

    /// Mapbox's places at `at` (empty: nothing there); nil only when Mapbox couldn't be reached.
    private static func mapboxPlaces(at: LatLng) async -> [PlaceHit]? {
        let url = "https://api.mapbox.com/search/geocode/v6/reverse?longitude=\(at.lng)&latitude=\(at.lat)&types=address,street,neighborhood,locality,place&language=en&access_token=\(token)"
        guard let o = await get(url) as? [String: Any] else { return nil }
        return (o["features"] as? [[String: Any]])?.compactMap(mapboxHit) ?? []
    }
    private static func photonPlace(at: LatLng) async -> PlaceHit? {
        guard let o = await get("https://photon.komoot.io/reverse?lat=\(at.lat)&lon=\(at.lng)&limit=1&lang=en") as? [String: Any],
              let f = (o["features"] as? [[String: Any]])?.first else { return nil }
        return hit(of: f)
    }

    /// Road route for `profile` (driving, driving-traffic, cycling, walking) with its turn-by-turn steps; nil when offline or no route
    /// (the caller draws a straight line instead).
    public static func route(from: LatLng, to: LatLng, profile: String = "driving") async -> RoadRoute? {
        await (profile.contains("traffic") ? liveRoutes : routes).of(profile + ":" + cell(from) + ">" + cell(to)) { await routeNow(from: from, to: to, profile: profile) }
    }
    private static func routeNow(from: LatLng, to: LatLng, profile: String) async -> RoadRoute? {
        let xy = "\(from.lng),\(from.lat);\(to.lng),\(to.lat)"
        // No route from Mapbox: the caller draws a straight line, OSRM isn't asked. Only an unreachable Mapbox falls through.
        if !token.isEmpty, let m = await get("https://api.mapbox.com/directions/v5/mapbox/\(profile)/\(xy)?overview=full&geometries=geojson&steps=true&language=en&access_token=\(token)") as? [String: Any] {
            return parseRoute(m, from: from, to: to)
        }
        let host = profile.hasPrefix("cycling") ? "https://routing.openstreetmap.de/routed-bike" : profile.hasPrefix("walking") ? "https://routing.openstreetmap.de/routed-foot" : "https://router.project-osrm.org"
        return parseRoute(await get("\(host)/route/v1/driving/\(xy)?overview=full&geometries=geojson&steps=true") as? [String: Any], from: from, to: to)
    }

    /// The instruction when the server gives none (OSRM): same wording as Android.
    static func words(type: String, modifier mod: String, name: String) -> String {
        let onto = name.isEmpty ? "" : " onto \(name)"
        switch type {
        case "depart": return name.isEmpty ? "Start" : "Head out on \(name)"
        case "arrive": return "You have arrived"
        case "roundabout", "rotary", "roundabout turn": return "Take the roundabout\(onto)"
        case "merge": return "Merge\(onto)"
        case "fork": return "Keep \(mod.isEmpty ? "straight" : mod) at the fork\(onto)"
        case "end of road": return "At the end of the road, turn \(mod.isEmpty ? "ahead" : mod)\(onto)"
        case "on ramp", "off ramp": return "Take the ramp\(onto)"
        case "new name", "continue": return mod == "uturn" ? "Make a U-turn" : "Continue\(onto)"
        default: return mod == "uturn" ? "Make a U-turn" : (mod.isEmpty || mod == "straight") ? "Continue straight\(onto)" : "Turn \(mod)\(onto)"
        }
    }

    /// Mapbox and OSRM answer alike: routes[0] with distance (m), duration (s), a GeoJSON line and legs[].steps[] (maneuver with type,
    /// modifier, location, and Mapbox's own instruction text).
    static func parseRoute(_ o: [String: Any]?, from: LatLng, to: LatLng) -> RoadRoute? {
        guard let r = (o?["routes"] as? [[String: Any]])?.first, let metres = r["distance"] as? Double, let seconds = r["duration"] as? Double else { return nil }
        let pts: [LatLng] = ((r["geometry"] as? [String: Any])?["coordinates"] as? [[Double]] ?? []).compactMap { $0.count >= 2 ? LatLng($0[1], $0[0]) : nil }
        let steps: [Step] = ((r["legs"] as? [[String: Any]]) ?? []).flatMap { ($0["steps"] as? [[String: Any]]) ?? [] }.compactMap { so in
            guard let mv = so["maneuver"] as? [String: Any], let loc = mv["location"] as? [Double], loc.count >= 2 else { return nil }
            let type = str(mv, "type") ?? "", mod = str(mv, "modifier") ?? ""
            return Step(text: str(mv, "instruction") ?? words(type: type, modifier: mod, name: str(so, "name") ?? ""), metres: so["distance"] as? Double ?? 0,
                        at: LatLng(loc[1], loc[0]), type: type, modifier: mod)
        }
        return RoadRoute(km: (metres / 100).rounded() / 10, minutes: max(1, Int((seconds / 60).rounded())), points: pts.isEmpty ? [from, to] : pts, steps: steps)
    }
}
