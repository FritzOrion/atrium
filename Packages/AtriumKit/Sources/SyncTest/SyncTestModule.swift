import Core
import DesignSystem
import ModuleKit
import Persistence
import SwiftUI
import Sync

/// Made-up lists and notes, for trying sync by hand. It works as Phase 1's modules will: it lists from the tables' views, and
/// writes only the plaintext tables.
struct SyncTestModule: AtriumModule {
    nonisolated static let id: ModuleID = "sync-test"

    let database: SharedDatabase
    let sync: SyncModel
    let watch: ListWatch?

    var descriptor: ModuleDescriptor {
        ModuleDescriptor(
            id: Self.id,
            title: "Sync Test",
            systemImage: "arrow.triangle.2.circlepath",
            accent: .tasks,
            group: .main,
            order: 1,
            phonePlacement: .tab,
            summary: "Made-up lists and notes, for trying sync."
        )
    }

    func rootView(context: ModuleContext) -> AnyView {
        AnyView(SyncTestView(context: context, database: database, sync: sync, watch: watch))
    }
}

/// A screen of the module. A link opens one: `atrium://sync-test/trash`, or `atrium://sync-test/notes/<id>`.
enum Page: Hashable {
    case lists
    case trash
    case item(SyncedItem)

    init?(_ route: Route) {
        switch route.path.first {
        case "lists" where route.path.count == 1: self = .lists
        case "trash": self = .trash
        case .some(let table):
            guard [Note.tableName, NoteList.tableName].contains(table),
                let id = route.path.last.flatMap({ UUID(uuidString: $0) })
            else { return nil }
            self = .item(SyncedItem(table, id))
        case nil: return nil
        }
    }
}

/// Opens the database, then shows the notes.
private struct SyncTestView: View {
    let context: ModuleContext
    let database: SharedDatabase
    let sync: SyncModel
    let watch: ListWatch?
    @State private var items: Items?
    @State private var couldNotOpen = false

    var body: some View {
        Group {
            if let items {
                NotesView(items: items, sync: sync, request: context.request, watch: watch)
            } else if couldNotOpen {
                ContentUnavailableView(
                    "Couldn't open the notes", systemImage: "exclamationmark.triangle",
                    description: Text("Quit the app and open it again."))
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .navigationTitle("Sync Test")
        .task {
            do {
                items = Items(try await database.open())
            } catch {
                couldNotOpen = true
                Log.data.error("The made-up notes didn't open")
            }
        }
    }
}
