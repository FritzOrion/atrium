import Foundation
import GRDB
import Sealing
import Testing

@testable import Persistence

@Suite("What a device takes from the sync service")
struct ReceivingTests {
    let device: MirrorFixture
    let note = ItemAddress(table: "sealedNotes", id: UUID())
    let time = Date(timeIntervalSince1970: 1_798_000_000)

    init() throws {
        device = try MirrorFixture()
    }

    /// A field as another device would have signed it, or as someone else would.
    func field(
        _ column: String, _ value: String?, of item: ItemAddress? = nil, signedBy keyring: Keyring? = nil, ms: Int = 0
    ) throws -> ServiceItem.Field {
        let time = try #require(EditTime(now: time + Double(ms) / 1000, random: 7, replacing: nil))
        let edit = SignedChange(editOf: try (item ?? note).field(column), time: time, value: value)
        return ServiceItem.Field(
            column: column, time: time, value: value, signature: (keyring ?? device.keyring).sign(edit))
    }

    func sealed(_ value: PlainValue, in column: String) throws -> String {
        try device.keyring.seal(value, at: note.field(column))
    }

    func take(_ items: [ServiceItem], readingTo cursor: Int = 1, mark: String = "") throws {
        try device.database.write { db in
            try MirrorFixture.mirror.take(
                items, readingTo: cursor, mark: mark, at: time, checkingWith: device.keyring, in: db)
        }
    }

    func nextPush() throws -> Push? {
        try device.database.read { db in
            try MirrorFixture.mirror.nextPush(of: .edits, after: SendingCursor(), signingWith: device.keyring, in: db)
        }
    }

    func state() throws -> SyncState {
        try device.database.read(SyncState.read)
    }

    @Test(
        "Nothing that an item holds can stop the page it's in. It waits, and the rest arrives.",
        arguments: [
            ("text in a number's column", "isPinned", PlainValue.text("yes")),
            ("NULL in a column that needs a value", "title", .null),
            ("a number in a text column", "body", .integer(1)),
        ])
    func oddValues(what: String, column: String, value: PlainValue) throws {
        let list = ItemAddress(table: "sealedLists", id: UUID())
        let title = try device.keyring.seal(.text("L"), at: list.field("title"))
        try take([
            ServiceItem(address: note, content: .live([field(column, sealed(value, in: column))])),
            ServiceItem(address: list, content: .live([field("title", title, of: list)])),
        ])
        #expect(try device.count("lists") == 1)
        #expect(try device.waitingRows() == ["sealedNotes \(note.id.lowercased)"])
        #expect(try state().cursor == 1)
    }

    @Test(
        "A signed value that isn't sealed, or a reference that isn't an ID, can't stop a page either",
        arguments: ["title", "listID"])
    func notSealed(column: String) throws {
        try take([ServiceItem(address: note, content: .live([field(column, "x")]))])
        #expect(try device.waitingRows() == ["sealedNotes \(note.id.lowercased)"])
        #expect(try state().cursor == 1)
    }

    @Test("A text typed offline brings back its whole item at once, and each field names the erase that it undoes")
    func bringsBackWhole() throws {
        try device.edit("INSERT INTO notes (id, title, body) VALUES (?, 'Trip', 'plans')", [note.id.lowercased])
        let seen = try device.database.read { db in
            try Row.fetchAll(db, sql: #"SELECT "columnName", "time" FROM "versions""#)
                .map { "\"\($0["columnName"] as String)\":\"\($0["time"] as String)\"" }
        }
        try device.markSent()
        try device.edit("UPDATE notes SET body = 'typed offline'")

        let text = "{\(seen.joined(separator: ","))}"
        let erasedAt = try #require(EditTime(now: time, random: 7, replacing: nil))
        let change = try SignedChange(eraseOf: note.id, in: note.table, time: erasedAt, seen: text)
        let erase = ServiceItem.Erase(
            time: erasedAt, seen: try #require(SeenEdits(parsing: text)), signature: device.keyring.sign(change))
        // Reading the erase again before that was sent changes nothing.
        for _ in 0..<2 { try take([ServiceItem(address: note, content: .erased(erase))]) }
        guard case .edits(let items)? = try nextPush()?.changes else {
            Issue.record("It doesn't come back")
            return
        }
        #expect(items.map(\.address) == [note])
        #expect(items[0].fields.count == seen.count)
        #expect(items[0].fields.allSatisfy { $0.base == erasedAt.text })
    }

    @Test("Typing over an item that waits doesn't claim to have seen what waits, even while that's offered again")
    func typedOverWaiting() throws {
        try device.edit("INSERT INTO notes (id, title) VALUES (?, 'on screen')", [note.id.lowercased])
        try device.markSent()
        let waits = try field("title", "can't be opened", ms: 365 * 86_400_000)
        try take([ServiceItem(address: note, content: .live([waits]))])
        #expect(try device.waitingRows() == ["sealedNotes \(note.id.lowercased)"])
        try device.database.write { try MirrorFixture.mirror.startAgain(epoch: "new", in: $0) }

        let push = try #require(try nextPush())
        try device.edit("UPDATE notes SET title = 'typed meanwhile'")
        try device.database.write { db in
            try MirrorFixture.mirror.take(
                [], answering: push, mark: "", at: time, checkingWith: device.keyring, in: db)
        }
        let left = try device.database.read { db in
            try Row.fetchAll(db, sql: #"SELECT "columnName", "base" FROM "versions" WHERE "state" <> 0"#)
        }
        #expect(left.map { $0["columnName"] as String } == ["title"])
        #expect(left.map { $0["base"] as String } == [""])
    }

    @Test("It remembers the latest mark, whatever order the answers come in")
    func marks() throws {
        for mark in ["9:b", "10:a", "2:c", ""] { try take([], mark: mark) }
        #expect(try state().mark == "10:a")
    }

    @Test("It reads everything again once it can read more: a new key, or a column that an update brought")
    func shape() throws {
        func notice(_ mirror: SealedMirror, _ keyring: Keyring) throws -> Int {
            try device.database.write { try mirror.noticeShape(readingWith: keyring, in: $0) }
            return try state().cursor
        }
        #expect(try notice(MirrorFixture.mirror, device.keyring) == 0)
        try take([], readingTo: 5)
        #expect(try notice(MirrorFixture.mirror, device.keyring) == 5)
        let both = Keyring(current: device.keyring.current, previous: [.generate()])
        #expect(try notice(MirrorFixture.mirror, both) == 0)
        try take([], readingTo: 6)
        let fewer = SealedMirror(MirrorFixture.mirror.tables.dropLast())
        #expect(try notice(fewer, both) == 0)
    }

    @Test("A forged field refuses the whole item, and is counted once. There's a limit to how many are recorded.")
    func refused() throws {
        let stranger = Keyring(current: .generate())
        let good = try field("title", sealed(.text("the owner's"), in: "title"))
        // It says that it's from the owner's key.
        var signature = try field("body", nil, signedBy: stranger).signature
        signature.replace(stranger.current.id.rawValue, with: device.keyring.current.id.rawValue)
        let time = good.time
        let forged = ServiceItem(
            address: note,
            content: .live([good, ServiceItem.Field(column: "body", time: time, value: nil, signature: signature)]))
        for _ in 0..<3 { try take([forged]) }
        #expect(try device.count("notes") == 0)
        #expect(try device.database.read(RefusedChanges.read) == RefusedChanges(count: 1, last: self.time))

        let many = (0..<1_100).map { _ in
            let item = ItemAddress(table: "sealedNotes", id: UUID())
            return ServiceItem(
                address: item,
                content: .live([ServiceItem.Field(column: "body", time: time, value: nil, signature: signature)]))
        }
        try take(many)
        #expect(try device.database.read(RefusedChanges.read)?.count == 1_000)
        try device.database.write(RefusedChanges.acknowledge)
        #expect(try device.database.read(RefusedChanges.read) == nil)
    }

    @Test("One whose key isn't here yet is passed over, without an alarm")
    func otherKey() throws {
        let stranger = Keyring(current: .generate())
        try take([ServiceItem(address: note, content: .live([field("body", nil, signedBy: stranger)]))])
        #expect(try device.count("sealedNotes") == 0)
        #expect(try device.database.read(RefusedChanges.read) == nil)
    }

    @Test("Starting again offers everything once more, except an erase that has no time")
    func startAgain() throws {
        try device.edit("INSERT INTO notes (id, title) VALUES (?, 'n')", [note.id.lowercased])
        let list = SyncedItem("lists", UUID())
        try device.edit("INSERT INTO lists (id, title) VALUES (?, 'L')", [list.id.lowercased])
        try device.moveToTrash(list)
        try device.erase(list)
        try device.markSent()
        try device.edit(#"INSERT INTO "erasedRows" ("tableName", "id") VALUES ('sealedNotes', 'old')"#)
        try take([], readingTo: 5, mark: "5:x")
        #expect(try device.database.read(MirrorFixture.mirror.unsentCount) == 0)

        for epoch in ["first", "second"] {
            try device.database.write { try MirrorFixture.mirror.startAgain(epoch: epoch, in: $0) }
            let state = try state()
            #expect((state.epoch, state.mark, state.cursor) == (epoch, "", 0))
            #expect(try device.database.read(MirrorFixture.mirror.unsentCount) == 2)
        }
    }
}
