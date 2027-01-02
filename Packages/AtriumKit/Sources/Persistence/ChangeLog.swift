import Foundation
import GRDB
import Sealing

/// Atrium's record of when each synced field was last edited, what that edit replaced on screen, and whether it was sent
/// (ADR 0024). Atrium's sync engine sends what it says is unsent (`Sending.swift`).
///
/// The triggers record the owner's edits as they seal them (`MirroredTable+SQL.swift`), so no edit is saved without its
/// record:
/// - **An edit** writes a row in `versions` for each field it changed.
/// - **An erase** writes its time, and the edits its author had seen, in `SealedMirror.erasedRows`. The item's rows in
///   `versions` go.
///
/// They record nothing for a change from another device. The engine writes the times that came with it
/// (`Receiving.swift`).
///
/// Empty text means "no edit time" throughout, as it does to the sync service (`server/sync/README.md`).
enum ChangeLog {
    /// The table with the last edit of each field, by sealed table, ID and column:
    /// - `time` is the edit's time (`EditTime`).
    /// - `base` is the time of what an unsent edit replaced on screen, or of the erase it undoes.
    /// - `state` is a `State`.
    ///
    /// To find what to send, ask for `"state" <> 0`, word for word. SQLite uses the index of unsent edits only then.
    static let versions = "versions"

    /// Whether the sync service has an edit or an erase.
    enum State: Int {
        /// The sync service has it.
        case sent = 0
        /// The owner made it here, and it hasn't been sent.
        case unsent = 1
        /// It was sent once, and is to be offered again: the service went back in time or holds something older, or the
        /// item was erased and must come back whole. If it's to undo an erase, `base` is that erase's time.
        case offeredAgain = 2
    }

    /// Records that an item is back from the trash because something it belongs to is. It takes the name of the item's sealed
    /// table, and its ID. Like any edit, it's later than the last one, and names what it replaced on screen.
    static let putBackWithParent = """
        INSERT INTO \(versions) ("tableName", "id", "columnName", "time", "base", "state")
        VALUES (?, ?, '\(SyncedTable.deletedAt)', atrium_edit_time(''), '', \(State.unsent.rawValue))
        ON CONFLICT DO UPDATE SET
        "time" = atrium_edit_time("time"),
        "base" = CASE WHEN "state" = \(State.unsent.rawValue) THEN "base" ELSE "time" END,
        "state" = \(State.unsent.rawValue)
        """

    /// The device's clock, which tests set.
    @TaskLocal static var clock: @Sendable () -> Date = { Date() }

    /// Adds the SQL function `atrium_edit_time(replaced)`, which gives the time of a change made now. It's later than
    /// `replaced`, the time of what the change replaces, or empty text for nothing.
    ///
    /// It fails if `replaced` is anything else, or if no time comes after it. The save then fails too, because a change
    /// with a wrong time could lose to an older one.
    ///
    /// - Parameter random: Draws the random digits of each time (`EditTime`).
    static func install(in db: Database, random: @escaping @Sendable () -> UInt64 = { .random(in: 0 ... .max) }) {
        db.add(
            function: DatabaseFunction("atrium_edit_time", argumentCount: 1, pure: false) { arguments in
                guard case .string(let text) = arguments[0].storage else {
                    throw DatabaseError(message: "An edit time must be text")
                }
                let replaced = EditTime(parsing: text)
                guard replaced != nil || text.isEmpty else {
                    throw DatabaseError(message: "The time of the last edit isn't an edit time")
                }
                // What Atrium does by itself (`givingWay`) has the lowest digits. On a clock that's behind, the owner's own edit
                // can also come right after what it replaces.
                let now = clock()
                let digits = now == SealedMirror.workedOutDate ? 0 : random()
                guard let time = EditTime(now: now, random: digits, replacing: replaced) else {
                    throw DatabaseError(message: "No edit time comes after the last edit's")
                }
                return time.text
            }
        )
    }
}
