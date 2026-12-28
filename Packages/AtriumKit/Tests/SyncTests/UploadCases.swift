import Foundation
import Synchronization
import Testing

@testable import Persistence
@testable import Sync

@Suite("Large uploads and downloads", .needsService, .usesService)
struct UploadCases {
    let world = World()

    @Test("An upload that's cut short again and again never shows half an item elsewhere")
    func cutShort() async throws {
        let (mac, pad) = (try world.device(), try world.device())
        let body = String(repeating: "x", count: 900)
        try await mac.write { db in
            for number in 0..<1500 {
                try db.execute(
                    sql: "INSERT INTO notes (id, title, body) VALUES (?, ?, ?)",
                    arguments: [UUID().lowercased, "\(number)", body])
            }
        }
        let requests = Counter()
        mac.onRequest { request, send in
            // The iPad looks between any two parts of the upload.
            #expect(await pad.sync() == .done)
            let half = "SELECT id FROM notes WHERE title = '' OR coalesce(length(body), 0) <> 900"
            #expect(try await pad.texts(half) == [])
            let number = requests.next()
            if number % 3 == 0 { throw SyncProblem.cantConnect }
            let answer = try await send()
            if number % 3 == 1 { throw SyncProblem.cantConnect }
            return answer
        }
        for _ in 0..<40 where await mac.sync() == .done { break }
        mac.onRequest(nil)
        #expect(requests.next() > 10)
        try await settle(mac, pad)
        #expect(try await pad.count("notes") == 1500)
        #expect(try await pad.waiting() == 0)
    }

    @Test("Large notes go in requests the service takes, and come in pages of a few megabytes")
    func largeNotes() async throws {
        let (mac, pad) = (try world.device(), try world.device())
        let body = String(repeating: "0123456789", count: 50_000)
        for number in 0..<30 { try await mac.add("notes", ["title": "\(number)", "body": body]) }
        let largest = Mutex((request: 0, answer: 0))
        for device in [mac, pad] {
            device.onRequest { request, send in
                let answer = try await send()
                largest.withLock { $0 = (max($0.request, request.body.count), max($0.answer, answer.count)) }
                return answer
            }
        }
        try await settle(mac, pad)
        #expect(try await pad.texts("SELECT id FROM notes WHERE length(body) = 500000").count == 30)
        #expect(largest.withLock { $0.request } < 1_900_000)
        #expect(largest.withLock { $0.answer } < 4_500_000)
    }

    @Test("A note too long for one request still syncs, and so does bringing it back", arguments: [false, true])
    func tooLongForOneRequest(isBroughtBack: Bool) async throws {
        let (mac, pad) = (try world.device(), try world.device())
        let long = String(repeating: "0123456789", count: 50_000)
        let columns = ["title", "body", "color"]
        var texts = Dictionary(uniqueKeysWithValues: columns.map { ($0, "\($0) \(long)" as String?) })
        let note = try await mac.add("notes", texts)
        try await mac.add("notes", ["title": "another"])
        try await settle(mac, pad)
        #expect(try await pad.count("notes") == 2)

        if isBroughtBack {
            for column in columns {
                texts[column] = "iPad, \(column) \(long)"
                try await pad.type("iPad, \(column) \(long)", in: column, of: note)
            }
            try await mac.erase(note)
            await mac.sync()
            try await settle(pad, mac)
        }
        let expected = columns.map { texts[$0]! }
        for device in [mac, pad] {
            let found = try await device.texts(
                """
                SELECT value FROM notes, json_each(json_array(title, body, color)) WHERE notes.id = '\(note.id.lowercased)'
                """)
            #expect(found == expected)
            #expect(try await device.waiting() == 0)
        }
        #expect(try await mac.contents() == pad.contents())
    }

    @Test("Thousands of erases at once go in requests the service takes")
    func manyErases() async throws {
        let (mac, pad) = (try world.device(), try world.device())
        let ids = (0..<5000).map { _ in UUID() }
        try await mac.write { db in
            for id in ids {
                try db.execute(
                    sql: "INSERT INTO notes (id, title, body, color) VALUES (?, 'n', 'b', 'c')",
                    arguments: [id.lowercased])
            }
        }
        try await settle(mac, pad)
        let time = mac.time
        try await mac.write { [mirror = mac.mirror] db in
            let notes = ids.map { SyncedItem("notes", $0) }
            try mirror.moveToTrash(notes, at: time, in: db)
            try mirror.erase(notes, in: db)
        }
        let requests = Mutex<[Int]>([])
        mac.onRequest { request, send in
            if request.kind == .erases { requests.withLock { $0.append(request.body.count) } }
            return try await send()
        }
        try await settle(mac, pad)
        #expect(try await pad.count("notes") == 0)
        #expect(requests.withLock { $0.count } > 1)
        #expect(requests.withLock { $0.max()! } < 1_900_000)
    }
}
