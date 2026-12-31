import Foundation
import GRDB
import Sealing

// What this device takes from the sync service: its answers to a push, and pages of changes. Each function here runs in one
// transaction and never touches the network. The mirror's triggers open what arrives into the plaintext tables.
//
// One rule holds throughout: nothing destroys work it hadn't seen (ADR 0024). So nothing here replaces what this device
// hasn't sent.

extension SealedMirror {
    /// Takes the service's answer to `push`: marks what counted as sent, and takes each item that the service decided
    /// differently.
    package func take(
        _ items: [ServiceItem], answering push: Push, mark: String, at date: Date, checkingWith keyring: Keyring,
        in db: Database
    ) throws {
        try markSent(push, unless: items, in: db)
        try take(items, at: date, checkingWith: keyring, in: db)
        try SyncState.remember(mark: mark, in: db)
    }

    /// Takes a page of changes, and remembers that the device has read as far as `cursor`.
    package func take(
        _ items: [ServiceItem], readingTo cursor: Int, mark: String, at date: Date, checkingWith keyring: Keyring,
        in db: Database
    ) throws {
        try take(items, at: date, checkingWith: keyring, in: db)
        try db.execute(sql: #"UPDATE "syncState" SET "cursor" = ?"#, arguments: [cursor])
        try SyncState.remember(mark: mark, in: db)
    }

    /// Marks the changes in `push` as sent. An erase of an item that's still there didn't count, so it stays unsent.
    ///
    /// Edits to an item that turns out to be erased didn't count either, unless the eraser had seen each of them, or a later
    /// one in its field. Then the service keeps the ones that lost, as it does for an item that's there.
    private func markSent(_ push: Push, unless answer: [ServiceItem], in db: Database) throws {
        switch push.changes {
        case .edits(let items):
            let erases = Dictionary(
                answer.compactMap { item in item.erase.map { (item.address, $0) } },
                uniquingKeysWith: { first, _ in first })
            let mark = try db.cachedStatement(
                sql: """
                    UPDATE "versions" SET "base" = '', "state" = \(ChangeLog.State.sent.rawValue)
                    WHERE "tableName" = ? AND "id" = ? AND "columnName" = ? AND "time" = ?
                    """)
            let replace = try db.cachedStatement(
                sql: """
                    UPDATE "versions" SET "base" = ? WHERE "tableName" = ? AND "id" = ? AND "columnName" = ?
                    """)
            for item in items {
                if let erase = erases[item.address], !erase.hadSeen(item.fields) { continue }
                let (table, id) = (item.address.table, item.address.id.text)
                for field in item.fields {
                    try mark.execute(arguments: [table, id, field.column, field.time])
                    if db.changesCount == 0, !field.isOfferedAgain {
                        // The owner typed over it since. What that replaced on screen is what the service has now.
                        try replace.execute(arguments: [field.time, table, id, field.column])
                    }
                }
            }
        case .erases(let items):
            let live = Set(answer.filter { $0.erase == nil }.map(\.address))
            let mark = try db.cachedStatement(
                sql: """
                    UPDATE "erasedRows" SET "state" = \(ChangeLog.State.sent.rawValue)
                    WHERE "tableName" = ? AND "id" = ? AND "time" = ?
                    """)
            for item in items where !live.contains(item.address) {
                try mark.execute(arguments: [item.address.table, item.address.id.text, item.time])
            }
        }
    }

    private func take(_ items: [ServiceItem], at date: Date, checkingWith keyring: Keyring, in db: Database) throws {
        let tables = Dictionary(tables.map { ($0.sealedName, $0) }, uniquingKeysWith: { first, _ in first })
        try WriteOrigin.$isSyncing.withValue(true) {
            for item in items {
                // A table that only a newer Atrium has is read again once this one is updated (`noticeShape`).
                guard let table = tables[item.address.table] else { continue }
                switch try item.check(with: keyring) {
                case .signedByOwner: try take(item, into: table, at: date, in: db)
                case .cannotTellYet: continue  // It's read again once the key or the update arrives.
                case .refused(let column, let time):
                    try RefusedChanges.record(column, time, of: item.address, at: date, in: db)
                }
            }
        }
    }

    /// Takes what the service holds for an item, by what this device has of it.
    private func take(
        _ item: ServiceItem, into table: SyncedTable, at date: Date, in db: Database
    ) throws {
        switch (try LocalItem(item.address, in: db), item.content) {
        case (.live(let edits), .erased(let erase)):
            switch erase.verdict(on: edits) {
            case .allSeen: try self.erase(item.address, erase, in: db)
            case .someUnseen: try bringBack(item.address, from: erase, in: db)
            case .someNotKept: break
            }
        case (.erased(let mine), .erased(let erase)):
            // The owner erased it on two devices, so they had seen what either had. If no erase says so, a third device
            // could bring the item back.
            if erase.seen.covers(mine.seen) {
                try self.erase(item.address, erase, in: db)
            } else {
                try eraseAgain(item.address, joining: erase, at: date, in: db)
            }
        case (.erased(let mine), .live(let fields)):
            // Once the service has the erase, an item that's there was brought back. Until then it stays erased, unless it
            // holds something this device hadn't seen.
            let isUnseen = fields.contains { field in mine.seen[field.column].map { field.time > $0 } ?? true }
            if mine.isSent || isUnseen { try save(fields, of: item.address, into: table, in: db) }
        case (.live(let edits), .live(let fields)):
            let mine = Dictionary(edits.map { ($0.column, $0) }, uniquingKeysWith: { first, _ in first })
            let theirs = Dictionary(fields.map { ($0.column, $0.time) }, uniquingKeysWith: { first, _ in first })
            // The service holds something older than what this device sent once, or nothing.
            for edit in edits where edit.state == .sent && theirs[edit.column].map({ $0 < edit.time }) ?? true {
                try offerAgain(edit, of: item.address, in: db)
            }
            let newer = fields.filter { field in
                mine[field.column].map { $0.state == .sent && $0.time < field.time } ?? true
            }
            try save(newer, of: item.address, into: table, in: db)
        }
    }

    // MARK: - Writing

    /// Saves these fields of an item as another device's edits. The rest of the item stays as it is.
    private func save(
        _ fields: [ServiceItem.Field], of item: ItemAddress, into table: SyncedTable, in db: Database
    ) throws {
        // A column that only a newer Atrium has is read again once this one is updated.
        let fields = fields.filter { table.syncedColumns.contains($0.column) }
        guard !fields.isEmpty else { return }
        let columns = fields.map(\.column.quotedDatabaseIdentifier)
        let save = try db.cachedStatement(
            sql: """
                INSERT INTO \(item.table.quotedDatabaseIdentifier) ("id", \(columns.joined(separator: ", ")))
                VALUES (?\(String(repeating: ", ?", count: columns.count)))
                ON CONFLICT ("id") DO UPDATE SET \(columns.map { "\($0) = excluded.\($0)" }.joined(separator: ", "))
                """)
        let id = item.id.text
        try save.execute(arguments: StatementArguments([id] + fields.map(\.value)))
        let record = try db.cachedStatement(
            sql: """
                INSERT INTO "versions" ("tableName", "id", "columnName", "time", "base", "state")
                VALUES (?, ?, ?, ?, '', \(ChangeLog.State.sent.rawValue))
                ON CONFLICT DO UPDATE SET "time" = excluded."time", "base" = excluded."base", "state" = excluded."state"
                """)
        for field in fields {
            try record.execute(arguments: [item.table, id, field.column, field.time.text])
        }
    }

    /// Erases an item that another device erased, and lists it as erased even if this device never had it. The triggers
    /// do the rest.
    private func erase(_ item: ItemAddress, _ erase: ServiceItem.Erase, in db: Database) throws {
        try db.cachedStatement(sql: "DELETE FROM \(item.table.quotedDatabaseIdentifier) WHERE \"id\" = ?")
            .execute(arguments: [item.id.text])
        try db.cachedStatement(
            sql: """
                INSERT INTO "erasedRows" ("tableName", "id", "time", "seen", "state")
                VALUES (?, ?, ?, ?, \(ChangeLog.State.sent.rawValue))
                ON CONFLICT DO UPDATE SET "time" = excluded."time", "seen" = excluded."seen", "state" = excluded."state"
                """
        )
        .execute(arguments: [item.table, item.id.text, erase.time.text, erase.seen.text])
    }

    /// Dates this device's erase again, and adds what the author of another one had seen.
    private func eraseAgain(
        _ item: ItemAddress, joining other: ServiceItem.Erase, at date: Date, in db: Database
    ) throws {
        try ChangeLog.$clock.withValue({ date }) {
            try db.execute(
                sql: """
                    UPDATE "erasedRows" SET "state" = \(ChangeLog.State.unsent.rawValue),
                    "time" = atrium_edit_time(max("time", ?)),
                    "seen" = (
                        SELECT json_group_object("key", "value") FROM (
                            SELECT "key", max("value") AS "value" FROM (
                                SELECT "key", "value" FROM json_each("erasedRows"."seen")
                                UNION ALL SELECT "key", "value" FROM json_each(?)
                            ) GROUP BY "key"
                        )
                    )
                    WHERE "tableName" = ? AND "id" = ?
                    """,
                arguments: [other.time.text, other.seen.text, item.table, item.id.text]
            )
        }
    }

    /// Offers the whole of an item again, naming the erase that this undoes. The service took the rest of it away.
    private func bringBack(_ item: ItemAddress, from erase: ServiceItem.Erase, in db: Database) throws {
        let unsent = ChangeLog.State.unsent.rawValue
        try db.execute(
            sql: """
                UPDATE "versions" SET "base" = ?,
                "state" = iif("state" = \(unsent), \(unsent), \(ChangeLog.State.offeredAgain.rawValue))
                WHERE "tableName" = ? AND "id" = ?
                """,
            arguments: [erase.time.text, item.table, item.id.text]
        )
    }

    /// Offers one field again. What the service holds instead wasn't on this screen, so the edit names nothing.
    private func offerAgain(_ edit: LocalEdit, of item: ItemAddress, in db: Database) throws {
        try db.execute(
            sql: """
                UPDATE "versions" SET "base" = '', "state" = \(ChangeLog.State.offeredAgain.rawValue)
                WHERE "tableName" = ? AND "id" = ? AND "columnName" = ?
                """,
            arguments: [item.table, item.id.text, edit.column]
        )
    }
}

// MARK: - Judging an item

/// What this device has of an item: the last edit of each field, or its erase. It's live with no edits if the device never
/// had it.
private enum LocalItem {
    case live([LocalEdit])
    case erased(LocalErase)

    init(_ item: ItemAddress, in db: Database) throws {
        let arguments: StatementArguments = [item.table, item.id.text]
        let findErase = try db.cachedStatement(
            sql: #"SELECT "seen", "state" FROM "erasedRows" WHERE "tableName" = ? AND "id" = ?"#)
        if let row = try Row.fetchOne(findErase, arguments: arguments) {
            guard let seen = SeenEdits(parsing: row["seen"]) else {
                throw DatabaseError(message: "What an erase had seen isn't a list of edit times")
            }
            self = .erased(LocalErase(seen: seen, isSent: row["state"] == ChangeLog.State.sent.rawValue))
            return
        }
        let findEdits = try db.cachedStatement(
            sql: """
                SELECT "columnName", "time", "base", "state" FROM "versions" WHERE "tableName" = ? AND "id" = ?
                """)
        self = .live(try Row.fetchAll(findEdits, arguments: arguments).map(LocalEdit.init))
    }
}

private struct LocalErase {
    let seen: SeenEdits
    let isSent: Bool
}

private struct LocalEdit {
    let column: String
    let time: EditTime
    /// What an unsent edit replaced on screen, or the erase it undoes.
    let base: EditTime?
    let state: ChangeLog.State

    init(_ row: Row) throws {
        guard let state = ChangeLog.State(rawValue: row["state"]) else {
            throw DatabaseError(message: "The change log has a state that Atrium doesn't know")
        }
        self.state = state
        column = row["columnName"]
        time = try EditTime(inLog: row["time"])
        base = EditTime(parsing: row["base"])
    }
}

extension ServiceItem.Erase {
    fileprivate enum Verdict {
        /// The eraser had seen every edit, or a later one that replaced it. The item goes.
        case allSeen
        /// The item comes back.
        case someUnseen
        /// The eraser had seen later edits than some that the service may never have had, or lost when its database went back
        /// in time. So it may hold no copy of them. The item stays until those are sent and the service keeps them.
        case someNotKept
    }

    /// What this erase means for an item with these edits.
    fileprivate func verdict(on edits: [LocalEdit]) -> Verdict {
        guard edits.allSatisfy({ saw($0.time, in: $0.column) }) else { return .someUnseen }
        return edits.allSatisfy { $0.state == .sent || $0.time == seen[$0.column] } ? .allSeen : .someNotKept
    }

    /// Whether the eraser had seen each of these edits, or a later one in its field.
    fileprivate func hadSeen(_ fields: [EditedItem.Field]) -> Bool {
        fields.allSatisfy { field in EditTime(parsing: field.time).map { saw($0, in: field.column) } ?? false }
    }

    private func saw(_ time: EditTime, in column: String) -> Bool {
        seen[column].map { time <= $0 } ?? false
    }
}

extension ServiceItem {
    fileprivate var erase: Erase? {
        if case .erased(let erase) = content { erase } else { nil }
    }

    fileprivate enum Check {
        case signedByOwner
        /// The key or the version of Atrium that signed part of it isn't on this device yet.
        case cannotTellYet
        /// The owner didn't sign the change with this column and time. An erase has no column.
        case refused(column: String, time: EditTime)
    }

    /// Checks the signature of everything the item holds. One change that the owner didn't sign refuses the whole item.
    fileprivate func check(with keyring: Keyring) throws -> Check {
        var canTell = true
        func check(_ signature: String, of change: SignedChange, _ column: String, _ time: EditTime) -> Check? {
            switch keyring.check(signature, of: change) {
            case .signedByOwner: return nil
            case .notSignedByOwner: return .refused(column: column, time: time)
            case .cannotTellYet:
                canTell = false
                return nil
            }
        }
        switch content {
        case .live(let fields):
            for field in fields {
                let edit = SignedChange(editOf: try address.field(field.column), time: field.time, value: field.value)
                if let refused = check(field.signature, of: edit, field.column, field.time) { return refused }
            }
        case .erased(let erase):
            let change = try SignedChange(
                eraseOf: address.id, in: address.table, time: erase.time, seen: erase.seen.text)
            if let refused = check(erase.signature, of: change, "", erase.time) { return refused }
        }
        return canTell ? .signedByOwner : .cannotTellYet
    }
}
