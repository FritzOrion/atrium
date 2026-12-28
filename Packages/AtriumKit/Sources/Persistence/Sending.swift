import Foundation
import GRDB
import Sealing

// What this device sends to the sync service: the edits and erases that `ChangeLog` says are unsent. Each is signed as it's
// sent. Each function here runs in one transaction and never touches the network.

/// Changes to send in one request.
///
/// It names exactly the changes it holds, by item, column and edit time. Only those are marked as sent once the service
/// answers, so an edit made meanwhile stays unsent.
package struct Push: Sendable {
    package let changes: Changes
    /// Where the next one starts.
    package let end: SendingCursor

    package enum Changes: Sendable {
        case edits([EditedItem])
        case erases([ErasedItem])
    }

    package enum Kind: Sendable {
        case edits, erases
    }
}

/// An item with its unsent edits.
package struct EditedItem: Sendable {
    package let address: ItemAddress
    package let fields: [Field]

    package struct Field: Sendable {
        package let column: String
        package let time: String
        package let value: String?
        package let signature: String
        /// The time of what the edit replaced on screen, or of the erase it undoes, or empty text.
        package let base: String
        /// Whether it was sent before (`ChangeLog.State.offeredAgain`).
        let isOfferedAgain: Bool
    }
}

package struct ErasedItem: Sendable {
    package let address: ItemAddress
    package let time: String
    package let seen: String
    package let signature: String
}

/// Where a pass over the unsent changes has got to: the last one it sent. A pass sends each change once at most, so it
/// ends even if the service takes none.
package struct SendingCursor: Equatable, Sendable {
    var table = ""
    var id = ""
    var column = ""

    package init() {}

    fileprivate init(_ item: ItemAddress, _ column: String = "") {
        table = item.table
        id = item.id.text
        self.column = column
    }
}

// MARK: - Finding what to send

/// A push holds about this many bytes at most, unless one item needs more.
private let pushLength = 1_000_000
/// The longest request the service takes (`MAX_BODY` in `server/sync/src/service.ts`).
private let longestRequest = 1_900_000
/// More bytes than any part of a request takes besides its values: a field or an erase, and an item with the request's
/// own fields. Each is about 260 at most.
private let overhead = 400

extension SealedMirror {
    /// How many items have a change that the sync service doesn't have. It's cheap enough to observe.
    package func unsentCount(in db: Database) throws -> Int {
        try Int.fetchOne(
            db,
            sql: """
                SELECT (SELECT count(*) FROM (SELECT DISTINCT "tableName", "id" FROM "versions" WHERE "state" <> 0))
                + (SELECT count(*) FROM "erasedRows" WHERE "state" <> 0 AND "time" <> '')
                """
        ) ?? 0
    }

    /// The next changes to send after `cursor`, or `nil` if there are no more.
    package func nextPush(
        of kind: Push.Kind, after cursor: SendingCursor, signingWith keyring: Keyring, in db: Database
    ) throws -> Push? {
        switch kind {
        case .edits: try nextEdits(after: cursor, signingWith: keyring, in: db)
        case .erases: try nextErases(after: cursor, signingWith: keyring, in: db)
        }
    }

    /// An item's edits go in one push, or another device could read half an item. Only if they're too long for one request
    /// do they go in several.
    private func nextEdits(after start: SendingCursor, signingWith keyring: Keyring, in db: Database) throws -> Push? {
        var items: [EditedItem] = []
        var end = start
        var length = 0
        while let item = try nextEditedItem(after: end, signingWith: keyring, in: db) {
            guard items.isEmpty || length + item.length <= pushLength else { break }
            let part = item.length <= longestRequest ? item : item.firstPart
            items.append(part)
            length += part.length
            end = SendingCursor(part.address, part.fields.last?.column ?? "")
        }
        return items.isEmpty ? nil : Push(changes: .edits(items), end: end)
    }

    /// The next item with unsent edits after `cursor`, with all of its edits after it.
    private func nextEditedItem(
        after cursor: SendingCursor, signingWith keyring: Keyring, in db: Database
    ) throws -> EditedItem? {
        // SQLite uses the index of unsent changes only for these exact words (`ChangeLog.versions`).
        let isUnsent = #""state" <> 0"#
        let find = try db.cachedStatement(
            sql: """
                SELECT "tableName", "id" FROM "versions"
                WHERE \(isUnsent) AND ("tableName", "id", "columnName") > (?, ?, ?)
                ORDER BY "tableName", "id", "columnName" LIMIT 1
                """)
        guard let item = try Row.fetchOne(find, arguments: [cursor.table, cursor.id, cursor.column]) else { return nil }
        let address = try ItemAddress(item)
        let isRest = address.table == cursor.table && address.id.text == cursor.id
        let read = try db.cachedStatement(
            sql: """
                SELECT "columnName", "time", "base", "state" FROM "versions"
                WHERE \(isUnsent) AND "tableName" = ? AND "id" = ? AND "columnName" > ? ORDER BY "columnName"
                """)
        let edits = try Row.fetchAll(
            read, arguments: [address.table, address.id.text, isRest ? cursor.column : ""])

        let columns = edits.map { ($0["columnName"] as String).quotedDatabaseIdentifier }.joined(separator: ", ")
        let readValues = try db.cachedStatement(
            sql: "SELECT \(columns) FROM \(address.table.quotedDatabaseIdentifier) WHERE \"id\" = ?")
        guard let values = try Row.fetchOne(readValues, arguments: [address.id.text]) else {
            throw DatabaseError(message: "An edit's item is missing")
        }
        let fields = try zip(edits, values).map { edit, value in
            let (column, time): (String, String) = (edit["columnName"], edit["time"])
            let value = String.fromDatabaseValue(value.1)
            let change = SignedChange(editOf: try address.field(column), time: try EditTime(inLog: time), value: value)
            return EditedItem.Field(
                column: column, time: time, value: value, signature: keyring.sign(change), base: edit["base"],
                isOfferedAgain: edit["state"] == ChangeLog.State.offeredAgain.rawValue)
        }
        return EditedItem(address: address, fields: fields)
    }

    private func nextErases(after start: SendingCursor, signingWith keyring: Keyring, in db: Database) throws -> Push? {
        // An erase from before Atrium recorded their times can't be sent.
        let rows = try Row.fetchCursor(
            db,
            sql: """
                SELECT "tableName", "id", "time", "seen" FROM "erasedRows"
                WHERE "state" <> 0 AND "time" <> '' AND ("tableName", "id") > (?, ?) ORDER BY "tableName", "id"
                """,
            arguments: [start.table, start.id]
        )
        var items: [ErasedItem] = []
        var length = 0
        while length < pushLength, let row = try rows.next() {
            let address = try ItemAddress(row)
            let (time, seen): (String, String) = (row["time"], row["seen"])
            let erase = try SignedChange(
                eraseOf: address.id, in: address.table, time: EditTime(inLog: time), seen: seen)
            let item = ErasedItem(address: address, time: time, seen: seen, signature: keyring.sign(erase))
            items.append(item)
            length += item.length
        }
        guard let last = items.last else { return nil }
        return Push(changes: .erases(items), end: SendingCursor(last.address))
    }
}

extension EditedItem {
    /// About how many bytes it takes in a request, and never fewer than it does.
    fileprivate var length: Int {
        fields.reduce(overhead) { $0 + $1.length }
    }

    /// As many of the first fields as fit in a request.
    fileprivate var firstPart: EditedItem {
        var length = overhead
        let first = fields.prefix { field in
            length += field.length
            return length <= longestRequest
        }
        return EditedItem(address: address, fields: Array(first))
    }
}

extension EditedItem.Field {
    fileprivate var length: Int {
        overhead + (value?.utf8.count ?? 0)
    }
}

extension ErasedItem {
    /// JSON writes a backslash before each quotation mark in `seen`.
    fileprivate var length: Int {
        overhead + seen.utf8.count + seen.utf8.count { $0 == UInt8(ascii: "\"") }
    }
}

extension ItemAddress {
    /// The item that a row of `versions` or `erasedRows` names.
    init(_ row: Row) throws {
        guard let id = UUID(uuidString: row["id"]) else {
            throw DatabaseError(message: "The change log names an item whose ID isn't a UUID")
        }
        self.init(table: row["tableName"], id: id)
    }
}

extension EditTime {
    /// A time in the change log. The triggers and `ServiceItem` write nothing else there.
    init(inLog text: String) throws {
        guard let time = EditTime(parsing: text) else {
            throw DatabaseError(message: "A time in the change log isn't an edit time")
        }
        self = time
    }
}

// MARK: - Dating changes again

extension SealedMirror {
    /// Gives today's time to the changes that were made here while the clock was ahead, now that it's right again. They keep
    /// their order. Each is still later than what it replaced, and an erase than the edits it lists, except for times so
    /// late that the service can't have them.
    ///
    /// A change that was sent once keeps its time, because other devices may know it.
    ///
    /// - Parameters:
    ///   - serviceTime: The service's clock.
    ///   - now: This device's clock.
    ///   - allowance: How far ahead of its clock the service takes a change.
    package func redate(aheadOf serviceTime: Date, now: Date, allowance: TimeInterval, in db: Database) throws {
        guard let current = EditTime(now: serviceTime, random: 0, replacing: nil),
            let tooLate = EditTime(now: serviceTime + allowance, random: .max, replacing: nil)
        else { return }
        let ahead = try Row.fetchAll(
            db,
            sql: """
                SELECT "tableName", "id", "columnName", "time", iif("base" <= :tooLate, "base", '') AS "replaced"
                FROM "versions" WHERE "state" <> 0 AND "state" = :unsent AND "time" > :current
                UNION ALL
                SELECT "tableName", "id", '', "time",
                    coalesce((SELECT max("value") FROM json_each("seen") WHERE "value" <= :tooLate), '')
                FROM "erasedRows" WHERE "state" <> 0 AND "state" = :unsent AND "time" > :current
                ORDER BY "time"
                """,
            arguments: [
                "current": current.text, "tooLate": tooLate.text, "unsent": ChangeLog.State.unsent.rawValue,
            ]
        )
        var last = ""
        try ChangeLog.$clock.withValue({ now }) {
            for change in ahead {
                let column: String = change["columnName"]
                let time = try String.fetchOne(
                    db,
                    sql: column.isEmpty
                        ? """
                        UPDATE "erasedRows" SET "time" = atrium_edit_time(?) WHERE "tableName" = ? AND "id" = ?
                        RETURNING "time"
                        """
                        : """
                        UPDATE "versions" SET "time" = atrium_edit_time(?)
                        WHERE "tableName" = ? AND "id" = ? AND "columnName" = ? RETURNING "time"
                        """,
                    arguments: [max(last, change["replaced"] as String), change["tableName"], change["id"]]
                        + (column.isEmpty ? [] : [column])
                )
                last = time ?? last
            }
        }
    }

    /// The time of the latest change that hasn't been sent, or `nil` if there's none.
    package func latestUnsent(in db: Database) throws -> Date? {
        let latest = try String.fetchOne(
            db,
            sql: """
                SELECT max("time") FROM (
                    SELECT "time" FROM "versions" WHERE "state" <> 0
                    UNION ALL SELECT "time" FROM "erasedRows" WHERE "state" <> 0
                )
                """)
        return latest.flatMap(EditTime.init(parsing:))?.date
    }
}

// MARK: - Writing a request

extension Push.Changes: Encodable {
    private enum CodingKeys: CodingKey {
        case edits, erases
    }

    package func encode(to encoder: any Encoder) throws {
        var request = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .edits(let items): try request.encode(items, forKey: .edits)
        case .erases(let items): try request.encode(items, forKey: .erases)
        }
    }
}

extension EditedItem: Encodable {
    private enum CodingKeys: CodingKey {
        case fields
    }

    package func encode(to encoder: any Encoder) throws {
        try address.encode(to: encoder)
        var item = encoder.container(keyedBy: CodingKeys.self)
        try item.encode(fields, forKey: .fields)
    }
}

extension EditedItem.Field: Encodable {
    private enum CodingKeys: CodingKey {
        case column, time, value, signature, base
    }

    /// Swift would leave out a value that's NULL, and the service refuses a field without one.
    package func encode(to encoder: any Encoder) throws {
        var field = encoder.container(keyedBy: CodingKeys.self)
        try field.encode(column, forKey: .column)
        try field.encode(time, forKey: .time)
        try field.encode(value, forKey: .value)
        try field.encode(signature, forKey: .signature)
        try field.encode(base, forKey: .base)
    }
}

extension ErasedItem: Encodable {
    private enum CodingKeys: CodingKey {
        case time, seen, signature
    }

    package func encode(to encoder: any Encoder) throws {
        try address.encode(to: encoder)
        var item = encoder.container(keyedBy: CodingKeys.self)
        try item.encode(time, forKey: .time)
        try item.encode(seen, forKey: .seen)
        try item.encode(signature, forKey: .signature)
    }
}
