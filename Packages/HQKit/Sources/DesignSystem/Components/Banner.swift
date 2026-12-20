import SwiftUI

/// A notice at the top of a screen, such as "Waiting for your key": a glyph in the color of what it means, a
/// title, a sentence and one action.
///
/// The words say what the notice means, so its color is never the only signal.
public struct HQBanner: View {
    private let title: String
    private let message: String
    private let systemImage: String
    private let kind: HQStatusKind
    private let actionTitle: String
    private let action: () -> Void
    @Environment(\.hqStyle) private var style
    @Environment(\.dynamicTypeSize) private var typeSize

    public init(
        _ title: String,
        message: String,
        systemImage: String,
        kind: HQStatusKind,
        actionTitle: String,
        action: @escaping () -> Void
    ) {
        self.title = title
        self.message = message
        self.systemImage = systemImage
        self.kind = kind
        self.actionTitle = actionTitle
        self.action = action
    }

    public var body: some View {
        let spacing = style.theme.spacing
        HQCard {
            // The action sits at the end of the line, or under the words at accessibility text sizes.
            if typeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: spacing.small) {
                    words
                    button
                }
            } else {
                HStack(spacing: spacing.medium) {
                    words
                    Spacer(minLength: 0)
                    button
                }
            }
        }
        .accessibilityElement(children: .contain)
    }

    private var words: some View {
        let spacing = style.theme.spacing
        return HStack(alignment: .firstTextBaseline, spacing: spacing.small) {
            Image(systemName: systemImage)
                .font(.hq(.cardTitle).weight(.medium))
                .foregroundStyle(style.status(kind))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: spacing.xxSmall) {
                Text(title)
                    .font(.hq(.cardTitle))
                    .foregroundStyle(style.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                Text(message)
                    .font(.hq(.callout))
                    .foregroundStyle(style.textSecondary)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var button: some View {
        Button(actionTitle, action: action)
            .buttonStyle(.hqMini())
            .fixedSize()
    }
}
