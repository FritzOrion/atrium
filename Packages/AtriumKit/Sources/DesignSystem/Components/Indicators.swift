import SwiftUI

/// A ring that fills with progress, ending in a check mark when complete.
public struct AtriumProgressRing: View {
    private let progress: Double
    private let label: String
    private let accent: AccentRole
    private let size: CGFloat
    private let lineWidth: CGFloat
    @Environment(\.atriumStyle) private var style

    /// `label` names what the ring measures, for VoiceOver ("Habits"). `progress` runs from 0 to 1;
    /// anything else, including NaN (say, 0 of 0 done), is clamped.
    public init(progress: Double, label: String, accent: AccentRole, size: CGFloat = 40, lineWidth: CGFloat = 4) {
        self.progress = progress.isFinite ? min(max(progress, 0), 1) : 0
        self.label = label
        self.accent = accent
        self.size = size
        self.lineWidth = lineWidth
    }

    public var body: some View {
        ZStack {
            Circle()
                .stroke(style.track, lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: progress)
                .stroke(style.accent(accent), style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
            if progress >= 1 {
                Image(systemName: "checkmark")
                    .font(.system(size: size * 0.3, weight: .bold))
                    .foregroundStyle(style.accent(accent))
            }
        }
        .frame(width: size, height: size)
        .animation(style.animation(.standard), value: progress)
        .accessibilityElement()
        .accessibilityLabel(label)
        .accessibilityValue(Text(progress, format: .percent.precision(.fractionLength(0))))
    }
}

/// A big number, such as a streak, in rounded digits. On iPhone and iPad it scales with Dynamic Type.
/// This is the only way to draw a metric, so its size lives here.
public struct AtriumMetric: View {
    private let value: String
    private let label: String
    private let accent: AccentRole?
    @Environment(\.atriumStyle) private var style
    #if os(iOS)
    @ScaledMetric(relativeTo: .largeTitle) private var size: CGFloat = 44
    #else
    private let size: CGFloat = 40
    #endif

    /// `label` says what the number is, for VoiceOver ("Readiness").
    public init(_ value: String, label: String, accent: AccentRole? = nil) {
        self.value = value
        self.label = label
        self.accent = accent
    }

    public var body: some View {
        Text(value)
            .font(.system(size: size, weight: .semibold, design: .rounded).monospacedDigit())
            .foregroundStyle(accent.map { style.accent($0) } ?? style.textPrimary)
            // A number never breaks across lines or gets cut off: when space is tight it shrinks instead.
            // Its height is pinned, since a shrinkable height changes how the stacks around it share out space.
            .lineLimit(1)
            .minimumScaleFactor(0.5)
            .fixedSize(horizontal: false, vertical: true)
            .contentTransition(.numericText())
            .accessibilityLabel(label)
            .accessibilityValue(value)
    }
}

/// What a status means. Each one has its own icon shape, so color is never the only signal.
public enum AtriumStatusKind: CaseIterable, Sendable {
    case success
    case warning
    case danger
    case info

    public var systemImage: String {
        switch self {
        case .success: "checkmark.circle.fill"
        case .warning: "exclamationmark.triangle.fill"
        case .danger: "xmark.octagon.fill"
        case .info: "info.circle.fill"
        }
    }
}

/// A status message with its icon shape and color.
public struct AtriumStatusLabel: View {
    private let kind: AtriumStatusKind
    private let text: String
    @Environment(\.atriumStyle) private var style

    public init(_ text: String, kind: AtriumStatusKind) {
        self.text = text
        self.kind = kind
    }

    public var body: some View {
        Label {
            Text(text).foregroundStyle(style.textPrimary)
        } icon: {
            Image(systemName: kind.systemImage).foregroundStyle(style.status(kind))
        }
        .labelStyle(StatusLabelStyle(spacing: style.theme.spacing.small))
        .font(.atrium(.callout))
    }
}

/// The icon beside its words, the same everywhere. A form would otherwise put the icon in its own icon column,
/// far from the words. VoiceOver reads the words, which say what the icon means.
private struct StatusLabelStyle: LabelStyle {
    let spacing: CGFloat

    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: spacing) {
            configuration.icon
                .accessibilityHidden(true)
            configuration.title
        }
        .accessibilityElement(children: .combine)
    }
}

/// A small count, for places where the owner must act. News never gets one.
public struct AtriumBadge: View {
    private let count: Int
    private let label: String
    @Environment(\.atriumStyle) private var style

    /// `label` says what's counted, for VoiceOver: `AtriumBadge(3, label: "overdue")` reads "3 overdue".
    public init(_ count: Int, label: String) {
        self.count = count
        self.label = label
    }

    public var body: some View {
        Text(count, format: .number)
            .font(.atrium(.caption).weight(.semibold))
            .monospacedDigit()
            .foregroundStyle(style.textSecondaryOnFill)
            .padding(.horizontal, 6)
            .padding(.vertical, 1)
            .background(Capsule().fill(style.controlFill))
            // A count is never cut off or broken across lines.
            .fixedSize()
            .accessibilityLabel("\(count.formatted()) \(label)")
    }
}

/// A small label such as a news topic or "Phase 1".
public struct AtriumChip: View {
    private let text: String
    private let accent: AccentRole?
    @Environment(\.atriumStyle) private var style

    public init(_ text: String, accent: AccentRole? = nil) {
        self.text = text
        self.accent = accent
    }

    public var body: some View {
        // The chip's fill is brighter than what it sits on, so its text uses the on-fill variants.
        Text(text)
            .font(.atrium(.caption).weight(.semibold))
            .foregroundStyle(accent.map { style.accentOnTint($0) } ?? style.textSecondaryOnFill)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background {
                RoundedRectangle(cornerRadius: style.theme.radius.chip, style: .continuous)
                    .fill(accent.map { style.tint($0) } ?? style.chipFill)
            }
    }
}

/// The end of a finite screen: "That's all for today." Between two fading lines when it fits on
/// one line; otherwise centered and wrapping, so large text never makes the screen too wide.
public struct AtriumFinishLine: View {
    private let title: String
    private let detail: String?
    @Environment(\.atriumStyle) private var style

    public init(_ title: String = "That's all for today.", detail: String? = nil) {
        self.title = title
        self.detail = detail
    }

    public var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: style.theme.spacing.large) {
                line(leading: true)
                HStack(spacing: style.theme.spacing.small) {
                    titleText
                    detailText
                }
                .fixedSize()
                line(leading: false)
            }
            VStack(spacing: style.theme.spacing.xxSmall) {
                titleText
                detailText
            }
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
        }
        .accessibilityElement(children: .combine)
    }

    private var titleText: some View {
        Text(title)
            .font(.atrium(.body).weight(.semibold))
            .foregroundStyle(style.textPrimary)
    }

    @ViewBuilder
    private var detailText: some View {
        if let detail {
            Text(detail)
                .font(.atrium(.callout))
                .foregroundStyle(style.textSecondary)
        }
    }

    private func line(leading: Bool) -> some View {
        LinearGradient(
            colors: leading ? [.clear, style.rule] : [style.rule, .clear],
            startPoint: .leading,
            endPoint: .trailing
        )
        .frame(height: 1)
        .accessibilityHidden(true)
    }
}
