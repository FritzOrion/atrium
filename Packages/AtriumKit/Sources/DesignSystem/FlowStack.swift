import SwiftUI

/// A row that wraps onto more lines when it runs out of room, like words in a paragraph. Rows of
/// buttons, chips or indicators use it, so their items keep their natural size at narrow widths and
/// large text sizes instead of being squeezed until their words break. Lines start at the leading
/// edge, and the items in a line are centered vertically.
public struct FlowStack: Layout {
    public var spacing: CGFloat
    public var lineSpacing: CGFloat

    /// - Parameters:
    ///   - spacing: The space between items in a line.
    ///   - lineSpacing: The space between lines. Defaults to `spacing`.
    public init(spacing: CGFloat = 8, lineSpacing: CGFloat? = nil) {
        self.spacing = spacing
        self.lineSpacing = lineSpacing ?? spacing
    }

    /// Some items in order, and how wide they are side by side.
    public struct Line: Equatable, Sendable {
        public var items: Range<Int>
        public var width: CGFloat

        public init(items: Range<Int>, width: CGFloat) {
            self.items = items
            self.width = width
        }
    }

    /// Splits item widths into lines no wider than `maxWidth`, keeping their order. An item wider
    /// than a line gets a line of its own.
    public static func lines(for widths: [CGFloat], maxWidth: CGFloat, spacing: CGFloat) -> [Line] {
        // Room for rounding, so a row measured at its exact width doesn't wrap when it's placed.
        let tolerance: CGFloat = 0.5
        var lines: [Line] = []
        for (index, width) in widths.enumerated() {
            if var line = lines.last, line.width + spacing + width <= maxWidth + tolerance {
                line.items = line.items.lowerBound..<(index + 1)
                line.width += spacing + width
                lines[lines.count - 1] = line
            } else {
                lines.append(Line(items: index..<(index + 1), width: width))
            }
        }
        return lines
    }

    public func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        let sizes = Self.sizes(of: subviews, maxWidth: maxWidth)
        let lines = Self.lines(for: sizes.map(\.width), maxWidth: maxWidth, spacing: spacing)
        let heights = lines.map { Self.height(of: $0, in: sizes) }
        let gaps = lineSpacing * CGFloat(max(0, lines.count - 1))
        return CGSize(width: lines.map(\.width).max() ?? 0, height: heights.reduce(0, +) + gaps)
    }

    public func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let sizes = Self.sizes(of: subviews, maxWidth: bounds.width)
        var y = bounds.minY
        for line in Self.lines(for: sizes.map(\.width), maxWidth: bounds.width, spacing: spacing) {
            let height = Self.height(of: line, in: sizes)
            var x = bounds.minX
            for index in line.items {
                let size = sizes[index]
                subviews[index].place(
                    at: CGPoint(x: x, y: y + (height - size.height) / 2),
                    anchor: .topLeading,
                    proposal: ProposedViewSize(size)
                )
                x += size.width + spacing
            }
            y += height + lineSpacing
        }
    }

    /// Each item at its ideal size, or at the line's width when it's wider, so long text wraps inside
    /// the item instead of running off the edge.
    private static func sizes(of subviews: Subviews, maxWidth: CGFloat) -> [CGSize] {
        subviews.map { subview in
            let ideal = subview.sizeThatFits(.unspecified)
            guard ideal.width > maxWidth else { return ideal }
            return subview.sizeThatFits(ProposedViewSize(width: maxWidth, height: nil))
        }
    }

    private static func height(of line: Line, in sizes: [CGSize]) -> CGFloat {
        sizes[line.items].map(\.height).max() ?? 0
    }
}
