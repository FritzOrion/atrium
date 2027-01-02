import Foundation
import Sealing
import Testing

@testable import Persistence
@testable import Sync

@Suite("The kept texts, as the owner sees them")
@MainActor
struct KeptModelTests {
    let fixture: ModelFixture
    var model: SyncModel { fixture.model }

    init() throws {
        fixture = try ModelFixture()
    }

    /// Has the service keep a text of `item`, and says so in the next page, as it would after a conflict.
    @discardableResult
    func keep(
        _ text: String, from column: String = "body", of item: SyncedItem, at date: Date? = nil
    ) throws -> KeptKey {
        let kept = try fixture.field(column, text, of: item, at: date)
        let winner = try fixture.field("color", "blue", of: item)
        fixture.service.set {
            $0.kept.append(kept)
            // A page holds each field once.
            $0.arriving.removeAll { $0.id == winner.id }
            $0.arriving.append(winner)
        }
        return try JSONDecoder().decode(KeptKey.self, from: JSONEncoder().encode(kept))
    }

    func texts() -> [String]? { model.kept?.map(\.text.text) }

    @Test(
        "They're read when a sync brought something, when Atrium starts and when their screen opens, not on every check"
    )
    func reading() async throws {
        try await fixture.start()
        try await until("the first reading") { model.kept == [] }
        let first = fixture.count(of: .kept)
        try await fixture.wait(5)
        try await fixture.wait(5)
        #expect(fixture.count(of: .kept) == first)

        let note = try await fixture.addNote("Cabin weekend")
        try keep("older", of: note, at: fixture.world.time - 2 * hour)
        try keep("newer", from: "title", of: note, at: fixture.world.time - hour)
        try await fixture.wait(1)
        try await until("both show, the newest first") { texts() == ["newer", "older"] }

        fixture.service.set { $0.kept.removeLast() }
        await model.openKept()
        #expect(texts() == ["older"])
    }

    @Test("A text that its item still holds wasn't lost, such as when two devices wrote the same")
    func sameText() async throws {
        try await fixture.start()
        let note = try await fixture.addNote("Cabin weekend", "now")
        try keep("Cabin weekend", from: "title", of: note, at: fixture.world.time - hour)
        try keep("earlier", of: note, at: fixture.world.time - 2 * hour)
        await model.openKept()
        #expect(texts() == ["earlier"])

        try await fixture.device.type("Cabin", in: "title", of: note)
        await model.openKept()
        #expect(texts() == ["Cabin weekend", "earlier"])
    }

    @Test("A text that Atrium worked out by itself isn't the owner's to lose")
    func workedOut() async throws {
        try await fixture.start()
        let note = try await fixture.addNote("Cabin weekend", "now")
        try keep("Cabin", from: "title", of: note, at: Date(timeIntervalSince1970: 0))
        try keep("earlier", of: note, at: fixture.world.time - hour)
        await model.openKept()
        #expect(texts() == ["earlier"])
    }

    @Test("Beside each text is what its item is called and holds now")
    func items() async throws {
        let device = fixture.device
        try await fixture.start()
        let here = try await fixture.addNote("Cabin weekend", "now")
        let editedAt = fixture.world.time
        let trashed = try await fixture.addNote("Old idea", "now")
        let unnamed = try await fixture.addNote("", "")
        let erased = try await fixture.addNote("Gone")
        try await device.moveToTrash(trashed)
        try await device.erase(erased)
        let list = try await device.add("lists", ["title": "Errands"])
        let task = try await device.add("tasks", ["title": "Fern", "listID": list.id.lowercased])
        try await device.moveToTrash(list)
        // Its newest copy was sealed with a key that this device doesn't have.
        let waiting = SyncedItem("notes", UUID())
        let unopened = try fixture.field("title", "x", of: waiting, by: .generate())
        fixture.service.set { $0.arriving = [unopened] }
        for item in [here, trashed, unnamed, erased, waiting] { try keep("kept", of: item) }
        try keep("kept", from: "title", of: task)
        await model.openKept()

        func entry(_ item: SyncedItem) throws -> KeptEntry {
            try #require(model.kept?.first { $0.text.item == item })
        }
        #expect(
            try entry(here).item
                == .init(name: "Cabin weekend", state: .here(text: "now", editedAt: editedAt, isInTrash: false)))
        #expect(try entry(trashed).item.state == .here(text: "now", editedAt: editedAt, isInTrash: true))
        #expect(
            try entry(task).item == .init(name: "Fern", state: .here(text: "Fern", editedAt: editedAt, isInTrash: true))
        )
        #expect(try entry(erased).item == .init(name: nil, state: .erased))
        #expect(try entry(waiting).item == .init(name: nil, state: .waiting))
        #expect(
            try [here, unnamed, erased, waiting, task].map { try entry($0).title }
                == ["Cabin weekend", "Untitled note", "Erased note", "Note", "Fern"])
        #expect(try entry(task).text.label == "Task title")

        // Without a connection, the screen still shows what the note holds now.
        fixture.service.set { $0.problem = .cantConnect }
        try await device.type("changed since", in: "body", of: here)
        await model.openKept()
        #expect(model.isKeptOutdated)
        #expect(
            try entry(here).item.state == .here(text: "changed since", editedAt: editedAt, isInTrash: false))
    }

    @Test("Without a connection since Atrium started, it says that it can't read them, and reads them later by itself")
    func offline() async throws {
        fixture.service.set { $0.problem = .cantConnect }
        try await fixture.start()
        await model.openKept()
        #expect(model.kept == nil)
        #expect(model.isKeptOutdated)
        fixture.service.set { $0.problem = nil }
        try await fixture.wait(10)
        try await until("they're read") { model.kept == [] }
        #expect(!model.isKeptOutdated)
    }

    @Test("Their screen can open before Atrium's database has")
    func early() async throws {
        fixture.service.set { $0.problem = .cantConnect }
        await model.openKept()
        #expect(model.isKeptOutdated)
        fixture.service.set { $0.problem = nil }
        await model.openKept()
        #expect(model.kept == [])
    }

    @Test(
        "Today tells of a text until its list was open on this device, also after a restart, and again for another text"
    )
    func notice() async throws {
        try await fixture.start()
        let note = try await fixture.addNote("Cabin weekend")
        try keep("first", of: note)
        try await fixture.wait(1)
        try await until("Today tells") { model.notices.map(\.id) == ["sync.kept"] }
        try await fixture.startAgain()
        try await until("Today still tells") { model.notices.map(\.id) == ["sync.kept"] }
        // The screen cancels its task as soon as the texts count as seen.
        let seeing = Task { await model.sawKept() }
        seeing.cancel()
        await seeing.value
        #expect(model.notices.isEmpty)
        try await fixture.startAgain()
        try await until("the texts are read") { texts() == ["first"] }
        #expect(model.notices.isEmpty)

        // It was written before the first, on a device that has only now found a connection.
        try keep("second", of: note, at: fixture.world.time - day)
        try await fixture.wait(5)
        try await until("Today tells again") { model.unseenKept.map(\.text.text) == ["second"] }
    }

    @Test("Removing a text takes it away here and at the service, and a reading that began before can't bring it back")
    func remove() async throws {
        try await fixture.start()
        let note = try await fixture.addNote("Cabin weekend")
        try keep("removed", of: note)
        try keep("stays", from: "title", of: note)
        await model.openKept()
        let entry = try #require(model.kept?.first { $0.text.text == "removed" })

        // The reading's answer is on its way while the owner removes the text.
        let (released, release) = AsyncStream.makeStream(of: Void.self)
        let isHeld = Counter()
        fixture.device.onRequest { [service = fixture.service.service] request, _ in
            let answer = try await service.post(request.path, request.body)
            if request.kind == .kept, isHeld.next() == 1 { for await _ in released { break } }
            return answer
        }
        let reading = Task { await model.openKept() }
        try await until("the reading waits") { isHeld.value == 1 }
        try await model.remove(entry)
        #expect(texts() == ["stays"])
        release.yield()
        await reading.value
        #expect(texts() == ["stays"])
        await model.openKept()
        #expect(texts() == ["stays"])
    }

    @Test("A text that couldn't be removed stays")
    func removeOffline() async throws {
        try await fixture.start()
        try keep("kept", of: try await fixture.addNote("Cabin weekend"))
        await model.openKept()
        let entry = try #require(model.kept?.first)
        fixture.service.set { $0.problem = .cantConnect }
        await #expect(throws: SyncProblem.cantConnect) { try await model.remove(entry) }
        #expect(texts() == ["kept"])
    }
}
