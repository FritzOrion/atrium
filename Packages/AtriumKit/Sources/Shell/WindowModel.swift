import Core
import DesignSystem
import Foundation
import ModuleKit
import Observation
import SwiftUI
import Sync

/// The tabs on iPhone (PLAN.md §4.2).
public enum PhoneTab: Hashable, Sendable {
    case module(ModuleID)
    case inbox
    case library
    case assistant
}

/// What one window shows: its module, its iPhone tabs, ⌘K, and the request each module was opened with.
///
/// Every window has its own, so two windows can show different modules. What all windows share (the
/// modules, the owner and the clock) lives in `AppModel`.
@Observable
@MainActor
public final class WindowModel {
    public let app: AppModel

    /// The module in the sidebar layout (Mac and iPad). On iPhone, the module shown most recently.
    public private(set) var selection: ModuleID
    /// The selected iPhone tab. Taps change it through `selectPhoneTab(_:)`.
    public private(set) var phoneTab: PhoneTab
    /// The stacks inside the iPhone's Inbox and Library tabs. A module can push its own screens onto them.
    public var inboxPath = NavigationPath()
    public var libraryPath = NavigationPath()
    /// The latest request for each module. Selecting a module plainly clears its request, so a module
    /// picked in the sidebar starts fresh instead of replaying an old link.
    public private(set) var requests: [ModuleID: RouteRequest] = [:]

    public var isPaletteOpen = false
    /// Settings: a sheet on iOS, the Settings window on the Mac.
    public var isSettingsPresented = false
    #if os(iOS)
    /// The pages open in the Settings sheet, over its first one.
    var settingsPath = NavigationPath()
    #endif

    #if os(macOS)
    /// The window on screen, so the menu bar can bring it forward.
    @ObservationIgnored weak var hostWindow: NSWindow?
    #endif

    @ObservationIgnored private var hasStarted = false

    /// A window opens on the home module. `start(with:)` then applies what it was opened for.
    public init(app: AppModel) {
        self.app = app
        let home = app.registry.home.id
        self.selection = home
        self.phoneTab = .module(home)
    }

    public var registry: ModuleRegistry { app.registry }

    /// Applies what the window was opened for. Only the first call does anything.
    func start(with opening: WindowOpening) {
        guard !hasStarted else { return }
        hasStarted = true
        if let module = opening.module {
            if registry.module(module) != nil {
                select(module)
            } else {
                Log.navigation.notice("No module \(module.rawValue, privacy: .public) to open at launch")
            }
        }
        if let link = opening.link {
            open(url: link, origin: .launchArgument)
        }
        if opening.opensPalette {
            isPaletteOpen = true
        }
        if let pages = opening.settings {
            showSettings(syncPages: pages)
        }
        if opening.runsTour {
            Task { await SmoothnessTour().run(in: self) }
        }
    }

    // MARK: Navigation

    /// Shows a module as it is, without a request.
    public func select(_ id: ModuleID) {
        guard show(id) else { return }
        requests[id] = nil
    }

    /// Shows a route's module and hands it the route as a new request. Returns `false` when no module
    /// has the route's ID.
    @discardableResult
    public func open(_ route: Route, origin: RouteRequest.Origin) -> Bool {
        guard show(route.module) else {
            Log.navigation.notice("No module for link host \(route.module.rawValue, privacy: .public)")
            return false
        }
        requests[route.module] = RouteRequest(route, origin: origin)
        return true
    }

    /// Opens an `atrium://` link. Links come from outside Atrium unless `origin` says otherwise.
    @discardableResult
    public func open(url: URL, origin: RouteRequest.Origin = .external) -> Bool {
        guard let route = Route(url: url) else {
            Log.navigation.notice("Ignored a link Atrium can't open")
            return false
        }
        return open(route, origin: origin)
    }

    /// Switches iPhone tabs, as the owner does by tapping one. A module's tab, and the Assistant's, show
    /// their module fresh, as picking it in the sidebar does. Inbox and Library keep their stacks; the
    /// module on top notes itself when it appears (`noteVisible(_:)`).
    public func selectPhoneTab(_ tab: PhoneTab) {
        switch tab {
        case .module(let id):
            select(id)
        case .assistant:
            if let assistant = app.assistant {
                select(assistant.id)
            }
        case .inbox, .library:
            phoneTab = tab
        }
    }

    /// Notes a module pushed onto the iPhone's Inbox or Library stack as it appears, including when the
    /// owner comes back to it, so the sidebar layout shows the same module if the window widens.
    ///
    /// Only pushed modules call this. A tab's own module, or the sidebar layout's detail, may first appear
    /// after a launch option or link has already picked another module, and would undo it.
    func noteVisible(_ id: ModuleID) {
        if selection != id, registry.module(id) != nil {
            selection = id
        }
    }

    /// Shows a module in both layouts and closes ⌘K.
    private func show(_ id: ModuleID) -> Bool {
        guard let descriptor = registry.descriptor(id) else { return false }
        selection = id
        switch descriptor.phonePlacement {
        case .tab:
            phoneTab = .module(id)
        case .assistant:
            phoneTab = .assistant
        case .inbox:
            phoneTab = .inbox
            inboxPath = NavigationPath([id])
        case .library:
            phoneTab = .library
            libraryPath = NavigationPath([id])
        }
        isPaletteOpen = false
        return true
    }

    public func togglePalette() {
        isPaletteOpen.toggle()
    }

    public func showSettings() {
        showSettings(syncPages: [])
    }

    /// Opens Settings with these pages of sync, one on top of the other. The Mac has one page for sync, in a tab.
    func showSettings(syncPages: [SyncPage]) {
        #if os(iOS)
        settingsPath = NavigationPath(syncPages)
        #else
        if !syncPages.isEmpty { app.settingsTab = .sync }
        #endif
        isPaletteOpen = false
        isSettingsPresented = true
    }

    /// What Atrium needs the owner to know. Today shows them at the top.
    var notices: [AtriumNotice] {
        let sync = app.sync?.notices ?? []
        return app.notices
            + sync.map { notice in
                AtriumNotice(
                    id: notice.id,
                    title: notice.title,
                    message: notice.message,
                    systemImage: notice.systemImage,
                    kind: notice.kind,
                    actionTitle: notice.actionTitle,
                    action: { [weak self] in self?.act(on: notice) }
                )
            }
    }

    private func act(on notice: SyncModel.Notice) {
        switch notice.action {
        case .open(let pages): showSettings(syncPages: pages)
        case .signIn: app.sync?.signIn?.open(in: .window)
        }
    }

    /// What a module gets from the shell.
    public func context(for id: ModuleID) -> ModuleContext {
        ModuleContext(
            request: requests[id],
            owner: app.owner,
            clockPhase: app.clockPhase,
            isPreviewingDayPhase: app.isPreviewingDayPhase,
            notices: notices,
            navigate: { [weak self] route in _ = self?.open(route, origin: .inApp) },
            openPalette: { [weak self] in self?.isPaletteOpen = true },
            previewDayPhase: { [weak self] phase in self?.app.previewDayPhase(phase) }
        )
    }

    // MARK: ⌘K

    /// Every command: Go to each module, the app's own, then each module's. Module commands get IDs inside
    /// their module's namespace, and the shell's own IDs use ":", which module IDs can't contain, so no two
    /// commands share an ID.
    public var paletteCommands: [PaletteCommand] {
        var seen = Set<String>()
        return (goToCommands + appCommands + moduleCommands).filter { command in
            guard seen.insert(command.id).inserted else {
                Log.app.error("Two palette commands use the ID \(command.id, privacy: .public)")
                return false
            }
            return true
        }
    }

    /// The palette's results for `query`, with Ask the Assistant last when there's a query.
    public func paletteResults(for query: String) -> [PaletteCommand] {
        var results = PaletteSearch.filter(paletteCommands, query: query)
        let question = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if !question.isEmpty, let assistant = app.assistant {
            results.append(
                PaletteCommand(
                    id: "ask",
                    title: "“\(question)”",
                    systemImage: assistant.systemImage,
                    accent: assistant.accent,
                    section: .ask
                ) { [weak self] in _ = self?.open(Route(assistant.id, query: ["q": question]), origin: .inApp) }
            )
        }
        return results
    }

    private var goToCommands: [PaletteCommand] {
        registry.descriptors.map { descriptor in
            PaletteCommand(
                id: "go:\(descriptor.id)",
                title: descriptor.title,
                systemImage: descriptor.systemImage,
                accent: descriptor.accent,
                section: .goTo,
                keywords: [descriptor.shortTitle, descriptor.summary],
                shortcut: registry.shortcutNumber(for: descriptor.id).map { "⌘\($0)" }
            ) { [weak self] in self?.select(descriptor.id) }
        }
    }

    private var appCommands: [PaletteCommand] {
        let settings = PaletteCommand(
            id: "app:settings",
            title: "Settings",
            systemImage: "gearshape",
            accent: .neutral,
            section: .actions,
            keywords: ["preferences", "privacy", "data", "appearance", "sync"],
            shortcut: "⌘,"
        ) { [weak self] in self?.showSettings() }

        let previews = DayPhase.allCases.map { phase in
            PaletteCommand(
                id: "app:preview:\(phase.rawValue)",
                title: "Preview \(phase.title.lowercased())",
                systemImage: phase.systemImage,
                accent: .today,
                section: .actions,
                keywords: ["time of day", "canvas", "palette", "theme"]
            ) { [weak self] in self?.app.previewDayPhase(phase) }
        }

        let followClock = PaletteCommand(
            id: "app:follow-clock",
            title: "Follow the clock",
            systemImage: "clock",
            accent: .today,
            section: .actions,
            // The hero's button for this says "Back to now".
            keywords: ["time of day", "automatic", "back to now", "canvas", "palette"]
        ) { [weak self] in self?.app.previewDayPhase(nil) }

        return [settings] + previews + [followClock]
    }

    private var moduleCommands: [PaletteCommand] {
        registry.modules.flatMap { module in
            let id = module.descriptor.id
            return module.paletteCommands(context: context(for: id)).map { $0.namespaced(id.rawValue) }
        }
    }
}
