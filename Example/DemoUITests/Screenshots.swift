import XCTest
import ScreenshotAutomator

final class Screenshots: ScreenshotTestCase {

    /// SwiftUI's `TabView` ignores an `accessibilityIdentifier` on its tabs (it ends up on the tab's content),
    /// but the system exposes each tab button's SF Symbol name as its identifier on iPhone, iPad and iPhone Duo.
    /// The demo therefore gives every tab a symbol of its own (not used elsewhere) and taps it by name,
    /// which is independent of the language.
    private enum Tab { static let home = "house.fill", items = "list.bullet", settings = "gearshape.fill" }

    func testTabs() throws {
        try XCTSkipIf(isTabletop, "The tabletop pose gets its own screen.")
        launch()
        shot("01_Home")
        tap(id: Tab.items)
        shot("02_Items")
        tap(id: Tab.settings)
        shot("04_Settings")
    }

    func testDetail() throws {
        try XCTSkipIf(isTabletop, "The tabletop pose gets its own screen.")
        launch(extraArguments: ["-SCREEN", "detail"])
        shot("03_Detail")
    }

    /// Only for `iphone-duo-tabletop` (the iPhone Duo half open on the table, set in DeviceHub).
    func testTabletop() throws {
        try XCTSkipUnless(isTabletop, "Only in the iPhone Duo's tabletop pose.")
        launch(extraArguments: ["-SCREEN", "tabletop"])
        shot("05_Tabletop")
    }
}
