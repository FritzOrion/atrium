import Core
import DesignSystem
import ModuleKit
import SwiftUI

/// Every design token and component in one place, for the owner's design review (PLAN.md §11, Phase 0).
public struct GalleryModule: AtriumModule {
    public init() {}

    public var descriptor: ModuleDescriptor {
        ModuleDescriptor(
            id: .gallery,
            title: "Design Gallery",
            shortTitle: "Gallery",
            systemImage: "swatchpalette",
            accent: .neutral,
            group: .tools,
            order: 0,
            phonePlacement: .library,
            visibility: .paletteOnly,
            summary: "Every color, surface and component, with live contrast checks."
        )
    }

    // Links: atrium://gallery/<section>, for example atrium://gallery/controls.

    public func rootView(context: ModuleContext) -> AnyView {
        AnyView(GalleryView(context: context))
    }
}

/// The gallery's sections. `atrium://gallery/<section>` scrolls to one.
enum GalleryAnchor: String, CaseIterable {
    case time
    case accessibility
    case text
    case surfaces
    case colors
    case controls
    case samples
}

struct GalleryView: View {
    let context: ModuleContext
    @Environment(\.atriumStyle) private var style
    @Environment(\.atriumDayPhase) private var phase
    @Environment(\.atriumIsCompact) private var isCompact
    @State private var position = ScrollPosition(idType: GalleryAnchor.self)

    var body: some View {
        ScrollView {
            sections
                .scrollTargetLayout()
                .padding(.horizontal, style.theme.spacing.contentInset(compact: isCompact))
                .padding(.vertical, style.theme.spacing.large)
                .frame(maxWidth: style.theme.metrics.contentMaxWidth)
                .frame(maxWidth: .infinity)
        }
        .scrollPosition($position)
        // Each request scrolls once, even when the same link opens twice.
        .task(id: context.request?.id) {
            if let anchor = Self.anchor(for: context.request) {
                position.scrollTo(id: anchor, anchor: .top)
            }
        }
        .navigationTitle("Design Gallery")
    }

    /// The section a request asks for: `atrium://gallery/<section>`.
    nonisolated static func anchor(for request: RouteRequest?) -> GalleryAnchor? {
        request?.route.path.first.flatMap(GalleryAnchor.init(rawValue:))
    }

    private var sections: some View {
        VStack(alignment: .leading, spacing: style.theme.spacing.xxLarge) {
            GallerySection("Time of day", note: "The canvas follows the clock. Pick one to preview it everywhere.") {
                PhaseSwatches(
                    current: phase,
                    isPreviewing: context.isPreviewingDayPhase,
                    isCompact: isCompact,
                    onSelect: context.previewDayPhase
                )
            }
            .id(GalleryAnchor.time)
            GallerySection(
                "Accessibility", note: "Atrium follows these system settings. Screenshots can force them on."
            ) {
                AccessibilityReadout()
            }
            .id(GalleryAnchor.accessibility)
            GallerySection("Text", note: "System text styles; Dynamic Type on iPhone and iPad.") {
                TypeSamples()
            }
            .id(GalleryAnchor.text)
            GallerySection("Surfaces", note: "Contrast is measured against each surface at its brightest.") {
                SurfaceSamples(isCompact: isCompact)
            }
            .id(GalleryAnchor.surfaces)
            GallerySection("Module colors", note: "Accent text and button labels, measured live. AA needs 4.5:1.") {
                AccentSamples(isCompact: isCompact)
            }
            .id(GalleryAnchor.colors)
            GallerySection("Controls") {
                ControlSamples()
                ScreenActionSamples()
                NoticeSample()
            }
            .id(GalleryAnchor.controls)
            GallerySection("Sample cards", note: "Made-up data, for comparing with the approved mockup.") {
                SampleCards(isCompact: isCompact)
            }
            .id(GalleryAnchor.samples)
            AtriumFinishLine("End of the gallery.")
        }
    }
}

struct GallerySection<Content: View>: View {
    private let title: String
    private let note: String?
    private let content: Content
    @Environment(\.atriumStyle) private var style

    init(_ title: String, note: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.note = note
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: style.theme.spacing.medium) {
            VStack(alignment: .leading, spacing: style.theme.spacing.xxSmall) {
                Text(title)
                    .font(.atrium(.title2))
                    .foregroundStyle(style.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                if let note {
                    Text(note)
                        .font(.atrium(.callout))
                        .foregroundStyle(style.textSecondary)
                }
            }
            content
        }
    }
}

/// A contrast ratio with a pass or fail mark, so color is never the only signal.
struct ContrastBadge: View {
    let label: String
    let ratio: Double
    var minimum: Double = 4.5
    @Environment(\.atriumStyle) private var style

    var body: some View {
        let passes = ratio >= minimum
        HStack(spacing: style.theme.spacing.xSmall) {
            Image(systemName: passes ? "checkmark.circle.fill" : "xmark.octagon.fill")
                .foregroundStyle(style.status(passes ? .success : .danger))
                .accessibilityHidden(true)
            Text("\(label) \(ratio, format: .number.precision(.fractionLength(1))):1")
                .monospacedDigit()
                .foregroundStyle(style.textSecondary)
        }
        .font(.atrium(.footnote))
        .accessibilityElement(children: .combine)
        .accessibilityLabel(
            "\(label) contrast \(ratio.formatted(.number.precision(.fractionLength(1)))) to 1, \(passes ? "passes" : "fails")"
        )
    }
}
