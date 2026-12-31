import Foundation
import Testing

@testable import Persistence
@testable import Sync

@Suite("Whatever answers instead of the service changes nothing", .needsService, .usesService)
struct WrongAnswerCases {
    let world = World()

    @Test(
        "An answer that isn't the service's, over HTTP",
        arguments: [
            ("page", SyncProblem.failed), ("cutOff", .failed), ("redirect", .failed), ("refusal", .failed),
            ("error", .cantConnect), ("nobody", .cantConnect),
        ])
    func overHTTP(what: String, problem: SyncProblem) async throws {
        let (mac, pad) = (try world.device(), try world.device())
        let note = try await mac.add("notes", ["title": "start"])
        try await settle(mac, pad)
        try await mac.type("later", in: "title", of: note)
        await mac.sync()
        try await pad.add("notes", ["title": "from the iPad"])
        let before = (try await pad.contents(), try await pad.database.read(SyncState.read))

        let url =
            what == "nobody"
            ? try #require(URL(string: "http://127.0.0.1:1")) : world.service.url.appending(path: "broken/\(what)")
        pad.onRequest { request, _ in try await SyncService(onThisMac: url).post(request.path, request.body) }
        #expect(await pad.sync() == .stopped(problem))
        await #expect(throws: problem) { try await pad.keptTexts() }
        #expect(try await pad.contents() == before.0)
        #expect(try await pad.database.read(SyncState.read) == before.1)

        pad.onRequest(nil)
        try await settle(pad, mac)
        #expect(try await pad.texts("SELECT title FROM notes ORDER BY title") == ["from the iPad", "later"])
        #expect(try await pad.contents() == mac.contents())
    }
}
