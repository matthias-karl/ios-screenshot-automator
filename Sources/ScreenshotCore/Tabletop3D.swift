import CoreGraphics
import CoreImage
import Foundation

/// The `tabletop3d` frame: the iPhone Duo half open on the table, drawn as a small 3D scene.
///
/// The portrait screenshot of the inner display is split at the fold (the middle row). The lower half lies flat on
/// the table, the upper half stands in the hinge angle. Both get a body with thickness, the outer corners are round,
/// the hinge is a roller, and a soft shadow lies on the table.
///
/// World: x to the right, y up, z towards the viewer; the hinge runs along x through the origin.
/// Unit: the width of the screen. Canvas points use a top-left origin like `Layout`.
enum Tabletop3D {
    /// Body depth and the black glass around the screen (outer edges only; at the fold the halves meet).
    static let thickness = 0.03
    static let bezel = 0.012
    /// Distance of the camera from the centre of the scene.
    static let cameraDistance = 4.2
    /// Side margin: smaller than for flat frames, because the device's outline leaves its corners empty.
    static let sideMarginFactor = 0.035

    /// Where the device may go: below (or above) the caption, inside the margins.
    static func area(canvas: PixelSize, caption: CGRect?) -> CGRect {
        let width = Double(canvas.width), height = Double(canvas.height)
        let margin = Layout.marginFactor * min(width, height)
        let side = (sideMarginFactor * width).rounded()
        var top = margin, bottom = height - margin
        if let caption {
            if caption.midY < height / 2 { top = max(top, caption.maxY) } else { bottom = min(bottom, caption.minY) }
        }
        return CGRect(x: side, y: top, width: width - 2 * side, height: max(1, bottom - top))
    }

    // MARK: - Geometry

    struct Vec: Equatable {
        var x, y, z: Double

        static func + (a: Vec, b: Vec) -> Vec { Vec(x: a.x + b.x, y: a.y + b.y, z: a.z + b.z) }
        static func - (a: Vec, b: Vec) -> Vec { Vec(x: a.x - b.x, y: a.y - b.y, z: a.z - b.z) }
        static func * (a: Vec, s: Double) -> Vec { Vec(x: a.x * s, y: a.y * s, z: a.z * s) }
        func dot(_ b: Vec) -> Double { x * b.x + y * b.y + z * b.z }
        func cross(_ b: Vec) -> Vec { Vec(x: y * b.z - z * b.y, y: z * b.x - x * b.z, z: x * b.y - y * b.x) }
        var normalized: Vec { self * (1 / max(1e-12, dot(self).squareRoot())) }
        static func average(_ points: [Vec]) -> Vec {
            points.reduce(Vec(x: 0, y: 0, z: 0), +) * (1 / Double(max(1, points.count)))
        }
    }

    /// One half of the device. Local coordinates: `a` across the screen (−½ … ½), `r` away from the hinge.
    struct Panel {
        var isUpper: Bool
        /// Unit vector from the hinge along the panel, and the normal of its screen.
        var along: Vec
        var normal: Vec

        func point(a: Double, r: Double, depth: Double = 0) -> Vec {
            Vec(x: a, y: 0, z: 0) + along * r - normal * depth
        }
    }

    struct Scene {
        let params: Config.Tabletop
        /// Height of one screen half, in screen widths.
        let halfHeight: Double
        /// Radius of the outer screen corners, in screen widths.
        let screenRadius: Double
        /// Row (as fraction of the image height) where the screenshot is split.
        let split: Double
        let upper: Panel
        let lower: Panel
        private let pivot: Vec
        private var fitScale = 1.0
        private var projectedCenter = CGPoint.zero
        private var areaCenter = CGPoint.zero
        /// The projected device (without shadow) on the canvas.
        private(set) var bounds = CGRect.zero

        init(screenshot: PixelSize, display: DisplaySpec?, params: Config.Tabletop, area: CGRect) {
            self.params = params
            let width = Double(max(1, screenshot.width))
            let splitRow = screenshot.height / 2
            split = Double(splitRow) / Double(max(1, screenshot.height))
            halfHeight = Double(splitRow) / width
            if let display {
                let r = display.cornerRadii
                let points = max(r.upperLeft, r.upperRight, r.lowerLeft, r.lowerRight)
                screenRadius = points * display.scale / Double(max(1, display.pixelSize.width))
            } else {
                screenRadius = 0
            }

            let hinge = params.hingeAngle * .pi / 180
            lower = Panel(isUpper: false, along: Vec(x: 0, y: 0, z: 1), normal: Vec(x: 0, y: 1, z: 0))
            upper = Panel(isUpper: true, along: Vec(x: 0, y: sin(hinge), z: cos(hinge)),
                          normal: Vec(x: 0, y: -cos(hinge), z: sin(hinge)))
            let h = halfHeight
            pivot = Vec(x: 0, y: h * sin(hinge) * 0.45, z: h * 0.5 + h * cos(hinge) * 0.5)

            // Fit the projected body into the area.
            let projected = (Self.bodyOutline(halfHeight: h, radius: screenRadius).flatMap { o in
                [upper, lower].flatMap { [$0.point(a: o.a, r: o.r), $0.point(a: o.a, r: o.r, depth: Tabletop3D.thickness)] }
            } + Self.rollerPoints(halfHeight: h)).map { project($0) }
            let xs = projected.map(\.x), ys = projected.map(\.y)
            let box = CGRect(x: xs.min()!, y: ys.min()!, width: xs.max()! - xs.min()!, height: ys.max()! - ys.min()!)
            fitScale = min(area.width / box.width, area.height / box.height)
            projectedCenter = CGPoint(x: box.midX, y: box.midY)
            areaCenter = CGPoint(x: area.midX, y: area.midY)
            bounds = CGRect(x: area.midX - box.width * fitScale / 2, y: area.midY - box.height * fitScale / 2,
                            width: box.width * fitScale, height: box.height * fitScale)
        }

        // Camera

        func toCamera(_ p: Vec) -> Vec {
            let yaw = params.yaw * .pi / 180, pitch = params.pitch * .pi / 180
            let q = p - pivot
            let y1 = Vec(x: q.x * cos(yaw) + q.z * sin(yaw), y: q.y, z: -q.x * sin(yaw) + q.z * cos(yaw))
            return Vec(x: y1.x, y: y1.y * cos(pitch) - y1.z * sin(pitch), z: y1.y * sin(pitch) + y1.z * cos(pitch))
        }

        /// Direction (no translation) in camera space.
        func directionToCamera(_ v: Vec) -> Vec { toCamera(v + pivot) }

        /// Perspective projection, y up.
        func project(_ p: Vec) -> CGPoint {
            let c = toCamera(p)
            let s = 1 / (Tabletop3D.cameraDistance - c.z)
            return CGPoint(x: c.x * s, y: c.y * s)
        }

        /// Canvas point (top-left origin) of a point in the world.
        func canvasPoint(_ p: Vec) -> CGPoint {
            let q = project(p)
            return CGPoint(x: areaCenter.x + (q.x - projectedCenter.x) * fitScale,
                           y: areaCenter.y - (q.y - projectedCenter.y) * fitScale)
        }

        /// Whether a face with this normal at this point faces the camera.
        func faces(_ normal: Vec, at point: Vec) -> Bool {
            let c = toCamera(point)
            return directionToCamera(normal).dot(Vec(x: 0, y: 0, z: Tabletop3D.cameraDistance) - c) > 0
        }

        // Points of the picture

        /// The world point that shows the screenshot point `image` (fractions of width and height, top-left origin).
        func point(forImage image: CGPoint) -> Vec {
            let a = Double(image.x) - 0.5
            if Double(image.y) < split {
                return upper.point(a: a, r: halfHeight * (1 - Double(image.y) / split))
            }
            return lower.point(a: a, r: halfHeight * (Double(image.y) - split) / (1 - split))
        }

        func canvasPoint(forImage image: CGPoint) -> CGPoint { canvasPoint(point(forImage: image)) }

        /// A point on the table just in front of the device, inside its contact shadow.
        var frontShadowProbe: Vec {
            Vec(x: 0, y: -Tabletop3D.thickness, z: halfHeight + Tabletop3D.bezel + 0.012)
        }

        // Outlines (local a/r), hinge side square, outer corners round

        static func bodyOutline(halfHeight: Double, radius: Double) -> [(a: Double, r: Double)] {
            outline(halfWidth: 0.5 + Tabletop3D.bezel, length: halfHeight + Tabletop3D.bezel, radius: radius + Tabletop3D.bezel)
        }

        static func screenOutline(halfHeight: Double, radius: Double) -> [(a: Double, r: Double)] {
            outline(halfWidth: 0.5, length: halfHeight, radius: radius)
        }

        /// Counter-clockwise seen from the screen side: hinge left → far left → far right → hinge right.
        private static func outline(halfWidth w: Double, length: Double, radius: Double) -> [(a: Double, r: Double)] {
            let rad = min(radius, w, length)
            var points: [(a: Double, r: Double)] = [(-w, 0)]
            let samples = 12
            for i in 0...samples {   // far left corner: from the side to the far edge
                let t = Double.pi - Double(i) / Double(samples) * (Double.pi / 2)
                points.append((-w + rad + rad * cos(t), length - rad + rad * sin(t)))
            }
            for i in 0...samples {   // far right corner
                let t = Double.pi / 2 - Double(i) / Double(samples) * (Double.pi / 2)
                points.append((w - rad + rad * cos(t), length - rad + rad * sin(t)))
            }
            points.append((w, 0))
            return points
        }

        // Hinge roller: a cylinder along x behind the fold.

        static let rollerRadius = Tabletop3D.thickness * 0.55
        static let rollerCenter = (y: -Tabletop3D.thickness * 0.5, z: -Tabletop3D.thickness * 0.5)

        static func rollerEnd(_ x: Double) -> [Vec] {
            (0..<24).map { i in
                let t = Double(i) / 24 * 2 * Double.pi
                return Vec(x: x, y: rollerCenter.y + rollerRadius * cos(t), z: rollerCenter.z + rollerRadius * sin(t))
            }
        }

        static func rollerPoints(halfHeight: Double) -> [Vec] {
            let w = 0.5 + Tabletop3D.bezel
            return rollerEnd(-w) + rollerEnd(w)
        }
    }

    // MARK: - Drawing

    /// Draws the device with shadow. `context` is a CoreGraphics context (y up) of `canvas` size.
    static func draw(
        screenshot: CGImage, display: DisplaySpec?, params: Config.Tabletop, area: CGRect, canvas: PixelSize,
        frameColor: CGColor, context: CGContext
    ) throws {
        let size = PixelSize(width: screenshot.width, height: screenshot.height)
        guard !size.isLandscape else { throw ComposeError.tabletopNeedsPortrait(size) }
        let scene = Scene(screenshot: size, display: display, params: params, area: area)
        let painter = Painter(scene: scene, canvas: canvas, context: context, frameColor: frameColor)

        painter.drawShadows()
        painter.drawRoller()

        let splitRow = screenshot.height / 2
        let halves = [
            (scene.upper, screenshot.cropping(to: CGRect(x: 0, y: 0, width: screenshot.width, height: splitRow))),
            (scene.lower, screenshot.cropping(to: CGRect(x: 0, y: splitRow, width: screenshot.width, height: screenshot.height - splitRow))),
        ]
        // Farther panel first.
        let ordered = halves.sorted { a, b in
            scene.toCamera(a.0.point(a: 0, r: scene.halfHeight / 2)).z < scene.toCamera(b.0.point(a: 0, r: scene.halfHeight / 2)).z
        }
        for (panel, image) in ordered {
            painter.drawPanel(panel, image: image)
        }
    }

    /// The device alone, `height` pixels high, with room for its shadow on a transparent background.
    static func image(
        screenshot: CGImage, display: DisplaySpec?, params: Config.Tabletop, height: Double, frameColor: CGColor
    ) throws -> CGImage {
        let size = PixelSize(width: screenshot.width, height: screenshot.height)
        let bounds = Scene(screenshot: size, display: display, params: params,
                           area: CGRect(x: 0, y: 0, width: 1_000_000, height: height)).bounds
        let margin = (0.2 * bounds.width).rounded(.up)
        let area = CGRect(x: margin, y: margin, width: bounds.width.rounded(.up), height: bounds.height.rounded(.up))
        let canvas = PixelSize(width: Int(area.maxX + margin), height: Int(area.maxY + margin))
        guard let context = CGContext(
            data: nil, width: canvas.width, height: canvas.height, bitsPerComponent: 8, bytesPerRow: 0,
            space: Composer.colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { throw ComposeError.badColor("(cannot create a \(canvas.width)×\(canvas.height) context)") }
        try draw(screenshot: screenshot, display: display, params: params, area: area, canvas: canvas,
                 frameColor: frameColor, context: context)
        return context.makeImage()!
    }

    private struct Painter {
        let scene: Scene
        let canvas: PixelSize
        let context: CGContext
        let frameColor: CGColor
        let colorSpace = Composer.colorSpace

        var line: Double { 0.002 * Double(canvas.width) }
        /// Pixels per world unit on the canvas (roughly; for blur radii and offsets).
        var unit: Double { scene.bounds.width / 1.2 }

        func cg(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x, y: Double(canvas.height) - p.y) }
        func cgPoint(_ v: Vec) -> CGPoint { cg(scene.canvasPoint(v)) }

        func path(_ points: [Vec]) -> CGPath {
            let path = CGMutablePath()
            path.addLines(between: points.map(cgPoint))
            path.closeSubpath()
            return path
        }

        func gray(_ k: Double, alpha: Double = 1) -> CGColor {
            CGColor(colorSpace: colorSpace, components: [k, k, k * 1.03, alpha])!
        }

        // Shadows: soft contact shadow under the lower half, a lighter one cast behind the standing half.
        func drawShadows() {
            let t = Tabletop3D.thickness, w = 0.5 + Tabletop3D.bezel, h = scene.halfHeight + Tabletop3D.bezel
            let floor = -t, e = 0.015
            let contact = [Vec(x: -w - e, y: floor, z: -e), Vec(x: w + e, y: floor, z: -e),
                           Vec(x: w + e, y: floor, z: h + e), Vec(x: -w - e, y: floor, z: h + e)]
            let reach = scene.halfHeight * 0.55 * max(0.2, -cos(scene.params.hingeAngle * .pi / 180) + 0.6)
            let cast = [Vec(x: -w, y: floor, z: 0), Vec(x: w, y: floor, z: 0),
                        Vec(x: w * 1.05, y: floor, z: -reach), Vec(x: -w * 1.05, y: floor, z: -reach)]
            let away = 3 * Double(canvas.width)
            for (polygon, alpha, blur) in [(cast, 0.22, 0.09 * unit), (contact, 0.42, 0.045 * unit)] {
                context.saveGState()
                // The shape itself is drawn far off the canvas; only its blurred shadow lands here.
                context.setShadow(offset: CGSize(width: -away, height: 0), blur: blur, color: gray(0, alpha: alpha))
                let moved = CGMutablePath()
                moved.addPath(path(polygon), transform: CGAffineTransform(translationX: away, y: -0.012 * unit))
                context.addPath(moved)
                context.setFillColor(gray(0))
                context.fillPath()
                context.restoreGState()
            }
        }

        func drawRoller() {
            let w = 0.5 + Tabletop3D.bezel
            let left = Scene.rollerEnd(-w), right = Scene.rollerEnd(w)
            let hull = Tabletop3D.convexHull((left + right).map(cgPoint))
            context.setFillColor(gray(0.16))
            context.addPath(polygonPath(hull))
            context.fillPath()
            // The end that faces the camera.
            for (end, normal) in [(left, Vec(x: -1, y: 0, z: 0)), (right, Vec(x: 1, y: 0, z: 0))]
            where scene.faces(normal, at: Vec.average(end)) {
                context.setFillColor(gray(0.27))
                context.addPath(path(end))
                context.fillPath()
                context.setStrokeColor(frameColor)
                context.setLineWidth(line * 0.6)
                context.addPath(path(end))
                context.strokePath()
            }
            context.setStrokeColor(frameColor)
            context.setLineWidth(line * 0.6)
            context.addPath(polygonPath(hull))
            context.strokePath()
        }

        func drawPanel(_ panel: Panel, image: CGImage?) {
            let t = Tabletop3D.thickness
            let outline = Scene.bodyOutline(halfHeight: scene.halfHeight, radius: scene.screenRadius)
            let front = outline.map { panel.point(a: $0.a, r: $0.r) }
            let back = outline.map { panel.point(a: $0.a, r: $0.r, depth: t) }
            let center = Vec.average(front + back)
            let light = Vec(x: -0.35, y: 0.8, z: 0.5).normalized

            // Body: the visible side faces and, seen from behind, the back.
            for i in front.indices {
                let j = (i + 1) % front.count
                let quad = [front[i], back[i], back[j], front[j]]
                let mid = Vec.average(quad)
                var normal = (back[i] - front[i]).cross(front[j] - front[i]).normalized
                if normal.dot(mid - center) < 0 { normal = normal * -1 }
                guard scene.faces(normal, at: mid) else { continue }
                let shade = gray(0.10 + 0.22 * max(0, scene.directionToCamera(normal).dot(light)))
                context.setFillColor(shade)
                context.setStrokeColor(shade)   // closes hairline gaps between neighbouring faces
                context.setLineWidth(1)
                context.addPath(path(quad))
                context.drawPath(using: .fillStroke)
            }
            if scene.faces(panel.normal * -1, at: Vec.average(back)) {
                context.setFillColor(gray(0.12))
                context.addPath(path(back))
                context.fillPath()
            }

            if scene.faces(panel.normal, at: Vec.average(front)) {
                // Black glass, then the picture inside the screen outline.
                context.setFillColor(gray(0.02))
                context.addPath(path(front))
                context.fillPath()
                if let image { drawScreen(panel, image: image) }
                context.setStrokeColor(frameColor)
                context.setLineWidth(line * 0.75)
                context.addPath(path(front))
                context.strokePath()
            }

            let silhouette = Tabletop3D.convexHull((front + back).map(cgPoint))
            context.setStrokeColor(frameColor)
            context.setLineWidth(line)
            context.setLineJoin(.round)
            context.addPath(polygonPath(silhouette))
            context.strokePath()
        }

        /// The half of the screenshot in perspective, clipped to the screen with round outer corners.
        func drawScreen(_ panel: Panel, image: CGImage) {
            let h = scene.halfHeight
            // Image corners: the upper half's top row is far from the hinge, the lower half's top row at it.
            let top = panel.isUpper ? h : 0, bottom = panel.isUpper ? 0 : h
            let tl = cgPoint(panel.point(a: -0.5, r: top)), tr = cgPoint(panel.point(a: 0.5, r: top))
            let bl = cgPoint(panel.point(a: -0.5, r: bottom)), br = cgPoint(panel.point(a: 0.5, r: bottom))

            guard let filter = CIFilter(name: "CIPerspectiveTransform") else { return }
            filter.setValue(CIImage(cgImage: image), forKey: kCIInputImageKey)
            filter.setValue(CIVector(cgPoint: tl), forKey: "inputTopLeft")
            filter.setValue(CIVector(cgPoint: tr), forKey: "inputTopRight")
            filter.setValue(CIVector(cgPoint: br), forKey: "inputBottomRight")
            filter.setValue(CIVector(cgPoint: bl), forKey: "inputBottomLeft")
            guard let output = filter.outputImage else { return }
            let rect = output.extent.integral
            let ci = CIContext(options: [.workingColorSpace: colorSpace, .outputColorSpace: colorSpace])
            guard let warped = ci.createCGImage(output, from: rect) else { return }

            let screen = Scene.screenOutline(halfHeight: h, radius: scene.screenRadius).map { panel.point(a: $0.a, r: $0.r) }
            context.saveGState()
            context.addPath(path(screen))
            context.clip()
            context.interpolationQuality = .high
            context.draw(warped, in: rect)
            context.restoreGState()
        }

        func polygonPath(_ points: [CGPoint]) -> CGPath {
            let path = CGMutablePath()
            path.addLines(between: points)
            path.closeSubpath()
            return path
        }
    }

    /// Monotone chain; the outline of a convex body's projection.
    static func convexHull(_ points: [CGPoint]) -> [CGPoint] {
        let sorted = points.sorted { $0.x != $1.x ? $0.x < $1.x : $0.y < $1.y }
        guard sorted.count > 2 else { return sorted }
        func cross(_ o: CGPoint, _ a: CGPoint, _ b: CGPoint) -> Double {
            (a.x - o.x) * (b.y - o.y) - (a.y - o.y) * (b.x - o.x)
        }
        var lower: [CGPoint] = [], upper: [CGPoint] = []
        for p in sorted {
            while lower.count >= 2, cross(lower[lower.count - 2], lower[lower.count - 1], p) <= 0 { lower.removeLast() }
            lower.append(p)
        }
        for p in sorted.reversed() {
            while upper.count >= 2, cross(upper[upper.count - 2], upper[upper.count - 1], p) <= 0 { upper.removeLast() }
            upper.append(p)
        }
        return Array(lower.dropLast() + upper.dropLast())
    }
}

