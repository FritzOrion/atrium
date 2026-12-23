import CoreGraphics
import Testing

@testable import DesignSystem

@Suite("Flow stack")
struct FlowStackTests {
    private func lines(_ widths: [CGFloat], maxWidth: CGFloat, spacing: CGFloat = 10) -> [[Int]] {
        FlowStack.lines(for: widths, maxWidth: maxWidth, spacing: spacing).map { Array($0.items) }
    }

    @Test("Items fill a line, then wrap in order")
    func wraps() {
        #expect(lines([100, 100, 100], maxWidth: 400) == [[0, 1, 2]])
        #expect(lines([100, 100, 100], maxWidth: 250) == [[0, 1], [2]])
        #expect(lines([100, 100, 100], maxWidth: 50) == [[0], [1], [2]])
        #expect(lines([60, 200, 60, 60], maxWidth: 280) == [[0, 1], [2, 3]])
    }

    @Test("A line that fits exactly doesn't wrap, even after rounding")
    func exactFit() {
        #expect(lines([120, 120], maxWidth: 250) == [[0, 1]])
        #expect(lines([120, 120], maxWidth: 249.7) == [[0, 1]])
        #expect(lines([120, 120], maxWidth: 249) == [[0], [1]])
    }

    @Test("An item wider than a line gets a line of its own")
    func wideItem() {
        #expect(lines([40, 300, 40], maxWidth: 250) == [[0], [1], [2]])
    }

    @Test("A line's width counts the spacing between its items")
    func widths() {
        let result = FlowStack.lines(for: [100, 50, 200], maxWidth: 250, spacing: 10)
        #expect(result.map(\.width) == [160, 200])
    }

    @Test("No items, no lines; no width limit, one line")
    func edges() {
        #expect(FlowStack.lines(for: [], maxWidth: 100, spacing: 8).isEmpty)
        #expect(lines([500, 500, 500], maxWidth: .infinity) == [[0, 1, 2]])
    }
}
