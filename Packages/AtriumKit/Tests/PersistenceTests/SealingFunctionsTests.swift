import Foundation
import GRDB
import Sealing
import Testing

@testable import Persistence

@Suite("Sealing in SQL")
struct SealingFunctionsTests {
    let keyring = Keyring(current: .generate())
    let keys: SealingKeys
    let database: DatabaseQueue
    let row = UUID()

    init() throws {
        keys = SealingKeys(keyring)
        database = try DatabaseQueue(configuration: AtriumDatabase.configuration(keys: keys))
    }

    @Test(
        "Every storage class seals as text and opens as itself",
        arguments: [PlainValue.null, .integer(42), .real(3.25), .text("Hello"), .blob(Data([0, 0x80]))]
    )
    func roundTrip(value: PlainValue) throws {
        try database.read { db throws in
            let sealed = try #require(try seal(value.databaseValue, in: db))
            #expect(sealed.hasPrefix("hq1.\(keyring.current.id)."))
            #expect(try PlainValue(open(sealed, in: db)) == value)
            #expect(try opens(sealed, in: db))
        }
    }

    @Test("Values sealed in SQL open in Swift, and the other way round")
    func sameAsSwift() throws {
        let address = try FieldAddress(table: "sealedNotes", column: "title", row: row)
        let sealedInSwift = try keyring.seal(.text("From Swift"), at: address)
        try database.read { db throws in
            let sealedInSQL = try #require(try seal("From SQL", in: db))
            #expect(try keyring.open(sealedInSQL, at: address) == .text("From SQL"))
            #expect(try open(sealedInSwift, in: db) == "From Swift".databaseValue)
        }
    }

    @Test("Without the key, saving fails and nothing is written")
    func noKeyNoWrite() throws {
        keys.update(nil)
        try database.write { db in
            try db.execute(sql: #"CREATE TABLE "sealedNotes" ("id" TEXT PRIMARY KEY, "title" TEXT)"#)
        }
        let error = #expect(throws: DatabaseError.self) {
            try database.write { db in
                try db.execute(
                    sql: #"INSERT INTO "sealedNotes" VALUES (:id, atrium_seal('Hi', 'sealedNotes', 'title', :id))"#,
                    arguments: ["id": row.uuidString]
                )
            }
        }
        #expect(error?.message == KeyUnavailableError().description)
        #expect(try database.read { try Int.fetchOne($0, sql: #"SELECT count(*) FROM "sealedNotes""#) } == 0)
    }

    @Test("A value too large to seal fails the statement, and says why")
    func tooLarge() throws {
        let tooLarge = String(repeating: "x", count: 600_000)
        let error = #expect(throws: DatabaseError.self) {
            try database.read { try seal(tooLarge, in: $0) }
        }
        #expect(error?.message == SealingError.valueTooLarge(byteCount: 600_000).description)
    }

    @Test("Without the key, values wait to be opened instead of failing, and open once it arrives")
    func keyArrives() throws {
        let sealed = try #require(try database.read { try seal("Hello", in: $0) })
        keys.update(nil)
        try database.read { db throws in
            #expect(try open(sealed, in: db) == .null)
            #expect(try !opens(sealed, in: db))
            #expect(throws: DatabaseError.self) { try seal("Hello", in: db) }
        }
        keys.update(keyring)
        try database.read { db throws in
            #expect(try open(sealed, in: db) == "Hello".databaseValue)
            #expect(try opens(sealed, in: db))
        }
    }

    @Test("A NULL opens to NULL, and so does a sealed NULL")
    func nulls() throws {
        try database.read { db throws in
            #expect(try open(nil, in: db) == .null)
            #expect(try opens(nil, in: db))
            let sealedNull = try #require(try seal(nil, in: db))
            #expect(try open(sealedNull, in: db) == .null)
            #expect(try opens(sealedNull, in: db))
        }
    }

    @Test("A row ID opens in any letter case")
    func rowIDCase() throws {
        try database.read { db throws in
            let sealed = try #require(try seal("Hello", row: row.uuidString.uppercased(), in: db))
            #expect(try open(sealed, row: row.uuidString.lowercased(), in: db) == "Hello".databaseValue)
        }
    }

    @Test("Values that can't be opened give NULL instead of failing")
    func unopenable() throws {
        try database.read { db throws in
            let sealed = try #require(try seal("Hello", in: db))
            let id = row.uuidString
            // The arguments of atrium_open and atrium_opens: the sealed value, the table, the column and the row ID.
            let attempts: [(label: String, arguments: StatementArguments)] = [
                ("text that isn't sealed", ["Hello", "sealedNotes", "title", id]),
                ("a number", [42, "sealedNotes", "title", id]),
                ("a sealed value as a blob", [Data(sealed.utf8), "sealedNotes", "title", id]),
                ("another column", [sealed, "sealedNotes", "body", id]),
                ("another row", [sealed, "sealedNotes", "title", UUID().uuidString]),
                ("another table", [sealed, "sealedTasks", "title", id]),
                ("a name that isn't plain", [sealed, "sealed notes", "title", id]),
                ("a row ID that isn't a UUID", [sealed, "sealedNotes", "title", "row 1"]),
                ("a NULL row ID", [sealed, "sealedNotes", "title", nil]),
            ]
            for (label, arguments) in attempts {
                let opened = try DatabaseValue.fetchOne(db, sql: "SELECT atrium_open(?, ?, ?, ?)", arguments: arguments)
                let opens = try Bool.fetchOne(db, sql: "SELECT atrium_opens(?, ?, ?, ?)", arguments: arguments)
                #expect(opened == .null, "\(label)")
                #expect(opens == false, "\(label)")
            }
        }
    }

    @Test("Checking what's inside, a value opens only into a column that takes its storage class")
    func opensInto() throws {
        let cases: [(label: String, value: PlainValue, accepts: String, opens: Bool)] = [
            ("an integer where integers go", .integer(1), "integer", true),
            ("an integer where reals and integers go", .integer(1), "real integer", true),
            ("an integer where only text goes", .integer(1), "text", false),
            ("an integer where a longer word goes", .integer(1), "integers", false),
            ("a real where only integers go", .real(1), "integer", false),
            ("text where text and NULL go", .text("Hi"), "text null", true),
            ("a blob where text goes", .blob(Data([1])), "text", false),
            ("a sealed NULL where NULL goes", .null, "text null", true),
            ("a sealed NULL where it doesn't", .null, "text", false),
            ("anything where nothing goes", .text("Hi"), "", false),
        ]
        try database.read { db throws in
            for (label, value, accepts, expected) in cases {
                let sealed = try #require(try seal(value.databaseValue, in: db))
                #expect(try opens(sealed, into: accepts, in: db) == expected, "\(label)")
            }
        }
    }

    @Test("A missing value fits any column, where it takes the default")
    func missingFits() throws {
        try database.read { db throws in
            #expect(try opens(nil, into: "integer", in: db))
            #expect(try opens(nil, into: "", in: db))
        }
    }

    @Test("Checking what's inside, a value that can't be opened, or a list of classes that isn't text, fails")
    func notInto() throws {
        try database.read { db throws in
            let sealed = try #require(try seal("Hello", in: db))
            #expect(try !opens("Hello", into: "text", in: db))
            #expect(try !opens(sealed, into: nil, in: db))
            #expect(try !opens(sealed, into: 1, in: db))
        }
        let sealed = try #require(try database.read { try seal("Hello", in: $0) })
        keys.update(nil)
        try database.read { db throws in
            #expect(try !opens(sealed, into: "text", in: db))
        }
    }

    @Test("Sealing needs a plain table and column name, and a UUID row ID")
    func invalidField() throws {
        let id = row.uuidString
        // The table, column and row ID arguments of atrium_seal.
        let fields: [(label: String, arguments: StatementArguments)] = [
            ("a table name with a space", ["sealed notes", "title", id]),
            ("a column name with SQL in it", ["sealedNotes", "title; DROP TABLE x", id]),
            ("a row ID that isn't a UUID", ["sealedNotes", "title", "row 1"]),
            ("a NULL row ID", ["sealedNotes", "title", nil]),
            ("a row ID as a blob", ["sealedNotes", "title", Data(id.utf8)]),
            ("a table name that's a number", [1, "title", id]),
        ]
        try database.read { db throws in
            for (label, arguments) in fields {
                #expect(throws: DatabaseError.self, "\(label)") {
                    try String.fetchOne(db, sql: "SELECT atrium_seal('Hi', ?, ?, ?)", arguments: arguments)
                }
            }
        }
    }

    // MARK: - Helpers

    /// Seals `value` in SQL for the field `sealedNotes.title` of `row`, or this test's row.
    private func seal(
        _ value: (any DatabaseValueConvertible)?, row: String? = nil, in db: Database
    ) throws -> String? {
        try String.fetchOne(
            db, sql: "SELECT atrium_seal(?, 'sealedNotes', 'title', ?)", arguments: [value, row ?? self.row.uuidString])
    }

    /// Opens `sealed` in SQL from the field `sealedNotes.title` of `row`, or this test's row.
    private func open(
        _ sealed: (any DatabaseValueConvertible)?, row: String? = nil, in db: Database
    ) throws -> DatabaseValue {
        try DatabaseValue.fetchOne(
            db, sql: "SELECT atrium_open(?, 'sealedNotes', 'title', ?)",
            arguments: [sealed, row ?? self.row.uuidString]
        ) ?? .null
    }

    private func opens(_ sealed: (any DatabaseValueConvertible)?, in db: Database) throws -> Bool {
        try Bool.fetchOne(
            db, sql: "SELECT atrium_opens(?, 'sealedNotes', 'title', ?)", arguments: [sealed, row.uuidString]) ?? false
    }

    /// Whether `sealed` opens, for the field `sealedNotes.title` of this test's row, to a value whose storage
    /// class `accepts` lists.
    private func opens(
        _ sealed: (any DatabaseValueConvertible)?, into accepts: (any DatabaseValueConvertible)?, in db: Database
    ) throws -> Bool {
        try Bool.fetchOne(
            db, sql: "SELECT atrium_opens(?, 'sealedNotes', 'title', ?, ?)",
            arguments: [sealed, row.uuidString, accepts]
        ) ?? false
    }
}
