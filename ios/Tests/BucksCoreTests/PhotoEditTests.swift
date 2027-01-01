import Testing
import CoreGraphics
@testable import BucksCore

@Suite struct PhotoEditTests {
    @Test func fullCropIsTheWholePhoto() {
        let c = PhotoEdit.Crop()
        #expect(c.full)
        let p = c.pixels(400, 300)
        #expect(p.x == 0 && p.y == 0 && p.w == 400 && p.h == 300)
    }

    @Test func cropMapsFractionsToPixels() {
        let p = PhotoEdit.Crop(l: 0.25, t: 0.5, r: 0.75, b: 1).pixels(400, 300)
        #expect(p.x == 100 && p.y == 150 && p.w == 200 && p.h == 150)
    }

    @Test func cropStaysInsideAndKeepsAPixel() {
        let p = PhotoEdit.Crop(l: 1.2, t: 1.5, r: 1.3, b: 2).pixels(400, 300)
        #expect(p.x == 399 && p.y == 299 && p.w == 1 && p.h == 1)
    }

    @Test func turningMovesTheCropWithThePhoto() {
        #expect(PhotoEdit.Crop(l: 0, t: 0, r: 0.5, b: 0.5).turned() == PhotoEdit.Crop(l: 0.5, t: 0, r: 1, b: 0.5))
        let c = PhotoEdit.Crop(l: 0.1, t: 0.2, r: 0.6, b: 0.9)
        let back = c.turned().turned().turned().turned()
        #expect(abs(back.l - c.l) < 1e-9 && abs(back.t - c.t) < 1e-9 && abs(back.r - c.r) < 1e-9 && abs(back.b - c.b) < 1e-9)
    }

    @Test func turnSwapsTheSidesAndCropCuts() throws {
        let ctx = try #require(CGContext(data: nil, width: 40, height: 20, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let img = try #require(ctx.makeImage())
        let t = PhotoEdit.turn(img, 1)
        #expect(t.width == 20 && t.height == 40)
        let c = PhotoEdit.crop(t, PhotoEdit.Crop(l: 0, t: 0, r: 0.5, b: 0.5))
        #expect(c.width == 10 && c.height == 20)
        let data = try #require(PhotoEdit.jpeg(c))
        let p = try #require(PhotoEdit.apply(Picked(data: data, name: "a.png", mime: "image/png"), quarterTurns: 1, crop: PhotoEdit.Crop()))
        #expect(p.name == "a.jpg" && p.mime == "image/jpeg")
        #expect(PhotoEdit.decode(p.data)?.width == 20)
    }
}

@Suite struct DefaultGroupNameTests {
    @Test func namesTheFirstMembers() {
        #expect(defaultGroupName(["Asha K"]) == "Asha")
        #expect(defaultGroupName(["Asha K", "Ravi"]) == "Asha and Ravi")
        #expect(defaultGroupName(["Asha", "Ravi", "Meena"]) == "Asha, Ravi and Meena")
        #expect(defaultGroupName(["Asha", "Ravi", "Meena", "Joe", "Sam"]) == "Asha, Ravi, Meena and 2 more")
        #expect(defaultGroupName([" "]) == "Group")
    }
}
