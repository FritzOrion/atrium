import Core
import Foundation
import GRDB
import Persistence
import SQLiteData

/// What the owner can do with made-up lists and notes, apart from writing in them (`ItemEditor`). Everything goes through
/// Atrium's own data layer.
struct Items: Sendable {
    let database: any DatabaseWriter
    let mirror: SealedMirror

    init(_ opened: SharedDatabase.Opened) {
        (database, mirror) = (opened.database, opened.mirror)
    }

    /// Does what a button asks for, in a task of its own, so that closing the screen doesn't stop it.
    @MainActor func attempt(_ action: @escaping @MainActor (Items) async throws -> Void) {
        Task {
            do {
                try await action(self)
            } catch {
                Log.data.error("A change to the made-up notes wasn't saved")
            }
        }
    }

    func add(_ note: Note) async throws {
        try await database.write { db in try Note.insert { note }.execute(db) }
    }

    func add(_ list: NoteList) async throws {
        try await database.write { db in try NoteList.insert { list }.execute(db) }
    }

    /// Moves a note to a list, or out of every list.
    func move(_ note: UUID, to list: UUID?) async throws {
        try await database.write { db in try Note.find(note).update { $0.listID = #bind(list) }.execute(db) }
    }

    func moveToTrash(_ item: SyncedItem) async throws {
        try await database.write { db in try mirror.moveToTrash([item], in: db) }
    }

    func putBack(_ item: SyncedItem) async throws {
        try await database.write { db in try mirror.putBack([item], in: db) }
    }

    /// Erases items that the trash lists for good. A note that it didn't list stays, and leaves its list.
    func erase(_ items: [SyncedItem]) async throws {
        try await database.write { db in _ = try mirror.erase(items, in: db) }
    }
}
