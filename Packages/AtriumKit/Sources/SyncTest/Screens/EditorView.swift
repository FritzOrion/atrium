import DesignSystem
import Persistence
import SQLiteData
import SwiftUI

/// An open note or list. It saves as the owner types, and shows what other devices change meanwhile.
struct EditorView: View {
    private let items: Items
    @State private var editor: ItemEditor

    init(_ item: SyncedItem, items: Items) {
        self.items = items
        editor = ItemEditor(item, in: items.database)
    }

    var body: some View {
        Group {
            if let draft = editor.draft, draft.place != .erased {
                EditorFields(editor: editor, draft: draft, items: items)
            } else if editor.draft != nil || editor.isMissing {
                ContentUnavailableView(
                    "\(word.capitalized) erased", systemImage: "trash.slash",
                    description: Text("This \(word) was erased for good, here or on another device."))
            } else {
                ProgressView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .atriumNavigationCanvas()
        .navigationTitle(word.capitalized)
        // What was typed may move to a copy, which is then the item to follow.
        .task(id: editor.item) { await editor.follow() }
    }

    private var word: String { editor.item.isNote ? "note" : "list" }
}

private struct EditorFields: View {
    let editor: ItemEditor
    let draft: Draft
    let items: Items
    @FetchAll private var lists: [VisibleList]
    @Environment(\.atriumStyle) private var style
    @Environment(\.atriumIsCompact) private var isCompact

    /// The text has room for a few lines from the start.
    private static let textHeight: CGFloat = 220

    init(editor: ItemEditor, draft: Draft, items: Items) {
        self.editor = editor
        self.draft = draft
        self.items = items
        _lists = FetchAll(VisibleList.order { ($0.title.collate(.nocase), $0.id) }, database: items.database)
    }

    var body: some View {
        let spacing = style.theme.spacing
        ScrollView {
            VStack(alignment: .leading, spacing: spacing.medium) {
                notices
                Group {
                    TextField("Title", text: text(.title), prompt: prompt("Title"))
                        .font(.atrium(.title2))
                        .textFieldStyle(.plain)
                        .modifier(Well())
                    if draft.texts[.body] != nil {
                        listPicker
                        TextEditor(text: text(.body))
                            .font(.atrium(.body))
                            .scrollContentBackground(.hidden)
                            .frame(minHeight: Self.textHeight)
                            .accessibilityLabel("Text")
                            .modifier(Well())
                    }
                }
                .disabled(draft.place == .trash)
                if draft.place == .here {
                    Button("Move to trash", systemImage: "trash") {
                        items.attempt { try await $0.moveToTrash(editor.item) }
                    }
                    .buttonStyle(.atriumMini())
                }
            }
            .padding(.horizontal, spacing.contentInset(compact: isCompact))
            .padding(.vertical, spacing.medium)
            .frame(maxWidth: style.theme.metrics.readableMaxWidth)
            .frame(maxWidth: .infinity)
        }
    }

    @ViewBuilder private var notices: some View {
        if draft.place == .trash {
            AtriumBanner(
                "In the trash", message: "Put it back to go on writing.", systemImage: "trash", kind: .info,
                actionTitle: "Put back"
            ) {
                items.attempt { try await $0.putBack(editor.item) }
            }
        }
        if draft.isCopy {
            AtriumStatusLabel(
                "Another device changed this text while you were writing, so yours is now here, in a copy.", kind: .info
            )
        }
        if editor.couldNotSave {
            AtriumStatusLabel("The last change isn't saved. Type again to try once more.", kind: .danger)
        }
    }

    private var listPicker: some View {
        LabeledContent("List") {
            Picker(
                "List",
                selection: Binding {
                    draft.listID
                } set: { list in
                    items.attempt { try await $0.move(editor.item.id, to: list) }
                }
            ) {
                Text("No list").tag(UUID?.none)
                ForEach(lists) { list in
                    Text(list.title.isEmpty ? "Untitled list" : list.title).tag(UUID?.some(list.id))
                }
            }
            .labelsHidden()
            .fixedSize()
            .tint(style.accent(.tasks))
        }
    }

    /// What a text field shows, and what it says that it holds.
    private func text(_ column: TextColumn) -> Binding<String> {
        let drawn = draft.texts[column]?.shown ?? ""
        return Binding {
            editor.draft?.texts[column]?.shown ?? ""
        } set: {
            editor.type($0, in: column, over: drawn)
        }
    }

    private func prompt(_ text: String) -> Text {
        Text(text).foregroundStyle(style.textSecondary)
    }
}

/// The surface that text is written on.
private struct Well: ViewModifier {
    @Environment(\.atriumStyle) private var style

    func body(content: Content) -> some View {
        content
            .foregroundStyle(style.textPrimary)
            .padding(style.theme.spacing.medium)
            .background { AtriumSurface(.inset) }
    }
}
