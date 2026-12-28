import Foundation
import Persistence

/// What the script asks of a copy, as JSON: `{"trash":{"item":{"table":"notes","id":"…"}}}`.
enum Command: Decodable {
    case addList(id: UUID, title: String)
    case addNote(id: UUID, list: UUID?, title: String, text: String)
    /// Made-up notes, all in one save.
    case addNotes(count: Int)
    /// Opens the editor, writes over a text, and closes it.
    case type(item: Item, column: TextColumn, text: String)
    case trash(item: Item)
    case putBack(item: Item)
    case erase(item: Item)
    /// Brings the Mac copy in front of other apps. An iPhone or iPad shows only one.
    case comeToFront
    /// Asks for a `Report`.
    case look
    /// Blocks the main thread for this long, and says what the meter made of it.
    case calibrate(milliseconds: Int)
    /// Measures the main thread until the list shows this many notes, for so many seconds at most.
    case measure(rows: Int, seconds: Int)

    struct Item: Decodable {
        let table: String
        let id: UUID

        var synced: SyncedItem { SyncedItem(table, id) }
    }
}

extension TextColumn: Decodable {}

struct Answer: Encodable {
    var error: String?
    var report: Report?
    var waits: MainThreadMeter.Waits?
    var list: ListReport?
}

struct DriverError: Error {
    let message: String
}

/// What a copy holds, to compare with the others.
struct Report: Encodable {
    let items: [Item]
    /// How many items have changes to send, and how many wait to be opened.
    let unsent: Int
    let waiting: Int
    /// The kept texts, or `nil` before the copy has read them.
    let kept: [String]?
    let status: String
    /// How many syncs couldn't reach the service since the copy started.
    let failedConnections: Int
    let isInFront: Bool
    /// How often another app has come in front of this one.
    let timesBehind: Int

    struct Item: Encodable {
        let table: String
        let id: UUID
        let list: UUID?
        let title: String
        let text: String
        let trashed: String?
        let isVisible: Bool
    }
}

/// What the list of notes showed during a measurement.
struct ListReport: Encodable {
    let wasOnScreen: Bool
    /// How many notes it showed, before and after each update.
    let counts: [Int]
    let rowsDrawn: Int
}
