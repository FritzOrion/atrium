import Foundation
import GRDB
import Sealing

// What Atrium writes by itself never counts for more than what the owner did.

/// Rows that every device works out by itself, such as this Tuesday's of something that repeats. Each device gives such a row
/// the same ID, and writes it once the owner does something with it.
extension SealedMirror {
    /// The date of what Atrium writes by itself. It's before anything that the owner did.
    package static let workedOutDate = Date(timeIntervalSince1970: 0)

    /// Adds a row that holds what every device works out. What the owner did with it comes after, as an edit.
    ///
    /// Its values count as older than any edit. An insert dates every field, so a plain one would replace what the owner did
    /// with the same row on a device that this one hasn't heard from yet, such as ticking it.
    ///
    /// Two devices that work out the same value also give it the same edit time. So each has seen what the other wrote, and a
    /// row that the owner erased on one isn't brought back by the other.
    ///
    /// - Parameters:
    ///   - columns: The ones that every device works out, if not all. The owner chose what's in the others, so those count from
    ///     now, also if they're empty.
    ///   - add: Inserts the row. This device has never held it. One that the owner erased and wants back is an edit of theirs, so
    ///     it takes a plain insert.
    public func addWorkedOut(
        _ item: SyncedItem, only columns: Set<String>? = nil, keys: SealingKeys, in db: Database,
        _ add: () throws -> Void
    ) throws {
        guard let keyring = keys.keyring else { throw KeyUnavailableError() }
        try add()
        let (table, id) = (item.table, item.id.text)
        let record = [SyncedTable.sealedName(of: table), id]
        for column in try String.fetchAll(
            db, sql: "SELECT \"columnName\" FROM \(ChangeLog.versions) WHERE \"tableName\" = ? AND \"id\" = ?",
            arguments: StatementArguments(record))
        where columns?.contains(column) ?? true {
            let value = try String.fetchOne(
                db,
                sql: """
                    SELECT quote(\(column.quotedDatabaseIdentifier)) FROM \(table.quotedDatabaseIdentifier) WHERE "id" = ?
                    """, arguments: [id])
            // The sync service sees the digits. Without the key, it can't try values until they match.
            let digits = keyring.sharedCode(for: "Atrium worked-out value v1 \(table) \(id) \(column) \(value ?? "")")
                .prefix(8).reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
            let time = EditTime(now: Self.workedOutDate, random: digits, replacing: nil)
            try db.execute(
                sql: """
                    UPDATE \(ChangeLog.versions) SET "time" = ? WHERE "tableName" = ? AND "id" = ? AND "columnName" = ?
                    """, arguments: StatementArguments([time?.text] + record + [column]))
        }
    }

    /// Makes changes that the owner didn't ask for, such as skipping a day that made way for a later one.
    ///
    /// Each counts as made right after what it replaces, before any edit of the owner's. So whatever they did since wins, also
    /// on a device that this one hasn't heard from yet. Two devices that make the same change write the same thing.
    public func givingWay<Value>(_ work: () throws -> Value) rethrows -> Value {
        try ChangeLog.$clock.withValue({ Self.workedOutDate }, operation: work)
    }

    /// Whether this item is here, though it can't be opened yet.
    public func isWaiting(_ item: SyncedItem, in db: Database) throws -> Bool {
        try Bool.fetchOne(
            db, sql: "SELECT EXISTS (SELECT 1 FROM \(Self.unopenedRows) WHERE \"tableName\" = ? AND \"id\" = ?)",
            arguments: [SyncedTable.sealedName(of: item.table), item.id.text]) ?? false
    }

    /// Which of these items this device knows: shown, in the trash, waiting to be opened, or erased for good.
    public func known(_ items: Set<SyncedItem>, in db: Database) throws -> Set<SyncedItem> {
        try items.filter { item in
            try Bool.fetchOne(
                db,
                sql: """
                    SELECT EXISTS (SELECT 1 FROM \(item.table.quotedDatabaseIdentifier) WHERE "id" = ?1)
                        OR EXISTS (SELECT 1 FROM \(Self.unopenedRows) WHERE "tableName" = ?2 AND "id" = ?1)
                        OR EXISTS (SELECT 1 FROM \(Self.erasedRows) WHERE "tableName" = ?2 AND "id" = ?1)
                    """, arguments: [item.id.text, SyncedTable.sealedName(of: item.table)]) ?? false
        }
    }
}
