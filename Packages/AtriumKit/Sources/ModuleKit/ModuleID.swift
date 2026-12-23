/// A module's stable identifier. It's also the host of the module's links: `atrium://<id>/…`.
public struct ModuleID: RawRepresentable, Hashable, Comparable, Codable, Sendable, ExpressibleByStringLiteral,
    CustomStringConvertible
{
    public let rawValue: String

    public init(rawValue: String) {
        self.rawValue = rawValue
    }

    public init(stringLiteral value: String) {
        self.rawValue = value
    }

    public var description: String { rawValue }

    /// Lowercase letters, digits and hyphens, starting with a letter.
    public var isValid: Bool {
        guard let first = rawValue.unicodeScalars.first, ("a"..."z").contains(first) else { return false }
        return rawValue.unicodeScalars.allSatisfy { ("a"..."z").contains($0) || ("0"..."9").contains($0) || $0 == "-" }
    }

    public static func < (lhs: ModuleID, rhs: ModuleID) -> Bool { lhs.rawValue < rhs.rawValue }
}

extension ModuleID {
    // The planned modules (PLAN.md §5). Modules link to each other by ID and never import each other.
    public static let today: ModuleID = "today"
    public static let assistant: ModuleID = "assistant"
    public static let planner: ModuleID = "planner"
    public static let tasks: ModuleID = "tasks"
    public static let calendar: ModuleID = "calendar"
    public static let booking: ModuleID = "booking"
    public static let important: ModuleID = "important"
    public static let email: ModuleID = "email"
    public static let news: ModuleID = "news"
    public static let workouts: ModuleID = "workouts"
    public static let brain: ModuleID = "brain"
    public static let journal: ModuleID = "journal"
    public static let insights: ModuleID = "insights"
    /// The design system gallery, for reviewing tokens and components.
    public static let gallery: ModuleID = "gallery"
}
