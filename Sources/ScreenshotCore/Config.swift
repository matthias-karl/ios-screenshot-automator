import Foundation
import ScreenshotProtocol

/// The contents of `screenshots.json`.
public struct Config: Codable, Equatable, Sendable {
    public var version: Int
    public var project: String?
    public var workspace: String?
    public var targets: [Target]
    public var languages: [String]
    public var appearances: [Appearance]
    public var permissions: [String]
    public var style: Style
    /// Replaces `style` completely for the given size ID.
    public var sizeStyles: [String: Style]
    public var shots: [String: Shot]
    /// Images for the product page header and the search results, by `StoreArtwork` ID.
    public var artwork: [String: Artwork]
    public var macCanvas: PixelSize
    public var output: String

    public init(
        version: Int = 2,
        project: String? = nil,
        workspace: String? = nil,
        targets: [Target],
        languages: [String],
        appearances: [Appearance] = [.light],
        permissions: [String] = [],
        style: Style = Style(),
        sizeStyles: [String: Style] = [:],
        shots: [String: Shot] = [:],
        artwork: [String: Artwork] = [:],
        macCanvas: PixelSize = PixelSize(width: 2880, height: 1800),
        output: String = "screenshots"
    ) {
        self.version = version
        self.project = project
        self.workspace = workspace
        self.targets = targets
        self.languages = languages
        self.appearances = appearances
        self.permissions = permissions
        self.style = style
        self.sizeStyles = sizeStyles
        self.shots = shots
        self.artwork = artwork
        self.macCanvas = macCanvas
        self.output = output
    }

    // MARK: Nested types

    public struct Target: Codable, Equatable, Sendable {
        public var platform: Platform
        public var scheme: String
        /// `<UITestTarget>/<TestClass>`, passed to `-only-testing:`.
        public var tests: String
        public var sizes: [String]
        /// Size IDs (subset of `sizes`) that are captured in landscape.
        public var landscape: [String]

        public init(platform: Platform, scheme: String, tests: String, sizes: [String], landscape: [String] = []) {
            self.platform = platform
            self.scheme = scheme
            self.tests = tests
            self.sizes = sizes
            self.landscape = landscape
        }

        enum CodingKeys: String, CodingKey { case platform, scheme, tests, sizes, landscape }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            platform = try c.decode(Platform.self, forKey: .platform)
            scheme = try c.decode(String.self, forKey: .scheme)
            tests = try c.decode(String.self, forKey: .tests)
            sizes = try c.decode([String].self, forKey: .sizes)
            landscape = try c.decodeIfPresent([String].self, forKey: .landscape) ?? []
        }
    }

    public struct Style: Codable, Equatable, Sendable {
        public var background: Background
        public var frame: Frame
        public var frameColor: String
        public var frameImage: String?
        public var caption: Caption?
        /// View of the `tabletop3d` frame; `nil` uses `Tabletop()`.
        public var tabletop: Tabletop?
        /// `false` when `frame` was missing in the JSON: then the size may pick its own default (the tabletop size
        /// uses `tabletop3d`). A style built in code always has an explicit frame.
        var hasExplicitFrame = true

        public static let defaultBackground = Background.gradient(["#2B2B2F", "#5A5A63"], angle: 135)

        public init(
            background: Background = Style.defaultBackground,
            frame: Frame = .outline,
            frameColor: String = "#000000",
            frameImage: String? = nil,
            caption: Caption? = Caption(),
            tabletop: Tabletop? = nil
        ) {
            self.background = background
            self.frame = frame
            self.frameColor = frameColor
            self.frameImage = frameImage
            self.caption = caption
            self.tabletop = tabletop
        }

        enum CodingKeys: String, CodingKey { case background, frame, frameColor, frameImage, caption, tabletop }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            background = try c.decodeIfPresent(Background.self, forKey: .background) ?? Style.defaultBackground
            frame = try c.decodeIfPresent(Frame.self, forKey: .frame) ?? .outline
            hasExplicitFrame = c.contains(.frame)
            frameColor = try c.decodeIfPresent(String.self, forKey: .frameColor) ?? "#000000"
            frameImage = try c.decodeIfPresent(String.self, forKey: .frameImage)
            // Absent → default caption; explicit `null` → no caption.
            if c.contains(.caption) {
                caption = try c.decodeNil(forKey: .caption) ? nil : try c.decode(Caption.self, forKey: .caption)
            } else {
                caption = Caption()
            }
            tabletop = try c.decodeIfPresent(Tabletop.self, forKey: .tabletop)
        }

        public func encode(to encoder: Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            try c.encode(background, forKey: .background)
            if hasExplicitFrame { try c.encode(frame, forKey: .frame) }
            try c.encode(frameColor, forKey: .frameColor)
            try c.encodeIfPresent(frameImage, forKey: .frameImage)
            if let caption { try c.encode(caption, forKey: .caption) } else { try c.encodeNil(forKey: .caption) }
            try c.encodeIfPresent(tabletop, forKey: .tabletop)
        }
    }

    public enum Frame: String, Codable, Sendable {
        case outline, bezel, image, none
        /// The iPhone Duo half open on the table in 3D; only for `iphone-duo-tabletop`, where it is the default.
        case tabletop3d

        /// The styles that work for every size (`tabletop3d` needs the tabletop pose).
        public static let forAllSizes: [Frame] = [.outline, .bezel, .image, .none]
    }

    /// Camera and hinge of the `tabletop3d` frame, in degrees. The defaults are the approved look.
    public struct Tabletop: Codable, Equatable, Sendable {
        /// Angle between the two halves (180 = flat).
        public var hingeAngle: Double
        /// Turn around the vertical axis; negative shows the device from the right, positive from the left.
        public var yaw: Double
        /// How far the camera looks down onto the table.
        public var pitch: Double

        public static let hingeAngleRange = 60.0...170.0
        public static let yawRange = -60.0...60.0
        public static let pitchRange = 5.0...60.0

        public init(hingeAngle: Double = 105, yaw: Double = -28, pitch: Double = 18) {
            self.hingeAngle = hingeAngle
            self.yaw = yaw
            self.pitch = pitch
        }

        enum CodingKeys: String, CodingKey { case hingeAngle, yaw, pitch }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            let defaults = Tabletop()
            hingeAngle = try c.decodeIfPresent(Double.self, forKey: .hingeAngle) ?? defaults.hingeAngle
            yaw = try c.decodeIfPresent(Double.self, forKey: .yaw) ?? defaults.yaw
            pitch = try c.decodeIfPresent(Double.self, forKey: .pitch) ?? defaults.pitch
        }
    }

    /// JSON: `{"color": "#fff"}`, `{"gradient": ["#000", "#fff"], "angle": 135}` or, in `artwork` only, `{"image": "table.png"}`.
    public enum Background: Codable, Equatable, Sendable {
        case color(String)
        case gradient([String], angle: Double)
        case image(ImagePath)

        enum CodingKeys: String, CodingKey { case color, gradient, angle, image }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            if let color = try c.decodeIfPresent(String.self, forKey: .color) {
                self = .color(color)
            } else if let stops = try c.decodeIfPresent([String].self, forKey: .gradient) {
                self = .gradient(stops, angle: try c.decodeIfPresent(Double.self, forKey: .angle) ?? 135)
            } else if let image = try c.decodeIfPresent(ImagePath.self, forKey: .image) {
                self = .image(image)
            } else {
                throw DecodingError.dataCorruptedError(
                    forKey: .color, in: c,
                    debugDescription: "expected \"color\", \"gradient\" or \"image\""
                )
            }
        }

        public func encode(to encoder: Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            switch self {
            case .color(let value):
                try c.encode(value, forKey: .color)
            case .gradient(let stops, let angle):
                try c.encode(stops, forKey: .gradient)
                try c.encode(angle, forKey: .angle)
            case .image(let image):
                try c.encode(image, forKey: .image)
            }
        }
    }

    /// An image file, relative to the folder of `screenshots.json`: `"table.png"` or one per language,
    /// `{"de-DE": "table-de.png", "en-US": "table-en.png"}`.
    public enum ImagePath: Codable, Equatable, Sendable {
        case shared(String)
        case perLanguage([String: String])

        public func path(for language: String) -> String? {
            switch self {
            case .shared(let path): return path
            case .perLanguage(let paths): return paths[language]
            }
        }

        public init(from decoder: Decoder) throws {
            let c = try decoder.singleValueContainer()
            if let path = try? c.decode(String.self) {
                self = .shared(path)
            } else if let paths = try? c.decode([String: String].self) {
                self = .perLanguage(paths)
            } else {
                throw DecodingError.dataCorruptedError(in: c, debugDescription: "expected a path or one path per language")
            }
        }

        public func encode(to encoder: Encoder) throws {
            var c = encoder.singleValueContainer()
            switch self {
            case .shared(let path): try c.encode(path)
            case .perLanguage(let paths): try c.encode(paths)
            }
        }
    }

    public struct Caption: Codable, Equatable, Sendable {
        public var color: String
        public var position: Position
        public var font: String?

        public enum Position: String, Codable, Sendable { case top, bottom }

        public init(color: String = "#FFFFFF", position: Position = .top, font: String? = nil) {
            self.color = color
            self.position = position
            self.font = font
        }

        enum CodingKeys: String, CodingKey { case color, position, font }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            color = try c.decodeIfPresent(String.self, forKey: .color) ?? "#FFFFFF"
            position = try c.decodeIfPresent(Position.self, forKey: .position) ?? .top
            font = try c.decodeIfPresent(String.self, forKey: .font)
        }
    }

    public struct Shot: Codable, Equatable, Sendable {
        public var title: [String: String]?
        public var subtitle: [String: String]?

        public init(title: [String: String]? = nil, subtitle: [String: String]? = nil) {
            self.title = title
            self.subtitle = subtitle
        }
    }

    /// Devices placed freely on one background. Each device is drawn in the style of its size.
    public struct Artwork: Codable, Equatable, Sendable {
        /// `nil` uses the background of `style`.
        public var background: Background?
        /// From back to front.
        public var devices: [Device]

        public init(background: Background? = nil, devices: [Device]) {
            self.background = background
            self.devices = devices
        }

        public struct Device: Codable, Equatable, Sendable {
            public var size: String
            public var shot: String
            /// Center of the device, as fractions of the canvas width and height. May lie outside the canvas.
            public var x: Double
            public var y: Double
            /// Height of the device, as fraction of the canvas height. More than 1 runs off the canvas.
            public var height: Double
            /// Clockwise, in degrees.
            public var angle: Double
            /// `nil` uses the frame of the size.
            public var frame: Frame?

            public static let positionRange = -1.0...2.0
            public static let heightRange = 0.05...4.0
            public static let angleRange = -180.0...180.0

            /// The frames that need nothing but the screenshot.
            public static let frames: [Frame] = [.outline, .bezel, .none]

            public init(
                size: String, shot: String, x: Double = 0.5, y: Double = 0.5, height: Double = 0.8, angle: Double = 0, frame: Frame? = nil
            ) {
                self.size = size
                self.shot = shot
                self.x = x
                self.y = y
                self.height = height
                self.angle = angle
                self.frame = frame
            }

            enum CodingKeys: String, CodingKey { case size, shot, x, y, height, angle, frame }

            public init(from decoder: Decoder) throws {
                let c = try decoder.container(keyedBy: CodingKeys.self)
                self.init(
                    size: try c.decode(String.self, forKey: .size), shot: try c.decode(String.self, forKey: .shot),
                    x: try c.decodeIfPresent(Double.self, forKey: .x) ?? 0.5,
                    y: try c.decodeIfPresent(Double.self, forKey: .y) ?? 0.5,
                    height: try c.decodeIfPresent(Double.self, forKey: .height) ?? 0.8,
                    angle: try c.decodeIfPresent(Double.self, forKey: .angle) ?? 0,
                    frame: try c.decodeIfPresent(Frame.self, forKey: .frame))
            }
        }
    }

    // MARK: Decoding with defaults

    enum CodingKeys: String, CodingKey {
        case version, project, workspace, targets, languages, appearances, permissions
        case style, sizeStyles, shots, artwork, macCanvas, output
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try c.decode(Int.self, forKey: .version)
        project = try c.decodeIfPresent(String.self, forKey: .project)
        workspace = try c.decodeIfPresent(String.self, forKey: .workspace)
        targets = try c.decode([Target].self, forKey: .targets)
        languages = try c.decode([String].self, forKey: .languages)
        appearances = try c.decodeIfPresent([Appearance].self, forKey: .appearances) ?? [.light]
        permissions = try c.decodeIfPresent([String].self, forKey: .permissions) ?? []
        style = try c.decodeIfPresent(Style.self, forKey: .style) ?? Style()
        sizeStyles = try c.decodeIfPresent([String: Style].self, forKey: .sizeStyles) ?? [:]
        shots = try c.decodeIfPresent([String: Shot].self, forKey: .shots) ?? [:]
        artwork = try c.decodeIfPresent([String: Artwork].self, forKey: .artwork) ?? [:]
        macCanvas = try c.decodeIfPresent(PixelSize.self, forKey: .macCanvas) ?? PixelSize(width: 2880, height: 1800)
        output = try c.decodeIfPresent(String.self, forKey: .output) ?? "screenshots"
    }

    // MARK: Loading

    public static func load(from url: URL) throws -> Config {
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            throw ConfigError.unreadable("\(url.path): \(error.localizedDescription)")
        }
        let config: Config
        do {
            config = try JSONDecoder().decode(Config.self, from: data)
        } catch let error as DecodingError {
            throw ConfigError.invalid([ConfigIssue(error)])
        } catch {
            throw ConfigError.unreadable("\(url.path): \(error.localizedDescription)")
        }
        let found = config.issues()
        guard found.isEmpty else { throw ConfigError.invalid(found) }
        return config
    }

    /// The style of one size: its `sizeStyles` entry, else `style`. The tabletop size defaults to the 3D frame
    /// unless its own `sizeStyles` entry names a frame.
    public func style(forSize id: String) -> Style {
        var result = sizeStyles[id] ?? style
        if StoreSizes.size(id: id)?.pose == .tabletop, sizeStyles[id]?.hasExplicitFrame != true {
            result.frame = .tabletop3d
        }
        return result
    }

    // MARK: Validation

    public func issues() -> [ConfigIssue] {
        var found: [ConfigIssue] = []
        func add(_ path: String, _ message: String) { found.append(ConfigIssue(path: path, message: message)) }

        if version != 2 { add("version", "must be 2 (found \(version))") }

        switch (project, workspace) {
        case (nil, nil): add("project", "set exactly one of \"project\" or \"workspace\"")
        case (.some, .some): add("project", "\"project\" and \"workspace\" are both set; keep only one")
        default: break
        }

        if languages.isEmpty { add("languages", "list at least one language, for example [\"en-US\"]") }
        if appearances.isEmpty { add("appearances", "list at least one of \"light\", \"dark\"") }
        if targets.isEmpty { add("targets", "list at least one target") }

        for (index, target) in targets.enumerated() {
            let base = "targets[\(index)]"
            if target.tests.split(separator: "/").count != 2 || target.tests.hasPrefix("/") || target.tests.hasSuffix("/") {
                add("\(base).tests", "expected \"<UITestTarget>/<TestClass>\", found \"\(target.tests)\"")
            }
            if target.sizes.isEmpty { add("\(base).sizes", "list at least one size ID") }
            let stray = target.landscape.filter { !target.sizes.contains($0) }
            if !stray.isEmpty {
                add("\(base).landscape", "\(stray.joined(separator: ", ")) not listed in \"sizes\"")
            }
            let portrait = target.landscape.filter { StoreSizes.size(id: $0)?.portraitOnly == true }
            if !portrait.isEmpty {
                add("\(base).landscape", "\(portrait.joined(separator: ", ")) is always portrait")
            }
        }

        checkStyle(style, path: "style", add: add)
        if style.frame == .tabletop3d {
            add("style.frame", "\"tabletop3d\" only works for iphone-duo-tabletop, where it is the default")
        }
        for id in sizeStyles.keys.sorted() {
            checkStyle(sizeStyles[id]!, path: "sizeStyles.\(id)", add: add)
            if sizeStyles[id]!.frame == .tabletop3d, StoreSizes.size(id: id)?.pose != .tabletop {
                add("sizeStyles.\(id).frame", "\"tabletop3d\" only works for iphone-duo-tabletop")
            }
        }

        for name in shots.keys.sorted() {
            let shot = shots[name]!
            let base = "shots.\(name)"
            if !ShotProtocol.isValidShotName(name) {
                add(base, "shot names may only contain letters, digits, \"_\" and \"-\"")
            }
            checkTexts(shot.title, field: "title", base: base, add: add)
            checkTexts(shot.subtitle, field: "subtitle", base: base, add: add)
        }

        let configured = Set(targets.flatMap(\.sizes))
        for id in artwork.keys.sorted() {
            checkArtwork(artwork[id]!, id: id, sizes: configured, add: add)
        }
        return found
    }

    private func checkArtwork(_ artwork: Artwork, id: String, sizes: Set<String>, add: (String, String) -> Void) {
        let base = "artwork.\(id)"
        if StoreArtwork.artwork(id: id) == nil {
            add(base, "unknown artwork; use \(StoreArtwork.all.map { "\"\($0.id)\"" }.joined(separator: " or "))")
        }
        if let background = artwork.background {
            checkBackground(background, path: "\(base).background", add: add)
            if case .image(.perLanguage(let paths)) = background {
                checkTexts(paths, field: "image", base: "\(base).background", add: add)
            }
        }
        if artwork.devices.isEmpty { add("\(base).devices", "list at least one device") }
        for (index, device) in artwork.devices.enumerated() {
            let path = "\(base).devices[\(index)]"
            if !sizes.contains(device.size) { add("\(path).size", "\"\(device.size)\" is not in the \"sizes\" of any target") }
            if !ShotProtocol.isValidShotName(device.shot) {
                add("\(path).shot", "shot names may only contain letters, digits, \"_\" and \"-\"")
            }
            if let frame = device.frame, !Artwork.Device.frames.contains(frame) {
                add("\(path).frame", "use \(Artwork.Device.frames.map { "\"\($0.rawValue)\"" }.joined(separator: ", ")) here, or set the frame in \"sizeStyles\"")
            }
            let checks: [(String, Double, ClosedRange<Double>)] = [
                ("x", device.x, Artwork.Device.positionRange),
                ("y", device.y, Artwork.Device.positionRange),
                ("height", device.height, Artwork.Device.heightRange),
                ("angle", device.angle, Artwork.Device.angleRange),
            ]
            for (key, value, range) in checks where !range.contains(value) {
                add("\(path).\(key)", "\(value.formatted()) is outside \(range.lowerBound.formatted())…\(range.upperBound.formatted())")
            }
        }
    }

    private func checkBackground(_ background: Background, path: String, add: (String, String) -> Void) {
        switch background {
        case .color(let value):
            if RGBA(hex: value) == nil { add(path, "\"\(value)\" is not a color like #RRGGBB") }
        case .gradient(let stops, _):
            if stops.count < 2 { add(path, "a gradient needs at least two colors") }
            for value in stops where RGBA(hex: value) == nil {
                add(path, "\"\(value)\" is not a color like #RRGGBB")
            }
        case .image: break   // the file is read when composing
        }
    }

    private func checkStyle(_ style: Style, path: String, add: (String, String) -> Void) {
        checkBackground(style.background, path: "\(path).background", add: add)
        if case .image = style.background { add("\(path).background", "an image only works as background of \"artwork\"") }
        if RGBA(hex: style.frameColor) == nil {
            add("\(path).frameColor", "\"\(style.frameColor)\" is not a color like #RRGGBB")
        }
        if style.frame == .image, style.frameImage == nil {
            add("\(path).frameImage", "frame \"image\" needs a \"frameImage\" path")
        }
        if let caption = style.caption, RGBA(hex: caption.color) == nil {
            add("\(path).caption.color", "\"\(caption.color)\" is not a color like #RRGGBB")
        }
        if let tabletop = style.tabletop {
            let checks: [(String, Double, ClosedRange<Double>)] = [
                ("hingeAngle", tabletop.hingeAngle, Tabletop.hingeAngleRange),
                ("yaw", tabletop.yaw, Tabletop.yawRange),
                ("pitch", tabletop.pitch, Tabletop.pitchRange),
            ]
            for (key, value, range) in checks where !range.contains(value) {
                add("\(path).tabletop.\(key)", "\(value.formatted()) is outside \(range.lowerBound.formatted())…\(range.upperBound.formatted()) degrees")
            }
        }
    }

    /// Every key must be a configured language; once a text exists, every language needs one.
    private func checkTexts(_ texts: [String: String]?, field: String, base: String, add: (String, String) -> Void) {
        guard let texts else { return }
        var explained = Set<String>()   // languages already covered by a "did you mean" message
        for key in texts.keys.sorted() where !languages.contains(key) {
            if let match = languages.first(where: { LocaleCode.split($0).language == key }) {
                add("\(base).\(field).\(key)", "\"\(key)\" is not in \"languages\"; use \"\(match)\"")
                explained.insert(match)
            } else {
                add("\(base).\(field).\(key)", "\"\(key)\" is not in \"languages\" (\(languages.joined(separator: ", ")))")
            }
        }
        for language in languages where texts[language] == nil && !explained.contains(language) {
            add("\(base).\(field).\(language)", "missing \(field) for \"\(language)\"")
        }
    }
}

public struct ConfigIssue: Equatable, Sendable, CustomStringConvertible {
    public var path: String
    public var message: String

    public init(path: String, message: String) {
        self.path = path
        self.message = message
    }

    public var description: String { "\(path): \(message)" }

    init(_ error: DecodingError) {
        func render(_ path: [CodingKey]) -> String {
            var result = ""
            for key in path {
                if let index = key.intValue { result += "[\(index)]" } else {
                    result += result.isEmpty ? key.stringValue : ".\(key.stringValue)"
                }
            }
            return result.isEmpty ? "(root)" : result
        }
        switch error {
        case .keyNotFound(let key, let context):
            self.init(path: render(context.codingPath + [key]), message: "missing required field")
        case .typeMismatch(_, let context), .valueNotFound(_, let context), .dataCorrupted(let context):
            self.init(path: render(context.codingPath), message: context.debugDescription)
        @unknown default:
            self.init(path: "(root)", message: error.localizedDescription)
        }
    }
}

public enum ConfigError: Error, Equatable, CustomStringConvertible {
    case unreadable(String)
    case invalid([ConfigIssue])

    public var description: String {
        switch self {
        case .unreadable(let message): return message
        case .invalid(let issues): return issues.map(\.description).joined(separator: "\n")
        }
    }
}

public struct RGBA: Equatable, Sendable {
    public var red: UInt8, green: UInt8, blue: UInt8, alpha: UInt8

    public init(red: UInt8, green: UInt8, blue: UInt8, alpha: UInt8 = 255) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }

    /// Accepts `#RGB` and `#RRGGBB`.
    public init?(hex: String) {
        guard hex.hasPrefix("#") else { return nil }
        var digits = Array(hex.dropFirst())
        guard digits.count == 3 || digits.count == 6 else { return nil }
        if digits.count == 3 { digits = digits.flatMap { [$0, $0] } }
        guard let value = UInt32(String(digits), radix: 16), digits.allSatisfy(\.isHexDigit) else { return nil }
        self.init(red: UInt8(value >> 16 & 0xFF), green: UInt8(value >> 8 & 0xFF), blue: UInt8(value & 0xFF))
    }
}
