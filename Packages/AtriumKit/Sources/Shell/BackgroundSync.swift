#if os(iOS)
import BackgroundTasks
import Core
import Sync
import UIKit

/// Syncing while Atrium isn't on the screen of an iPhone or iPad: once as it leaves, and when iOS lets it refresh.
extension AppModel {
    /// The name of Atrium's background refresh. `Info.plist` lists it too, or iOS refuses it.
    public nonisolated static let refreshTaskID = "\(Bundle.main.bundleIdentifier ?? "").sync"

    /// Sends what's left, in the time iOS gives an app that leaves the screen, and asks for a refresh later.
    func leaveScreen() {
        guard let sync else { return }
        let time = BackgroundTime()
        let sending = Task {
            async let asked: Void = Self.askForRefresh()
            await sync.syncBeforeSleep()
            await asked
            time.end()
        }
        time.begin { sending.cancel() }
    }

    /// iOS lets Atrium run for a moment. If time runs out, it cancels the task, and this returns at once.
    public func refreshInBackground() async {
        guard let sync else { return }
        async let asked: Void = Self.askForRefresh()
        await encryption?.start()
        // The keychain may have been locked when Atrium started.
        await encryption?.refresh()
        await sync.syncInBackground()
        await asked
    }

    /// iOS decides when, from how often the owner opens Atrium. It may answer late, so nothing waits for it on the main thread.
    @concurrent private nonisolated static func askForRefresh() async {
        let request = BGAppRefreshTaskRequest(identifier: refreshTaskID)
        do {
            try await BGTaskScheduler.shared.submitTaskRequest(request)
        } catch {
            // The owner can turn Background App Refresh off, and a simulator has none.
            Log.sync.notice("No background refresh: \((error as NSError).code, privacy: .public)")
        }
    }
}

/// The time that iOS gives an app to finish something after it leaves the screen, about half a minute.
@MainActor
private final class BackgroundTime {
    private var id = UIBackgroundTaskIdentifier.invalid

    /// - Parameter runsOut: Called just before iOS suspends Atrium. The time ends with it.
    func begin(runsOut: @escaping @MainActor () -> Void) {
        id = UIApplication.shared.beginBackgroundTask(withName: "Sync") {
            runsOut()
            self.end()
        }
    }

    func end() {
        guard id != .invalid else { return }
        UIApplication.shared.endBackgroundTask(id)
        id = .invalid
    }
}
#endif
