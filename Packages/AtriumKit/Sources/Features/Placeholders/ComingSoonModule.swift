import Core
import DesignSystem
import ModuleKit
import SwiftUI

/// A module that hasn't been built yet. It holds the module's place in the sidebar and says what's coming.
public struct ComingSoonModule: AtriumModule {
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
        AnyView(ComingSoonView(module: self))
    }
}

struct ComingSoonView: View {
    let module: ComingSoonModule
    @Environment(\.atriumStyle) private var style
    @Environment(\.atriumIsCompact) private var isCompact

    var body: some View {
        let descriptor = module.descriptor
        let spacing = style.theme.spacing
        ScrollView {
            AtriumCard(.hero) {
                VStack(alignment: .leading, spacing: spacing.medium) {
                    AtriumModuleGlyph(systemImage: descriptor.systemImage, accent: descriptor.accent, size: 56)
                    Text(descriptor.title)
                        .font(.atrium(.title1))
                        .foregroundStyle(style.textPrimary)
                        .accessibilityAddTraits(.isHeader)
                    Text(descriptor.summary)
                        .font(.atrium(.body))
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
                            .font(.atrium(.body))
                        }
                    }
                    AtriumChip("Arrives in \(module.arrives)", accent: descriptor.accent)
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
