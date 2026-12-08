import SwiftUI

/// Bespoke multi-tone vector artwork for every vehicle kind across Ride, Parcel,
/// and Fleet flows — avoids shipping >1 MB raster assets or expiring URLs.
public struct VehicleArtwork: View {
    public let kind: String
    public var size: CGSize

    public init(kind: String, size: CGSize = CGSize(width: 72, height: 52)) {
        self.kind = kind
        self.size = size
    }

    private var norm: String { kind.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() }

    public var body: some View {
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

            Canvas { ctx, sz in
                drawVehicle(in: &ctx, size: sz)
            }
            .padding(6)
        }
        .frame(width: size.width, height: size.height)
        .accessibilityHidden(true)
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

    private func drawAuto(_ ctx: inout GraphicsContext, w: CGFloat, h: CGFloat) {
        let r = min(w, h) * 0.145
        let wy = h * 0.74
        wheel(&ctx, cx: w * 0.25, cy: wy, r: r)
        wheel(&ctx, cx: w * 0.75, cy: wy, r: r)

        // Green canopy
        var canopy = Path()
        canopy.move(to: CGPoint(x: w * 0.18, y: h * 0.50))
        canopy.addQuadCurve(to: CGPoint(x: w * 0.28, y: h * 0.20), control: CGPoint(x: w * 0.18, y: h * 0.24))
        canopy.addLine(to: CGPoint(x: w * 0.67, y: h * 0.20))
        canopy.addQuadCurve(to: CGPoint(x: w * 0.78, y: h * 0.48), control: CGPoint(x: w * 0.76, y: h * 0.24))
        canopy.closeSubpath()
        ctx.fill(canopy, with: .linearGradient(Gradient(colors: [Color(red: 0.07, green: 0.56, blue: 0.32), Color(red: 0.04, green: 0.42, blue: 0.24)]), startPoint: CGPoint(x: 0, y: h * 0.2), endPoint: CGPoint(x: 0, y: h * 0.5)))

        // Open cabin cutout
        let window = Path(roundedRect: CGRect(x: w * 0.27, y: h * 0.27, width: w * 0.34, height: h * 0.22), cornerRadius: h * 0.04)
        ctx.fill(window, with: .color(Color(red: 0.82, green: 0.90, blue: 0.95)))

        // Yellow lower apron & front cowl
        var apron = Path()
        apron.move(to: CGPoint(x: w * 0.16, y: h * 0.50))
        apron.addLine(to: CGPoint(x: w * 0.79, y: h * 0.48))
        apron.addQuadCurve(to: CGPoint(x: w * 0.84, y: h * 0.68), control: CGPoint(x: w * 0.85, y: h * 0.56))
        apron.addLine(to: CGPoint(x: w * 0.17, y: h * 0.68))
        apron.closeSubpath()
        ctx.fill(apron, with: .linearGradient(Gradient(colors: [Color(red: 0.98, green: 0.80, blue: 0.12), Color(red: 0.90, green: 0.67, blue: 0.06)]), startPoint: CGPoint(x: 0, y: h * 0.48), endPoint: CGPoint(x: 0, y: h * 0.68)))

        let headlight = Path(ellipseIn: CGRect(x: w * 0.79, y: h * 0.53, width: w * 0.06, height: h * 0.08))
        ctx.fill(headlight, with: .color(Color(red: 1.0, green: 0.95, blue: 0.70)))
    }

    private func drawCab(_ ctx: inout GraphicsContext, w: CGFloat, h: CGFloat) {
        // Upper cabin / roof
        var roof = Path()
        roof.move(to: CGPoint(x: w * 0.25, y: h * 0.48))
        roof.addLine(to: CGPoint(x: w * 0.36, y: h * 0.25))
        roof.addLine(to: CGPoint(x: w * 0.61, y: h * 0.25))
        roof.addLine(to: CGPoint(x: w * 0.73, y: h * 0.48))
        roof.closeSubpath()
        ctx.fill(roof, with: .color(Color(red: 0.13, green: 0.15, blue: 0.20)))

        // Tinted side windows
        var glass = Path()
        glass.move(to: CGPoint(x: w * 0.29, y: h * 0.46))
        glass.addLine(to: CGPoint(x: w * 0.38, y: h * 0.29))
        glass.addLine(to: CGPoint(x: w * 0.59, y: h * 0.29))
        glass.addLine(to: CGPoint(x: w * 0.69, y: h * 0.46))
        glass.closeSubpath()
        ctx.fill(glass, with: .linearGradient(Gradient(colors: [Color(red: 0.62, green: 0.78, blue: 0.92), Color(red: 0.32, green: 0.46, blue: 0.62)]), startPoint: CGPoint(x: w * 0.3, y: h * 0.28), endPoint: CGPoint(x: w * 0.7, y: h * 0.46)))

        // Sleek sedan chassis
        var body = Path()
        body.move(to: CGPoint(x: w * 0.11, y: h * 0.53))
        body.addQuadCurve(to: CGPoint(x: w * 0.24, y: h * 0.46), control: CGPoint(x: w * 0.15, y: h * 0.47))
        body.addLine(to: CGPoint(x: w * 0.74, y: h * 0.46))
        body.addQuadCurve(to: CGPoint(x: w * 0.89, y: h * 0.56), control: CGPoint(x: w * 0.85, y: h * 0.48))
        body.addLine(to: CGPoint(x: w * 0.89, y: h * 0.69))
        body.addLine(to: CGPoint(x: w * 0.11, y: h * 0.69))
        body.closeSubpath()
        ctx.fill(body, with: .linearGradient(Gradient(colors: [Color(red: 0.96, green: 0.97, blue: 0.99), Color(red: 0.78, green: 0.82, blue: 0.88)]), startPoint: CGPoint(x: 0, y: h * 0.45), endPoint: CGPoint(x: 0, y: h * 0.70)))
        ctx.stroke(body, with: .color(Color(red: 0.14, green: 0.16, blue: 0.22)), lineWidth: 1.3)

        // Roof taxi badge
        let sign = Path(roundedRect: CGRect(x: w * 0.43, y: h * 0.19, width: w * 0.12, height: h * 0.065), cornerRadius: 3)
        ctx.fill(sign, with: .color(Color(red: 0.98, green: 0.76, blue: 0.12)))

        // Headlight & taillight
        ctx.fill(Path(roundedRect: CGRect(x: w * 0.83, y: h * 0.54, width: w * 0.06, height: h * 0.07), cornerRadius: 2), with: .color(Color(red: 1.0, green: 0.92, blue: 0.48)))
        ctx.fill(Path(roundedRect: CGRect(x: w * 0.11, y: h * 0.54, width: w * 0.045, height: h * 0.06), cornerRadius: 2), with: .color(Color(red: 0.88, green: 0.22, blue: 0.22)))

        let r = min(w, h) * 0.145
        wheel(&ctx, cx: w * 0.27, cy: h * 0.72, r: r)
        wheel(&ctx, cx: w * 0.73, cy: h * 0.72, r: r)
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
