import Core
import Foundation
import ModuleKit
import Persistence
import SwiftUI
import Sync

/// One copy of the sync test app: its own database, the made-up key that all copies share, and the sync service that runs
/// on this Mac. It never touches Atrium's data, its keys or a real service.
@MainActor
public struct SyncTestCopy {
    public let sync: SyncModel
    public let module: any AtriumModule
    /// What drives this copy instead of a person, for `make test-sync-app`.
    private let driver: Driver?

    /// The service's port when a person tries the app. `scripts/sync-app.py` runs it there.
    static let port = 8790

    /// The script's launch arguments are `-SyncTestFolder <path>`, for the database and what the script and the copy say to
    /// each other, and `-SyncTestPort <port>`.
    public init(defaults: UserDefaults) {
        let folder = defaults.string(forKey: "SyncTestFolder").map { URL(filePath: $0, directoryHint: .isDirectory) }
        let port = defaults.integer(forKey: "SyncTestPort")
        let database = MadeUpData.database { try Self.databaseURL(in: folder) }
        sync = .live(database: database, url: Self.serviceURL(port: port == 0 ? Self.port : port))
        driver = folder.map { [sync] in Driver(folder: $0, database: database, sync: sync) }
        module = SyncTestModule(database: database, sync: sync, watch: driver?.watch)
    }

    /// Follows the script for as long as the app runs, or shows the app to the person who opened it. The Mac doesn't bring an
    /// app to the front if a script started it.
    public func start() async {
        if let driver { await driver.start() } else { Self.comeToFront() }
    }

    static func comeToFront() {
        #if os(macOS)
        NSApplication.shared.activate(ignoringOtherApps: true)
        #endif
    }

    /// `App/SyncTest/Support/Info.plist` allows plain HTTP to this name and to nothing else.
    static func serviceURL(port: Int) -> URL {
        var service = URLComponents()
        (service.scheme, service.host, service.port) = ("http", "localhost", port)
        guard let url = service.url else { preconditionFailure("\(port) isn't a port") }
        return url
    }

    /// The database, in `folder` or in a folder of the test app's own.
    nonisolated static func databaseURL(in folder: URL?) throws -> URL {
        let folder =
            folder ?? .applicationSupportDirectory.appending(path: "Atrium Sync Test", directoryHint: .isDirectory)
        try DeviceFolder.prepare(folder)
        return folder.appending(path: "Notes.sqlite")
    }
}
