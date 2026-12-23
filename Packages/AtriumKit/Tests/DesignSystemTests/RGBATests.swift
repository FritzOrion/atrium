import Testing

@testable import DesignSystem

@Suite("RGBA math")
struct RGBATests {
    @Test("Hex values map to channels")
    func hex() {
        let color = RGBA(hex: 0xFF8000)
        #expect(color.red == 1)
        #expect(abs(color.green - 128 / 255) < 1e-9)
        #expect(color.blue == 0)
        #expect(color.alpha == 1)
        #expect(color.description == "#FF8000")
        #expect(RGBA.white(0.14).description == "#FFFFFF @ 14%")
    }

    @Test("WCAG luminance and contrast")
    func luminanceAndContrast() {
        #expect(RGBA(hex: 0xFFFFFF).relativeLuminance == 1)
        #expect(RGBA(hex: 0x000000).relativeLuminance == 0)
        #expect(abs(RGBA.contrast(.white(1), .black(1)) - 21) < 1e-9)
        #expect(RGBA.contrast(RGBA(hex: 0x777777), RGBA(hex: 0x777777)) == 1)
        // A known pair: #767676 on white is the classic 4.54:1.
        #expect(abs(RGBA.contrast(RGBA(hex: 0x767676), .white(1)) - 4.54) < 0.01)
    }

    @Test("Source-over compositing")
    func over() {
        let half = RGBA.white(0.5).over(.black(1))
        #expect(half.red == 0.5 && half.green == 0.5 && half.blue == 0.5)
        #expect(half.alpha == 1)
        let unchanged = RGBA(hex: 0x3366CC).over(.black(1))
        #expect(unchanged == RGBA(hex: 0x3366CC))
        let onClear = RGBA.white(0.4).over(RGBA(red: 0, green: 0, blue: 0, alpha: 0))
        #expect(onClear == .white(0.4))
    }

    @Test("Mixing is linear in sRGB and clamps the amount")
    func mixing() {
        let quarter = RGBA.black(1).mixed(with: .white(1), by: 0.25)
        #expect(quarter.red == 0.25 && quarter.green == 0.25 && quarter.blue == 0.25)
        #expect(RGBA.black(1).mixed(with: .white(1), by: 2) == .white(1))
        #expect(RGBA.black(1).mixed(with: .white(1), by: -1) == .black(1))
    }
}
