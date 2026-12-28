import Core
import Foundation
import Persistence
import SQLiteData
import Sealing

/// A note as the owner sees it. This and the types below read the tables of `MadeUpData`.
@Table("visibleNotes")
struct VisibleNote: Identifiable, Sendable {
    let id: UUID
    var listID: UUID?
    var title: String
    var body: String
}

@Table("visibleLists")
struct VisibleList: Identifiable, Hashable, Sendable {
    let id: UUID
    var title: String
}

/// A note, also in the trash or in a list that is.
@Table("notes")
struct Note: Identifiable, Sendable {
    let id: UUID
    var listID: UUID?
    var title = ""
    var body = ""
    /// When it was moved to the trash, as text, which sorts by date.
    var deletedAt: String?
}

/// A list, also in the trash.
@Table("lists")
struct NoteList: Identifiable, Sendable {
    let id: UUID
    var title = ""
    var deletedAt: String?
}

extension SyncedItem {
    static func note(_ id: UUID) -> SyncedItem { SyncedItem(Note.tableName, id) }
    static func list(_ id: UUID) -> SyncedItem { SyncedItem(NoteList.tableName, id) }

    var isNote: Bool { table == Note.tableName }
}

/// The test app's database: made-up lists and notes, in tables that sync as Atrium's will.
enum MadeUpData {
    /// - Parameter url: Where the database is. It's never Atrium's own.
    static func database(at url: @escaping @Sendable () throws -> URL) -> SharedDatabase {
        SharedDatabase(at: url, keys: SealingKeys(Keyring(current: key)), migrator: migrator, mirror: mirror)
    }

    /// The key from the sealed format's test vectors, which every copy of the test app shares. It protects nothing.
    private static let key = (try? ContentKey(rawRepresentation: Data(0..<32))) ?? .generate()

    static let mirror = SealedMirror([
        SyncedTable(NoteList.tableName, item: "list", sealing: [.name("title", label: "List name")]),
        SyncedTable(
            Note.tableName, item: "note", sealing: [.name("title", label: "Note title"), .text("body", label: "Note")],
            belongsTo: ["listID": NoteList.tableName]),
    ])

    static var migrator: DatabaseMigrator {
        var migrator = DatabaseMigrator()
        migrator.registerMigration("Sync Test: create lists and notes") { db in
            try db.execute(
                sql: """
                    CREATE TABLE "lists" (
                        "id" TEXT PRIMARY KEY NOT NULL ON CONFLICT REPLACE DEFAULT (uuid()),
                        "title" TEXT NOT NULL DEFAULT '', "deletedAt" TEXT
                    ) STRICT;
                    CREATE TABLE "sealedLists" (
                        "id" TEXT PRIMARY KEY NOT NULL, "title" TEXT, "deletedAt" TEXT
                    ) STRICT;
                    CREATE TABLE "notes" (
                        "id" TEXT PRIMARY KEY NOT NULL ON CONFLICT REPLACE DEFAULT (uuid()),
                        "listID" TEXT REFERENCES "lists"("id") ON DELETE SET NULL,
                        "title" TEXT NOT NULL DEFAULT '', "body" TEXT NOT NULL DEFAULT '', "deletedAt" TEXT
                    ) STRICT;
                    CREATE INDEX "notes_listID" ON "notes"("listID");
                    CREATE TABLE "sealedNotes" (
                        "id" TEXT PRIMARY KEY NOT NULL, "listID" TEXT, "title" TEXT, "body" TEXT, "deletedAt" TEXT
                    ) STRICT;
                    """)
        }
        return migrator
    }
}
