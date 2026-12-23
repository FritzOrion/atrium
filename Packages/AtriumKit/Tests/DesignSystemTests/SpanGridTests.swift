import CoreGraphics
import Testing

@testable import DesignSystem

@Suite("Span grid")
struct SpanGridTests {
    /// The Today cards in order: agenda, top 3, habits, important, readiness, check-in, news, brain, weather.
    static let today = [2, 1, 1, 2, 1, 1, 2, 1, 1]

    /// The items in each row, left to right.
    private func rows(_ spans: [Int], columns: Int) -> [[Int]] {
        let placement = SpanGrid.placement(for: spans, columns: columns)
        return (0..<placement.rowCount).map { row in
            placement.cells.enumerated()
                .filter { $0.element.row == row }
                .sorted { $0.element.column < $1.element.column }
                .map(\.offset)
        }
    }

    @Test("Four columns match the approved mockup")
    func fourColumns() {
        #expect(rows(Self.today, columns: 4) == [[0, 1, 2], [3, 4, 5], [6, 7, 8]])
    }

    @Test("Three columns fill the gap a wide card leaves")
    func threeColumns() {
        // Brain moves up beside check-in instead of leaving a hole before news.
        #expect(rows(Self.today, columns: 3) == [[0, 1], [2, 3], [4, 5, 7], [6, 8]])
    }

    @Test("Two columns and one column keep the order")
    func narrow() {
        #expect(rows(Self.today, columns: 2) == [[0], [1, 2], [3], [4, 5], [6], [7, 8]])
        #expect(rows(Self.today, columns: 1) == (0..<9).map { [$0] })
    }

    @Test("The row count includes rows the last item skipped past")
    func rowCountWhenTheLastItemMovesUp() {
        // The last card fills the gap in the first row, so it isn't in the last row.
        let placement = SpanGrid.placement(for: [2, 2, 1], columns: 3)
        #expect(placement.cells.map(\.row) == [0, 1, 0])
        #expect(placement.rowCount == 2)
        // The same happens to Today without its last card, at three columns.
        let withoutWeather = SpanGrid.placement(for: Array(Self.today.dropLast()), columns: 3)
        #expect(withoutWeather.rowCount == 4)
        #expect(withoutWeather.cells.last?.row == 2)
    }

    @Test("Every placement's rows cover its cells", arguments: 1...5)
    func rowsCoverCells(columns: Int) {
        // Every prefix of a mixed list, so the last item lands in every possible place.
        let spans = [3, 1, 2, 2, 1, 1, 4, 1, 2, 1, 1, 1, 2, 2, 1]
        for count in 0...spans.count {
            let placement = SpanGrid.placement(for: Array(spans.prefix(count)), columns: columns)
            #expect(placement.cells.allSatisfy { $0.row < placement.rowCount })
            let lastRow = placement.cells.map(\.row).max() ?? -1
            #expect(placement.rowCount == lastRow + 1, "\(count) items at \(columns) columns")
        }
    }

    @Test("No row overflows and no cells overlap", arguments: 1...6)
    func noOverlap(columns: Int) {
        let spans = [3, 1, 2, 2, 1, 1, 4, 1, 2, 1, 1, 1]
        let placement = SpanGrid.placement(for: spans, columns: columns)
        var taken = Set<[Int]>()
        for cell in placement.cells {
            #expect(cell.column + cell.span <= columns)
            for column in cell.column..<(cell.column + cell.span) {
                #expect(taken.insert([cell.row, column]).inserted, "two cards share row \(cell.row), column \(column)")
            }
        }
    }

    @Test("Cards move up at most one row")
    func boundedMoves() {
        // Without the limit, the last card would jump back to the gap in the first row.
        let placement = SpanGrid.placement(for: [2, 3, 3, 3, 1], columns: 3)
        #expect(placement.cells.map(\.row) == [0, 1, 2, 3, 4])
    }

    @Test("Spans clamp to the column count")
    func clamping() {
        #expect(GridSpan.full.resolved(in: 3) == 3)
        #expect(GridSpan.columns(5).resolved(in: 2) == 2)
        #expect(GridSpan.columns(0).resolved(in: 2) == 1)
        #expect(SpanGrid.placement(for: [9], columns: 2).cells == [SpanGrid.Cell(row: 0, column: 0, span: 2)])
        #expect(SpanGrid.placement(for: [], columns: 3) == SpanGrid.Placement(cells: [], rowCount: 0))
    }

    @Test("Rows are as tall as their tallest item, and at least the minimum")
    func rowHeights() {
        let placement = SpanGrid.placement(for: [2, 2, 1], columns: 3)
        let rows = SpanGrid.rows(of: placement, itemHeights: [100, 180, 220], minRowHeight: 150, spacing: 16)
        // Row 0 holds items 0 and 2; row 1 holds item 1.
        #expect(rows.heights == [220, 180])
        #expect(rows.offsets == [0, 236])
        #expect(rows.totalHeight == 416)
        let empty = SpanGrid.rows(of: .init(cells: [], rowCount: 0), itemHeights: [], minRowHeight: 150, spacing: 16)
        #expect(empty == SpanGrid.Rows(offsets: [], heights: [], totalHeight: 0))
    }

    @Test("Column count follows the width")
    func columnCount() {
        let grid = SpanGrid(minColumnWidth: 230, spacing: 16, maxColumns: 4)
        #expect(grid.columnCount(for: 0) == 1)
        #expect(grid.columnCount(for: .infinity) == 1)
        #expect(grid.columnCount(for: .nan) == 1)
        #expect(grid.columnCount(for: 229) == 1)
        #expect(grid.columnCount(for: 476) == 2)
        #expect(grid.columnCount(for: 475) == 1)
        #expect(grid.columnCount(for: 722) == 3)
        #expect(grid.columnCount(for: 5000) == 4)
    }

    @Test("Column count never traps, even with odd settings")
    func columnCountExtremes() {
        #expect(SpanGrid(minColumnWidth: 0, spacing: 0).columnCount(for: 500) == 4)
        #expect(SpanGrid(minColumnWidth: -50, spacing: 10).columnCount(for: 500) == 4)
        #expect(SpanGrid(minColumnWidth: 150, spacing: 12).columnCount(for: .greatestFiniteMagnitude) == 4)
        #expect(SpanGrid(minColumnWidth: 150, spacing: 12, maxColumns: 0).columnCount(for: 1000) == 1)
    }

    @Test(
        "Balanced rows never leave the last row less than half full",
        arguments: [
            // (items, columns that fit, columns used)
            (4, 3, 2), (4, 4, 4), (4, 5, 5), (5, 3, 3), (5, 4, 3), (12, 5, 4), (12, 3, 3), (3, 2, 2),
            (7, 4, 4), (2, 1, 1), (0, 3, 3), (6, 0, 1),
        ]
    )
    func balancedColumns(items: Int, fitting: Int, expected: Int) {
        #expect(SpanGrid.balancedColumnCount(items: items, fitting: fitting) == expected)
    }

    @Test("Every balanced count fits, and its last row is at least half full")
    func balancedColumnsProperty() {
        for items in 1...40 {
            for fitting in 1...6 {
                let columns = SpanGrid.balancedColumnCount(items: items, fitting: fitting)
                #expect((1...fitting).contains(columns))
                let lastRow = items % columns
                #expect(items <= fitting || lastRow == 0 || 2 * lastRow >= columns)
            }
        }
    }
}
