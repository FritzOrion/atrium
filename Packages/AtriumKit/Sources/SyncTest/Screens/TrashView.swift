import DesignSystem
import Persistence
import SQLiteData
import SwiftUI

/// What the owner moved to the trash, the latest first. It stays until they erase it.
struct TrashView: View {
    let items: Items
    @FetchAll private var lists: [TrashedList]
    @FetchAll private var notes: [Note]
    @State private var erasing: Entry?
    @Environment(\.atriumStyle) private var style

    init(items: Items) {
        self.items = items
        _lists = FetchAll(TrashedList.all, database: items.database)
        _notes = FetchAll(
            Note.where { $0.deletedAt.isNot(nil) }.order { ($0.deletedAt.desc(), $0.id) }, database: items.database)
    }

    var body: some View {
        List {
            if lists.isEmpty, notes.isEmpty {
                Text("The trash is empty.")
                    .modifier(Secondary())
                    .atriumRow()
            }
            section("Lists", lists.map(Entry.init))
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
                items.attempt { try await $0.erase(entry.item) }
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
        /// How many notes go with a list.
        var noteCount = 0

        init(_ note: Note) {
            (item, title) = (.note(note.id), note.title)
        }

        init(_ list: TrashedList) {
            (item, title, noteCount) = (.list(list.id), list.title, list.noteCount)
        }

        var id: SyncedItem { item }

        var contents: String? {
            switch noteCount {
            case 0: nil
            case 1: "With the note in it"
            default: "With the \(noteCount) notes in it"
            }
        }

        var question: String {
            let name = title.isEmpty ? (item.isNote ? "this note" : "this list") : "“\(title)”"
            return "Erase \(name)\(contents.map { " \($0.prefix(1).lowercased())\($0.dropFirst())" } ?? "") for good?"
        }
    }
}

/// A list in the trash, with how many notes are hidden with it.
@Selection
struct TrashedList: Identifiable, Equatable, Sendable {
    let id: UUID
    let title: String
    let noteCount: Int

    static var all: some Statement<TrashedList> & Sendable {
        NoteList
            .where { $0.deletedAt.isNot(nil) }
            .group(by: \.id)
            .leftJoin(Note.where { $0.deletedAt.is(nil) }) { $1.listID.eq($0.id) }
            .order { list, _ in (list.deletedAt.desc(), list.id) }
            .select { TrashedList.Columns(id: $0.id, title: $0.title, noteCount: $1.count()) }
    }
}
