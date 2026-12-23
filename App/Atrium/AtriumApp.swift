import AppModules
import Core
import Encryption
import Shell
import SwiftUI

/// Atrium's entry point. The app target stays thin: everything else lives in AtriumKit.
@main
struct AtriumApp: App {
    @State private var app = Self.makeModel()

    var body: some Scene {
        WindowGroup(id: AtriumSceneID.main) {
            RootView(app: app)
        }
        .commands { AtriumCommands(app: app) }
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

    /// Makes the app's model. It has no side effects: Atrium's database opens once a window appears.
    private static func makeModel() -> AppModel {
        let launch = LaunchOptions(defaults: .standard)
        return AppModel(
            registry: AppModules.makeRegistry(),
            // Screenshots use generic details, so they never show the owner's name.
            owner: launch.usesGenericOwner ? .generic : OwnerConfig(bundle: .main),
            launch: launch,
            // Screenshots use a made-up key and a throwaway database, never the owner's.
            encryption: EncryptionDemo(launchValue: launch.encryption).map { EncryptionModel.demo($0) }
                ?? EncryptionModel.live()
        )
    }
}
