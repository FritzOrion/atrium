import SwiftUI

/// How many columns a dashboard card spans.
public enum GridSpan: Hashable, Sendable {
    case columns(Int)
    /// The whole row.
    case full

    public func resolved(in columns: Int) -> Int {
        switch self {
        case .full: return columns
        case .columns(let count): return min(max(1, count), columns)
        }
    }
}

private struct GridSpanKey: LayoutValueKey {
    static let defaultValue = GridSpan.columns(1)
}

extension View {
    /// How many columns of a `SpanGrid` this view spans.
    public func gridSpan(_ span: GridSpan) -> some View {
        layoutValue(key: GridSpanKey.self, value: span)
    }
}

/// The dashboard's stable grid: as many columns as fit, cards flowing left to right in a fixed order.
/// A narrow card can move up one row to fill a gap a wide card left. Placement depends only on the
/// card order and the column count, so positions never shuffle. Cards in a row share the tallest
/// card's height.
///
/// The placement and row maths are pure static functions, so tests cover them without SwiftUI.
public struct SpanGrid: Layout {
    public var minColumnWidth: CGFloat
    public var spacing: CGFloat
    public var maxColumns: Int
    public var minRowHeight: CGFloat
    /// When every item spans one column, fewer columns may be used so the last row isn't left short:
    /// four items go four or two across, never three and one.
    public var balancesRows: Bool

    public init(
        minColumnWidth: CGFloat,
        spacing: CGFloat,
        maxColumns: Int = 4,
        minRowHeight: CGFloat = 0,
        balancesRows: Bool = false
    ) {
        self.minColumnWidth = minColumnWidth
        self.spacing = spacing
        self.maxColumns = maxColumns
        self.minRowHeight = minRowHeight
        self.balancesRows = balancesRows
    }

    /// Where an item lands.
    public struct Cell: Equatable, Sendable {
        public var row: Int
        public var column: Int
        public var span: Int

        public init(row: Int, column: Int, span: Int) {
            self.row = row
            self.column = column
            self.span = span
        }
    }

    /// Where every item lands, and how many rows that takes. The last item isn't always in the last
    /// row, because it can move up to fill a gap.
    public struct Placement: Equatable, Sendable {
        public var cells: [Cell]
        public var rowCount: Int
    }

    /// Each row's top edge and height, and the height of the whole grid.
    public struct Rows: Equatable, Sendable {
        public var offsets: [CGFloat]
        public var heights: [CGFloat]
        public var totalHeight: CGFloat
    }

    /// The number of columns that fit in `width`.
    public func columnCount(for width: CGFloat) -> Int {
        guard width.isFinite, width > 0 else { return 1 }
        // Clamp while still a floating-point number: a zero step or a huge width would overflow `Int`.
        let step = max(1, minColumnWidth + spacing)
        let fit = ((width + spacing) / step).rounded(.down)
        return Int(min(max(1, fit), Double(max(1, maxColumns))))
    }

    /// For `items` one-column items, the most columns up to `fitting` that leave the last row at least half
    /// full. Four items with room for three go two by two; five go three and two. One column always works.
    public static func balancedColumnCount(items: Int, fitting: Int) -> Int {
        let fitting = max(1, fitting)
        guard items > fitting else { return fitting }
        return stride(from: fitting, to: 1, by: -1).first { columns in
            let lastRow = items % columns
            return lastRow == 0 || 2 * lastRow >= columns
        } ?? 1
    }

    /// Places items in order. Each one goes into the previous row if it still has room (filling the gap a
    /// wide item left), else the current row, else a new row. Items never move up more than one row.
    public static func placement(for spans: [Int], columns: Int) -> Placement {
        let columns = max(1, columns)
        var cells: [Cell] = []
        var filled: [Int] = []  // Columns used in each row so far.
        for requested in spans {
            let span = min(max(1, requested), columns)
            let open = max(0, filled.count - 2)..<filled.count
            if let row = open.first(where: { filled[$0] + span <= columns }) {
                cells.append(Cell(row: row, column: filled[row], span: span))
                filled[row] += span
            } else {
                cells.append(Cell(row: filled.count, column: 0, span: span))
                filled.append(span)
            }
        }
        return Placement(cells: cells, rowCount: filled.count)
    }

    /// Each row is as tall as its tallest item, and at least `minRowHeight`. `itemHeights` follows the
    /// order of `placement.cells`.
    public static func rows(
        of placement: Placement,
        itemHeights: [CGFloat],
        minRowHeight: CGFloat,
        spacing: CGFloat
    ) -> Rows {
        var heights = Array(repeating: minRowHeight, count: placement.rowCount)
        for (cell, height) in zip(placement.cells, itemHeights) {
            heights[cell.row] = max(heights[cell.row], height)
        }
        var offsets: [CGFloat] = []
        var y: CGFloat = 0
        for height in heights {
            offsets.append(y)
            y += height + spacing
        }
        return Rows(offsets: offsets, heights: heights, totalHeight: heights.isEmpty ? 0 : y - spacing)
    }

    public func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? idealWidth
        return CGSize(width: width, height: measure(width: width, subviews: subviews).rows.totalHeight)
    }

    public func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let metrics = measure(width: bounds.width, subviews: subviews)
        for (index, cell) in metrics.placement.cells.enumerated() {
            subviews[index].place(
                at: CGPoint(
                    x: bounds.minX + CGFloat(cell.column) * (metrics.columnWidth + spacing),
                    y: bounds.minY + metrics.rows.offsets[cell.row]
                ),
                anchor: .topLeading,
                proposal: ProposedViewSize(width: metrics.width(of: cell), height: metrics.rows.heights[cell.row])
            )
        }
    }

    /// The width when the parent doesn't offer one: every column at its minimum.
    private var idealWidth: CGFloat {
        let columns = CGFloat(max(1, maxColumns))
        return minColumnWidth * columns + spacing * (columns - 1)
    }

    private struct Metrics {
        var columnWidth: CGFloat
        var spacing: CGFloat
        var placement: Placement
        var rows: Rows

        func width(of cell: Cell) -> CGFloat {
            columnWidth * CGFloat(cell.span) + spacing * CGFloat(cell.span - 1)
        }
    }

    private func measure(width: CGFloat, subviews: Subviews) -> Metrics {
        var columns = columnCount(for: width)
        if balancesRows, subviews.allSatisfy({ $0[GridSpanKey.self].resolved(in: columns) == 1 }) {
            columns = Self.balancedColumnCount(items: subviews.count, fitting: columns)
        }
        let columnWidth = max(0, (width - spacing * CGFloat(columns - 1)) / CGFloat(columns))
        let spans = subviews.map { $0[GridSpanKey.self].resolved(in: columns) }
        let placement = Self.placement(for: spans, columns: columns)
        var metrics = Metrics(
            columnWidth: columnWidth,
            spacing: spacing,
            placement: placement,
            rows: Rows(offsets: [], heights: [], totalHeight: 0)
        )
        let heights = zip(subviews, placement.cells).map { subview, cell in
            subview.sizeThatFits(ProposedViewSize(width: metrics.width(of: cell), height: nil)).height
        }
        metrics.rows = Self.rows(of: placement, itemHeights: heights, minRowHeight: minRowHeight, spacing: spacing)
        return metrics
    }
}

extension SpanGrid {
    /// The dashboard's grid: up to four columns, each at least the theme's minimum width. Larger text
    /// widens the minimum by `textScale`, so card titles keep their room and fewer columns fit.
    public static func dashboard(_ theme: Theme, compact: Bool, textScale: CGFloat = 1) -> SpanGrid {
        SpanGrid(
            minColumnWidth: theme.metrics.dashboardColumnMinWidth(compact: compact) * max(1, textScale),
            spacing: theme.spacing.gutter(compact: compact),
            maxColumns: 4,
            minRowHeight: theme.metrics.dashboardRowMinHeight
        )
    }
}
