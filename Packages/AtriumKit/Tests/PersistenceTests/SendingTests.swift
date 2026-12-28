import Foundation
import GRDB
import Sealing
import Testing

@testable import Persistence

@Suite("What a device sends")
struct SendingTests {
    let device: MirrorFixture
    let note = SyncedItem("notes", UUID())

    init() throws {
        device = try MirrorFixture()
    }

    /// Every push of one pass, in order.
    func pushes(_ kind: Push.Kind) throws -> [Push] {
        try device.database.read { db in
            var pushes: [Push] = []
            while let push = try MirrorFixture.mirror.nextPush(
                of: kind, after: pushes.last?.end ?? SendingCursor(), signingWith: device.keyring, in: db)
            { pushes.append(push) }
            return pushes
        }
    }

    func edits() throws -> [EditedItem] {
        try pushes(.edits).flatMap { push -> [EditedItem] in
            if case .edits(let items) = push.changes { items } else { [] }
        }
    }

    /// Takes the service's answer to a push that it agreed with.
    func answer(_ push: Push) throws {
        try device.database.write { db in
            try MirrorFixture.mirror.take(
                [], answering: push, mark: "1:x", at: Date(), checkingWith: device.keyring, in: db)
        }
    }

    func unsentCount() throws -> Int {
        try device.database.read(MirrorFixture.mirror.unsentCount)
    }

    func addNote(_ title: String = "Trip") throws {
        try device.edit("INSERT INTO notes (id, title) VALUES (?, ?)", [note.id.lowercased, title])
    }

    @Test("An item's edits go together, each signed and with what it replaced on screen")
    func wholeItems() throws {
        try addNote()
        let first = try #require(try edits().first)
        #expect(first.address == ItemAddress(table: "sealedNotes", id: note.id))
        #expect(Set(first.fields.map(\.column)) == Set(MirrorFixture.mirror.tables[2].syncedColumns))
        #expect(first.fields.allSatisfy { $0.base.isEmpty })
        for field in first.fields {
            let edit = SignedChange(
                editOf: try first.address.field(field.column), time: try #require(EditTime(parsing: field.time)),
                value: field.value)
            #expect(device.keyring.check(field.signature, of: edit) == .signedByOwner)
        }

        try answer(try #require(try pushes(.edits).first))
        #expect(try edits().isEmpty)
        try device.edit("UPDATE notes SET title = 'Trip to the lake'")
        let title = try #require(first.fields.first { $0.column == "title" })
        #expect(try edits().flatMap(\.fields).map(\.column) == ["title"])
        #expect(try edits().flatMap(\.fields).map(\.base) == [title.time])
    }

    @Test("What the owner types while a push is on its way stays unsent, and names what was sent")
    func typedMeanwhile() throws {
        try addNote()
        let push = try #require(try pushes(.edits).first)
        let sent = try #require(try edits().first?.fields.first { $0.column == "title" })
        try device.edit("UPDATE notes SET title = 'typed meanwhile'")
        try answer(push)
        let left = try edits().flatMap(\.fields)
        #expect(left.map(\.column) == ["title"])
        #expect(left.map(\.base) == [sent.time])
        #expect(left.first?.time != sent.time)
    }

    @Test("The count of what waits is of items, and finding them reads only what's unsent")
    func count() throws {
        #expect(try unsentCount() == 0)
        try addNote()
        #expect(try unsentCount() == 1)
        try answer(try #require(try pushes(.edits).first))
        #expect(try unsentCount() == 0)
        try device.moveToTrash(note)
        try device.erase(note)
        #expect(try unsentCount() == 1)

        // SQLite says how it finds each part of what this device sends.
        let plans = try device.database.read { db in
            var statements: [String] = []
            db.trace { statements.append($0.description) }
            _ = try MirrorFixture.mirror.unsentCount(in: db)
            for kind in [Push.Kind.edits, .erases] {
                _ = try MirrorFixture.mirror.nextPush(
                    of: kind, after: SendingCursor(), signingWith: device.keyring, in: db)
            }
            db.trace(options: [])
            return try statements.filter { $0.contains("state") }
                .map { "EXPLAIN QUERY PLAN \($0.replacing("?", with: "''"))" }
                .flatMap { try Row.fetchAll(db, sql: $0).map { $0["detail"] as String } }
                .filter { $0.contains("versions") || $0.contains("erasedRows") }
        }
        #expect(!plans.isEmpty)
        for plan in plans {
            #expect(plan.contains("USING INDEX") || plan.contains("USING COVERING INDEX"), "\(plan)")
            #expect(plan.contains("_unsent"), "\(plan)")
        }
    }

    @Test("Pushes stay near 1 MB, and only an item that's too long for one request is split")
    func sizes() throws {
        let long = String(repeating: "x", count: 200_000)
        for number in 0..<10 {
            try device.edit("INSERT INTO notes (title, body) VALUES (?, ?)", ["\(number)", long])
        }
        // Three of the longest values there can be are too long together.
        let longest = String(repeating: "x", count: 500_000)
        try device.edit(
            "INSERT INTO notes (id, title, body, extra) VALUES (?, ?, ?, ?)",
            [note.id.lowercased, longest, longest, longest])

        let pushes = try pushes(.edits)
        let encoder = JSONEncoder()
        encoder.outputFormatting = .withoutEscapingSlashes
        for push in pushes { #expect(try encoder.encode(push.changes).count < 1_899_000) }
        #expect(pushes.count > 3)

        let items = try edits()
        #expect(items.filter { $0.address.id != note.id }.count == 10)
        for item in items where item.address.id != note.id {
            #expect(item.fields.count == MirrorFixture.mirror.tables[2].syncedColumns.count)
        }
        let parts = items.filter { $0.address.id == note.id }
        #expect(parts.count == 2)
        #expect(
            parts.flatMap(\.fields).map(\.column).sorted() == MirrorFixture.mirror.tables[2].syncedColumns.sorted())
    }

    @Test("A push is spelled as the contract says")
    func spelling() throws {
        try addNote()
        let push = try #require(try pushes(.edits).first)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes, .sortedKeys]
        let json = String(decoding: try encoder.encode(push.changes), as: UTF8.self)
        let id = note.id.lowercased
        let time = try #require(try edits().first?.fields.first { $0.column == "listID" })
        #expect(
            json.contains(
                #"{"base":"","column":"listID","signature":"\#(time.signature)","time":"\#(time.time)","value":null}"#))
        #expect(json.hasPrefix(#"{"edits":[{"fields":[{"base":"","#))
        #expect(json.hasSuffix(#"}],"id":"\#(id)","table":"sealedNotes"}]}"#))
        #expect(!json.contains(#"\/"#))
    }

    @Test("Changes made while the clock was ahead get today's time, each still later than what it follows")
    func datedAgain() throws {
        let now = Date(timeIntervalSince1970: 1_798_000_000)
        try ChangeLog.$clock.withValue({ now }) { try addNote() }
        try answer(try #require(try pushes(.edits).first))
        // One is dated tomorrow by a clock that was wrong, and sent, so other devices may know it.
        let sent = SyncedItem("lists", UUID())
        try ChangeLog.$clock.withValue({ now + 86_400 }) {
            try device.edit("INSERT INTO lists (id, title) VALUES (?, 'sent')", [sent.id.lowercased])
        }
        try answer(try #require(try pushes(.edits).first))
        try device.edit(#"UPDATE "versions" SET "state" = 2 WHERE "tableName" = 'sealedLists'"#)
        let other = SyncedItem("notes", UUID())
        try ChangeLog.$clock.withValue({ now + 86_400 }) { try device.edit("UPDATE notes SET title = 'first'") }
        try ChangeLog.$clock.withValue({ now + 86_401 }) {
            try device.edit("UPDATE notes SET body = 'second'")
            try device.edit("INSERT INTO notes (id, title) VALUES (?, 'third')", [other.id.lowercased])
            try device.moveToTrash(other, at: now)
            try device.erase(other)
        }

        try device.database.write { db in
            try MirrorFixture.mirror.redate(aheadOf: now, now: now + 60, allowance: 600, in: db)
        }
        let rows = try device.database.read { db in
            try Row.fetchAll(db, sql: #"SELECT * FROM "versions" WHERE "state" = 1 ORDER BY "columnName" DESC"#)
        }
        #expect(rows.map { $0["columnName"] as String } == ["title", "body"])
        let times = rows.map { $0["time"] as String }
        for (time, row) in zip(times, rows) {
            #expect(time.hasPrefix("1798000060000-"))
            #expect(time > row["base"] as String)
        }
        #expect(times[0] < times[1])
        let erase = try device.database.read { try String.fetchOne($0, sql: #"SELECT "time" FROM "erasedRows""#) }
        #expect(try #require(erase) > times[1])
        #expect(try #require(erase).hasPrefix("1798000060000-"))
        // The one that was sent keeps its time.
        let latest = try device.database.read(MirrorFixture.mirror.latestUnsent)
        #expect(latest == now + 86_400)
    }
}
