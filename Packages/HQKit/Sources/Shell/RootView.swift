import Core
import DesignSystem
import Encryption
import ModuleKit
import SwiftUI

/// The root of every HQ window: the sidebar layout on Mac and iPad, tabs on iPhone, and ⌘K on top. The
/// encryption screens show over it when HQ needs them.
///
/// Each window gets its own `WindowModel`, so windows navigate independently.
public struct RootView: View {
    private let app: AppModel
    @State private var window: WindowModel
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.appearsActive) private var appearsActive

    public init(app: AppModel) {
        self.app = app
        self.window = WindowModel(app: app)
    }

    public var body: some View {
        WindowContent(window: window)
            .onAppear {
                app.windowOpened(window)
                window.start(with: app.takeOpening())
            }
            .onChange(of: appearsActive, initial: true) { _, isActive in
                if isActive { app.windowBecameActive(window) }
            }
            .task {
                app.startClock()
                await app.encryption?.start()
            }
            .onChange(of: scenePhase) { _, phase in
                guard phase == .active else { return }
                app.refreshClock()
                // A key may have arrived while HQ was away.
                if let encryption = app.encryption {
                    Task { await encryption.refresh() }
                }
            }
            .onOpenURL { url in window.open(url: url) }
            // Links open in a window that's already open instead of a new one.
            .handlesExternalEvents(preferring: ["*"], allowing: ["*"])
            .focusedSceneValue(window)
            .modifier(SettingsPresentation(app: app, window: window))
            .modifier(HostWindowTracking(window: window))
            .encryptionScreens(app.encryption, in: .window)
            .hqDesignRoot(phase: app.phase, forcing: app.forcedAccessibility)
    }
}

/// Shows Settings when the window asks: a sheet in the window on iOS, the shared Settings window on the Mac.
private struct SettingsPresentation: ViewModifier {
    let app: AppModel
    @Bindable var window: WindowModel
    #if os(macOS)
    @Environment(\.openSettings) private var openSettings
    #endif

    func body(content: Content) -> some View {
        #if os(macOS)
        content.onChange(of: window.isSettingsPresented) { _, isPresented in
            guard isPresented else { return }
            openSettings()
            window.isSettingsPresented = false
        }
        #else
        content.sheet(isPresented: $window.isSettingsPresented) {
            SettingsView(app: app, window: window)
        }
        #endif
    }
}

/// On the Mac, keeps the window model's `hostWindow` current, so the menu bar can bring it forward.
private struct HostWindowTracking: ViewModifier {
    let window: WindowModel

    func body(content: Content) -> some View {
        #if os(macOS)
        content.background { HostWindowReader { window.hostWindow = $0 } }
        #else
        content
        #endif
    }
}

/// The window's layout with ⌘K over it. It's a separate view so it can read the style `hqDesignRoot` sets.
private struct WindowContent: View {
    let window: WindowModel
    @Environment(\.hqStyle) private var style
    @Environment(\.hqIsCompact) private var isCompact

    var body: some View {
        ZStack {
            HQCanvasBackground()
            if isCompact {
                PhoneShell(window: window)
            } else {
                SplitShell(window: window)
            }
        }
        .overlay {
            if window.isPaletteOpen {
                CommandPalette(window: window)
                    .transition(.opacity)
            }
        }
        .animation(style.animation(.micro), value: window.isPaletteOpen)
    }
}

/// Shows a module's root view with the canvas behind it.
struct ModuleHost: View {
    let window: WindowModel
    let id: ModuleID

    var body: some View {
        Group {
            if let module = window.registry.module(id) {
                module.rootView(context: window.context(for: id))
            } else {
                ContentUnavailableView(
                    "Module not found",
                    systemImage: "questionmark.square.dashed",
                    description: Text("No module has the ID “\(id.rawValue)”.")
                )
            }
        }
        .canvasNavigationBackground()
    }
}

extension View {
    /// Draws the canvas as a navigation stack's background. On iOS the stack paints an opaque system
    /// background over anything behind it; on the Mac the window's canvas already shows through.
    func canvasNavigationBackground() -> some View {
        #if os(iOS)
        containerBackground(for: .navigation) { HQCanvasBackground() }
        #else
        self
        #endif
    }
}

#if os(macOS)
import AppKit

/// Reports the `NSWindow` a view is in, so the menu bar can bring that window forward.
private struct HostWindowReader: NSViewRepresentable {
    let onChange: @MainActor (NSWindow?) -> Void

    func makeNSView(context: Context) -> ReaderView {
        let view = ReaderView()
        view.onChange = onChange
        return view
    }

    func updateNSView(_ view: ReaderView, context: Context) {
        view.onChange = onChange
    }

    final class ReaderView: NSView {
        var onChange: (@MainActor (NSWindow?) -> Void)?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            onChange?(window)
        }
    }
}
#endif
