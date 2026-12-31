import DesignSystem
import Persistence
import SQLiteData
import SwiftUI

/// What the owner moved to the trash, the latest first. It stays until they erase it.
struct TrashView: View {
    let items: Items
    @FetchAll private var lists: [NoteList]
    @FetchAll private var notes: [Note]
    @FetchAll private var hiddenNotes: [HiddenNote]
    @State private var erasing: Entry?
    @Environment(\.atriumStyle) private var style

    init(items: Items) {
        self.items = items
        _lists = FetchAll(
            NoteList.where { $0.deletedAt.isNot(nil) }.order { ($0.deletedAt.desc(), $0.id) }, database: items.database)
        _notes = FetchAll(
            Note.where { $0.deletedAt.isNot(nil) }.order { ($0.deletedAt.desc(), $0.id) }, database: items.database)
        _hiddenNotes = FetchAll(HiddenNote.all, database: items.database)
    }

    var body: some View {
        let inside = Dictionary(grouping: hiddenNotes, by: \.listID)
        List {
            if lists.isEmpty, notes.isEmpty {
                Text("The trash is empty.")
                    .modifier(Secondary())
                    .atriumRow()
            }
            section("Lists", lists.map { Entry($0, with: inside[$0.id] ?? []) })
            section("Notes", notes.map(Entry.init))
        }
        .scrollContentBackground(.hidden)
        .atriumNavigationCanvas()
        .navigationTitle("Trash")
        .confirmationDialog(
            erasing?.question ?? "",
            isPresented: Binding {
                erasing != nil
            } set: {
                if !$0 { erasing = nil }
            },
            titleVisibility: .visible, presenting: erasing
        ) { entry in
            Button("Erase", role: .destructive) {
                items.attempt { try await $0.erase([entry.item] + entry.inside.map { .note($0.id) }) }
            }
        } message: { _ in
            Text("It goes from all your devices, and you can't get it back.")
        }
    }

    @ViewBuilder private func section(_ title: String, _ entries: [Entry]) -> some View {
        if !entries.isEmpty {
            Section(title) {
                ForEach(entries) { entry in
                    VStack(alignment: .leading, spacing: style.theme.spacing.xxSmall) {
                        ItemName(entry.title, otherwise: entry.item.isNote ? "Untitled note" : "Untitled list")
                        if let contents = entry.contents {
                            Text(contents)
                                .modifier(Secondary())
                        }
                        FlowStack(spacing: style.theme.spacing.small) {
                            Button("Put back") {
                                items.attempt { try await $0.putBack(entry.item) }
                            }
                            Button("Erase…") { erasing = entry }
                        }
                        .buttonStyle(.atriumMini())
                    }
                }
            }
            .atriumRow()
        }
    }

    /// A row of the trash.
    struct Entry: Identifiable, Equatable {
        let item: SyncedItem
        let title: String
        /// The notes that are hidden with a list.
        var inside: [HiddenNote] = []

        init(_ note: Note) {
            (item, title) = (.note(note.id), note.title)
        }

        init(_ list: NoteList, with inside: [HiddenNote]) {
            (item, title, self.inside) = (.list(list.id), list.title, inside)
        }

        var id: SyncedItem { item }

        /// The name of every note inside. One may come from a device that hadn't heard yet that the list was in the trash.
        var contents: String? {
            guard !inside.isEmpty else { return nil }
            return "With "
                + inside.map { $0.title.isEmpty ? "Untitled note" : "“\($0.title)”" }.formatted(.list(type: .and))
        }

        var question: String {
            let name = title.isEmpty ? (item.isNote ? "this note" : "this list") : "“\(title)”"
            let contents =
                switch inside.count {
                case 0: ""
                case 1: " with the note in it"
                default: " with the \(inside.count) notes in it"
                }
            return "Erase \(name)\(contents) for good?"
        }
    }
}

/// A note that's hidden with its list.
@Selection
struct HiddenNote: Identifiable, Equatable, Sendable {
    let id: UUID
    let listID: UUID
    let title: String

    static var all: some Statement<HiddenNote> & Sendable {
        Note
            .where { $0.deletedAt.is(nil) }
            .join(NoteList.where { $0.deletedAt.isNot(nil) }) { $0.listID.eq($1.id) }
            .order { note, _ in (note.title, note.id) }
            .select { HiddenNote.Columns(id: $0.id, listID: $1.id, title: $0.title) }
    }
}
