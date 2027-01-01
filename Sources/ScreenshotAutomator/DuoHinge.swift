#if canImport(XCTest) && os(iOS)
import XCTest

/// Folds the iPhone Duo from within a test.
///
/// `XCUIHinge` came with Xcode 27.3. The version of the `XCUIAutomation` module tells whether this SDK has it
/// (25517 = Xcode 27.3); with an older Xcode the package still builds, and `shot()` says who has to fold the device.
enum DuoHinge {
    #if canImport(XCUIAutomation, _version: 25517)
    /// Whether the tests can fold the device.
    static let isAvailable = true

    /// Also since Xcode 27.3: `XCUIScreen.screens` starts with the display that is switched on, and a screenshot of
    /// the other one fails the test. Before, the order was that of the device profile.
    static let activeScreenIsFirst = true

    /// The current angle in radians (0 closed, π flat); `nil` on a device without a hinge.
    static var angle: CGFloat? { onMain { XCUIDevice.shared.hinge?.angle } }

    /// Moves the hinge and waits until the device reports the new angle (reading it right away gives the old one).
    static func fold(to angle: CGFloat, timeout: TimeInterval = 5) {
        onMain {
            guard let hinge = XCUIDevice.shared.hinge, abs(hinge.angle - angle) > tolerance else { return }
            hinge.angle = angle
            let deadline = Date().addingTimeInterval(timeout)
            while abs(hinge.angle - angle) > tolerance, Date() < deadline {
                Thread.sleep(forTimeInterval: 0.1)
            }
        }
    }

    private static let tolerance: CGFloat = 0.05

    /// `XCUIHinge` belongs to the main actor; `ScreenshotTestCase` does not, and an `async` test may call it from elsewhere.
    private static func onMain<T: Sendable>(_ body: @MainActor () -> T) -> T {
        guard !Thread.isMainThread else { return MainActor.assumeIsolated(body) }
        return DispatchQueue.main.sync { MainActor.assumeIsolated(body) }
    }
    #else
    static let isAvailable = false
    static let activeScreenIsFirst = false
    static var angle: CGFloat? { nil }
    static func fold(to angle: CGFloat) {}
    #endif
}
#endif
