import DesignSystem
import ModuleKit
import SwiftUI

/// The iPhone layout: Today, Planner, Inbox and Library tabs, with the Assistant set apart at the end.
struct PhoneShell: View {
    @Bindable var window: WindowModel
    @Environment(\.atriumStyle) private var style

    var body: some View {
        let registry = window.registry
        let inbox = registry.sections(placedOnPhone: .inbox)
        // Taps go through the model, so a module's tab shows it fresh, as the sidebar does.
        TabView(selection: Binding(get: { window.phoneTab }, set: { window.selectPhoneTab($0) })) {
            ForEach(registry.descriptors(placedOnPhone: .tab)) { descriptor in
                Tab(descriptor.shortTitle, systemImage: descriptor.systemImage, value: PhoneTab.module(descriptor.id)) {
                    NavigationStack {
                        ModuleHost(window: window, id: descriptor.id)
                            .toolbar { PhoneToolbar(window: window) }
                    }
                }
            }
            if !inbox.isEmpty {
                Tab("Inbox", systemImage: "tray", value: PhoneTab.inbox) {
                    NavigationStack(path: $window.inboxPath) {
                        ModuleList(title: "Inbox", sections: inbox)
                            .toolbar { PhoneToolbar(window: window) }
                            .navigationDestination(for: ModuleID.self, destination: pushedModule)
                    }
                }
            }
            Tab("Library", systemImage: "square.grid.2x2", value: PhoneTab.library) {
                NavigationStack(path: $window.libraryPath) {
                    ModuleList(title: "Library", sections: registry.sections(placedOnPhone: .library))
                        .toolbar { PhoneToolbar(window: window, showsSettings: true) }
                        .navigationDestination(for: ModuleID.self, destination: pushedModule)
                }
            }
            if let assistant = window.app.assistant {
                Tab(assistant.shortTitle, systemImage: assistant.systemImage, value: PhoneTab.assistant, role: .search)
                {
                    NavigationStack {
                        ModuleHost(window: window, id: assistant.id)
                    }
                }
            }
        }
        .tabViewStyle(.sidebarAdaptable)
        .tint(style.accent(.today))
    }

    /// A module pushed onto the Inbox or Library stack. It notes itself each time it appears, so the
    /// sidebar layout shows it if the window widens.
    private func pushedModule(_ id: ModuleID) -> some View {
        ModuleHost(window: window, id: id)
            .onAppear { window.noteVisible(id) }
    }
}

/// The buttons at the top of each iPhone tab: ⌘K, which has no keyboard here, and Settings in the Library.
private struct PhoneToolbar: ToolbarContent {
    let window: WindowModel
    var showsSettings = false

    var body: some ToolbarContent {
        ToolbarItem(placement: .primaryAction) {
            Button {
                window.togglePalette()
            } label: {
                Label("Search or ask", systemImage: "magnifyingglass")
            }
        }
        if showsSettings {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    window.showSettings()
                } label: {
                    Label("Settings", systemImage: "gearshape")
                }
            }
        }
    }
}

/// A list of modules that push into their screens. The Inbox and Library tabs use it.
struct ModuleList: View {
    let title: String
    let sections: [ModuleRegistry.Section]
    @Environment(\.atriumStyle) private var style

    var body: some View {
        List {
            ForEach(sections) { section in
                Section {
                    ForEach(section.modules) { descriptor in
                        NavigationLink(value: descriptor.id) {
                            row(descriptor)
                        }
                        .listRowBackground(rowBackground)
                    }
                } header: {
                    // Group names only help when the list has more than one group.
                    if sections.count > 1, let title = section.group.title {
                        Text(title)
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .atriumNavigationCanvas()
        .navigationTitle(title)
    }

    private func row(_ descriptor: ModuleDescriptor) -> some View {
        HStack(spacing: style.theme.spacing.medium) {
            AtriumModuleGlyph(systemImage: descriptor.systemImage, accent: descriptor.accent, size: 34)
            VStack(alignment: .leading, spacing: style.theme.spacing.xxSmall) {
                Text(descriptor.title)
                    .font(.atrium(.body).weight(.semibold))
                    .foregroundStyle(style.textPrimary)
                Text(descriptor.summary)
                    .font(.atrium(.footnote))
                    .foregroundStyle(style.textSecondary)
                    .lineLimit(2)
            }
        }
        .padding(.vertical, style.theme.spacing.xxSmall)
    }

    private var rowBackground: Color {
        style.accessibility.reduceTransparency ? style.theme.surface.opaque.color : style.theme.surface.cardTop.color
    }
}
