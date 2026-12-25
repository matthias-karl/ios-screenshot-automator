import Foundation

/// The Xcode that builds and runs the tests, as far as the tool has to know it.
struct XcodeVersion: Equatable, Sendable {
    var major: Int
    var minor: Int

    init(major: Int, minor: Int) {
        self.major = major
        self.minor = minor
    }

    /// Reads the first line of `xcodebuild -version` ("Xcode 27.3").
    init?(xcodebuildOutput output: String) {
        guard let line = output.split(separator: "\n").first, line.hasPrefix("Xcode ") else { return nil }
        let numbers = line.dropFirst("Xcode ".count).split(separator: ".").map { Int($0) }
        guard let first = numbers.first, let major = first else { return nil }
        self.init(major: major, minor: numbers.count > 1 ? numbers[1] ?? 0 : 0)
    }

    /// Xcode 27.3 brought `XCUIHinge`: the tests close the iPhone Duo and open it flat themselves (`DuoHinge`).
    var foldsTheDuo: Bool { major > 27 || (major == 27 && minor >= 3) }

    /// `nil` when `xcodebuild` does not tell.
    static func current(shell: CommandRunning) -> XcodeVersion? {
        guard let result = try? shell.run("xcodebuild", ["-version"], environment: [:]), result.exitCode == 0 else { return nil }
        return XcodeVersion(xcodebuildOutput: result.stdoutString)
    }
}
