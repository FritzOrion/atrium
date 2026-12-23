/// A module's color family. Every theme gives each role an accent, a fill and a label color for that fill.
///
/// Color is never the only signal: an accent always comes with the module's glyph and name.
public enum AccentRole: String, CaseIterable, Codable, Sendable {
    case today
    case assistant
    case planner
    case tasks
    case calendar
    case booking
    case important
    case email
    case news
    case workouts
    case brain
    case journal
    case insights
    /// Settings and other system screens.
    case neutral

    /// The module's glyph (tokens.md §1). Descriptors and cards use it unless they choose another.
    public var systemImage: String {
        switch self {
        case .today: "sun.horizon"
        case .assistant: "sparkles"
        case .planner: "calendar.day.timeline.left"
        case .tasks: "checkmark.circle"
        case .calendar: "calendar"
        case .booking: "link.badge.plus"
        case .important: "bell.badge"
        case .email: "envelope"
        case .news: "newspaper"
        case .workouts: "figure.strengthtraining.traditional"
        case .brain: "brain.head.profile"
        case .journal: "book.closed"
        case .insights: "chart.line.uptrend.xyaxis"
        case .neutral: "gearshape"
        }
    }

    /// The name shown in the design gallery.
    public var title: String {
        switch self {
        case .today: "Today"
        case .assistant: "Assistant"
        case .planner: "Planner & Habits"
        case .tasks: "Tasks & Notes"
        case .calendar: "Calendar"
        case .booking: "Booking"
        case .important: "Important"
        case .email: "Email"
        case .news: "News"
        case .workouts: "Workouts"
        case .brain: "Brain Training"
        case .journal: "Journal"
        case .insights: "Insights & Reviews"
        case .neutral: "Neutral"
        }
    }
}
