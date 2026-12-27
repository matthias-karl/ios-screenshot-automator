import CoreGraphics
import Foundation
import ImageIO
import Testing
@testable import ScreenshotCore

@Suite struct PipelineTests {
    // MARK: Project fixture

    struct Project {
        var dir: URL
        var configURL: URL { dir.appendingPathComponent("screenshots.json") }
        var raw: URL { dir.appendingPathComponent("screenshots/raw") }
        var final: URL { dir.appendingPathComponent("screenshots/final") }
        var artwork: URL { dir.appendingPathComponent("screenshots/artwork") }
    }

    static func exportSize(for slug: String) -> PixelSize {
        if slug.hasPrefix("ipad-13") { return PixelSize(width: 2064, height: 2752) }
        // XCUIScreen derives pixels from fractional points (668.67 pt × 3) and truncates: one pixel short.
        if slug.hasPrefix("iphone-duo-inner") { return PixelSize(width: 2852, height: 2006) }
        if slug.hasPrefix("iphone-duo-tabletop") { return PixelSize(width: 2006, height: 2852) }
        if slug.hasPrefix("iphone-duo-outer") { return PixelSize(width: 1398, height: 2034) }
        return PixelSize(width: 1206, height: 2622)
    }

    func makeProject(
        sizes: [String] = ["iphone-6.3"], languages: [String] = ["de-DE", "en-US"],
        shotNames: [String] = ["01_Home", "02_Items"], extraTitles: [String] = [], landscape: [String] = [],
        artwork: [String: [(size: String, shot: String)]] = [:], artworkImages: [String: String]? = nil
    ) throws -> Project {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("pipeline-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let titles = Dictionary(uniqueKeysWithValues: (shotNames + extraTitles).map { name in
            (name, ["title": Dictionary(uniqueKeysWithValues: languages.map { ($0, "Title \(name) \($0)") })])
        })
        let json: [String: Any] = [
            "version": 2, "project": "Demo.xcodeproj",
            "targets": [["platform": "iOS", "scheme": "Demo", "tests": "DemoUITests/Screenshots", "sizes": sizes, "landscape": landscape]],
            "languages": languages, "shots": titles,
            "artwork": artwork.mapValues { devices in
                var entry: [String: Any] = ["devices": devices.map { ["size": $0.size, "shot": $0.shot] }]
                if let artworkImages { entry["background"] = ["image": artworkImages] }
                return entry
            },
        ]
        try JSONSerialization.data(withJSONObject: json).write(to: dir.appendingPathComponent("screenshots.json"))
        return Project(dir: dir)
    }

    /// A `FakeRunner` whose `xcresulttool` writes real PNGs named by the run's `.xcresult` file name.
    func makeShell(shotNames: [String] = ["01_Home", "02_Items"], failingLanguage: String? = nil, emptyExportPrefix: String? = nil) -> FakeRunner {
        let fake = FakeRunner()
        fake.stub(prefix: ["xcrun", "xcresulttool", "export", "attachments"]) { argv in
            let path = argv[argv.index(after: argv.firstIndex(of: "--path")!)]
            let slug = URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent
            let out = URL(fileURLWithPath: argv[argv.index(after: argv.firstIndex(of: "--output-path")!)])
            try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
            var attachments: [[String: Any]] = []
            let names = emptyExportPrefix.map { slug.hasPrefix($0) } == true ? [] : shotNames
            for (index, name) in names.enumerated() {
                try Composer.writePNG(TestImage.opaque(Self.exportSize(for: slug), .pRed), to: out.appendingPathComponent("f\(index).png"))
                attachments.append(["exportedFileName": "f\(index).png", "suggestedHumanReadableName": "sa2v2__\(name)_0_AAAAAAAA-0000-0000-0000-00000000000\(index).png"])
            }
            try JSONSerialization.data(withJSONObject: [["testIdentifier": "T", "attachments": attachments]])
                .write(to: out.appendingPathComponent("manifest.json"))
            return .ok()
        }
        if let failingLanguage {
            fake.stub(prefix: ["xcodebuild", "test-without-building"]) { argv in
                let language = argv[argv.index(after: argv.firstIndex(of: "-testLanguage")!)]
                return language == failingLanguage ? .failure(65, stderr: "Test Case failed") : .ok()
            }
        }
        return fake
    }

    func pipeline(_ project: Project, shell: FakeRunner, ipad13: Bool = true,
                  poseChange: (@Sendable (String) -> Bool)? = nil) -> Pipeline {
        let catalog = PlannerTests.catalog(ipad13: ipad13)
        return Pipeline(configURL: project.configURL, shell: shell, log: { _ in }, poseChange: poseChange, catalogLoader: { catalog })
    }

    /// Records the pose prompts and how many test runs had happened when each one came.
    final class PosePrompts: @unchecked Sendable {
        private let lock = NSLock()
        private var entries: [(message: String, testRunsBefore: Int)] = []
        var all: [(message: String, testRunsBefore: Int)] { lock.withLock { entries } }
        func record(_ message: String, _ shell: FakeRunner) {
            let count = shell.calls.filter { $0.starts(with: ["xcodebuild", "test-without-building"]) }.count
            lock.withLock { entries.append((message, count)) }
        }
    }

    static let duoPoses = ["iphone-6.3", "iphone-duo-inner", "iphone-duo-tabletop"]

    func pixelSize(_ url: URL) throws -> PixelSize {
        let source = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
        let props = try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
        return PixelSize(width: props[kCGImagePropertyPixelWidth] as! Int, height: props[kCGImagePropertyPixelHeight] as! Int)
    }

    // MARK: run

    @Test func runProducesFinalImagesInExactStoreSize() throws {
        let project = try makeProject()
        let result = try pipeline(project, shell: makeShell()).run(filter: RunFilter())
        #expect(result.succeeded, "\(result.failures) \(result.issues)")
        let file = project.final.appendingPathComponent("de-DE/iphone-6.3_01_Home.png")
        #expect(try pixelSize(file) == PixelSize(width: 1206, height: 2622))
        #expect(result.finalFiles.count == 4)
        #expect(FileManager.default.fileExists(atPath: project.dir.appendingPathComponent("screenshots/index.html").path))
        #expect(FileManager.default.fileExists(atPath: project.raw.appendingPathComponent("iphone-6.3/de-DE-light/01_Home.png").path))
    }

    @Test func buildsEachTargetOnce() throws {
        let project = try makeProject(sizes: ["iphone-6.3", "ipad-13"])
        let shell = makeShell()
        _ = try pipeline(project, shell: shell).run(filter: RunFilter())
        #expect(shell.calls.filter { $0.starts(with: ["xcodebuild", "build-for-testing"]) }.count == 1)
        #expect(shell.calls.filter { $0.starts(with: ["xcodebuild", "test-without-building"]) }.count == 4)
    }

    @Test func failingTestStillYieldsItsScreenshots() throws {
        // Every test method is its own run: when one fails, the images of the others must still appear.
        let project = try makeProject()
        let result = try pipeline(project, shell: makeShell(failingLanguage: "de")).run(filter: RunFilter())
        #expect(!result.succeeded)
        #expect(result.failures.contains { $0.contains("iphone-6.3_de-DE_light") })
        #expect(FileManager.default.fileExists(atPath: project.final.appendingPathComponent("en-US/iphone-6.3_01_Home.png").path))
        #expect(FileManager.default.fileExists(atPath: project.final.appendingPathComponent("de-DE/iphone-6.3_01_Home.png").path))
    }

    @Test func runWithoutAnyExportedImageLeavesNoStaleImages() throws {
        let project = try makeProject()
        _ = try pipeline(project, shell: makeShell()).run(filter: RunFilter())
        #expect(FileManager.default.fileExists(atPath: project.final.appendingPathComponent("de-DE/iphone-6.3_01_Home.png").path))
        let again = try pipeline(project, shell: makeShell(failingLanguage: "de", emptyExportPrefix: "iphone-6.3_de")).run(filter: RunFilter())
        #expect(!again.succeeded)
        #expect(!FileManager.default.fileExists(atPath: project.final.appendingPathComponent("de-DE/iphone-6.3_01_Home.png").path))
        #expect(!FileManager.default.fileExists(atPath: project.raw.appendingPathComponent("iphone-6.3/de-DE-light/01_Home.png").path))
    }

    @Test func buildFailureFailsEveryRunOfTheTarget() throws {
        let project = try makeProject()
        let shell = makeShell()
        shell.stub(prefix: ["xcodebuild", "build-for-testing"], result: .failure(65, stderr: "error: no such scheme"))
        let result = try pipeline(project, shell: shell).run(filter: RunFilter())
        #expect(!result.succeeded)
        #expect(result.failures.contains { $0.contains("no such scheme") })
        #expect(!shell.calls.contains { $0.starts(with: ["xcodebuild", "test-without-building"]) })
    }

    @Test func filterThatMatchesNothingFails() throws {
        let project = try makeProject()
        var filter = RunFilter()
        filter.sizes = ["ipad-13"]
        let result = try pipeline(project, shell: makeShell()).run(filter: filter)
        #expect(!result.succeeded)
        #expect(result.failures.contains { $0.contains("matches no") })
    }

    @Test func filteredRunOnlyValidatesItsScope() throws {
        let project = try makeProject(sizes: ["iphone-6.3", "ipad-13"])
        var filter = RunFilter()
        filter.sizes = ["iphone-6.3"]
        let result = try pipeline(project, shell: makeShell()).run(filter: filter)
        #expect(result.succeeded, "\(result.failures) \(result.issues)")
    }

    @Test func rawImageOneTruncatedPixelShortIsAccepted() throws {
        let project = try makeProject(sizes: ["iphone-6.3", "iphone-duo-inner"], languages: ["en-US"], shotNames: ["01_Home"], landscape: ["iphone-duo-inner"])
        var filter = RunFilter()
        filter.sizes = ["iphone-duo-inner"]
        let result = try pipeline(project, shell: makeShell(shotNames: ["01_Home"])).run(filter: filter)
        #expect(result.succeeded, "\(result.failures) \(result.issues)")
        #expect(try pixelSize(project.final.appendingPathComponent("en-US/iphone-duo-inner_01_Home.png")) == PixelSize(width: 2853, height: 2007))
    }

    // MARK: Duo poses

    @Test func twoDuoPosesWithoutTerminalStopBeforeAnyCapture() throws {
        let project = try makeProject(sizes: Self.duoPoses, languages: ["en-US"], shotNames: ["01_Home"], landscape: ["iphone-duo-inner"])
        let shell = makeShell(shotNames: ["01_Home"])
        let result = try pipeline(project, shell: shell).run(filter: RunFilter())
        #expect(!result.succeeded)
        #expect(result.failures.count == 1)
        #expect(result.failures.first?.contains("--size iphone-duo-inner") == true)
        #expect(result.failures.first?.contains("--size iphone-duo-tabletop") == true)
        #expect(!shell.calls.contains { $0.starts(with: ["xcodebuild", "build-for-testing"]) || $0.starts(with: ["xcodebuild", "test-without-building"]) })
    }

    @Test func outerDisplayNeedsTheDuoClosedAgain() throws {
        // The reference example: outer and tabletop in one run. The outer display stays dark while the Duo is open.
        let project = try makeProject(sizes: ["iphone-6.3", "iphone-duo-tabletop", "iphone-duo-outer"], languages: ["en-US"], shotNames: ["01_Home"])
        let shell = makeShell(shotNames: ["01_Home"])
        let prompts = PosePrompts()
        let result = try pipeline(project, shell: shell, poseChange: { prompts.record($0, shell); return true }).run(filter: RunFilter())
        #expect(result.succeeded, "\(result.failures) \(result.issues)")
        #expect(prompts.all.count == 1)
        #expect(prompts.all.first?.message.contains("Close the iPhone Duo") == true)
        #expect(prompts.all.first?.testRunsBefore == 2)

        let noTerminal = try pipeline(project, shell: makeShell(shotNames: ["01_Home"])).run(filter: RunFilter())
        #expect(noTerminal.failures.first?.contains("closed for iphone-duo-outer") == true)
    }

    @Test func twoDuoPosesWaitForTheTabletopOnce() throws {
        let project = try makeProject(sizes: Self.duoPoses, languages: ["en-US"], shotNames: ["01_Home"], landscape: ["iphone-duo-inner"])
        let shell = makeShell(shotNames: ["01_Home"])
        let prompts = PosePrompts()
        let result = try pipeline(project, shell: shell, poseChange: { prompts.record($0, shell); return true }).run(filter: RunFilter())
        #expect(result.succeeded, "\(result.failures) \(result.issues)")
        #expect(prompts.all.count == 1)
        // iphone-6.3 and iphone-duo-inner were captured, iphone-duo-tabletop not yet.
        #expect(prompts.all.first?.testRunsBefore == 2)
        #expect(prompts.all.first?.message.contains("tabletop") == true)
        #expect(prompts.all.first?.message.contains("DeviceHub") == true)
    }

    @Test func cancelledPoseChangeSkipsOnlyTheTabletopRuns() throws {
        let project = try makeProject(sizes: Self.duoPoses, languages: ["en-US"], shotNames: ["01_Home"], landscape: ["iphone-duo-inner"])
        let shell = makeShell(shotNames: ["01_Home"])
        let result = try pipeline(project, shell: shell, poseChange: { _ in false }).run(filter: RunFilter())
        #expect(!result.succeeded)
        #expect(result.failures.contains { $0.hasPrefix("iphone-duo-tabletop_en-US_light:") })
        #expect(shell.calls.filter { $0.starts(with: ["xcodebuild", "test-without-building"]) }.count == 2)
        #expect(FileManager.default.fileExists(atPath: project.final.appendingPathComponent("en-US/iphone-duo-inner_01_Home.png").path))
    }

    @Test func afterACancelledPoseChangeRunsInTheCurrentPoseStillRun() throws {
        // Target "Demo" ends with the tabletop (the change is cancelled); target "Other" needs the Duo flat again,
        // which it still is.
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("pipeline-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let json: [String: Any] = [
            "version": 2, "project": "Demo.xcodeproj", "languages": ["en-US"],
            "targets": [
                ["platform": "iOS", "scheme": "Demo", "tests": "DemoUITests/Screenshots",
                 "sizes": ["iphone-6.3", "iphone-duo-inner", "iphone-duo-tabletop"], "landscape": ["iphone-duo-inner"]],
                ["platform": "iOS", "scheme": "Other", "tests": "OtherUITests/Screenshots",
                 "sizes": ["iphone-6.3", "iphone-duo-inner"], "landscape": ["iphone-duo-inner"]],
            ],
        ]
        try JSONSerialization.data(withJSONObject: json).write(to: dir.appendingPathComponent("screenshots.json"))
        let shell = makeShell(shotNames: ["01_Home"])
        let result = try pipeline(Project(dir: dir), shell: shell, poseChange: { _ in false }).run(filter: RunFilter())
        let otherTests = shell.calls.filter { $0.starts(with: ["xcodebuild", "test-without-building"]) && $0.contains("Other") }
        #expect(otherTests.count == 2)
        #expect(result.failures.filter { $0.contains("skipped") } == ["iphone-duo-tabletop_en-US_light: skipped, the iPhone Duo was not in tabletop pose."])
    }

    @Test func onePoseNeedsNoPrompt() throws {
        let project = try makeProject(sizes: ["iphone-6.3", "iphone-duo-tabletop"], languages: ["en-US"], shotNames: ["01_Home"])
        let shell = makeShell(shotNames: ["01_Home"])
        let prompts = PosePrompts()
        let result = try pipeline(project, shell: shell, poseChange: { prompts.record($0, shell); return true }).run(filter: RunFilter())
        #expect(result.succeeded, "\(result.failures) \(result.issues)")
        #expect(prompts.all.isEmpty)
        #expect(try pixelSize(project.final.appendingPathComponent("en-US/iphone-duo-tabletop_01_Home.png")) == PixelSize(width: 2007, height: 2853))
    }

    /// A shell with an Xcode whose tests fold the Duo themselves.
    func makeFoldingShell() -> FakeRunner {
        let shell = makeShell(shotNames: ["01_Home"])
        shell.stub(prefix: ["xcodebuild", "-version"], result: .ok("Xcode 27.3\nBuild version 27C47\n"))
        return shell
    }

    @Test func everyDuoPoseRunsWithoutAHumanSinceXcode273() throws {
        let project = try makeProject(sizes: ["iphone-6.3", "iphone-duo-inner", "iphone-duo-tabletop", "iphone-duo-outer"], languages: ["en-US"],
                                      shotNames: ["01_Home"], landscape: ["iphone-duo-inner"])
        let noTerminal = try pipeline(project, shell: makeFoldingShell()).run(filter: RunFilter())
        #expect(noTerminal.succeeded, "\(noTerminal.failures) \(noTerminal.issues)")
        #expect(noTerminal.finalFiles.count == 4)

        let shell = makeFoldingShell()
        let prompts = PosePrompts()
        let inTerminal = try pipeline(project, shell: shell, poseChange: { prompts.record($0, shell); return true }).run(filter: RunFilter())
        #expect(inTerminal.succeeded, "\(inTerminal.failures) \(inTerminal.issues)")
        #expect(prompts.all.isEmpty)
    }

    @Test func olderXcodeStillNeedsAHumanForBothDisplays() throws {
        let project = try makeProject(sizes: ["iphone-6.3", "iphone-duo-inner", "iphone-duo-outer"], languages: ["en-US"],
                                      shotNames: ["01_Home"], landscape: ["iphone-duo-inner"])
        let shell = makeShell(shotNames: ["01_Home"])
        shell.stub(prefix: ["xcodebuild", "-version"], result: .ok("Xcode 27.2\nBuild version 27B52\n"))
        let result = try pipeline(project, shell: shell).run(filter: RunFilter())
        #expect(result.failures.first?.contains("in 2 poses") == true)
    }

    static func captureRun(_ id: String, display: String = "primary", landscape: Bool = false) -> CaptureRun {
        let size = StoreSizes.size(id: id)!
        let pixels = size.platform == .tvOS ? size.pixelSizes[0].swapped : size.pixelSizes[0]
        return CaptureRun(
            target: .init(platform: size.platform, scheme: "Demo", tests: "DemoUITests/Screenshots", sizes: [id]),
            size: size, simulator: nil, display: DisplaySpec(name: display, pixelSize: pixels, scale: 3, cornerRadii: .zero),
            deviceTypeName: "Device", hasDynamicIsland: false, language: "en-US", appearance: .light, landscape: landscape)
    }

    @Test func rawImageInTheWrongOrientationIsRejected() throws {
        // A booted simulator left in landscape must not slip landscape images into a portrait size, and the other way round.
        let portrait = try #require(Pipeline.rawSizeProblem(PixelSize(width: 2622, height: 1206), run: Self.captureRun("iphone-6.3")))
        #expect(portrait.contains("landscape"))
        #expect(Pipeline.rawSizeProblem(PixelSize(width: 1206, height: 2622), run: Self.captureRun("iphone-6.3")) == nil)
        #expect(Pipeline.rawSizeProblem(PixelSize(width: 2064, height: 2752), run: Self.captureRun("ipad-13", landscape: true)) != nil)
        #expect(Pipeline.rawSizeProblem(PixelSize(width: 2752, height: 2064), run: Self.captureRun("ipad-13", landscape: true)) == nil)
        #expect(Pipeline.rawSizeProblem(PixelSize(width: 1920, height: 1080), run: Self.captureRun("appletv", landscape: true)) == nil)
        // The Duo opened flat shows its inner display in landscape by itself.
        #expect(Pipeline.rawSizeProblem(PixelSize(width: 2852, height: 2006), run: Self.captureRun("iphone-duo-inner", display: "primary-1")) == nil)
    }

    @Test func tabletopRawImageMustBePortrait() throws {
        let size = try #require(StoreSizes.size(id: "iphone-duo-tabletop"))
        let inner = DisplaySpec(name: "primary-1", pixelSize: PixelSize(width: 2007, height: 2853), scale: 3, cornerRadii: .zero)
        let run = CaptureRun(
            target: .init(platform: .iOS, scheme: "Demo", tests: "DemoUITests/Screenshots", sizes: [size.id]),
            size: size, simulator: nil, display: inner, deviceTypeName: "iPhone Duo", hasDynamicIsland: false,
            language: "en-US", appearance: .light, landscape: false)
        // Opened flat instead of tabletop: the inner display shows landscape.
        let problem = try #require(Pipeline.rawSizeProblem(PixelSize(width: 2852, height: 2006), run: run))
        #expect(problem.contains("tabletop"))
        #expect(Pipeline.rawSizeProblem(PixelSize(width: 2006, height: 2852), run: run) == nil)
        #expect(Pipeline.canvas(for: run, config: Config(targets: [run.target], languages: ["en-US"])) == PixelSize(width: 2007, height: 2853))
    }

    // MARK: compose

    @Test func composeRemovesFinalImagesWhoseRawImageIsGone() throws {
        let project = try makeProject()
        let pipeline = pipeline(project, shell: makeShell())
        _ = try pipeline.run(filter: RunFilter())
        let stale = project.final.appendingPathComponent("de-DE/iphone-6.3_02_Items.png")
        #expect(FileManager.default.fileExists(atPath: stale.path))
        try FileManager.default.removeItem(at: project.raw.appendingPathComponent("iphone-6.3/de-DE-light/02_Items.png"))
        _ = try pipeline.compose(filter: RunFilter())
        #expect(!FileManager.default.fileExists(atPath: stale.path))
    }

    @Test func composeWithoutRawImagesFails() throws {
        let project = try makeProject()
        let result = try pipeline(project, shell: makeShell()).compose(filter: RunFilter())
        #expect(!result.succeeded)
        #expect(result.failures.contains { $0.contains("no raw images") })
    }

    @Test func rawImageOfWrongSizeIsRejected() throws {
        let project = try makeProject(languages: ["en-US"], shotNames: ["01_Home"])
        let dir = project.raw.appendingPathComponent("iphone-6.3/en-US-light")
        try Composer.writePNG(TestImage.opaque(PixelSize(width: 500, height: 500), .pRed), to: dir.appendingPathComponent("01_Home.png"))
        let result = try pipeline(project, shell: makeShell()).compose(filter: RunFilter())
        #expect(!result.succeeded)
        #expect(result.failures.contains { $0.contains("500×500") })
    }

    @Test func titleForUnknownShotIsAnErrorInRunAndCompose() throws {
        let project = try makeProject(extraTitles: ["99_Missing"])
        let pipeline = pipeline(project, shell: makeShell())
        let run = try pipeline.run(filter: RunFilter())
        #expect(!run.succeeded)
        #expect(run.failures.contains { $0.contains("99_Missing") })
        let compose = try pipeline.compose(filter: RunFilter())
        #expect(compose.failures.contains { $0.contains("99_Missing") })
    }

    @Test func titleOfAShotOfAnotherSizeIsNoOrphanInAFilteredRun() throws {
        // The tabletop size has a screen of its own; a run of only that size must not flag the other titles.
        let project = try makeProject(sizes: ["iphone-6.3", "iphone-duo-tabletop"], languages: ["en-US"],
                                      shotNames: ["01_Home", "05_Tabletop"])
        var phone = RunFilter()
        phone.sizes = ["iphone-6.3"]
        #expect(try pipeline(project, shell: makeShell(shotNames: ["01_Home"])).run(filter: phone).failures.isEmpty)
        var tabletop = RunFilter()
        tabletop.sizes = ["iphone-duo-tabletop"]
        let result = try pipeline(project, shell: makeShell(shotNames: ["05_Tabletop"])).run(filter: tabletop)
        #expect(result.succeeded, "\(result.failures) \(result.issues)")
    }

    // MARK: artwork

    @Test func artworkIsWrittenForEveryLanguageInExactStoreSize() throws {
        let project = try makeProject(sizes: ["iphone-6.3", "ipad-13"], artwork: [
            "header": [("ipad-13", "02_Items"), ("iphone-6.3", "01_Home")], "search": [("iphone-6.3", "01_Home")],
        ])
        let result = try pipeline(project, shell: makeShell()).run(filter: RunFilter())
        #expect(result.succeeded, "\(result.failures) \(result.issues)")
        for language in ["de-DE", "en-US"] {
            #expect(try pixelSize(project.artwork.appendingPathComponent("\(language)/header.png")) == PixelSize(width: 3840, height: 1646))
            #expect(try pixelSize(project.artwork.appendingPathComponent("\(language)/search.png")) == PixelSize(width: 3840, height: 2560))
        }
        #expect(result.finalFiles.count == 8 + 4)
        let html = try String(contentsOf: project.dir.appendingPathComponent("screenshots/index.html"), encoding: .utf8)
        #expect(html.contains("src=\"artwork/de-DE/header.png\""))
    }

    @Test func filteredRunRebuildsOnlyArtworkWithAllItsSizes() throws {
        let project = try makeProject(sizes: ["iphone-6.3", "ipad-13"], languages: ["en-US"], artwork: [
            "header": [("ipad-13", "01_Home"), ("iphone-6.3", "01_Home")], "search": [("iphone-6.3", "01_Home")],
        ])
        let result = try pipeline(project, shell: makeShell()).run(filter: RunFilter(sizes: ["iphone-6.3"]))
        #expect(result.succeeded, "\(result.failures) \(result.issues)")
        #expect(!FileManager.default.fileExists(atPath: project.artwork.appendingPathComponent("en-US/header.png").path))
        #expect(FileManager.default.fileExists(atPath: project.artwork.appendingPathComponent("en-US/search.png").path))
    }

    @Test func artworkWithAnUnknownShotFailsAndLeavesNoOldImage() throws {
        let project = try makeProject(languages: ["en-US"], artwork: ["header": [("iphone-6.3", "99_Missing")]])
        let old = project.artwork.appendingPathComponent("en-US/header.png")
        try Composer.writePNG(TestImage.opaque(PixelSize(width: 10, height: 10), .pRed), to: old)
        let result = try pipeline(project, shell: makeShell()).run(filter: RunFilter())
        #expect(result.failures == ["artwork header (en-US): no raw image 99_Missing.png for iphone-6.3"])
        #expect(!FileManager.default.fileExists(atPath: old.path))
    }

    @Test func artworkUsesTheBackgroundImageOfItsLanguage() throws {
        let project = try makeProject(artwork: ["header": [("iphone-6.3", "01_Home")]], artworkImages: ["de-DE": "art/de.png", "en-US": "art/en.png"])
        let white = RGBA(red: 255, green: 255, blue: 255)
        try Composer.writePNG(TestImage.opaque(PixelSize(width: 3840, height: 1646), .pRed), to: project.dir.appendingPathComponent("art/de.png"))
        try Composer.writePNG(TestImage.opaque(PixelSize(width: 3840, height: 1646), white), to: project.dir.appendingPathComponent("art/en.png"))
        let result = try pipeline(project, shell: makeShell()).run(filter: RunFilter())
        #expect(result.succeeded, "\(result.failures) \(result.issues)")
        for (language, color) in [("de-DE", RGBA.pRed), ("en-US", white)] {
            let image = try Pipeline.loadImage(project.artwork.appendingPathComponent("\(language)/header.png"))
            #expect(TestImage.pixel(image, x: 10, y: 10) == color, "\(language)")
        }
    }

    @Test func missingOrSmallBackgroundImagesAreReported() throws {
        let project = try makeProject(artwork: ["header": [("iphone-6.3", "01_Home")]], artworkImages: ["de-DE": "de.png", "en-US": "en.png"])
        try Composer.writePNG(TestImage.opaque(PixelSize(width: 1920, height: 823), .pRed), to: project.dir.appendingPathComponent("en.png"))
        let result = try pipeline(project, shell: makeShell()).run(filter: RunFilter())
        #expect(result.failures == [
            "artwork header (de-DE): cannot read the background image de.png",
            "artwork header (en-US): the background image en.png is 1920×823; it needs at least 3840×1646",
        ])
    }

    @Test func artworkNoLongerConfiguredIsRemoved() throws {
        let project = try makeProject(languages: ["en-US"])
        let old = project.artwork.appendingPathComponent("en-US/search.png")
        try Composer.writePNG(TestImage.opaque(PixelSize(width: 10, height: 10), .pRed), to: old)
        #expect(try pipeline(project, shell: makeShell()).run(filter: RunFilter()).succeeded)
        #expect(!FileManager.default.fileExists(atPath: old.path))
    }

    // MARK: sizes

    @Test func sizeTableNamesTheBootedSimulatorAndTwoBootedOnes() {
        func row(_ booted: Set<String>) -> String? {
            Pipeline.sizeTable(catalog: PlannerTests.duoCatalog(booted: booted)).first { $0.id == "iphone-duo-tabletop" }?.simulator
        }
        #expect(row(["Plantner Duo Check"]) == "Plantner Duo Check (iOS-27-1, booted)")
        #expect(row([]) == "iPhone Duo (iOS-27-1)")
        #expect(row(["iPhone Duo", "Plantner Duo Check"])?.contains("iPhone Duo, Plantner Duo Check") == true)
    }

    // MARK: check

    @Test func checkNamesTheSizeWithoutInstalledSimulator() throws {
        let project = try makeProject(sizes: ["iphone-6.3", "ipad-13"])
        let result = try pipeline(project, shell: makeShell(), ipad13: false).check()
        #expect(!result.succeeded)
        #expect(result.failures.contains { $0.contains("ipad-13") })
    }

    @Test func checkPassesForACompleteSetup() throws {
        let project = try makeProject()
        let result = try pipeline(project, shell: makeShell()).check()
        #expect(result.succeeded, "\(result.failures) \(result.issues)")
    }

    @Test func checkReportsUnknownShotTitlesOnlyOnceRawImagesExist() throws {
        let project = try makeProject(extraTitles: ["99_Missing"])
        let pipeline = pipeline(project, shell: makeShell())
        #expect(try pipeline.check().succeeded)                        // no raw/ yet
        _ = try pipeline.capture(filter: RunFilter())
        let after = try pipeline.check()
        #expect(!after.succeeded)
        #expect(after.failures.contains { $0.contains("99_Missing") })
    }

    @Test func checkDoesNotChangeAnything() throws {
        let project = try makeProject()
        let shell = makeShell()
        _ = try pipeline(project, shell: shell).check()
        #expect(!FileManager.default.fileExists(atPath: project.dir.appendingPathComponent("screenshots").path))
        #expect(!shell.calls.contains { $0.starts(with: ["xcodebuild"]) })
    }

    @Test func invalidConfigThrows() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("pipeline-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data(#"{"version": 1}"#.utf8).write(to: dir.appendingPathComponent("screenshots.json"))
        let pipeline = Pipeline(configURL: dir.appendingPathComponent("screenshots.json"), shell: FakeRunner(), log: { _ in })
        #expect(throws: ConfigError.self) { try pipeline.check() }
    }
}
