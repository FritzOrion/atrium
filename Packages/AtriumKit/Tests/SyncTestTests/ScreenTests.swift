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

    @Test("Lists in the trash, with how many notes go with each")
    func trashedLists() async throws {
        let notes = try await Notes()
        let (empty, full) = (try await notes.addList("Empty"), try await notes.addList("Full"))
        _ = try await notes.addList("Not in the trash")
        for _ in 1...2 { _ = try await notes.add(list: full.id) }
        // It was in the trash before its list, and stays there if the list returns.
        try await notes.items.moveToTrash(try await notes.add(list: full.id))
        try await notes.items.moveToTrash(empty)
        try await notes.items.moveToTrash(full)
        let lists = try await notes.items.database.read { db in try TrashedList.all.fetchAll(db) }
        #expect(Dictionary(uniqueKeysWithValues: lists.map { ($0.title, $0.noteCount) }) == ["Empty": 0, "Full": 2])

        try await notes.items.erase(full)
        #expect(try await notes.all.count == 1)
    }

    @Test(
        "Erasing asks by name, and says what goes too",
        arguments: [
            ("Plans", 0, "Erase “Plans” for good?"),
            ("Plans", 1, "Erase “Plans” with the note in it for good?"),
            ("", 3, "Erase this list with the 3 notes in it for good?"),
        ])
    func question(title: String, count: Int, question: String) {
        #expect(TrashView.Entry(TrashedList(id: UUID(), title: title, noteCount: count)).question == question)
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
