import GRDB
import Sealing

/// A synced table as the database defines it, checked against its description. The triggers and the
/// statement that opens a row are generated from it (`MirroredTable+SQL.swift`).
struct MirroredTable {
    /// A column that holds the ID of a row in another synced table.
    struct Reference {
        let column: String
        /// The parent's plaintext table.
        let parent: String
        let isNullable: Bool
    }

    /// A column whose values are sealed.
    struct SealedColumn {
        let name: String
        /// SQL for the value the plaintext column takes when a synced row has none for it, such as a row
        /// saved before the column existed: the column's default, or NULL.
        let missingValue: String
        /// The storage classes the plaintext column takes, as SQLite's `typeof()` names them, separated by
        /// spaces. A value of any other class waits instead of being opened into it.
        let accepts: String
    }

    /// The plaintext table, such as `tasks`.
    let plain: String
    /// The sealed table, such as `sealedTasks`.
    let sealed: String
    let references: [Reference]
    let sealedColumns: [SealedColumn]
}

// MARK: - Checking the descriptions

extension SealedMirror {
    /// Checks the descriptions, then each pair of tables in the database, and returns the tables parents
    /// first.
    ///
    /// - Throws: `SyncSchemaError` if a description is invalid or doesn't match the database.
    func resolve(in db: Database) throws -> [MirroredTable] {
        try checkDescriptions()
        guard try db.tableExists(Self.unopenedRows, in: "main") else {
            throw SyncSchemaError.missingTable(Self.unopenedRows)
        }
        try checkEverySealedTableIsDescribed(in: db)
        return try tables.map { try MirroredTable(checking: $0, in: db) }
    }

    /// Checks what the descriptions say on their own. SQLite ignores the case of names, so this does too.
    private func checkDescriptions() throws(SyncSchemaError) {
        var plainTables: Set<String> = []
        var allTables: Set<String> = []
        for table in tables {
            for name in [table.name] + table.syncedColumns where !FieldAddress.isPlainName(name) {
                throw .invalidName(name)
            }
            guard !table.syncedColumns.isEmpty else { throw .nothingToSync(table: table.name) }
            var columns: Set = ["id"]
            for column in table.syncedColumns where !columns.insert(column.lowercased()).inserted {
                throw .duplicateColumn(table: table.name, column: column)
            }
            for reference in table.references where !plainTables.contains(reference.parent.lowercased()) {
                throw .parentNotDescribedFirst(table: table.name, column: reference.column, parent: reference.parent)
            }
            for name in [table.name, table.sealedName] where !allTables.insert(name.lowercased()).inserted {
                throw .duplicateTable(name)
            }
            plainTables.insert(table.name.lowercased())
        }
    }

    /// Checks that a description covers every table whose name starts with `sealed`, so a synced table can't
    /// lose its triggers by being left out.
    private func checkEverySealedTableIsDescribed(in db: Database) throws {
        let described = Set(tables.map { $0.sealedName.lowercased() })
        let sealedTables = try String.fetchAll(
            db,
            sql: #"SELECT "name" FROM "main"."sqlite_schema" WHERE "type" = 'table' AND "name" LIKE 'sealed%'"#
        )
        for table in sealedTables.sorted() where !described.contains(table.lowercased()) {
            throw SyncSchemaError.undescribedSealedTable(table)
        }
    }
}

// MARK: - Checking each table

extension MirroredTable {
    /// Checks both tables that `table` describes.
    ///
    /// - Throws: `SyncSchemaError` if either doesn't match the description.
    init(checking table: SyncedTable, in db: Database) throws {
        let plainInfo = try Self.checkedColumns(of: table.name, describedBy: table, in: db)
        let sealedInfo = try Self.checkedColumns(of: table.sealedName, describedBy: table, in: db)
        try Self.checkForeignKeys(of: table.name, describedBy: table, in: db) { $0.parent }
        try Self.checkForeignKeys(of: table.sealedName, describedBy: table, in: db) {
            SyncedTable.sealedName(of: $0.parent)
        }

        plain = table.name
        sealed = table.sealedName
        // `checkedColumns` found every described column in both tables, so the lookups below succeed.
        references = try table.references.map { reference in
            guard let plainColumn = plainInfo[reference.column], let sealedColumn = sealedInfo[reference.column],
                plainColumn.isText, sealedColumn.isText, plainColumn.isNotNull == sealedColumn.isNotNull
            else { throw SyncSchemaError.invalidReference(table: table.name, column: reference.column) }
            return Reference(column: reference.column, parent: reference.parent, isNullable: !plainColumn.isNotNull)
        }
        sealedColumns = try table.sealedColumns.map { name in
            guard let sealedColumn = sealedInfo[name], sealedColumn.isText, !sealedColumn.isNotNull,
                sealedColumn.defaultSQL == nil
            else { throw SyncSchemaError.invalidSealedColumn(table: table.sealedName, column: name) }
            guard let plainColumn = plainInfo[name], !plainColumn.isNotNull || plainColumn.defaultSQL != nil else {
                throw SyncSchemaError.noDefault(table: table.name, column: name)
            }
            // The default comes from the database's own schema, and is a constant expression.
            let missingValue = plainColumn.defaultSQL.map { "(\($0))" } ?? "NULL"
            let missingValueClass = try String.fetchOne(db, sql: "SELECT typeof(\(missingValue))")
            guard let missingValueClass, plainColumn.accepts.contains(missingValueClass) else {
                throw SyncSchemaError.defaultDoesntFit(table: table.name, column: name)
            }
            return SealedColumn(
                name: name,
                missingValue: missingValue,
                accepts: plainColumn.accepts.joined(separator: " ")
            )
        }
    }

    /// The table's columns by name, after checking that the table is `STRICT` with no `CHECK` constraint,
    /// has exactly the described columns with the text `id` as its primary key, and has no other uniqueness
    /// constraint.
    private static func checkedColumns(
        of name: String,
        describedBy table: SyncedTable,
        in db: Database
    ) throws -> [String: ColumnInfo] {
        guard try db.tableExists(name, in: "main") else { throw SyncSchemaError.missingTable(name) }
        let isStrict = try Bool.fetchOne(
            db,
            sql: #"SELECT "strict" FROM pragma_table_list(?) WHERE "schema" = 'main'"#,
            arguments: [name]
        )
        guard isStrict == true else { throw SyncSchemaError.notStrict(name) }
        let createTable = try String.fetchOne(
            db,
            sql: #"SELECT "sql" FROM "main"."sqlite_schema" WHERE "type" = 'table' AND "name" = ? COLLATE NOCASE"#,
            arguments: [name]
        )
        guard !CreateTableSQL.hasCheckConstraint(createTable ?? "") else {
            throw SyncSchemaError.checkConstraint(table: name)
        }

        let columns = try db.columns(in: name, in: "main")
        let found = Set(columns.map(\.name))
        let described = Set(["id"] + table.syncedColumns)
        guard found == described else {
            throw SyncSchemaError.columnsDontMatch(
                table: name,
                missing: described.subtracting(found).sorted(),
                extra: found.subtracting(described).sorted()
            )
        }
        let byName = Dictionary(columns.map { ($0.name, $0) }, uniquingKeysWith: { first, _ in first })
        guard try db.primaryKey(name, in: "main").columns == ["id"], byName["id"]?.isText == true else {
            throw SyncSchemaError.invalidPrimaryKey(table: name)
        }
        let indexes = try db.indexes(on: name, in: "main")
        guard !indexes.contains(where: { $0.isUnique && $0.origin != .primaryKeyConstraint }) else {
            throw SyncSchemaError.uniquenessConstraint(table: name)
        }
        return byName
    }

    /// Checks that each reference has one foreign key, of its own, to its parent's `id`, which deletes the
    /// row with its parent, and that no other column has a foreign key.
    ///
    /// - Parameter parent: The table a reference points to in this copy: the parent's plaintext table, or
    ///   its sealed table.
    private static func checkForeignKeys(
        of name: String,
        describedBy table: SyncedTable,
        in db: Database,
        parent: (SyncedTable.Reference) -> String
    ) throws {
        let foreignKeys = try Row.fetchAll(
            db,
            sql: """
                SELECT "id", "table", "from", "to", "on_delete"
                FROM pragma_foreign_key_list(?, 'main')
                ORDER BY "id", "seq"
                """,
            arguments: [name]
        )
        let references = table.references.map(\.column)
        for key in foreignKeys where !references.contains(key["from"]) {
            throw SyncSchemaError.undescribedForeignKey(table: name, column: key["from"])
        }
        for reference in table.references {
            let keys = foreignKeys.filter { $0["from"] == reference.column }
            guard keys.count == 1, let key = keys.first,
                foreignKeys.filter({ $0["id"] == key["id"] as Int }).count == 1,
                (key["table"] as String).lowercased() == parent(reference).lowercased(),
                ((key["to"] as String?) ?? "id").lowercased() == "id",
                key["on_delete"] == "CASCADE"
            else { throw SyncSchemaError.invalidReference(table: name, column: reference.column) }
        }
    }
}

extension ColumnInfo {
    fileprivate var isText: Bool {
        type.uppercased() == "TEXT"
    }

    /// The column's default as SQL, or `nil` if it has none. `DEFAULT NULL` counts as none.
    fileprivate var defaultSQL: String? {
        guard let defaultValueSQL, defaultValueSQL.uppercased() != "NULL" else { return nil }
        return defaultValueSQL
    }

    /// The storage classes a column of a `STRICT` table stores, as `typeof()` names them. A `REAL` column
    /// stores an integer as a real, so it takes both.
    fileprivate var accepts: [String] {
        let classes =
            switch type.uppercased() {
            case "INT", "INTEGER": ["integer"]
            case "REAL": ["real", "integer"]
            case "TEXT": ["text"]
            case "BLOB": ["blob"]
            default: ["integer", "real", "text", "blob"]  // ANY, the only other type a STRICT table allows
            }
        return isNotNull ? classes : classes + ["null"]
    }
}
