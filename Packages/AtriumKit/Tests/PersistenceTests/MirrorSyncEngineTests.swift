import Foundation
import GRDB
import SQLiteData
import Testing

@testable import Persistence

/// The fixture's sealed tables, as SQLiteData's sync engine sees them.
@Table("sealedLists")
private struct SealedList: Identifiable {
    let id: UUID
    var title: String?
}

@Table("sealedTasks")
private struct SealedTask: Identifiable {
    let id: UUID
    var listID: SealedList.ID
    var title: String?
    var isDone: String?
}

@Table("sealedNotes")
private struct SealedNote: Identifiable {
    let id: UUID
    var listID: SealedList.ID?
    var title: String?
    var body: String?
    var isPinned: String?
    var score: String?
    var thumbnail: String?
    var color: String?
    var extra: String?
}

/// Atrium's sealed tables with SQLiteData's own sync engine, which talks to a stand-in for CloudKit in tests.
@Suite("With SQLiteData's sync engine")
struct MirrorSyncEngineTests {
    let fixture: MirrorFixture
    let syncEngine: SyncEngine

    init() throws {
        fixture = try MirrorFixture(standInForSync: false)
        syncEngine = try SyncEngine(
            for: fixture.database,
            tables: SealedList.self, SealedTask.self, SealedNote.self
        )
    }

    @Test("SQLiteData accepts the sealed tables, and syncs the owner's edits through them")
    func edits() throws {
        let list = UUID()
        let task = UUID()
        try fixture.edit(#"INSERT INTO "lists" ("id", "title") VALUES (?, 'Groceries')"#, [list.lowercased])
        try fixture.edit(
            #"INSERT INTO "tasks" ("id", "listID", "title") VALUES (?, ?, 'Milk')"#,
            [task.lowercased, list.lowercased]
        )

        #expect(try syncedRecords() == ["sealedLists \(list.lowercased)", "sealedTasks \(task.lowercased)"])
    }

    @Test("Signing out deletes both copies of every row, as part of SQLiteData's own write")
    func signOut() async throws {
        let list = UUID()
        try fixture.edit(#"INSERT INTO "lists" ("id", "title") VALUES (?, 'Groceries')"#, [list.lowercased])
        try fixture.edit(#"INSERT INTO "tasks" ("listID") VALUES (?)"#, [list.lowercased])
        try fixture.edit(#"INSERT INTO "notes" ("title") VALUES ('Loose')"#)
        for table in ["lists", "tasks", "notes"] {
            try fixture.logWrites(to: table)
        }

        try await syncEngine.deleteLocalData()

        for table in ["lists", "tasks", "notes", "sealedLists", "sealedTasks", "sealedNotes", "unopenedRows"] {
            #expect(try fixture.count(table) == 0, "\(table)")
        }
        // Atrium's triggers saw SQLiteData's flag, so they deleted the plaintext copies without sealing anything.
        #expect(try fixture.writes(to: "lists") == ["DELETE while syncing"])
        #expect(try fixture.writes(to: "tasks") == ["DELETE while syncing"])
        #expect(try fixture.writes(to: "notes") == ["DELETE while syncing"])
    }

    /// The records SQLiteData keeps track of, as "record type, ID", sorted.
    private func syncedRecords() throws -> [String] {
        // SQLiteData attaches its tables to the connection that writes.
        try fixture.database.write { db in
            try SyncMetadata.all.fetchAll(db).map { "\($0.recordType) \($0.recordPrimaryKey)" }.sorted()
        }
    }
}
