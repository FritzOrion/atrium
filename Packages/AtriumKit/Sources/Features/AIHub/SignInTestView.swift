import DesignSystem
import EmbeddedSites
import SwiftUI

/// Spike C1's results so far: for each site, how long its sign-in has lasted, against the goal of 30 days.
struct SignInTestView: View {
    let sites: [EmbeddedSite]
    let log: SignInLog
    /// Fixed in tests and screenshots.
    var now: Date = .now
    @Environment(\.dismiss) private var dismiss
    @Environment(\.atriumStyle) private var style
    @Environment(\.atriumIsCompact) private var isCompact
    @Environment(\.calendar) private var calendar
    @Environment(\.locale) private var locale
    @Environment(\.timeZone) private var timeZone

    var body: some View {
        let spacing = style.theme.spacing
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: spacing.large) {
                    Text(
                        "Atrium notes when each tab shows a sign-in page and the days you use it: dates only, never "
                            + "pages or anything you type. The record stays on this device. The test passes when "
                            + "a sign-in lasts \(SignInSummary.goalDays) days."
                    )
                    .font(.atrium(.body))
                    .foregroundStyle(style.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    if let problem = log.problem {
                        AtriumStatusLabel(Self.text(for: problem), kind: .warning)
                    }
                    ForEach(sites) { site in
                        SiteResult(
                            name: site.name,
                            lines: SignInTestLines(
                                log.record.summary(for: site.id, now: now, calendar: calendar),
                                date: { $0.formatted(dayAndMonth) }
                            )
                        )
                    }
                }
                .frame(maxWidth: style.theme.metrics.readableMaxWidth, alignment: .leading)
                .padding(spacing.contentInset(compact: isCompact))
                .frame(maxWidth: .infinity)
            }
            .atriumNavigationCanvas(inSheet: true)
            .navigationTitle("Sign-in Test")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .onAppear { log.loadIfNeeded() }
        .modifier(MacSheetSize(minWidth: 420, idealWidth: 520, minHeight: 480, idealHeight: 620))
    }

    /// "Dec 20", in the environment's calendar, so screenshots never depend on the machine's settings.
    private var dayAndMonth: Date.FormatStyle {
        Date.FormatStyle(locale: locale, calendar: calendar, timeZone: timeZone).day().month(.abbreviated)
    }

    static func text(for problem: SignInLog.Problem) -> String {
        switch problem {
        case .couldNotRead:
            "Atrium couldn't read the sign-in record, so it isn't adding to it. Nothing in it was changed."
        case .unreadable:
            "The sign-in record was damaged, so Atrium set it aside and started a new one."
        case .couldNotSave:
            "Atrium couldn't save the sign-in record. It will try again with the next event."
        }
    }
}

/// One site's card: where its sign-in stands, and the ring toward the goal. The ring sits beside the words, or
/// under them at accessibility text sizes, so neither squeezes the other.
private struct SiteResult: View {
    let name: String
    let lines: SignInTestLines
    @Environment(\.atriumStyle) private var style
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let spacing = style.theme.spacing
        let stacked = typeSize.isAccessibilitySize
        let layout =
            stacked
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: spacing.medium))
            : AnyLayout(HStackLayout(alignment: .top, spacing: spacing.medium))
        AtriumCard {
            layout {
                VStack(alignment: .leading, spacing: spacing.xSmall) {
                    Text(name)
                        .font(.atrium(.cardTitle))
                        .foregroundStyle(style.textPrimary)
                        .accessibilityAddTraits(.isHeader)
                    if let kind = lines.kind {
                        AtriumStatusLabel(lines.headline, kind: kind)
                    } else {
                        Text(lines.headline)
                            .font(.atrium(.body).weight(.semibold))
                            .foregroundStyle(style.textPrimary)
                    }
                    ForEach(lines.details, id: \.self) { detail in
                        Text(detail)
                            .font(.atrium(.callout))
                            .foregroundStyle(style.textSecondary)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                if !stacked {
                    Spacer(minLength: 0)
                }
                AtriumProgressRing(
                    progress: lines.progress, label: "Toward \(SignInSummary.goalDays) days", accent: .assistant)
            }
        }
    }
}

/// What the sign-in test says about one site, worked out from its summary. Its numbers come from the record,
/// in code.
struct SignInTestLines: Equatable {
    var headline: String
    /// Set when the headline is a result: passed, or signed out.
    var kind: AtriumStatusKind?
    var details: [String]
    /// How far the longest sign-in has come toward the goal, from 0 to 1.
    var progress: Double

    init(_ summary: SignInSummary, date: (Date) -> String) {
        let goal = SignInSummary.goalDays
        let longest = summary.longestDays ?? 0
        progress = min(Double(longest) / Double(goal), 1)

        if summary.reachedGoal {
            headline = "Passed: a sign-in lasted \(Self.days(longest))"
            kind = .success
        } else if let days = summary.daysSignedIn {
            headline = days == 0 ? "Signed in today" : "Signed in for \(Self.days(days))"
            kind = nil
        } else if summary.longestDays != nil {
            headline = "Signed out: a sign-in page appeared"
            kind = .warning
        } else {
            headline = summary.daysUsed == 0 ? "Not used yet" : "Not signed in yet"
            kind = nil
        }

        var details: [String] = []
        if let since = summary.signedInSince {
            details.append("Since \(date(since))")
        }
        if let longestDays = summary.longestDays, longestDays > (summary.daysSignedIn ?? 0) {
            details.append("Longest sign-in: \(Self.days(longestDays))")
        }
        if summary.longestDays != nil {
            details.append("Sign-ins needed since the first: \(summary.signInsNeededSinceFirst)")
        }
        if let lastUsed = summary.lastUsed {
            details.append("Used on \(Self.days(summary.daysUsed)), last on \(date(lastUsed))")
        }
        self.details = details
    }

    static func days(_ count: Int) -> String {
        count == 1 ? "1 day" : "\(count) days"
    }
}
