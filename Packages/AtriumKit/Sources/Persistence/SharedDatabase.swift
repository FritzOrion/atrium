import Foundation
import GRDB

/// Atrium's database, opened once for the parts of Atrium that use it: `Encryption`, which brings its keys, and `Sync`.
public actor SharedDatabase {
    /// The open database, with the keys and the synced tables it was opened with.
    public struct Opened: Sendable {
        public let database: any DatabaseWriter
        public let keys: SealingKeys
        public let mirror: SealedMirror

        public init(database: any DatabaseWriter, keys: SealingKeys, mirror: SealedMirror) {
            self.database = database
            self.keys = keys
            self.mirror = mirror
        }
    }

    private let url: @Sendable () throws -> URL
    private let keys: SealingKeys
    private let migrator: DatabaseMigrator
    private let mirror: SealedMirror
    private var opened: Opened?

    /// Nothing opens until the first `open()`.
    ///
    /// - Parameters:
    ///   - url: Where the database is. It's read when the database opens.
    ///   - keys: The keys to open it with. Atrium's arrive later (`KeyManager`).
    ///   - migrator: The app's migrations. Atrium has none of its own yet: modules add theirs from Phase 1.
    ///   - mirror: The synced tables. There are none yet.
    public init(
        at url: @escaping @Sendable () throws -> URL = AtriumDatabase.defaultURL,
        keys: SealingKeys = SealingKeys(),
        migrator: DatabaseMigrator = DatabaseMigrator(),
        mirror: SealedMirror = SealedMirror([])
    ) {
        self.url = url
        self.keys = keys
        self.migrator = migrator
        self.mirror = mirror
    }

    /// Opens the database the first time, off the main thread, and gives the same one from then on. After a failure, the
    /// next call tries again.
    public func open() throws -> Opened {
        if let opened { return opened }
        let database = try AtriumDatabase.open(at: url(), keys: keys, migrator: migrator, mirror: mirror)
        let new = Opened(database: database, keys: keys, mirror: mirror)
        opened = new
        return new
    }
}
