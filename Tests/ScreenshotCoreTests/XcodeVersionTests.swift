import Testing
@testable import ScreenshotCore

@Suite struct XcodeVersionTests {
    @Test func readsTheVersionLine() {
        #expect(XcodeVersion(xcodebuildOutput: "Xcode 27.3\nBuild version 27C47\n") == XcodeVersion(major: 27, minor: 3))
        #expect(XcodeVersion(xcodebuildOutput: "Xcode 27.3.1\nBuild version 27C99") == XcodeVersion(major: 27, minor: 3))
        #expect(XcodeVersion(xcodebuildOutput: "Xcode 28\nBuild version 28A1") == XcodeVersion(major: 28, minor: 0))
    }

    @Test func unreadableOutputIsNoVersion() {
        #expect(XcodeVersion(xcodebuildOutput: "") == nil)
        #expect(XcodeVersion(xcodebuildOutput: "xcode-select: error: tool 'xcodebuild' requires Xcode") == nil)
    }

    @Test func foldsTheDuoSince273() {
        #expect(!XcodeVersion(major: 26, minor: 4).foldsTheDuo)
        #expect(!XcodeVersion(major: 27, minor: 2).foldsTheDuo)
        #expect(XcodeVersion(major: 27, minor: 3).foldsTheDuo)
        #expect(XcodeVersion(major: 28, minor: 0).foldsTheDuo)
    }
}
