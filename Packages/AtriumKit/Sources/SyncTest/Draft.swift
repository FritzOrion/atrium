import Foundation
import GRDB
import Persistence
import SQLiteData

/// The columns the owner writes in.
enum TextColumn: String, Sendable {
    case title, body
}

/// A text in an open editor.
struct EditedText: Equatable, Sendable {
    /// What the text field shows.
    private(set) var shown: String
    /// What the item held when `shown` last came from it or was saved to it. Whoever edits it has seen this, and nothing
    /// newer.
    private(set) var seen: String

    init(_ stored: String) {
        shown = stored
        seen = stored
    }

    /// Whether there's something to save.
    var isChanged: Bool { shown != seen }

    /// The text field says that it holds `text`.
    ///
    /// - Parameter drawn: What the field was last told to show. A field repeats that when it gets the keyboard, which isn't
    ///   typing, and a newer text may have arrived since.
    mutating func type(_ text: String, over drawn: String) {
        guard isChanged || text != drawn else { return }
        shown = text
    }

    /// The item holds `stored`, after a look that began when the field showed `before`.
    mutating func take(_ stored: String, since before: String) {
        // What was typed during the look stays, and is saved by the next one. It was typed over `before`, so a text that
        // came from another device meanwhile still counts as unseen.
        if shown == before { shown = stored }
        if shown == stored || stored == before { seen = stored }
    }
}

/// What an open editor holds of a note or a list.
///
/// Another device can change, trash or erase the item while the editor is open. So a save writes a text only if it was
/// changed here, and only over the text that whoever changed it had seen. Nothing typed is lost, here or there.
struct Draft: Equatable, Sendable {
    private(set) var item: SyncedItem
    private(set) var texts: [TextColumn: EditedText]
    private(set) var listID: UUID?
    private(set) var place = Place.here
    /// Whether what was typed here moved to an item of its own, because another device had changed the same text.
    private(set) var isCopy = false

    enum Place: Equatable, Sendable {
        case here
        /// In the trash, or in a list that is.
        case trash
        case erased
    }

    /// Whether there's something to save.
    var isChanged: Bool { texts.values.contains(where: \.isChanged) }

    /// What to do about what was typed, by what the item holds now.
    enum Step: Equatable {
        /// Write these texts, which may be none.
        case write([TextColumn])
        /// Another device changed the same text, and nobody here has seen it yet. It stays, and what was typed here goes to
        /// an item of its own.
        case copy
        /// Another device erased the item. It comes back with what was typed, as it does if the edit is older than the news
        /// of the erase (`Receiving.swift`).
        case bringBack
    }

    /// - Parameter stored: What the item holds, or `nil` if it was erased.
    func step(over stored: [TextColumn: String]?) -> Step {
        guard let stored else { return isChanged ? .bringBack : .write([]) }
        let toWrite = texts.filter { $0.value.isChanged && $0.value.shown != stored[$0.key] }
        guard toWrite.allSatisfy({ $0.value.seen == stored[$0.key] }) else { return .copy }
        return .write(toWrite.keys.sorted { $0.rawValue < $1.rawValue })
    }

    mutating func type(_ text: String, in column: TextColumn, over drawn: String) {
        texts[column]?.type(text, over: drawn)
    }

    /// Takes what a look that began with `before` came to. What was typed during the look stays.
    mutating func take(_ result: Draft, since before: Draft) {
        for (column, text) in result.texts {
            texts[column]?.take(text.shown, since: before.texts[column]?.shown ?? "")
        }
        (item, listID, place, isCopy) = (result.item, result.listID, result.place, result.isCopy)
    }
}

extension Draft {
    /// Opens an item, or gives `nil` if it isn't there.
    init?(of item: SyncedItem, in db: Database) throws {
        guard let stored = try StoredItem(item, in: db) else { return nil }
        self.init(
            item: item, texts: stored.texts.mapValues(EditedText.init), listID: stored.listID,
            place: stored.isVisible ? .here : .trash)
    }

    /// Saves what was typed, and gives what the editor shows from then on.
    func look(in db: Database) throws -> Draft {
        let stored = try StoredItem(item, in: db)
        var result = self
        switch step(over: stored?.texts) {
        case .write(let columns):
            guard stored != nil else {
                result.place = .erased
                return result
            }
            for column in columns {
                let (table, name) = (item.table.quotedDatabaseIdentifier, column.rawValue.quotedDatabaseIdentifier)
                try db.execute(
                    sql: "UPDATE \(table) SET \(name) = ? WHERE id = ?",
                    arguments: [texts[column]?.shown, item.id.uuidString.lowercased()])
            }
        case .copy:
            result.item = SyncedItem(item.table, UUID())
            result.isCopy = true
            try result.insert(in: db)
        case .bringBack:
            try result.insert(in: db)
        }
        guard let now = try StoredItem(result.item, in: db) else {
            throw DatabaseError(message: "What was typed wasn't saved")
        }
        result.texts = now.texts.mapValues(EditedText.init)
        result.listID = now.listID
        result.place = now.isVisible ? .here : .trash
        return result
    }

    /// Saves the whole draft as a new item, or as one that was erased. Its list may be gone.
    private func insert(in db: Database) throws {
        let title = texts[.title]?.shown ?? ""
        if item.isNote {
            let list = try listID.flatMap { try NoteList.find($0).fetchOne(db) }
            try Note.insert { Note(id: item.id, listID: list?.id, title: title, body: texts[.body]?.shown ?? "") }
                .execute(db)
        } else {
            try NoteList.insert { NoteList(id: item.id, title: title) }.execute(db)
        }
    }
}

/// What the database holds of a note or a list.
private struct StoredItem {
    let texts: [TextColumn: String]
    let listID: UUID?
    let isVisible: Bool

    init?(_ item: SyncedItem, in db: Database) throws {
        if item.isNote {
            guard let note = try Note.find(item.id).fetchOne(db) else { return nil }
            texts = [.title: note.title, .body: note.body]
            listID = note.listID
            isVisible = try VisibleNote.where { $0.id.eq(item.id) }.fetchCount(db) > 0
        } else {
            guard let list = try NoteList.find(item.id).fetchOne(db) else { return nil }
            texts = [.title: list.title]
            listID = nil
            isVisible = list.deletedAt == nil
        }
    }
}
