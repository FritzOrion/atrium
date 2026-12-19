import GRDB

/// HQ's synced tables, and the triggers that keep each sealed table in step with its plaintext table
/// (ADR 0017).
///
/// `HQDatabase.open(at:keys:migrator:mirror:)` checks every description against the database, then creates
/// the triggers on the connection that writes:
/// - **The owner's edits** to a plaintext table are sealed into its sealed table: a new row whole, and a
///   changed row only in the columns that changed. The other columns keep their ciphertext, and so their edit
///   time, so SQLiteData still merges edits field by field. Without the key, the edit fails rather than sync
///   unsealed.
/// - **Changes from iCloud** to a sealed table are opened into its plaintext table. That isn't an edit, so
///   nothing is sent back.
/// - **Deleting either copy** deletes the other.
///
/// A row that can't be opened waits in a local list (`unopenedRows`) instead of failing the sync, and its last
/// good plaintext copy stays. That happens when:
/// - the key hasn't reached this device yet
/// - a value was changed or damaged, or was sealed by a newer HQ
/// - a value isn't what its column takes, such as text in a number column, or NULL where NULL isn't allowed
/// - its parent is waiting too
///
/// `openWaitingRows(in:)` opens the rows that wait, parents first.
///
/// App code reads and writes only the plaintext tables. Every process that writes to HQ's database must open
/// it with `HQDatabase.open(at:keys:migrator:mirror:)`: a connection without the triggers would save edits
/// that never sync.
public struct SealedMirror: Sendable {
    /// The synced tables, each after the tables it refers to.
    public let tables: [SyncedTable]

    /// - Parameter tables: The synced tables, each after the tables it refers to.
    public init(_ tables: [SyncedTable]) {
        self.tables = tables
    }

    /// The local list of rows waiting to be opened, by sealed table and ID. It never syncs.
    static let unopenedRows = "unopenedRows"

    /// Checks every description against the database, then creates the triggers.
    ///
    /// The triggers are temporary: they exist only on `db`'s connection, which must be the one that writes.
    /// HQ creates them afresh each time it opens the database, so they always match this version's code.
    func install(in db: Database) throws {
        for table in try resolve(in: db) {
            for trigger in table.triggers {
                try db.execute(sql: trigger)
            }
        }
    }

    /// Opens the rows that wait, table by table in the order of `tables`, so parents open first.
    ///
    /// HQ runs it when it opens the database with the key. Run it again whenever a waiting row might now
    /// open: when the key arrives, and after each batch of changes from iCloud. A row that opens leaves the
    /// list, and one that still can't stays. Opening isn't an edit, so nothing is sealed again or sent back.
    ///
    /// - Parameter db: A connection with the triggers: one in a write to the database that
    ///   `HQDatabase.open(at:keys:migrator:mirror:)` returned.
    /// - Returns: How many rows opened.
    @discardableResult
    public func openWaitingRows(in db: Database) throws -> Int {
        let tables = try resolve(in: db)
        return try WriteOrigin.$isReopening.withValue(true) {
            var opened = 0
            for table in tables {
                let ids = try String.fetchAll(
                    db,
                    sql: """
                        SELECT "id" FROM \(Self.unopenedRows.quotedDatabaseIdentifier)
                        WHERE "tableName" = ? ORDER BY "id"
                        """,
                    arguments: [table.sealed]
                )
                guard !ids.isEmpty else { continue }
                // One statement, reused for every row (ADR 0017).
                let open = try db.makeStatement(sql: table.openRow(id: "?"))
                for id in ids {
                    try open.execute(arguments: [id])
                    opened += db.changesCount
                }
            }
            return opened
        }
    }
}
