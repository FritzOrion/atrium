import Foundation
import GRDB
import SQLiteData
import Testing

@testable import Persistence

@Suite("Copying the database's log")
final class LogCopierTests {
    let folder: URL
    let file: URL

    init() throws {
        folder = FileManager.default.temporaryDirectory
            .appending(path: "LogCopierTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        file = folder.appending(path: "Atrium.sqlite")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: folder)
    }

    /// The size of what `save` writes. It takes more pages than a log has when it's long.
    private static let megabytes = 5

    private static var migrator: DatabaseMigrator {
        var migrator = DatabaseMigrator()
        migrator.registerMigration("Create things") { db in
            try db.execute(sql: #"CREATE TABLE "things" ("id" INTEGER PRIMARY KEY, "data" BLOB NOT NULL)"#)
        }
        return migrator
    }

    /// Opens the database at `file`, as the app does.
    private func open() throws -> any DatabaseWriter {
        try withDependencies {
            $0.context = .live
        } operation: {
            try AtriumDatabase.open(
                at: file, keys: SealingKeys(), migrator: Self.migrator, mirror: SealedMirror([]))
        }
    }

    /// Saves a new thing, or a new version of the thing with this `id`.
    private func save(_ id: Int, megabytes: Int = megabytes, in database: any DatabaseWriter) throws {
        try database.write { db in
            try db.execute(
                sql: #"INSERT OR REPLACE INTO "things" VALUES (?, randomblob(?))"#, arguments: [id, megabytes << 20])
        }
    }

    private func size(_ suffix: String = "") throws -> Int {
        let path = file.path(percentEncoded: false) + suffix
        return try FileManager.default.attributesOfItem(atPath: path)[.size] as? Int ?? 0
    }

    /// How many things the database file holds without its log, or `nil` while the log is being copied into it.
    private func thingsWithoutLog() throws -> Int? {
        let copy = folder.appending(path: "Copy-\(UUID().uuidString).sqlite")
        try FileManager.default.copyItem(at: file, to: copy)
        let database = try DatabaseQueue(path: copy.path(percentEncoded: false))
        return try? database.read { db in
            guard try String.fetchOne(db, sql: "PRAGMA integrity_check") == "ok" else { return nil }
            return try Int.fetchOne(db, sql: #"SELECT count(*) FROM "things""#)
        }
    }

    /// The database's files that are open in this process.
    private func openFiles() throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: "/dev/fd").compactMap(Int32.init).compactMap { descriptor in
            var path = [CChar](repeating: 0, count: Int(MAXPATHLEN))
            guard fcntl(descriptor, F_GETPATH, &path) == 0 else { return nil }
            let name = String(decoding: path.prefix { $0 != 0 }.map(UInt8.init(bitPattern:)), as: UTF8.self)
            return name.contains(folder.lastPathComponent) ? name : nil
        }
    }

    private func waitUntil(_ condition: () throws -> Bool) async throws -> Bool {
        let deadline = ContinuousClock.now + .seconds(20)
        while try !condition() {
            guard ContinuousClock.now < deadline else { return false }
            try await Task.sleep(for: .milliseconds(5))
        }
        return true
    }

    @Test("A save doesn't wait for the log to be copied, and it's copied without another save")
    func copiesInTheBackground() async throws {
        let database = try open()
        // The background can win a race against this test, but not every time.
        var returnedFirst = false
        for id in 1...20 where !returnedFirst {
            try save(id, in: database)
            returnedFirst = try size() < id * Self.megabytes << 20
            #expect(try await waitUntil { try size() >= id * Self.megabytes << 20 })
            #expect(try await waitUntil { try thingsWithoutLog() == id })
        }
        #expect(returnedFirst)
    }

    @Test("The log starts again after a copy, so it stays short however much is saved")
    func startsAgain() async throws {
        let database = try open()
        for id in 1...10 {
            try save(id, in: database)
            // A small save after the copy starts the log again.
            #expect(
                try await waitUntil {
                    try save(0, megabytes: 0, in: database)
                    return try size("-wal") < 1 << 20
                })
        }
        #expect(try await database.read { try Int.fetchOne($0, sql: #"SELECT count(*) FROM "things""#) } == 11)
    }

    @Test("Saves work while a reader holds the log, which is copied once the reader is done")
    func waitsForReaders() async throws {
        let database = try #require(try open() as? DatabasePool)
        try save(1, in: database)
        var reader: DatabaseSnapshot? = try database.makeSnapshot()
        for id in 2...4 { try save(id, in: database) }

        #expect(try await reader?.read { try Int.fetchOne($0, sql: #"SELECT count(*) FROM "things""#) } == 1)
        #expect(try await database.read { try Int.fetchOne($0, sql: #"SELECT count(*) FROM "things""#) } == 4)
        #expect(try size("-wal") >= 3 * Self.megabytes << 20)

        reader = nil
        #expect(
            try await waitUntil {
                try save(0, megabytes: 0, in: database)
                return try size("-wal") < 1 << 20
            })
    }

    @Test("If the background can't copy the log, saves still work and the log stays bounded")
    func boundsTheLog() throws {
        // This copier has the wrong file, so it never copies this database's log.
        let database = try DatabasePool(path: file.path(percentEncoded: false))
        try Self.migrator.migrate(database)
        try database.writeWithoutTransaction { db in
            try LogCopier.install(in: db, path: folder.appending(path: "Other.sqlite").path(percentEncoded: false))
        }
        var longest = 0
        for id in 1...40 {
            try save(id % 4, in: database)
            longest = max(longest, try size("-wal"))
        }
        #expect(longest < 80 << 20)
        #expect(try database.read { try Int.fetchOne($0, sql: #"SELECT count(*) FROM "things""#) } == 4)
    }

    @Test("Closing the database copies the whole log, even with a copy under way, and leaves none of its files open")
    func closes() throws {
        var saved = 0
        for _ in 0..<5 {
            let database = try open()
            // Its connection for reading stays open, which keeps SQLite from copying the log as the database closes.
            #expect(try database.read { try Int.fetchOne($0, sql: #"SELECT count(*) FROM "things""#) } == saved)
            // The first save has the log copied. The second is too small to.
            try save(saved + 1, in: database)
            try save(saved + 2, megabytes: 0, in: database)
            saved += 2
            try database.close()

            #expect(try openFiles() == [])
            #expect(try thingsWithoutLog() == saved)
        }

        for suffix in ["", "-wal", "-shm"] {
            try? FileManager.default.removeItem(atPath: file.path(percentEncoded: false) + suffix)
        }
        #expect(try open().read { try Int.fetchOne($0, sql: #"SELECT count(*) FROM "things""#) } == 0)
    }

    @Test("A database that nothing uses anymore closes by itself, with its log copied")
    func closesByItself() throws {
        do {
            let database = try open()
            try save(1, in: database)
            #expect(try openFiles() != [])
        }
        #expect(try openFiles() == [])
        #expect(try thingsWithoutLog() == 1)
    }
}
