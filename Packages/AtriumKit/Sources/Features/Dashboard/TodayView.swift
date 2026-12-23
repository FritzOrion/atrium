import Core
import DesignSystem
import ModuleKit
import SwiftUI

struct TodayView: View {
    let context: ModuleContext
    /// A fixed time for snapshot tests. Otherwise the view follows the clock, minute by minute.
    var fixedNow: Date?
    @Environment(\.atriumStyle) private var style
    @Environment(\.atriumDayPhase) private var phase
    @Environment(\.atriumIsCompact) private var isCompact
    /// How much larger than the default the text is, so the grid's columns widen with it.
    @ScaledMetric(relativeTo: .headline) private var textScale: CGFloat = 1

    var body: some View {
        if let fixedNow {
            content(now: fixedNow)
        } else {
            TimelineView(.everyMinute) { timeline in
                content(now: timeline.date)
            }
        }
    }

    private func content(now: Date) -> some View {
        let spacing = style.theme.spacing
        let grid = SpanGrid.dashboard(style.theme, compact: isCompact, textScale: textScale)
        return ScrollView {
            VStack(alignment: .leading, spacing: spacing.gutter(compact: isCompact)) {
                // What Atrium needs the owner to know comes first, such as "Waiting for your key".
                ForEach(context.notices) { notice in
                    AtriumBanner(
                        notice.title,
                        message: notice.message,
                        systemImage: notice.systemImage,
                        kind: notice.kind,
                        actionTitle: notice.actionTitle,
                        action: notice.action
                    )
                }
                TodayHero(phase: phase, now: now, context: context, isCompact: isCompact)
                grid {
                    ForEach(TodayCard.cards(for: phase)) { card in
                        TodayCardView(card: card)
                            .gridSpan(card.span)
                    }
                }
                AtriumFinishLine()
                    .padding(.top, spacing.medium)
            }
            .padding(.horizontal, spacing.contentInset(compact: isCompact))
            .padding(.vertical, spacing.medium)
            .frame(maxWidth: style.theme.metrics.contentMaxWidth)
            .frame(maxWidth: .infinity)
        }
        .navigationTitle("Today")
        .navigationSubtitle(now.formatted(.dateTime.weekday(.wide).day().month(.wide)))
    }
}

/// The hero changes its job through the day: plan, focus, shut down, rest.
///
/// It sits beside a side column (the plan's steps and its action) when it's wide enough, and stacks
/// otherwise, and always at accessibility text sizes.
struct TodayHero: View {
    let phase: DayPhase
    let now: Date
    let context: ModuleContext
    let isCompact: Bool
    @Environment(\.atriumStyle) private var style
    @Environment(\.dynamicTypeSize) private var typeSize
    /// The owner's calendar and time zone; tests set a fixed one.
    @Environment(\.calendar) private var calendar
    @ScaledMetric(relativeTo: .body) private var textScale: CGFloat = 1
    @ScaledMetric(relativeTo: .caption) private var stepNumberSize: CGFloat = 20

    var body: some View {
        let copy = HeroCopy(phase: phase, now: now, owner: context.owner, calendar: calendar)
        let spacing = style.theme.spacing
        VStack(alignment: .leading, spacing: spacing.medium) {
            topRow(copy)
            Group {
                if typeSize.isAccessibilitySize {
                    stacked(copy)
                } else {
                    ViewThatFits(in: .horizontal) {
                        sideBySide(copy)
                        stacked(copy)
                    }
                }
            }
            // A new time of day crossfades in, so nothing slides, with or without Reduce Motion.
            .id(phase)
            .transition(.opacity)
        }
        .padding(isCompact ? spacing.cardPadding : spacing.xLarge)
        .background { AtriumSurface(.hero) }
        .animation(style.animation(.emphasized), value: phase)
        .accessibilityElement(children: .contain)
    }

    /// The eyebrow, "Back to now" while previewing, and the time-of-day switch where there's room for it.
    private func topRow(_ copy: HeroCopy) -> some View {
        let spacing = style.theme.spacing
        return HStack(spacing: spacing.medium) {
            FlowStack(spacing: spacing.small) {
                Label(copy.eyebrow, systemImage: phase.systemImage)
                    .font(.atrium(.callout))
                    .foregroundStyle(style.textSecondary)
                if context.isPreviewingDayPhase {
                    Button {
                        context.previewDayPhase(nil)
                    } label: {
                        Label("Back to now", systemImage: "clock.arrow.circlepath")
                    }
                    .buttonStyle(.atriumMini())
                }
            }
            Spacer(minLength: 0)
            if !isCompact {
                AtriumPhaseSwitch(selection: Binding(get: { phase }, set: { context.previewDayPhase($0) }))
            }
        }
    }

    private func sideBySide(_ copy: HeroCopy) -> some View {
        let metrics = style.theme.metrics
        let spacing = style.theme.spacing
        let sideWidth = metrics.heroSideColumnWidth * textScale
        // At its narrowest side-by-side width, the hero has this much left for the main column after its
        // padding, the gap, the divider and the side column. Larger text needs proportionally more.
        let padding = 2 * spacing.xLarge
        let mainMinWidth =
            (metrics.heroSideBySideMinWidth - padding - spacing.xLarge - 1 - metrics.heroSideColumnWidth) * textScale
        return HStack(alignment: .top, spacing: spacing.xLarge) {
            main(copy)
                .frame(minWidth: mainMinWidth, idealWidth: mainMinWidth, maxWidth: .infinity, alignment: .leading)
            Rectangle()
                .fill(style.separator)
                .frame(width: 1)
            side(copy)
                .frame(width: sideWidth, alignment: .leading)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func stacked(_ copy: HeroCopy) -> some View {
        VStack(alignment: .leading, spacing: style.theme.spacing.medium) {
            main(copy)
            actionButton(copy)
        }
    }

    private func main(_ copy: HeroCopy) -> some View {
        let spacing = style.theme.spacing
        return VStack(alignment: .leading, spacing: spacing.small) {
            Text(copy.title)
                .font(isCompact ? .atrium(.title1) : .atrium(.display))
                .foregroundStyle(style.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            if let briefTitle = copy.briefTitle {
                // The hero is brighter than a card, so accent text uses its on-tint variant.
                Label(briefTitle, systemImage: "sparkles")
                    .font(.atrium(.callout).weight(.semibold))
                    .foregroundStyle(style.accentOnTint(.assistant))
            }
            ForEach(copy.lines, id: \.self) { line in
                HStack(alignment: .firstTextBaseline, spacing: spacing.small) {
                    Text("•")
                        .foregroundStyle(style.textSecondary)
                        .accessibilityHidden(true)
                    Text(line)
                        .foregroundStyle(style.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .font(.atrium(.body))
            }
        }
    }

    private func side(_ copy: HeroCopy) -> some View {
        let spacing = style.theme.spacing
        return VStack(alignment: .leading, spacing: spacing.xSmall) {
            Text(copy.sideTitle)
                .font(.atrium(.cardTitle))
                .foregroundStyle(style.textPrimary)
            Text(copy.sideSubtitle)
                .font(.atrium(.callout))
                .foregroundStyle(style.textSecondary)
                .padding(.bottom, spacing.small)
            ForEach(Array(copy.steps.enumerated()), id: \.offset) { index, step in
                HStack(spacing: spacing.small) {
                    Text(index + 1, format: .number)
                        .font(.atrium(.caption).weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(style.textSecondary)
                        .frame(width: stepNumberSize, height: stepNumberSize)
                        .overlay { Circle().strokeBorder(style.theme.stroke.raised.color, lineWidth: 1) }
                        .accessibilityHidden(true)
                    Text(step)
                        .font(.atrium(.body))
                        .foregroundStyle(style.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.vertical, spacing.xxSmall)
            }
            Spacer(minLength: spacing.medium)
            actionButton(copy)
        }
    }

    private func actionButton(_ copy: HeroCopy) -> some View {
        VStack(alignment: .leading, spacing: style.theme.spacing.xSmall) {
            Button {
            } label: {
                Label(copy.action, systemImage: copy.actionImage)
                    .frame(maxWidth: isCompact ? .infinity : nil)
            }
            .buttonStyle(.atriumPrimary(.today))
            .disabled(true)
            Text("Arrives in Phase 1")
                .font(.atrium(.footnote))
                .foregroundStyle(style.textSecondary)
        }
    }
}

/// The hero's words for each time of day. Phase 0 has no data yet, so it says what will appear.
struct HeroCopy {
    let eyebrow: String
    let title: String
    let briefTitle: String?
    let lines: [String]
    let sideTitle: String
    let sideSubtitle: String
    let steps: [String]
    let action: String
    let actionImage: String

    init(phase: DayPhase, now: Date, owner: OwnerConfig, calendar: Calendar) {
        func greeting(_ text: String) -> String {
            owner.ownerDisplayName.map { "\(text), \($0)." } ?? "\(text)."
        }
        switch phase {
        case .morning:
            eyebrow = "Morning · plan the day"
            title = greeting("Good morning")
            briefTitle = "Your brief"
            lines = [
                "Three short lines, written on this device from your calendar, tasks and health, will appear here."
            ]
            sideTitle = "Plan my day"
            sideSubtitle = "About 3 minutes"
            steps = ["Review today's agenda", "Confirm your Top 3", "Look over habits", "Set an intention"]
            action = "Plan my day"
            actionImage = "play.fill"
        case .day:
            eyebrow = "Day · now and next"
            title = greeting(Self.daytimeGreeting(at: now, calendar: calendar))
            briefTitle = nil
            lines = ["Your current time block and what's next will show here, with a timer and a join button."]
            sideTitle = "Top 3"
            sideSubtitle = "The three things that matter today"
            steps = ["Pick your Top 3 in the morning plan", "Start a focus session from here"]
            action = "Start focus"
            actionImage = "play.fill"
        case .evening:
            eyebrow = "Evening · shut down"
            title = "Time to shut down."
            briefTitle = nil
            lines = ["You'll see what got done, and move what didn't to tomorrow."]
            sideTitle = "Shut down"
            sideSubtitle = "About 2 minutes"
            steps = ["Review what got done", "Move what didn't", "Note a highlight", "Close the day"]
            action = "Shut down"
            actionImage = "moon.fill"
        case .night:
            eyebrow = "Night · rest"
            title = "Rest well."
            briefTitle = nil
            lines = ["Alerts stay quiet overnight. Email and news return in the morning."]
            sideTitle = "Wind down"
            sideSubtitle = "Optional"
            steps = ["Slow breathing, 5 minutes", "One line for the journal"]
            action = "Breathe"
            actionImage = "wind"
        }
    }

    /// The day phase can start before noon, so its greeting follows the clock until then. It never says
    /// "Good evening": that's the evening phase's job, and it keeps a preview of the day, seen at night,
    /// from contradicting itself.
    static func daytimeGreeting(at date: Date, calendar: Calendar) -> String {
        calendar.component(.hour, from: date) < 12 ? "Good morning" : "Good afternoon"
    }
}
