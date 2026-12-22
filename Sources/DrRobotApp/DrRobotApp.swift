import SwiftUI
import DrRobotCore

@main
struct DrRobotApp: App {
    @StateObject private var model = AppModel()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(model)
                .frame(minWidth: 1024, minHeight: 700)
        }
        .commands {
            // Dr Robot has no documents; "New Window" would only confuse.
            CommandGroup(replacing: .newItem) {}
        }
    }
}
