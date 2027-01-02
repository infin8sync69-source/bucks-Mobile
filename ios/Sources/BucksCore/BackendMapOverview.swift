import Foundation

/// One page on the Home map's overview (map_overview.sql): what a search hit carries, plus where it is.
public struct MapSpot: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var kind: String
    public var title: String
    public var category: String?
    public var description: String?
    public var photoUrl: String?
    public var area: String?
    public var online: Bool?
    public var trustUp: Int?
    public var trustDown: Int?
    public var details: JSONValue?
    public var typeKey: String?
    public var lat: Double
    public var lng: Double
    public var at: LatLng { LatLng(lat, lng) }
    /// The same page as a search hit, for the preview card a tapped pin opens.
    public var hit: SearchHit { SearchHit(spot: self) }
}

extension SearchHit {
    init(spot s: MapSpot) {
        id = s.id; kind = s.kind; title = s.title; category = s.category ?? ""; description = s.description ?? ""; photoUrl = s.photoUrl
        area = s.area ?? ""; online = s.online ?? false; trustUp = s.trustUp ?? 0; trustDown = s.trustDown ?? 0; details = s.details ?? .object([:])
        distanceM = 0; matchedItem = nil; matchedPrice = nil; minPrice = nil; typeKey = s.typeKey; groupKey = nil; section = nil
    }
}

extension Backend {
    /// Every live page I may see, at any distance. Throws when the server doesn't have map_overview yet; Home then centres on me as before.
    public func mapOverview(limit: Int = 300) async throws -> [MapSpot] {
        try await rpcList("map_overview", ["lim": limit])
    }
}

/// The points an overview frames: all of them, less any far from the rest, so one page on another continent (a test page made from an
/// emulator's default position) doesn't zoom the map out to the whole world. Keeps what lies within `maxKm` of the median point; when
/// that would drop half or more, it keeps everything. The pages left out are still pins, one pan away. (Android: overviewFrame.)
public func overviewFrame(_ points: [LatLng], maxKm: Double = 1500) -> [LatLng] {
    guard points.count >= 3 else { return points }
    let mid = LatLng(points.map(\.lat).sorted()[points.count / 2], points.map(\.lng).sorted()[points.count / 2])
    let near = points.filter { Geo.distanceKm(mid, $0) <= maxKm }
    return near.count * 2 > points.count ? near : points
}

/// The letter a page's pin shows while it has no photo: the first letter or digit of its name, or "•".
public func pinLetter(_ name: String) -> String {
    guard let ch = name.first(where: { $0.isLetter || $0.isNumber }) else { return "•" }
    return String(ch).uppercased()
}
