import AppModules
import Core
import Shell
import SwiftUI

/// HQ's entry point. The app target stays thin: everything else lives in HQKit.
@main
struct HQApp: App {
    @State private var app = Self.makeModel()

    var body: some Scene {
        WindowGroup(id: HQSceneID.main) {
            RootView(app: app)
        }
        .commands { HQCommands(app: app) }
        #if os(macOS)
        .defaultSize(width: 1360, height: 900)
        #endif

        #if os(macOS)
        Settings {
            SettingsView(app: app)
        }

        MenuBarExtra(app.owner.appDisplayName, systemImage: "square.grid.2x2.fill") {
            MenuBarContent(app: app)
        }
        #endif
    }

    private static func makeModel() -> AppModel {
        let launch = LaunchOptions(defaults: .standard)
        return AppModel(
            registry: AppModules.makeRegistry(),
            // Screenshots use generic details, so they never show the owner's name.
            owner: launch.usesGenericOwner ? .generic : OwnerConfig(bundle: .main),
            launch: launch
        )
    }
}
