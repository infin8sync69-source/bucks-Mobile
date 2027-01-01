import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

/// Quarter turns and a crop for a photo before it is sent or posted (Android's PhotoEdit.kt). Everything happens on the phone.
public enum PhotoEdit {
    /// The kept part of the (already turned) photo, as fractions of its width and height.
    public struct Crop: Equatable, Sendable {
        public var l: Double, t: Double, r: Double, b: Double
        public init(l: Double = 0, t: Double = 0, r: Double = 1, b: Double = 1) { self.l = l; self.t = t; self.r = r; self.b = b }
        public var full: Bool { l <= 0 && t <= 0 && r >= 1 && b >= 1 }
        /// The same area after the photo turns a quarter clockwise.
        public func turned() -> Crop { Crop(l: 1 - b, t: l, r: 1 - t, b: r) }
        /// Left, top, width and height in pixels of a `w` by `h` photo; always inside it and at least one pixel.
        public func pixels(_ w: Int, _ h: Int) -> (x: Int, y: Int, w: Int, h: Int) {
            func clamp(_ v: Double) -> Double { min(max(v, 0), 1) }
            let x0 = min(max(Int(clamp(l) * Double(w)), 0), w - 1)
            let y0 = min(max(Int(clamp(t) * Double(h)), 0), h - 1)
            let x1 = min(max(Int(clamp(r) * Double(w)), x0 + 1), w)
            let y1 = min(max(Int(clamp(b) * Double(h)), y0 + 1), h)
            return (x0, y0, x1 - x0, y1 - y0)
        }
        /// Smallest side of a crop, as a fraction, so a handle can't fold the box away.
        public static let minSide = 0.1
    }

    public static func decode(_ data: Data) -> CGImage? {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        // Camera photos carry their rotation as a tag: ask for the thumbnail path, which applies it.
        let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                     kCGImageSourceThumbnailMaxPixelSize: 4096]
        return CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary)
    }

    /// The image turned clockwise by `quarterTurns` quarters.
    public static func turn(_ img: CGImage, _ quarterTurns: Int) -> CGImage {
        let q = ((quarterTurns % 4) + 4) % 4
        guard q != 0 else { return img }
        let w = img.width, h = img.height
        let (ow, oh) = q % 2 == 0 ? (w, h) : (h, w)
        guard let ctx = CGContext(data: nil, width: ow, height: oh, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return img }
        // CoreGraphics' y axis points up, so a clockwise turn on screen is a negative angle here.
        ctx.translateBy(x: CGFloat(ow) / 2, y: CGFloat(oh) / 2)
        ctx.rotate(by: -CGFloat(q) * .pi / 2)
        ctx.draw(img, in: CGRect(x: -CGFloat(w) / 2, y: -CGFloat(h) / 2, width: CGFloat(w), height: CGFloat(h)))
        return ctx.makeImage() ?? img
    }

    public static func crop(_ img: CGImage, _ c: Crop) -> CGImage {
        guard !c.full else { return img }
        let p = c.pixels(img.width, img.height)
        return img.cropping(to: CGRect(x: p.x, y: p.y, width: p.w, height: p.h)) ?? img
    }

    public static func jpeg(_ img: CGImage, quality: Double = 0.85) -> Data? {
        let out = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(out, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, img, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        return CGImageDestinationFinalize(dest) ? out as Data : nil
    }

    /// The photo turned and cropped, as a new JPEG; the same `p` when nothing changed, nil when it can't be decoded.
    public static func apply(_ p: Picked, quarterTurns: Int, crop c: Crop) -> Picked? {
        if ((quarterTurns % 4) + 4) % 4 == 0 && c.full { return p }
        guard let img = decode(p.data), let data = jpeg(crop(turn(img, quarterTurns), c)) else { return nil }
        return Picked(data: data, name: ((p.name as NSString).deletingPathExtension) + ".jpg", mime: "image/jpeg")
    }
}
