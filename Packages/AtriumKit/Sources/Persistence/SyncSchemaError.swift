/// Why Atrium's descriptions of its synced tables don't match the database (`SealedMirror`).
///
/// Each one is a bug in Atrium, where a migration and a description disagree, so Atrium won't open the database
/// until it's fixed. The descriptions name only tables and columns, never values, so they're safe to log.
public enum SyncSchemaError: Error, Equatable, Sendable, CustomStringConvertible {
    /// A table or column name that isn't plain: ASCII letters, digits and underscores, not starting with a
    /// digit.
    case invalidName(String)
    /// Two descriptions of the same table.
    case duplicateTable(String)
    /// A column described twice, or `id` described as a sealed column or a reference.
    case duplicateColumn(table: String, column: String)
    /// A description with no column besides `id`.
    case nothingToSync(table: String)
    /// A reference to a table that isn't described before this one. Parents come first, and a table can't
    /// refer to itself, because SQLiteData doesn't allow cycles.
    case parentNotDescribedFirst(table: String, column: String, parent: String)
    /// A described table, or Atrium's list of rows waiting to be opened, that isn't in the database.
    case missingTable(String)
    /// A synced table that isn't `STRICT`. In a `STRICT` table every value has its column's type, which is
    /// what Atrium checks when it opens a value.
    case notStrict(String)
    /// A synced table with a `CHECK` constraint. Synced rows merge field by field, so a row from iCloud can
    /// break a `CHECK` that each device's edits kept, and SQLiteData can't save a row that fails one. Check
    /// values in Swift instead.
    case checkConstraint(table: String)
    /// The table's columns aren't exactly `id`, the references and the sealed columns.
    case columnsDontMatch(table: String, missing: [String], extra: [String])
    /// The primary key isn't the `id` column alone, as text.
    case invalidPrimaryKey(table: String)
    /// A plaintext column that's `NOT NULL` with no default, so it has nothing to take when a synced row has
    /// no value for it, such as a row saved before the column existed.
    case noDefault(table: String, column: String)
    /// A plaintext column whose default isn't a value the column takes, such as text in an `INTEGER` column,
    /// or NULL in a `NOT NULL` one. A synced row with no value for the column takes the default.
    case defaultDoesntFit(table: String, column: String)
    /// A column in the sealed table that isn't text that can be NULL, with no default.
    case invalidSealedColumn(table: String, column: String)
    /// A reference that isn't text in both tables, with the same nullability, and a foreign key to its
    /// parent's `id` that deletes it with its parent (`ON DELETE CASCADE`).
    case invalidReference(table: String, column: String)
    /// A foreign key on a column that isn't a described reference.
    case undescribedForeignKey(table: String, column: String)
    /// A uniqueness constraint other than the primary key. Synced rows merge field by field, so nothing can
    /// keep a value unique.
    case uniquenessConstraint(table: String)
    /// A sealed table that no description covers, so nothing would keep it in step.
    case undescribedSealedTable(String)

    public var description: String {
        switch self {
        case .invalidName(let name):
            "\"\(name)\" isn't a plain table or column name"
        case .duplicateTable(let table):
            "\(table) is described twice"
        case .duplicateColumn(let table, let column):
            "\(table).\(column) is described twice, or is the ID"
        case .nothingToSync(let table):
            "\(table) has no column to sync besides its ID"
        case .parentNotDescribedFirst(let table, let column, let parent):
            "\(table).\(column) refers to \(parent), which isn't described before it"
        case .missingTable(let table):
            "\(table) isn't in the database"
        case .notStrict(let table):
            "\(table) isn't a STRICT table"
        case .checkConstraint(let table):
            "\(table) has a CHECK constraint"
        case .columnsDontMatch(let table, let missing, let extra):
            "\(table)'s columns don't match its description: missing \(missing), extra \(extra)"
        case .invalidPrimaryKey(let table):
            "\(table)'s primary key isn't its text ID column"
        case .noDefault(let table, let column):
            "\(table).\(column) is NOT NULL with no default"
        case .defaultDoesntFit(let table, let column):
            "\(table).\(column)'s default isn't a value the column takes"
        case .invalidSealedColumn(let table, let column):
            "\(table).\(column) isn't text that can be NULL, with no default"
        case .invalidReference(let table, let column):
            "\(table).\(column) isn't a text reference to its parent's ID, deleted with it"
        case .undescribedForeignKey(let table, let column):
            "\(table).\(column) has a foreign key but isn't a described reference"
        case .uniquenessConstraint(let table):
            "\(table) has a uniqueness constraint besides its primary key"
        case .undescribedSealedTable(let table):
            "\(table) isn't covered by any synced table's description"
        }
    }
}
