import DesignSystem
import ModuleKit
import SwiftUI

/// Scene identifiers.
public enum AtriumSceneID {
    public static let main = "main"
}

/// The Go menu: ⌘K and ⌘1–⌘9 (PLAN.md §4.1). They act on the focused window, on the Mac and on an iPad
/// with a keyboard.
public struct AtriumCommands: Commands {
    private let app: AppModel
    @FocusedValue(WindowModel.self) private var window

    public init(app: AppModel) {
        self.app = app
    }

    public var body: some Commands {
        CommandMenu("Go") {
            Button("Search or Ask…") { window?.togglePalette() }
                .keyboardShortcut("k", modifiers: .command)
                .disabled(window == nil)
            Divider()
            ForEach(shortcutModules, id: \.descriptor.id) { item in
                Button(item.descriptor.title) { window?.select(item.descriptor.id) }
                    .keyboardShortcut(KeyEquivalent(Character(String(item.number))), modifiers: .command)
                    .disabled(window == nil)
            }
        }
        #if os(iOS)
        // The Mac's Settings scene brings its own ⌘, item. On iPad, Settings is a sheet in the window.
        CommandGroup(replacing: .appSettings) {
            Button("Settings…") { window?.showSettings() }
                .keyboardShortcut(",", modifiers: .command)
                .disabled(window == nil)
        }
        #endif
    }

    private var shortcutModules: [(number: Int, descriptor: ModuleDescriptor)] {
        app.registry.sidebarModules.compactMap { descriptor in
            app.registry.shortcutNumber(for: descriptor.id).map { ($0, descriptor) }
        }
    }
}

#if os(macOS)
import AppKit

/// The menu-bar item: jump to any module (PLAN.md §4.4). Quick capture arrives in Phase 1.
public struct MenuBarContent: View {
    private let app: AppModel
    @Environment(\.openWindow) private var openWindow

    public init(app: AppModel) {
        self.app = app
    }

    public var body: some View {
        Button("Open \(app.owner.appDisplayName)") { reveal(nil) }
        Divider()
        ForEach(app.registry.sidebarSections) { section in
            ForEach(section.modules) { descriptor in
                Button(descriptor.title, systemImage: descriptor.systemImage) { reveal(descriptor.id) }
            }
        }
        Divider()
        SettingsLink {
            Text("Settings…")
        }
        Button("Quit \(app.owner.appDisplayName)") { NSApplication.shared.terminate(nil) }
            .keyboardShortcut("q")
    }

    private func reveal(_ module: ModuleID?) {
        WindowRevealer(app: app, openWindow: openWindow).reveal(module)
    }
}

/// Shows a module in the Atrium window used most recently and brings that window forward, restoring it if
/// it's minimized. With no window open, it opens one showing the module. The menu bar and the Settings
/// window use it.
@MainActor
struct WindowRevealer {
    let app: AppModel
    let openWindow: OpenWindowAction

    func reveal(_ module: ModuleID?) {
        NSApplication.shared.activate()
        if let window = app.activeWindow, let host = window.hostWindow {
            if let module { window.select(module) }
            if host.isMiniaturized { host.deminiaturize(nil) }
            host.makeKeyAndOrderFront(nil)
        } else {
            app.showInNextWindow(module)
            openWindow(id: AtriumSceneID.main)
        }
    }
}
#endif
