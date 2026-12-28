import Foundation
import GRDB
import Sealing
import Synchronization
import Testing

@testable import Persistence
@testable import Sync

/// One device, with a made-up answer to each request. These run in plain `make test`, without the service.
@Suite("One device's side of the conversation")
struct ConversationTests {
    static let epoch = String(repeating: "e", count: 32)
    let world = World()
    let device: Device
    let note = SyncedItem("notes", UUID())

    init() throws {
        device = try world.device()
    }

    /// A reply with a page, with a part of it written another way.
    func page(_ changes: [String: String] = [:]) throws -> Data {
        let parts = [
            "status": #""ok""#, "epoch": "\"\(Self.epoch)\"", "now": "\(world.time.milliseconds)",
            "mark": "\"1:\(Self.epoch)\"", "items": "[\(try item())]", "cursor": "1", "more": "false",
        ].merging(changes) { $1 }
        return Data("{\(parts.filter { !$0.value.isEmpty }.map { "\"\($0)\":\($1)" }.joined(separator: ","))}".utf8)
    }

    /// The note as the service would send it, with a part of it written another way.
    func item(_ changes: [String: String] = [:]) throws -> String {
        let parts = ["table": #""sealedNotes""#, "id": "\"\(note.id.lowercased)\"", "fields": "[\(try field())]"]
            .merging(changes) { $1 }
        return "{\(parts.filter { !$0.value.isEmpty }.map { "\"\($0)\":\($1)" }.joined(separator: ","))}"
    }

    /// The note's title, sealed and signed by the owner, with a part of it written another way.
    func field(_ changes: [String: String] = [:]) throws -> String {
        let title = try world.signedField("title", "from the service", of: note)
        let parts = [
            "column": #""title""#, "time": "\"\(title.time)\"", "value": "\"\(title.value ?? "")\"",
            "signature": "\"\(title.signature)\"",
        ].merging(changes) { $1 }
        return "{\(parts.filter { !$0.value.isEmpty }.map { "\"\($0)\":\($1)" }.joined(separator: ","))}"
    }

    @Test("The parts of these tests' answers are right when nothing is changed")
    func rightAnswer() async throws {
        let answer = try page()
        device.onRequest { _, _ in answer }
        #expect(await device.sync() == .done)
        #expect(try await device.texts("SELECT title FROM notes") == ["from the service"])
        let state = try await device.database.read(SyncState.read)
        #expect((state.mark, state.cursor, state.lastSynced) == ("1:\(Self.epoch)", 1, world.time))
    }

    /// Each breaks one rule of the contract (`server/sync/README.md`).
    enum Mistake: String, CaseIterable {
        case unknownStatus, noStatus, textForANumber, numberForAFlag, objectForAList, noTime, badMark
        case noProgress, goesBackwards, cursorTooLarge, secondItemBroken
        case bothFieldsAndErased, neitherFieldsNorErased, noFields, repeatedField, uppercaseID, notAnID, badTable
        case badColumn, badTime, numberForAValue, noValue, noSignature, badSeen, badTimeInSeen
    }

    func answer(with mistake: Mistake) throws -> Data {
        func broken(item changes: [String: String]) throws -> Data { try page(["items": "[\(item(changes))]"]) }
        func broken(field changes: [String: String]) throws -> Data {
            try broken(item: ["fields": "[\(field(changes))]"])
        }
        func erased(seen: String) throws -> Data {
            let time = try #require(EditTime(now: world.time, random: 1, replacing: nil))
            return try broken(item: [
                "fields": "", "erased": #"{"time":"\#(time.text)","seen":"\#(seen)","signature":"as1.x.y"}"#,
            ])
        }
        return switch mistake {
        case .unknownStatus: try page(["status": #""fine""#])
        case .noStatus: try page(["status": ""])
        case .textForANumber: try page(["cursor": #""1""#])
        case .numberForAFlag: try page(["more": "0"])
        case .objectForAList: try page(["items": "{}"])
        case .noTime: try page(["now": ""])
        case .badMark: try page(["mark": #""1:x""#])
        case .noProgress: try page(["items": "[]", "cursor": "0", "more": "true"])
        case .goesBackwards: try page(["cursor": "-1"])
        case .cursorTooLarge: try page(["cursor": "9007199254740992"])
        case .secondItemBroken: try page(["items": "[\(item()),\(item(["id": "\"x\""]))]"])
        case .bothFieldsAndErased: try broken(item: ["erased": #"{"time":"x","seen":"{}","signature":"x"}"#])
        case .neitherFieldsNorErased: try broken(item: ["fields": ""])
        case .noFields: try broken(item: ["fields": "[]"])
        case .repeatedField: try broken(item: ["fields": "[\(field()),\(field())]"])
        case .uppercaseID: try broken(item: ["id": "\"\(note.id.uuidString)\""])
        case .notAnID: try broken(item: ["id": #""note""#])
        case .badTable: try broken(item: ["table": #""sealed Notes""#])
        case .badColumn: try broken(field: ["column": #""title\"""#])
        case .badTime: try broken(field: ["time": #""1798000000000""#])
        case .numberForAValue: try broken(field: ["value": "1"])
        case .noValue: try broken(field: ["value": ""])
        case .noSignature: try broken(field: ["signature": ""])
        case .badSeen: try erased(seen: "title")
        case .badTimeInSeen: try erased(seen: #"{\"title\":\"yesterday\"}"#)
        }
    }

    @Test("One mistake in an answer refuses all of it", arguments: Mistake.allCases)
    func brokenAnswer(mistake: Mistake) async throws {
        let before = try await device.database.read(SyncState.read)
        let answer = try answer(with: mistake)
        device.onRequest { _, _ in answer }
        #expect(await device.sync() == .stopped(.failed))
        #expect(try await device.contents() == [])
        #expect(try await device.count("erasedRows") == 0)
        #expect(try await device.database.read(SyncState.read) == before)
    }

    @Test("A new history with a bad name isn't taken, because every later request would fail")
    func badEpoch() async throws {
        let answer = Data(#"{"status":"startAgain","epoch":"x","now":\#(world.time.milliseconds)}"#.utf8)
        device.onRequest { _, _ in answer }
        #expect(await device.sync() == .stopped(.failed))
        #expect(try await device.database.read(SyncState.read).epoch == "")
    }

    @Test("A service that asks a device to start again for ever is given up on")
    func startAgainForEver() async throws {
        let requests = Counter()
        let answer = Data(#"{"status":"startAgain","epoch":"\#(Self.epoch)","now":\#(world.time.milliseconds)}"#.utf8)
        device.onRequest { _, _ in
            #expect(requests.next() <= 6)
            return answer
        }
        #expect(await device.sync() == .stopped(.failed))
    }

    @Test("A service that always has one more page is given up on")
    func pagesForEver() async throws {
        let cursor = Counter()
        device.onRequest { [self] _, _ in
            guard cursor.next() <= 2_000 else { throw SyncProblem.cantConnect }
            return try page(["items": "[]", "cursor": "\(cursor.value)", "more": "true"])
        }
        #expect(await device.sync() == .stopped(.failed))
    }

    @Test("Edits go first, then it reads, then erases go, and after that nothing is asked")
    func order() async throws {
        try await device.add("notes", ["title": "new"])
        let erased = try await device.add("notes", ["title": "to erase"])
        try await device.erase(erased)
        let kinds = Mutex<[Device.Request.Kind?]>([])
        let answer = try page(["items": "[]", "cursor": "0"])
        device.onRequest { request, _ in
            kinds.withLock { $0.append(request.kind) }
            return answer
        }
        #expect(await device.sync() == .done)
        #expect(kinds.withLock { $0 } == [.edits, .page, .erases])
        #expect(try await device.waiting() == 0)
        #expect(await device.sync() == .done)
        #expect(kinds.withLock { $0 } == [.edits, .page, .erases, .page])
    }

    @Test("A check that finds nothing writes nothing to disk, except that it saves when it was made now and then")
    func idleCheck() async throws {
        let answer = try page(["items": "[]", "cursor": "0"])
        device.onRequest { _, _ in answer }
        // What a database writes goes in its log first.
        let log = device.database.path + "-wal"
        func written() throws -> Data { try Data(contentsOf: URL(filePath: log)) }
        #expect(await device.sync() == .done)
        let (firstCheck, afterFirst) = (world.time, try written())
        for _ in 0..<5 {
            world.wait(5)
            // The service's clock goes on too.
            let answer = try page(["items": "[]", "cursor": "0"])
            device.onRequest { _, _ in answer }
            #expect(await device.sync() == .done)
        }
        #expect(try written() == afterFirst)
        #expect(try await device.database.read(SyncState.read).lastSynced == firstCheck)

        world.wait(5 * minute)
        #expect(await device.sync() == .done)
        #expect(try await device.database.read(SyncState.read).lastSynced == world.time)
        // A clock that was ahead and is right again saves the right time at once.
        world.wait(-2 * hour)
        let earlier = try page(["items": "[]", "cursor": "0"])
        device.onRequest { _, _ in earlier }
        #expect(await device.sync() == .done)
        #expect(try await device.database.read(SyncState.read).lastSynced == world.time)
    }

    @Test("One sync runs at a time, and everyone who asks during one shares the next")
    func oneAtATime() async throws {
        let answer = try page(["items": "[]", "cursor": "0"])
        let requests = Counter()
        let running = Mutex(0)
        let (started, start) = AsyncStream.makeStream(of: Void.self)
        let (released, release) = AsyncStream.makeStream(of: Void.self)
        device.onRequest { _, _ in
            #expect(
                running.withLock {
                    $0 += 1; return $0
                } == 1, "Two syncs run at once")
            defer { running.withLock { $0 -= 1 } }
            if requests.next() == 1 {
                start.yield()
                for await _ in released { break }
            }
            await Task.yield()
            return answer
        }
        async let first = device.sync()
        for await _ in started { break }
        // The first one is under way, so none of these can join it.
        let others = await device.synchronizer.ask(5)
        // Time enough for a sync that doesn't wait its turn to ask the service something.
        try await Task.sleep(for: .milliseconds(100))
        release.yield()
        #expect(await first == .done)
        for other in others { #expect(await other.value == .done) }
        #expect(requests.value == 2)
        // Once all is quiet, the next one runs on its own.
        #expect(await device.sync() == .done)
        #expect(requests.value == 3)
    }

    @Test("Of what the service kept, only the owner's own texts are listed")
    func keptTexts() async throws {
        var moved = try world.signedField("title", "moved", of: note)
        moved.column = "body"
        var datedAgain = try world.signedField("title", "dated again", of: note)
        datedAgain.time = try world.signed("title", nil, of: note, at: world.time - day).time
        var newerTable = try world.signedField("title", "from a newer Atrium", of: note)
        newerTable.table = "sealedPhotos"
        // An ID and nothing at all are signed too.
        let reference = try world.signed("listID", UUID().lowercased, of: note)
        let nothing = try world.signed("body", nil, of: note)
        let all = try [
            world.signedField("title", "mine", of: note), world.signedField("title", " \n", of: note),
            world.signedField("deletedAt", "2026-12-26", of: note),
            world.signedField("mood", "from a newer Atrium", of: note), world.signedField("color", "green", of: note),
            world.signedField("title", "a stranger's", of: note, by: .generate()), moved, datedAgain, newerTable,
            reference, nothing,
        ]
        let json = String(decoding: try JSONEncoder().encode(all), as: UTF8.self)
        device.onRequest { _, _ in Data(#"{"kept":\#(json),"cursor":null,"more":false}"#.utf8) }
        #expect(try await device.keptTexts().map(\.text) == ["mine"])
    }

    @Test("Pages of kept texts that go nowhere are given up on")
    func keptForEver() async throws {
        let key = #"{"table":"sealedNotes","id":"\#(note.id.lowercased)","column":"title","time":"x"}"#
        let requests = Counter()
        device.onRequest { _, _ in
            guard requests.next() < 5 else { throw SyncProblem.cantConnect }
            return Data(#"{"kept":[],"cursor":\#(key),"more":true}"#.utf8)
        }
        await #expect(throws: SyncProblem.failed) { try await device.keptTexts() }
    }
}

extension Synchronizer {
    /// Asks for this many syncs, and returns once all have been asked for.
    fileprivate func ask(_ count: Int) async -> [Task<SyncOutcome, Never>] {
        let asked = (0..<count).map { _ in Task { await sync() } }
        // The tasks run on this actor, in order, as soon as it's free.
        await Task.yield()
        return asked
    }
}
