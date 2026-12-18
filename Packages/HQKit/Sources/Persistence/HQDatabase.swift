import Foundation
import SQLiteData

/// Opens HQ's database: a SQLiteData database with the sealing functions on every connection.
public enum HQDatabase {
    /// Opens the database at `url`, creating it if needed, and runs the migrations it hasn't run yet.
    ///
    /// In previews and tests SQLiteData opens a new temporary database instead of the one at `url`, so
    /// they never touch the owner's data.
    ///
    /// - Parameters:
    ///   - url: The database file. Its folder must already exist.
    ///   - keys: The keys for sealing and opening synced values. They may arrive later.
    ///   - migrator: The schema's migrations. Migrations only ever add to the schema (CLAUDE.md), so the
    ///     database is never erased when they change, not even in debug builds.
    public static func open(
        at url: URL,
        keys: SealingKeys,
        migrator: DatabaseMigrator
    ) throws -> any DatabaseWriter {
        let database = try SQLiteData.defaultDatabase(
            path: url.path(percentEncoded: false),
            configuration: configuration(keys: keys)
        )
        try migrator.migrate(database)
        return database
    }

    /// The settings for every connection to an HQ database. `open(at:keys:migrator:)` uses them, and so
    /// can a test or preview that needs a database of its own.
    ///
    /// They never log statements: SQL with its values bound would put personal content in the logs
    /// (CLAUDE.md rule 6).
    public static func configuration(keys: SealingKeys) -> Configuration {
        var configuration = Configuration()
        configuration.prepareDatabase { db in
            SealingFunctions.install(in: db, keys: keys)
        }
        return configuration
    }
}
