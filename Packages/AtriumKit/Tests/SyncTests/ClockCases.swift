import Foundation
import Testing

@testable import Persistence
@testable import Sync

@Suite("A wrong clock loses nothing", .needsService, .usesService)
struct ClockCases {
    let world = World()

    @Test(
        "A service with the wrong time changes nothing",
        arguments: [3650 * day, -3650 * day, 11 * minute, -11 * minute])
    func wrongService(skew: TimeInterval) async throws {
        let (mac, pad) = (try world.device(), try world.device())
        let note = try await mac.add("notes", ["title": "n", "body": "first"])
        try await settle(mac, pad)

        world.serviceSkew = skew
        world.wait(hour)
        try await mac.type("meanwhile", in: "body", of: note)
        let before = try await pad.database.read(SyncState.read)
        #expect(await mac.sync() == .stopped(.clockWrong(by: -skew)))
        #expect(await pad.sync() == .stopped(.clockWrong(by: -skew)))
        #expect(try await pad.database.read(SyncState.read) == before)
        // Not even a new device takes anything from it, though the service tells it to start again.
        let new = try world.device()
        #expect(await new.sync() == .stopped(.clockWrong(by: -skew)))
        #expect(try await new.database.read(SyncState.read).epoch == "")

        world.serviceSkew = 0
        world.wait(hour)
        try await settle(mac, pad)
        world.wait(day)
        try await pad.type("a day later", in: "title", of: note)
        try await settle(pad, mac)
        for device in [mac, pad] {
            #expect(try await device.texts("SELECT title || '/' || body FROM notes") == ["a day later/meanwhile"])
        }
    }

    @Test(
        "A device with the wrong time stops, says how wrong it is, and loses no text", arguments: [3 * day, -3 * day])
    func wrongDevice(skew: TimeInterval) async throws {
        let (mac, pad) = (try world.device(), try world.device())
        let note = try await mac.add("notes", ["title": "start"])
        try await settle(mac, pad)
        world.wait(10 * day)
        mac.skew = skew
        try await mac.type("Mac", in: "title", of: note)
        world.wait(hour)
        try await pad.type("iPad", in: "title", of: note)
        world.wait(hour)
        #expect(await mac.sync() == .stopped(.clockWrong(by: skew)))

        mac.skew = 0
        try await settle(pad, mac)
        // The clock can make the wrong one win. Both texts are still there, and the devices agree.
        let shown = try await mac.texts("SELECT title FROM notes")
        #expect(try await pad.texts("SELECT title FROM notes") == shown)
        #expect(try await Set(shown + world.kept()) == ["Mac", "iPad"])
    }

    @Test("Clocks that are 9 minutes apart don't stop a sync", arguments: [9 * minute, -9 * minute])
    func slightlyWrong(skew: TimeInterval) async throws {
        let (mac, pad) = (try world.device(skew: skew), try world.device())
        try await mac.add("notes", ["title": "n"])
        try await settle(mac, pad)
        #expect(try await pad.count("notes") == 1)
    }

    @Test("What was typed while the clock was ahead gets today's time, in its order, once the clock is right")
    func datedAgain() async throws {
        let (mac, phone) = (try world.device(), try world.device(skew: 5 * minute))
        let note = try await phone.add("notes", ["title": "iPhone", "body": "start"])
        let erased = try await phone.add("notes", ["title": "to erase"])
        try await settle(phone, mac)

        mac.skew = 3 * day
        world.wait(minute)
        try await mac.type("Mac, later", in: "title", of: note)
        try await mac.type("just before the erase", in: "body", of: erased)
        try await mac.erase(erased)
        mac.skew = 0
        try await settle(mac, phone)
        for device in [mac, phone] {
            #expect(try await device.texts("SELECT title || '/' || body FROM notes") == ["Mac, later/start"])
            #expect(try await device.waiting() == 0)
        }
        #expect(try await world.kept() == [])
        // Nothing the service has is dated ahead, so the iPhone's next edit wins.
        try await phone.type("iPhone, last", in: "title", of: note)
        try await settle(phone, mac)
        #expect(try await mac.texts("SELECT title FROM notes") == ["iPhone, last"])
    }

    @Test("An edit that gets a new time never takes that of one that was sent before it", arguments: [false, true])
    func timeAlreadySent(losesFirst: Bool) async throws {
        let (mac, pad) = (try world.device(), try world.device(skew: -9 * minute))
        let note = try await mac.add("notes", ["title": "start"])
        try await settle(mac, pad)
        world.wait(minute)
        try await mac.type("Mac", in: "title", of: note)
        try await settle(mac, pad)

        // The service takes "first", and the iPad never hears that. Its clock is slow, so the text's time follows the Mac's.
        try await pad.type("first", in: "title", of: note)
        pad.afterNext(.edits) { throw SyncProblem.cantConnect }
        #expect(await pad.sync() == .stopped(.cantConnect))
        if losesFirst {
            world.wait(1)
            try await mac.type("Mac again", in: "title", of: note)
            await mac.sync()
            #expect(try await world.kept() == ["first"])
        }

        pad.skew = day
        try await pad.type("second", in: "title", of: note)
        pad.skew = -9 * minute
        try await settle(pad, mac)
        let shown = try await pad.texts("SELECT title FROM notes")
        #expect(try await mac.texts("SELECT title FROM notes") == shown)
        #expect(try await Set(shown + world.kept()).isSuperset(of: ["first", "second"]))
    }

    @Test("Two texts that replace the same one never get the same time, though the device's clock is slow")
    func sameTimeTwice() async throws {
        let (mac, phone, pad) = (try world.device(), try world.device(), try world.device(skew: 5 * minute))
        let note = try await pad.add("notes", ["title": "start", "body": "b"])
        try await settle(pad, mac, phone)

        // The iPad's clock is ahead, so the Mac's text gets the next time after the iPad's.
        world.wait(10)
        try await mac.type("first", in: "title", of: note)
        await mac.sync()
        await phone.sync()
        try await pad.type("from the iPad", in: "body", of: note)  // It's offline.
        world.wait(10)
        try await mac.erase(note)
        await mac.sync()
        // The iPad brings the note back with its own title, so the Mac's next text replaces the same time again.
        world.wait(10)
        await pad.sync()
        await mac.sync()
        #expect(try await mac.texts("SELECT title || '/' || body FROM notes") == ["start/from the iPad"])
        world.wait(10)
        try await mac.type("second", in: "title", of: note)
        try await settle(phone, mac, pad)

        let shown = try await mac.texts("SELECT title FROM notes")
        for device in [phone, pad] { #expect(try await device.texts("SELECT title FROM notes") == shown) }
        #expect(try await (shown + world.kept()).contains("second"))
    }

    @Test("An edit that was sent while both clocks were ahead stops sync, and doesn't try for ever")
    func stuckInTheFuture() async throws {
        let (mac, pad) = (try world.device(), try world.device())
        let note = try await mac.add("notes", ["title": "start"])
        try await settle(mac, pad)
        try await world.service.copy()
        (world.serviceSkew, mac.skew) = (day, day)
        try await mac.type("tomorrow", in: "title", of: note)
        #expect(await mac.sync() == .done)
        (world.serviceSkew, mac.skew) = (0, 0)
        try await world.service.rewind()
        #expect(await mac.sync() == .stopped(.clockWrong(by: day)))

        world.wait(2 * day)
        try await settle(mac, pad)
        for device in [mac, pad] { #expect(try await device.texts("SELECT title FROM notes") == ["tomorrow"]) }
    }
}
