import DesignSystem
import SwiftUI

/// The approved mockup's cards with its made-up data, so the owner can compare the real components with it.
struct SampleCards: View {
    let isCompact: Bool
    @Environment(\.atriumStyle) private var style
    @ScaledMetric(relativeTo: .headline) private var textScale: CGFloat = 1

    var body: some View {
        // The same grid as the dashboard, so the comparison stays honest.
        let grid = SpanGrid.dashboard(style.theme, compact: isCompact, textScale: textScale)
        grid {
            AgendaSample().gridSpan(.columns(2))
            TopThreeSample()
            HabitsSample()
            ReadinessSample()
        }
    }
}

private struct AgendaSample: View {
    @Environment(\.atriumStyle) private var style

    private let events: [(start: String, end: String, title: String, detail: String, accent: AccentRole)] = [
        ("10:00", "10:45", "Design review", "Video call", .today),
        ("12:30", "13:15", "Lunch with Alex", "Café · Personal", .calendar),
        ("14:00", "14:30", "1:1 with Sam", "Video call", .email),
        ("16:00", "16:30", "Intro call", "Jordan Lee · booked", .booking),
        ("18:30", "19:30", "Gym: pull day", "6 exercises · 55 min", .workouts),
    ]

    var body: some View {
        let spacing = style.theme.spacing
        AtriumCard {
            VStack(alignment: .leading, spacing: spacing.small) {
                AtriumCardHeader("Agenda", systemImage: "calendar", accent: .calendar, meta: "5 events")
                ForEach(events, id: \.title) { event in
                    HStack(alignment: .top, spacing: spacing.small) {
                        // The template reserves the widest time, so the column lines up at any text size.
                        ZStack(alignment: .topTrailing) {
                            Text("00:00").font(.atrium(.callout).weight(.semibold)).hidden()
                            VStack(alignment: .trailing, spacing: spacing.xxSmall) {
                                Text(event.start).font(.atrium(.callout).weight(.semibold))
                                    .foregroundStyle(style.textPrimary)
                                Text(event.end).font(.atrium(.footnote)).foregroundStyle(style.textSecondary)
                            }
                        }
                        .monospacedDigit()
                        .lineLimit(1)
                        .fixedSize()
                        RoundedRectangle(cornerRadius: 2)
                            .fill(style.accent(event.accent))
                            .frame(width: 3)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: spacing.xxSmall) {
                            Text(event.title).font(.atrium(.body).weight(.semibold)).foregroundStyle(style.textPrimary)
                            Text(event.detail).font(.atrium(.callout)).foregroundStyle(style.textSecondary).lineLimit(1)
                        }
                        Spacer(minLength: 0)
                        if event.detail == "Video call" {
                            Button("Join") {}.buttonStyle(.atriumMini())
                        }
                    }
                    .accessibilityElement(children: .combine)
                }
                Spacer(minLength: 0)
                Text("Tomorrow · 09:00 Team stand-up")
                    .font(.atrium(.callout))
                    .foregroundStyle(style.textSecondary)
            }
        }
    }
}

private struct TopThreeSample: View {
    @Environment(\.atriumStyle) private var style

    var body: some View {
        AtriumCard {
            VStack(alignment: .leading, spacing: style.theme.spacing.small) {
                AtriumCardHeader("Top 3", systemImage: "checkmark.circle", accent: .tasks, meta: "1 of 3")
                task("Send the studio invoice", detail: "Due today", isDone: false, isDue: true)
                task("Review the plan", detail: "Done 13:58", isDone: true, isDue: false)
                task("Book the dentist", detail: "5 min · due today", isDone: false, isDue: false)
            }
        }
    }

    private func task(_ title: String, detail: String, isDone: Bool, isDue: Bool) -> some View {
        let spacing = style.theme.spacing
        return HStack(alignment: .top, spacing: spacing.small) {
            ZStack {
                Circle()
                    .strokeBorder(style.accent(.tasks).opacity(isDone ? 0 : 0.8), lineWidth: 1.6)
                if isDone {
                    Circle().fill(style.accent(.tasks))
                    Image(systemName: "checkmark")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(style.theme.accent(.tasks).onFill.color)
                }
            }
            .frame(width: 18, height: 18)
            // Lines the box up with the title's first line.
            .padding(.top, 1)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: spacing.xxSmall) {
                Text(title)
                    .font(.atrium(.body).weight(.semibold))
                    .foregroundStyle(isDone ? style.textSecondary : style.textPrimary)
                    .strikethrough(isDone, color: style.textSecondary)
                Text(detail)
                    .font(.atrium(.callout))
                    .foregroundStyle(isDue ? style.accent(.important) : style.textSecondary)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityValue(isDone ? "Done" : "Not done")
    }
}

private struct HabitsSample: View {
    @Environment(\.atriumStyle) private var style
    private let habits: [(String, Double)] = [
        ("Steps", 0.38), ("Read", 1), ("Breathe", 0), ("Water", 0.25), ("Stretch", 1),
    ]

    var body: some View {
        let spacing = style.theme.spacing
        AtriumCard {
            VStack(alignment: .leading, spacing: spacing.medium) {
                AtriumCardHeader("Habits", systemImage: "calendar.day.timeline.left", accent: .planner, meta: "2 of 5")
                // One row when it fits, as in the mockup; three columns on a narrow card.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: spacing.xSmall) {
                        ForEach(habits, id: \.0) { name, progress in
                            habit(name, progress: progress).frame(maxWidth: .infinity)
                        }
                    }
                    LazyVGrid(
                        columns: Array(repeating: GridItem(.flexible(), spacing: spacing.xSmall), count: 3),
                        spacing: spacing.small
                    ) {
                        ForEach(habits, id: \.0) { name, progress in
                            habit(name, progress: progress)
                        }
                    }
                }
                Spacer(minLength: 0)
                Text("Auto · Steps and Breathe fill in from Apple Health")
                    .font(.atrium(.callout))
                    .foregroundStyle(style.textSecondary)
            }
        }
    }

    private func habit(_ name: String, progress: Double) -> some View {
        VStack(spacing: style.theme.spacing.xSmall) {
            AtriumProgressRing(progress: progress, label: name, accent: .planner, size: 34, lineWidth: 3.5)
            Text(name)
                .font(.atrium(.footnote))
                .foregroundStyle(style.textSecondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(name)
        .accessibilityValue(progress >= 1 ? "Done" : "\(Int((progress * 100).rounded())) percent")
    }
}

private struct ReadinessSample: View {
    @Environment(\.atriumStyle) private var style

    var body: some View {
        let spacing = style.theme.spacing
        AtriumCard {
            VStack(alignment: .leading, spacing: spacing.small) {
                AtriumCardHeader(
                    "Readiness", systemImage: "figure.strengthtraining.traditional", accent: .workouts, meta: "Estimate"
                )
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: spacing.small) {
                        AtriumMetric("72", label: "Readiness")
                        status
                    }
                    VStack(alignment: .leading, spacing: spacing.xSmall) {
                        AtriumMetric("72", label: "Readiness")
                        status
                    }
                }
                GeometryReader { proxy in
                    ZStack(alignment: .leading) {
                        Capsule().fill(style.track)
                        Capsule()
                            .fill(style.tintStroke(.workouts))
                            .frame(width: proxy.size.width * 0.38)
                            .offset(x: proxy.size.width * 0.34)
                        RoundedRectangle(cornerRadius: 1.5)
                            .fill(style.accent(.workouts))
                            .frame(width: 3, height: 14)
                            .offset(x: proxy.size.width * 0.61)
                    }
                }
                .frame(height: 8)
                .accessibilityElement()
                .accessibilityLabel("72, inside your normal range")
                Spacer(minLength: 0)
                ViewThatFits(in: .horizontal) {
                    HStack {
                        session
                        Spacer()
                        startButton
                    }
                    VStack(alignment: .leading, spacing: spacing.small) {
                        session
                        startButton
                    }
                }
            }
        }
    }

    private var status: some View {
        VStack(alignment: .leading, spacing: style.theme.spacing.xxSmall) {
            Text("Normal range").font(.atrium(.body).weight(.semibold)).foregroundStyle(style.textPrimary)
            Text("Near your usual").font(.atrium(.callout)).foregroundStyle(style.textSecondary)
        }
    }

    private var session: some View {
        VStack(alignment: .leading, spacing: style.theme.spacing.xxSmall) {
            Text("Tonight · Pull day").font(.atrium(.body).weight(.semibold)).foregroundStyle(style.textPrimary)
            Text("6 exercises · 55 min").font(.atrium(.callout)).foregroundStyle(style.textSecondary)
        }
    }

    private var startButton: some View {
        Button("Start") {}.buttonStyle(.atriumMini(.workouts))
    }
}
