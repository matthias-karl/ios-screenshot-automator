import CoreGraphics
import Foundation

/// The contract between the UI-test library (`ScreenshotAutomator`) and the
/// command-line tool (`ScreenshotCore`). Both sides must agree on these values.
public enum ShotProtocol {
    /// Bumped whenever the attachment naming or environment contract changes.
    public static let version = 2

    /// Every screenshot attachment name starts with this prefix.
    public static let attachmentPrefix = "sa2v2__"

    /// Environment variables the tool passes to the test run
    /// (the `TEST_RUNNER_` prefix is added by `xcodebuild`).
    public enum Env {
        public static let display = "SA2_DISPLAY"
        public static let landscape = "SA2_LANDSCAPE"
        public static let appearance = "SA2_APPEARANCE"
        /// The pose a foldable must be in (`Pose`); absent for every other size.
        public static let pose = "SA2_POSE"
    }

    /// iPhone Duo poses (a freshly booted Duo is closed). `shot()` refuses to capture in another pose.
    public enum Pose: String, Sendable {
        /// Closed: the app runs on the outer display.
        case closed
        /// Opened flat: the inner display shows the app in landscape.
        case flat
        /// Half open, standing on the table: the inner display shows the app in portrait, the fold runs across it.
        case tabletop

        /// The hinge angle in radians `launch()` sets for this pose (Xcode 27.3 or later). The tabletop has the angle of
        /// DeviceHub's preset "Tabletop"; it also needs the device on its side (`requestedOrientation`).
        public var hingeAngle: CGFloat {
            switch self {
            case .closed: return 0
            case .flat: return .pi
            case .tabletop: return 128 * .pi / 180
            }
        }
    }

    public enum Orientation: Sendable {
        case portrait, landscape
    }

    /// How `launch()` turns the device before the app starts. An iPhone Duo opened flat is held upright, which makes
    /// its inner display landscape. In tabletop pose it lies on its side, so that the fold runs across the portrait
    /// inner display; a pose set by hand (`testsFold` is `false`) already includes that and is left alone.
    /// Without `SA2_LANDSCAPE` (a run started in Xcode) the device stays as it is.
    public static func requestedOrientation(landscape: String?, display: String?, pose: Pose? = nil, testsFold: Bool = false) -> Orientation? {
        if landscape != nil, pose == .flat { return .portrait }
        if landscape != nil, pose == .tabletop { return testsFold ? .landscape : nil }
        switch landscape {
        case "1": return .landscape
        case "0": return (display ?? "primary") == "primary" ? .portrait : nil
        default: return nil
        }
    }

    /// Whether a screenshot is upside down although XCTest reports it as upright: the tabletop before Xcode 27.3
    /// (seen with 27.1). Since 27.3 (`testsFold`) the reported orientation is right.
    public static func isUpsideDown(pose: Pose?, reportedUp: Bool, testsFold: Bool) -> Bool {
        pose == .tabletop && reportedUp && !testsFold
    }

    /// On a device with more than one display the app runs on only one of them, the others stay dark:
    /// `shot()` checks every display there, also the first.
    public static func needsDisplayCheck(screenCount: Int) -> Bool {
        screenCount > 1
    }

    /// Whether the app runs on a display, and in the requested pose. Sizes in points.
    public struct DisplayCheck: Sendable {
        public var window: CGSize
        public var screen: CGSize
        /// The iPhone Duo's hinge in radians; `nil` when it cannot be read (an Xcode before 27.3).
        public var hingeAngle: CGFloat?

        public init(window: CGSize, screen: CGSize, hingeAngle: CGFloat? = nil) {
            self.window = window
            self.screen = screen
            self.hingeAngle = hingeAngle
        }

        public var appIsOnDisplay: Bool {
            abs(window.width - screen.width) < 2 && abs(window.height - screen.height) < 2
        }

        public var isPortrait: Bool { window.height > window.width }

        /// The pose the hinge is in; `nil` when it cannot be read. Half open counts as tabletop, whichever way it stands.
        private var hingePose: Pose? {
            guard let hingeAngle else { return nil }
            let tolerance: CGFloat = 0.05
            if hingeAngle < tolerance { return .closed }
            return hingeAngle > .pi - tolerance ? .flat : .tabletop
        }

        /// Since Xcode 27.3 `screen` is always the display the app runs on; then only the hinge tells the poses apart.
        public func fits(_ pose: Pose?) -> Bool {
            guard appIsOnDisplay else { return false }
            if let pose, let hingePose, pose != hingePose { return false }
            switch pose {
            case .tabletop: return isPortrait
            case .flat: return !isPortrait
            case .closed, nil: return true
            }
        }

        /// `nil` when the shot may be taken; otherwise what is wrong and what to do.
        public func problem(display name: String, pose: Pose?) -> String? {
            guard !fits(pose) else { return nil }
            let sizes = "window \(Int(window.width))×\(Int(window.height)) pt, display \(Int(screen.width))×\(Int(screen.height)) pt"
            let now = "\(state(display: name)); \(sizes)"
            switch pose {
            case .closed:
                return "The iPhone Duo is not closed (\(now)). \(advice("Close it"))"
            case .tabletop:
                return "The iPhone Duo is not in tabletop pose (\(now)). \(advice("Set the preset \"Tabletop\""))"
            case .flat:
                return "The iPhone Duo is not opened flat (\(now)). \(advice("Open it flat"))"
            case nil:
                return "The app is not running on display \"\(name)\" (\(sizes)). Check the device's pose in DeviceHub."
            }
        }

        private func state(display name: String) -> String {
            guard appIsOnDisplay else { return "the app is not on display \"\(name)\"" }
            switch hingePose {
            case .closed: return "it is closed"
            case .flat: return isPortrait ? "it is opened flat, but the app is in portrait" : "it is opened flat"
            case .tabletop: return "it is half open at \(Int(((hingeAngle ?? 0) * 180 / .pi).rounded()))°"
            case nil: return isPortrait ? "it is in tabletop pose" : "it is opened flat"
            }
        }

        /// What to do about a pose the tests set themselves, if this Xcode lets them.
        private func advice(_ action: String) -> String {
            hingeAngle == nil
                ? "\(action) in DeviceHub, then run again. Only tests built with Xcode 27.3 or later fold it themselves."
                : "The tests could not fold it. Shut the simulator down, then run again."
        }
    }

    public enum Parsed: Equatable, Sendable {
        case shot(String)
        case otherVersion(Int)
    }

    /// Shot names: `^[A-Za-z0-9][A-Za-z0-9_-]*$` (ASCII only).
    public static func isValidShotName(_ name: String) -> Bool {
        guard let first = name.unicodeScalars.first, isAlphanumeric(first) else { return false }
        return name.unicodeScalars.allSatisfy { isAlphanumeric($0) || $0 == "_" || $0 == "-" }
    }

    public static func attachmentName(for shot: String) -> String {
        attachmentPrefix + shot
    }

    /// Reads a shot name from an attachment name. Accepts the bare name as well as
    /// the file-like form Xcode exports (`<name>_<index>_<UUID>.<ext>`).
    /// Returns `nil` for attachments that are not ours.
    public static func parse(attachmentName: String) -> Parsed? {
        // "sa2v<digits>__<rest>"
        let scalars = Array(attachmentName.unicodeScalars)
        guard attachmentName.hasPrefix("sa2v") else { return nil }
        var index = 4
        var digits = ""
        while index < scalars.count, scalars[index].properties.numericType != nil, scalars[index].isASCII {
            digits.unicodeScalars.append(scalars[index])
            index += 1
        }
        guard let version = Int(digits), attachmentName.dropFirst(4 + digits.count).hasPrefix("__") else {
            return nil
        }
        guard version == Self.version else { return .otherVersion(version) }

        var rest = String(attachmentName.dropFirst(4 + digits.count + 2))
        if rest.lowercased().hasSuffix(".png") { rest.removeLast(4) }
        rest = strippingExportSuffix(rest)
        return isValidShotName(rest) ? .shot(rest) : nil
    }

    /// Index into `XCUIScreen.screens` for a simulator display name: `primary` → 0, `primary-1` → 1, …
    /// (the order matches the display order of the device profile). `nil` if the name is not of that form.
    public static func screenIndex(forDisplay name: String) -> Int? {
        if name == "primary" { return 0 }
        let prefix = "primary-"
        guard name.hasPrefix(prefix) else { return nil }
        let digits = name.dropFirst(prefix.count)
        guard !digits.isEmpty, digits.unicodeScalars.allSatisfy({ $0 >= "0" && $0 <= "9" }) else { return nil }
        return Int(digits)
    }

    /// Index into `XCUIScreen.screens` of the display to capture. Since Xcode 27.3 (`activeFirst`) a device with two
    /// displays lists the one that is switched on first, whatever its name; `DisplayCheck` then tells whether the
    /// device is in the right pose.
    public static func captureIndex(forDisplay name: String, screenCount: Int, activeFirst: Bool) -> Int? {
        guard let index = screenIndex(forDisplay: name) else { return nil }
        return activeFirst && index < screenCount ? 0 : index
    }

    // MARK: - Helpers

    private static func isAlphanumeric(_ scalar: Unicode.Scalar) -> Bool {
        (scalar >= "0" && scalar <= "9") || (scalar >= "A" && scalar <= "Z") || (scalar >= "a" && scalar <= "z")
    }

    /// Removes a trailing `_<digits>_<UUID>` (36 hex/dash characters) if present.
    private static func strippingExportSuffix(_ name: String) -> String {
        let parts = name.split(separator: "_", omittingEmptySubsequences: false)
        guard parts.count >= 3 else { return name }
        let uuid = parts[parts.count - 1]
        let counter = parts[parts.count - 2]
        let looksLikeUUID = uuid.count == 36 && uuid.unicodeScalars.allSatisfy {
            $0 == "-" || ($0 >= "0" && $0 <= "9") || ($0 >= "A" && $0 <= "F") || ($0 >= "a" && $0 <= "f")
        }
        let looksLikeCounter = !counter.isEmpty && counter.unicodeScalars.allSatisfy { $0 >= "0" && $0 <= "9" }
        guard looksLikeUUID, looksLikeCounter else { return name }
        return parts.dropLast(2).joined(separator: "_")
    }
}
