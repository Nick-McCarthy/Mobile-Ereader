import Core
import Testing

@Suite("ColourContrast")
struct ColourContrastTests {
    @Test("Black on white is 21:1, either way round; a colour on itself is 1:1")
    func extremes() {
        #expect(abs(ColourContrast.ratio(0x000000, 0xFFFFFF) - 21) < 0.001)
        #expect(abs(ColourContrast.ratio(0xFFFFFF, 0x000000) - 21) < 0.001)
        #expect(abs(ColourContrast.ratio(0x7F3A99, 0x7F3A99) - 1) < 0.001)
    }

    @Test(
        "Known pairs fall either side of the 4.5:1 text minimum",
        arguments: [
            (0x777777, 0xFFFFFF, false),  // 4.48:1, the classic near miss
            (0x767676, 0xFFFFFF, true),  // 4.54:1
            (0x2B2B2B, 0xFAF4E8, true),
            (0xFFFF00, 0xFFFFFF, false),
        ]
    )
    func meetsMinimum(text: Int, background: Int, passes: Bool) {
        #expect((ColourContrast.ratio(text, background) >= ColourContrast.minimumForText) == passes)
    }

    @Test("Components are clamped and rounded when packed")
    func packing() {
        #expect(ColourContrast.packed(red: 1, green: 0, blue: 0) == 0xFF0000)
        #expect(ColourContrast.packed(red: 1.2, green: -0.1, blue: 0.5) == 0xFF0080)
    }
}
