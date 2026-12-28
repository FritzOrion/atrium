import Core
import Foundation
import GRDB
import Sealing

/// What this device remembers about the sync service between requests (`server/sync/README.md`). It's the one row of
/// `syncState`.
///
/// A backup holds it, so a restored device goes on from where the backup was made. If it started again instead, it would
/// offer every old text, and the service would keep a copy of each one edited since.
package struct SyncState: Equatable, Sendable {
    /// The history of the service's database that this device knows, or empty text for none yet.
    package let epoch: String
    /// The service's mark for the latest change this device sent or read, or empty text. If the service no longer has it,
    /// its database went back in time.
    package let mark: String
    /// How far this device has read the service's changes.
    package let cursor: Int
    /// When a sync last finished, or up to five minutes before that (`recordSync(at:in:)`).
    package let lastSynced: Date?
    /// The kept texts that the owner has seen on this device, as `Sync` writes them, or empty text.
    package let seenKept: String

    static let table = "syncState"

    package static func read(from db: Database) throws -> SyncState {
        guard let row = try Row.fetchOne(db, sql: #"SELECT * FROM "syncState""#) else {
            throw DatabaseError(message: "What Atrium knows about the sync service is missing")
        }
        return SyncState(
            epoch: row["epoch"], mark: row["mark"], cursor: row["cursor"], lastSynced: row["lastSynced"],
            seenKept: row["seenKept"])
    }

    /// Saves when a sync finished, unless what's saved is less than five minutes from it. Atrium checks for changes every
    /// few seconds, and a check that finds nothing mustn't write to the disk each time. The exact moment is only in memory
    /// (`SyncModel.lastSynced`).
    package static func recordSync(at date: Date, in db: Database) throws {
        if let saved = try read(from: db).lastSynced, abs(date.timeIntervalSince(saved)) < 5 * 60 { return }
        try db.execute(sql: #"UPDATE "syncState" SET "lastSynced" = ?"#, arguments: [date])
    }

    package static func remember(seenKept: String, in db: Database) throws {
        try db.execute(sql: #"UPDATE "syncState" SET "seenKept" = ?"#, arguments: [seenKept])
    }

    /// Remembers the mark of a change this device has sent or read, if it's later than the one it has. The number before a
    /// mark's colon says which is later.
    static func remember(mark: String, in db: Database) throws {
        try db.execute(
            sql: """
                UPDATE "syncState" SET "mark" = ?1 WHERE CAST("mark" AS INTEGER) < CAST(?1 AS INTEGER)
                """,
            arguments: [mark]
        )
    }

    /// Makes room for a backup's row.
    static func delete(in db: Database) throws {
        try db.execute(sql: #"DELETE FROM "syncState""#)
    }

    /// A backup from before Atrium synced has no row.
    static func createIfMissing(in db: Database) throws {
        try db.execute(sql: #"INSERT INTO "syncState" ("id") VALUES (1) ON CONFLICT DO NOTHING"#)
    }
}

extension SealedMirror {
    /// Starts reading the service's changes from the first one again if this device can read more than it could: a key
    /// arrived, or an update brought a table, a column or a format. Until then, it skipped the items that needed it.
    package func noticeShape(readingWith keyring: Keyring, in db: Database) throws {
        let columns = tables.flatMap { table in table.syncedColumns.map { "\(table.sealedName).\($0)" } }
        try db.execute(
            sql: #"UPDATE "syncState" SET "cursor" = 0, "shape" = ?1 WHERE "shape" <> ?1"#,
            arguments: [(keyring.reads + columns).joined(separator: " ")]
        )
    }

    /// Starts again with a service that this device hasn't met, or whose database went back in time: everything here will
    /// be offered to it, and everything there read.
    package func startAgain(epoch: String, in db: Database) throws {
        let (sent, offeredAgain) = (ChangeLog.State.sent.rawValue, ChangeLog.State.offeredAgain.rawValue)
        try db.execute(
            sql: """
                UPDATE "syncState" SET "epoch" = :epoch, "mark" = '', "cursor" = 0;
                UPDATE "versions" SET "state" = :offeredAgain WHERE "state" = :sent;
                UPDATE "erasedRows" SET "state" = :offeredAgain WHERE "state" = :sent AND "time" <> '';
                """,
            arguments: ["epoch": epoch, "sent": sent, "offeredAgain": offeredAgain]
        )
    }
}

// MARK: - Refused changes

/// The changes that Atrium refused because the owner never signed them, until the owner acknowledges them.
package struct RefusedChanges: Equatable, Sendable {
    package let count: Int
    /// When the last of them was refused.
    package let last: Date

    /// - Returns: `nil` if there are none that the owner hasn't acknowledged.
    package static func read(from db: Database) throws -> RefusedChanges? {
        let row = try Row.fetchOne(
            db,
            sql: """
                SELECT count(*) AS "count", max("refusedAt") AS "last" FROM "refusedChanges" WHERE NOT "isAcknowledged"
                """
        )
        guard let row, let last: Date = row["last"] else { return nil }
        return RefusedChanges(count: row["count"], last: last)
    }

    package static func acknowledge(in db: Database) throws {
        try db.execute(sql: #"UPDATE "refusedChanges" SET "isAcknowledged" = 1"#)
        // Nothing that SQLite reports changes with it (`SealedMirror.localChanges(in:)`).
        try db.notifyChanges(in: Table(SyncState.table))
    }

    /// Records a refused change once, however often the service sends it. It stops at 1,000, so that a service that sends
    /// nothing else can't fill the disk.
    static func record(_ column: String, _ time: EditTime, of item: ItemAddress, at date: Date, in db: Database) throws
    {
        try db.execute(
            sql: """
                INSERT INTO "refusedChanges" ("tableName", "id", "columnName", "time", "refusedAt")
                SELECT ?, ?, ?, ?, ? WHERE (SELECT count(*) FROM "refusedChanges") < 1000
                ON CONFLICT DO NOTHING
                """,
            arguments: [item.table, item.id.text, column, time.text, date]
        )
        if db.changesCount > 0 { Log.sync.error("Refused a change that the owner didn't sign") }
    }
}
