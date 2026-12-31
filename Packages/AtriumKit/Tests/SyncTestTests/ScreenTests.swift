import Foundation
import ModuleKit
import Persistence
import Testing

@testable import SyncTest

@Suite("What the screens list")
struct ScreenTests {
    @Test("Notes by title, with only the start of their text, and none from the trash")
    func rows() async throws {
        let notes = try await Notes()
        let list = try await notes.addList()
        _ = try await notes.add(title: "banana")
        _ = try await notes.add(title: "Apple", body: String(repeating: "a", count: 1000))
        _ = try await notes.add()
        try await notes.items.moveToTrash(try await notes.add(title: "trashed"))
        _ = try await notes.add(title: "hidden with its list", list: list.id)
        try await notes.items.moveToTrash(list)
        let rows = try await notes.items.database.read { db in try NoteRow.all.fetchAll(db) }
        #expect(rows.map(\.title) == ["", "Apple", "banana"])
        #expect(rows[1].start.count == 80)
    }

    @Test("The trash lists each note that's hidden with its list, and erasing takes only what it listed")
    func hiddenNotes() async throws {
        let notes = try await Notes()
        let (full, shown) = (try await notes.addList("Full"), try await notes.addList("Not in the trash"))
        for title in ["Milk", "Bread"] { _ = try await notes.add(title: title, list: full.id) }
        _ = try await notes.add(title: "Shown", list: shown.id)
        // It was in the trash before its list, and stays there if the list returns.
        try await notes.items.moveToTrash(try await notes.add(title: "On its own", list: full.id))
        try await notes.items.moveToTrash(full)
        let listed = try await notes.items.database.read { db in try HiddenNote.all.fetchAll(db) }
        #expect(listed.map(\.title) == ["Bread", "Milk"])
        #expect(listed.map(\.listID) == [full.id, full.id])
        #expect(try await Set(notes.hidden(with: full)) == Set(listed.map { .note($0.id) }))

        // Another device adds a note to the list just before the owner erases it.
        _ = try await notes.add(title: "New", list: full.id)
        try await notes.items.erase([full] + listed.map { .note($0.id) })
        #expect(try await notes.all.map(\.first) == ["New", "On its own", "Shown"])
        #expect(
            try await notes.items.database.read { db in try VisibleNote.order(by: \.title).fetchAll(db).map(\.title) }
                == ["New", "Shown"])
    }

    @Test(
        "A list in the trash names what goes with it, and erasing it asks",
        arguments: [
            ("Plans", [], nil, "Erase “Plans” for good?"),
            ("Plans", ["Milk"], "With “Milk”", "Erase “Plans” with the note in it for good?"),
            (
                "", ["Bread", "", "Milk"], "With “Bread”, Untitled note, and “Milk”",
                "Erase this list with the 3 notes in it for good?"
            ),
        ] as [(String, [String], String?, String)])
    func question(title: String, inside: [String], contents: String?, question: String) {
        let list = NoteList(id: UUID(), title: title)
        let entry = TrashView.Entry(list, with: inside.map { HiddenNote(id: UUID(), listID: list.id, title: $0) })
        #expect(entry.contents == contents)
        #expect(entry.question == question)
    }

    @Test("Links open the screens")
    func links() throws {
        let id = UUID()
        func page(_ path: String) throws -> Page? {
            let url = try #require(URL(string: "atrium://sync-test/\(path)"))
            return Page(try #require(Route(url: url)))
        }
        #expect(try page("lists") == .lists)
        #expect(try page("trash") == .trash)
        #expect(try page("notes/\(id)") == .item(.note(id)))
        #expect(try page("lists/\(id)") == .item(.list(id)))
        #expect(try page("notes/7") == nil)
        #expect(try page("elsewhere/\(id)") == nil)
        #expect(try page("") == nil)
    }

    @Test("The data is in a folder of the test app's own, or in the one a script gives")
    func folder() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        #expect(try SyncTestCopy.databaseURL(in: folder).path().hasPrefix(folder.path()))
    }
}
