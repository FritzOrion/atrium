import Core
import Dashboard
import ModuleKit
import Shell
import SwiftUI
import SyncTest

/// The sync test app: Atrium's own shell around made-up lists and notes, which sync through a service on this Mac.
/// It has no keychain, no owner details and none of Atrium's data. `make sync-test-app` and `make test-sync-app` run it.
@main
struct SyncTestApp: App {
    @State private var app = Self.model
    @Environment(\.scenePhase) private var scenePhase

    /// `@State` may evaluate its first value more than once, and only one model may open the database.
    private static let copy = SyncTestCopy(defaults: .standard)
    private static let model = makeModel()

    var body: some Scene {
        WindowGroup(id: AtriumSceneID.main) {
            RootView(app: app)
                .task { await Self.copy.start() }
        }
        .commands { AtriumCommands(app: app) }
        .onChange(of: scenePhase, initial: true) { _, phase in app.scenePhaseChanged(to: phase) }
        #if os(macOS)
        .defaultSize(width: 1100, height: 760)
        #else
        .backgroundTask(.appRefresh(AppModel.refreshTaskID)) { await app.refreshInBackground() }
        #endif

        #if os(macOS)
        Settings {
            SettingsView(app: app)
        }
        #endif
    }

    private static func makeModel() -> AppModel {
        var launch = LaunchOptions(defaults: .standard)
        launch.module = launch.module ?? copy.module.descriptor.id.rawValue
        do {
            return AppModel(
                registry: try ModuleRegistry(validating: [TodayModule(), copy.module]),
                owner: OwnerConfig(appDisplayName: "Atrium Sync Test"),
                launch: launch,
                sync: copy.sync
            )
        } catch {
            fatalError("The test app's module list is invalid: \(error)")
        }
    }
}
