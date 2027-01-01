import CoreGraphics
import Foundation
import ImageIO
import ScreenshotProtocol

public struct PipelineResult: Sendable {
    public var runs: [CaptureRun]
    public var finalFiles: [URL]
    public var issues: [ValidationIssue]
    public var failures: [String]

    public init(runs: [CaptureRun] = [], finalFiles: [URL] = [], issues: [ValidationIssue] = [], failures: [String] = []) {
        self.runs = runs
        self.finalFiles = finalFiles
        self.issues = issues
        self.failures = failures
    }

    /// `true` only without failures and without validation errors (warnings are fine).
    public var succeeded: Bool {
        failures.isEmpty && !issues.contains { $0.severity == .error }
    }
}

public struct SizeRow: Equatable, Sendable {
    public var id: String
    public var label: String
    public var required: Bool
    public var pixelSizes: [PixelSize]
    /// Chosen simulator, "macOS (no simulator)", or `nil` when none is installed.
    public var simulator: String?
}

/// capture → compose → validate, relative to the folder of `screenshots.json`.
public struct Pipeline: Sendable {
    private let configURL: URL
    private let shell: CommandRunning
    private let log: @Sendable (String) -> Void
    private let catalogLoader: @Sendable () throws -> DeviceCatalog
    private let poseChange: (@Sendable (String) -> Bool)?

    /// - Parameter poseChange: Shows the message and waits until someone has changed the iPhone Duo's pose
    ///   (`true`) or gave up (`false`). `nil` when nobody can be asked (no terminal): a run that needs a second pose
    ///   the tests cannot set then stops.
    public init(configURL: URL, shell: CommandRunning, log: @escaping @Sendable (String) -> Void,
                poseChange: (@Sendable (String) -> Bool)? = nil) {
        self.init(configURL: configURL, shell: shell, log: log, poseChange: poseChange,
                  catalogLoader: { try DeviceCatalog.load(shell: shell) })
    }

    init(configURL: URL, shell: CommandRunning, log: @escaping @Sendable (String) -> Void,
         poseChange: (@Sendable (String) -> Bool)? = nil, catalogLoader: @escaping @Sendable () throws -> DeviceCatalog) {
        self.configURL = configURL
        self.shell = shell
        self.log = log
        self.poseChange = poseChange
        self.catalogLoader = catalogLoader
    }

    // MARK: Paths

    private struct Paths {
        var root: URL
        var output: URL
        var raw: URL { output.appendingPathComponent("raw") }
        var finalRoot: URL { output.appendingPathComponent("final") }
        var work: URL { output.appendingPathComponent(".work") }
        var index: URL { output.appendingPathComponent("index.html") }
        var artworkRoot: URL { output.appendingPathComponent("artwork") }

        func finalDir(_ language: String) -> URL { finalRoot.appendingPathComponent(language) }
        func artwork(_ id: String, _ language: String) -> URL {
            artworkRoot.appendingPathComponent(language).appendingPathComponent("\(id).png")
        }
        func rawDir(_ run: CaptureRun) -> URL {
            raw.appendingPathComponent(run.size.id).appendingPathComponent("\(run.language)-\(run.appearance.rawValue)")
        }
    }

    private func load() throws -> (Config, Paths) {
        let config = try Config.load(from: configURL)
        let root = configURL.deletingLastPathComponent()
        return (config, Paths(root: root, output: root.appendingPathComponent(config.output)))
    }

    // MARK: Commands

    /// Validates configuration and setup. Changes nothing.
    public func check() throws -> PipelineResult {
        let (config, paths) = try load()
        var result = PipelineResult(issues: Validator.checkSet(config: config))
        switch planRuns(config, filter: RunFilter()) {
        case .failure(let failure): result.failures.append(failure.description)
        case .success(let runs): result.runs = runs
        }
        let produced = rawShotNames(paths)
        if !produced.isEmpty {
            result.failures += orphanTitles(config: config, produced: produced)
        }
        return result
    }

    /// Builds each target once and runs every planned capture; a failing run does not stop the others.
    public func capture(filter: RunFilter) throws -> PipelineResult {
        let (config, paths) = try load()
        switch planRuns(config, filter: filter) {
        case .failure(let failure): return PipelineResult(failures: [failure.description])
        case .success(let runs):
            let testsFold = testsFoldTheDuo(runs)
            if let problem = poseProblem(runs, testsFold: testsFold) { return PipelineResult(runs: runs, failures: [problem]) }
            let outcome = captureRuns(runs, config: config, paths: paths, testsFold: testsFold)
            return PipelineResult(runs: runs, failures: outcome.failures)
        }
    }

    /// Composes the final images and the artwork from existing raw images. Starts no simulator.
    public func compose(filter: RunFilter) throws -> PipelineResult {
        let (config, paths) = try load()
        switch planRuns(config, filter: filter) {
        case .failure(let failure): return PipelineResult(failures: [failure.description])
        case .success(let runs):
            return composeRuns(runs, config: config, filter: filter, paths: paths, skipping: [], previousFailures: [])
        }
    }

    /// capture + compose + validate + `index.html`.
    public func run(filter: RunFilter) throws -> PipelineResult {
        let (config, paths) = try load()
        switch planRuns(config, filter: filter) {
        case .failure(let failure): return PipelineResult(failures: [failure.description])
        case .success(let runs):
            let testsFold = testsFoldTheDuo(runs)
            if let problem = poseProblem(runs, testsFold: testsFold) { return PipelineResult(runs: runs, failures: [problem]) }
            let outcome = captureRuns(runs, config: config, paths: paths, testsFold: testsFold)
            return composeRuns(runs, config: config, filter: filter, paths: paths,
                               skipping: outcome.failedSlugs, previousFailures: outcome.failures)
        }
    }

    /// All known sizes with the simulator that would be used.
    public static func sizeTable(catalog: DeviceCatalog) -> [SizeRow] {
        StoreSizes.all.map { size in
            var simulator: String?
            if size.platform == .macOS {
                simulator = "macOS (no simulator)"
            } else {
                do {
                    if let choice = try Planner.pick(size: size, catalog: catalog) {
                        let runtime = choice.simulator.runtimeIdentifier.split(separator: ".").last.map(String.init) ?? ""
                        simulator = "\(choice.simulator.name) (\(runtime)\(choice.simulator.isBooted ? ", booted" : ""))"
                    }
                } catch let error as PlanError {
                    if case .severalBooted = error { simulator = error.description }
                } catch {}
            }
            return SizeRow(id: size.id, label: size.label, required: size.requiredWithinFamily,
                           pixelSizes: size.pixelSizes, simulator: simulator)
        }
    }

    // MARK: Planning

    private func planRuns(_ config: Config, filter: RunFilter) -> Swift.Result<[CaptureRun], PlanFailure> {
        do {
            let catalog = try catalogLoader()
            let runs = try Planner.plan(config: config, catalog: catalog, filter: filter)
            guard !runs.isEmpty else { return .failure(PlanFailure("The size/language/scheme filter matches no runs of this configuration.")) }
            return .success(runs)
        } catch let error as PlanError {
            return .failure(PlanFailure(error.description))
        } catch {
            return .failure(PlanFailure("Cannot read the installed simulators: \(error)"))
        }
    }

    private struct PlanFailure: Error, CustomStringConvertible, Sendable {
        var description: String
        init(_ description: String) { self.description = description }
    }

    // MARK: Duo poses

    /// Whether the tests set the poses themselves. Otherwise a human has to, in DeviceHub.
    private func testsFoldTheDuo(_ runs: [CaptureRun]) -> Bool {
        runs.contains { $0.size.pose != nil } && XcodeVersion.current(shell: shell)?.foldsTheDuo == true
    }

    /// The poses in the order the runs need them (one entry per change).
    private static func poseSequence(_ runs: [CaptureRun]) -> [(pose: ShotProtocol.Pose, size: String)] {
        var sequence: [(pose: ShotProtocol.Pose, size: String)] = []
        for run in runs {
            guard let pose = run.size.pose, sequence.last?.pose != pose else { continue }
            sequence.append((pose, run.size.id))
        }
        return sequence
    }

    /// A run needing two poses can only continue if someone is there to fold the device in between.
    /// The first pose can be set before the command.
    private func poseProblem(_ runs: [CaptureRun], testsFold: Bool) -> String? {
        let sequence = Self.poseSequence(runs)
        guard poseChange == nil, !testsFold, sequence.count > 1 else { return nil }
        let needs = sequence.map { "\(Self.poseName($0.pose)) for \($0.size)" }.joined(separator: ", ")
        let commands = sequence.map { "`screenshots run --size \($0.size)`" }.joined(separator: ", then ")
        return "This run needs the iPhone Duo in \(sequence.count) poses (\(needs)), and someone has to change the pose in DeviceHub in between. "
            + "Without a terminal to wait in, run the sizes one after another: \(commands)."
    }

    /// "closed", "opened flat", "in tabletop pose": reads after "the iPhone Duo is / has to be".
    static func poseName(_ pose: ShotProtocol.Pose) -> String {
        switch pose {
        case .closed: return "closed"
        case .flat: return "opened flat"
        case .tabletop: return "in tabletop pose"
        }
    }

    static func poseInstruction(_ pose: ShotProtocol.Pose) -> String {
        switch pose {
        case .closed: return "Close the iPhone Duo in DeviceHub, then press Enter."
        case .flat: return "Open the iPhone Duo flat in DeviceHub, then press Enter."
        case .tabletop: return "Set the iPhone Duo to the tabletop pose in DeviceHub (preset \"Tabletop\"), wait until the app stands upright, then press Enter."
        }
    }

    // MARK: Capture

    private func captureRuns(_ runs: [CaptureRun], config: Config, paths: Paths, testsFold: Bool) -> (failures: [String], failedSlugs: Set<String>) {
        let runner = Runner(config: config, root: paths.root, workDir: paths.work, shell: shell, log: log)
        var failures: [String] = []
        var failedSlugs = Set<String>()
        var built = Set<String>()
        var failedBuilds: [String: String] = [:]
        var currentPose: ShotProtocol.Pose?
        var poseCancelled = false

        for run in runs {
            if let pose = run.size.pose {
                if testsFold {
                    log("\(run.slug): the tests put the iPhone Duo into its pose (\(Self.poseName(pose))).")
                } else if let current = currentPose, current != pose {
                    // After one cancelled change nobody is asked again: only runs needing another pose are skipped.
                    if poseCancelled || poseChange?(Self.poseInstruction(pose)) != true {
                        poseCancelled = true
                        failures.append("\(run.slug): skipped, the iPhone Duo was not \(Self.poseName(pose)).")
                        failedSlugs.insert(run.slug)
                        continue
                    }
                } else if currentPose == nil {
                    log("\(run.size.id) uses the iPhone Duo as it is; it has to be \(Self.poseName(pose)) (set in DeviceHub).")
                }
                currentPose = pose
            }
            let key = "\(run.target.platform.rawValue)/\(run.target.scheme)"
            if failedBuilds[key] == nil, !built.contains(key) {
                do {
                    try runner.build(target: run.target)
                    built.insert(key)
                } catch {
                    failedBuilds[key] = "\(error)"
                    failures.append("\(error)")
                }
            }
            if failedBuilds[key] != nil {
                failedSlugs.insert(run.slug)
                try? FileManager.default.removeItem(at: paths.rawDir(run))
                continue
            }
            do {
                let bundle = try runner.capture(run)
                let shots = try Exporter.export(xcresult: bundle, run: run, rawRoot: paths.raw, shell: shell)
                log("\(run.slug): \(shots.count) screenshots")
            } catch {
                failures.append("\(run.slug): \(error)")
                // Every test method is its own run: when one fails, the screenshots of the others are
                // still in the result bundle and are kept (the run itself stays a failure).
                var exported = false
                if case RunnerError.testFailed = error,
                   let shots = try? Exporter.export(xcresult: runner.resultBundleURL(for: run), run: run, rawRoot: paths.raw, shell: shell) {
                    log("\(run.slug): \(shots.count) screenshots exported although the tests failed")
                    exported = true
                }
                if !exported {
                    failedSlugs.insert(run.slug)
                    // Never let an older capture pass for this one.
                    try? FileManager.default.removeItem(at: paths.rawDir(run))
                }
            }
        }
        return (failures, failedSlugs)
    }

    // MARK: Compose

    private struct ImageProblem: Error, CustomStringConvertible {
        var description: String
        init(_ description: String) { self.description = description }
    }

    private func composeRuns(
        _ runs: [CaptureRun], config: Config, filter: RunFilter, paths: Paths,
        skipping: Set<String>, previousFailures: [String]
    ) -> PipelineResult {
        let fm = FileManager.default
        var failures = previousFailures
        var finalFiles: [URL] = []

        // 1. Replace everything in scope: images of earlier runs never stay behind.
        var cleared = Set<String>()
        for run in runs where cleared.insert("\(run.language)/\(run.size.id)").inserted {
            let dir = paths.finalDir(run.language)
            for name in (try? fm.contentsOfDirectory(atPath: dir.path)) ?? []
            where name.hasPrefix("\(run.size.id)_") && name.hasSuffix(".png") {
                try? fm.removeItem(at: dir.appendingPathComponent(name))
            }
        }

        // 2. Raw images per run.
        var rawByRun: [String: [(name: String, url: URL)]] = [:]
        for run in runs where !skipping.contains(run.slug) {
            let dir = paths.rawDir(run)
            let names = ((try? fm.contentsOfDirectory(atPath: dir.path)) ?? []).filter { $0.hasSuffix(".png") }.sorted()
            if names.isEmpty {
                failures.append("\(run.slug): no raw images in \(dir.path). Run `screenshots capture` (or `run`) first.")
            } else {
                rawByRun[run.slug] = names.map { (String($0.dropLast(4)), dir.appendingPathComponent($0)) }
            }
        }

        // 3. Titles must belong to shots that exist. Only a run over every size can tell: some shots exist
        // for one size only (the tabletop screen), and a filtered run does not see the others.
        let produced = Set(rawByRun.values.flatMap { $0.map(\.name) })
        if !produced.isEmpty, filter.sizes == nil, filter.schemes == nil {
            failures += orphanTitles(config: config, produced: produced)
        }

        // 4. Compose.
        var frameImages: [String: CGImage] = [:]
        func frameImage(_ style: Config.Style) throws -> CGImage? {
            guard style.frame == .image, let path = style.frameImage else { return nil }
            if let cached = frameImages[path] { return cached }
            guard let loaded = try? Self.loadImage(paths.root.appendingPathComponent(path)) else {
                throw ImageProblem("cannot read the frame image \(path)")
            }
            frameImages[path] = loaded
            return loaded
        }
        func request(_ run: CaptureRun, _ shot: (name: String, url: URL)) throws -> ComposeRequest {
            let screenshot = try Self.loadImage(shot.url)
            let actual = PixelSize(width: screenshot.width, height: screenshot.height)
            if let reason = Self.rawSizeProblem(actual, run: run) {
                throw ImageProblem("raw image \(shot.name).png is \(actual.width)×\(actual.height); \(reason)")
            }
            let style = config.style(forSize: run.size.id)
            let texts = config.shots[shot.name]
            return ComposeRequest(
                screenshot: screenshot, canvas: Self.canvas(for: run, config: config), display: run.display,
                hasDynamicIsland: run.hasDynamicIsland, platform: run.size.platform, style: style,
                title: texts?.title?[run.language], subtitle: texts?.subtitle?[run.language], frameImage: try frameImage(style))
        }
        for run in runs {
            guard let shots = rawByRun[run.slug] else { continue }
            log("Composing \(run.slug) (\(shots.count) images)…")
            do { _ = try frameImage(config.style(forSize: run.size.id)) } catch {
                failures.append("\(run.slug): \(error)")   // once per run, not per shot
                continue
            }
            for shot in shots {
                do {
                    let image = try Composer.compose(try request(run, shot))
                    let target = paths.finalDir(run.language)
                        .appendingPathComponent(Validator.finalFileName(size: run.size.id, shot: shot.name, appearance: run.appearance))
                    try Composer.writePNG(image, to: target)
                    finalFiles.append(target)
                } catch let problem as ImageProblem {
                    failures.append("\(run.slug): \(problem)")
                } catch {
                    failures.append("\(run.slug): \(shot.name): \(error)")
                }
            }
        }

        // 5. Header and search images, from the same raw images. Several sizes may go into one image,
        // so a run without all of them leaves it alone.
        let languages = config.languages.filter { language in runs.contains { $0.language == language } }
        for id in StoreArtwork.all.map(\.id) where config.artwork[id] == nil {
            for language in languages { try? fm.removeItem(at: paths.artwork(id, language)) }
        }
        for (id, artwork) in config.artwork.sorted(by: { $0.key < $1.key }) {
            guard let store = StoreArtwork.artwork(id: id) else { continue }   // rejected when loading the configuration
            let absent = Set(artwork.devices.map(\.size)).subtracting(runs.map(\.size.id)).sorted()
            guard absent.isEmpty else {
                log("Artwork \(id) stays as it is: this run does not include \(absent.joined(separator: ", ")).")
                continue
            }
            for language in languages {
                let target = paths.artwork(id, language)
                try? fm.removeItem(at: target)
                log("Composing artwork \(id) (\(language))…")
                do {
                    var devices: [(request: ComposeRequest, placement: Config.Artwork.Device)] = []
                    for device in artwork.devices {
                        // The first configured appearance.
                        guard let run = runs.first(where: { $0.size.id == device.size && $0.language == language }),
                              let shot = rawByRun[run.slug]?.first(where: { $0.name == device.shot })
                        else { throw ImageProblem("no raw image \(device.shot).png for \(device.size)") }
                        devices.append((try request(run, shot), device))
                    }
                    let background = artwork.background ?? config.style.background
                    let image = try Composer.composeArtwork(
                        canvas: store.canvas, background: background,
                        backgroundImage: try Self.backgroundImage(background, language: language, canvas: store.canvas, root: paths.root),
                        devices: devices)
                    try Composer.writePNG(image, to: target)
                    finalFiles.append(target)
                } catch {
                    failures.append("artwork \(id) (\(language)): \(error)")
                }
            }
        }

        // 6. Validate and write the overview.
        var issues = Validator.checkSet(config: config)
        issues += Validator.checkOutput(finalDir: paths.finalRoot, config: Self.scoped(config, to: filter))
        do { try Report.writeIndex(finalDir: paths.finalRoot, artworkDir: paths.artworkRoot, to: paths.index) } catch {
            failures.append("Cannot write index.html: \(error)")
        }
        return PipelineResult(runs: runs, finalFiles: finalFiles, issues: issues, failures: failures)
    }

    // MARK: Helpers

    private func orphanTitles(config: Config, produced: Set<String>) -> [String] {
        config.shots.keys.sorted().filter { !produced.contains($0) }.map {
            "shots.\($0): has texts, but no test produced a shot named \"\($0)\"."
        }
    }

    private func rawShotNames(_ paths: Paths) -> Set<String> {
        let fm = FileManager.default
        var names = Set<String>()
        for size in (try? fm.contentsOfDirectory(atPath: paths.raw.path)) ?? [] {
            for variant in (try? fm.contentsOfDirectory(atPath: paths.raw.appendingPathComponent(size).path)) ?? [] {
                let dir = paths.raw.appendingPathComponent(size).appendingPathComponent(variant)
                for file in (try? fm.contentsOfDirectory(atPath: dir.path)) ?? [] where file.hasSuffix(".png") {
                    names.insert(String(file.dropLast(4)))
                }
            }
        }
        return names
    }

    /// The file of a background `image`; `nil` for colors and gradients. Never enlarged: that would look blurred in the store.
    private static func backgroundImage(_ background: Config.Background, language: String, canvas: PixelSize, root: URL) throws -> CGImage? {
        guard case .image(let file) = background else { return nil }
        guard let path = file.path(for: language) else { throw ImageProblem("no background image for \(language)") }
        guard let image = try? loadImage(root.appendingPathComponent(path)) else { throw ImageProblem("cannot read the background image \(path)") }
        guard image.width >= canvas.width, image.height >= canvas.height else {
            throw ImageProblem("the background image \(path) is \(image.width)×\(image.height); it needs at least \(canvas.width)×\(canvas.height)")
        }
        return image
    }

    static func loadImage(_ url: URL) throws -> CGImage {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
        else { throw CocoaError(.fileReadCorruptFile, userInfo: [NSFilePathErrorKey: url.path]) }
        return image
    }

    /// The exact App Store pixel size of the final image.
    static func canvas(for run: CaptureRun, config: Config) -> PixelSize {
        if run.size.platform == .macOS { return config.macCanvas }
        let oriented: (PixelSize) -> PixelSize = { $0.isLandscape == run.landscape ? $0 : $0.swapped }
        let accepted = run.size.pixelSizes.map(oriented)
        if let display = run.display?.pixelSize, accepted.contains(oriented(display)) { return oriented(display) }
        return accepted[0]
    }

    /// `nil` if the raw image has a size this run may produce.
    static func rawSizeProblem(_ actual: PixelSize, run: CaptureRun) -> String? {
        if run.size.platform == .macOS { return nil }   // window screenshots have any size
        var allowed = run.size.acceptedPixelSizes
        if let display = run.display?.pixelSize { allowed += run.size.portraitOnly ? [display] : [display, display.swapped] }
        // `XCUIScreen` derives pixels from fractional point sizes and may be one pixel short (iPhone Duo inner: 2852×2006).
        let tolerance = 1
        guard !allowed.contains(where: { abs($0.width - actual.width) <= tolerance && abs($0.height - actual.height) <= tolerance }) else {
            return rawOrientationProblem(actual, run: run)
        }
        if run.size.pose == .tabletop {
            return "not a valid size for \(run.size.id): a tabletop shot is portrait. Was the iPhone Duo in tabletop pose?"
        }
        return "not a valid size for \(run.size.id). Is the wrong simulator booted?"
    }

    /// `nil` if the raw image is turned the way this run is captured.
    static func rawOrientationProblem(_ actual: PixelSize, run: CaptureRun) -> String? {
        if run.size.platform == .macOS || actual.width == actual.height { return nil }
        // The Duo opened flat shows its inner display in landscape by itself.
        let landscape = run.landscape || run.size.pose == .flat
        guard actual.isLandscape != landscape else { return nil }
        let wanted = landscape ? "landscape" : "portrait", got = actual.isLandscape ? "landscape" : "portrait"
        return "\(got), but \(run.size.id) is captured in \(wanted) here. Was the simulator left rotated?"
    }

    static func scoped(_ config: Config, to filter: RunFilter) -> Config {
        var scoped = config
        scoped.targets = config.targets.compactMap { target in
            if let schemes = filter.schemes, !schemes.contains(target.scheme) { return nil }
            var target = target
            if let sizes = filter.sizes { target.sizes = target.sizes.filter(sizes.contains) }
            return target.sizes.isEmpty ? nil : target
        }
        if let languages = filter.languages { scoped.languages = config.languages.filter(languages.contains) }
        return scoped
    }
}
