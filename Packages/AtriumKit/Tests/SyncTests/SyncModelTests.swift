import Foundation
import GRDB
import Sealing
import Testing

@testable import Persistence
@testable import Sync

@Suite("When a sync goes out")
@MainActor
struct SyncTimingTests {
    let fixture: ModelFixture
    var model: SyncModel { fixture.model }

    init() throws {
        fixture = try ModelFixture()
    }

    @Test("Atrium syncs when it opens, then every 5 seconds in front and every 30 behind another app")
    func checks() async throws {
        try await fixture.start()
        try await fixture.sleeps(5)
        #expect(Set(fixture.syncs) == [0])
        try await fixture.wait(5)
        try await fixture.wait(5)
        model.enter(.behind)
        try await fixture.sleeps(30)
        try await fixture.wait(30)
        #expect(Set(fixture.syncs) == [0, 5, 10, 40])
        // Nothing goes out while nobody can see it, however long that is.
        model.enter(.away)
        #expect(fixture.time.nextWake == nil)
        fixture.time.wait(1000)
        model.enter(.front)
        try await fixture.quiet()
        #expect(Set(fixture.syncs) == [0, 5, 10, 40, 1040])
    }

    @Test("What else happens after a sync happens only after a good one, and holds up no other")
    func afterSync() async throws {
        var runs = 0
        var held: CheckedContinuation<Void, Never>?
        model.afterSync = {
            runs += 1
            if runs == 1 { await withCheckedContinuation { held = $0 } }
        }
        try await fixture.start()
        try await until("the first sync is over") { held != nil }
        #expect(model.status == .upToDate)
        try await fixture.wait(5)
        #expect(Set(fixture.syncs) == [0, 5])
        try await until("the second sync is over") { runs == 2 }
        held?.resume()

        fixture.service.set { $0.problem = .cantConnect }
        try await fixture.wait(5)
        try await fixture.wait(2)
        #expect(runs == 2)
        fixture.service.set { $0.problem = nil }
        try await fixture.wait(2)
        try await until("there's a good one again") { runs == 3 }
        #expect(model.status == .upToDate)
    }

    @Test("What the owner types goes a second after they stop, and after 5 seconds if they don't")
    func typing() async throws {
        try await fixture.start()
        model.enter(.behind)
        let note = try await fixture.addNote("Cabin weekend", "")
        try await fixture.sleeps(1)
        var text = ""
        for step in 1...6 {
            try await fixture.wait(0.8)
            text += "word "
            try await fixture.device.type(text, in: "body", of: note)
            // At 4.8 seconds, only 0.2 are left of the 5.
            try await fixture.sleeps(step < 6 ? min(1, 5 - 0.8 * Double(step)).rounded(toPlaces: 1) : 0.2)
        }
        #expect(Set(fixture.syncs) == [0])
        #expect(fixture.count(of: .edits) == 0)
        try await fixture.wait(0.2)
        #expect(Set(fixture.syncs) == [0, 5])
        try await until("nothing is left to send") { model.unsentCount == 0 }
        // The next one counts from its own first edit.
        try await fixture.sleeps(30)
        try await fixture.device.type("done", in: "body", of: note)
        try await fixture.sleeps(1)
    }

    @Test("Without a connection it tries every 2 seconds in front, so changes leave soon after it returns")
    func offline() async throws {
        try await fixture.start()
        fixture.service.set { $0.problem = .cantConnect }
        try await fixture.wait(5)
        for _ in 1...20 {
            try await fixture.sleeps(2)
            try await fixture.wait(2)
        }
        #expect(model.failedConnections == 21)
        try await fixture.addNote("typed in the tunnel")
        try await fixture.sleeps(1)
        try await fixture.wait(1)
        try await fixture.sleeps(2)
        #expect(model.status == .cantConnect)

        fixture.service.set { $0.problem = nil }
        try await fixture.wait(2)
        try await until("the note left") { model.unsentCount == 0 }
        try await fixture.sleeps(5)
        #expect(model.status == .upToDate)
    }

    @Test("While something needs fixing it waits longer each time. An edit, coming back or a button starts afresh.")
    func broken() async throws {
        try await fixture.start()
        fixture.service.set { $0.problem = .failed }
        for wait in [5.0, 10, 20, 40, 60, 60] {
            try await fixture.sleeps(wait)
            try await fixture.wait(wait)
        }
        let failed = fixture.syncs.count
        try await fixture.addNote("typed meanwhile")
        try await fixture.sleeps(1)
        try await fixture.wait(1)
        #expect(fixture.count(of: .edits) == 1)
        try await fixture.sleeps(10)

        model.syncNow()
        try await until("the button syncs at once") { fixture.count(of: .edits) == 2 }
        try await fixture.sleeps(10)
        model.enter(.front)
        try await until("coming back syncs at once") { fixture.count(of: .edits) == 3 }
        try await fixture.sleeps(10)
        #expect(fixture.syncs.count == failed)

        fixture.service.set { $0.problem = nil }
        try await fixture.wait(10)
        try await until("the note left") { model.unsentCount == 0 }
        try await fixture.sleeps(5)
        #expect(model.status == .upToDate)
    }

    @Test(
        "What a sync writes itself isn't taken for the owner's edit, or a service that's down would be asked every second"
    )
    func ownWrites() async throws {
        try await fixture.start()
        try await fixture.addNote("a")
        try await fixture.addNote("b")
        try await fixture.wait(1)
        try await until("both left") { model.unsentCount == 0 }
        // The service lost its database, so everything here is to be offered again, and then it's gone.
        let epoch = String(repeating: "f", count: 32)
        let requests = Counter()
        fixture.device.onRequest { [world = fixture.world] request, _ in
            guard request.kind != .kept, requests.next() == 1 else { throw SyncProblem.cantConnect }
            return Data(#"{"status":"startAgain","epoch":"\#(epoch)","now":\#(world.time.milliseconds)}"#.utf8)
        }
        try await fixture.wait(5)
        try await until("the model knows that both are to go again") { model.unsentCount == 2 }
        try await fixture.sleeps(2)
        #expect(requests.value == 2)
    }

    @Test("Nothing is asked without a key, and sync starts by itself when it arrives")
    func keyArrives() async throws {
        let fixture = try ModelFixture(hasKey: false)
        await fixture.model.start()
        #expect(fixture.model.status == .waitingForKey)
        fixture.model.enter(.front)
        fixture.model.syncNow()
        await fixture.model.syncInBackground()
        #expect(fixture.time.nextWake == nil)
        #expect(fixture.model.status == .waitingForKey)
        fixture.device.keys.update(Keyring(current: fixture.world.key))
        try await fixture.quiet()
        #expect(fixture.model.status == .upToDate)
        #expect(Set(fixture.syncs) == [0])
    }

    @Test("Leaving the screen sends what's left and says when it's done, but asks nothing if nothing is")
    func leaving() async throws {
        try await fixture.start()
        model.enter(.away)
        await model.syncBeforeSleep()
        let syncs = fixture.syncs.count
        #expect(fixture.count(of: .edits) == 0)

        try await fixture.device.add("notes", ["title": "typed just before"])
        await model.syncBeforeSleep()
        #expect(fixture.count(of: .edits) == 1)
        #expect(fixture.syncs.count == syncs + 1)
        #expect(try await fixture.device.waiting() == 0)
    }

    @Test("When iOS takes the time back, Atrium stops waiting at once")
    func outOfTime() async throws {
        try await fixture.start()
        fixture.service.set { $0.isStuck = true }
        let refresh = Task { await model.syncInBackground() }
        try await until("the sync is under way") { fixture.count(of: .page) > Set(fixture.syncs).count }
        refresh.cancel()
        await refresh.value
    }

    @Test("A background refresh opens Atrium's database, syncs once and says when it's done")
    func backgroundRefresh() async throws {
        await model.syncInBackground()
        #expect(model.status == .upToDate)
        #expect(!fixture.syncs.isEmpty)
        #expect(fixture.time.nextWake == nil)
    }

    @Test("If the database doesn't open, the next start tries again")
    func databaseFails() async throws {
        struct Broken: Error {}
        let tries = Counter()
        let device = fixture.device
        let model = SyncModel(clock: fixture.time.clock { device.time }) {
            guard tries.next() > 1 else { throw Broken() }
            return (
                .init(database: device.database, keys: device.keys, mirror: device.mirror), device.makeSynchronizer()
            )
        }
        await model.start()
        #expect(model.status == .checking)
        await model.start()
        model.enter(.front)
        try await fixture.quiet()
        #expect(model.status == .upToDate)
    }
}

extension Double {
    fileprivate func rounded(toPlaces places: Int) -> Double {
        let scale = pow(10, Double(places))
        return (self * scale).rounded() / scale
    }
}

@Suite("What the owner sees about sync")
@MainActor
struct SyncStatusTests {
    let fixture: ModelFixture
    var model: SyncModel { fixture.model }

    init() throws {
        fixture = try ModelFixture()
    }

    @Test("Before the first answer Atrium is checking, and then it's up to date as of now")
    func upToDate() async throws {
        #expect(model.status == .checking)
        #expect(model.lastSynced == nil)
        fixture.service.set { $0.isStuck = true }
        await model.start()
        #expect(model.status == .checking)
    }

    @Test("Offline, the changes are counted and stay, and they leave by themselves once there's a connection")
    func cantConnect() async throws {
        try await fixture.start()
        let lastSynced = fixture.world.time
        fixture.service.set { $0.problem = .cantConnect }
        for title in ["a", "b", "c"] { try await fixture.addNote(title) }
        #expect(model.status == .sending(3))
        try await fixture.wait(5)
        #expect(model.status == .cantConnect)
        #expect(model.unsentCount == 3)
        #expect(model.lastSynced == lastSynced)
        // Waiting for a later check, it still says so.
        try await fixture.wait(1)
        #expect(model.status == .cantConnect)

        fixture.service.set { $0.problem = nil }
        try await fixture.wait(60)
        try await until("all have left") { model.status == .upToDate }
        #expect(model.lastSynced == fixture.world.time)
    }

    @Test("While a long queue leaves after a day offline, it says how much is left instead of that it can't connect")
    func catchingUp() async throws {
        try await fixture.start()
        fixture.service.set { $0.problem = .cantConnect }
        let long = String(repeating: "word ", count: 90_000)
        for title in ["a", "b", "c"] { try await fixture.addNote(title, long) }
        try await fixture.wait(5)
        #expect(model.status == .cantConnect)
        // Each note is too long to share a request, and the second one's answer takes its time.
        let pushes = Counter()
        let (released, release) = AsyncStream.makeStream(of: Void.self)
        fixture.service.set { $0.problem = nil }
        fixture.device.onRequest { [service = fixture.service.service] request, _ in
            if request.kind == .edits, pushes.next() == 2 { for await _ in released { break } }
            return try await service.post(request.path, request.body)
        }
        fixture.time.wait(60)
        try await until("the first has left") { model.status == .sending(2) }
        release.yield()
        try await until("all have left") { model.status == .upToDate }
    }

    @Test("A wrong clock pauses sync, whichever way it's wrong, and setting it right is enough", arguments: [14, -200])
    func wrongClock(minutes: Double) async throws {
        try await fixture.start()
        fixture.service.set { $0.skew = -minutes * minute }
        try await fixture.addNote("typed meanwhile")
        try await fixture.wait(1)
        #expect(model.status == .clockWrong(by: minutes * minute))
        #expect(model.unsentCount == 1)
        #expect(model.notices.map(\.id) == ["sync.paused"])
        fixture.service.set { $0.skew = 0 }
        model.syncNow()
        try await until("it syncs again") { model.status == .upToDate }
        #expect(model.notices.isEmpty)
    }

    @Test("When something needs fixing it says so, keeps trying, and shows nothing on Today")
    func failed() async throws {
        try await fixture.start()
        fixture.service.set { $0.problem = .failed }
        try await fixture.wait(5)
        #expect(model.status == .failed)
        #expect(model.notices.isEmpty)
        fixture.service.set { $0.problem = nil }
        try await fixture.wait(10)
        #expect(model.status == .upToDate)
    }

    @Test("Trying again shows at once that Atrium is trying")
    func tryNow() async throws {
        try await fixture.start()
        fixture.service.set { $0.problem = .cantConnect }
        try await fixture.wait(5)
        fixture.service.set { $0.isStuck = true }
        model.syncNow()
        #expect(model.status == .checking)
    }

    @Test("The last sync is exact while Atrium runs, and nearly so after it starts again without a connection")
    func lastSynced() async throws {
        try await fixture.start()
        let first = fixture.world.time
        for _ in 0..<30 { try await fixture.wait(5) }
        #expect(model.lastSynced == first + 150)
        fixture.service.set { $0.problem = .cantConnect }
        try await fixture.startAgain()
        #expect(model.lastSynced == first)
    }

    @Test("A change the owner never signed is told until they say they've seen it, also after a restart")
    func refused() async throws {
        try await fixture.start()
        // Whoever took over the service dates one of the owner's texts again.
        var forged = try fixture.field("title", "old", of: SyncedItem("notes", UUID()))
        forged.time = try #require(EditTime(now: fixture.world.time + 1, random: 1, replacing: nil)).text
        fixture.service.set { [forged] in $0.arriving = [forged] }
        try await fixture.wait(5)
        try await until("it's refused") { model.refused?.count == 1 }
        #expect(model.refused?.last == fixture.world.time)
        #expect(model.status == .upToDate)
        #expect(model.notices.map(\.id) == ["sync.refused"])
        try await fixture.startAgain()
        try await until("it still tells") { model.notices.map(\.id) == ["sync.refused"] }
        await model.acknowledgeRefused()
        try await until("it stops") { model.notices.isEmpty }
        #expect(model.refused == nil)
    }
}
