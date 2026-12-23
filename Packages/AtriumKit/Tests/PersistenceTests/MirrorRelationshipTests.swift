import Foundation
import GRDB
import Sealing
import Testing

@testable import Persistence

@Suite("Rows that belong to other rows")
struct MirrorRelationshipTests {
    let fixture: MirrorFixture
    let groceries = UUID()
    let errands = UUID()
    let milk = UUID()

    init() throws {
        fixture = try MirrorFixture()
    }

    @Test("A list and its task from iCloud open together, in the order SQLiteData saves them")
    func parentThenChild() throws {
        try syncList(groceries, "Groceries")
        try syncTask(milk, in: groceries)

        #expect(try fixture.values("tasks", milk)?["listID"] == .text(groceries.lowercased))
        #expect(try fixture.waitingRows().isEmpty)
    }

    @Test("Rows that wait for the key open in one pass, parents first")
    func parentsFirst() throws {
        fixture.keys.update(nil)
        let note = UUID()
        try syncList(groceries, "Groceries")
        try syncTask(milk, in: groceries)
        try fixture.fromICloud(
            "sealedNotes", note, sealing: ["title": .text("Recipe")], asIs: ["listID": groceries.lowercased]
        )

        fixture.keys.update(fixture.keyring)

        #expect(try fixture.openWaitingRows() == 3)
        #expect(try fixture.values("tasks", milk)?["listID"] == .text(groceries.lowercased))
        #expect(try fixture.values("notes", note)?["listID"] == .text(groceries.lowercased))
        #expect(try fixture.waitingRows().isEmpty)
    }

    @Test("A task whose list can't be opened waits for it")
    func childWaitsForParent() throws {
        try fixture.fromICloud("sealedLists", groceries, asIs: ["title": "not sealed"])
        try syncTask(milk, in: groceries)

        #expect(try fixture.count("tasks") == 0)
        #expect(try fixture.waitingRows() == ["sealedLists \(groceries.lowercased)", "sealedTasks \(milk.lowercased)"])

        try syncList(groceries, "Groceries")

        #expect(try fixture.openWaitingRows() == 1)
        #expect(try fixture.values("tasks", milk)?["title"] == .text("Milk"))
        #expect(try fixture.waitingRows().isEmpty)
    }

    @Test("A task moved to another list in iCloud moves here")
    func move() throws {
        try syncList(groceries, "Groceries")
        try syncList(errands, "Errands")
        try syncTask(milk, in: groceries)

        try fixture.fromICloud("sealedTasks", milk, asIs: ["listID": errands.lowercased])

        #expect(try fixture.values("tasks", milk)?["listID"] == .text(errands.lowercased))
        #expect(try fixture.values("tasks", milk)?["title"] == .text("Milk"))
    }

    @Test("A note can have no list")
    func noParent() throws {
        let note = UUID()
        try fixture.fromICloud("sealedNotes", note, sealing: ["title": .text("Loose")], asIs: ["listID": nil])
        #expect(try fixture.values("notes", note)?["listID"] == .null)
        #expect(try fixture.waitingRows().isEmpty)
    }

    @Test("A list deleted in iCloud takes its tasks with it, and their places on the waiting list")
    func deleteParent() throws {
        let bread = UUID()
        try syncList(groceries, "Groceries")
        try syncTask(milk, in: groceries)
        try fixture.fromICloud("sealedTasks", bread, asIs: ["listID": groceries.lowercased, "title": "not sealed"])
        #expect(try fixture.waitingRows() == ["sealedTasks \(bread.lowercased)"])
        try fixture.logWrites(to: "sealedTasks")

        try fixture.fromICloud(#"DELETE FROM "sealedLists" WHERE "id" = ?"#, [groceries.lowercased])

        for table in ["lists", "sealedLists", "tasks", "sealedTasks"] {
            #expect(try fixture.count(table) == 0, "\(table)")
        }
        #expect(try fixture.waitingRows().isEmpty)
        // SQLiteData sees the tasks' deletes as part of the change from iCloud, so it sends nothing back.
        #expect(try fixture.writes(to: "sealedTasks") == ["DELETE while syncing", "DELETE while syncing"])
    }

    @Test("Signing out of iCloud, when SQLiteData deletes every synced row, deletes every plaintext copy too")
    func signOut() throws {
        try syncList(groceries, "Groceries")
        try syncTask(milk, in: groceries)
        try fixture.fromICloud("sealedLists", errands, asIs: ["title": "not sealed"])
        try fixture.edit(#"INSERT INTO "notes" ("title") VALUES ('Mine')"#)

        for table in ["sealedLists", "sealedTasks", "sealedNotes"] {
            try fixture.fromICloud("DELETE FROM \(table.quoted)")
        }

        for table in ["lists", "tasks", "notes", "sealedLists", "sealedTasks", "sealedNotes", "unopenedRows"] {
            #expect(try fixture.count(table) == 0, "\(table)")
        }
    }

    // MARK: - Helpers

    /// Brings the list `id` from iCloud.
    private func syncList(_ id: UUID, _ title: String) throws {
        try fixture.fromICloud("sealedLists", id, sealing: ["title": .text(title)])
    }

    /// Brings the task `id`, titled "Milk", from iCloud, in `list`.
    private func syncTask(_ id: UUID, in list: UUID) throws {
        try fixture.fromICloud("sealedTasks", id, sealing: ["title": .text("Milk")], asIs: ["listID": list.lowercased])
    }
}
