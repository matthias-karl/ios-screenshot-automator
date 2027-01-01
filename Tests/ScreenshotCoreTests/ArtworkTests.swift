import CoreGraphics
import Foundation
import ImageIO
import Testing
@testable import ScreenshotCore

/// Header and search images: several devices placed freely on one background.
@Suite struct ArtworkTests {
    static let canvas = PixelSize(width: 1200, height: 600)
    static let phone = PixelSize(width: 100, height: 200)
    static let blue = RGBA(red: 0, green: 0, blue: 255)
    typealias Placement = Config.Artwork.Device

    func device(
        _ placement: Placement, color: RGBA = .pRed, frame: Config.Frame = .none, platform: Platform = .iOS
    ) -> (request: ComposeRequest, placement: Placement) {
        (ComposeRequest(
            screenshot: TestImage.opaque(Self.phone, color), canvas: Self.phone, display: nil, hasDynamicIsland: false, platform: platform,
            style: Config.Style(background: .color("#00FF00"), frame: frame, frameColor: "#000000", caption: nil),
            title: "Not drawn", subtitle: nil, frameImage: nil), placement)
    }

    func placement(x: Double = 0.5, y: Double = 0.5, height: Double = 0.5, angle: Double = 0) -> Placement {
        Placement(size: "iphone-6.3", shot: "01_Home", x: x, y: y, height: height, angle: angle)
    }

    func compose(_ devices: [(request: ComposeRequest, placement: Placement)]) throws -> TestImage.Bitmap {
        TestImage.bitmap(try Composer.composeArtwork(canvas: Self.canvas, background: .color("#FFFFFF"), devices: devices))
    }

    // MARK: Table

    @Test func safeAreasLieInTheCenterOfTheCanvas() {
        #expect(StoreArtwork.all.map(\.id) == ["header", "search"])
        for artwork in StoreArtwork.all {
            #expect(abs(artwork.safeArea.midX - Double(artwork.canvas.width) / 2) <= 1, "\(artwork.id)")
            #expect(abs(artwork.safeArea.midY - Double(artwork.canvas.height) / 2) <= 1, "\(artwork.id)")
        }
    }

    // MARK: Drawing

    @Test func deviceHasThePlacedCenterAndHeight() throws {
        // 300 px high, so 150 px wide, around (300, 240).
        let bitmap = try compose([device(placement(x: 0.25, y: 0.4))])
        #expect(bitmap.width == 1200 && bitmap.height == 600)
        for (x, y) in [(300, 240), (228, 93), (372, 387)] { #expect(bitmap[x, y] == .pRed, "\(x),\(y)") }
        for (x, y) in [(222, 240), (378, 240), (300, 87)] { #expect(bitmap[x, y] != .pRed, "\(x),\(y)") }
        #expect(bitmap[1150, 50] == .pWhite)      // background of the artwork, not of the device's style
    }

    @Test func bezelCountsForTheHeight() {
        let rect = Layout.artworkRect(canvas: Self.canvas, content: Self.phone, placement: placement(), ringWidthFactor: 0.1)
        #expect(abs(rect.height + 2 * 0.1 * rect.width - 300) <= 1)
        #expect(rect.midX == 600)
    }

    @Test func laterDevicesCoverEarlierOnes() throws {
        let bitmap = try compose([device(placement()), device(placement(x: 0.55), color: Self.blue)])
        #expect(bitmap[600, 300] == Self.blue)
        #expect(bitmap[530, 300].red > 150 && bitmap[530, 300].blue < 20)     // still the first one, in the shadow of the second
    }

    @Test func positiveAnglesTurnClockwise() throws {
        // The upper end of a device turned by 45° clockwise points to the upper right.
        let bitmap = try compose([device(placement(height: 0.8, angle: 45))])
        #expect(bitmap[600 + 140, 300 - 140] == .pRed)
        #expect(bitmap[600 - 140, 300 - 140] != .pRed)
    }

    @Test func devicesMayRunOffTheCanvas() throws {
        let bitmap = try compose([device(placement(x: 0, y: 1, height: 2))])
        #expect(bitmap[0, 599] == .pRed)
        #expect(bitmap[1199, 0] == .pWhite)
    }

    @Test func aSoftShadowLiesUnderTheDevice() throws {
        let bitmap = try compose([device(placement())])
        let below = bitmap[600, 300 + 150 + 4]
        #expect(below.red < 245 && below.red > 100, "\(below)")
        #expect(bitmap[600, 20] == .pWhite)
    }

    @Test func outlineAndMacWindowAreDrawn() throws {
        let outlined = try compose([device(placement(), frame: .outline)])
        #expect(outlined[600 - 75, 300].isClose(to: .pBlack, tolerance: 40))
        #expect(outlined[600, 300] == .pRed)
        let window = try compose([device(placement(), frame: .outline, platform: .macOS)])
        #expect(window[600 - 74, 300] == .pRed)     // never a frame around a Mac window
    }

    @Test func tabletopDeviceIsPlacedLikeTheOthers() throws {
        let style = Config.Style(background: .color("#FFFFFF"), frame: .tabletop3d, frameColor: "#000000", caption: nil)
        let request = ComposeRequest(
            screenshot: TabletopTests.twoColorShot(), canvas: TabletopTests.size, display: TabletopTests.inner, hasDynamicIsland: false,
            platform: .iOS, style: style, title: nil, subtitle: nil, frameImage: nil)
        let bitmap = try compose([(request, Placement(size: "iphone-duo-tabletop", shot: "05_Tabletop", x: 0.5, y: 0.5, height: 0.8))])
        // 480 px high: the standing half in the upper part, the lying one below, nothing at the edges.
        #expect(bitmap.contains(in: CGRect(x: 500, y: 60, width: 200, height: 180)) { $0.isClose(to: .pRed) })
        #expect(bitmap.contains(in: CGRect(x: 500, y: 360, width: 200, height: 180)) { $0.isClose(to: Self.blue) })
        #expect(!bitmap.contains(in: CGRect(x: 0, y: 0, width: 1200, height: 58)) { $0.isClose(to: .pBlack, tolerance: 60) })
        #expect(bitmap[5, 5] == .pWhite && bitmap[1194, 5] == .pWhite)
    }

    @Test func deviceMayHaveItsOwnFrame() throws {
        var placement = placement()
        placement.frame = .bezel
        let bitmap = try compose([device(placement)])     // the style says `none`
        #expect(bitmap[600 - 75, 300].isClose(to: .pBlack, tolerance: 40))
        #expect(bitmap[600, 300] == .pRed)
    }

    @Test func backgroundImageFillsTheCanvasAndIsCutOffEvenly() throws {
        // Twice as high as needed: 1200×1200 with a blue bar in the middle, of which the canvas shows the middle half.
        let context = CGContext(data: nil, width: 1200, height: 1200, bitsPerComponent: 8, bytesPerRow: 0, space: TestImage.colorSpace,
                                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        context.setFillColor(CGColor(colorSpace: TestImage.colorSpace, components: [1, 0, 0, 1])!)
        context.fill(CGRect(x: 0, y: 0, width: 1200, height: 1200))
        context.setFillColor(CGColor(colorSpace: TestImage.colorSpace, components: [0, 0, 1, 1])!)
        context.fill(CGRect(x: 0, y: 500, width: 1200, height: 200))
        let bitmap = TestImage.bitmap(try Composer.composeArtwork(
            canvas: Self.canvas, background: .image(.shared("table.png")), backgroundImage: context.makeImage()!, devices: []))
        #expect(bitmap.width == 1200 && bitmap.height == 600)
        for y in [203, 300, 397] { #expect(bitmap[20, y] == Self.blue, "\(y)") }
        for y in [2, 197, 403, 597] { #expect(bitmap[20, y] == .pRed, "\(y)") }
        #expect(throws: ComposeError.missingBackgroundImage) {
            try Composer.composeArtwork(canvas: Self.canvas, background: .image(.shared("table.png")), devices: [])
        }
    }

    @Test func imageHasNoAlphaChannel() throws {
        let image = try Composer.composeArtwork(canvas: Self.canvas, background: .color("#FFFFFF"), devices: [device(placement(angle: 10))])
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("artwork-\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: url) }
        try Composer.writePNG(image, to: url)
        let source = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
        let properties = try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
        #expect(properties[kCGImagePropertyHasAlpha] as? Bool != true)
    }

    // MARK: Configuration

    func config(artwork: String) throws -> Config {
        let json = #"{"version": 2, "project": "A.xcodeproj", "languages": ["en-US"],"#
            + #""targets": [{"platform": "iOS", "scheme": "A", "tests": "T/S", "sizes": ["iphone-6.3"]}],"#
            + #""artwork": "# + artwork + "}"
        return try JSONDecoder().decode(Config.self, from: Data(json.utf8))
    }

    @Test func placementHasDefaults() throws {
        let config = try config(artwork: #"{"header": {"devices": [{"size": "iphone-6.3", "shot": "01_Home", "angle": -8}]}}"#)
        #expect(config.artwork["header"]?.devices == [Placement(size: "iphone-6.3", shot: "01_Home", x: 0.5, y: 0.5, height: 0.8, angle: -8)])
        #expect(config.artwork["header"]?.background == nil)
        #expect(config.issues().isEmpty)
        #expect(try JSONDecoder().decode(Config.self, from: JSONEncoder().encode(config)) == config)
    }

    @Test func backgroundImageIsSharedOrPerLanguage() throws {
        let shared = try config(artwork: #"{"header": {"background": {"image": "a.png"}, "devices": [{"size": "iphone-6.3", "shot": "01_Home", "frame": "bezel"}]}}"#)
        #expect(shared.issues().isEmpty)
        #expect(shared.artwork["header"]?.background == .image(.shared("a.png")))
        #expect(shared.artwork["header"]?.devices.first?.frame == .bezel)
        let each = try config(artwork: #"{"header": {"background": {"image": {"en-US": "en.png"}}, "devices": [{"size": "iphone-6.3", "shot": "01_Home"}]}}"#)
        #expect(each.issues().isEmpty)
        #expect(each.artwork["header"]?.background == .image(.perLanguage(["en-US": "en.png"])))
        for config in [shared, each] { #expect(try JSONDecoder().decode(Config.self, from: JSONEncoder().encode(config)) == config) }
    }

    @Test func backgroundImageOnlyWorksInArtwork() throws {
        var config = try config(artwork: "{}")
        config.style.background = .image(.shared("a.png"))
        #expect(config.issues().map(\.path) == ["style.background"])
    }

    @Test(arguments: [
        (#"{"header": {"background": {"image": {"de-DE": "de.png", "en-US": "en.png"}}, "devices": [{"size": "iphone-6.3", "shot": "01_Home"}]}}"#, "artwork.header.background.image.de-DE"),
        (#"{"header": {"background": {"image": {}}, "devices": [{"size": "iphone-6.3", "shot": "01_Home"}]}}"#, "artwork.header.background.image.en-US"),
        (#"{"header": {"devices": [{"size": "iphone-6.3", "shot": "01_Home", "frame": "image"}]}}"#, "artwork.header.devices[0].frame"),
        (#"{"banner": {"devices": [{"size": "iphone-6.3", "shot": "01_Home"}]}}"#, "artwork.banner"),
        (#"{"header": {"devices": []}}"#, "artwork.header.devices"),
        (#"{"header": {"devices": [{"size": "ipad-13", "shot": "01_Home"}]}}"#, "artwork.header.devices[0].size"),
        (#"{"header": {"devices": [{"size": "iphone-6.3", "shot": "a b"}]}}"#, "artwork.header.devices[0].shot"),
        (#"{"header": {"devices": [{"size": "iphone-6.3", "shot": "01_Home", "x": 20}]}}"#, "artwork.header.devices[0].x"),
        (#"{"search": {"devices": [{"size": "iphone-6.3", "shot": "01_Home", "height": 0}]}}"#, "artwork.search.devices[0].height"),
        (##"{"search": {"background": {"color": "#12"}, "devices": [{"size": "iphone-6.3", "shot": "01_Home"}]}}"##, "artwork.search.background"),
    ])
    func problemsAreReportedWithTheirPath(artwork: String, path: String) throws {
        #expect(try config(artwork: artwork).issues().map(\.path) == [path])
    }
}
