import DesignSystem
import ModuleKit
import SwiftUI

/// The Mac and iPad layout: a glass sidebar beside the selected module.
struct SplitShell: View {
    let window: WindowModel
    /// Show the sidebar by default, including on iPad in portrait.
    @State private var columnVisibility = NavigationSplitViewVisibility.all
    /// The sidebar's width grows with the text size, so module names wrap between words, not inside one.
    @ScaledMetric(relativeTo: .body) private var sidebarWidth = SidebarWidth.ideal

    /// The sidebar's widths in points, at the default text size.
    private enum SidebarWidth {
        static let min: CGFloat = 220
        static let ideal: CGFloat = 250
        static let max: CGFloat = 320
        /// The most that larger text widens it, so the module keeps its room.
        static let largest: CGFloat = 400
    }

    var body: some View {
        let ideal = min(sidebarWidth, SidebarWidth.largest)
        NavigationSplitView(columnVisibility: $columnVisibility) {
            Sidebar(window: window)
                .navigationSplitViewColumnWidth(
                    min: SidebarWidth.min, ideal: ideal, max: max(SidebarWidth.max, ideal))
        } detail: {
            // A fresh stack for each module, so one module's screens never show under another's.
            NavigationStack {
                ModuleHost(window: window, id: window.selection)
                    .toolbar { ShellToolbar(window: window) }
            }
            .id(window.selection)
        }
    }
}

struct Sidebar: View {
    let window: WindowModel
    @Environment(\.atriumStyle) private var style

    var body: some View {
        List(selection: selection) {
            ForEach(window.registry.sidebarSections) { section in
                Section {
                    ForEach(section.modules) { descriptor in
                        Label(descriptor.title, systemImage: descriptor.systemImage)
                            .listItemTint(.fixed(style.accent(descriptor.accent)))
                            .tag(descriptor.id)
                    }
                } header: {
                    if let title = section.group.title {
                        Text(title)
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .scrollContentBackground(.hidden)
        // The selected row gets a quiet white fill, as in the mockup. The system's default tint is a bright
        // blue that white text can't meet 4.5:1 on.
        .tint(style.selection)
        .navigationTitle(window.app.owner.appDisplayName)
        // A bar, not a plain inset: when the rows are taller than the window (large text, a short window),
        // they fade under the footer instead of drawing through it.
        .safeAreaBar(edge: .bottom) {
            SettingsFooter(window: window)
        }
        // Keep the footer at the bottom when the palette brings up the keyboard, instead of over the rows.
        .ignoresSafeArea(.keyboard, edges: .bottom)
    }

    /// Picking a row selects through the model, which also updates the iPhone tabs and clears old requests.
    private var selection: Binding<ModuleID?> {
        Binding(
            get: { window.selection },
            set: { id in
                if let id { window.select(id) }
            }
        )
    }
}

private struct SettingsFooter: View {
    let window: WindowModel
    @Environment(\.atriumStyle) private var style

    var body: some View {
        let spacing = style.theme.spacing
        VStack(spacing: 0) {
            Rectangle().fill(style.separator).frame(height: 1).padding(.horizontal, spacing.medium)
            Group {
                #if os(macOS)
                SettingsLink {
                    label
                }
                #else
                Button {
                    window.showSettings()
                } label: {
                    label
                }
                #endif
            }
            .buttonStyle(.plain)
            .padding(.horizontal, spacing.medium)
            .padding(.vertical, spacing.small)
        }
    }

    private var label: some View {
        Label("Settings", systemImage: "gearshape")
            .foregroundStyle(style.textSecondary)
            .frame(maxWidth: .infinity, minHeight: style.theme.metrics.minimumHitTarget, alignment: .leading)
            .padding(.horizontal, style.theme.spacing.small)
            .contentShape(Rectangle())
    }
}

/// The toolbar items every module gets: search-or-ask and the Assistant.
struct ShellToolbar: ToolbarContent {
    let window: WindowModel

    var body: some ToolbarContent {
        ToolbarItem(placement: .primaryAction) {
            Button {
                window.togglePalette()
            } label: {
                SearchPillLabel()
            }
            .help("Search, run a command, or ask (⌘K)")
        }
        if let assistant = window.app.assistant {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    window.select(assistant.id)
                } label: {
                    Label(assistant.title, systemImage: assistant.systemImage)
                }
                .help("Open the \(assistant.title)")
            }
        }
    }
}

/// The search pill. At accessibility text sizes it shrinks to its icon, so the toolbar keeps its room.
private struct SearchPillLabel: View {
    @Environment(\.atriumStyle) private var style
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .body) private var width: CGFloat = Self.baseWidth

    #if os(macOS)
    private static let baseWidth: CGFloat = 220
    #else
    private static let baseWidth: CGFloat = 200
    #endif

    var body: some View {
        if typeSize.isAccessibilitySize {
            Label("Search or ask", systemImage: "magnifyingglass")
                .labelStyle(.iconOnly)
        } else {
            HStack(spacing: style.theme.spacing.small) {
                Image(systemName: "magnifyingglass")
                Text("Search or ask")
                    .lineLimit(1)
                Spacer(minLength: style.theme.spacing.large)
                #if os(macOS)
                Text("⌘K")
                    .font(.atrium(.callout))
                #endif
            }
            // The field sits on the toolbar's glass, so it uses the on-fill shade (spike C3).
            .foregroundStyle(style.textSecondaryOnFill)
            .frame(width: width)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Search or ask")
        }
    }
}
