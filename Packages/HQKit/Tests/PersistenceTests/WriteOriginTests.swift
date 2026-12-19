import GRDB
import Testing

@testable import Persistence

@Suite("Where a write comes from")
struct WriteOriginTests {
    let database: DatabaseQueue

    init() throws {
        database = try DatabaseQueue(configuration: HQDatabase.configuration(keys: SealingKeys()))
    }

    @Test("A write is the owner's own, unless SQLiteData is syncing or HQ is reopening rows")
    func ownerByDefault() throws {
        try database.read { db throws in
            #expect(try Bool.fetchOne(db, sql: "SELECT hq_is_syncing()") == false)
            #expect(try Bool.fetchOne(db, sql: "SELECT hq_is_reopening()") == false)
        }
    }

    @Test("HQ marks its own reopening of rows, and only while it lasts")
    func reopening() throws {
        try database.read { db throws in
            try WriteOrigin.$isReopening.withValue(true) { () throws in
                #expect(try Bool.fetchOne(db, sql: "SELECT hq_is_reopening()") == true)
                #expect(try Bool.fetchOne(db, sql: "SELECT hq_is_syncing()") == false)
            }
            #expect(try Bool.fetchOne(db, sql: "SELECT hq_is_reopening()") == false)
        }
    }
}
