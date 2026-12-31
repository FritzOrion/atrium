import Foundation
import GRDB
import Sealing
import Testing

@testable import Persistence

@Suite("The locked copies of the keys in the database")
struct KeyBackupTests {
    let database: any DatabaseWriter

    init() throws {
        database = try MirrorFixture().database
    }

    private func saved() throws -> KeyCopies {
        try database.read(KeyCopies.read)
    }

    @Test("There's none until one is saved")
    func noneYet() throws {
        #expect(try saved().all == [])
    }

    @Test("Saved copies read back with everything about them, the latest first, in place of those before")
    func saveAndReplace() throws {
        let first = KeyCopiesTests.mine
        try database.write(KeyCopies([first]).save)
        #expect(try saved().all == [first])

        let copies = KeyCopies([KeyCopiesTests.next, KeyCopiesTests.other, KeyCopiesTests.newer])
        #expect(copies.all == [KeyCopiesTests.other, KeyCopiesTests.next, KeyCopiesTests.newer])
        for _ in 1...2 { try database.write(copies.save) }
        #expect(try saved() == copies)
        #expect(try saved().all.map(\.replaces) == [[], [first.id], []])
    }

    @Test("Its date is a whole millisecond, also if the database holds a fraction from before copies were signed")
    func wholeMilliseconds() throws {
        let text = "hqr1.0123abcd.AAAA"
        for (seconds, milliseconds) in [
            (1_800_000_000.123_4, 1_800_000_000_123), (1_800_000_000.123_6, 1_800_000_000_124), (-5, 0),
            (1e11, 9_999_999_999_999),
        ] {
            try database.write { db in
                try db.execute(
                    sql: #"INSERT OR REPLACE INTO "keyBackup" ("id", "lockedKeys", "madeAt") VALUES ('b0c0', ?, ?)"#,
                    arguments: [text, seconds])
            }
            let read = try #require(try saved().all.first)
            #expect(read.milliseconds == milliseconds)
            // Every way there gives the same number: the date, another save, and the edit time that's signed.
            #expect(KeyBackup(text: text, madeAt: read.madeAt) == read)
            try database.write(KeyCopies([read]).save)
            #expect(try saved().all == [read])
            #expect(read.time.date == read.madeAt)
            try database.write { try KeyCopies([]).save(in: $0) }
        }
    }

    @Test("A copy Atrium can't read still reads back, so Atrium can tell it's there")
    func unreadable() throws {
        try database.write(KeyCopies([KeyBackup(text: "hqr2.0123abcd.AAAA", milliseconds: 1)]).save)
        let read = try #require(try saved().all.first)
        #expect(read.lockedKeys == .failure(.unsupportedVersion("hqr2")))
    }

    @Test("Its table follows the rules for tables that sync")
    func schema() throws {
        try database.read { db in
            let isStrict = try Bool.fetchOne(db, sql: #"SELECT "strict" FROM pragma_table_list('keyBackup')"#)
            #expect(isStrict == true)
            #expect(try db.primaryKey("keyBackup").columns == ["id"])
            #expect(try db.indexes(on: "keyBackup").allSatisfy { !$0.isUnique || $0.origin == .primaryKeyConstraint })
            let columns = try db.columns(in: "keyBackup")
            #expect(columns.map(\.name) == ["id", "lockedKeys", "madeAt", "replaces"])
            #expect(columns.filter { $0.name != "id" }.allSatisfy { $0.isNotNull && $0.defaultValueSQL != nil })
        }
    }
}
