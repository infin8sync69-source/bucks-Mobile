import SwiftUI

/// Studio artwork for every vehicle kind across Ride, Delivery, Online, Activity,
/// and Fleet flows. Uses transparent studio PNG renders for bike, auto, and cab,
/// and Canvas vector artwork for commercial Phase 2 vehicles.
public struct VehicleArtwork: View {
    public let kind: String
    public var size: CGSize
    public var framed: Bool

    public init(kind: String, size: CGSize = CGSize(width: 72, height: 52), framed: Bool = true) {
        self.kind = kind
        self.size = size
        self.framed = framed
    }

    /// Maps bike, auto and car/cab kinds to bundled studio PNG names; nil uses vector fallback.
    public static func studioAssetName(for kind: String) -> String? {
        switch kind.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() {
        case "BIKE", "SCOOTER", "MOTO", "TWO_WHEELER": return "vehicle_bike"
        case "AUTO", "RICKSHAW", "TUK_TUK", "AUTORICKSHAW": return "vehicle_auto"
        case "CAB", "CAR", "SEDAN", "HATCHBACK", "TAXI": return "vehicle_cab"
        default: return nil
        }
    }

    private var norm: String { kind.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() }

    public var body: some View {
        let asset = Self.studioAssetName(for: norm)
        Group {
            if framed {
                ZStack {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [backdropTop, backdropBottom],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(BucksColor.outlineVariant, lineWidth: 1)

                    artworkContent(asset).padding(asset != nil ? 3 : 6)
                }
            } else {
                artworkContent(asset)
            }
        }
        .frame(width: size.width, height: size.height)
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private func artworkContent(_ asset: String?) -> some View {
        if let asset {
            Image(asset, bundle: .module)
                .resizable()
                .aspectRatio(contentMode: .fit)
        } else {
            Canvas { ctx, sz in
                drawVehicle(in: &ctx, size: sz)
            }
        }
    }

    private var backdropTop: Color {
        switch norm {
        case "AUTO": return Color(red: 0.94, green: 0.98, blue: 0.95)
        case "AMBULANCE": return Color(red: 0.99, green: 0.94, blue: 0.94)
        case "TRACTOR", "CRANE": return Color(red: 0.99, green: 0.97, blue: 0.91)
        case "BUS": return Color(red: 0.93, green: 0.96, blue: 1.00)
        default: return Color(red: 0.95, green: 0.96, blue: 0.98)
        }
    }

    private var backdropBottom: Color {
        Color.white.opacity(0.92)
    }

    private func drawVehicle(in ctx: inout GraphicsContext, size sz: CGSize) {
        let w = sz.width
        let h = sz.height
        // Ground contact shadow
        let shadow = Path(ellipseIn: CGRect(x: w * 0.12, y: h * 0.80, width: w * 0.76, height: h * 0.14))
        ctx.fill(shadow, with: .color(.black.opacity(0.12)))

        switch norm {
        case "BIKE", "SCOOTER", "MOTO", "TWO_WHEELER":
            drawBike(&ctx, w: w, h: h)
        case "AUTO", "RICKSHAW", "TUK_TUK":
            drawAuto(&ctx, w: w, h: h)
        case "CAB", "CAR", "SEDAN", "HATCHBACK":
            drawCab(&ctx, w: w, h: h)
        case "PICKUP", "MINI_TRUCK", "TRUCK", "LORRY":
            drawTruck(&ctx, w: w, h: h, heavy: norm == "TRUCK" || norm == "LORRY")
        case "VAN", "TEMPO", "AMBULANCE", "DELIVERY_VAN":
            drawVan(&ctx, w: w, h: h, isAmbulance: norm == "AMBULANCE")
        case "BUS":
            drawBus(&ctx, w: w, h: h)
        case "TRACTOR":
            drawTractor(&ctx, w: w, h: h)
        case "CRANE", "EXCAVATOR", "HEAVY_EQUIPMENT":
            drawCrane(&ctx, w: w, h: h)
        default:
            drawCab(&ctx, w: w, h: h)
        }
    }

    /// A tyre with tread, a silver rim with five spokes and a hub, lit from above (Auto and Cab, QA BUG-051).
    private func realWheel(_ ctx: inout GraphicsContext, cx: CGFloat, cy: CGFloat, r: CGFloat) {
        func disc(_ k: CGFloat) -> Path { Path(ellipseIn: CGRect(x: cx - r * k, y: cy - r * k, width: r * k * 2, height: r * k * 2)) }
        ctx.fill(disc(1), with: .color(Color(red: 0.082, green: 0.094, blue: 0.114)))
        ctx.stroke(disc(0.86), with: .color(Color(red: 0.227, green: 0.247, blue: 0.278)), lineWidth: max(0.8, r * 0.08))
        ctx.fill(disc(0.56), with: .linearGradient(Gradient(colors: [Color(red: 0.933, green: 0.949, blue: 0.965), Color(red: 0.604, green: 0.643, blue: 0.694)]), startPoint: CGPoint(x: cx, y: cy - r * 0.56), endPoint: CGPoint(x: cx, y: cy + r * 0.56)))
        for i in 0..<5 {
            let a = (Double(i) * 72 - 90) * .pi / 180
            var s = Path(); s.move(to: CGPoint(x: cx, y: cy)); s.addLine(to: CGPoint(x: cx + r * 0.5 * CGFloat(cos(a)), y: cy + r * 0.5 * CGFloat(sin(a))))
            ctx.stroke(s, with: .color(Color(red: 0.420, green: 0.451, blue: 0.502)), style: StrokeStyle(lineWidth: max(0.8, r * 0.12), lineCap: .round))
        }
        ctx.fill(disc(0.18), with: .color(Color(red: 0.290, green: 0.318, blue: 0.361)))
    }

    private func drawAuto(_ ctx: inout GraphicsContext, w: CGFloat, h: CGFloat) {
        realWheel(&ctx, cx: w * 0.3, cy: h * 0.79, r: h * 0.11)
        realWheel(&ctx, cx: w * 0.8, cy: h * 0.79, r: h * 0.11)
        ctx.fill(Path { p in p.move(to: CGPoint(x: w * 0.12, y: h * 0.5)); p.addLine(to: CGPoint(x: w * 0.7, y: h * 0.48)); p.addLine(to: CGPoint(x: w * 0.8, y: h * 0.44)); p.addQuadCurve(to: CGPoint(x: w * 0.88, y: h * 0.52), control: CGPoint(x: w * 0.87, y: h * 0.45)); p.addLine(to: CGPoint(x: w * 0.88, y: h * 0.66)); p.addQuadCurve(to: CGPoint(x: w * 0.83, y: h * 0.7), control: CGPoint(x: w * 0.87, y: h * 0.7)); p.addLine(to: CGPoint(x: w * 0.14, y: h * 0.72)); p.addQuadCurve(to: CGPoint(x: w * 0.12, y: h * 0.5), control: CGPoint(x: w * 0.1, y: h * 0.66)); p.closeSubpath() }, with: .linearGradient(Gradient(colors: [Color(red: 0.122, green: 0.639, blue: 0.361), Color(red: 0.051, green: 0.420, blue: 0.227)]), startPoint: CGPoint(x: 0, y: h * 0.44), endPoint: CGPoint(x: 0, y: h * 0.72)))
        ctx.fill(Path { p in p.move(to: CGPoint(x: w * 0.71, y: h * 0.73)); p.addQuadCurve(to: CGPoint(x: w * 0.89, y: h * 0.71), control: CGPoint(x: w * 0.8, y: h * 0.62)); p.addLine(to: CGPoint(x: w * 0.89, y: h * 0.73)); p.closeSubpath() }, with: .color(Color(red: 0.043, green: 0.353, blue: 0.192)))
        ctx.stroke(Path { p in p.move(to: CGPoint(x: w * 0.15, y: h * 0.55)); p.addLine(to: CGPoint(x: w * 0.8, y: h * 0.5)) }, with: .color(Color(red: 1.000, green: 1.000, blue: 1.000).opacity(0.35)), style: StrokeStyle(lineWidth: max(1, h * 0.025), lineCap: .round, lineJoin: .round))
        ctx.fill(Path { p in p.move(to: CGPoint(x: w * 0.22, y: h * 0.28)); p.addQuadCurve(to: CGPoint(x: w * 0.28, y: h * 0.23), control: CGPoint(x: w * 0.22, y: h * 0.23)); p.addLine(to: CGPoint(x: w * 0.62, y: h * 0.23)); p.addLine(to: CGPoint(x: w * 0.64, y: h * 0.46)); p.addLine(to: CGPoint(x: w * 0.22, y: h * 0.49)); p.closeSubpath() }, with: .color(Color(red: 0.110, green: 0.149, blue: 0.129)))
        ctx.fill(Path(roundedRect: CGRect(x: w * 0.24, y: h * 0.3, width: w * 0.06, height: h * 0.15), cornerRadius: h * 0.02), with: .color(Color(red: 0.431, green: 0.106, blue: 0.106)))
        ctx.fill(Path(roundedRect: CGRect(x: w * 0.26, y: h * 0.41, width: w * 0.28, height: h * 0.06), cornerRadius: h * 0.02), with: .color(Color(red: 0.549, green: 0.141, blue: 0.141)))
        ctx.stroke(Path { p in p.move(to: CGPoint(x: w * 0.63, y: h * 0.34)); p.addLine(to: CGPoint(x: w * 0.71, y: h * 0.37)) }, with: .color(Color(red: 0.165, green: 0.184, blue: 0.220)), style: StrokeStyle(lineWidth: max(1, h * 0.035), lineCap: .round, lineJoin: .round))
        ctx.fill(Path { p in p.move(to: CGPoint(x: w * 0.13, y: h * 0.52)); p.addQuadCurve(to: CGPoint(x: w * 0.3, y: h * 0.15), control: CGPoint(x: w * 0.11, y: h * 0.2)); p.addLine(to: CGPoint(x: w * 0.7, y: h * 0.15)); p.addQuadCurve(to: CGPoint(x: w * 0.81, y: h * 0.28), control: CGPoint(x: w * 0.8, y: h * 0.17)); p.addLine(to: CGPoint(x: w * 0.82, y: h * 0.44)); p.addLine(to: CGPoint(x: w * 0.78, y: h * 0.45)); p.addLine(to: CGPoint(x: w * 0.77, y: h * 0.3)); p.addQuadCurve(to: CGPoint(x: w * 0.68, y: h * 0.22), control: CGPoint(x: w * 0.75, y: h * 0.22)); p.addLine(to: CGPoint(x: w * 0.3, y: h * 0.22)); p.addQuadCurve(to: CGPoint(x: w * 0.2, y: h * 0.51), control: CGPoint(x: w * 0.2, y: h * 0.25)); p.closeSubpath() }, with: .linearGradient(Gradient(colors: [Color(red: 1.000, green: 0.835, blue: 0.247), Color(red: 0.898, green: 0.663, blue: 0.055)]), startPoint: CGPoint(x: 0, y: h * 0.15), endPoint: CGPoint(x: 0, y: h * 0.52)))
        ctx.stroke(Path { p in p.move(to: CGPoint(x: w * 0.3, y: h * 0.15)); p.addLine(to: CGPoint(x: w * 0.7, y: h * 0.15)) }, with: .color(Color(red: 1.000, green: 0.949, blue: 0.690).opacity(0.90)), style: StrokeStyle(lineWidth: max(1, h * 0.03), lineCap: .round, lineJoin: .round))
        ctx.fill(Path { p in p.move(to: CGPoint(x: w * 0.66, y: h * 0.23)); p.addLine(to: CGPoint(x: w * 0.75, y: h * 0.25)); p.addLine(to: CGPoint(x: w * 0.77, y: h * 0.43)); p.addLine(to: CGPoint(x: w * 0.66, y: h * 0.45)); p.closeSubpath() }, with: .linearGradient(Gradient(colors: [Color(red: 0.812, green: 0.902, blue: 0.969), Color(red: 0.431, green: 0.576, blue: 0.722)]), startPoint: CGPoint(x: 0, y: h * 0.23), endPoint: CGPoint(x: 0, y: h * 0.45)))
        ctx.fill(Path(ellipseIn: CGRect(x: w * 0.85, y: h * 0.46, width: w * 0.05, height: h * 0.075)), with: .color(Color(red: 1.000, green: 0.957, blue: 0.761)))
        ctx.fill(Path(roundedRect: CGRect(x: w * 0.14, y: h * 0.69, width: w * 0.72, height: h * 0.025), cornerRadius: h * 0.012), with: .color(Color(red: 0.137, green: 0.153, blue: 0.180)))
    }

    private func drawCab(_ ctx: inout GraphicsContext, w: CGFloat, h: CGFloat) {
        ctx.fill(Path { p in p.move(to: CGPoint(x: w * 0.06, y: h * 0.58)); p.addQuadCurve(to: CGPoint(x: w * 0.16, y: h * 0.48), control: CGPoint(x: w * 0.07, y: h * 0.5)); p.addLine(to: CGPoint(x: w * 0.3, y: h * 0.46)); p.addLine(to: CGPoint(x: w * 0.7, y: h * 0.46)); p.addQuadCurve(to: CGPoint(x: w * 0.93, y: h * 0.55), control: CGPoint(x: w * 0.86, y: h * 0.47)); p.addQuadCurve(to: CGPoint(x: w * 0.94, y: h * 0.68), control: CGPoint(x: w * 0.95, y: h * 0.6)); p.addLine(to: CGPoint(x: w * 0.06, y: h * 0.68)); p.closeSubpath() }, with: .linearGradient(Gradient(colors: [Color(red: 1.000, green: 1.000, blue: 1.000), Color(red: 0.804, green: 0.835, blue: 0.878)]), startPoint: CGPoint(x: 0, y: h * 0.46), endPoint: CGPoint(x: 0, y: h * 0.68)))
        ctx.stroke(Path { p in p.move(to: CGPoint(x: w * 0.06, y: h * 0.58)); p.addQuadCurve(to: CGPoint(x: w * 0.16, y: h * 0.48), control: CGPoint(x: w * 0.07, y: h * 0.5)); p.addLine(to: CGPoint(x: w * 0.3, y: h * 0.46)); p.addLine(to: CGPoint(x: w * 0.7, y: h * 0.46)); p.addQuadCurve(to: CGPoint(x: w * 0.93, y: h * 0.55), control: CGPoint(x: w * 0.86, y: h * 0.47)); p.addQuadCurve(to: CGPoint(x: w * 0.94, y: h * 0.68), control: CGPoint(x: w * 0.95, y: h * 0.6)); p.addLine(to: CGPoint(x: w * 0.06, y: h * 0.68)); p.closeSubpath() }, with: .color(Color(red: 0.227, green: 0.259, blue: 0.322)), style: StrokeStyle(lineWidth: max(1, h * 0.03), lineCap: .round, lineJoin: .round))
        ctx.fill(Path { p in p.move(to: CGPoint(x: w * 0.27, y: h * 0.47)); p.addLine(to: CGPoint(x: w * 0.37, y: h * 0.27)); p.addQuadCurve(to: CGPoint(x: w * 0.43, y: h * 0.25), control: CGPoint(x: w * 0.39, y: h * 0.25)); p.addLine(to: CGPoint(x: w * 0.6, y: h * 0.25)); p.addQuadCurve(to: CGPoint(x: w * 0.67, y: h * 0.28), control: CGPoint(x: w * 0.64, y: h * 0.25)); p.addLine(to: CGPoint(x: w * 0.78, y: h * 0.47)); p.closeSubpath() }, with: .linearGradient(Gradient(colors: [Color(red: 0.969, green: 0.976, blue: 0.988), Color(red: 0.867, green: 0.890, blue: 0.925)]), startPoint: CGPoint(x: 0, y: h * 0.25), endPoint: CGPoint(x: 0, y: h * 0.47)))
        ctx.stroke(Path { p in p.move(to: CGPoint(x: w * 0.27, y: h * 0.47)); p.addLine(to: CGPoint(x: w * 0.37, y: h * 0.27)); p.addQuadCurve(to: CGPoint(x: w * 0.43, y: h * 0.25), control: CGPoint(x: w * 0.39, y: h * 0.25)); p.addLine(to: CGPoint(x: w * 0.6, y: h * 0.25)); p.addQuadCurve(to: CGPoint(x: w * 0.67, y: h * 0.28), control: CGPoint(x: w * 0.64, y: h * 0.25)); p.addLine(to: CGPoint(x: w * 0.78, y: h * 0.47)) }, with: .color(Color(red: 0.227, green: 0.259, blue: 0.322)), style: StrokeStyle(lineWidth: max(1, h * 0.03), lineCap: .round, lineJoin: .round))
        ctx.fill(Path { p in p.move(to: CGPoint(x: w * 0.31, y: h * 0.46)); p.addLine(to: CGPoint(x: w * 0.39, y: h * 0.3)); p.addLine(to: CGPoint(x: w * 0.51, y: h * 0.3)); p.addLine(to: CGPoint(x: w * 0.51, y: h * 0.46)); p.closeSubpath() }, with: .linearGradient(Gradient(colors: [Color(red: 0.702, green: 0.827, blue: 0.933), Color(red: 0.298, green: 0.424, blue: 0.576)]), startPoint: CGPoint(x: 0, y: h * 0.3), endPoint: CGPoint(x: 0, y: h * 0.46)))
        ctx.fill(Path { p in p.move(to: CGPoint(x: w * 0.54, y: h * 0.3)); p.addLine(to: CGPoint(x: w * 0.62, y: h * 0.3)); p.addQuadCurve(to: CGPoint(x: w * 0.66, y: h * 0.33), control: CGPoint(x: w * 0.64, y: h * 0.3)); p.addLine(to: CGPoint(x: w * 0.74, y: h * 0.46)); p.addLine(to: CGPoint(x: w * 0.54, y: h * 0.46)); p.closeSubpath() }, with: .linearGradient(Gradient(colors: [Color(red: 0.702, green: 0.827, blue: 0.933), Color(red: 0.298, green: 0.424, blue: 0.576)]), startPoint: CGPoint(x: 0, y: h * 0.3), endPoint: CGPoint(x: 0, y: h * 0.46)))
        ctx.stroke(Path { p in p.move(to: CGPoint(x: w * 0.4, y: h * 0.32)); p.addLine(to: CGPoint(x: w * 0.35, y: h * 0.42)) }, with: .color(Color(red: 1.000, green: 1.000, blue: 1.000).opacity(0.55)), style: StrokeStyle(lineWidth: max(1, h * 0.03), lineCap: .round, lineJoin: .round))
        ctx.stroke(Path { p in p.move(to: CGPoint(x: w * 0.1, y: h * 0.55)); p.addLine(to: CGPoint(x: w * 0.9, y: h * 0.55)) }, with: .color(Color(red: 1.000, green: 1.000, blue: 1.000).opacity(0.70)), style: StrokeStyle(lineWidth: max(1, h * 0.025), lineCap: .round, lineJoin: .round))
        ctx.stroke(Path { p in p.move(to: CGPoint(x: w * 0.525, y: h * 0.48)); p.addLine(to: CGPoint(x: w * 0.525, y: h * 0.66)) }, with: .color(Color(red: 0.604, green: 0.643, blue: 0.702)), style: StrokeStyle(lineWidth: max(1, h * 0.025), lineCap: .round, lineJoin: .round))
        ctx.fill(Path(roundedRect: CGRect(x: w * 0.42, y: h * 0.51, width: w * 0.05, height: h * 0.02), cornerRadius: h * 0.01), with: .color(Color(red: 0.549, green: 0.588, blue: 0.651)))
        ctx.fill(Path(roundedRect: CGRect(x: w * 0.62, y: h * 0.51, width: w * 0.05, height: h * 0.02), cornerRadius: h * 0.01), with: .color(Color(red: 0.549, green: 0.588, blue: 0.651)))
        ctx.fill(Path(ellipseIn: CGRect(x: w * 0.73, y: h * 0.42, width: w * 0.045, height: h * 0.035)), with: .color(Color(red: 0.227, green: 0.259, blue: 0.322)))
        ctx.fill(Path(ellipseIn: CGRect(x: w * 0.25 - h * 0.17, y: h * 0.68 - h * 0.17, width: h * 0.34, height: h * 0.34)), with: .color(Color(red: 0.118, green: 0.137, blue: 0.169)))
        ctx.fill(Path(ellipseIn: CGRect(x: w * 0.76 - h * 0.17, y: h * 0.68 - h * 0.17, width: h * 0.34, height: h * 0.34)), with: .color(Color(red: 0.118, green: 0.137, blue: 0.169)))
        realWheel(&ctx, cx: w * 0.25, cy: h * 0.7, r: h * 0.14)
        realWheel(&ctx, cx: w * 0.76, cy: h * 0.7, r: h * 0.14)
        ctx.fill(Path { p in p.move(to: CGPoint(x: w * 0.87, y: h * 0.52)); p.addLine(to: CGPoint(x: w * 0.93, y: h * 0.55)); p.addLine(to: CGPoint(x: w * 0.935, y: h * 0.585)); p.addLine(to: CGPoint(x: w * 0.86, y: h * 0.575)); p.closeSubpath() }, with: .color(Color(red: 1.000, green: 0.945, blue: 0.659)))
        ctx.fill(Path(roundedRect: CGRect(x: w * 0.055, y: h * 0.53, width: w * 0.03, height: h * 0.05), cornerRadius: h * 0.01), with: .color(Color(red: 0.851, green: 0.212, blue: 0.212)))
        ctx.fill(Path(roundedRect: CGRect(x: w * 0.05, y: h * 0.63, width: w * 0.1, height: h * 0.04), cornerRadius: h * 0.015), with: .color(Color(red: 0.722, green: 0.753, blue: 0.800)))
        ctx.fill(Path(roundedRect: CGRect(x: w * 0.85, y: h * 0.62, width: w * 0.1, height: h * 0.04), cornerRadius: h * 0.015), with: .color(Color(red: 0.722, green: 0.753, blue: 0.800)))
        ctx.fill(Path(roundedRect: CGRect(x: w * 0.895, y: h * 0.595, width: w * 0.045, height: h * 0.03), cornerRadius: h * 0.005), with: .color(Color(red: 1.000, green: 0.816, blue: 0.000)))
        ctx.fill(Path(roundedRect: CGRect(x: w * 0.44, y: h * 0.18, width: w * 0.14, height: h * 0.07), cornerRadius: h * 0.02), with: .color(Color(red: 1.000, green: 0.761, blue: 0.122)))
        ctx.stroke(Path { p in p.move(to: CGPoint(x: w * 0.44, y: h * 0.25)); p.addLine(to: CGPoint(x: w * 0.58, y: h * 0.25)) }, with: .color(Color(red: 0.478, green: 0.353, blue: 0.000)), style: StrokeStyle(lineWidth: max(1, h * 0.02), lineCap: .round, lineJoin: .round))
    }


    private func wheel(_ ctx: inout GraphicsContext, cx: CGFloat, cy: CGFloat, r: CGFloat) {
        let outer = Path(ellipseIn: CGRect(x: cx - r, y: cy - r, width: r * 2, height: r * 2))
        ctx.fill(outer, with: .color(Color(red: 0.11, green: 0.13, blue: 0.16)))
        let rim = Path(ellipseIn: CGRect(x: cx - r * 0.52, y: cy - r * 0.52, width: r * 1.04, height: r * 1.04))
        ctx.fill(rim, with: .color(Color(red: 0.82, green: 0.85, blue: 0.90)))
        let hub = Path(ellipseIn: CGRect(x: cx - r * 0.20, y: cy - r * 0.20, width: r * 0.40, height: r * 0.40))
        ctx.fill(hub, with: .color(Color(red: 0.28, green: 0.31, blue: 0.36)))
    }

    private func drawBike(_ ctx: inout GraphicsContext, w: CGFloat, h: CGFloat) {
        let r = min(w, h) * 0.175
        let wy = h * 0.72
        wheel(&ctx, cx: w * 0.26, cy: wy, r: r)
        wheel(&ctx, cx: w * 0.75, cy: wy, r: r)

        // Frame + fork + handlebar
        var frame = Path()
        frame.move(to: CGPoint(x: w * 0.26, y: wy))
        frame.addLine(to: CGPoint(x: w * 0.45, y: h * 0.52))
        frame.addLine(to: CGPoint(x: w * 0.65, y: h * 0.42))
        frame.addLine(to: CGPoint(x: w * 0.75, y: wy))
        frame.move(to: CGPoint(x: w * 0.65, y: h * 0.42))
        frame.addLine(to: CGPoint(x: w * 0.61, y: h * 0.27))
        frame.addLine(to: CGPoint(x: w * 0.69, y: h * 0.26))
        ctx.stroke(frame, with: .color(Color(red: 0.15, green: 0.17, blue: 0.22)), style: StrokeStyle(lineWidth: max(2.2, h * 0.065), lineCap: .round, lineJoin: .round))

        // Fuel tank & fairing
        var body = Path()
        body.move(to: CGPoint(x: w * 0.25, y: h * 0.48))
        body.addQuadCurve(to: CGPoint(x: w * 0.48, y: h * 0.47), control: CGPoint(x: w * 0.36, y: h * 0.49))
        body.addQuadCurve(to: CGPoint(x: w * 0.66, y: h * 0.38), control: CGPoint(x: w * 0.57, y: h * 0.31))
        body.addLine(to: CGPoint(x: w * 0.55, y: h * 0.59))
        body.addLine(to: CGPoint(x: w * 0.36, y: h * 0.58))
        body.closeSubpath()
        ctx.fill(body, with: .linearGradient(Gradient(colors: [Color(red: 0.08, green: 0.09, blue: 0.12), Color(red: 0.22, green: 0.26, blue: 0.34)]), startPoint: CGPoint(x: w * 0.3, y: h * 0.35), endPoint: CGPoint(x: w * 0.65, y: h * 0.60)))

        // Seat
        let seat = Path(roundedRect: CGRect(x: w * 0.25, y: h * 0.43, width: w * 0.23, height: h * 0.075), cornerRadius: h * 0.035)
        ctx.fill(seat, with: .color(Color(red: 0.25, green: 0.27, blue: 0.32)))

        // Headlight glow
        let lamp = Path(ellipseIn: CGRect(x: w * 0.69, y: h * 0.35, width: w * 0.09, height: h * 0.09))
        ctx.fill(lamp, with: .color(Color(red: 1.0, green: 0.84, blue: 0.28)))
    }

    private func drawTruck(_ ctx: inout GraphicsContext, w: CGFloat, h: CGFloat, heavy: Bool) {
        // Cargo box / flatbed
        let bed = Path(roundedRect: CGRect(x: w * 0.10, y: heavy ? h * 0.22 : h * 0.33, width: w * 0.49, height: heavy ? h * 0.43 : h * 0.32), cornerRadius: 4)
        ctx.fill(bed, with: .linearGradient(Gradient(colors: [Color(red: 0.24, green: 0.32, blue: 0.44), Color(red: 0.15, green: 0.20, blue: 0.29)]), startPoint: CGPoint(x: 0, y: h * 0.22), endPoint: CGPoint(x: 0, y: h * 0.65)))

        // Front cab
        var cab = Path()
        cab.move(to: CGPoint(x: w * 0.61, y: h * 0.29))
        cab.addLine(to: CGPoint(x: w * 0.77, y: h * 0.29))
        cab.addLine(to: CGPoint(x: w * 0.87, y: h * 0.48))
        cab.addLine(to: CGPoint(x: w * 0.87, y: h * 0.67))
        cab.addLine(to: CGPoint(x: w * 0.61, y: h * 0.67))
        cab.closeSubpath()
        ctx.fill(cab, with: .linearGradient(Gradient(colors: [Color(red: 0.94, green: 0.96, blue: 0.99), Color(red: 0.76, green: 0.80, blue: 0.86)]), startPoint: CGPoint(x: 0, y: h * 0.29), endPoint: CGPoint(x: 0, y: h * 0.67)))
        ctx.stroke(cab, with: .color(Color(red: 0.15, green: 0.18, blue: 0.24)), lineWidth: 1.2)

        // Cab windshield
        var glass = Path()
        glass.move(to: CGPoint(x: w * 0.65, y: h * 0.34))
        glass.addLine(to: CGPoint(x: w * 0.75, y: h * 0.34))
        glass.addLine(to: CGPoint(x: w * 0.83, y: h * 0.47))
        glass.addLine(to: CGPoint(x: w * 0.65, y: h * 0.47))
        glass.closeSubpath()
        ctx.fill(glass, with: .color(Color(red: 0.56, green: 0.74, blue: 0.90)))

        // Chassis bar
        ctx.fill(Path(roundedRect: CGRect(x: w * 0.10, y: h * 0.64, width: w * 0.78, height: h * 0.06), cornerRadius: 2), with: .color(Color(red: 0.12, green: 0.14, blue: 0.18)))

        let r = min(w, h) * 0.14
        wheel(&ctx, cx: w * 0.25, cy: h * 0.73, r: r)
        if heavy {
            wheel(&ctx, cx: w * 0.44, cy: h * 0.73, r: r)
        }
        wheel(&ctx, cx: w * 0.74, cy: h * 0.73, r: r)
    }

    private func drawVan(_ ctx: inout GraphicsContext, w: CGFloat, h: CGFloat, isAmbulance: Bool) {
        var shell = Path()
        shell.move(to: CGPoint(x: w * 0.12, y: h * 0.26))
        shell.addLine(to: CGPoint(x: w * 0.71, y: h * 0.26))
        shell.addQuadCurve(to: CGPoint(x: w * 0.88, y: h * 0.52), control: CGPoint(x: w * 0.84, y: h * 0.32))
        shell.addLine(to: CGPoint(x: w * 0.88, y: h * 0.68))
        shell.addLine(to: CGPoint(x: w * 0.12, y: h * 0.68))
        shell.closeSubpath()
        ctx.fill(shell, with: .linearGradient(Gradient(colors: [Color.white, Color(red: 0.83, green: 0.87, blue: 0.92)]), startPoint: CGPoint(x: 0, y: h * 0.26), endPoint: CGPoint(x: 0, y: h * 0.68)))
        ctx.stroke(shell, with: .color(Color(red: 0.15, green: 0.18, blue: 0.24)), lineWidth: 1.3)

        // Stripe + medical cross for Ambulance or clean accent stripe
        let stripeColor = isAmbulance ? Color(red: 0.86, green: 0.16, blue: 0.18) : Color(red: 0.16, green: 0.45, blue: 0.88)
        ctx.fill(Path(CGRect(x: w * 0.12, y: h * 0.53, width: w * 0.76, height: h * 0.055)), with: .color(stripeColor))

        // Windshield
        var wind = Path()
        wind.move(to: CGPoint(x: w * 0.64, y: h * 0.31))
        wind.addLine(to: CGPoint(x: w * 0.74, y: h * 0.31))
        wind.addLine(to: CGPoint(x: w * 0.84, y: h * 0.47))
        wind.addLine(to: CGPoint(x: w * 0.64, y: h * 0.47))
        wind.closeSubpath()
        ctx.fill(wind, with: .color(Color(red: 0.55, green: 0.74, blue: 0.90)))

        if isAmbulance {
            // Beacon & cross
            ctx.fill(Path(roundedRect: CGRect(x: w * 0.57, y: h * 0.19, width: w * 0.10, height: h * 0.07), cornerRadius: 3), with: .color(Color(red: 0.90, green: 0.18, blue: 0.18)))
            ctx.fill(Path(CGRect(x: w * 0.33, y: h * 0.33, width: w * 0.05, height: h * 0.15)), with: .color(Color(red: 0.86, green: 0.16, blue: 0.18)))
            ctx.fill(Path(CGRect(x: w * 0.28, y: h * 0.38, width: w * 0.15, height: h * 0.05)), with: .color(Color(red: 0.86, green: 0.16, blue: 0.18)))
        } else {
            ctx.fill(Path(roundedRect: CGRect(x: w * 0.18, y: h * 0.32, width: w * 0.41, height: h * 0.15), cornerRadius: 3), with: .color(Color(red: 0.68, green: 0.82, blue: 0.94)))
        }

        let r = min(w, h) * 0.14
        wheel(&ctx, cx: w * 0.27, cy: h * 0.72, r: r)
        wheel(&ctx, cx: w * 0.73, cy: h * 0.72, r: r)
    }

    private func drawBus(_ ctx: inout GraphicsContext, w: CGFloat, h: CGFloat) {
        let coach = Path(roundedRect: CGRect(x: w * 0.09, y: h * 0.22, width: w * 0.82, height: h * 0.47), cornerRadius: 7)
        ctx.fill(coach, with: .linearGradient(Gradient(colors: [Color(red: 0.16, green: 0.44, blue: 0.88), Color(red: 0.09, green: 0.29, blue: 0.65)]), startPoint: CGPoint(x: 0, y: h * 0.22), endPoint: CGPoint(x: 0, y: h * 0.69)))

        for i in 0..<4 {
            let wx = w * (0.14 + CGFloat(i) * 0.18)
            let win = Path(roundedRect: CGRect(x: wx, y: h * 0.28, width: w * 0.14, height: h * 0.18), cornerRadius: 3)
            ctx.fill(win, with: .color(Color(red: 0.76, green: 0.89, blue: 0.98)))
        }
        ctx.fill(Path(CGRect(x: w * 0.09, y: h * 0.52, width: w * 0.82, height: h * 0.05)), with: .color(Color(red: 0.98, green: 0.78, blue: 0.16)))

        let r = min(w, h) * 0.135
        wheel(&ctx, cx: w * 0.25, cy: h * 0.72, r: r)
        wheel(&ctx, cx: w * 0.75, cy: h * 0.72, r: r)
    }

    private func drawTractor(_ ctx: inout GraphicsContext, w: CGFloat, h: CGFloat) {
        // Cab & engine hood
        let hood = Path(roundedRect: CGRect(x: w * 0.45, y: h * 0.39, width: w * 0.36, height: h * 0.24), cornerRadius: 4)
        ctx.fill(hood, with: .color(Color(red: 0.90, green: 0.52, blue: 0.08)))
        let cab = Path(roundedRect: CGRect(x: w * 0.20, y: h * 0.21, width: w * 0.27, height: h * 0.36), cornerRadius: 4)
        ctx.fill(cab, with: .color(Color(red: 0.96, green: 0.64, blue: 0.12)))
        let glass = Path(roundedRect: CGRect(x: w * 0.24, y: h * 0.25, width: w * 0.19, height: h * 0.18), cornerRadius: 2)
        ctx.fill(glass, with: .color(Color(red: 0.62, green: 0.80, blue: 0.94)))
        // Exhaust stack
        ctx.fill(Path(roundedRect: CGRect(x: w * 0.68, y: h * 0.24, width: w * 0.04, height: h * 0.16), cornerRadius: 2), with: .color(Color(red: 0.20, green: 0.22, blue: 0.26)))

        wheel(&ctx, cx: w * 0.31, cy: h * 0.66, r: min(w, h) * 0.20)
        wheel(&ctx, cx: w * 0.74, cy: h * 0.73, r: min(w, h) * 0.12)
    }

    private func drawCrane(_ ctx: inout GraphicsContext, w: CGFloat, h: CGFloat) {
        // Boom arm
        var boom = Path()
        boom.move(to: CGPoint(x: w * 0.28, y: h * 0.48))
        boom.addLine(to: CGPoint(x: w * 0.78, y: h * 0.18))
        ctx.stroke(boom, with: .color(Color(red: 0.94, green: 0.66, blue: 0.08)), style: StrokeStyle(lineWidth: max(3.5, h * 0.09), lineCap: .round))
        // Hook line
        var line = Path()
        line.move(to: CGPoint(x: w * 0.78, y: h * 0.18))
        line.addLine(to: CGPoint(x: w * 0.78, y: h * 0.48))
        ctx.stroke(line, with: .color(Color(red: 0.22, green: 0.25, blue: 0.30)), style: StrokeStyle(lineWidth: 1.5))

        // Operator cab + chassis
        let base = Path(roundedRect: CGRect(x: w * 0.16, y: h * 0.46, width: w * 0.42, height: h * 0.20), cornerRadius: 4)
        ctx.fill(base, with: .color(Color(red: 0.96, green: 0.68, blue: 0.12)))
        let cab = Path(roundedRect: CGRect(x: w * 0.36, y: h * 0.30, width: w * 0.20, height: h * 0.18), cornerRadius: 3)
        ctx.fill(cab, with: .color(Color(red: 0.56, green: 0.75, blue: 0.90)))

        wheel(&ctx, cx: w * 0.26, cy: h * 0.72, r: min(w, h) * 0.13)
        wheel(&ctx, cx: w * 0.48, cy: h * 0.72, r: min(w, h) * 0.13)
    }
}
