import Core
import DesignSystem
import SwiftUI

/// The contract every module implements (PLAN.md §7.3). The shell knows modules only through it,
/// so a new module plugs in without changes to the shell.
///
/// Later phases add dashboard cards, a search provider, AI tools, alert sources, a settings pane and
/// database migrations.
@MainActor
public protocol AtriumModule {
    var descriptor: ModuleDescriptor { get }

    /// The module's main screen.
    func rootView(context: ModuleContext) -> AnyView

    /// Commands the module adds to ⌘K, besides "Go to".
    func paletteCommands(context: ModuleContext) -> [PaletteCommand]
}

extension AtriumModule {
    public func paletteCommands(context: ModuleContext) -> [PaletteCommand] { [] }
}

/// What the shell gives a module: the request that opened it and ways to reach the rest of Atrium.
@MainActor
public struct ModuleContext {
    /// The latest request to show something in this module, or `nil` when it was opened plainly
    /// (from the sidebar, a tab or ⌘1–⌘9). React to each one once: `.task(id: context.request?.id)`.
    public var request: RouteRequest?
    public var owner: OwnerConfig
    /// The time of day by the clock, before any preview.
    public var clockPhase: DayPhase
    /// Whether a time of day other than the clock's is being previewed.
    public var isPreviewingDayPhase: Bool
    /// Opens a route in any module, as the owner's own request.
    public var navigate: @MainActor (Route) -> Void
    /// Opens the ⌘K palette.
    public var openPalette: @MainActor () -> Void
    /// Previews a time of day. The clock's own phase, or `nil`, goes back to following the clock.
    public var previewDayPhase: @MainActor (DayPhase?) -> Void
    /// What Atrium needs the owner to know, such as "Waiting for your key". Today shows them at the top.
    public var notices: [AtriumNotice]

    public init(
        request: RouteRequest? = nil,
        owner: OwnerConfig,
        clockPhase: DayPhase,
        isPreviewingDayPhase: Bool = false,
        notices: [AtriumNotice] = [],
        navigate: @escaping @MainActor (Route) -> Void,
        openPalette: @escaping @MainActor () -> Void,
        previewDayPhase: @escaping @MainActor (DayPhase?) -> Void
    ) {
        self.request = request
        self.owner = owner
        self.clockPhase = clockPhase
        self.isPreviewingDayPhase = isPreviewingDayPhase
        self.notices = notices
        self.navigate = navigate
        self.openPalette = openPalette
        self.previewDayPhase = previewDayPhase
    }

    /// A context that goes nowhere, for previews and tests.
    public static let inert = ModuleContext(
        owner: .generic,
        clockPhase: .morning,
        navigate: { _ in },
        openPalette: {},
        previewDayPhase: { _ in }
    )
}

/// An entry in the ⌘K palette.
@MainActor
public struct PaletteCommand: Identifiable {
    public enum Section: Int, CaseIterable, Comparable, Sendable {
        case goTo
        case actions
        case ask

        public var title: String {
            switch self {
            case .goTo: "Go to"
            case .actions: "Actions"
            case .ask: "Ask the Assistant"
            }
        }

        public static func < (lhs: Section, rhs: Section) -> Bool { lhs.rawValue < rhs.rawValue }
    }

    /// Unique within its module. The shell prefixes module commands with the module's ID.
    public let id: String
    public var title: String
    public var systemImage: String
    public var accent: AccentRole
    public var section: Section
    /// Extra words that should find this command.
    public var keywords: [String]
    /// A keyboard shortcut to show, such as "⌘5". Display only: the shell shows it where a keyboard is likely.
    public var shortcut: String?
    public var perform: @MainActor () -> Void

    public init(
        id: String,
        title: String,
        systemImage: String,
        accent: AccentRole,
        section: Section,
        keywords: [String] = [],
        shortcut: String? = nil,
        perform: @escaping @MainActor () -> Void
    ) {
        self.id = id
        self.title = title
        self.systemImage = systemImage
        self.accent = accent
        self.section = section
        self.keywords = keywords
        self.shortcut = shortcut
        self.perform = perform
    }

    /// The same command with its ID inside `namespace`, such as `tasks.new` for a Tasks command.
    public func namespaced(_ namespace: String) -> PaletteCommand {
        PaletteCommand(
            id: "\(namespace).\(id)",
            title: title,
            systemImage: systemImage,
            accent: accent,
            section: section,
            keywords: keywords,
            shortcut: shortcut,
            perform: perform
        )
    }
}
