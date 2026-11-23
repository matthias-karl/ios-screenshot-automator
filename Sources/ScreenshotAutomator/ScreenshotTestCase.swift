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

    /// Launches the app with the standard arguments plus `extraArguments`.
    public func launch(extraArguments: [String] = [], environment: [String: String] = [:]) {
        let app = XCUIApplication()
        app.launchArguments = Self.launchArguments + extraArguments
        app.launchEnvironment.merge(environment) { _, new in new }

        let env = ProcessInfo.processInfo.environment
        #if os(iOS)
        if env[ShotProtocol.Env.landscape] == "1" {
            XCUIDevice.shared.orientation = .landscapeLeft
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
    /// - In tabletop pose `XCUIScreen` returns the display upside down but still reports `.up`
    ///   (Xcode 27.1, iOS 27.1; `simctl io screenshot` and DeviceHub show it upright). It is turned by 180° here.
    ///   Should XCTest report the turn one day, the orientation is no longer `.up` and the first rule applies.
    /// Every other screenshot is the framebuffer as it is.
    private static func uprightPNG(_ screenshot: XCUIScreenshot, pose: ShotProtocol.Pose?) -> Data {
        let image = screenshot.image
        let upsideDown = pose == .tabletop && image.imageOrientation == .up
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
    /// The screen to capture: the one named by `SA2_DISPLAY` (`primary` = first screen, `primary-1` = second …).
    /// Devices with two displays (iPhone Duo) list both in `XCUIScreen.screens`.
    private func targetScreen(file: StaticString, line: UInt) -> XCUIScreen? {
        let screens = XCUIScreen.screens
        let name = ProcessInfo.processInfo.environment[ShotProtocol.Env.display] ?? "primary"
        guard let index = ShotProtocol.screenIndex(forDisplay: name) else {
            XCTFail("Unknown display \"\(name)\" in \(ShotProtocol.Env.display).", file: file, line: line)
            return nil
        }
        guard index < screens.count else {
            XCTFail("Display \"\(name)\" requested, but the device has only \(screens.count) screen(s).", file: file, line: line)
            return nil
        }
        if index > 0 {
            // A second display is dark unless the app runs on it (e.g. a closed iPhone Duo): refuse a black image.
            // Opened flat the app is landscape, in tabletop pose portrait; refuse the wrong pose as well.
            let pose = Self.pose
            var state = displayState(screens[index])
            let deadline = Date().addingTimeInterval(Self.poseTimeout)
            while !state.fits(pose), Date() < deadline {
                Thread.sleep(forTimeInterval: 0.25)
                state = displayState(screens[index])
            }
            if let problem = state.problem(display: name, pose: pose) {
                XCTFail(problem, file: file, line: line)
                return nil
            }
        }
        return screens[index]
    }

    private struct DisplayState {
        var window: CGSize
        var screen: CGSize

        var appIsOnDisplay: Bool { abs(window.width - screen.width) < 2 && abs(window.height - screen.height) < 2 }
        var isPortrait: Bool { window.height > window.width }

        func fits(_ pose: ShotProtocol.Pose?) -> Bool {
            guard appIsOnDisplay else { return false }
            switch pose {
            case .tabletop: return isPortrait
            case .flat: return !isPortrait
            case nil: return true
            }
        }

        func problem(display name: String, pose: ShotProtocol.Pose?) -> String? {
            guard !fits(pose) else { return nil }
            let sizes = "window \(Int(window.width))×\(Int(window.height)) pt, display \(Int(screen.width))×\(Int(screen.height)) pt"
            switch pose {
            case .tabletop:
                let now = appIsOnDisplay ? "it is opened flat" : "the app is not on display \"\(name)\""
                return "The iPhone Duo is not in tabletop pose (\(now); \(sizes)). Set it to the tabletop pose in DeviceHub (preset \"Tabletop\"), then run again."
            case .flat:
                let now = appIsOnDisplay ? "it is in tabletop pose" : "the app is not on display \"\(name)\""
                return "The iPhone Duo is not opened flat (\(now); \(sizes)). Open it flat in DeviceHub, then run again."
            case nil:
                return "The app is not running on display \"\(name)\" (\(sizes)). Is the device open?"
            }
        }
    }

    private func displayState(_ screen: XCUIScreen) -> DisplayState {
        DisplayState(window: app.windows.firstMatch.frame.size, screen: screen.screenshot().image.size)
    }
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
