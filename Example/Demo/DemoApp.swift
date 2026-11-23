import SwiftUI

@main
struct DemoApp: App {
    var body: some Scene {
        WindowGroup {
            if LaunchOptions.screen == "tabletop" {
                TabletopView()
            } else {
                RootView()
            }
        }
    }
}
