import Core
import Foundation
import GRDB
import Observation
import Persistence
import SQLiteData

/// An open editor of a note or a list. It saves as the owner types (`Draft`), and follows the item as other devices change
/// it.
///
/// Every look at the database is one transaction, and one look follows another, so the editor never goes back to something
/// older than it has shown.
@Observable
@MainActor
final class ItemEditor {
    /// What the editor shows, or `nil` until it has read the item.
    private(set) var draft: Draft?
    /// Whether the item was gone when the editor opened.
    private(set) var isMissing = false
    /// Whether what was typed last isn't saved.
    private(set) var couldNotSave = false

    private let first: SyncedItem
    @ObservationIgnored private let database: any DatabaseWriter
    @ObservationIgnored private var looking: Task<Void, Never>?
    @ObservationIgnored private var shouldLookAgain = false

    /// Making an editor has no side effects. `look()` reads the item.
    init(_ item: SyncedItem, in database: any DatabaseWriter) {
        first = item
        self.database = database
    }

    /// The item it edits. It's another one once what was typed has moved to a copy.
    var item: SyncedItem { draft?.item ?? first }

    /// - Parameter drawn: What the text field was last told to show (`EditedText.type(_:over:)`).
    func type(_ text: String, in column: TextColumn, over drawn: String) {
        guard var draft else { return }
        draft.type(text, in: column, over: drawn)
        guard draft != self.draft else { return }
        self.draft = draft
        startLooking()
    }

    /// Looks whenever the item changes, until its task is cancelled.
    func follow() async {
        let changes = ValueObservation.tracking { [item] db in try Draft(of: item, in: db) }.values(in: database)
        do {
            for try await _ in changes { await look() }
        } catch {
            Log.data.error("The editor can't see changes to its item")
        }
    }

    /// Saves what was typed and reads what the item holds.
    func look() async {
        startLooking()
        await looking?.value
    }

    /// The looks have a task of their own, so that closing the editor doesn't stop a save.
    private func startLooking() {
        shouldLookAgain = true
        guard looking == nil else { return }
        looking = Task {
            while shouldLookAgain {
                shouldLookAgain = false
                await lookOnce()
            }
            looking = nil
        }
    }

    private func lookOnce() async {
        do {
            guard let before = draft else {
                draft = try await database.read { [item] db in try Draft(of: item, in: db) }
                isMissing = draft == nil
                return
            }
            // Without anything to save, it only reads, so a change that arrives never waits for an editor.
            let result =
                before.isChanged
                ? try await database.write { db in try before.look(in: db) }
                : try await database.read { db in try before.look(in: db) }
            draft?.take(result, since: before)
            couldNotSave = false
        } catch {
            couldNotSave = true
            Log.data.error("The editor couldn't save")
        }
    }
}
