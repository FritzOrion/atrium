import DesignSystem
import ModuleKit
import Persistence
import SQLiteData
import SwiftUI
import Sync

/// The notes that aren't in the trash, with the ways to the lists and the trash.
struct NotesView: View {
    let items: Items
    let sync: SyncModel
    let request: RouteRequest?
    let watch: ListWatch?
    @FetchAll private var notes: [NoteRow]
    @FetchAll private var lists: [VisibleList]
    @State private var opened: Page?

    init(items: Items, sync: SyncModel, request: RouteRequest?, watch: ListWatch?) {
        self.items = items
        self.sync = sync
        self.request = request
        self.watch = watch
        _notes = FetchAll(NoteRow.all, database: items.database)
        _lists = FetchAll(VisibleList.all, database: items.database)
    }

    var body: some View {
        let names = Dictionary(lists.map { ($0.id, $0.title) }, uniquingKeysWith: { first, _ in first })
        List {
            Section {
                LabeledContent("Sync") { SyncStatusLabel(model: sync) }
                NavigationLink(value: Page.lists) { Label("Lists", systemImage: "list.bullet") }
                NavigationLink(value: Page.trash) { Label("Trash", systemImage: "trash") }
            }
            .atriumRow()
            Section("Notes") {
                if notes.isEmpty {
                    Text("No notes yet. Add one with the + button.")
                        .modifier(Secondary())
                }
                ForEach(notes) { note in
                    NavigationLink(value: Page.item(.note(note.id))) {
                        NoteLabel(note: note, list: note.listID.flatMap { names[$0] })
                    }
                    .trashAction { items.attempt { try await $0.moveToTrash(.note(note.id)) } }
                    .onAppear { watch?.drew() }
                }
            }
            .atriumRow()
        }
        .scrollContentBackground(.hidden)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("New note", systemImage: "plus") {
                    let note = Note(id: UUID())
                    items.attempt {
                        try await $0.add(note)
                        opened = .item(.note(note.id))
                    }
                }
            }
        }
        .navigationDestination(for: Page.self) { PageView(page: $0, items: items) }
        .navigationDestination(item: $opened) { PageView(page: $0, items: items) }
        // Each link opens once.
        .task(id: request?.id) {
            if let page = request.flatMap({ Page($0.route) }) { opened = page }
        }
        .onChange(of: notes.count, initial: true) { _, count in watch?.showed(count) }
        .onAppear { watch?.isListShown = true }
        .onDisappear { watch?.isListShown = false }
    }
}

/// What a row shows of a note.
@Selection
struct NoteRow: Identifiable, Equatable, Sendable {
    let id: UUID
    let listID: UUID?
    let title: String
    /// How the text starts.
    let start: String

    /// The notes by title. The ones without a title, such as a new one, come first.
    static var all: some Statement<NoteRow> & Sendable {
        VisibleNote
            .order { ($0.title.collate(.nocase), $0.id) }
            .select {
                NoteRow.Columns(id: $0.id, listID: $0.listID, title: $0.title, start: $0.body.substr(1, 80))
            }
    }
}

private struct NoteLabel: View {
    let note: NoteRow
    let list: String?
    @Environment(\.atriumStyle) private var style

    var body: some View {
        VStack(alignment: .leading, spacing: style.theme.spacing.xxSmall) {
            ItemName(note.title, otherwise: "Untitled note")
            // One line of text, so every row is as high as the next.
            Text([list, note.start.replacing("\n", with: " ")].compactMap(\.self).joined(separator: " · "))
                .modifier(Secondary())
                .lineLimit(1)
        }
    }
}

/// The screen a link or a row opens.
struct PageView: View {
    let page: Page
    let items: Items

    var body: some View {
        switch page {
        case .lists: ListsView(items: items)
        case .trash: TrashView(items: items)
        case .item(let item): EditorView(item, items: items)
        }
    }
}
