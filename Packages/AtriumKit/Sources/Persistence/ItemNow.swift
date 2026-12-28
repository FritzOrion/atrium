import Foundation
import GRDB
import Sealing

/// What an item holds on this device now, to show beside a text that the sync service kept from it.
package struct ItemNow: Hashable, Sendable {
    /// Its name, or `nil` if it has none, or this device doesn't have it.
    package let name: String?
    package let state: State

    package enum State: Hashable, Sendable {
        /// `text` is what the field holds, which can be nothing, and `editedAt` when it was last edited.
        case here(text: String?, editedAt: Date?, isInTrash: Bool)
        /// Its newest copy waits for a key, an update or a parent, or it hasn't arrived.
        case waiting
        case erased
    }
}

extension SealedMirror {
    /// What `item` holds now, with the text in `column`.
    package func now(_ column: String, of item: SyncedItem, in db: Database) throws -> ItemNow {
        guard let table = tables.first(where: { $0.name == item.table }) else {
            throw SyncSchemaError.undescribedTable(item.table)
        }
        let id = item.id.text
        func isListed(in listing: String) throws -> Bool {
            try Bool.fetchOne(
                db, sql: "SELECT EXISTS (SELECT 1 FROM \(listing) WHERE \"tableName\" = ? AND \"id\" = ?)",
                arguments: [table.sealedName, id]) ?? false
        }
        let name = table.nameColumn?.quotedDatabaseIdentifier ?? "NULL"
        let row = try Row.fetchOne(
            db,
            sql: """
                SELECT \(name) AS "name", \(column.quotedDatabaseIdentifier) AS "text",
                    NOT EXISTS (
                        SELECT 1 FROM \(table.visibleName.quotedDatabaseIdentifier) AS "visible"
                        WHERE "visible"."id" = "item"."id"
                    ) AS "isInTrash",
                    (
                        SELECT "time" FROM \(ChangeLog.versions.quotedDatabaseIdentifier)
                        WHERE "tableName" = ? AND "id" = "item"."id" AND "columnName" = ?
                    ) AS "time"
                FROM \(table.name.quotedDatabaseIdentifier) AS "item" WHERE "id" = ?
                """,
            arguments: [table.sealedName, column, id])
        let isWaiting = try isListed(in: Self.unopenedRows.quotedDatabaseIdentifier)
        guard let row, !isWaiting else {
            let isErased = try !isWaiting && isListed(in: Self.erasedRows.quotedDatabaseIdentifier)
            return ItemNow(name: row?["name"], state: isErased ? .erased : .waiting)
        }
        let time = (row["time"] as String?).flatMap(EditTime.init(parsing:))
        return ItemNow(
            name: row["name"],
            state: .here(text: row["text"], editedAt: time?.date, isInTrash: row["isInTrash"]))
    }
}
