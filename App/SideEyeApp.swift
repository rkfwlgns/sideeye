import SwiftUI
import SideEyeCore

@main
struct SideEyeApp: App {
    @State private var model = AppModel()
    @AppStorage(Personality.storageKey) private var personalityRaw = Personality.sideEye.rawValue

    private var personality: Personality { Personality(rawValue: personalityRaw) ?? .sideEye }

    var body: some Scene {
        WindowGroup("SideEye") {
            RootView()
                .environment(model)
                .environment(\.personality, personality)
                .task { await model.load() }
                .task { await model.autoRefresh() }
                .frame(minWidth: 980, minHeight: 620)
        }
        .commands {
            CommandGroup(after: .appSettings) {
                Button("Set Up SideEye…") { model.isShowingSetup = true }
            }
            CommandGroup(before: .help) {
                HowItWorksMenuButton()
                Button("Setup Assistant…") { model.isShowingSetup = true }
                Divider()
            }
            CommandGroup(after: .newItem) {
                Button("Refresh") { Task { await model.load() } }
                    .keyboardShortcut("r")
            }
        }

        Window("How SideEye Works", id: HowItWorksView.windowID) {
            HowItWorksView()
                .environment(\.personality, personality)
        }
        .windowResizability(.contentSize)

        Settings {
            SettingsView()
                .environment(model)
                .environment(\.personality, personality)
        }
    }
}
