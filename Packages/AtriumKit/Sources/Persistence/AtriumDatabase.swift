import Core
import Foundation
import SQLiteData

/// Opens Atrium's database: a SQLiteData database whose synced tables are sealed before they sync (ADR 0017).
public enum AtriumDatabase {
    /// Opens the database at `url`, creating it if needed, and gets it ready:
    /// 1. It runs the migrations it hasn't run yet: Atrium's own first, then `migrator`'s.
    /// 2. It checks the synced tables against `mirror`, creates their triggers on the connection that writes, and
    ///    creates the views that leave out what's in the trash.
    /// 3. It has SQLite's log copied back in the background (`LogCopier`), until the database closes.
    ///
    /// It doesn't open the rows that wait for a key. `KeyManager` does that in the background, in batches,
    /// because thousands of rows can wait, such as on a new device whose key arrived late.
    ///
    /// Opening a file and migrating it can take a moment, so don't call this on the main thread.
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
        }
        try database.writeWithoutTransaction { db in
            try LogCopier.install(in: db, path: database.path)
        }
        return database
    }

    /// The settings for every connection to an Atrium database. `open(at:keys:migrator:mirror:)` uses them, and so
    /// can a test or preview that needs a database of its own.
    ///
    /// They never log statements: SQL with its values bound would put personal content in the logs
    /// (CLAUDE.md rule 6).
    public static func configuration(keys: SealingKeys) -> Configuration {
        var configuration = Configuration()
        configuration.prepareDatabase { db in
            SealingFunctions.install(in: db, keys: keys)
            WriteOrigin.install(in: db)
            ChangeLog.install(in: db)
        }
        return configuration
    }

    /// The migrations for Atrium's own tables, which run before the app's. Like the app's, they only ever add.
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
        // The locked copies of the keys (`KeyCopies`), usually one. They go to the sync service as they are, because a recovery
        // code has locked them already. Its shape follows the rules for synced tables, except that it has no trash.
        migrator.registerMigration("Persistence: create keyBackup") { db in
            try db.execute(
                sql: """
                    CREATE TABLE "keyBackup" (
                        "id" TEXT PRIMARY KEY NOT NULL ON CONFLICT REPLACE DEFAULT (uuid()),
                        "lockedKeys" TEXT NOT NULL DEFAULT '',
                        "madeAt" REAL NOT NULL DEFAULT 0
                    ) STRICT
                    """
            )
        }
        // The rows erased for good (`SealedMirror`), by sealed table and ID.
        migrator.registerMigration("Persistence: create erasedRows") { db in
            try db.execute(
                sql: """
                    CREATE TABLE "erasedRows" (
                        "tableName" TEXT NOT NULL,
                        "id" TEXT NOT NULL,
                        PRIMARY KEY ("tableName", "id")
                    ) STRICT, WITHOUT ROWID
                    """
            )
        }
        // The last edit of each field (`ChangeLog`). The index holds only what the sync service doesn't have, so finding
        // what to send never reads the whole table.
        migrator.registerMigration("Persistence: create versions") { db in
            try db.execute(
                sql: """
                    CREATE TABLE "versions" (
                        "tableName" TEXT NOT NULL,
                        "id" TEXT NOT NULL,
                        "columnName" TEXT NOT NULL,
                        "time" TEXT NOT NULL,
                        "base" TEXT NOT NULL,
                        "state" INTEGER NOT NULL,
                        PRIMARY KEY ("tableName", "id", "columnName")
                    ) STRICT, WITHOUT ROWID;
                    CREATE INDEX "versions_unsent" ON "versions"("tableName", "id") WHERE "state" <> 0;
                    """
            )
        }
        // When each row was erased, the edits its author had seen, and whether the sync service has the erase.
        migrator.registerMigration("Persistence: record erases in erasedRows") { db in
            try db.execute(
                sql: """
                    ALTER TABLE "erasedRows" ADD COLUMN "time" TEXT NOT NULL DEFAULT '';
                    ALTER TABLE "erasedRows" ADD COLUMN "seen" TEXT NOT NULL DEFAULT '{}';
                    ALTER TABLE "erasedRows" ADD COLUMN "state" INTEGER NOT NULL DEFAULT 0;
                    """
            )
        }
        // What this device knows about the sync service (`SyncState`), in one row, and the changes from it that Atrium
        // refused (`RefusedChanges`). Neither syncs. The index is for finding the erases to
        // send, as `versions` has one for the edits.
        migrator.registerMigration("Persistence: create syncState and refusedChanges") { db in
            try db.execute(
                sql: """
                    CREATE TABLE "syncState" (
                        "id" INTEGER PRIMARY KEY NOT NULL,
                        "epoch" TEXT NOT NULL DEFAULT '',
                        "mark" TEXT NOT NULL DEFAULT '',
                        "cursor" INTEGER NOT NULL DEFAULT 0,
                        "shape" TEXT NOT NULL DEFAULT '',
                        "lastSynced" TEXT
                    ) STRICT;
                    INSERT INTO "syncState" ("id") VALUES (1);
                    CREATE TABLE "refusedChanges" (
                        "tableName" TEXT NOT NULL,
                        "id" TEXT NOT NULL,
                        "columnName" TEXT NOT NULL,
                        "time" TEXT NOT NULL,
                        "refusedAt" TEXT NOT NULL,
                        "isAcknowledged" INTEGER NOT NULL DEFAULT 0,
                        PRIMARY KEY ("tableName", "id", "columnName", "time")
                    ) STRICT, WITHOUT ROWID;
                    CREATE INDEX "erasedRows_unsent" ON "erasedRows"("tableName", "id") WHERE "state" <> 0;
                    """
            )
        }
        // The kept texts that the owner has seen here, so Today doesn't tell them again.
        migrator.registerMigration("Persistence: add seenKept to syncState") { db in
            try db.execute(sql: #"ALTER TABLE "syncState" ADD COLUMN "seenKept" TEXT NOT NULL DEFAULT ''"#)
        }
        // The copies that a copy's code was made to replace (`KeyBackup.replaces`). From then on, there can be several rows.
        migrator.registerMigration("Persistence: add replaces to keyBackup") { db in
            try db.execute(sql: #"ALTER TABLE "keyBackup" ADD COLUMN "replaces" TEXT NOT NULL DEFAULT ''"#)
        }
        return migrator
    }
}

extension AtriumDatabase {
    /// Where the app keeps its database: `Atrium.sqlite` in Atrium's folder on the device (`DeviceFolder`), which it
    /// creates if needed.
    ///
    /// On iPhone and iPad the folder stays out of device backups, which covers the database's other files too,
    /// such as its write-ahead log. The database holds readable data, which must never reach iCloud Backup.
    ///
    /// When Atrium gets an App Group, so its widgets can read the database, the database moves to the group's
    /// container. iOS ends an app that it suspends while the app locks a shared file, so then every connection that
    /// locks the database, `LogCopier`'s too, must let go first.
    public static func defaultURL() throws -> URL {
        try DeviceFolder.url().appending(path: "Atrium.sqlite")
    }
}
