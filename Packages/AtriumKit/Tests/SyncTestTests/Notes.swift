import Foundation
import GRDB
import Persistence
import SQLiteData

@testable import SyncTest

/// The test app's database, new and temporary. What another device changes arrives in the same tables, so a test plays that
/// device by writing in them too.
struct Notes {
    let items: Items

    init() async throws {
        items = Items(try await MadeUpData.database { URL(filePath: "/unused/in/tests.sqlite") }.open())
    }

    func add(title: String = "", body: String = "", list: UUID? = nil) async throws -> SyncedItem {
        let note = Note(id: UUID(), listID: list, title: title, body: body)
        try await items.add(note)
        return .note(note.id)
    }

    func addList(_ title: String = "") async throws -> SyncedItem {
        let list = NoteList(id: UUID(), title: title)
        try await items.add(list)
        return .list(list.id)
    }

    func change(_ item: SyncedItem, _ change: @escaping @Sendable (inout Updates<Note>) -> Void) async throws {
        try await items.database.write { db in try Note.find(item.id).update(set: change).execute(db) }
    }

    /// Moves an item to the trash and erases it there, with what the trash lists inside it.
    func erase(_ item: SyncedItem) async throws {
        try await items.moveToTrash(item)
        try await items.erase([item] + hidden(with: item))
    }

    func hidden(with item: SyncedItem) async throws -> [SyncedItem] {
        try await items.database.read { [mirror = items.mirror] db in try mirror.hidden(with: [item], in: db) }
    }

    /// The titles and texts of all notes, by title.
    var all: [[String]] {
        get async throws {
            try await items.database.read { db in
                try Note.order { ($0.title, $0.body) }.fetchAll(db).map { [$0.title, $0.body] }
            }
        }
    }

    func note(_ item: SyncedItem) async throws -> Note? {
        try await items.database.read { db in try Note.find(item.id).fetchOne(db) }
    }

    func open(_ item: SyncedItem) async throws -> Draft? {
        try await items.database.read { db in try Draft(of: item, in: db) }
    }

    func look(_ draft: Draft) async throws -> Draft {
        try await items.database.write { db in try draft.look(in: db) }
    }
}
