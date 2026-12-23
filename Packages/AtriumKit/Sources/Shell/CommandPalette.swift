import DesignSystem
import ModuleKit
import SwiftUI

/// ⌘K: go anywhere, run a command, or ask the Assistant (PLAN.md §4.4).
struct CommandPalette: View {
    @Bindable var window: WindowModel
    @State private var query = ""
    @State private var highlightedID: String?
    @FocusState private var isFieldFocused: Bool
    @Environment(\.atriumStyle) private var style
    @Environment(\.atriumIsCompact) private var isCompact

    private enum Layout {
        static let maxWidth: CGFloat = 620
        static let maxListHeight: CGFloat = 400
        static let topOffset: CGFloat = 64
        static let fieldHeight: CGFloat = 50
        static let rowHeight: CGFloat = 34
        static let iconWidth: CGFloat = 22
    }

    /// Keyboard hints only where a keyboard is likely: the Mac and the iPad, not the iPhone.
    private var showsShortcuts: Bool { !isCompact }

    var body: some View {
        let results = window.paletteResults(for: query)
        ZStack(alignment: .top) {
            // Tapping outside closes the palette. VoiceOver closes it with its escape gesture instead.
            Button(action: close) {
                Rectangle().fill(style.scrim).ignoresSafeArea()
            }
            .buttonStyle(.plain)
            .accessibilityHidden(true)

            panel(results)
                .padding(.top, Layout.topOffset)
                .padding(.horizontal, style.theme.spacing.large)
        }
    }

    private func panel(_ results: [PaletteCommand]) -> some View {
        let current = currentID(in: results)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: style.theme.spacing.small) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(style.textSecondaryOnFill)
                    .accessibilityHidden(true)
                // The system's placeholder gray measured 2.4:1 on the palette's glass (spike C3).
                TextField(
                    "Search, run a command, or ask", text: $query,
                    prompt: Text("Search, run a command, or ask").foregroundStyle(style.textSecondaryOnFill)
                )
                .textFieldStyle(.plain)
                .font(.atrium(.title2).weight(.regular))
                .focused($isFieldFocused)
                .onSubmit { run(results.first { $0.id == current }) }
                .onKeyPress(.downArrow) {
                    move(by: 1, in: results)
                    return .handled
                }
                .onKeyPress(.upArrow) {
                    move(by: -1, in: results)
                    return .handled
                }
                .onKeyPress(.escape) {
                    close()
                    return .handled
                }
                .onChange(of: query) { highlightedID = nil }
            }
            // Lines the field's icon up with the row icons below it (list padding + row padding).
            .padding(.horizontal, style.theme.spacing.xSmall + style.theme.spacing.small)
            .frame(minHeight: Layout.fieldHeight)

            Rectangle().fill(style.separator).frame(height: 1)

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: style.theme.spacing.xxSmall) {
                        ForEach(PaletteCommand.Section.allCases, id: \.self) { section in
                            let items = results.filter { $0.section == section }
                            if !items.isEmpty {
                                Text(section.title)
                                    .font(.atrium(.caption).weight(.semibold))
                                    .foregroundStyle(style.textSecondaryOnFill)
                                    .padding(.horizontal, style.theme.spacing.small)
                                    .padding(.top, style.theme.spacing.small)
                                    .padding(.bottom, style.theme.spacing.xxSmall)
                                    .accessibilityAddTraits(.isHeader)
                                ForEach(items) { command in
                                    row(command, isHighlighted: command.id == current)
                                        .id(command.id)
                                }
                            }
                        }
                        if results.isEmpty {
                            Text("No matches")
                                .font(.atrium(.body))
                                .foregroundStyle(style.textSecondaryOnFill)
                                .padding(style.theme.spacing.medium)
                        }
                    }
                    .padding(style.theme.spacing.xSmall)
                }
                .frame(maxHeight: Layout.maxListHeight)
                .onChange(of: highlightedID) { _, id in
                    if let id { proxy.scrollTo(id) }
                }
            }
        }
        .frame(maxWidth: Layout.maxWidth)
        .atriumFloatingGlass(in: RoundedRectangle(cornerRadius: style.theme.radius.panel, style: .continuous))
        // VoiceOver stays inside the palette while it's open, and its escape gesture closes it.
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .accessibilityAction(.escape, close)
        #if os(macOS)
        .onExitCommand(perform: close)
        #endif
        .onAppear { isFieldFocused = true }
    }

    private func row(_ command: PaletteCommand, isHighlighted: Bool) -> some View {
        Button {
            run(command)
        } label: {
            HStack(spacing: style.theme.spacing.small) {
                Image(systemName: command.systemImage)
                    .foregroundStyle(style.accent(command.accent))
                    .frame(width: Layout.iconWidth)
                    .accessibilityHidden(true)
                Text(command.title)
                    .font(.atrium(.body))
                    .foregroundStyle(style.textPrimary)
                    .lineLimit(1)
                Spacer(minLength: style.theme.spacing.small)
                if showsShortcuts {
                    hints(for: command, isHighlighted: isHighlighted)
                }
            }
            .padding(.horizontal, style.theme.spacing.small)
            .frame(minHeight: max(Layout.rowHeight, style.theme.metrics.minimumHitTarget))
            .background {
                if isHighlighted {
                    RoundedRectangle(cornerRadius: style.theme.radius.field, style: .continuous)
                        .fill(style.selection)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovering in
            if isHovering { highlightedID = command.id }
        }
        .accessibilityAddTraits(isHighlighted ? .isSelected : [])
    }

    /// The command's own shortcut, and ↩ on the row that Return runs.
    private func hints(for command: PaletteCommand, isHighlighted: Bool) -> some View {
        HStack(spacing: style.theme.spacing.xSmall) {
            if let shortcut = command.shortcut {
                Text(shortcut)
            }
            if isHighlighted {
                Text("↩")
            }
        }
        .font(.atrium(.callout))
        // On the highlighted row's fill, the on-fill shade measured only 4.5:1 (spike C3).
        .foregroundStyle(isHighlighted ? style.textPrimary : style.textSecondaryOnFill)
        .accessibilityHidden(true)
    }

    private func currentID(in results: [PaletteCommand]) -> String? {
        if let highlightedID, results.contains(where: { $0.id == highlightedID }) { return highlightedID }
        return results.first?.id
    }

    private func move(by offset: Int, in results: [PaletteCommand]) {
        guard !results.isEmpty else { return }
        let index = results.firstIndex { $0.id == currentID(in: results) } ?? 0
        highlightedID = results[(index + offset + results.count) % results.count].id
    }

    private func run(_ command: PaletteCommand?) {
        guard let command else { return }
        close()
        command.perform()
    }

    private func close() {
        window.isPaletteOpen = false
    }
}
