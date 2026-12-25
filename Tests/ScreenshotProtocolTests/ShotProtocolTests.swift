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
        // Run from Xcode without the tool: leave the device alone.
        #expect(ShotProtocol.requestedOrientation(landscape: nil, display: "primary") == nil)
    }

    @Test func openedDuoIsHeldUpright() {
        // Opened flat the inner display is landscape while the device is upright; a Duo still turned from an earlier run shows it in portrait.
        #expect(ShotProtocol.requestedOrientation(landscape: "0", display: "primary-1", pose: .flat) == .portrait)
        #expect(ShotProtocol.requestedOrientation(landscape: "1", display: "primary-1", pose: .flat) == .portrait)
        #expect(ShotProtocol.requestedOrientation(landscape: nil, display: "primary-1", pose: .flat) == nil)
    }

    @Test func tabletopIsTurnedOnItsSideWhenTheTestsFoldTheDuo() {
        // Half open and upright the fold runs down the middle (a book); on its side the device stands on the table.
        #expect(ShotProtocol.requestedOrientation(landscape: "0", display: "primary-1", pose: .tabletop, testsFold: true) == .landscape)
        // Posed by hand in DeviceHub (Xcode before 27.3): turning the device would undo the pose.
        #expect(ShotProtocol.requestedOrientation(landscape: "0", display: "primary-1", pose: .tabletop, testsFold: false) == nil)
        #expect(ShotProtocol.requestedOrientation(landscape: nil, display: "primary-1", pose: .tabletop, testsFold: true) == nil)
    }

    @Test func testsFoldTheDuoIntoEveryPose() {
        #expect(ShotProtocol.Pose.closed.hingeAngle == 0)
        #expect(ShotProtocol.Pose.flat.hingeAngle == .pi)
        // The angle of DeviceHub's preset "Tabletop".
        #expect(abs(ShotProtocol.Pose.tabletop.hingeAngle * 180 / .pi - 128) < 0.001)
    }

    @Test func tabletopImageIsOnlyUpsideDownBeforeXcode273() {
        // Xcode 27.1 returned the tabletop upside down and still said "up"; since 27.3 "up" is true.
        #expect(ShotProtocol.isUpsideDown(pose: .tabletop, reportedUp: true, testsFold: false))
        #expect(!ShotProtocol.isUpsideDown(pose: .tabletop, reportedUp: true, testsFold: true))
        // A reported turn is handled by redrawing with it.
        #expect(!ShotProtocol.isUpsideDown(pose: .tabletop, reportedUp: false, testsFold: false))
        #expect(!ShotProtocol.isUpsideDown(pose: .flat, reportedUp: true, testsFold: false))
        #expect(!ShotProtocol.isUpsideDown(pose: nil, reportedUp: true, testsFold: false))
    }

    @Test func openedDuoIsNotTakenForAClosedOne() throws {
        // Since Xcode 27.3 the first screen is the one the app runs on, so window and display always agree: only the hinge tells.
        let inner = CGSize(width: 951, height: 669), outer = CGSize(width: 466, height: 678)
        let opened = ShotProtocol.DisplayCheck(window: inner, screen: inner, hingeAngle: .pi)
        #expect(!opened.fits(.closed))
        #expect(opened.fits(.flat))
        #expect(try #require(opened.problem(display: "primary", pose: .closed)).contains("not closed (it is opened flat"))
        let closed = ShotProtocol.DisplayCheck(window: outer, screen: outer, hingeAngle: 0)
        #expect(closed.fits(.closed))
        #expect(!closed.fits(.tabletop))
        #expect(try #require(closed.problem(display: "primary-1", pose: .flat)).contains("not opened flat (it is closed"))
    }

    @Test func halfOpenIsNeitherFlatNorClosed() throws {
        let landscape = CGSize(width: 951, height: 669), portrait = CGSize(width: 669, height: 951)
        // 128° without the tabletop orientation: still landscape, but not flat.
        let half = ShotProtocol.DisplayCheck(window: landscape, screen: landscape, hingeAngle: 128 * .pi / 180)
        #expect(!half.fits(.flat))
        #expect(!half.fits(.closed))
        #expect(!half.fits(.tabletop))
        #expect(try #require(half.problem(display: "primary-1", pose: .flat)).contains("half open at 128°"))
        #expect(ShotProtocol.DisplayCheck(window: portrait, screen: portrait, hingeAngle: 128 * .pi / 180).fits(.tabletop))
    }

    @Test func wrongPoseSaysWhoHasToFold() throws {
        let outer = CGSize(width: 466, height: 678), inner = CGSize(width: 669, height: 951)
        // No hinge angle: built with an Xcode that cannot fold the Duo.
        let olderXcode = try #require(ShotProtocol.DisplayCheck(window: outer, screen: inner).problem(display: "primary-1", pose: .flat))
        #expect(olderXcode.contains("Xcode 27.3"))
        #expect(olderXcode.contains("DeviceHub"))
        let didNotFollow = try #require(ShotProtocol.DisplayCheck(window: outer, screen: outer, hingeAngle: 0).problem(display: "primary-1", pose: .flat))
        #expect(!didNotFollow.contains("DeviceHub"))
        #expect(didNotFollow.contains("Shut the simulator down"))
        // The same for the tabletop.
        let olderTabletop = try #require(ShotProtocol.DisplayCheck(window: outer, screen: inner).problem(display: "primary-1", pose: .tabletop))
        #expect(olderTabletop.contains("Tabletop") && olderTabletop.contains("DeviceHub") && olderTabletop.contains("Xcode 27.3"))
        let tabletop = try #require(ShotProtocol.DisplayCheck(window: outer, screen: outer, hingeAngle: 0).problem(display: "primary-1", pose: .tabletop))
        #expect(!tabletop.contains("DeviceHub"))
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

    @Test func activeDisplayComesFirstSinceXcode273() {
        #expect(ShotProtocol.captureIndex(forDisplay: "primary-1", screenCount: 2, activeFirst: true) == 0)
        #expect(ShotProtocol.captureIndex(forDisplay: "primary", screenCount: 2, activeFirst: true) == 0)
        // Older Xcode: in the order of the device profile.
        #expect(ShotProtocol.captureIndex(forDisplay: "primary-1", screenCount: 2, activeFirst: false) == 1)
        // A second display on a device with one stays out of range, so that `shot()` reports it.
        #expect(ShotProtocol.captureIndex(forDisplay: "primary-1", screenCount: 1, activeFirst: true) == 1)
        #expect(ShotProtocol.captureIndex(forDisplay: "external-0", screenCount: 2, activeFirst: true) == nil)
    }

    @Test func unknownNamesHaveNoIndex() {
        #expect(ShotProtocol.screenIndex(forDisplay: "external-0") == nil)
        #expect(ShotProtocol.screenIndex(forDisplay: "primary-") == nil)
        #expect(ShotProtocol.screenIndex(forDisplay: "primary--1") == nil)
        #expect(ShotProtocol.screenIndex(forDisplay: "") == nil)
    }
}
