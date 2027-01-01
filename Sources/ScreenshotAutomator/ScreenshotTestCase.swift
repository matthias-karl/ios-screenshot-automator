#if canImport(XCTest)
import XCTest
import ScreenshotProtocol

/// Base class for screenshot UI tests.
///
/// It only launches the app and attaches screenshots to the test result
/// (`shot(_:)` writes nothing to disk). The `screenshots` tool picks the attachments
/// up, composes the final images and validates them.
open class ScreenshotTestCase: XCTestCase {
    public private(set) var app: XCUIApplication!

    /// Launch arguments every run starts with. `launch(extraArguments:)` appends to these.
    open class var launchArguments: [String] {
        ["-UITEST", "-LOAD_MOCK_DATA", "-DISABLE_ANIMATIONS", "-SKIP_ONBOARDING"]
    }

    /// Seconds to wait before each screenshot so transitions can settle.
    open class var settleDelay: TimeInterval { 0.5 }

    /// `true` while capturing `iphone-duo-tabletop` (the iPhone Duo half open on the table).
    /// Use it for shots that only make sense in that pose: `try XCTSkipUnless(isTabletop)`.
    public var isTabletop: Bool { Self.pose == .tabletop }

    /// Seconds `shot()` waits for the app to show up in the requested iPhone Duo pose
    /// (after folding, the app needs about 3 s to turn upright).
    static let poseTimeout: TimeInterval = 5

    private static var pose: ShotProtocol.Pose? {
        ProcessInfo.processInfo.environment[ShotProtocol.Env.pose].flatMap(ShotProtocol.Pose.init(rawValue:))
    }

    private var interruptionMonitorInstalled = false

    open override func setUp() {
        super.setUp()
        // One failing test must not stop the remaining shots of the same test method.
        continueAfterFailure = true
    }

    #if os(iOS)
    /// Closes an iPhone Duo the tests have opened, also after a failed test. A pose set by a human (Xcode before 27.3) stays.
    open override class func tearDown() {
        if pose != nil { DuoHinge.fold(to: ShotProtocol.Pose.closed.hingeAngle) }
        super.tearDown()
    }
    #endif

    /// Launches the app with the standard arguments plus `extraArguments`.
    public func launch(extraArguments: [String] = [], environment: [String: String] = [:]) {
        let app = XCUIApplication()
        app.launchArguments = Self.launchArguments + extraArguments
        app.launchEnvironment.merge(environment) { _, new in new }

        let env = ProcessInfo.processInfo.environment
        #if os(iOS)
        if let pose = Self.pose { DuoHinge.fold(to: pose.hingeAngle) }
        // Also back to portrait: a booted simulator may still be in landscape from an earlier run.
        switch ShotProtocol.requestedOrientation(landscape: env[ShotProtocol.Env.landscape], display: env[ShotProtocol.Env.display],
                                                 pose: Self.pose, testsFold: DuoHinge.isAvailable) {
        case .landscape: XCUIDevice.shared.orientation = .landscapeLeft
        case .portrait: XCUIDevice.shared.orientation = .portrait
        case nil: break
        }
        #endif
        #if os(macOS)
        if env[ShotProtocol.Env.appearance] == "dark" {
            app.launchArguments += ["-AppleInterfaceStyle", "Dark"]
        }
        #endif

        installInterruptionMonitor()
        app.launch()
        self.app = app
    }

    /// Takes a screenshot and attaches it as `sa2v2__<name>`.
    /// Names may only contain letters, digits, `_` and `-`.
    public func shot(_ name: String, file: StaticString = #filePath, line: UInt = #line) {
        guard ShotProtocol.isValidShotName(name) else {
            XCTFail("Invalid shot name \"\(name)\": use only letters, digits, \"_\" and \"-\".", file: file, line: line)
            return
        }
        guard let app else {
            XCTFail("shot(\"\(name)\") called before launch().", file: file, line: line)
            return
        }
        Thread.sleep(forTimeInterval: Self.settleDelay)

        #if os(macOS)
        let screenshot = app.windows.firstMatch.screenshot()
        #elseif os(watchOS)
        let screenshot = app.screenshot()
        #else
        guard let screen = targetScreen(file: file, line: line) else { return }
        let screenshot = screen.screenshot()
        #endif

        #if os(iOS) || os(tvOS)
        let png = Self.uprightPNG(screenshot, pose: Self.pose)
        #else
        let png = screenshot.pngRepresentation
        #endif
        let attachment = XCTAttachment(uniformTypeIdentifier: "public.png",
                                       name: ShotProtocol.attachmentName(for: name),
                                       payload: png)
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    /// Taps the element with the given `accessibilityIdentifier`.
    public func tap(id: String, timeout: TimeInterval = 5, file: StaticString = #filePath, line: UInt = #line) {
        #if os(tvOS)
        XCTFail("tap(id: \"\(id)\") is not available on tvOS; navigate with XCUIRemote.shared.press(...).",
                file: file, line: line)
        #else
        guard let app else {
            XCTFail("tap(id: \"\(id)\") called before launch().", file: file, line: line)
            return
        }
        // firstMatch: one control often exposes the same identifier on itself and a child (e.g. tab buttons and their symbols).
        let element = app.descendants(matching: .any)[id].firstMatch
        guard waitFor(element, timeout: timeout) else {
            XCTFail("No element with accessibilityIdentifier \"\(id)\" appeared within \(timeout) s.", file: file, line: line)
            return
        }
        element.tap()
        #endif
    }

    @discardableResult
    public func waitFor(_ element: XCUIElement, timeout: TimeInterval = 5) -> Bool {
        element.waitForExistence(timeout: timeout)
    }

    #if os(iOS) || os(tvOS)
    /// `pngRepresentation` is the raw framebuffer, which is not always upright on the iPhone Duo's inner display:
    /// - Opened flat it is a portrait bitmap with landscape content; the `UIImage` carries the 90° turn as its
    ///   orientation, and the image is redrawn with it.
    /// - In tabletop pose `XCUIScreen` returned the display upside down before Xcode 27.3 but still reported `.up`
    ///   (27.1; `simctl io screenshot` and DeviceHub show it upright). It is turned by 180° here.
    ///   Since 27.3 the reported orientation is right, and the first rule covers every turn.
    /// Every other screenshot is the framebuffer as it is.
    private static func uprightPNG(_ screenshot: XCUIScreenshot, pose: ShotProtocol.Pose?) -> Data {
        let image = screenshot.image
        let upsideDown = ShotProtocol.isUpsideDown(pose: pose, reportedUp: image.imageOrientation == .up, testsFold: testsFold)
        guard image.imageOrientation != .up || upsideDown else { return screenshot.pngRepresentation }
        let format = UIGraphicsImageRendererFormat()
        format.scale = image.scale
        format.opaque = true
        let size = image.size
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        return renderer.pngData { context in
            if upsideDown {
                context.cgContext.translateBy(x: size.width, y: size.height)
                context.cgContext.rotate(by: .pi)
            }
            image.draw(in: CGRect(origin: .zero, size: size))
        }
    }
    #endif

    #if !os(macOS) && !os(watchOS)
    /// The screen to capture: the one named by `SA2_DISPLAY` (`primary` = first display, `primary-1` = second …).
    /// Devices with two displays (iPhone Duo) list both in `XCUIScreen.screens`.
    private func targetScreen(file: StaticString, line: UInt) -> XCUIScreen? {
        let name = ProcessInfo.processInfo.environment[ShotProtocol.Env.display] ?? "primary"
        let count = XCUIScreen.screens.count
        guard let index = ShotProtocol.captureIndex(forDisplay: name, screenCount: count, activeFirst: Self.activeScreenIsFirst) else {
            XCTFail("Unknown display \"\(name)\" in \(ShotProtocol.Env.display).", file: file, line: line)
            return nil
        }
        guard index < count else {
            XCTFail("Display \"\(name)\" requested, but the device has only \(count) screen(s).", file: file, line: line)
            return nil
        }
        if ShotProtocol.needsDisplayCheck(screenCount: count) {
            // On a device with two displays the app runs on one, the other stays dark (the outer display of an
            // opened iPhone Duo, the inner one of a closed Duo): refuse a black image on either. The inner display
            // is landscape when opened flat and portrait in tabletop pose; refuse the wrong pose as well.
            let pose = Self.pose
            var check = displayCheck(index)
            let deadline = Date().addingTimeInterval(Self.poseTimeout)
            while !check.fits(pose), Date() < deadline {
                Thread.sleep(forTimeInterval: 0.25)
                check = displayCheck(index)
            }
            if let problem = check.problem(display: name, pose: pose) {
                XCTFail(problem, file: file, line: line)
                return nil
            }
        }
        return XCUIScreen.screens[index]
    }

    /// Asks for the screens anew each time: their order changes when the device is folded.
    private func displayCheck(_ index: Int) -> ShotProtocol.DisplayCheck {
        ShotProtocol.DisplayCheck(window: app.windows.firstMatch.frame.size,
                                  screen: XCUIScreen.screens[index].screenshot().image.size, hingeAngle: Self.hingeAngle)
    }

    #if os(iOS)
    private static let testsFold = DuoHinge.isAvailable
    private static var activeScreenIsFirst: Bool { DuoHinge.activeScreenIsFirst }
    private static var hingeAngle: CGFloat? { DuoHinge.angle }
    #else
    private static let testsFold = false
    private static let activeScreenIsFirst = false
    private static let hingeAngle: CGFloat? = nil
    #endif
    #endif

    // MARK: - System dialogs

    /// Language-independent: taps the last button of any system dialog.
    private func installInterruptionMonitor() {
        guard !interruptionMonitorInstalled else { return }
        interruptionMonitorInstalled = true
        addUIInterruptionMonitor(withDescription: "System dialog") { alert in
            #if os(tvOS)
            XCUIRemote.shared.press(.select)       // tvOS has no touch; the focused button is confirmed
            return true
            #else
            let buttons = alert.buttons
            guard buttons.count > 0 else { return false }
            buttons.element(boundBy: buttons.count - 1).tap()
            return true
            #endif
        }
    }
}
#endif
