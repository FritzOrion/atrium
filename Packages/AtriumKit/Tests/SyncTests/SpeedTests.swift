import Foundation
import GRDB
import Synchronization
import Testing

@testable import Persistence
@testable import Sync

/// How long syncing 5,000 notes takes, what the owner notices meanwhile, and how many rows D1 reads and writes, which is
/// what Cloudflare counts. `make sync-speed` runs it in a Release build, on its own.
@Suite(
    "Speed", .enabled(if: ProcessInfo.processInfo.environment["ATRIUM_SYNC_SPEED"] != nil, "make sync-speed runs this"),
    .usesService)
struct SpeedTests {
    static let count = 5_000
    let world = World()
    let clock = ContinuousClock()

    @Test("5,000 notes, one edit, and starting again")
    func speed() async throws {
        let mac = try world.device()
        let list = try await mac.add("lists", ["title": "L"])
        await mac.sync()
        try await addNotes(Self.count, to: mac, in: list)
        try await measure("\(Self.count) notes leave", mac) { #expect(await mac.sync() == .done) }

        let pad = try world.device()
        let typing = try await pad.add("tasks", ["title": "typing"])
        try await measure("\(Self.count) notes arrive on an empty device", pad, typingOn: typing) {
            #expect(await pad.sync() == .done)
        }
        #expect(try await pad.count("notes") == Self.count)
        await mac.sync()

        try await measure("nothing has changed", mac) { #expect(await mac.sync() == .done) }
        var trips: [Duration] = []
        for number in 0..<50 {
            world.wait(1)
            try await mac.type("\(number)", in: "title", of: list)
            trips.append(
                await clock.measure {
                    await mac.sync()
                    await pad.sync()
                })
            #expect(try await pad.texts("SELECT title FROM lists") == ["\(number)"])
        }
        print("one edit, from saved on one device to shown on the other: \(spread(trips))")
        try await mac.type("last", in: "title", of: list)
        try await measure("one edit leaves", mac) { #expect(await mac.sync() == .done) }
        try await measure("one edit arrives", pad) { #expect(await pad.sync() == .done) }

        // The longest single write: the service went back in time, and everything is to be offered again.
        try await addNotes(9 * Self.count, to: mac, in: list)
        #expect(await mac.sync() == .done)
        let writing = try await clock.measure {
            try await mac.database.write { try mac.mirror.startAgain(epoch: "x", in: $0) }
        }
        print("marking all of \(10 * Self.count) notes to be offered again, in one write: \(writing.inMilliseconds)")
    }

    private func addNotes(_ count: Int, to device: Device, in list: SyncedItem) async throws {
        let body = String(repeating: "0123456789", count: 50)
        try await device.write { db in
            let add = try db.makeStatement(sql: "INSERT INTO notes (id, listID, title, body) VALUES (?, ?, ?, ?)")
            for number in 0..<count {
                try add.execute(arguments: [UUID().lowercased, list.id.lowercased, "Note \(number)", body])
            }
        }
    }

    /// Prints how long some work takes, how much of that is the service's, and what it cost in D1. If an item is given, it
    /// also types in it all the while, and prints how long the saves waited, and how long the main thread did.
    private func measure(
        _ what: String, _ device: Device, typingOn item: SyncedItem? = nil, _ work: () async throws -> Void
    ) async throws {
        let waiting = Mutex(Duration.zero)
        device.onRequest { [clock] _, send in
            let started = clock.now
            defer { waiting.withLock { $0 += clock.now - started } }
            return try await send()
        }
        defer { device.onRequest(nil) }
        _ = try await world.service.log()

        let isDone = Mutex(false)
        async let saves = typing(in: item, on: device) { isDone.withLock { $0 } }
        async let stalls = mainThread { isDone.withLock { $0 } }
        let took = try await clock.measure { try await work() }
        isDone.withLock { $0 = true }

        let log = try await world.service.log()
        print(
            """
            \(what): \(took.inMilliseconds), of which \(waiting.withLock { $0 }.inMilliseconds) in \(log.count) requests. \
            D1 read \(log.map(\.read).reduce(0, +)) rows and wrote \(log.map(\.written).reduce(0, +)).
              The main thread waited \(spread(await stalls)).
            """)
        let (longestSave, longestStall) = (try await saves.max(), await stalls.max())
        #expect(try #require(longestStall) < .milliseconds(250))
        if let longestSave {
            #expect(longestSave < .milliseconds(250))
            print("  Meanwhile, a save took \(spread(try await saves)).")
        }
    }

    private func typing(
        in item: SyncedItem?, on device: Device, until isDone: @Sendable () -> Bool
    ) async throws -> [Duration] {
        var saves: [Duration] = []
        while let item, !isDone() {
            let number = saves.count
            saves.append(try await clock.measure { try await device.type("typing \(number)", in: "title", of: item) })
            try await Task.sleep(for: .milliseconds(5))
        }
        return saves
    }

    /// Asks the main thread to answer, over and over. The longest wait is the longest it was blocked.
    private func mainThread(until isDone: @Sendable () -> Bool) async -> [Duration] {
        var waits: [Duration] = []
        repeat { waits.append(await clock.measure { await MainActor.run {} }) } while !isDone()
        return waits
    }

    private func spread(_ durations: [Duration]) -> String {
        let sorted = durations.sorted()
        guard let longest = sorted.last else { return "nothing" }
        return
            "\(sorted[sorted.count / 2].inMilliseconds) (median of \(sorted.count)), \(longest.inMilliseconds) at most"
    }
}

extension Duration {
    fileprivate var inMilliseconds: String {
        formatted(.units(allowed: [.milliseconds], fractionalPart: .show(length: 1)))
    }
}
