import CoreGraphics
import Foundation
import ImageIO
import Testing
@testable import ScreenshotCore

/// The `tabletop3d` frame, checked with pixel probes at points the scene itself projects.
@Suite struct TabletopTests {
    static let size = PixelSize(width: 2007, height: 2853)
    static let inner = DisplaySpec(
        name: "primary-1", pixelSize: size, scale: 3,
        cornerRadii: CornerRadii(upperLeft: 55, upperRight: 55, lowerLeft: 55, lowerRight: 55))
    static let blue = RGBA(red: 0, green: 0, blue: 255)

    /// Upper half red, lower half blue.
    static func twoColorShot(_ size: PixelSize = size) -> CGImage {
        let context = CGContext(
            data: nil, width: size.width, height: size.height, bitsPerComponent: 8, bytesPerRow: 0,
            space: TestImage.colorSpace, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        context.setFillColor(CGColor(colorSpace: TestImage.colorSpace, components: [0, 0, 1, 1])!)
        context.fill(CGRect(x: 0, y: 0, width: size.width, height: size.height))
        context.setFillColor(CGColor(colorSpace: TestImage.colorSpace, components: [1, 0, 0, 1])!)
        context.fill(CGRect(x: 0, y: size.height / 2, width: size.width, height: size.height - size.height / 2))
        return context.makeImage()!
    }

    func style(_ params: Config.Tabletop? = nil) -> Config.Style {
        Config.Style(background: .color("#FFFFFF"), frame: .tabletop3d, frameColor: "#000000", frameImage: nil, caption: nil,
                     tabletop: params)
    }

    func compose(_ params: Config.Tabletop? = nil, screenshot: CGImage = twoColorShot()) throws -> CGImage {
        try Composer.compose(ComposeRequest(
            screenshot: screenshot, canvas: Self.size, display: Self.inner, hasDynamicIsland: false, platform: .iOS,
            style: style(params), title: nil, subtitle: nil, frameImage: nil))
    }

    func scene(_ params: Config.Tabletop = Config.Tabletop()) -> Tabletop3D.Scene {
        Tabletop3D.Scene(screenshot: Self.size, display: Self.inner, params: params,
                         area: Tabletop3D.area(canvas: Self.size, caption: nil))
    }

    func probe(_ bitmap: TestImage.Bitmap, _ point: CGPoint) -> RGBA {
        bitmap[Int(point.x.rounded()), Int(point.y.rounded())]
    }

    func luminance(_ c: RGBA) -> Int { (Int(c.red) * 3 + Int(c.green) * 6 + Int(c.blue)) / 10 }

    // MARK: Tests

    @Test func eachHalfLandsOnItsPanel() throws {
        let bitmap = TestImage.bitmap(try compose())
        let scene = scene()
        #expect(probe(bitmap, scene.canvasPoint(forImage: CGPoint(x: 0.5, y: 0.25))).isClose(to: .pRed))
        #expect(probe(bitmap, scene.canvasPoint(forImage: CGPoint(x: 0.5, y: 0.75))).isClose(to: Self.blue))
        // Close to the fold on both sides as well.
        #expect(probe(bitmap, scene.canvasPoint(forImage: CGPoint(x: 0.3, y: 0.46))).isClose(to: .pRed))
        #expect(probe(bitmap, scene.canvasPoint(forImage: CGPoint(x: 0.7, y: 0.54))).isClose(to: Self.blue))
    }

    @Test func outsideTheDeviceIsBackground() throws {
        let bitmap = TestImage.bitmap(try compose())
        #expect(bitmap[5, 5] == .pWhite)
        #expect(bitmap[Self.size.width - 6, 5] == .pWhite)
        #expect(bitmap[Self.size.width / 2, 20] == .pWhite)
    }

    @Test func tableShadowIsDarkerThanTheBackground() throws {
        let bitmap = TestImage.bitmap(try compose())
        let shadow = probe(bitmap, scene().canvasPoint(scene().frontShadowProbe))
        #expect(luminance(shadow) < 245, "\(shadow)")
        #expect(luminance(shadow) > 60, "\(shadow) is the device, not its shadow")
    }

    @Test func outerScreenCornersAreRound() throws {
        let bitmap = TestImage.bitmap(try compose())
        let scene = scene()
        // The very corner of the upper screen lies outside the rounded screen: device glass, not the picture.
        let corner = probe(bitmap, scene.canvasPoint(forImage: CGPoint(x: 0.002, y: 0.002)))
        #expect(!corner.isClose(to: .pRed, tolerance: 60), "\(corner)")
        // A little further in it is the picture.
        #expect(probe(bitmap, scene.canvasPoint(forImage: CGPoint(x: 0.08, y: 0.06))).isClose(to: .pRed))
        // At the fold the corners are square: the picture reaches the side.
        #expect(probe(bitmap, scene.canvasPoint(forImage: CGPoint(x: 0.006, y: 0.48))).isClose(to: .pRed, tolerance: 40))
    }

    @Test func outputHasTheStoreSizeWithoutAlpha() throws {
        let image = try compose()
        #expect(image.width == 2007 && image.height == 2853)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("tabletop-\(UUID().uuidString).png")
        try Composer.writePNG(image, to: url)
        let source = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
        let properties = try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
        #expect(properties[kCGImagePropertyHasAlpha] as? Bool != true)
    }

    @Test func oppositeYawMirrorsTheScene() throws {
        let left = Config.Tabletop(hingeAngle: 105, yaw: -28, pitch: 18)
        let right = Config.Tabletop(hingeAngle: 105, yaw: 28, pitch: 18)
        let a = scene(left), b = scene(right)
        for (x, y) in [(0.1, 0.1), (0.9, 0.2), (0.5, 0.5), (0.2, 0.8), (0.95, 0.95)] {
            let p = a.canvasPoint(forImage: CGPoint(x: x, y: y))
            let q = b.canvasPoint(forImage: CGPoint(x: 1 - x, y: y))
            #expect(abs(p.x - (Double(Self.size.width) - q.x)) < 1.5, "x \(x),\(y): \(p) vs \(q)")
            #expect(abs(p.y - q.y) < 1.5, "y \(x),\(y): \(p) vs \(q)")
        }
        // And in pixels: the mirrored point of the upper panel is on the upper panel.
        let bitmapB = TestImage.bitmap(try compose(right))
        let p = a.canvasPoint(forImage: CGPoint(x: 0.15, y: 0.2))
        #expect(probe(bitmapB, CGPoint(x: Double(Self.size.width) - p.x, y: p.y)).isClose(to: .pRed))
    }

    @Test func defaultsAreVariantA() {
        #expect(style().tabletop == nil)
        #expect(scene().params == Config.Tabletop(hingeAngle: 105, yaw: -28, pitch: 18))
    }

    @Test func landscapeScreenshotIsRejected() {
        #expect(throws: ComposeError.tabletopNeedsPortrait(PixelSize(width: 2853, height: 2007))) {
            try compose(screenshot: Self.twoColorShot(PixelSize(width: 2853, height: 2007)))
        }
    }

    @Test func titleStaysAboveTheDevice() throws {
        var style = style()
        style.caption = Config.Caption()
        let image = try Composer.compose(ComposeRequest(
            screenshot: Self.twoColorShot(), canvas: Self.size, display: Self.inner, hasDynamicIsland: false, platform: .iOS,
            style: style, title: "Hands free at the table", subtitle: nil, frameImage: nil))
        let caption = Layout.captionRect(canvas: Self.size, position: .top)
        let area = Tabletop3D.area(canvas: Self.size, caption: caption)
        #expect(area.minY >= caption.maxY)
        let scene = Tabletop3D.Scene(screenshot: Self.size, display: Self.inner, params: Config.Tabletop(), area: area)
        #expect(scene.bounds.minY >= area.minY - 1 && scene.bounds.maxY <= area.maxY + 1)
        // The device fills the width of the free area.
        #expect(scene.bounds.width > 0.97 * area.width || scene.bounds.height > 0.97 * area.height)
        #expect(TestImage.bitmap(image)[Int(scene.bounds.midX), Int(scene.bounds.midY)] != .pWhite)
    }
}
