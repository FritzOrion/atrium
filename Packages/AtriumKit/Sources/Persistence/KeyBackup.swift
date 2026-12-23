import Foundation
import GRDB
import Sealing

/// The locked copy of the content keys, as Atrium's database keeps it: the one row of `keyBackup` (ADR 0018).
///
/// It's locked with the recovery code already, so it will sync to iCloud as it is, without being sealed
/// again. Its row has a fixed ID, so every device writes the same row, and the newest copy wins.
public struct KeyBackup: Equatable, Sendable {
    /// The locked copy's text (`LockedKeys`).
    public let text: String
    /// When the recovery code that locked it was made.
    public let madeAt: Date

    public init(text: String, madeAt: Date) {
        self.text = text
        self.madeAt = madeAt
    }

    public init(_ lockedKeys: LockedKeys, madeAt: Date) {
        self.init(text: lockedKeys.text, madeAt: madeAt)
    }

    /// The locked copy, read from its text. Reading fails for a copy from a newer Atrium, or a damaged one.
    public var lockedKeys: Result<LockedKeys, LockedKeysError> {
        Result { () throws(LockedKeysError) in try LockedKeys(parsing: text) }
    }

    /// The table, which a migration of Atrium's own creates (`AtriumDatabase`).
    static let table = "keyBackup"
    /// The ID of its one row.
    static let rowID = "00000000-0000-4000-8000-00000000b0c0"

    /// The copy in the database, or `nil` if there's none yet.
    public static func read(from db: Database) throws -> KeyBackup? {
        let row = try Row.fetchOne(
            db,
            sql: #"SELECT "lockedKeys", "madeAt" FROM "keyBackup" WHERE "id" = ?"#,
            arguments: [rowID]
        )
        guard let row, let text: String = row["lockedKeys"], !text.isEmpty else { return nil }
        return KeyBackup(text: text, madeAt: Date(timeIntervalSince1970: row["madeAt"]))
    }

    /// Saves this copy, in place of the one that was there.
    ///
    /// It's an upsert, not `INSERT OR REPLACE`: replacing a synced row deletes it first, and the delete would
    /// sync (CLAUDE.md).
    public func save(in db: Database) throws {
        try db.execute(
            sql: """
                INSERT INTO "keyBackup" ("id", "lockedKeys", "madeAt") VALUES (?, ?, ?)
                ON CONFLICT ("id") DO UPDATE SET "lockedKeys" = excluded."lockedKeys", "madeAt" = excluded."madeAt"
                """,
            arguments: [Self.rowID, text, madeAt.timeIntervalSince1970]
        )
    }
}
