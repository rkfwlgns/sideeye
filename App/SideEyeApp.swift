import SwiftUI
import SideEyeCore

@main
struct SideEyeApp: App {
    @State private var model = AppModel()

    var body: some Scene {
        WindowGroup("SideEye") {
            RootView()
                .environment(model)
                .task { await model.load() }
                .frame(minWidth: 980, minHeight: 620)
        }
        .commands {
            CommandGroup(after: .appSettings) {
                Button("Set Up SideEye…") { model.isShowingSetup = true }
            }
            CommandGroup(before: .help) {
                Button("Setup Assistant…") { model.isShowingSetup = true }
                Divider()
            }
            CommandGroup(after: .newItem) {
                Button("Refresh") { Task { await model.load() } }
                    .keyboardShortcut("r")
            }
        }

        Settings {
            SettingsView()
                .environment(model)
        }
    }
}
