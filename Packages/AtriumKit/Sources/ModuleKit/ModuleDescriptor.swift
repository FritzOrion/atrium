import DesignSystem

/// The sidebar groups, in order (PLAN.md §4.1).
public enum SidebarGroup: Int, CaseIterable, Comparable, Sendable {
    case main
    case plan
    case inbox
    case bodyAndMind
    case reflect
    /// Tools such as the design gallery. Shown below the modules.
    case tools

    /// The group's heading, or `nil` for the untitled top group.
    public var title: String? {
        switch self {
        case .main: nil
        case .plan: "Plan"
        case .inbox: "Inbox"
        case .bodyAndMind: "Body & Mind"
        case .reflect: "Reflect"
        case .tools: "Tools"
        }
    }

    public static func < (lhs: SidebarGroup, rhs: SidebarGroup) -> Bool { lhs.rawValue < rhs.rawValue }
}

/// Where a module lives on iPhone, which has a tab bar instead of a sidebar (PLAN.md §4.2).
public enum PhonePlacement: Hashable, Sendable {
    /// Its own tab.
    case tab
    /// Inside the Inbox tab.
    case inbox
    /// Inside the Library tab.
    case library
    /// The separate Assistant button at the end of the tab bar.
    case assistant
}

/// Whether a module appears in the sidebar or only in ⌘K and the Library.
public enum ModuleVisibility: Hashable, Sendable {
    case sidebar
    case paletteOnly
}

/// Everything the shell needs to show a module, without knowing anything else about it.
public struct ModuleDescriptor: Identifiable, Hashable, Sendable {
    public let id: ModuleID
    public var title: String
    /// The tab bar label on iPhone.
    public var shortTitle: String
    /// The module's glyph. It defaults to its accent role's glyph.
    public var systemImage: String
    public var accent: AccentRole
    public var group: SidebarGroup
    /// The position within the group.
    public var order: Int
    public var phonePlacement: PhonePlacement
    public var visibility: ModuleVisibility
    /// One sentence about what the module does.
    public var summary: String

    public init(
        id: ModuleID,
        title: String,
        shortTitle: String? = nil,
        systemImage: String? = nil,
        accent: AccentRole,
        group: SidebarGroup,
        order: Int,
        phonePlacement: PhonePlacement,
        visibility: ModuleVisibility = .sidebar,
        summary: String
    ) {
        self.id = id
        self.title = title
        self.shortTitle = shortTitle ?? title
        self.systemImage = systemImage ?? accent.systemImage
        self.accent = accent
        self.group = group
        self.order = order
        self.phonePlacement = phonePlacement
        self.visibility = visibility
        self.summary = summary
    }
}
