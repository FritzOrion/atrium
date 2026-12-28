import GRDB
import Sealing

/// What this device has to send, and what it refused: what the sync screens show, and what tells Atrium that it's time to
/// sync.
package struct LocalChanges: Equatable, Sendable {
    /// How many items have a change that the sync service doesn't have.
    package let unsentCount: Int
    /// When the owner last changed something here that hasn't been sent. A later time than before means that the owner has
    /// just changed something: nothing that a sync does makes it later.
    package let latestEdit: EditTime?
    package let refused: RefusedChanges?

    package static let none = LocalChanges(unsentCount: 0, latestEdit: nil, refused: nil)
}

extension SealedMirror {
    /// What this device has to send and what it refused, now and after each change.
    package func localChanges(in database: any DatabaseWriter) -> AsyncValueObservation<LocalChanges> {
        // SQLite doesn't say when a table WITHOUT ROWID changes, and `versions`, `erasedRows` and `refusedChanges` are such
        // tables. So this watches what changes with them: the sealed copies for the owner's edits, and `syncState`, which
        // each page of a sync writes to.
        let regions = tables.map(\.sealedName) + [SyncState.table]
        return ValueObservation.tracking(regions: regions.map { Table($0) }) { db in try self.localChanges(from: db) }
            .removeDuplicates()
            .values(in: database)
    }

    private func localChanges(from db: Database) throws -> LocalChanges {
        let latest = try String.fetchOne(
            db,
            // The first condition in each is for the index, as in `ChangeLog.versions`.
            sql: """
                SELECT max("time") FROM (
                    SELECT "time" FROM "versions" WHERE "state" <> 0 AND "state" = :unsent
                    UNION ALL SELECT "time" FROM "erasedRows" WHERE "state" <> 0 AND "state" = :unsent
                )
                """,
            arguments: ["unsent": ChangeLog.State.unsent.rawValue])
        return LocalChanges(
            unsentCount: try unsentCount(in: db), latestEdit: latest.flatMap(EditTime.init(parsing:)),
            refused: try RefusedChanges.read(from: db))
    }
}
