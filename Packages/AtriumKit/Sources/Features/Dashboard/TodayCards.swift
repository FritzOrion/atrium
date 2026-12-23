import Core
import DesignSystem
import SwiftUI

/// A dashboard card. Positions never shuffle (PLAN.md §4.3); at night, news is hidden.
struct TodayCard: Identifiable {
    let id: String
    let title: String
    let systemImage: String
    let accent: AccentRole
    let message: String
    let arrives: String
    let span: GridSpan
    let hiddenAtNight: Bool

    /// The glyph defaults to the accent role's.
    init(
        id: String,
        title: String,
        systemImage: String? = nil,
        accent: AccentRole,
        message: String,
        arrives: String,
        span: GridSpan = .columns(1),
        hiddenAtNight: Bool = false
    ) {
        self.id = id
        self.title = title
        self.systemImage = systemImage ?? accent.systemImage
        self.accent = accent
        self.message = message
        self.arrives = arrives
        self.span = span
        self.hiddenAtNight = hiddenAtNight
    }

    static func cards(for phase: DayPhase) -> [TodayCard] {
        all.filter { phase != .night || !$0.hiddenAtNight }
    }

    static let all: [TodayCard] = [
        TodayCard(
            id: "agenda",
            title: "Agenda",
            accent: .calendar,
            message: "Today's events from all your calendars, with join links.",
            arrives: "Phase 1",
            span: .columns(2)
        ),
        TodayCard(
            id: "top3",
            title: "Top 3",
            accent: .tasks,
            message: "The three tasks that matter most today.",
            arrives: "Phase 1"
        ),
        TodayCard(
            id: "habits",
            title: "Habits",
            accent: .planner,
            message: "Rings that fill in as you go.",
            arrives: "Phase 1"
        ),
        TodayCard(
            id: "important",
            title: "Important",
            accent: .important,
            message: "Only what needs you: key emails, bookings and deadlines.",
            arrives: "Phase 1",
            span: .columns(2)
        ),
        TodayCard(
            id: "readiness",
            title: "Readiness",
            accent: .workouts,
            message: "Today's session and how ready you are for it.",
            arrives: "Phase 4"
        ),
        TodayCard(
            id: "checkin",
            title: "Check in",
            accent: .journal,
            message: "How you feel, in one tap, and a prompt to write.",
            arrives: "Phase 1"
        ),
        TodayCard(
            id: "news",
            title: "Morning edition",
            accent: .news,
            message: "Five stories, about five minutes, then it's done.",
            arrives: "Phase 5",
            span: .columns(2),
            hiddenAtNight: true
        ),
        TodayCard(
            id: "brain",
            title: "Brain",
            accent: .brain,
            message: "A short check and your recent trend.",
            arrives: "Phase 4"
        ),
        TodayCard(
            id: "weather",
            title: "Weather",
            systemImage: "cloud.sun",
            accent: .neutral,
            message: "The next few hours, from Apple Weather.",
            arrives: "Phase 1"
        ),
    ]
}

struct TodayCardView: View {
    let card: TodayCard
    @Environment(\.atriumStyle) private var style

    var body: some View {
        AtriumCard {
            VStack(alignment: .leading, spacing: style.theme.spacing.small) {
                AtriumCardHeader(card.title, systemImage: card.systemImage, accent: card.accent)
                Text(card.message)
                    .font(.atrium(.body))
                    .foregroundStyle(style.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                AtriumChip("Arrives in \(card.arrives)")
            }
        }
        .accessibilityElement(children: .combine)
    }
}
