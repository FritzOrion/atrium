import Foundation
import GRDB
import Sealing
import Testing

@testable import Persistence

@Suite("Sealing the owner's edits")
struct MirrorEditTests {
    let fixture: MirrorFixture
    /// A list the owner made.
    let list = UUID()

    init() throws {
        fixture = try MirrorFixture()
        try fixture.edit(#"INSERT INTO "lists" ("id", "title") VALUES (?, 'Groceries')"#, [list.lowercased])
    }

    @Test("A new row is sealed whole, NULLs and defaults included, and its references are copied")
    func insert() throws {
        let note = UUID()
        try fixture.logWrites(to: "sealedNotes")
        try fixture.edit(
            """
            INSERT INTO "notes" ("id", "listID", "title", "isPinned", "score", "thumbnail", "extra")
            VALUES (?, ?, 'Hello', 1, 2.5, X'00FF', 42)
            """,
            [note.lowercased, list.lowercased]
        )

        let plaintext = try fixture.values("notes", note)
        #expect(
            plaintext == [
                "id": .text(note.lowercased), "listID": .text(list.lowercased), "title": .text("Hello"),
                "body": .null, "isPinned": .integer(1), "score": .real(2.5), "thumbnail": .blob(Data([0, 0xFF])),
                "color": .text("blue"), "extra": .integer(42),
            ]
        )
        #expect(try fixture.opened("sealedNotes", note) == plaintext)
        #expect(try fixture.writes(to: "sealedNotes") == ["INSERT"])
        #expect(try fixture.waitingRows().isEmpty)
    }

    @Test("An edit seals only the values that changed, and leaves the others' ciphertext as it was")
    func update() throws {
        let note = UUID()
        try fixture.edit(
            #"INSERT INTO "notes" ("id", "title", "body") VALUES (?, 'Hello', 'First')"#, [note.lowercased]
        )
        let before = try #require(try fixture.values("sealedNotes", note))

        try fixture.edit(#"UPDATE "notes" SET "body" = 'Second', "score" = 1.5 WHERE "id" = ?"#, [note.lowercased])

        let after = try #require(try fixture.values("sealedNotes", note))
        #expect(after["body"] != before["body"])
        #expect(after["score"] != before["score"])
        for column in after.keys where !["body", "score"].contains(column) {
            #expect(after[column] == before[column], "\(column)")
        }
        #expect(try fixture.opened("sealedNotes", note) == fixture.values("notes", note))
    }

    @Test("An upsert is sealed like the insert or update it turns out to be")
    func upsert() throws {
        let upsert = """
            INSERT INTO "lists" ("id", "title") VALUES (?, ?)
            ON CONFLICT ("id") DO UPDATE SET "title" = excluded."title"
            """
        let errands = UUID()
        try fixture.edit(upsert, [errands.lowercased, "Errands"])
        try fixture.edit(upsert, [list.lowercased, "Food"])

        #expect(try fixture.values("lists", errands)?["title"] == .text("Errands"))
        #expect(try fixture.values("lists", list)?["title"] == .text("Food"))
        for id in [errands, list] {
            #expect(try fixture.opened("sealedLists", id) == fixture.values("lists", id))
        }
    }

    @Test("Saving a row unchanged writes nothing to its sealed copy")
    func unchanged() throws {
        try fixture.logWrites(to: "sealedLists")
        try fixture.edit(#"UPDATE "lists" SET "title" = "title""#)
        #expect(try fixture.writes(to: "sealedLists").isEmpty)
    }

    @Test("Moving a row to another parent moves its sealed copy, and seals nothing again")
    func move() throws {
        let errands = UUID()
        let task = UUID()
        try fixture.edit(#"INSERT INTO "lists" ("id", "title") VALUES (?, 'Errands')"#, [errands.lowercased])
        try fixture.edit(
            #"INSERT INTO "tasks" ("id", "listID", "title") VALUES (?, ?, 'Milk')"#,
            [task.lowercased, list.lowercased]
        )
        let before = try #require(try fixture.values("sealedTasks", task))

        try fixture.edit(#"UPDATE "tasks" SET "listID" = ? WHERE "id" = ?"#, [errands.lowercased, task.lowercased])

        var expected = before
        expected["listID"] = .text(errands.lowercased)
        #expect(try fixture.values("sealedTasks", task) == expected)
    }

    @Test("Deleting a row deletes its sealed copy, and so do the rows deleted with it")
    func delete() throws {
        let milk = UUID()
        let bread = UUID()
        let note = UUID()
        let addTask = #"INSERT INTO "tasks" ("id", "listID") VALUES (?, ?)"#
        try fixture.edit(addTask, [milk.lowercased, list.lowercased])
        try fixture.edit(addTask, [bread.lowercased, list.lowercased])
        try fixture.edit(#"INSERT INTO "notes" ("id", "listID") VALUES (?, ?)"#, [note.lowercased, list.lowercased])

        try fixture.edit(#"DELETE FROM "tasks" WHERE "id" = ?"#, [milk.lowercased])
        #expect(try fixture.values("sealedTasks", milk) == nil)
        #expect(try fixture.values("sealedTasks", bread) != nil)

        try fixture.edit(#"DELETE FROM "lists" WHERE "id" = ?"#, [list.lowercased])
        for table in ["lists", "sealedLists", "tasks", "sealedTasks", "notes", "sealedNotes"] {
            #expect(try fixture.count(table) == 0, "\(table)")
        }
    }

    @Test("Without the key, adding or changing a row fails and saves nothing, but deleting works")
    func withoutKey() throws {
        fixture.keys.update(nil)

        let insertError = #expect(throws: DatabaseError.self) {
            try fixture.edit(#"INSERT INTO "lists" ("title") VALUES ('Errands')"#)
        }
        let updateError = #expect(throws: DatabaseError.self) {
            try fixture.edit(#"UPDATE "lists" SET "title" = 'Food'"#)
        }
        #expect(insertError?.message == KeyUnavailableError().description)
        #expect(updateError?.message == KeyUnavailableError().description)
        #expect(try fixture.count("lists") == 1)
        #expect(try fixture.count("sealedLists") == 1)
        #expect(try fixture.values("lists", list)?["title"] == .text("Groceries"))

        try fixture.edit(#"DELETE FROM "lists""#)
        #expect(try fixture.count("lists") == 0)
        #expect(try fixture.count("sealedLists") == 0)
    }

    @Test("A row's ID can't change")
    func keepsID() throws {
        let error = #expect(throws: DatabaseError.self) {
            try fixture.edit(#"UPDATE "lists" SET "id" = ? WHERE "id" = ?"#, [UUID().lowercased, list.lowercased])
        }
        #expect(error?.message == "A synced row's ID can't change")
        #expect(try fixture.values("lists", list) != nil)
        #expect(try fixture.opened("sealedLists", list) == fixture.values("lists", list))
    }

    @Test("A row added without an ID gets one, which its sealed copy shares")
    func newID() throws {
        try fixture.edit(#"INSERT INTO "lists" ("id", "title") VALUES (NULL, 'Errands')"#)
        let ids = try fixture.database.read { db in
            try String.fetchAll(db, sql: #"SELECT "id" FROM "lists" WHERE "title" = 'Errands'"#)
        }
        let id = try #require(ids.first.flatMap(UUID.init(uuidString:)))
        #expect(ids == [id.lowercased])
        #expect(try fixture.opened("sealedLists", id) == ["id": .text(id.lowercased), "title": .text("Errands")])
    }

    @Test("A row the owner adds over a sealed copy that's waiting replaces it, which stops waiting")
    func insertOverWaiting() throws {
        let errands = UUID()
        try fixture.fromICloud("sealedLists", errands, asIs: ["title": "not sealed"])
        #expect(try fixture.waitingRows() == ["sealedLists \(errands.lowercased)"])

        try fixture.edit(#"INSERT INTO "lists" ("id", "title") VALUES (?, 'Errands')"#, [errands.lowercased])

        #expect(try fixture.values("lists", errands)?["title"] == .text("Errands"))
        #expect(try fixture.opened("sealedLists", errands) == fixture.values("lists", errands))
        #expect(try fixture.waitingRows().isEmpty)
    }
}
