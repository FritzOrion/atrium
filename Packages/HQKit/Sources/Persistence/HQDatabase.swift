import Foundation
import SQLiteData

/// Opens HQ's database: a SQLiteData database whose synced tables are sealed before they sync (ADR 0017).
public enum HQDatabase {
    /// Opens the database at `url`, creating it if needed, and gets it ready:
    /// 1. It runs the migrations it hasn't run yet: HQ's own first, then `migrator`'s.
    /// 2. It checks the synced tables against `mirror`, and creates their triggers on the connection that
    ///    writes.
    /// 3. With the key, it opens the rows that waited for it (`SealedMirror.openWaitingRows(in:)`).
    ///
    /// Usually nothing waits, and it's quick. But when thousands of rows wait, such as on a new device whose
    /// key arrived late, opening them takes seconds, so don't call this on the main thread.
    ///
    /// In previews and tests SQLiteData opens a new temporary database instead of the one at `url`, so
    /// they never touch the owner's data.
    ///
    /// - Parameters:
    ///   - url: The database file. Its folder must already exist.
    ///   - keys: The keys for sealing and opening synced values. They may arrive later.
    ///   - migrator: The schema's migrations. Migrations only ever add to the schema (CLAUDE.md), so the
    ///     database is never erased when they change, not even in debug builds.
    ///   - mirror: The synced tables. Every table whose name starts with `sealed` must be one of them.
    /// - Throws: `SyncSchemaError` if `mirror` doesn't match the schema, or the error that stopped the
    ///   database from opening or migrating.
    public static func open(
        at url: URL,
        keys: SealingKeys,
        migrator: DatabaseMigrator,
        mirror: SealedMirror
    ) throws -> any DatabaseWriter {
        let database = try SQLiteData.defaultDatabase(
            path: url.path(percentEncoded: false),
            configuration: configuration(keys: keys)
        )
        try persistenceMigrator.migrate(database)
        try migrator.migrate(database)
        try database.write { db in
            try mirror.install(in: db)
            if keys.keyring != nil {
                try mirror.openWaitingRows(in: db)
            }
        }
        return database
    }

    /// The settings for every connection to an HQ database. `open(at:keys:migrator:mirror:)` uses them, and so
    /// can a test or preview that needs a database of its own.
    ///
    /// They never log statements: SQL with its values bound would put personal content in the logs
    /// (CLAUDE.md rule 6).
    public static func configuration(keys: SealingKeys) -> Configuration {
        var configuration = Configuration()
        configuration.prepareDatabase { db in
            SealingFunctions.install(in: db, keys: keys)
            WriteOrigin.install(in: db)
        }
        return configuration
    }

    /// The migrations for HQ's own tables, which run before the app's. Like the app's, they only ever add.
    static var persistenceMigrator: DatabaseMigrator {
        var migrator = DatabaseMigrator()
        // The rows waiting to be opened (`SealedMirror`), by sealed table and ID. It's local: it never syncs.
        migrator.registerMigration("Persistence: create unopenedRows") { db in
            try db.execute(
                sql: """
                    CREATE TABLE "unopenedRows" (
                        "tableName" TEXT NOT NULL,
                        "id" TEXT NOT NULL,
                        PRIMARY KEY ("tableName", "id")
                    ) STRICT, WITHOUT ROWID
                    """
            )
        }
        return migrator
    }
}
