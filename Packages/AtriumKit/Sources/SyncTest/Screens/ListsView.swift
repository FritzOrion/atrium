import DesignSystem
import Persistence
import SQLiteData
import SwiftUI

/// The lists that aren't in the trash. Opening one changes its name.
struct ListsView: View {
    let items: Items
    @FetchAll private var lists: [VisibleList]
    @State private var opened: Page?

    init(items: Items) {
        self.items = items
        _lists = FetchAll(VisibleList.order { ($0.title.collate(.nocase), $0.id) }, database: items.database)
    }

    var body: some View {
        List {
            Section {
                if lists.isEmpty {
                    Text("No lists yet. Add one with the + button.")
                        .modifier(Secondary())
                }
                ForEach(lists) { list in
                    NavigationLink(value: Page.item(.list(list.id))) {
                        ItemName(list.title, otherwise: "Untitled list")
                    }
                    .trashAction { items.attempt { try await $0.moveToTrash(.list(list.id)) } }
                }
            } footer: {
                Text("A list in the trash hides its notes, and brings them back with it.")
                    .modifier(Secondary())
            }
            .atriumRow()
        }
        .scrollContentBackground(.hidden)
        .atriumNavigationCanvas()
        .navigationTitle("Lists")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("New list", systemImage: "plus") {
                    let list = NoteList(id: UUID())
                    items.attempt {
                        try await $0.add(list)
                        opened = .item(.list(list.id))
                    }
                }
            }
        }
        .navigationDestination(item: $opened) { PageView(page: $0, items: items) }
    }
}
