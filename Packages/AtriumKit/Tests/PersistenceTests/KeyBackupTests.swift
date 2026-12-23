import Foundation
import GRDB
import Sealing
import Testing

@testable import Persistence

@Suite("The locked copy of the keys in the database")
struct KeyBackupTests {
    let database: any DatabaseWriter

    init() throws {
        database = try MirrorFixture().database
    }

    @Test("There's no copy until one is saved")
    func noneYet() throws {
        #expect(try database.read { try KeyBackup.read(from: $0) } == nil)
    }

    @Test("A saved copy reads back, and a new one replaces it in the same row")
    func saveAndReplace() throws {
        let code = RecoveryCode.generate()
        let first = KeyBackup(
            try LockedKeys.lock([.generate()], with: code), madeAt: Date(timeIntervalSince1970: 1_800_000_000))
        try database.write { try first.save(in: $0) }
        #expect(try database.read { try KeyBackup.read(from: $0) } == first)

        let second = KeyBackup(
            try LockedKeys.lock([.generate(), .generate()], with: code),
            madeAt: Date(timeIntervalSince1970: 1_800_000_500))
        try database.write { try second.save(in: $0) }
        #expect(try database.read { try KeyBackup.read(from: $0) } == second)
        #expect(try database.read { try Int.fetchOne($0, sql: #"SELECT count(*) FROM "keyBackup""#) } == 1)
    }

    @Test("Saving updates the row in place, so a sync would see an edit, never a delete")
    func upsert() throws {
        // `INSERT OR REPLACE` would delete the row and insert a new one, with a new rowid.
        let rowid = #"SELECT rowid FROM "keyBackup""#
        let first = KeyBackup(text: "hqr1.0123abcd.AAAA", madeAt: Date(timeIntervalSince1970: 1))
        try database.write { try first.save(in: $0) }
        let before = try database.read { try Int64.fetchOne($0, sql: rowid) }
        let second = KeyBackup(text: "hqr1.4567cdef.BBBB", madeAt: Date(timeIntervalSince1970: 2))
        try database.write { try second.save(in: $0) }
        #expect(try database.read { try Int64.fetchOne($0, sql: rowid) } == before)
        #expect(try database.read { try KeyBackup.read(from: $0) } == second)
    }

    @Test("A copy Atrium can't read still reads back, so Atrium can tell it's there")
    func unreadable() throws {
        let backup = KeyBackup(text: "hqr2.0123abcd.AAAA", madeAt: Date(timeIntervalSince1970: 1))
        try database.write { try backup.save(in: $0) }
        let read = try #require(try database.read { try KeyBackup.read(from: $0) })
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
            #expect(columns.map(\.name) == ["id", "lockedKeys", "madeAt"])
            #expect(columns.filter { $0.name != "id" }.allSatisfy { $0.isNotNull && $0.defaultValueSQL != nil })
        }
        #expect(UUID(uuidString: KeyBackup.rowID)?.uuidString.lowercased() == KeyBackup.rowID)
    }
}
