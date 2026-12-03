import Core
import Testing

@Suite("AppPalette")
struct AppPaletteTests {
    @Test("Mixing goes channel by channel, and clamps the amount")
    func mixing() {
        #expect(AppPalette.mix(0x000000, 0xFFFFFF, 0) == 0x000000)
        #expect(AppPalette.mix(0x000000, 0xFFFFFF, 1) == 0xFFFFFF)
        #expect(AppPalette.mix(0x000000, 0xFFFFFF, 0.5) == 0x808080)
        #expect(AppPalette.mix(0xFF0000, 0x0000FF, 0.25) == 0xBF0040)
        #expect(AppPalette.mix(0x102030, 0xFFFFFF, 2) == 0xFFFFFF)
        #expect(AppPalette.mix(0x102030, 0xFFFFFF, -1) == 0x102030)
    }

    @Test(
        "Every derived colour reads on both backgrounds when the chosen pair does",
        arguments: [
            (0xFAF4E8, 0x121212),  // sepia
            (0xFFFFFF, 0x000000),
            (0x000000, 0xFFFFFF),
            (0x1B2A49, 0xF0E6D2),  // navy and cream
            (0xE8F5E9, 0x1B5E20),  // pale and dark green
            (0x767676, 0x000000),  // a mid grey: close to the line
        ]
    )
    func derivedColoursRead(background: Int, text: Int) {
        let palette = AppPalette(background: background, text: text)
        for colour in [palette.text, palette.secondaryText, palette.accent, palette.destructive] {
            for surface in [palette.background, palette.rowBackground] {
                let ratio = ColourContrast.ratio(colour, surface)
                #expect(
                    ratio >= ColourContrast.minimumForText,
                    "#\(String(colour, radix: 16)) on #\(String(surface, radix: 16)) is \(ratio):1"
                )
            }
        }
    }

    @Test("Light backgrounds are light, dark ones dark")
    func darkness() {
        #expect(!AppPalette.sepia.isDark)
        #expect(!AppPalette(background: 0xFFFFFF, text: 0x000000).isDark)
        #expect(AppPalette(background: 0x000000, text: 0xFFFFFF).isDark)
        #expect(AppPalette(background: 0x1B2A49, text: 0xF0E6D2).isDark)
    }

    @Test("Secondary text is lighter than the text, but never past what reads")
    func secondaryText() {
        let palette = AppPalette(background: 0xFFFFFF, text: 0x000000)
        #expect(palette.secondaryText == AppPalette.mix(0x000000, 0xFFFFFF, 0.25))
        // Grey on white at 4.6:1 has no room to be lightened.
        let tight = AppPalette(background: 0xFFFFFF, text: 0x757575)
        #expect(tight.secondaryText == tight.text)
    }

    @Test("Colours that wouldn't read fall back to the text colour")
    func fallBack() {
        // Yellow text on white doesn't read, so nor would anything lighter; the blue still does.
        let yellow = AppPalette(background: 0xFFFFFF, text: 0xFFFF00)
        #expect(yellow.secondaryText == yellow.text)
        #expect(yellow.accent == 0x005CCC)
        // A mid blue background: neither of the app's blues nor its reds read on it, so buttons use the text colour.
        let blue = AppPalette(background: 0x3366CC, text: 0xFFFFFF)
        #expect(blue.isDark)
        #expect(blue.accent == 0xFFFFFF)
        #expect(blue.destructive == 0xFFFFFF)
    }

    @Test("Rows are lighter than a light background, unless the text wouldn't read on them")
    func rows() {
        #expect(AppPalette.sepia.rowBackground == AppPalette.mix(0xFAF4E8, 0xFFFFFF, 0.6))
        #expect(AppPalette(background: 0x000000, text: 0xFFFFFF).rowBackground == 0x141414)
        // White text on a mid grey (5.1:1): lighter rows would take it under 4.5:1.
        let grey = AppPalette(background: 0x6E6E6E, text: 0xFFFFFF)
        #expect(grey.isDark)
        #expect(grey.rowBackground == grey.background)
    }
}
