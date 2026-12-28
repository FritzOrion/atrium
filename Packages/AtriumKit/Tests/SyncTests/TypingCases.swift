import Foundation
import Synchronization
import Testing

@testable import Persistence
@testable import Sync

@Suite("Whatever the owner types is on screen or kept", .needsService, .usesService)
struct TypingCases {
    let world = World()

    @Test("Of two edits made apart, the later one shows on every device, and the other's text is kept")
    func conflict() async throws {
        let (mac, pad) = (try world.device(), try world.device())
        let note = try await mac.add("notes", ["title": "Cabin", "body": "start"])
        try await settle(mac, pad)
        try await mac.type("from the Mac", in: "body", of: note)
        let typedAt = world.time
        world.wait(minute)
        try await pad.type("from the iPad", in: "body", of: note)
        try await settle(mac, pad)
        for device in [mac, pad] { #expect(try await device.texts("SELECT body FROM notes") == ["from the iPad"]) }

        let kept = try await pad.keptTexts()
        #expect(kept.map(\.text) == ["from the Mac"])
        #expect(kept.map(\.item) == [note])
        #expect(kept.map(\.label) == ["Note"])
        #expect(kept.map(\.writtenAt) == [typedAt])
        try await mac.remove(try #require(kept.first))
        #expect(try await pad.keptTexts() == [])
    }

    @Test("A device that has read everything hears of a text that lost, though it reached the service last")
    @MainActor func keptLate() async throws {
        let (mac, pad) = (try world.device(), try world.device())
        let note = try await mac.add("notes", ["body": "start"])
        try await settle(mac, pad)
        try await mac.type("from the Mac", in: "body", of: note)
        world.wait(minute)
        try await pad.type("from the iPad", in: "body", of: note)
        let model = SyncModel(clock: MadeUpTime().clock { [world] in world.time }) {
            (SharedDatabase.Opened(database: pad.database, keys: pad.keys, mirror: pad.mirror), pad.synchronizer)
        }
        model.enter(.front)
        await model.syncInBackground()
        try await until("the iPad reads the kept texts") { model.keptTexts == [] }
        // The iPad's text stays, so nothing that it shows changes.
        await mac.sync()
        await model.syncToTheEnd()
        try await until("the iPad lists the Mac's text") { model.keptTexts == ["from the Mac"] }

        // Each hears of it once. From then on a sync is one request, for a page without items.
        await mac.sync()
        let requests = Mutex<[String]>([])
        for device in [mac, pad] {
            device.onRequest { request, send in
                let answer = try await send()
                let items = (try JSONSerialization.jsonObject(with: answer) as? [String: Any])?["items"] as? [Any]
                requests.withLock { $0.append("\(request.kind?.rawValue ?? "") \(items?.count ?? -1)") }
                return answer
            }
        }
        for _ in 1...3 {
            await mac.sync()
            await model.syncToTheEnd()
        }
        #expect(requests.withLock { $0 } == Array(repeating: "since 0", count: 6))
    }

    @Test("Kept texts come in pages, and only texts do")
    func keptTexts() async throws {
        let (mac, pad) = (try world.device(), try world.device())
        var notes: [SyncedItem] = []
        for number in 0..<230 { notes.append(try await mac.add("notes", ["title": "\(number)"])) }
        let list = try await mac.add("lists", ["title": "L"])
        let task = try await mac.add("tasks", ["title": "t", "listID": list.id.lowercased])
        try await settle(mac, pad)
        for (number, note) in notes.enumerated() { try await mac.type("Mac \(number)", in: "title", of: note) }
        // The service also keeps the earlier of two dates in the trash, of two flags and of two lists.
        try await mac.type(1, in: "isDone", of: task)
        try await mac.type(nil, in: "listID", of: task)
        try await mac.moveToTrash(list)
        world.wait(minute)
        for (number, note) in notes.enumerated() { try await pad.type("iPad \(number)", in: "title", of: note) }
        try await pad.type(1, in: "isDone", of: task)
        try await pad.type(nil, in: "listID", of: task)
        try await pad.moveToTrash(list)
        try await settle(mac, pad)

        #expect(try await world.service.stored().kept.count == 233)
        #expect(try await Set(mac.keptTexts().map(\.text)) == Set((0..<230).map { "Mac \($0)" }))
    }

    @Test("Typing on one device after the other keeps no copies")
    func noConflict() async throws {
        let (mac, pad) = (try world.device(), try world.device())
        let note = try await mac.add("notes", ["title": "n", "body": "text"])
        try await settle(mac, pad)
        for number in 0..<30 {
            world.wait(5)
            let device = number % 7 < 5 ? mac : pad
            try await device.type("text \(number)", in: "body", of: note)
            try await device.type("text \(number).", in: "body", of: note)
            try await settle(mac, pad)
        }
        #expect(try await world.kept() == [])
        #expect(try await mac.texts("SELECT body FROM notes") == ["text 29."])
    }

    @Test(
        "Typing at any moment of a sync reaches the other devices, and keeps no copy of what was typed over",
        arguments: [Device.Request.Kind.edits, .page, .erases], [false, true])
    func typingDuringASync(step: Device.Request.Kind, onceAnswered: Bool) async throws {
        let (mac, pad) = (try world.device(), try world.device())
        let note = try await mac.add("notes", ["title": "start", "body": "b"])
        let other = try await mac.add("notes", ["title": "to erase"])
        try await settle(mac, pad)

        world.wait(minute)
        try await mac.type("before the sync", in: "title", of: note)
        try await mac.erase(other)
        let work = { @Sendable () async throws in
            world.wait(1)
            try await mac.type("during the sync", in: "title", of: note)
            try await mac.type("also", in: "body", of: note)
        }
        if onceAnswered { mac.afterNext(step, work) } else { mac.beforeNext(step, work) }
        #expect(await mac.sync() == .done)
        #expect(try await mac.waiting() == 0)
        #expect(await pad.sync() == .done)
        for device in [mac, pad] {
            #expect(try await device.texts("SELECT title || '/' || body FROM notes") == ["during the sync/also"])
        }
        #expect(try await world.kept() == [])
    }

    @Test("Typing over an item that waits to be opened keeps what waited")
    func typingOverAWaitingItem() async throws {
        let (mac, pad) = (try world.device(), try world.device())
        let task = try await mac.add("tasks", ["title": "old"])
        try await settle(mac, pad)
        // The task moves to a new list, and the list is renamed after that, so it comes after the task.
        let list = try await mac.add("lists", ["title": "L"])
        try await mac.type(list.id.lowercased, in: "listID", of: task)
        try await mac.type("from the Mac", in: "title", of: task)
        await mac.sync()
        try await mac.type("List", in: "title", of: list)
        await mac.sync()

        // The connection drops when the iPad has only the task, so the iPad can't show the change yet.
        let pages = Counter()
        pad.onRequest { request, send in
            if request.kind == .page, pages.next() == 2 { throw SyncProblem.cantConnect }
            return try await send()
        }
        #expect(await pad.makeSynchronizer(pageLimit: 1).sync() == .stopped(.cantConnect))
        pad.onRequest(nil)
        #expect(try await pad.waiting() == 1)
        #expect(try await pad.texts("SELECT title FROM tasks") == ["old"])

        world.wait(minute)
        try await pad.type("from the iPad", in: "title", of: task)
        try await settle(pad, mac)
        for device in [mac, pad] {
            #expect(
                try await device.texts("SELECT tasks.title FROM tasks JOIN lists ON lists.id = listID") == [
                    "from the iPad"
                ])
        }
        #expect(try await world.kept() == ["from the Mac"])
    }

    @Test("A sync that stops partway still opens what it brought")
    func opensAfterAPartialSync() async throws {
        let (mac, pad) = (try world.device(), try world.device())
        let list = try await mac.add("lists", ["title": "L"])
        try await mac.add("tasks", ["title": "t", "listID": list.id.lowercased])
        await mac.sync()
        try await mac.type("List", in: "title", of: list)
        await mac.sync()
        try await mac.add("notes", ["title": "never arrives"])
        await mac.sync()

        // The first time it asks, the service tells it to start again. Then come the task, the list and the note.
        let pages = Counter()
        pad.onRequest { request, send in
            if request.kind == .page, pages.next() == 4 { throw SyncProblem.cantConnect }
            return try await send()
        }
        #expect(await pad.makeSynchronizer(pageLimit: 1).sync() == .stopped(.cantConnect))
        #expect(try await pad.texts("SELECT title FROM tasks") == ["t"])
        #expect(try await pad.waiting() == 0)
        #expect(try await pad.count("notes") == 0)
    }
}
