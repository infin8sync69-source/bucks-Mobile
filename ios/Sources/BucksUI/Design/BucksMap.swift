import SwiftUI
import MapKit
import CoreImage
import BucksCore
#if canImport(UIKit)
import UIKit
typealias PlatformColor = UIColor
public typealias MapViewRepresentable = UIViewRepresentable
#elseif canImport(AppKit)
import AppKit
typealias PlatformColor = NSColor
public typealias MapViewRepresentable = NSViewRepresentable
#endif

public struct MapPin: Identifiable {
    public let id: String
    public var at: LatLng
    public var title: String
    public var tint: Color
    public var isMe: Bool
    /// Drawn as a small rounded label with this text (a place's rank and recommend count) instead of a dot.
    public var badge: String?
    /// The chosen place: its label is drawn filled.
    public var selected: Bool
    /// A page's pin: drawn as its photo (`photo`) in a ring of `tint`, or its first letter while there is no photo.
    public var avatar: Bool
    public var photo: URL?
    public init(id: String, at: LatLng, title: String = "", tint: Color = BucksColor.primary, isMe: Bool = false, badge: String? = nil, selected: Bool = false,
                avatar: Bool = false, photo: URL? = nil) {
        self.id = id; self.at = at; self.title = title; self.tint = tint; self.isMe = isMe; self.badge = badge; self.selected = selected
        self.avatar = avatar; self.photo = photo
    }
}

extension LatLng {
    var coordinate: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: lat, longitude: lng) }
}

/// Lets a screen move and zoom the map it shows (my-location button, zoom buttons, following a moving position). Zoom levels are the
/// web-map ones Android uses (16 = a few streets).
@MainActor public final class MapCommands {
    weak var coordinator: BucksMapCoordinator?
    public init() {}
    public func zoomIn() { coordinator?.zoom(by: 0.5) }
    public func zoomOut() { coordinator?.zoom(by: 2) }
    public func moveTo(_ at: LatLng, zoom: Double? = nil) { coordinator?.move(to: at, zoom: zoom) }
    /// Frames all `points` cleanly on screen so every matching keyword pin (e.g. nearby biriyani spots) is visible together.
    public func fitPoints(_ points: [LatLng], maxZoom: Double = 15.5) { coordinator?.fit(points: points, maxZoom: maxZoom) }
    /// The area on screen now (south, west, north, east); nil before the map has been laid out.
    public func bounds() -> (s: Double, w: Double, n: Double, e: Double)? { coordinator?.bounds() }
}

/// Real street map, drawn from the same tiles as Android: Mapbox Streets (or Satellite with streets) when a token is built in, else
/// OpenStreetMap's own; the street map is desaturated and lifted towards the design's muted grey, and inverted in dark mode.
/// - Normal mode: the camera fits all pins and the route whenever that set changes meaningfully (about 100 m), and tracks `followPin`.
/// - Pick mode (`onCenterChange` set): the user owns the camera. It centres once on the first pin, then only reports where the map centre is.
/// `commands` moves and zooms it from outside, `onLongPress` drops a point, `onUserMove` fires when the person drags the map.
/// `recentre` false (Home): the camera centres on my pin once, then only the person and `commands` move it, so riders appearing or my
/// position updating never pull the map away from what the person is looking at. `onPinTap` gets the id of a tapped pin.
/// `followMe` false (Home): the map never moves to my pin by itself; it opens over southern India and only `commands` and the person move
/// it (Home frames the overview of every page there).
public struct BucksMap: MapViewRepresentable {
    var pins: [MapPin]
    var route: [LatLng]
    var secondaryRoute: [LatLng]
    var circle: (center: LatLng, meters: Double)?
    var zoomMeters: Double
    var followPin: String?
    var onCenterChange: ((LatLng) -> Void)?
    var commands: MapCommands?
    var satellite: Bool
    var onLongPress: ((LatLng) -> Void)?
    var onUserMove: (() -> Void)?
    var recentre: Bool
    var onPinTap: ((String) -> Void)?
    var followMe: Bool
    @Environment(\.colorScheme) private var scheme

    public init(pins: [MapPin], route: [LatLng] = [], secondaryRoute: [LatLng] = [], circle: (center: LatLng, meters: Double)? = nil, zoomMeters: Double = 3000, followPin: String? = nil,
                onCenterChange: ((LatLng) -> Void)? = nil, commands: MapCommands? = nil, satellite: Bool = false,
                onLongPress: ((LatLng) -> Void)? = nil, onUserMove: (() -> Void)? = nil, recentre: Bool = true, onPinTap: ((String) -> Void)? = nil,
                followMe: Bool = true) {
        self.pins = pins; self.route = route; self.secondaryRoute = secondaryRoute; self.circle = circle; self.zoomMeters = zoomMeters; self.followPin = followPin; self.onCenterChange = onCenterChange
        self.commands = commands; self.satellite = satellite; self.onLongPress = onLongPress; self.onUserMove = onUserMove
        self.recentre = recentre; self.onPinTap = onPinTap; self.followMe = followMe
    }

    public func makeCoordinator() -> BucksMapCoordinator { BucksMapCoordinator() }

    private func make(_ context: Context) -> MKMapView {
        let map = MKMapView()
        map.delegate = context.coordinator
        map.showsCompass = false
        #if canImport(UIKit)
        map.showsScale = false
        map.isPitchEnabled = false
        map.isRotateEnabled = false
        let press = UILongPressGestureRecognizer(target: context.coordinator, action: #selector(BucksMapCoordinator.longPressed(_:)))
        press.minimumPressDuration = 0.5
        map.addGestureRecognizer(press)
        #else
        map.isPitchEnabled = false
        map.isRotateEnabled = false
        let press = NSPressGestureRecognizer(target: context.coordinator, action: #selector(BucksMapCoordinator.longPressed(_:)))
        press.minimumPressDuration = 0.5
        map.addGestureRecognizer(press)
        #endif
        let start = (pins.first(where: \.isMe) ?? pins.first)?.at ?? Geo.center
        context.coordinator.attach(map)
        if followMe {
            context.coordinator.setRegion(MKCoordinateRegion(center: start.coordinate, latitudinalMeters: zoomMeters, longitudinalMeters: zoomMeters), animated: false)
        } else {
            context.coordinator.setRegion(MKCoordinateRegion(center: Geo.center.coordinate, latitudinalMeters: 1_600_000, longitudinalMeters: 1_600_000), animated: false)
        }
        return map
    }

    private func update(_ map: MKMapView, _ context: Context) {
        let c = context.coordinator
        c.parent = self
        commands?.coordinator = c
        c.apply(dark: scheme == .dark)
    }

    #if canImport(UIKit)
    public func makeUIView(context: Context) -> MKMapView { make(context) }
    public func updateUIView(_ map: MKMapView, context: Context) { update(map, context) }
    #else
    public func makeNSView(context: Context) -> MKMapView { make(context) }
    public func updateNSView(_ map: MKMapView, context: Context) { update(map, context) }
    #endif
}

/// Map attribution the tile providers require.
public struct MapAttribution: View {
    public init() {}
    public var body: some View {
        Text(MapServices.token.isEmpty ? "© OpenStreetMap contributors" : "© Mapbox © OpenStreetMap")
            .font(.system(size: 9)).foregroundStyle(BucksColor.onSurfaceVariant)
    }
}

// MARK: - Coordinator

@MainActor public final class BucksMapCoordinator: NSObject, MKMapViewDelegate {
    var parent: BucksMap?
    private weak var map: MKMapView?
    private var annotations: [String: PinAnnotation] = [:]
    private var tiles: BucksTiles?
    private var tileKey = ""
    private var routeLine: MKPolyline?
    private var routeKey = ""
    private var secondaryRouteLine: SecondaryPolyline?
    private var secondaryRouteKey = ""
    private var ring: MKCircle?
    private var ringKey = ""
    private var lastFit = ""
    private var centred = false
    private var lastFollow: LatLng?
    /// Until when a region change is ours (a fit, a follow, a command), not the person's drag.
    private var ownChangeUntil = Date.distantPast

    func attach(_ map: MKMapView) { self.map = map }

    func apply(dark: Bool) {
        guard let map, let p = parent else { return }
        // Tiles: replaced when the style changes (street / satellite, light / dark).
        let key = "\(p.satellite && !MapServices.token.isEmpty)-\(dark)-\(MapServices.token.isEmpty)"
        if key != tileKey {
            tileKey = key
            if let t = tiles { map.removeOverlay(t) }
            let t = BucksTiles(satellite: p.satellite && !MapServices.token.isEmpty, dark: dark)
            map.insertOverlay(t, at: 0, level: .aboveLabels)
            tiles = t
        }
        syncPins(map, p.pins)
        syncRoute(map, p.route)
        syncSecondaryRoute(map, p.secondaryRoute)
        syncCircle(map, p.circle)
        syncCamera(map, p)
    }

    // MARK: pins

    private func syncPins(_ map: MKMapView, _ pins: [MapPin]) {
        let tappable = parent?.onPinTap != nil
        let ids = Set(pins.map(\.id))
        for (id, a) in annotations where !ids.contains(id) { map.removeAnnotation(a); annotations[id] = nil }
        for pin in pins {
            if let a = annotations[pin.id] {
                if a.coordinate.latitude != pin.at.lat || a.coordinate.longitude != pin.at.lng { a.coordinate = pin.at.coordinate }
                if a.title != pin.title || a.isMe != pin.isMe || a.tint != pin.tint || a.badge != pin.badge || a.selected != pin.selected || a.tappable != tappable
                    || a.avatar != pin.avatar || a.photo != pin.photo {
                    a.title = pin.title; a.isMe = pin.isMe; a.tint = pin.tint; a.badge = pin.badge; a.selected = pin.selected; a.tappable = tappable
                    a.avatar = pin.avatar; a.photo = pin.photo
                    (map.view(for: a) as? PinAnnotationView)?.refresh()
                }
            } else {
                let a = PinAnnotation(pin); a.tappable = tappable; annotations[pin.id] = a; map.addAnnotation(a)
            }
        }
    }

    // MARK: overlays

    private func syncRoute(_ map: MKMapView, _ route: [LatLng]) {
        let key = route.count > 1 ? "\(route.count)|\(route.first!.lat),\(route.first!.lng)|\(route.last!.lat),\(route.last!.lng)" : ""
        guard key != routeKey else { return }
        routeKey = key
        if let r = routeLine { map.removeOverlay(r); routeLine = nil }
        guard route.count > 1 else { return }
        var coords = route.map(\.coordinate)
        let line = MKPolyline(coordinates: &coords, count: coords.count)
        map.addOverlay(line, level: .aboveLabels); routeLine = line
    }

    private func syncSecondaryRoute(_ map: MKMapView, _ route: [LatLng]) {
        let key = route.count > 1 ? "\(route.count)|\(route.first!.lat),\(route.first!.lng)|\(route.last!.lat),\(route.last!.lng)" : ""
        guard key != secondaryRouteKey else { return }
        secondaryRouteKey = key
        if let r = secondaryRouteLine { map.removeOverlay(r); secondaryRouteLine = nil }
        guard route.count > 1 else { return }
        var coords = route.map(\.coordinate)
        let line = SecondaryPolyline(coordinates: &coords, count: coords.count)
        map.addOverlay(line, level: .aboveLabels); secondaryRouteLine = line
    }

    private func syncCircle(_ map: MKMapView, _ circle: (center: LatLng, meters: Double)?) {
        let key = circle.map { "\($0.center.lat),\($0.center.lng),\($0.meters)" } ?? ""
        guard key != ringKey else { return }
        ringKey = key
        if let c = ring { map.removeOverlay(c); ring = nil }
        guard let circle else { return }
        let c = MKCircle(center: circle.center.coordinate, radius: circle.meters)
        map.addOverlay(c, level: .aboveLabels); ring = c
    }

    // MapKit calls its delegate on the main thread; nonisolated + assumeIsolated works whether or not the SDK marks the protocol @MainActor.
    nonisolated public func mapView(_ mapView: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
        MainActor.assumeIsolated { MainBox(renderer(for: overlay)) }.value
    }
    private func renderer(for overlay: MKOverlay) -> MKOverlayRenderer {
        if let t = overlay as? MKTileOverlay { return MKTileOverlayRenderer(tileOverlay: t) }
        // Routes and radius rings are ink: the theme colour is kept for my own pin.
        let brand = PlatformColor(BucksColor.secondary)
        if let l = overlay as? SecondaryPolyline {
            let r = MKPolylineRenderer(polyline: l)
            r.strokeColor = PlatformColor(red: 0.39, green: 0.45, blue: 0.55, alpha: 0.85)
            r.lineWidth = 4; r.lineCap = .round; r.lineJoin = .round; r.lineDashPattern = [10, 8]
            return r
        }
        if let l = overlay as? MKPolyline {
            let r = MKPolylineRenderer(polyline: l); r.strokeColor = brand; r.lineWidth = 5; r.lineCap = .round; r.lineJoin = .round; return r
        }
        if let c = overlay as? MKCircle {
            let r = MKCircleRenderer(circle: c); r.fillColor = brand.withAlphaComponent(0.2); r.strokeColor = brand.withAlphaComponent(0.4); r.lineWidth = 2; return r
        }
        return MKOverlayRenderer(overlay: overlay)
    }

    nonisolated public func mapView(_ mapView: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
        MainActor.assumeIsolated { MainBox(annotationView(mapView, annotation)) }.value
    }
    private func annotationView(_ mapView: MKMapView, _ annotation: MKAnnotation) -> MKAnnotationView? {
        guard let a = annotation as? PinAnnotation else { return nil }
        let v = (mapView.dequeueReusableAnnotationView(withIdentifier: PinAnnotationView.reuse) as? PinAnnotationView) ?? PinAnnotationView(annotation: a, reuseIdentifier: PinAnnotationView.reuse)
        v.annotation = a; v.refresh()
        return v
    }

    // A tapped pin with an id goes to onPinTap; MapKit's own selection is cleared so the same pin can be tapped again.
    nonisolated public func mapView(_ mapView: MKMapView, didSelect view: MKAnnotationView) {
        MainActor.assumeIsolated {
            guard let a = view.annotation as? PinAnnotation else { return }
            mapView.deselectAnnotation(a, animated: false)
            guard a.tappable, let cb = parent?.onPinTap else { return }
            let id = a.pinId
            DispatchQueue.main.async { cb(id) }
        }
    }

    // MARK: camera

    func setRegion(_ r: MKCoordinateRegion, animated: Bool) {
        guard let map else { return }
        ownChangeUntil = Date().addingTimeInterval(animated ? 1.0 : 0.3)
        map.setRegion(r, animated: animated)
    }

    func zoom(by factor: Double) {
        guard let map else { return }
        var r = map.region
        r.span.latitudeDelta = min(150, max(0.0005, r.span.latitudeDelta * factor))
        r.span.longitudeDelta = min(300, max(0.0005, r.span.longitudeDelta * factor))
        setRegion(r, animated: true)
    }

    func move(to at: LatLng, zoom: Double?) {
        guard let map else { return }
        if let zoom {
            // A web-map zoom level shows 256 * 2^z points around the world: this many degrees across the map's width.
            let w = max(Double(map.bounds.width), 320), h = max(Double(map.bounds.height), 320)
            let lngSpan = w * 360 / (256 * pow(2, zoom))
            let latSpan = lngSpan * h / w * cos(at.lat * .pi / 180)
            setRegion(MKCoordinateRegion(center: at.coordinate, span: MKCoordinateSpan(latitudeDelta: latSpan, longitudeDelta: lngSpan)), animated: true)
        } else {
            setRegion(MKCoordinateRegion(center: at.coordinate, span: map.region.span), animated: true)
        }
    }

    func fit(points: [LatLng], maxZoom: Double) {
        guard !points.isEmpty else { return }
        if points.count == 1 { move(to: points[0], zoom: min(maxZoom, 15.2)); return }
        let lats = points.map(\.lat), lngs = points.map(\.lng)
        let minLat = lats.min()!, maxLat = lats.max()!, minLng = lngs.min()!, maxLng = lngs.max()!
        let center = LatLng((minLat + maxLat) / 2, (minLng + maxLng) / 2)
        let minSpan = 360.0 / pow(2, maxZoom)
        let latSpan = max((maxLat - minLat) * 1.75, minSpan * 0.7)
        let lngSpan = max((maxLng - minLng) * 1.7, minSpan * 0.7)
        setRegion(MKCoordinateRegion(center: center.coordinate, span: MKCoordinateSpan(latitudeDelta: min(140, latSpan), longitudeDelta: min(280, lngSpan))), animated: true)
    }

    func bounds() -> (s: Double, w: Double, n: Double, e: Double)? {
        guard let map, map.bounds.width > 0, map.bounds.height > 0 else { return nil }
        let r = map.region
        return (r.center.latitude - r.span.latitudeDelta / 2, r.center.longitude - r.span.longitudeDelta / 2,
                r.center.latitude + r.span.latitudeDelta / 2, r.center.longitude + r.span.longitudeDelta / 2)
    }

    private func syncCamera(_ map: MKMapView, _ p: BucksMap) {
        if !p.followMe { return }
        // Centre once on me, then leave the camera to the person and to commands.
        if !p.recentre {
            if !centred, let me = (p.pins.first(where: \.isMe) ?? p.pins.first) {
                centred = true
                setRegion(MKCoordinateRegion(center: me.at.coordinate, latitudinalMeters: p.zoomMeters, longitudinalMeters: p.zoomMeters), animated: false)
            }
            return
        }
        let key = p.commands == nil ? fitKey(p) : targetKey(p)
        if !key.isEmpty, key != lastFit {
            if p.onCenterChange != nil {
                // Pick mode: centre once, then the person owns the camera.
                if !centred, let first = p.pins.first {
                    centred = true; lastFit = key
                    setRegion(MKCoordinateRegion(center: first.at.coordinate, latitudinalMeters: p.zoomMeters, longitudinalMeters: p.zoomMeters), animated: false)
                }
            } else {
                let first = lastFit.isEmpty
                lastFit = key
                setRegion(fitRegion(p), animated: !first)
            }
        }
        follow(map, p)
    }

    /// A screen that also moves the camera itself (commands, e.g. Maps while navigating) is framed again only when where it is heading
    /// changes: the route's end or the other pins, not my own dot moving along (Android frames the trip when its target changes).
    private func targetKey(_ p: BucksMap) -> String {
        func r(_ v: Double) -> Int { Int((v * 1000).rounded()) }
        if p.route.count > 1, let t = p.route.last { return "route \(r(t.lat)),\(r(t.lng))" }
        let others = p.pins.filter { !$0.isMe }.map(\.at)
        let pts = others.isEmpty ? p.pins.map(\.at) : others
        return pts.map { "\(r($0.lat)),\(r($0.lng))" }.joined(separator: ";")
    }

    private func follow(_ map: MKMapView, _ p: BucksMap) {
        guard p.onCenterChange == nil, let id = p.followPin, let at = p.pins.first(where: { $0.id == id })?.at else { return }
        // Moving pins already trigger a re-fit; follow only recentres after the pin has moved ~30 m.
        if let last = lastFollow, Geo.distanceKm(last, at) < 0.03 { return }
        lastFollow = at
        setRegion(MKCoordinateRegion(center: at.coordinate, span: map.region.span), animated: true)
    }

    // Pins + route rounded to ~110 m, so GPS jitter does not re-fit the camera.
    private func fitKey(_ p: BucksMap) -> String {
        func r(_ v: Double) -> Int { Int((v * 1000).rounded()) }
        let pts = p.pins.map(\.at) + p.route
        guard !pts.isEmpty else { return "" }
        let lats = pts.map(\.lat), lngs = pts.map(\.lng)
        return "\(r(lats.min()!)),\(r(lats.max()!)),\(r(lngs.min()!)),\(r(lngs.max()!)),\(p.pins.count)"
    }

    private func fitRegion(_ p: BucksMap) -> MKCoordinateRegion {
        var pts = p.pins.map(\.at) + p.route
        if let circle = p.circle { pts.append(circle.center) }
        let lats = pts.map(\.lat), lngs = pts.map(\.lng)
        let minLat = lats.min()!, maxLat = lats.max()!, minLng = lngs.min()!, maxLng = lngs.max()!
        let center = CLLocationCoordinate2D(latitude: (minLat + maxLat) / 2, longitude: (minLng + maxLng) / 2)
        if let circle = p.circle, pts.count <= 2 {
            let m = max(p.zoomMeters, circle.meters * 2.4)
            return MKCoordinateRegion(center: circle.center.coordinate, latitudinalMeters: m, longitudinalMeters: m)
        }
        let spanLat = (maxLat - minLat) * 1.5, spanLng = (maxLng - minLng) * 1.5
        let minSpan = p.zoomMeters / 111_000 * (pts.count > 1 ? 0.25 : 1)
        if spanLat < 0.0005 && spanLng < 0.0005 {
            return MKCoordinateRegion(center: center, latitudinalMeters: p.zoomMeters, longitudinalMeters: p.zoomMeters)
        }
        return MKCoordinateRegion(center: center, span: MKCoordinateSpan(latitudeDelta: max(spanLat, minSpan), longitudeDelta: max(spanLng, minSpan)))
    }

    // MARK: the person moving the map

    private func userIsTouching(_ mapView: MKMapView) -> Bool {
        #if canImport(UIKit)
        let recognizers = (mapView.subviews.first?.gestureRecognizers ?? []) + (mapView.gestureRecognizers ?? [])
        if recognizers.contains(where: { $0.state == .began || $0.state == .changed }) { return true }
        #endif
        return Date() > ownChangeUntil
    }

    nonisolated public func mapView(_ mapView: MKMapView, regionWillChangeAnimated animated: Bool) {
        MainActor.assumeIsolated {
            guard userIsTouching(mapView), let cb = parent?.onUserMove else { return }
            DispatchQueue.main.async { cb() }
        }
    }

    nonisolated public func mapView(_ mapView: MKMapView, regionDidChangeAnimated animated: Bool) {
        MainActor.assumeIsolated {
            guard let cb = parent?.onCenterChange else { return }
            let c = mapView.region.center
            DispatchQueue.main.async { cb(LatLng(c.latitude, c.longitude)) }
        }
    }

    #if canImport(UIKit)
    @objc func longPressed(_ g: UILongPressGestureRecognizer) {
        guard g.state == .began, let map, let cb = parent?.onLongPress else { return }
        let c = map.convert(g.location(in: map), toCoordinateFrom: map)
        cb(LatLng(c.latitude, c.longitude))
    }
    #else
    @objc func longPressed(_ g: NSPressGestureRecognizer) {
        guard g.state == .began, let map, let cb = parent?.onLongPress else { return }
        let c = map.convert(g.location(in: map), toCoordinateFrom: map)
        cb(LatLng(c.latitude, c.longitude))
    }
    #endif
}

/// Carries a main-thread object out of MainActor.assumeIsolated (which wants a Sendable result); it never leaves the main thread.
private struct MainBox<T>: @unchecked Sendable {
    let value: T
    init(_ value: T) { self.value = value }
}

private final class SecondaryPolyline: MKPolyline {}

// MARK: - Pins

final class PinAnnotation: NSObject, MKAnnotation {
    @objc dynamic var coordinate: CLLocationCoordinate2D
    let pinId: String
    var title: String?
    var isMe: Bool
    var tint: Color
    var badge: String?
    var selected: Bool
    var tappable = false
    var avatar: Bool
    var photo: URL?
    init(_ pin: MapPin) {
        pinId = pin.id; coordinate = pin.at.coordinate; title = pin.title; isMe = pin.isMe; tint = pin.tint; badge = pin.badge; selected = pin.selected
        avatar = pin.avatar; photo = pin.photo
    }
}

/// A filled dot with a white ring, larger for "me" (the markers Android draws), or for a place a rounded label with its rank and count.
/// A pin you can tap is drawn inside a 44-point square so a small dot is still easy to hit.
final class PinAnnotationView: MKAnnotationView {
    static let reuse = "bucks-pin"
    func refresh() {
        guard let a = annotation as? PinAnnotation else { return }
        let size: CGFloat = a.isMe ? 18 : 12, ring: CGFloat = 2.5
        let dot = size + ring * 2
        var offset = CGPoint.zero
        #if canImport(UIKit)
        let tint = UIColor(a.tint)
        if a.avatar {
            offset = drawAvatar(a, tint: tint)
        } else if let badge = a.badge {
            let font = UIFont.systemFont(ofSize: 13, weight: .bold)
            let text = NSAttributedString(string: badge, attributes: [.font: font, .foregroundColor: a.selected ? UIColor.white : tint])
            let h: CGFloat = 26, w = max(text.size().width + 18, h)
            let box = CGSize(width: max(w + 4, 44), height: 44)
            image = UIGraphicsImageRenderer(size: box).image { _ in
                let r = CGRect(x: (box.width - w) / 2, y: (box.height - h) / 2, width: w, height: h)
                let path = UIBezierPath(roundedRect: r.insetBy(dx: 1, dy: 1), cornerRadius: h / 2)
                (a.selected ? tint : UIColor.systemBackground).setFill(); path.fill()
                tint.setStroke(); path.lineWidth = 2; path.stroke()
                let ts = text.size(); text.draw(at: CGPoint(x: r.midX - ts.width / 2, y: r.midY - ts.height / 2))
            }
        } else {
            let full = a.tappable && !a.isMe ? 44 : dot
            image = UIGraphicsImageRenderer(size: CGSize(width: full, height: full)).image { ctx in
                let o = (full - dot) / 2
                UIColor.white.setFill(); ctx.cgContext.fillEllipse(in: CGRect(x: o, y: o, width: dot, height: dot))
                tint.setFill(); ctx.cgContext.fillEllipse(in: CGRect(x: o + ring, y: o + ring, width: size, height: size))
            }
        }
        #else
        let full = dot
        image = NSImage(size: NSSize(width: full, height: full), flipped: false) { _ in
            NSColor.white.setFill(); NSBezierPath(ovalIn: NSRect(x: 0, y: 0, width: full, height: full)).fill()
            NSColor(a.tint).setFill(); NSBezierPath(ovalIn: NSRect(x: ring, y: ring, width: size, height: size)).fill()
            return true
        }
        #endif
        centerOffset = offset
        displayPriority = a.isMe || a.badge != nil || a.selected ? .required : .defaultHigh
        zPriority = a.isMe ? .max : (a.selected ? .defaultSelected : .defaultUnselected)
        canShowCallout = false
        #if canImport(UIKit)
        isAccessibilityElement = true; accessibilityLabel = a.title; accessibilityTraits = a.tappable ? .button : .none
        #else
        setAccessibilityLabel(a.title)
        #endif
    }
}

#if canImport(UIKit)
extension PinAnnotationView {
    /// A page's pin: its photo cropped to a circle inside a ring of its colour, or its first letter while there is no photo; a badge becomes
    /// a small label under the circle (Android's avatarIcon). Returns the offset that puts the circle's centre, not the label's, on the point.
    func drawAvatar(_ a: PinAnnotation, tint: UIColor) -> CGPoint {
        let d: CGFloat = a.selected ? 46 : 38, ringW: CGFloat = a.selected ? 3.5 : 2.5
        let label = a.badge.map { NSAttributedString(string: $0, attributes: [.font: UIFont.systemFont(ofSize: 12, weight: .bold), .foregroundColor: a.selected ? UIColor.white : tint]) }
        let labelH: CGFloat = 22, gap: CGFloat = 3
        let labelW = label.map { $0.size().width + 16 } ?? 0
        let top = max(d + 4, 44)
        let box = CGSize(width: max(d + 4, labelW + 4, 44), height: top + (label != nil ? labelH + gap : 0))
        let photo = a.photo.flatMap { PinPhotos.shared.image($0) }
        if let url = a.photo, photo == nil { PinPhotos.shared.load(url) { [weak self] in self?.refresh() } }
        image = UIGraphicsImageRenderer(size: box).image { ctx in
            let cg = ctx.cgContext
            let c = CGPoint(x: box.width / 2, y: top / 2), r = d / 2
            UIColor.black.withAlphaComponent(0.2).setFill(); cg.fillEllipse(in: CGRect(x: c.x - r - 1, y: c.y - r + 0.5, width: 2 * r + 2, height: 2 * r + 2))
            tint.setFill(); cg.fillEllipse(in: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r))
            let ir = r - ringW
            let inner = CGRect(x: c.x - ir, y: c.y - ir, width: 2 * ir, height: 2 * ir)
            if let photo, photo.size.width > 0, photo.size.height > 0 {
                cg.saveGState(); UIBezierPath(ovalIn: inner).addClip()
                let k = max(inner.width / photo.size.width, inner.height / photo.size.height)
                let w = photo.size.width * k, h = photo.size.height * k
                photo.draw(in: CGRect(x: c.x - w / 2, y: c.y - h / 2, width: w, height: h))
                cg.restoreGState()
            } else {
                UIColor.systemBackground.setFill(); cg.fillEllipse(in: inner)
                let t = NSAttributedString(string: pinLetter(a.title ?? ""), attributes: [.font: UIFont.systemFont(ofSize: ir * 1.05, weight: .bold), .foregroundColor: tint])
                let ts = t.size(); t.draw(at: CGPoint(x: c.x - ts.width / 2, y: c.y - ts.height / 2))
            }
            if let label {
                let rect = CGRect(x: c.x - labelW / 2, y: c.y + r + gap, width: labelW, height: labelH)
                let path = UIBezierPath(roundedRect: rect.insetBy(dx: 0.75, dy: 0.75), cornerRadius: labelH / 2)
                (a.selected ? tint : UIColor.systemBackground).setFill(); path.fill()
                tint.setStroke(); path.lineWidth = 1.5; path.stroke()
                let ts = label.size(); label.draw(at: CGPoint(x: rect.midX - ts.width / 2, y: rect.midY - ts.height / 2))
            }
        }
        return CGPoint(x: 0, y: box.height / 2 - top / 2)
    }
}

/// Pages' photos for their pins: fetched once each, kept small, shared by every map.
@MainActor final class PinPhotos {
    static let shared = PinPhotos()
    private let cache: NSCache<NSURL, UIImage> = { let c = NSCache<NSURL, UIImage>(); c.countLimit = 400; return c }()
    private var waiting: [URL: [() -> Void]] = [:]
    func image(_ url: URL) -> UIImage? { cache.object(forKey: url as NSURL) }
    func load(_ url: URL, then done: @escaping () -> Void) {
        if image(url) != nil { done(); return }
        if waiting[url] != nil { waiting[url]?.append(done); return }
        waiting[url] = [done]
        Task {
            let data = try? await URLSession.shared.data(from: url).0
            if let data, let img = UIImage(data: data) {
                cache.setObject(img.preparingThumbnail(of: CGSize(width: 120, height: 120)) ?? img, forKey: url as NSURL)
            }
            let calls = waiting.removeValue(forKey: url) ?? []
            if image(url) != nil { calls.forEach { $0() } }
        }
    }
}
#endif

// MARK: - Tiles

/// The street tiles Android shows: Mapbox Streets / Satellite Streets (512 px "@2x" tiles for 256-point cells) with a token, else
/// OpenStreetMap. Street tiles are muted like Android's colour filter: saturation 0.15, then lifted (light) or inverted (dark).
final class BucksTiles: MKTileOverlay {
    private let muted: Bool
    private let dark: Bool
    private static let session: URLSession = {
        let c = URLSessionConfiguration.default
        c.urlCache = URLCache(memoryCapacity: 16 << 20, diskCapacity: 150 << 20, directory: nil)
        c.requestCachePolicy = .returnCacheDataElseLoad
        c.timeoutIntervalForRequest = 15
        return URLSession(configuration: c)
    }()
    private static let ci = CIContext(options: [.cacheIntermediates: false])

    init(satellite: Bool, dark: Bool) {
        muted = !satellite; self.dark = dark
        let token = MapServices.token
        let template: String
        if token.isEmpty {
            template = "https://tile.openstreetmap.org/{z}/{x}/{y}.png"
        } else {
            template = "https://api.mapbox.com/styles/v1/mapbox/\(satellite ? "satellite-streets-v12" : "streets-v12")/tiles/256/{z}/{x}/{y}@2x?access_token=\(token)"
        }
        super.init(urlTemplate: template)
        canReplaceMapContent = true
        minimumZ = 2
        maximumZ = token.isEmpty ? 19 : 22
    }

    override func loadTile(at path: MKTileOverlayPath, result: @escaping (Data?, Error?) -> Void) {
        var req = URLRequest(url: url(forTilePath: path))
        req.setValue("Bucks-iOS/1.0 (com.bucksios.app)", forHTTPHeaderField: "User-Agent")   // OpenStreetMap's tile policy asks for one
        let muted = self.muted, dark = self.dark
        Self.session.dataTask(with: req) { data, resp, err in
            guard let data, (resp as? HTTPURLResponse)?.statusCode ?? 200 == 200 else { result(nil, err); return }
            result(muted ? (Self.mute(data, dark: dark) ?? data) : data, nil)
        }.resume()
    }

    /// Android's mutedTiles(): ColorMatrix saturation 0.15, then 0.9x + 22 (light) or -0.85x + 235 (dark, blue 240).
    private static func mute(_ data: Data, dark: Bool) -> Data? {
        guard let img = CIImage(data: data), let sat = CIFilter(name: "CIColorControls"), let tone = CIFilter(name: "CIColorMatrix") else { return nil }
        sat.setValue(img, forKey: kCIInputImageKey); sat.setValue(0.15, forKey: kCIInputSaturationKey)
        tone.setValue(sat.outputImage, forKey: kCIInputImageKey)
        let k: CGFloat = dark ? -0.85 : 0.9
        tone.setValue(CIVector(x: k, y: 0, z: 0, w: 0), forKey: "inputRVector")
        tone.setValue(CIVector(x: 0, y: k, z: 0, w: 0), forKey: "inputGVector")
        tone.setValue(CIVector(x: 0, y: 0, z: k, w: 0), forKey: "inputBVector")
        tone.setValue(CIVector(x: 0, y: 0, z: 0, w: 1), forKey: "inputAVector")
        tone.setValue(dark ? CIVector(x: 235.0 / 255, y: 235.0 / 255, z: 240.0 / 255, w: 0) : CIVector(x: 22.0 / 255, y: 22.0 / 255, z: 26.0 / 255, w: 0), forKey: "inputBiasVector")
        guard let out = tone.outputImage, let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        return ci.pngRepresentation(of: out.cropped(to: img.extent), format: .RGBA8, colorSpace: space)
    }
}
