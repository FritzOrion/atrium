import Core
import DesignSystem
import SwiftUI

/// The canvas for each time of day. Picking one previews it everywhere.
struct PhaseSwatches: View {
    let current: DayPhase
    /// Whether a time of day other than the clock's is being previewed.
    let isPreviewing: Bool
    let isCompact: Bool
    let onSelect: @MainActor (DayPhase?) -> Void
    @Environment(\.atriumStyle) private var style

    private static let swatchHeight: CGFloat = 84

    var body: some View {
        let theme = style.theme
        VStack(alignment: .leading, spacing: theme.spacing.medium) {
            SpanGrid(
                minColumnWidth: theme.metrics.dashboardColumnMinWidth(compact: isCompact),
                spacing: theme.spacing.gutter(compact: isCompact),
                maxColumns: 4,
                balancesRows: true
            ) {
                ForEach(DayPhase.allCases) { phase in
                    swatch(phase)
                }
            }
            if isPreviewing {
                Button("Follow the clock") { onSelect(nil) }
                    .buttonStyle(.atriumMini())
            }
        }
    }

    private func swatch(_ phase: DayPhase) -> some View {
        let theme = style.theme
        let palette = theme.canvas.palette(for: phase)
        let names = Self.names(palette: palette.name, phase: phase)
        let isCurrent = phase == current
        let shape = RoundedRectangle(cornerRadius: theme.radius.card, style: .continuous)
        return Button {
            onSelect(phase)
        } label: {
            VStack(alignment: .leading, spacing: theme.spacing.small) {
                AtriumMeshCanvas(palette: palette)
                    .frame(height: Self.swatchHeight)
                    .clipShape(shape)
                    .overlay {
                        shape.strokeBorder(
                            isCurrent ? style.accent(.today) : style.separator,
                            lineWidth: isCurrent ? 2 : 1
                        )
                    }
                HStack(spacing: theme.spacing.small) {
                    Image(systemName: phase.systemImage)
                    Text(names.title)
                    if isCurrent {
                        Image(systemName: "checkmark")
                            .foregroundStyle(style.accent(.today))
                            .accessibilityHidden(true)
                    }
                }
                .font(.atrium(.callout).weight(isCurrent ? .semibold : .regular))
                .foregroundStyle(isCurrent ? style.textPrimary : style.textSecondary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(names.spoken)
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
    }

    /// A swatch's name, and how VoiceOver reads it: "Dawn · Morning" and "Dawn palette, Morning", or
    /// just "Day" and "Day palette" where the palette and the time of day share a name.
    nonisolated static func names(palette: String, phase: DayPhase) -> (title: String, spoken: String) {
        palette == phase.title
            ? (palette, "\(palette) palette")
            : ("\(palette) · \(phase.title)", "\(palette) palette, \(phase.title)")
    }
}

/// Which accessibility settings Atrium sees, so a screenshot shows what it was taken with.
struct AccessibilityReadout: View {
    @Environment(\.atriumStyle) private var style

    var body: some View {
        AtriumCard {
            VStack(alignment: .leading, spacing: style.theme.spacing.small) {
                row("Reduce Transparency", isOn: style.accessibility.reduceTransparency)
                row("Increase Contrast", isOn: style.accessibility.increaseContrast)
                row("Reduce Motion", isOn: style.accessibility.reduceMotion)
            }
        }
        .frame(maxWidth: style.theme.metrics.readableMaxWidth, alignment: .leading)
    }

    private func row(_ name: String, isOn: Bool) -> some View {
        AtriumStatusLabel("\(name): \(isOn ? "On" : "Off")", kind: isOn ? .success : .info)
    }
}

struct TypeSamples: View {
    @Environment(\.atriumStyle) private var style
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    /// The column of role names, which widens with the text.
    @ScaledMetric(relativeTo: .footnote) private var nameWidth: CGFloat = 84

    private let samples: [(AtriumTextRole, String, String)] = [
        (.display, "Display", "Good morning."),
        (.title1, "Title 1", "Tasks & Notes"),
        (.title2, "Title 2", "This week"),
        (.cardTitle, "Card title", "Top 3"),
        (.body, "Body", "Two tasks are due today."),
        (.callout, "Callout", "Updated 07:42"),
        (.footnote, "Footnote", "Written on this device"),
        (.caption, "Caption", "PHASE 1"),
        (.journal, "Journal", "What would make today a good day?"),
        (.code, "Code", "atrium://tasks/today"),
        (.codeDisplay, "Code display", "7KQ4 M2XD"),
    ]

    var body: some View {
        AtriumCard {
            VStack(alignment: .leading, spacing: style.theme.spacing.small) {
                ForEach(samples, id: \.1) { role, name, sample in
                    row(name) {
                        Text(sample)
                            .font(.atrium(role))
                            .foregroundStyle(style.textPrimary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.6)
                    }
                }
                row("Metric") {
                    AtriumMetric("72", label: "Sample metric", accent: .workouts)
                }
            }
        }
    }

    /// A role's name beside its sample, or above it at accessibility text sizes, where a fixed label
    /// column would break the name mid-word.
    private func row(_ name: String, @ViewBuilder sample: () -> some View) -> some View {
        let spacing = style.theme.spacing
        let stacked = dynamicTypeSize.isAccessibilitySize
        let layout =
            stacked
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: spacing.xxSmall))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: spacing.large))
        return layout {
            Text(name)
                .font(.atrium(.footnote))
                .foregroundStyle(style.textSecondary)
                .frame(width: stacked ? nil : nameWidth, alignment: .leading)
            sample()
        }
    }
}

struct SurfaceSamples: View {
    let isCompact: Bool
    @Environment(\.atriumStyle) private var style

    var body: some View {
        let theme = style.theme
        SpanGrid(
            minColumnWidth: theme.metrics.dashboardColumnMinWidth(compact: isCompact),
            spacing: theme.spacing.gutter(compact: isCompact),
            maxColumns: 4,
            balancesRows: true
        ) {
            sample(.card, "Card", "Dashboard and module cards")
            sample(.raised, "Raised", "Hover, drag and focus")
            sample(.hero, "Hero", "The Today hero, with its glow")
            sample(.inset, "Inset", "Wells and inputs")
        }
    }

    private func sample(_ kind: AtriumSurfaceKind, _ name: String, _ use: String) -> some View {
        let theme = style.theme
        let background = theme.brightestComposite(of: kind, accessibility: style.accessibility)
        return VStack(alignment: .leading, spacing: theme.spacing.xSmall) {
            Text(name).font(.atrium(.cardTitle)).foregroundStyle(style.textPrimary)
            Text(use).font(.atrium(.callout)).foregroundStyle(style.textSecondary)
            Spacer(minLength: theme.spacing.small)
            ContrastBadge(
                label: "Primary", ratio: Theme.contrast(of: style.rgba.textPrimary, on: background), minimum: 7)
            ContrastBadge(label: "Secondary", ratio: Theme.contrast(of: style.rgba.textSecondary, on: background))
        }
        .padding(theme.spacing.cardPadding)
        .frame(maxWidth: .infinity, minHeight: theme.metrics.dashboardRowMinHeight, alignment: .topLeading)
        .background { AtriumSurface(kind) }
    }
}

struct AccentSamples: View {
    let isCompact: Bool
    @Environment(\.atriumStyle) private var style

    private static let glyphSize: CGFloat = 34
    /// Each tile needs room for a button beside three contrast badges: one column on a phone.
    private var tileMinWidth: CGFloat { isCompact ? 300 : 250 }

    var body: some View {
        SpanGrid(
            minColumnWidth: tileMinWidth,
            spacing: style.theme.spacing.gutter(compact: isCompact),
            maxColumns: 4,
            balancesRows: true
        ) {
            ForEach(AccentRole.allCases, id: \.self) { role in
                tile(role)
            }
        }
    }

    private func tile(_ role: AccentRole) -> some View {
        let colors = style.rgba
        let spacing = style.theme.spacing
        let background = style.theme.brightestComposite(of: .raised, accessibility: style.accessibility)
        return AtriumCard(padding: spacing.cardPaddingTight) {
            VStack(alignment: .leading, spacing: spacing.small) {
                HStack(spacing: spacing.small) {
                    AtriumModuleGlyph(systemImage: role.systemImage, accent: role, size: Self.glyphSize)
                    Text(role.title)
                        .font(.atrium(.body).weight(.semibold))
                        .foregroundStyle(style.accent(role))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                HStack(spacing: spacing.small) {
                    Button(role == .neutral ? "Action" : "Primary") {}
                        .buttonStyle(.atriumPrimary(role))
                    VStack(alignment: .leading, spacing: spacing.xxSmall) {
                        ContrastBadge(label: "Text", ratio: Theme.contrast(of: colors.accent(role), on: background))
                        ContrastBadge(
                            label: "Chip",
                            ratio: Theme.contrast(of: colors.accentOnTint(role), on: colors.tint(role).over(background))
                        )
                        ContrastBadge(label: "Label", ratio: RGBA.contrast(colors.onFill(role), colors.fill(role)))
                    }
                }
            }
        }
    }
}

struct ControlSamples: View {
    @State private var phase: DayPhase = .morning
    @Environment(\.atriumStyle) private var style

    var body: some View {
        let spacing = style.theme.spacing
        AtriumCard {
            VStack(alignment: .leading, spacing: spacing.large) {
                FlowStack(spacing: spacing.medium) {
                    Button {
                    } label: {
                        Label("Plan my day", systemImage: "play.fill")
                    }
                    .buttonStyle(.atriumPrimary(.today))
                    Button("Join") {}.buttonStyle(.atriumMini())
                    Button("Write") {}.buttonStyle(.atriumMini(.journal))
                    Button("Glass") {}.buttonStyle(.glass)
                }
                AtriumPhaseSwitch(selection: $phase)
                FlowStack(spacing: spacing.large, lineSpacing: spacing.medium) {
                    AtriumProgressRing(progress: 0.38, label: "Steps", accent: .planner)
                    AtriumProgressRing(progress: 1, label: "Read", accent: .planner)
                    AtriumProgressRing(progress: 0.25, label: "Water", accent: .planner)
                    AtriumMetric("72", label: "Readiness", accent: .workouts)
                    AtriumBadge(3, label: "overdue")
                    AtriumChip("Tech")
                    AtriumChip("New for you", accent: .news)
                }
                VStack(alignment: .leading, spacing: spacing.small) {
                    ForEach(AtriumStatusKind.allCases, id: \.self) { kind in
                        AtriumStatusLabel(statusText(kind), kind: kind)
                    }
                }
                AtriumFinishLine(detail: "Updated 07:42")
            }
        }
    }

    private func statusText(_ kind: AtriumStatusKind) -> String {
        switch kind {
        case .success: "Synced"
        case .warning: "Over-planned by 40 minutes"
        case .danger: "Couldn't reach the server"
        case .info: "Arrives in Phase 1"
        }
    }
}

/// A screen's actions, as a setup screen shows them at its bottom, on the canvas: the primary one, a second on
/// glass and a quiet link.
struct ScreenActionSamples: View {
    @Environment(\.atriumStyle) private var style

    var body: some View {
        VStack(spacing: style.theme.spacing.small) {
            Button {
            } label: {
                Text("I've written it down")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.atriumPrimary())
            Button {
            } label: {
                Label("Print", systemImage: "printer")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.atriumSecondary)
            Button("Show the code again") {}
                .buttonStyle(.atriumLink())
        }
        .frame(maxWidth: style.theme.metrics.readableMaxWidth)
    }
}

/// A notice, as Today shows one above its hero.
struct NoticeSample: View {
    var body: some View {
        AtriumBanner(
            "Waiting for your key",
            message: "You can look around. Changes to your data can't be saved until it arrives.",
            systemImage: "key.horizontal",
            kind: .warning,
            actionTitle: "Details"
        ) {}
    }
}
