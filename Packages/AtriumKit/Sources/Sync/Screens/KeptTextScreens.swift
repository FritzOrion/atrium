import DesignSystem
import SwiftUI

extension KeptEntry {
    static let explanation =
        "If you change the same text on two devices while they're apart, the later edit shows. The other text is kept here, "
        + "so nothing you wrote is lost."
}

#if os(iOS)
/// The list of kept texts, on iPhone and iPad.
struct KeptTextsView: View {
    let model: SyncModel

    var body: some View {
        UpToTheMinute(clock: model.clock) { words in
            KeptTextsForm(model: model, words: words)
        }
        .navigationTitle("Kept text")
        .task { await model.openKept() }
    }
}

private struct KeptTextsForm: View {
    let model: SyncModel
    let words: SyncWords

    var body: some View {
        Form {
            if let kept = model.kept, !kept.isEmpty {
                Section {
                    ForEach(kept) { entry in
                        NavigationLink(value: SyncPage.keptText(entry.id)) {
                            KeptSummary(entry: entry, words: words)
                        }
                    }
                } footer: {
                    Text(
                        "Text stays here until you remove it. If you erase its item from the trash, it goes 30 days later."
                    )
                }
                .marksKeptSeen(model)
            } else {
                Section {
                    KeptPlaceholder(model: model)
                } footer: {
                    Text(KeptEntry.explanation)
                }
            }
            if model.kept != nil, model.isKeptOutdated {
                Section { OutdatedLabel() }
            }
        }
        .formStyle(.grouped)
    }
}

/// One kept text beside what its item holds now, on iPhone and iPad.
struct KeptTextView: View {
    let model: SyncModel
    let id: KeptKey

    var body: some View {
        UpToTheMinute(clock: model.clock) { words in
            KeptTextForm(model: model, entry: model.kept?.first { $0.id == id }, words: words)
        }
        .task { await model.openKept() }
    }
}

struct KeptTextForm: View {
    let model: SyncModel
    let entry: KeptEntry?
    let words: SyncWords
    @State private var isRemoving = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.atriumStyle) private var style

    var body: some View {
        Form {
            if let entry {
                Section {
                    LongText(text: entry.text.text)
                    CopyButton(text: entry.text.text)
                        .foregroundStyle(style.accent(.today))
                    Button("Remove", role: .destructive) { isRemoving = true }
                        .foregroundStyle(style.dangerText)
                        .removesKept(entry, from: model, isAsking: $isRemoving) { dismiss() }
                } header: {
                    Text("Kept · \(words.day(entry.text.writtenAt))")
                }
                let now = entry.now(words)
                Section {
                    NowText(now: now)
                } header: {
                    Text(now.title)
                }
            } else {
                Section { KeptPlaceholder(model: model, empty: "This text was removed.") }
            }
        }
        .formStyle(.grouped)
        .navigationTitle(entry?.title ?? "Kept text")
    }
}
#else
/// The kept texts in the Mac's Settings window, on the same page as the rest of Sync.
struct KeptTextsSection: View {
    let model: SyncModel
    let words: SyncWords

    var body: some View {
        Section {
            if let kept = model.kept, !kept.isEmpty {
                ForEach(kept) { entry in
                    KeptRow(model: model, entry: entry, words: words)
                }
            } else {
                KeptPlaceholder(model: model, empty: "None")
            }
            if model.kept != nil, model.isKeptOutdated { OutdatedLabel() }
        } header: {
            Text("Kept text")
        } footer: {
            Text(KeptEntry.explanation)
        }
        .marksKeptSeen(model)
    }
}

/// A kept text with its actions. "Compare" shows it whole, with what its item holds now under it.
private struct KeptRow: View {
    let model: SyncModel
    let entry: KeptEntry
    let words: SyncWords
    @State private var isComparing = false
    @State private var isRemoving = false
    @Environment(\.atriumStyle) private var style

    var body: some View {
        let spacing = style.theme.spacing
        VStack(alignment: .leading, spacing: spacing.medium) {
            // Beside a long text, the buttons stay at its top.
            HStack(alignment: isComparing ? .top : .center, spacing: spacing.medium) {
                KeptSummary(entry: entry, words: words, isWhole: isComparing)
                    .frame(maxWidth: .infinity, alignment: .leading)
                HStack(spacing: spacing.small) {
                    Button(isComparing ? "Hide" : "Compare") { isComparing.toggle() }
                        .accessibilityLabel("\(isComparing ? "Hide" : "Compare") \(entry.title)")
                    CopyButton(text: entry.text.text)
                    Button("Remove", role: .destructive) { isRemoving = true }
                        .foregroundStyle(style.dangerText)
                        .accessibilityLabel("Remove \(entry.title)")
                        .removesKept(entry, from: model, isAsking: $isRemoving) {}
                }
                .buttonStyle(.bordered)
                .fixedSize()
            }
            if isComparing {
                let now = entry.now(words)
                VStack(alignment: .leading, spacing: spacing.xSmall) {
                    Text(now.title)
                        .font(.atrium(.caption).weight(.semibold))
                        .foregroundStyle(style.textSecondary)
                    NowText(now: now)
                }
            }
        }
        .padding(.vertical, spacing.xxSmall)
    }
}
#endif

/// A kept text in a list: its item, how it starts, and when it was written.
private struct KeptSummary: View {
    let entry: KeptEntry
    let words: SyncWords
    /// Whether the whole text shows, instead of its start.
    var isWhole = false
    @Environment(\.atriumStyle) private var style

    var body: some View {
        VStack(alignment: .leading, spacing: style.theme.spacing.xxSmall) {
            Text(entry.title)
                .font(.atrium(.body).weight(.semibold))
                .lineLimit(3)
            if isWhole {
                LongText(text: entry.text.text)
            } else {
                Text(entry.preview)
                    .lineLimit(Self.previewLines)
            }
            Text(entry.origin(words))
                .font(.atrium(.callout))
                .foregroundStyle(style.textSecondary)
        }
        .accessibilityElement(children: .combine)
    }

    #if os(macOS)
    private static let previewLines = 1
    #else
    private static let previewLines = 3
    #endif
}

/// What the item holds now, and anything to know about it.
private struct NowText: View {
    let now: KeptEntry.Now
    @Environment(\.atriumStyle) private var style

    var body: some View {
        if let text = now.text {
            LongText(text: text)
        } else if now.note == nil {
            Text("No text")
                .foregroundStyle(style.textSecondary)
        }
        if let note = now.note {
            Text(note)
                .foregroundStyle(style.textSecondary)
        }
    }
}

/// The owner's text, which they can select. Only a very long one is cut, and "Copy" still copies all of it.
private struct LongText: View {
    let text: String
    @Environment(\.atriumStyle) private var style

    var body: some View {
        let shown = ShownText(text)
        Text(shown.text)
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
        if shown.isCut {
            Text("The rest isn't shown, because this text is so long.")
                .font(.atrium(.callout))
                .foregroundStyle(style.textSecondary)
        }
    }
}

/// "Copy", which says "Copied" for a moment.
private struct CopyButton: View {
    let text: String
    @State private var copies = 0
    @State private var isCopied = false

    var body: some View {
        Button(isCopied ? "Copied" : "Copy") {
            #if os(macOS)
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            #else
            UIPasteboard.general.string = text
            #endif
            copies += 1
            AccessibilityNotification.Announcement("Copied").post()
        }
        .task(id: copies) {
            guard copies > 0 else { return }
            isCopied = true
            try? await Task.sleep(for: .seconds(2))
            if !Task.isCancelled { isCopied = false }
        }
    }
}

/// What shows instead of kept texts: there are none, or Atrium hasn't read them.
private struct KeptPlaceholder: View {
    let model: SyncModel
    var empty = "Nothing is kept right now."
    @Environment(\.atriumStyle) private var style

    var body: some View {
        Group {
            if model.kept != nil {
                Text(empty)
            } else if model.status == .waitingForKey {
                Text("Kept texts show once this \(DeviceName.current) has your key.")
            } else if model.isKeptOutdated {
                Text("Atrium can't read your kept texts right now. They're safe with the sync service.")
            } else {
                Text("Reading your kept texts")
            }
        }
        .foregroundStyle(style.textSecondary)
    }
}

/// The list is from an earlier reading.
private struct OutdatedLabel: View {
    var body: some View {
        AtriumStatusLabel("Atrium can't check for newer texts right now.", kind: .info)
    }
}

extension View {
    /// Notes that the owner has the kept texts in front of them, so Today stops telling them. A text that arrives while
    /// they look counts too.
    fileprivate func marksKeptSeen(_ model: SyncModel) -> some View {
        modifier(MarksKeptSeen(model: model))
    }

    /// Asks before it removes a kept text, and says so if it couldn't.
    fileprivate func removesKept(
        _ entry: KeptEntry, from model: SyncModel, isAsking: Binding<Bool>, whenRemoved: @escaping () -> Void
    ) -> some View {
        modifier(RemovesKept(entry: entry, model: model, isAsking: isAsking, whenRemoved: whenRemoved))
    }
}

private struct MarksKeptSeen: ViewModifier {
    let model: SyncModel
    @Environment(\.appearsActive) private var appearsActive

    func body(content: Content) -> some View {
        content.task(id: appearsActive ? model.unseenKept.map(\.id) : []) {
            if appearsActive { await model.sawKept() }
        }
    }
}

private struct RemovesKept: ViewModifier {
    let entry: KeptEntry
    let model: SyncModel
    @Binding var isAsking: Bool
    let whenRemoved: () -> Void
    @State private var problem: SyncProblem?

    func body(content: Content) -> some View {
        content
            .confirmationDialog("Remove this text?", isPresented: $isAsking, titleVisibility: .visible) {
                Button("Remove", role: .destructive) {
                    Task { await remove() }
                }
            } message: {
                Text(entry.removeWarning)
            }
            .alert(
                "Couldn't remove it",
                isPresented: Binding {
                    problem != nil
                } set: {
                    if !$0 { problem = nil }
                },
                presenting: problem
            ) { _ in
            } message: {
                Text(KeptEntry.removeFailure($0))
            }
    }

    private func remove() async {
        do throws(SyncProblem) {
            try await model.remove(entry)
            whenRemoved()
        } catch {
            problem = error
        }
    }
}
