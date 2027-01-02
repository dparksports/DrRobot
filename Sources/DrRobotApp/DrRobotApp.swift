import SwiftUI
import DrRobotCore

@main
struct DrRobotApp: App {
    @StateObject private var model = AppModel()
    @AppStorage("appearanceMode") private var appearanceMode: AppearanceMode = .system

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(model)
                .preferredColorScheme(appearanceMode.colorScheme)
                .frame(minWidth: 1024, minHeight: 700)
        }
        .commands {
            // Dr Robot has no documents; "New Window" would only confuse.
            CommandGroup(replacing: .newItem) {}
        }
    }
}
