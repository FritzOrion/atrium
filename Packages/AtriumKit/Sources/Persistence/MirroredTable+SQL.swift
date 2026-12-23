import GRDB

/// The SQL that keeps a sealed table in step with its plaintext table (`SealedMirror`).
///
/// The names in it come from checked descriptions, so they're plain, and they're quoted anyway.
///
/// What runs while SQLiteData saves a change from iCloud must never fail: SQLiteData would lose that change
/// on this device. So:
/// - Opening a row first rules out everything the plaintext table could refuse (`openRow(id:)`).
/// - No statement uses `OR IGNORE` or `OR REPLACE`. Inside a trigger, SQLite swaps those for the conflict
///   policy of the statement that fired it, and SQLiteData's upserts make that `ABORT`. An upsert clause
///   (`ON CONFLICT … DO …`) belongs to its own statement, so the triggers use those.
extension MirroredTable {
    /// The statements that create the triggers:
    /// - on the plaintext table: keep each row's ID; seal the owner's inserts, updates and deletes; and take
    ///   a row that opened off the waiting list.
    /// - on the sealed table: open the inserts and updates SQLiteData brings from iCloud, and delete the
    ///   plaintext copy of a deleted row.
    var triggers: [String] {
        [
            keepID, sealInsert, sealUpdate, sealDelete, opened(on: "INSERT"), opened(on: "UPDATE"),
            openFromSync(on: "INSERT"), openFromSync(on: "UPDATE"), deleteFromSealed,
        ]
    }

    /// Opens the sealed row whose ID is `id`, an SQL expression, into the plaintext table.
    ///
    /// It writes the row only if every sealed value opens to something its column takes, and every parent has
    /// a plaintext copy. A missing value takes the column's default. A row it writes leaves the waiting list
    /// (`opened(on:)`), and a row it skips stays on it.
    ///
    /// It never fails. Its conditions rule out a value of the wrong type, a NULL where none is allowed and
    /// a missing parent, and `MirroredTable(checking:in:)` rules out the rest: a default that doesn't fit
    /// its column, a `CHECK`, a uniqueness constraint, and a foreign key that isn't a reference.
    func openRow(id: String) -> String {
        let row = #""sealed""#
        let values =
            ["\(row).\"id\""]
            + references.map { "\(row).\(quoted($0.column))" }
            + sealedColumns.map { column in
                let value = "\(row).\(quoted(column.name))"
                return """
                    CASE WHEN \(value) IS NULL THEN \(column.missingValue) \
                    ELSE atrium_open(\(value), \(address(column.name, of: row))) END
                    """
            }
        let valuesOpen = sealedColumns.map { column in
            "atrium_opens(\(row).\(quoted(column.name)), \(address(column.name, of: row)), \(literal(column.accepts)))"
        }
        let parentsOpen = references.map { reference in
            let parentID = "\(row).\(quoted(reference.column))"
            let parentExists = "EXISTS (SELECT 1 FROM \(quoted(reference.parent)) WHERE \"id\" = \(parentID))"
            return reference.isNullable ? "(\(parentID) IS NULL OR \(parentExists))" : parentExists
        }
        let conditions = ["\(row).\"id\" = \(id)"] + valuesOpen + parentsOpen
        return """
            INSERT INTO \(quoted(plain)) (\(columnList))
            SELECT \(values.joined(separator: ",\n"))
            FROM \(quoted(sealed)) AS \(row)
            WHERE \(conditions.joined(separator: "\nAND "))
            ON CONFLICT ("id") DO UPDATE SET \(takeEveryValue)
            """
    }

    // MARK: - Triggers on the plaintext table

    /// Refuses to change a row's ID. The sealed copy would keep the old one, and the two would drift apart.
    private var keepID: String {
        """
        CREATE TEMPORARY TRIGGER \(triggerName("keepID", on: plain))
        BEFORE UPDATE OF "id" ON \(quoted(plain))
        FOR EACH ROW WHEN NEW."id" IS NOT OLD."id"
        BEGIN
        SELECT RAISE(ABORT, 'A synced row''s ID can''t change');
        END
        """
    }

    /// Seals a new row whole. If a sealed copy with its ID is waiting to be opened, the new row replaces it,
    /// and it stops waiting.
    private var sealInsert: String {
        let values =
            ["NEW.\"id\""]
            + references.map { "NEW.\(quoted($0.column))" }
            + sealedColumns.map { seal($0.name) }
        return """
            CREATE TEMPORARY TRIGGER \(triggerName("sealInsert", on: plain))
            AFTER INSERT ON \(quoted(plain))
            FOR EACH ROW WHEN \(isLocalEdit)
            BEGIN
            INSERT INTO \(quoted(sealed)) (\(columnList))
            VALUES (\(values.joined(separator: ",\n")))
            ON CONFLICT ("id") DO UPDATE SET \(takeEveryValue);
            \(leaveWaitingList(id: "NEW.\"id\""));
            END
            """
    }

    /// Writes only the values that changed, sealed, and leaves the rest of the sealed row as it is:
    /// - Sealing the same value again would give new ciphertext, which SQLiteData would sync as an edit. That
    ///   field's edit time would move, and could overrule another device's edit to it.
    /// - While a newer copy from iCloud waits to be opened, the plaintext row is older than the sealed one.
    ///   Copying values the owner didn't change would undo the other device's edits.
    private var sealUpdate: String {
        let anyChanged = syncedColumns.map { "NEW.\(quoted($0)) IS NOT OLD.\(quoted($0))" }
        let assignments =
            references.map { ifChanged($0.column, write: "NEW.\(quoted($0.column))") }
            + sealedColumns.map { ifChanged($0.name, write: seal($0.name)) }
        return """
            CREATE TEMPORARY TRIGGER \(triggerName("sealUpdate", on: plain))
            AFTER UPDATE ON \(quoted(plain))
            FOR EACH ROW WHEN \(isLocalEdit) AND (\(anyChanged.joined(separator: " OR ")))
            BEGIN
            UPDATE \(quoted(sealed)) SET \(assignments.joined(separator: ",\n"))
            WHERE "id" = NEW."id";
            END
            """
    }

    /// Deletes the sealed copy of a row the owner deleted, so the delete syncs.
    private var sealDelete: String {
        """
        CREATE TEMPORARY TRIGGER \(triggerName("sealDelete", on: plain))
        AFTER DELETE ON \(quoted(plain))
        FOR EACH ROW WHEN \(isLocalEdit)
        BEGIN
        DELETE FROM \(quoted(sealed)) WHERE "id" = OLD."id";
        END
        """
    }

    /// Takes a row off the waiting list once it opens. While SQLiteData syncs or Atrium reopens rows, only
    /// opening a row writes to a plaintext table.
    private func opened(on event: String) -> String {
        """
        CREATE TEMPORARY TRIGGER \(triggerName("opened\(event.capitalized)", on: plain))
        AFTER \(event) ON \(quoted(plain))
        FOR EACH ROW WHEN atrium_is_syncing() OR atrium_is_reopening()
        BEGIN
        \(leaveWaitingList(id: "NEW.\"id\""));
        END
        """
    }

    // MARK: - Triggers on the sealed table

    /// Opens a row that SQLiteData wrote from iCloud. The row goes on the waiting list first, and leaves it
    /// when it opens (`opened(on:)`).
    private func openFromSync(on event: String) -> String {
        """
        CREATE TEMPORARY TRIGGER \(triggerName("open\(event.capitalized)", on: sealed))
        AFTER \(event) ON \(quoted(sealed))
        FOR EACH ROW WHEN atrium_is_syncing()
        BEGIN
        INSERT INTO \(waitingList) ("tableName", "id") VALUES (\(literal(sealed)), NEW."id") ON CONFLICT DO NOTHING;
        \(openRow(id: "NEW.\"id\""));
        END
        """
    }

    /// Deletes the plaintext copy of a deleted row, whether the delete came from iCloud, from the owner, or
    /// from SQLiteData removing synced data when the owner signs out of iCloud.
    private var deleteFromSealed: String {
        """
        CREATE TEMPORARY TRIGGER \(triggerName("delete", on: sealed))
        AFTER DELETE ON \(quoted(sealed))
        FOR EACH ROW
        BEGIN
        DELETE FROM \(quoted(plain)) WHERE "id" = OLD."id";
        \(leaveWaitingList(id: "OLD.\"id\""));
        END
        """
    }

    // MARK: - Parts

    /// Whether a write is the owner's own edit, not SQLiteData syncing or Atrium reopening rows (`WriteOrigin`).
    private var isLocalEdit: String {
        "NOT atrium_is_syncing() AND NOT atrium_is_reopening()"
    }

    /// Every column except `id`: the references, then the sealed columns.
    private var syncedColumns: [String] {
        references.map(\.column) + sealedColumns.map(\.name)
    }

    /// All the columns, quoted and separated by commas.
    private var columnList: String {
        (["id"] + syncedColumns).map(quoted).joined(separator: ", ")
    }

    /// The `DO UPDATE` assignments of an upsert that takes every value of the row it tried to insert.
    private var takeEveryValue: String {
        syncedColumns.map { "\(quoted($0)) = excluded.\(quoted($0))" }.joined(separator: ", ")
    }

    /// An assignment, in an update of the sealed row, that writes `value` to `column` if the owner changed
    /// it, and otherwise keeps what's there.
    private func ifChanged(_ column: String, write value: String) -> String {
        let name = quoted(column)
        return "\(name) = CASE WHEN NEW.\(name) IS NOT OLD.\(name) THEN \(value) ELSE \(name) END"
    }

    /// `NEW`'s value of `column`, sealed for its field.
    private func seal(_ column: String) -> String {
        "atrium_seal(NEW.\(quoted(column)), \(address(column, of: "NEW")))"
    }

    /// The table, column and row ID arguments that bind a value of `row` to its field. The table is the
    /// sealed one, which CloudKit sees as the record type (docs/privacy/encryption-format.md).
    private func address(_ column: String, of row: String) -> String {
        "\(literal(sealed)), \(literal(column)), \(row).\"id\""
    }

    /// Atrium's list of rows waiting to be opened.
    private var waitingList: String {
        quoted(SealedMirror.unopenedRows)
    }

    private func leaveWaitingList(id: String) -> String {
        "DELETE FROM \(waitingList) WHERE \"tableName\" = \(literal(sealed)) AND \"id\" = \(id)"
    }

    private func triggerName(_ name: String, on table: String) -> String {
        quoted("atrium_\(table)_\(name)")
    }

    private func quoted(_ name: String) -> String {
        name.quotedDatabaseIdentifier
    }

    private func literal(_ text: String) -> String {
        "'\(text.replacingOccurrences(of: "'", with: "''"))'"
    }
}
