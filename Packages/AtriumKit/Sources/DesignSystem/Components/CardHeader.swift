import SwiftUI

/// A card's header: the module glyph in its accent, the title, and optional trailing details.
public struct AtriumCardHeader: View {
    private let title: String
    private let systemImage: String
    private let accent: AccentRole
    private let meta: String?
    @Environment(\.atriumStyle) private var style

    public init(_ title: String, systemImage: String, accent: AccentRole, meta: String? = nil) {
        self.title = title
        self.systemImage = systemImage
        self.accent = accent
        self.meta = meta
    }

    public var body: some View {
        // On a narrow card the details move under the title, and the title may wrap, instead of truncating.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: style.theme.spacing.small) {
                titleRow.lineLimit(1)
                Spacer(minLength: style.theme.spacing.small)
                metaText
            }
            VStack(alignment: .leading, spacing: style.theme.spacing.xxSmall) {
                titleRow.fixedSize(horizontal: false, vertical: true)
                metaText
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    private var titleRow: some View {
        HStack(alignment: .firstTextBaseline, spacing: style.theme.spacing.small) {
            Image(systemName: systemImage)
                .font(.atrium(.cardTitle).weight(.medium))
                .foregroundStyle(style.accent(accent))
                .accessibilityHidden(true)
            Text(title)
                .font(.atrium(.cardTitle))
                .foregroundStyle(style.textPrimary)
        }
    }

    @ViewBuilder private var metaText: some View {
        if let meta {
            Text(meta)
                .font(.atrium(.callout))
                .foregroundStyle(style.textSecondary)
                .monospacedDigit()
                .lineLimit(1)
        }
    }
}

/// A module's glyph on a soft tile of its accent color.
public struct AtriumModuleGlyph: View {
    private let systemImage: String
    private let accent: AccentRole
    private let size: CGFloat
    @Environment(\.atriumStyle) private var style

    public init(systemImage: String, accent: AccentRole, size: CGFloat = 44) {
        self.systemImage = systemImage
        self.accent = accent
        self.size = size
    }

    public var body: some View {
        let tile = RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
        tile
            .fill(style.tint(accent))
            .overlay { tile.strokeBorder(style.tintStroke(accent), lineWidth: 1) }
            .overlay {
                Image(systemName: systemImage)
                    .font(.system(size: size * 0.45, weight: .medium))
                    .foregroundStyle(style.accentOnTint(accent))
            }
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}
