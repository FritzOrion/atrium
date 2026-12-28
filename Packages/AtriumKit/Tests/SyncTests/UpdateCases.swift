import Foundation
import Sealing
import Testing

@testable import Persistence
@testable import Sync

@Suite("Devices with another version of Atrium, or without the key", .needsService, .usesService)
final class UpdateCases {
    let world = World()
    let folder = FileManager.default.temporaryDirectory
        .appending(path: "UpdateCases-\(UUID().uuidString)", directoryHint: .isDirectory)

    init() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: folder)
    }

    /// An iPad whose Atrium has no notes yet, and no details in its tasks.
    func olderPad() throws -> Device {
        try world.device(mirror: TestSchema.older, file: folder.appending(path: "iPad.sqlite"))
    }

    /// The same iPad once Atrium is updated.
    func updatedPad() throws -> Device {
        try world.device(file: folder.appending(path: "iPad.sqlite"))
    }

    @Test("An older app skips what it doesn't know, never harms it, and has it once it's updated")
    func update() async throws {
        let mac = try world.device()
        let task = try await mac.add("tasks", ["title": "t", "detail": "only the newer app shows this"])
        try await mac.add("notes", ["title": "from the newer app"])
        do {
            let pad = try olderPad()
            try await settle(mac, pad)
            #expect(try await pad.texts("SELECT title FROM tasks") == ["t"])
            try await pad.type("typed in the older app", in: "title", of: task)
            try await settle(pad, mac)
            try pad.database.close()
        }
        #expect(try await mac.texts("SELECT detail FROM tasks") == ["only the newer app shows this"])

        let pad = try updatedPad()
        #expect(await pad.sync() == .done)
        #expect(try await pad.texts("SELECT title FROM notes") == ["from the newer app"])
        #expect(
            try await pad.texts("SELECT title || '/' || detail FROM tasks")
                == ["typed in the older app/only the newer app shows this"])
    }

    @Test("A detail that an older app didn't know comes back with its task")
    func broughtBackByAnOlderApp() async throws {
        let (mac, phone, pad) = (try world.device(), try world.device(), try olderPad())
        let task = try await mac.add("tasks", ["title": "t", "detail": "the iPhone still has this"])
        try await settle(mac, phone, pad)
        try await pad.type("from the iPad", in: "title", of: task)  // It's offline.
        try await mac.erase(task)
        await mac.sync()
        // The iPad brings the task back without the detail, because it never had it.
        await pad.sync()
        try await settle(phone, mac, pad)
        for device in [mac, phone] {
            #expect(
                try await device.texts("SELECT title || '/' || detail FROM tasks")
                    == ["from the iPad/the iPhone still has this"])
        }
    }

    @Test("A field from a newer app doesn't stop sync")
    func newerField() async throws {
        let (mac, pad) = (try world.device(), try world.device())
        let note = try await mac.add("notes", ["title": "n"])
        try await settle(mac, pad)
        try await world.service.forge(world.signedField("mood", "x", of: note))
        try await mac.type("changed", in: "title", of: note)
        try await mac.add("notes", ["title": "later"])
        try await settle(mac, pad)
        #expect(try await pad.texts("SELECT title FROM notes ORDER BY title") == ["changed", "later"])
        #expect(try await pad.refused() == 0)
    }

    @Test("Two devices that each made a key lose nothing once both have both keys")
    func twoKeys() async throws {
        let other = ContentKey.generate()
        let mac = try world.device()
        let pad = try Device(
            in: world, keys: SealingKeys(Keyring(current: other)), skew: 0, mirror: TestSchema.newer, file: nil)
        try await mac.add("notes", ["title": "from the Mac"])
        try await pad.add("notes", ["title": "from the iPad"])
        try await settle(mac, pad)
        #expect(try await mac.count("notes") == 1)
        #expect(try await mac.refused() + pad.refused() == 0)

        let phone = try world.device()
        let both = Keyring(current: world.key, previous: [other])
        for device in [mac, pad, phone] { device.keys.update(both) }
        try await settle(mac, pad, phone)
        for device in [mac, pad, phone] {
            #expect(
                try await device.texts("SELECT title FROM notes ORDER BY title")
                    == ["from the Mac", "from the iPad"].sorted())
        }
    }

    @Test("A device without the key asks for nothing, and has everything once the key arrives")
    func noKey() async throws {
        let (mac, pad) = (try world.device(), try world.device(hasKey: false))
        try await mac.add("notes", ["title": "n"])
        await mac.sync()
        pad.onRequest { _, _ in
            Issue.record("It asked the service something")
            throw SyncProblem.cantConnect
        }
        #expect(await pad.sync() == .stopped(.noKey))
        pad.onRequest(nil)
        pad.keys.update(Keyring(current: world.key))
        #expect(await pad.sync() == .done)
        #expect(try await pad.count("notes") == 1)
    }
}
