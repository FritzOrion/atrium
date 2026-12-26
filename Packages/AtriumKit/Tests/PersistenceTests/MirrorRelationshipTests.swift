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

    @Test("A list and its task from another device open as they arrive")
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
        try fixture.fromSync(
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
        try fixture.fromSync("sealedLists", groceries, asIs: ["title": "not sealed"])
        try syncTask(milk, in: groceries)

        #expect(try fixture.count("tasks") == 0)
        #expect(try fixture.waitingRows() == ["sealedLists \(groceries.lowercased)", "sealedTasks \(milk.lowercased)"])

        try syncList(groceries, "Groceries")

        #expect(try fixture.openWaitingRows() == 1)
        #expect(try fixture.values("tasks", milk)?["title"] == .text("Milk"))
        #expect(try fixture.waitingRows().isEmpty)
    }

    @Test("A task moved to another list on another device moves here")
    func move() throws {
        try syncList(groceries, "Groceries")
        try syncList(errands, "Errands")
        try syncTask(milk, in: groceries)

        try fixture.fromSync("sealedTasks", milk, asIs: ["listID": errands.lowercased])

        #expect(try fixture.values("tasks", milk)?["listID"] == .text(errands.lowercased))
        #expect(try fixture.values("tasks", milk)?["title"] == .text("Milk"))
    }

    @Test("A note can have no list")
    func noParent() throws {
        let note = UUID()
        try fixture.fromSync("sealedNotes", note, sealing: ["title": .text("Loose")], asIs: ["listID": nil])
        #expect(try fixture.values("notes", note)?["listID"] == .null)
        #expect(try fixture.waitingRows().isEmpty)
    }

    // MARK: - Helpers

    /// Brings the list `id` from another device.
    private func syncList(_ id: UUID, _ title: String) throws {
        try fixture.fromSync("sealedLists", id, sealing: ["title": .text(title)])
    }

    /// Brings the task `id`, titled "Milk", from another device, in `list`.
    private func syncTask(_ id: UUID, in list: UUID) throws {
        try fixture.fromSync("sealedTasks", id, sealing: ["title": .text("Milk")], asIs: ["listID": list.lowercased])
    }
}
