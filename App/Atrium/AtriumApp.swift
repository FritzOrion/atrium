import AppModules
import Core
import Encryption
import Persistence
import Shell
import SwiftUI
import Sync

/// Atrium's entry point. The app target stays thin: everything else lives in AtriumKit.
@main
struct AtriumApp: App {
    @State private var app = Self.makeModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup(id: AtriumSceneID.main) {
            RootView(app: app)
        }
        .commands { AtriumCommands(app: app) }
        // Here, the phase covers every window.
        .onChange(of: scenePhase, initial: true) { _, phase in app.scenePhaseChanged(to: phase) }
        #if os(macOS)
        .defaultSize(width: 1360, height: 900)
        #else
        .backgroundTask(.appRefresh(AppModel.refreshTaskID)) { await app.refreshInBackground() }
        #endif

        #if os(macOS)
        Settings {
            SettingsView(app: app)
        }

        MenuBarExtra(app.owner.appDisplayName, image: "MenuBarSymbol") {
            MenuBarContent(app: app)
        }
        #endif
    }

    /// Makes the app's model. It has no side effects: Atrium's database opens once a window appears.
    private static func makeModel() -> AppModel {
        let launch = LaunchOptions(defaults: .standard)
        // Screenshots use generic details, so they never show the owner's name.
        let owner = launch.usesGenericOwner ? .generic : OwnerConfig(bundle: .main)
        // A demo of sync comes with one of encryption, so neither touches the owner's keys, database or service.
        let syncDemo = SyncDemo(launchValue: launch.sync)
        let encryptionDemo =
            EncryptionDemo(launchValue: launch.encryption) ?? syncDemo.map { $0 == .waiting ? .banner : .ready }
        let database = SharedDatabase()
        let sync: SyncModel? =
            syncDemo.map { .demo($0) }
            ?? (encryptionDemo == nil ? owner.syncHost.flatMap { .live(database: database, host: $0) } : nil)
        return AppModel(
            registry: AppModules.makeRegistry(),
            owner: owner,
            launch: launch,
            encryption: encryptionDemo.map { .demo($0) }
                ?? .live(database: database, keyCopies: sync?.access?.keyCopies),
            sync: sync
        )
    }
}
