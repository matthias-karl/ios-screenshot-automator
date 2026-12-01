import CoreGraphics
import Testing
@testable import ScreenshotProtocol

@Suite struct ShotProtocolTests {
    @Test func attachmentNameAddsPrefix() {
        #expect(ShotProtocol.attachmentName(for: "01_Home") == "sa2v2__01_Home")
    }

    @Test func parsesBareName() {
        #expect(ShotProtocol.parse(attachmentName: "sa2v2__01_Home") == .shot("01_Home"))
    }

    @Test func parsesXcodeExportedName() {
        let exported = "sa2v2__01_Home_0_5F2C1E9A-1B2C-4D3E-8F90-123456789ABC.png"
        #expect(ShotProtocol.parse(attachmentName: exported) == .shot("01_Home"))
    }

    @Test func reportsOtherProtocolVersion() {
        #expect(ShotProtocol.parse(attachmentName: "sa2v3__x") == .otherVersion(3))
    }

    @Test func ignoresForeignAttachments() {
        #expect(ShotProtocol.parse(attachmentName: "Screenshot_1") == nil)
    }

    @Test func poseTravelsAsEnvironmentValue() {
        #expect(ShotProtocol.Env.pose == "SA2_POSE")
        #expect(ShotProtocol.Pose(rawValue: "tabletop") == .tabletop)
        #expect(ShotProtocol.Pose(rawValue: "flat") == .flat)
        #expect(ShotProtocol.Pose(rawValue: "") == nil)
    }

    @Test func closedIsAPoseToo() {
        #expect(ShotProtocol.Pose(rawValue: "closed") == .closed)
    }

    @Test func everyDisplayOfATwoDisplayDeviceIsChecked() {
        // The opened Duo leaves the outer display (index 0) dark: it must be checked as well.
        #expect(ShotProtocol.needsDisplayCheck(screenCount: 2))
        #expect(!ShotProtocol.needsDisplayCheck(screenCount: 1))
    }

    @Test func outerDisplayOfAnOpenedDuoIsRefused() throws {
        let inner = CGSize(width: 669, height: 951), outer = CGSize(width: 466, height: 678)
        let opened = ShotProtocol.DisplayCheck(window: inner, screen: outer)
        let problem = try #require(opened.problem(display: "primary", pose: .closed))
        #expect(problem.contains("not closed"))
        #expect(problem.contains("DeviceHub"))
        #expect(ShotProtocol.DisplayCheck(window: outer, screen: outer).problem(display: "primary", pose: .closed) == nil)
    }

    @Test func innerDisplayPosesAreTold() throws {
        let portrait = CGSize(width: 669, height: 951), landscape = CGSize(width: 951, height: 669)
        let tabletop = ShotProtocol.DisplayCheck(window: portrait, screen: portrait)
        #expect(tabletop.problem(display: "primary-1", pose: .tabletop) == nil)
        #expect(try #require(tabletop.problem(display: "primary-1", pose: .flat)).contains("not opened flat"))
        let flat = ShotProtocol.DisplayCheck(window: landscape, screen: landscape)
        #expect(flat.problem(display: "primary-1", pose: .flat) == nil)
        #expect(try #require(flat.problem(display: "primary-1", pose: .tabletop)).contains("not in tabletop pose"))
        // Unknown device without a pose: only "is the app on this display".
        let elsewhere = ShotProtocol.DisplayCheck(window: portrait, screen: CGSize(width: 466, height: 678))
        #expect(try #require(elsewhere.problem(display: "primary", pose: nil)).contains("not running on display \"primary\""))
    }

    @Test func mainDisplayIsTurnedToTheRequestedOrientation() {
        #expect(ShotProtocol.requestedOrientation(landscape: "1", display: "primary") == .landscape)
        // A simulator left in landscape must come back to portrait for portrait sizes.
        #expect(ShotProtocol.requestedOrientation(landscape: "0", display: "primary") == .portrait)
        #expect(ShotProtocol.requestedOrientation(landscape: "0", display: nil) == .portrait)
        // The Duo's inner display follows its pose.
        #expect(ShotProtocol.requestedOrientation(landscape: "0", display: "primary-1") == nil)
        // Run from Xcode without the tool: leave the device alone.
        #expect(ShotProtocol.requestedOrientation(landscape: nil, display: "primary") == nil)
    }

    @Test func validatesShotNames() {
        #expect(ShotProtocol.isValidShotName("01_Home-dark"))
        #expect(!ShotProtocol.isValidShotName("a b"))
        #expect(!ShotProtocol.isValidShotName("../x"))
        #expect(!ShotProtocol.isValidShotName(""))
    }
}

@Suite struct DisplaySelectionTests {
    @Test func displayNamesMapToScreenIndices() {
        #expect(ShotProtocol.screenIndex(forDisplay: "primary") == 0)
        #expect(ShotProtocol.screenIndex(forDisplay: "primary-1") == 1)
        #expect(ShotProtocol.screenIndex(forDisplay: "primary-12") == 12)
    }

    @Test func unknownNamesHaveNoIndex() {
        #expect(ShotProtocol.screenIndex(forDisplay: "external-0") == nil)
        #expect(ShotProtocol.screenIndex(forDisplay: "primary-") == nil)
        #expect(ShotProtocol.screenIndex(forDisplay: "primary--1") == nil)
        #expect(ShotProtocol.screenIndex(forDisplay: "") == nil)
    }
}
