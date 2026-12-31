import Foundation
import Testing

@testable import Persistence
@testable import Sync

@Suite("The service's database can go back in time", .needsService, .usesService)
struct RewindCases {
    let world = World()

    @Test("A text brought back before a rewind survives it")
    func broughtBackBefore() async throws {
        let (mac, pad) = (try world.device(), try world.device())
        let note = try await mac.add("notes", ["title": "start"])
        try await settle(mac, pad)
        world.wait(minute)
        try await mac.type("from the Mac", in: "title", of: note)
        world.wait(minute)
        try await pad.type("from the iPad", in: "title", of: note)
        try await mac.erase(note)
        await mac.sync()
        // The copy has the erase, and not that the iPad undid it.
        try await world.service.copy()
        try await settle(pad, mac)
        try await world.service.rewind()
        try await settle(mac, pad)
        for device in [mac, pad] { #expect(try await device.texts("SELECT title FROM notes") == ["from the iPad"]) }
    }

    @Test("A rewind is noticed even if new changes have taken the place of the lost ones")
    func hiddenByNewEdits() async throws {
        let (mac, phone, pad) = (try world.device(), try world.device(), try world.device())
        try await mac.add("notes", ["title": "old"])
        try await settle(mac, phone, pad)
        try await world.service.copy()
        for number in 0..<5 { try await mac.add("notes", ["title": "Mac \(number)"]) }
        await mac.sync()
        for number in 0..<10 { try await phone.add("notes", ["title": "iPhone \(number)"]) }
        try await world.service.rewind()
        await phone.sync()
        try await settle(mac, phone, pad)
        for device in [mac, phone, pad] { #expect(try await device.count("notes") == 16) }
    }

    @Test("All devices start again once, and then have everything")
    func startsAgainOnce() async throws {
        let devices = try (0..<3).map { _ in try world.device() }
        try await devices[0].add("lists", ["title": "L"])
        await devices[0].sync()
        try await world.service.copy()
        for number in 0..<100 { try await devices[0].add("notes", ["title": "\(number)"]) }
        try await settle(devices[0], devices[1], devices[2])
        try await world.service.rewind()
        var epochs = Set<String>()
        for device in devices + devices {
            #expect(await device.sync() == .done)
            epochs.insert(try await device.database.read(SyncState.read).epoch)
        }
        #expect(epochs.count == 1)
        for device in devices { #expect(try await device.count("notes") == 100) }
    }

    @Test("Three devices that sync at the same time agree, whenever the rewind comes", arguments: 0..<8)
    func atTheSameTime(round: Int) async throws {
        let devices = try (0..<3).map { _ in try world.device() }
        let list = try await devices[0].add("lists", ["title": "L"])
        try await settle(devices[0], devices[1], devices[2])
        for turn in 0..<30 {
            world.wait(1)
            if turn == 8 { try await world.service.copy() }
            try await withThrowingTaskGroup(of: Void.self) { group in
                for (number, device) in devices.enumerated() {
                    group.addTask {
                        try await device.add("tasks", ["title": "\(turn)-\(number)", "listID": list.id.lowercased])
                        try await device.type("\(turn)-\(number)", in: "title", of: list)
                        _ = await device.makeSynchronizer(pageLimit: 5).sync()
                    }
                }
                if turn == 16 || turn == 22 { group.addTask { try await world.service.rewind() } }
                try await group.waitForAll()
            }
        }
        try await settle(devices[0], devices[1], devices[2])
        let first = try await devices[0].contents()
        #expect(first.count == 91)
        for device in devices { #expect(try await device.contents() == first) }
    }

    @Test("An erase from before Atrium recorded their times holds nothing up")
    func eraseWithoutATime() async throws {
        let (mac, pad) = (try world.device(), try world.device())
        try await mac.write { db in
            try db.execute(
                sql: #"INSERT INTO "erasedRows" ("tableName", "id") VALUES ('sealedNotes', ?)"#,
                arguments: [UUID().lowercased])
        }
        let note = try await mac.add("notes", ["title": "n"])
        try await settle(mac, pad)
        try await mac.erase(note)
        try await settle(mac, pad)
        for device in [mac, pad] {
            #expect(try await device.waiting() == 0)
            #expect(try await device.count("notes") == 0)
        }
    }
}

@Suite("A restored backup syncs like a device that was offline since", .needsService, .usesService)
final class BackupCases {
    let world = World()
    let file = FileManager.default.temporaryDirectory.appending(path: "BackupCases-\(UUID().uuidString).backup")

    deinit {
        try? FileManager.default.removeItem(at: file)
    }

    @Test("An old backup gets what came since, and brings what only it has")
    func oldBackup() async throws {
        let (mac, pad) = (try world.device(), try world.device())
        let edited = try await mac.add("notes", ["title": "old title"])
        let erased = try await mac.add("notes", ["title": "erased since"])
        let offline = try await mac.add("notes", ["title": "start"])
        try await settle(mac, pad)
        try await mac.type("never sent", in: "body", of: offline)
        try await mac.backup.write(to: file)

        // The Mac is lost, and life goes on.
        world.wait(day)
        try await pad.type("new title", in: "title", of: edited)
        try await pad.erase(erased)
        try await pad.add("notes", ["title": "made since"])
        await pad.sync()

        let new = try world.device()
        try await new.backup.restore(from: file)
        try await settle(new, pad)
        for device in [new, pad] {
            let notes = try await device.texts("SELECT title || '/' || coalesce(body, '') FROM notes ORDER BY title")
            #expect(notes == ["made since/", "new title/", "start/never sent"])
            #expect(try await device.waiting() == 0)
        }
        #expect(try await world.kept() == [])
    }

    @Test("A backup restored after the service lost everything reaches the other devices")
    func lostService() async throws {
        let mac = try world.device()
        try await mac.add("notes", ["title": "from the backup"])
        try await settle(mac)
        try await mac.backup.write(to: file)
        try await world.service.empty()

        // The new device meets the empty service before the owner restores the backup on it.
        let (new, pad) = (try world.device(), try world.device())
        try await settle(new, pad)
        try await new.backup.restore(from: file)
        try await settle(new, pad)
        #expect(try await pad.texts("SELECT title FROM notes") == ["from the backup"])
    }
}
