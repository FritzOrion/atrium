import Core
import SwiftUI

/// The time-of-day switch: Morning, Day, Evening and Night on a glass capsule. When the titles
/// don't all fit, only the selected segment keeps its title, and then only the icons show. A title
/// never breaks mid-word, and VoiceOver reads every title.
public struct AtriumPhaseSwitch: View {
    @Binding private var selection: DayPhase
    @Environment(\.atriumStyle) private var style
    @Namespace private var namespace

    public init(selection: Binding<DayPhase>) {
        _selection = selection
    }

    public var body: some View {
        ViewThatFits(in: .horizontal) {
            segments(titles: .all)
            segments(titles: .selected)
            segments(titles: .none)
        }
        .animation(style.animation(.standard), value: selection)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Time of day")
    }

    /// Which segments show their title.
    private enum Titles {
        case all
        case selected
        case none
    }

    private func segments(titles: Titles) -> some View {
        HStack(spacing: 2) {
            ForEach(DayPhase.allCases) { phase in
                segment(phase, titles: titles)
            }
        }
        .padding(3)
        .atriumFloatingGlass(in: Capsule())
    }

    private func segment(_ phase: DayPhase, titles: Titles) -> some View {
        let isSelected = phase == selection
        let showsTitle =
            switch titles {
            case .all: true
            case .selected: isSelected
            case .none: false
            }
        let metrics = style.theme.metrics
        // The segment looks small, but its hit target is at least the platform minimum: the extra
        // height reaches past the capsule without changing the layout.
        let extraHeight = max(0, metrics.minimumHitTarget - metrics.segmentHeight) / 2
        return Button {
            selection = phase
        } label: {
            label(phase, showsTitle: showsTitle)
                .font(.atrium(.callout).weight(isSelected ? .semibold : .regular))
                // The switch is glass, where plain secondary text measured under 4.5:1 (spike C3).
                .foregroundStyle(isSelected ? style.textPrimary : style.textSecondaryOnFill)
                .lineLimit(1)
                .padding(.horizontal, 11)
                .frame(minWidth: showsTitle ? nil : metrics.minimumHitTarget, minHeight: metrics.segmentHeight)
                .background {
                    if isSelected { selectionCapsule(titles) }
                }
                .padding(.vertical, extraHeight)
                .contentShape(Rectangle())
                .padding(.vertical, -extraHeight)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    /// The selected segment's fill. It slides between segments, or crossfades under Reduce Motion.
    @ViewBuilder
    private func selectionCapsule(_ titles: Titles) -> some View {
        let capsule = Capsule().fill(style.selection)
        if style.accessibility.reduceMotion {
            capsule
        } else {
            // One group per form, so only the form on screen animates its selection.
            capsule.matchedGeometryEffect(id: titles, in: namespace)
        }
    }

    @ViewBuilder
    private func label(_ phase: DayPhase, showsTitle: Bool) -> some View {
        if showsTitle {
            Label(phase.title, systemImage: phase.systemImage).labelStyle(.titleAndIcon)
        } else {
            Label(phase.title, systemImage: phase.systemImage).labelStyle(.iconOnly)
        }
    }
}
