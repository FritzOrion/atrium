import Core
import DesignSystem
import ModuleKit
import SwiftUI

/// A module that hasn't been built yet. It holds the module's place in the sidebar and says what's coming.
public struct ComingSoonModule: HQModule {
    public let descriptor: ModuleDescriptor
    /// When it arrives, such as "Phase 1".
    public let arrives: String
    public let highlights: [String]

    public init(descriptor: ModuleDescriptor, arrives: String, highlights: [String]) {
        self.descriptor = descriptor
        self.arrives = arrives
        self.highlights = highlights
    }

    public func rootView(context: ModuleContext) -> AnyView {
        AnyView(ComingSoonView(module: self, question: Self.question(in: context.request)))
    }

    /// The question the owner asked from ⌘K (`?q=` in the link), if any. A question in a link from outside
    /// HQ isn't the owner's own, so it isn't shown as theirs (CLAUDE.md, rule 5).
    static func question(in request: RouteRequest?) -> String? {
        guard let request, request.origin == .inApp else { return nil }
        let question = request.route.query["q"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return question.isEmpty ? nil : question
    }
}

struct ComingSoonView: View {
    let module: ComingSoonModule
    let question: String?
    @Environment(\.hqStyle) private var style
    @Environment(\.hqIsCompact) private var isCompact

    var body: some View {
        let descriptor = module.descriptor
        let spacing = style.theme.spacing
        ScrollView {
            HQCard(.hero) {
                VStack(alignment: .leading, spacing: spacing.medium) {
                    HQModuleGlyph(systemImage: descriptor.systemImage, accent: descriptor.accent, size: 56)
                    Text(descriptor.title)
                        .font(.hq(.title1))
                        .foregroundStyle(style.textPrimary)
                        .accessibilityAddTraits(.isHeader)
                    Text(descriptor.summary)
                        .font(.hq(.body))
                        .foregroundStyle(style.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    VStack(alignment: .leading, spacing: spacing.small) {
                        ForEach(module.highlights, id: \.self) { highlight in
                            Label {
                                Text(highlight)
                                    .foregroundStyle(style.textPrimary)
                                    .fixedSize(horizontal: false, vertical: true)
                            } icon: {
                                // The hero is brighter than a card, so accents use their on-tint variant.
                                Image(systemName: "checkmark").foregroundStyle(style.accentOnTint(descriptor.accent))
                            }
                            .font(.hq(.body))
                        }
                    }
                    if let question {
                        Text("You asked: “\(question)”. Answers will appear here once this arrives.")
                            .font(.hq(.callout))
                            .foregroundStyle(style.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    HQChip("Arrives in \(module.arrives)", accent: descriptor.accent)
                }
                .padding(spacing.small)
            }
            .frame(maxWidth: style.theme.metrics.readableMaxWidth)
            .padding(spacing.contentInset(compact: isCompact))
            .frame(maxWidth: .infinity)
        }
        .navigationTitle(descriptor.title)
    }
}
