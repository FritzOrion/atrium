import SwiftUI

/// A notice at the top of a screen, such as "Waiting for your key": a glyph in the color of what it means, a
/// title, a sentence and one action. A notice the owner may put away also has a close button.
///
/// The words say what the notice means, so its color is never the only signal.
public struct AtriumBanner: View {
    private let title: String
    private let message: String
    private let systemImage: String
    private let kind: AtriumStatusKind
    private let actionTitle: String
    private let action: () -> Void
    private let dismiss: (() -> Void)?
    @Environment(\.atriumStyle) private var style
    @Environment(\.dynamicTypeSize) private var typeSize

    /// - Parameter dismiss: Puts the notice away. Without it, the notice has no close button: it stays until
    ///   what it says no longer applies.
    public init(
        _ title: String,
        message: String,
        systemImage: String,
        kind: AtriumStatusKind,
        actionTitle: String,
        action: @escaping () -> Void,
        dismiss: (() -> Void)? = nil
    ) {
        self.title = title
        self.message = message
        self.systemImage = systemImage
        self.kind = kind
        self.actionTitle = actionTitle
        self.action = action
        self.dismiss = dismiss
    }

    public var body: some View {
        let spacing = style.theme.spacing
        AtriumCard {
            if typeSize.isAccessibilitySize {
                // The buttons go under the words, so the words keep the card's whole width.
                VStack(alignment: .leading, spacing: spacing.small) {
                    words
                    HStack(spacing: spacing.small) {
                        button
                        Spacer(minLength: 0)
                        closeButton(glyphAt: .center)
                    }
                }
            } else if dismiss != nil {
                // The close button takes the corner, and the action goes under the words, so two buttons beside
                // them never squeeze them into a narrow column.
                HStack(alignment: .top, spacing: spacing.small) {
                    VStack(alignment: .leading, spacing: spacing.small) {
                        words
                        button
                    }
                    Spacer(minLength: 0)
                    closeButton(glyphAt: .top)
                }
            } else {
                // The action sits at the end of the line.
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
                .font(.atrium(.cardTitle).weight(.medium))
                .foregroundStyle(style.status(kind))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: spacing.xxSmall) {
                Text(title)
                    .font(.atrium(.cardTitle))
                    .foregroundStyle(style.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                Text(message)
                    .font(.atrium(.callout))
                    .foregroundStyle(style.textSecondary)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var button: some View {
        Button(actionTitle, action: action)
            .buttonStyle(.atriumMini())
            .fixedSize()
    }

    /// The close button, if the notice has one. In the corner its glyph sits at the top of its target (`.top`),
    /// level with the title, and the target reaches down beside the words.
    @ViewBuilder
    private func closeButton(glyphAt alignment: Alignment) -> some View {
        if let dismiss {
            let target = style.theme.metrics.minimumHitTarget
            Button("Dismiss", systemImage: "xmark", action: dismiss)
                .labelStyle(.iconOnly)
                .font(.atrium(.callout).weight(.semibold))
                .foregroundStyle(style.textSecondary)
                .frame(minWidth: target, minHeight: target, alignment: alignment)
                .contentShape(Rectangle())
                .buttonStyle(.plain)
        }
    }
}
