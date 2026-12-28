import Foundation
import Sealing
import Testing

@testable import Persistence
@testable import Sync

extension World {
    /// A field as the service would store it, sealed and signed with the owner's key unless another one is given.
    func signedField(
        _ column: String, _ text: String, of item: SyncedItem, by other: ContentKey? = nil, at date: Date? = nil
    ) throws -> StoredField {
        let address = try FieldAddress(table: SyncedTable.sealedName(of: item.table), column: column, row: item.id)
        let value = try Keyring(current: other ?? key).seal(.text(text), at: address)
        return try signed(column, value, of: item, by: other, at: date)
    }

    /// A field with a value that isn't sealed, such as another item's ID.
    func signed(
        _ column: String, _ value: String?, of item: SyncedItem, by other: ContentKey? = nil, at date: Date? = nil
    ) throws -> StoredField {
        let keyring = Keyring(current: other ?? key)
        let address = try FieldAddress(table: SyncedTable.sealedName(of: item.table), column: column, row: item.id)
        let time = try #require(EditTime(now: date ?? time, random: 9, replacing: nil))
        return StoredField(
            table: address.table, id: item.id.lowercased, column: column, time: time.text, value: value,
            signature: keyring.sign(SignedChange(editOf: address, time: time, value: value)))
    }
}

@Suite("Someone who takes over the service can't change what the owner has", .needsService, .usesService)
struct TamperingCases {
    let world = World()

    @Test("Values that were moved, dated again, forged or rolled back change nothing")
    func stolenService() async throws {
        let (mac, pad) = (try world.device(), try world.device())
        let note = try await mac.add("notes", ["title": "older title", "body": "b"])
        let other = try await mac.add("notes", ["title": "other", "body": "c"])
        try await settle(mac, pad)
        func stored(_ column: String) async throws -> StoredField {
            try #require(
                await world.service.stored().fields.first { $0.id == note.id.lowercased && $0.column == column })
        }
        let old = try await stored("title")
        world.wait(hour)
        try await mac.type("secret title", in: "title", of: note)
        try await settle(mac, pad)
        let title = try await stored("title")
        let before = try await pad.contents()

        // The owner's own value, moved to another note, another field and another table.
        for change in [
            (\StoredField.id, other.id.lowercased), (\.column, "body"), (\.table, "sealedTasks"),
            (\.table, "sealedLists"),
        ] {
            var moved = title
            moved[keyPath: change.0] = change.1
            try await world.service.forge(moved)
        }
        #expect(await pad.sync() == .done)
        #expect(try await pad.contents() == before)
        #expect(try await pad.refused() == 4)

        // A new date, a stranger's text and a stranger's erase.
        var later = title
        later.time = "1798900000000-000000-0000000000000009"
        let stranger = ContentKey.generate()
        var forgedID = try world.signedField("title", "from a stranger", of: other, by: stranger, at: world.time + hour)
        forgedID.signature = forgedID.signature.replacing(stranger.id.rawValue, with: world.key.id.rawValue)
        let eraseTime = try #require(EditTime(now: world.time + hour, random: 9, replacing: nil))
        let seen = #"{"title":"\#(later.time)"}"#
        let erase = StoredField(
            table: "sealedNotes", id: other.id.lowercased, column: "", time: eraseTime.text, value: seen,
            signature: try Keyring(current: stranger).sign(
                SignedChange(eraseOf: other.id, in: "sealedNotes", time: eraseTime, seen: seen)))
        for forged in [later, forgedID, erase] { try await world.service.forge(forged) }
        #expect(await pad.sync() == .done)
        #expect(try await pad.contents() == before)

        // The owner's own older value is signed. It just isn't the last one.
        try await world.service.forge(old)
        #expect(await pad.sync() == .done)
        #expect(try await pad.contents() == before)
    }

    @Test("A refused change is counted once, until the owner has seen the notice, and never again")
    func refusedOnce() async throws {
        let (mac, pad) = (try world.device(), try world.device())
        let (first, second) = (
            try await mac.add("notes", ["title": "first"]), try await mac.add("notes", ["title": "second"])
        )
        try await settle(mac, pad)
        func forge(_ item: SyncedItem) async throws {
            var forged = try world.signedField("title", "x", of: item, at: world.time + minute)
            forged.value = try world.signedField("title", "y", of: item).value
            try await world.service.forge(forged)
        }
        try await forge(first)
        for _ in 0..<3 { #expect(await pad.sync() == .done) }
        // It reads everything again, and finds the same change.
        try await pad.database.write { try $0.execute(sql: #"UPDATE "syncState" SET "cursor" = 0"#) }
        #expect(await pad.sync() == .done)
        let refused = try await pad.database.read(RefusedChanges.read)
        #expect(refused == RefusedChanges(count: 1, last: world.time))

        try await pad.database.write(RefusedChanges.acknowledge)
        try await pad.database.write { try $0.execute(sql: #"UPDATE "syncState" SET "cursor" = 0"#) }
        #expect(await pad.sync() == .done)
        #expect(try await pad.refused() == 0)
        try await forge(second)
        #expect(await pad.sync() == .done)
        #expect(try await pad.refused() == 1)
        #expect(try await pad.texts("SELECT title FROM notes ORDER BY title") == ["first", "second"])
    }
}
