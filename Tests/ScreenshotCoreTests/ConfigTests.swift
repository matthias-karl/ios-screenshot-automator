import Foundation
import Testing
@testable import ScreenshotCore

@Suite struct ConfigTests {
    func fixture() throws -> Config {
        try Config.load(from: Fixtures.url("plantner.json"))
    }

    /// Issues for the fixture after applying one mutation.
    func issues(_ mutate: (inout Config) -> Void) throws -> [ConfigIssue] {
        var config = try fixture()
        mutate(&config)
        return config.issues()
    }

    // MARK: Loading

    @Test func loadsFixtureWithDefaults() throws {
        let config = try fixture()
        #expect(config.languages == ["de-DE", "en-US"])
        #expect(config.targets[0].sizes.count == 5)
        #expect(config.style.frame == .outline)
        #expect(config.output == "screenshots")
        #expect(config.appearances == [.light])
        #expect(config.macCanvas == PixelSize(width: 2880, height: 1800))
        #expect(config.permissions == [])
        #expect(config.targets[0].landscape == [])
        #expect(config.style.frameColor == "#000000")
        #expect(config.style.caption == Config.Caption(color: "#FFFFFF", position: .top, font: nil))
        #expect(config.style.background == .gradient(["#1f881b", "#79b474"], angle: 135))
        #expect(config.issues().isEmpty)
    }

    @Test func exampleConfigLoads() throws {
        // Tests/ScreenshotCoreTests/ConfigTests.swift → repository root
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let config = try Config.load(from: root.appendingPathComponent("Example/screenshots.json"))
        #expect(config.targets[0].scheme == "Demo")
    }

    @Test func missingFileIsUnreadable() {
        let url = URL(fileURLWithPath: "/nonexistent/screenshots.json")
        #expect(throws: ConfigError.self) { try Config.load(from: url) }
    }

    @Test func malformedJSONReportsFieldPath() throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("bad-\(UUID().uuidString).json")
        try Data(#"{"version": 2, "targets": [{"platform": "iOS"}]}"#.utf8).write(to: tmp)
        defer { try? FileManager.default.removeItem(at: tmp) }
        do {
            _ = try Config.load(from: tmp)
            Issue.record("expected an error")
        } catch let ConfigError.invalid(found) {
            #expect(found.contains { $0.path.hasPrefix("targets[0]") })
        }
    }

    @Test func backgroundAndCaptionRoundTrip() throws {
        var config = try fixture()
        config.style.background = .color("#112233")
        config.style.caption = nil
        let data = try JSONEncoder().encode(config)
        let back = try JSONDecoder().decode(Config.self, from: data)
        #expect(back == config)
        #expect(back.style.caption == nil)   // null stays null, not the default caption
    }

    @Test func styleForSizeUsesOverride() throws {
        var config = try fixture()
        var watch = config.style
        watch.caption = nil
        config.sizeStyles["watch-series"] = watch
        #expect(config.style(forSize: "watch-series").caption == nil)
        #expect(config.style(forSize: "iphone-6.3") == config.style)
    }

    // MARK: Validation (one issue, exact path)

    @Test func tabletopDefaultsToTheThreeDimensionalFrame() throws {
        var config = try fixture()
        config.style.frame = .bezel
        let tabletop = config.style(forSize: "iphone-duo-tabletop")
        #expect(tabletop.frame == .tabletop3d)
        #expect(tabletop.background == config.style.background)
        // An explicit size style wins.
        var flat = config.style
        flat.frame = .outline
        config.sizeStyles["iphone-duo-tabletop"] = flat
        #expect(config.style(forSize: "iphone-duo-tabletop").frame == .outline)
    }

    @Test func tabletopSizeStyleWithoutFrameKeepsTheThreeDimensionalFrame() throws {
        func config(_ sizeStyles: String) throws -> Config {
            let json = #"{"version": 2, "project": "A.xcodeproj", "languages": ["en-US"],"#
                + #""targets": [{"platform": "iOS", "scheme": "A", "tests": "T/S", "sizes": ["iphone-6.3", "iphone-duo-tabletop"]}],"#
                + #""sizeStyles": "# + sizeStyles + "}"
            return try JSONDecoder().decode(Config.self, from: Data(json.utf8))
        }
        let withoutFrame = try config(##"{"iphone-duo-tabletop": {"background": {"color": "#112233"}}, "iphone-6.3": {"background": {"color": "#112233"}}}"##)
        #expect(withoutFrame.style(forSize: "iphone-duo-tabletop").frame == .tabletop3d)
        #expect(withoutFrame.style(forSize: "iphone-duo-tabletop").background == .color("#112233"))
        #expect(withoutFrame.style(forSize: "iphone-6.3").frame == .outline)
        #expect(withoutFrame.issues().isEmpty)
        let explicit = try config(#"{"iphone-duo-tabletop": {"frame": "outline"}}"#)
        #expect(explicit.style(forSize: "iphone-duo-tabletop").frame == .outline)
        // Written back, a style without frame stays without one.
        let back = try JSONDecoder().decode(Config.self, from: JSONEncoder().encode(withoutFrame))
        #expect(back.style(forSize: "iphone-duo-tabletop").frame == .tabletop3d)
    }

    @Test func tabletopParametersHaveDefaults() throws {
        let json = #"{"version": 2, "project": "A.xcodeproj", "languages": ["en-US"],"#
            + #""targets": [{"platform": "iOS", "scheme": "A", "tests": "T/S", "sizes": ["iphone-duo-tabletop"]}],"#
            + #""style": {"tabletop": {"yaw": 30}}}"#
        let config = try JSONDecoder().decode(Config.self, from: Data(json.utf8))
        #expect(config.style.tabletop == Config.Tabletop(hingeAngle: 105, yaw: 30, pitch: 18))
        #expect(Config.Tabletop() == Config.Tabletop(hingeAngle: 105, yaw: -28, pitch: 18))
        #expect(try fixture().style.tabletop == nil)
    }

    @Test func tabletopFrameOnlyForTheTabletopSize() throws {
        #expect(try issues { $0.style.frame = .tabletop3d }.map(\.path) == ["style.frame"])
        #expect(try issues { config in
            var style = config.style
            style.frame = .tabletop3d
            config.sizeStyles["iphone-6.3"] = style
        }.map(\.path) == ["sizeStyles.iphone-6.3.frame"])
        #expect(try issues { config in
            var style = config.style
            style.frame = .tabletop3d
            config.sizeStyles["iphone-duo-tabletop"] = style
        }.isEmpty)
    }

    @Test func tabletopParametersMustBePlausible() throws {
        #expect(try issues { $0.style.tabletop = Config.Tabletop(hingeAngle: 200, yaw: -28, pitch: 18) }.map(\.path) == ["style.tabletop.hingeAngle"])
        #expect(try issues { $0.style.tabletop = Config.Tabletop(hingeAngle: 105, yaw: 90, pitch: 18) }.map(\.path) == ["style.tabletop.yaw"])
        #expect(try issues { $0.style.tabletop = Config.Tabletop(hingeAngle: 105, yaw: -28, pitch: 0) }.map(\.path) == ["style.tabletop.pitch"])
        #expect(try issues { $0.style.tabletop = Config.Tabletop(hingeAngle: 120, yaw: 40, pitch: 30) }.isEmpty)
    }

    @Test func tabletopIsNeverLandscape() throws {
        let found = try issues { config in
            config.targets[0].sizes.append("iphone-duo-tabletop")
            config.targets[0].landscape = ["iphone-duo-tabletop"]
        }
        #expect(found.map(\.path) == ["targets[0].landscape"])
    }

    @Test func rejectsWrongVersion() throws {
        #expect(try issues { $0.version = 1 }.map(\.path) == ["version"])
    }

    @Test func requiresExactlyOneOfProjectAndWorkspace() throws {
        #expect(try issues { $0.workspace = "A.xcworkspace" }.map(\.path) == ["project"])
        #expect(try issues { $0.project = nil }.map(\.path) == ["project"])
    }

    @Test func rejectsEmptyLanguages() throws {
        // Titles would also be flagged for the removed languages; keep shots empty to isolate the check.
        #expect(try issues { $0.languages = []; $0.shots = [:] }.map(\.path) == ["languages"])
    }

    @Test func testsPathNeedsClassSeparator() throws {
        #expect(try issues { $0.targets[0].tests = "NurTarget" }.map(\.path) == ["targets[0].tests"])
    }

    @Test func landscapeMustBeListedInSizes() throws {
        #expect(try issues { $0.targets[0].landscape = ["ipad-13", "mac"] }.map(\.path) == ["targets[0].landscape"])
        #expect(try issues { $0.targets[0].landscape = ["ipad-13"] }.isEmpty)
    }

    @Test func imageFrameNeedsFrameImage() throws {
        #expect(try issues { $0.style.frame = .image }.map(\.path) == ["style.frameImage"])
        #expect(try issues { $0.style.frame = .image; $0.style.frameImage = "Frames/phone.png" }.isEmpty)
    }

    @Test func rejectsBadColor() throws {
        #expect(try issues { $0.style.background = .color("#12") }.map(\.path) == ["style.background"])
        #expect(try issues { $0.style.background = .gradient(["#000000", "red"], angle: 0) }.map(\.path) == ["style.background"])
    }

    @Test func rejectsBadShotName() throws {
        #expect(try issues { $0.shots["a b"] = Config.Shot() }.map(\.path) == ["shots.a b"])
    }

    @Test func titleKeyMustBeConfiguredLanguage() throws {
        let found = try issues { config in
            config.shots["01_Home"]?.title = ["de": "Alle Pflanzen im Blick", "en-US": "All your plants at a glance"]
        }
        #expect(found.map(\.path) == ["shots.01_Home.title.de"])
        #expect(found[0].message.contains("de-DE"))   // hints at the intended code
    }

    @Test func titleMustExistForEveryLanguage() throws {
        let found = try issues { config in
            config.shots["01_Home"]?.title = ["de-DE": "Alle Pflanzen im Blick"]
        }
        #expect(found.map(\.path) == ["shots.01_Home.title.en-US"])
    }

    // MARK: RGBA

    @Test func parsesHexColors() {
        #expect(RGBA(hex: "#1f881b") == RGBA(red: 0x1f, green: 0x88, blue: 0x1b))
        #expect(RGBA(hex: "#FFF") == RGBA(red: 255, green: 255, blue: 255))
        #expect(RGBA(hex: "#12") == nil)
        #expect(RGBA(hex: "1f881b") == nil)
        #expect(RGBA(hex: "#GGGGGG") == nil)
    }
}
