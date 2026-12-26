/// A table that syncs, described once. Atrium generates the triggers that keep its sealed copy in step from
/// this description, so a synced table can't miss one (ADR 0017).
///
/// Each synced table is a pair of tables with the same columns:
/// - **The plaintext table** (`name`, such as `tasks`) is the one the app reads and writes. It never leaves
///   the device.
/// - **The sealed table** (`sealedName`, such as `sealedTasks`) is the one that syncs. Each sealed column holds
///   a sealed value, so the sync service gets only ciphertext (ADR 0024).
///
/// In both, `id` is the primary key: a UUID, as text. References to other synced tables, such as a task's
/// list, sync as they are, so the triggers can look up the row they name. The sync service sees which item
/// belongs to which, by ID, and nothing else about them.
///
/// Every reference is optional, because an item outlives its list. In the plaintext table it has a foreign key
/// that clears it when the list is erased (`ON DELETE SET NULL`). The sealed table has no foreign keys, and
/// keeps the ID.
///
/// `SealedMirror` checks each description against the database when Atrium opens it.
public struct SyncedTable: Hashable, Sendable {
    /// The plaintext table, such as `tasks`.
    public let name: String
    /// The columns whose values are sealed before they sync: every column except `id` and the references.
    public let sealedColumns: [String]
    /// The columns that hold the ID of a row in another synced table.
    public let references: [Reference]

    /// - Parameters:
    ///   - name: The plaintext table, such as `tasks`.
    ///   - sealedColumns: Every column except `id` and the references, such as `["title", "isDone"]`.
    ///   - references: Each column that holds another synced row's ID, with the plaintext table it points
    ///     to, such as `["listID": "lists"]`.
    public init(_ name: String, sealing sealedColumns: [String], references: KeyValuePairs<String, String> = [:]) {
        self.name = name
        self.sealedColumns = sealedColumns
        self.references = references.map { Reference(column: $0.key, parent: $0.value) }
    }

    /// The sealed table: `sealed` followed by `name` with its first letter capitalized, such as
    /// `sealedTasks`.
    ///
    /// It's also the name the sync service sees, and part of every sealed value's address, so it never changes.
    public var sealedName: String {
        Self.sealedName(of: name)
    }

    /// The sealed table of the plaintext table `name`.
    static func sealedName(of name: String) -> String {
        "sealed" + name.prefix(1).uppercased() + name.dropFirst()
    }

    /// Every column except `id`: the references, then the sealed columns.
    var syncedColumns: [String] {
        references.map(\.column) + sealedColumns
    }
}

extension SyncedTable {
    /// A column that holds the ID of a row in another synced table, such as a task's `listID`.
    public struct Reference: Hashable, Sendable {
        /// The column, such as `listID`.
        public let column: String
        /// The plaintext table the column points to, such as `lists`, spelled as its description spells it.
        public let parent: String
    }
}
