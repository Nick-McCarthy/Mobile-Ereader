import Foundation

/// The colours of the app's screens outside the reader for a chosen background and text colour (Settings ›
/// Appearance: *Sepia* and *Custom*), packed `0xRRGGBB`. Secondary text and the button colours are derived from the
/// two, each keeping the 4.5:1 WCAG asks of text against both backgrounds where it can, and falling back to the text
/// colour where it can't. See docs/UI_SPEC.md#appearance.
public struct AppPalette: Equatable, Sendable {
    /// Readium's sepia page and text, so the app matches the reader's *Sepia*.
    public static let sepia = AppPalette(background: 0xFAF4E8, text: 0x121212)

    /// Behind each screen.
    public let background: Int
    /// Grouped rows and cards, set off from the background: lighter on a light one (as iOS's white rows on grey), a
    /// touch lighter on a dark one. If that would leave the text unreadable on them, they're the background.
    public let rowBackground: Int
    public let text: Int
    public let secondaryText: Int
    /// Buttons, links, and controls.
    public let accent: Int
    /// Destructive buttons (*Unlink*, *Delete All App Data*).
    public let destructive: Int
    /// Whether the background is dark, so the system's own parts (bars, menus, alerts, the keyboard) are made dark
    /// to match: whichever of white or black text reads better on it.
    public let isDark: Bool

    public init(background: Int, text: Int) {
        let isDark = ColourContrast.ratio(background, 0xFFFFFF) > ColourContrast.ratio(background, 0x000000)
        var rowBackground = Self.mix(background, 0xFFFFFF, isDark ? 0.08 : 0.6)
        if ColourContrast.ratio(text, rowBackground) < ColourContrast.minimumForText,
            ColourContrast.ratio(text, background) >= ColourContrast.minimumForText
        {
            rowBackground = background
        }
        let surfaces = [background, rowBackground]
        let readable: (Int) -> Bool = { colour in
            surfaces.allSatisfy { ColourContrast.ratio(colour, $0) >= ColourContrast.minimumForText }
        }
        // Up to a quarter of the way to the background, like the app's 75% secondary text, but no further than
        // still reads.
        let secondary = [0.25, 0.2, 0.15, 0.1, 0.05].map { Self.mix(text, background, $0) }
        // The app's accessible blue and red (as on the system backgrounds), the dark-mode one first on a dark
        // background.
        let accents = isDark ? [0x66A8FF, 0x005CCC] : [0x005CCC, 0x66A8FF]
        let destructives = isDark ? [0xFF736B, 0xBF1A1A] : [0xBF1A1A, 0xFF736B]

        self.background = background
        self.rowBackground = rowBackground
        self.text = text
        self.isDark = isDark
        secondaryText = secondary.first(where: readable) ?? text
        accent = accents.first(where: readable) ?? text
        destructive = destructives.first(where: readable) ?? text
    }

    /// `amount` (0…1) of the way from one colour to another, channel by channel.
    public static func mix(_ from: Int, _ to: Int, _ amount: Double) -> Int {
        func channel(_ shift: Int) -> Int {
            let start = Double((from >> shift) & 0xFF)
            let end = Double((to >> shift) & 0xFF)
            return Int((start + (end - start) * min(max(amount, 0), 1)).rounded())
        }
        return (channel(16) << 16) | (channel(8) << 8) | channel(0)
    }
}
