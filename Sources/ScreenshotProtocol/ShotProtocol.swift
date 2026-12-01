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

    /// iPhone Duo poses, set by a human in DeviceHub (a freshly booted Duo is closed). `shot()` refuses to capture
    /// in another pose.
    public enum Pose: String, Sendable {
        /// Closed: the app runs on the outer display.
        case closed
        /// Opened flat: the inner display shows the app in landscape.
        case flat
        /// Half open, standing on the table: the inner display shows the app in portrait, the fold runs across it.
        case tabletop
    }

    public enum Orientation: Sendable {
        case portrait, landscape
    }

    /// How `launch()` turns the device before the app starts. Only the main display is turned: the inner display
    /// of an iPhone Duo follows its pose. Without `SA2_LANDSCAPE` (a run started in Xcode) the device stays as it is.
    public static func requestedOrientation(landscape: String?, display: String?) -> Orientation? {
        switch landscape {
        case "1": return .landscape
        case "0": return (display ?? "primary") == "primary" ? .portrait : nil
        default: return nil
        }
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

        public init(window: CGSize, screen: CGSize) {
            self.window = window
            self.screen = screen
        }

        public var appIsOnDisplay: Bool {
            abs(window.width - screen.width) < 2 && abs(window.height - screen.height) < 2
        }

        public var isPortrait: Bool { window.height > window.width }

        public func fits(_ pose: Pose?) -> Bool {
            guard appIsOnDisplay else { return false }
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
            let elsewhere = "the app is not on display \"\(name)\""
            switch pose {
            case .closed:
                return "The iPhone Duo is not closed (\(elsewhere); \(sizes)). Close it in DeviceHub, then run again."
            case .tabletop:
                let now = appIsOnDisplay ? "it is opened flat" : elsewhere
                return "The iPhone Duo is not in tabletop pose (\(now); \(sizes)). Set it to the tabletop pose in DeviceHub (preset \"Tabletop\"), then run again."
            case .flat:
                let now = appIsOnDisplay ? "it is in tabletop pose" : elsewhere
                return "The iPhone Duo is not opened flat (\(now); \(sizes)). Open it flat in DeviceHub, then run again."
            case nil:
                return "The app is not running on display \"\(name)\" (\(sizes)). Check the device's pose in DeviceHub."
            }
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
