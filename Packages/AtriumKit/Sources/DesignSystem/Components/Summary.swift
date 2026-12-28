import SwiftUI

/// The top of a settings screen, such as Encryption: what it's about, how that stands, and what it means for the owner.
public struct AtriumSummary: View {
    private let title: String
    private let systemImage: String
    private let status: AtriumStatusLabel
    private let message: Text
    @Environment(\.atriumStyle) private var style

    /// - Parameter message: A sentence or two. It can hold a link.
    public init(_ title: String, systemImage: String, status: AtriumStatusLabel, message: Text) {
        self.title = title
        self.systemImage = systemImage
        self.status = status
        self.message = message
    }

    public var body: some View {
        let spacing = style.theme.spacing
        HStack(alignment: .top, spacing: spacing.medium) {
            AtriumModuleGlyph(systemImage: systemImage, accent: .today, size: 36)
            VStack(alignment: .leading, spacing: spacing.xSmall) {
                // The status sits beside the title when both fit, and under it otherwise.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: spacing.small) {
                        titleText
                        status
                    }
                    VStack(alignment: .leading, spacing: spacing.xxSmall) {
                        titleText
                        status
                    }
                }
                message
                    .font(.atrium(.callout))
                    .foregroundStyle(style.textSecondary)
                    .tint(style.accent(.today))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, spacing.xxSmall)
        .accessibilityElement(children: .combine)
    }

    private var titleText: some View {
        Text(title)
            .font(.atrium(.cardTitle))
            .foregroundStyle(style.textPrimary)
    }
}
