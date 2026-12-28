import Core
import GRDB
import SQLite3
import Synchronization

/// Copies SQLite's log back into the database file in the background, so that saving a note doesn't wait for it.
///
/// SQLite adds each save to the end of a log, the `-wal` file beside the database. Once all of the log is in the database
/// file, the next save starts it again from the top. By default the save that makes the log long also copies it, which
/// made about 1 save in 60 over ten times slower.
///
/// SQLite lets a copy and saves go on side by side, but the log starts again only if no save came during the copy. So
/// while the log is long, each save has it copied again, and a pause of a few milliseconds is enough. If none comes, or
/// if copying in the background keeps failing, a save copies the log once it's too long, as SQLite would.
final class LogCopier: Sendable {
    /// From how many pages the log is long. A page is 4 KB, and this is SQLite's own default.
    private static let longLog: CInt = 1_000
    /// From how many pages a save copies the log itself: 64 MB. A lower limit would slow down more saves.
    private static let tooLongLog: CInt = 16_000

    /// A connection that can copy the log but not write rows.
    private let connection: DatabaseQueue
    /// Whether the background is copying the log.
    private let isCopying = Atomic(false)

    /// Takes over copying the log from SQLite, until `writer` closes.
    ///
    /// - Parameters:
    ///   - writer: The one connection that writes to the database.
    ///   - path: The database file.
    static func install(in writer: Database, path: String) throws {
        // Before 3.51.3, a copy and a save on two connections could corrupt the database, though very rarely
        // (https://www.sqlite.org/wal.html#the_wal_reset_bug). There, SQLite goes on copying the log itself.
        guard sqlite3_libversion_number() >= 3_051_003 else { return }

        let copier = Unmanaged.passRetained(try LogCopier(path: path)).toOpaque()
        // The connection keeps the copier, and calls this when it closes.
        let result = sqlite3_set_clientdata(writer.sqliteConnection, "Atrium.LogCopier", copier) { copier in
            guard let copier else { return }
            Unmanaged<LogCopier>.fromOpaque(copier).takeRetainedValue().finish()
        }
        guard result == SQLITE_OK else { throw DatabaseError(resultCode: ResultCode(rawValue: result)) }

        // SQLite calls this after each save. It replaces SQLite's own copying, which is a hook too.
        sqlite3_wal_hook(
            writer.sqliteConnection,
            { copier, writer, _, logLength in
                if logLength >= LogCopier.tooLongLog {
                    // If it fails, the next save tries again.
                    sqlite3_wal_checkpoint_v2(writer, "main", SQLITE_CHECKPOINT_PASSIVE, nil, nil)
                } else if let copier, logLength >= LogCopier.longLog {
                    Unmanaged<LogCopier>.fromOpaque(copier).takeUnretainedValue().copyInBackground()
                }
                // The save is done. Anything else would make it report an error.
                return SQLITE_OK
            },
            copier)
    }

    private init(path: String) throws {
        var configuration = Configuration()
        configuration.label = "Atrium.LogCopier"
        configuration.prepareDatabase { try $0.execute(sql: "PRAGMA query_only = 1") }
        connection = try DatabaseQueue(path: path, configuration: configuration)
    }

    private func copyInBackground() {
        guard !isCopying.exchange(true, ordering: .relaxed) else { return }
        connection.asyncWriteWithoutTransaction { [self] db in
            copy(db)
            isCopying.store(false, ordering: .relaxed)
        }
    }

    private func copy(_ db: Database) {
        do {
            try db.checkpoint(.passive)
        } catch {
            Log.data.error("Copying the database's log failed: \(String(describing: error))")
        }
    }

    /// Copies what's left, and closes the connection. It waits for a copy under way, so once the database is closed,
    /// nothing uses its files and they can be deleted.
    private func finish() {
        connection.writeWithoutTransaction(copy)
        try? connection.close()
    }
}
