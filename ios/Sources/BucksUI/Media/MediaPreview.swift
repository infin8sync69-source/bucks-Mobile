import SwiftUI
import BucksCore

/// A picked photo or video, full screen, before it goes anywhere (Android's MediaPreview.kt): a photo can be turned and cropped;
/// in a chat a caption can go with it. `withCaption` false (the post composer) shows `doneLabel` instead of the caption and Send.
struct MediaPreview: View {
    let picked: Picked
    var withCaption = true
    var doneLabel = "Done"
    let onDone: (Picked, String) -> Void
    let onCancel: () -> Void

    @State private var turns = 0
    @State private var crop = PhotoEdit.Crop()
    @State private var cropping = false
    @State private var caption = ""
    @State private var original: CGImage?
    @State private var poster: CGImage?

    private var turned: CGImage? { original.map { PhotoEdit.turn($0, turns) } }
    /// While cropping the whole turned photo shows with the box over it; otherwise the result as it will be sent.
    private var shown: CGImage? { turned.map { cropping ? $0 : PhotoEdit.crop($0, crop) } ?? poster }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button(action: onCancel) { Image(systemName: "xmark").font(.system(size: 20, weight: .semibold)).frame(width: 44, height: 44) }
                    .accessibilityLabel("Cancel")
                Spacer()
                if original != nil {
                    Button { turns = (turns + 1) % 4; crop = crop.turned() } label: { Image(systemName: "rotate.right").font(.system(size: 20)).frame(width: 44, height: 44) }
                        .accessibilityLabel("Rotate")
                    Button { cropping.toggle() } label: { Image(systemName: "crop").font(.system(size: 20)).frame(width: 44, height: 44).foregroundStyle(cropping ? BucksColor.primary : .white) }
                        .accessibilityLabel("Crop")
                }
            }
            .foregroundStyle(.white).buttonStyle(.plain).padding(.horizontal, 8)

            GeometryReader { geo in
                if let img = shown {
                    let scale = min(geo.size.width / CGFloat(img.width), geo.size.height / CGFloat(img.height))
                    let size = CGSize(width: CGFloat(img.width) * scale, height: CGFloat(img.height) * scale)
                    ZStack {
                        Image(decorative: img, scale: 1).resizable().frame(width: size.width, height: size.height)
                        if picked.isVideo { Image(systemName: "play.circle.fill").font(.system(size: 60)).foregroundStyle(.white.opacity(0.85)) }
                        if cropping { CropBox(crop: $crop).frame(width: size.width, height: size.height) }
                    }
                    .frame(width: geo.size.width, height: geo.size.height)
                } else {
                    Text(picked.name).foregroundStyle(.white).frame(width: geo.size.width, height: geo.size.height)
                }
            }
            .padding(12)

            if cropping {
                HStack {
                    Button("Reset") { crop = PhotoEdit.Crop() }.foregroundStyle(.white)
                    Spacer()
                    Button("Done") { cropping = false }.buttonStyle(.borderedProminent).tint(BucksColor.primary)
                }.padding(12)
            } else if withCaption {
                HStack(alignment: .bottom, spacing: 8) {
                    TextField("", text: $caption, prompt: Text("Add a caption…").foregroundStyle(.white.opacity(0.6)), axis: .vertical)
                        .lineLimit(1...4).foregroundStyle(.white).padding(.horizontal, 16).padding(.vertical, 12)
                        .background(Capsule().stroke(.white.opacity(0.4)))
                    Button(action: finish) {
                        Image(systemName: "paperplane.fill").font(.system(size: 18, weight: .semibold)).foregroundStyle(BucksColor.onPrimary)
                            .frame(width: 48, height: 48).background(Circle().fill(BucksColor.primary))
                    }.buttonStyle(.plain).accessibilityLabel("Send")
                }.padding(12)
            } else {
                HStack { Spacer(); Button(doneLabel, action: finish).buttonStyle(.borderedProminent).tint(BucksColor.primary) }.padding(12)
            }
        }
        .background(Color.black.ignoresSafeArea())
        .task(id: picked) {
            if picked.isImage { original = PhotoEdit.decode(picked.data) }
            else if picked.isVideo, let jpg = await FeedStore.videoPosterJPEG(data: picked.data) { poster = PhotoEdit.decode(jpg) }
        }
    }

    private func finish() {
        let out = picked.isImage ? (PhotoEdit.apply(picked, quarterTurns: turns, crop: crop) ?? picked) : picked
        onDone(out, caption.trimmingCharacters(in: .whitespacesAndNewlines).prefix(1000).description)
    }
}

/// The crop box over the photo: drag a corner to resize it, drag inside to move it.
private struct CropBox: View {
    @Binding var crop: PhotoEdit.Crop
    @State private var start: PhotoEdit.Crop?
    @State private var grabbed = -1 // 0 top-left, 1 top-right, 2 bottom-right, 3 bottom-left, 4 move

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height, c = crop
            let rect = CGRect(x: c.l * w, y: c.t * h, width: (c.r - c.l) * w, height: (c.b - c.t) * h)
            ZStack(alignment: .topLeading) {
                Path { p in p.addRect(CGRect(origin: .zero, size: geo.size)); p.addRect(rect) }
                    .fill(Color.black.opacity(0.55), style: FillStyle(eoFill: true))
                Path { p in
                    p.addRect(rect)
                    for i in 1...2 {
                        let x = rect.minX + rect.width * CGFloat(i) / 3, y = rect.minY + rect.height * CGFloat(i) / 3
                        p.move(to: CGPoint(x: x, y: rect.minY)); p.addLine(to: CGPoint(x: x, y: rect.maxY))
                        p.move(to: CGPoint(x: rect.minX, y: y)); p.addLine(to: CGPoint(x: rect.maxX, y: y))
                    }
                }.stroke(Color.white.opacity(0.8), lineWidth: 1.5)
                ForEach(Array([CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.maxY), CGPoint(x: rect.minX, y: rect.maxY)].enumerated()), id: \.offset) { _, pt in
                    Circle().fill(.white).frame(width: 14, height: 14).position(pt)
                }
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { g in
                if start == nil {
                    start = crop
                    let corners = [CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.maxY), CGPoint(x: rect.minX, y: rect.maxY)]
                    grabbed = corners.firstIndex { abs($0.x - g.startLocation.x) < 36 && abs($0.y - g.startLocation.y) < 36 } ?? (rect.contains(g.startLocation) ? 4 : -1)
                }
                guard let s = start, grabbed >= 0, w > 0, h > 0 else { return }
                let dx = g.translation.width / w, dy = g.translation.height / h, m = PhotoEdit.Crop.minSide
                func clamp(_ v: Double, _ lo: Double, _ hi: Double) -> Double { min(max(v, lo), hi) }
                var n = s
                switch grabbed {
                case 0: n.l = clamp(s.l + dx, 0, s.r - m); n.t = clamp(s.t + dy, 0, s.b - m)
                case 1: n.r = clamp(s.r + dx, s.l + m, 1); n.t = clamp(s.t + dy, 0, s.b - m)
                case 2: n.r = clamp(s.r + dx, s.l + m, 1); n.b = clamp(s.b + dy, s.t + m, 1)
                case 3: n.l = clamp(s.l + dx, 0, s.r - m); n.b = clamp(s.b + dy, s.t + m, 1)
                default:
                    let mx = clamp(dx, -s.l, 1 - s.r), my = clamp(dy, -s.t, 1 - s.b)
                    n = PhotoEdit.Crop(l: s.l + mx, t: s.t + my, r: s.r + mx, b: s.b + my)
                }
                crop = n
            }.onEnded { _ in start = nil; grabbed = -1 })
        }
    }
}
