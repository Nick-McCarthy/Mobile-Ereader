import Foundation

/// WCAG 2 contrast between two sRGB colours packed as `0xRRGGBB` (Readium's `Color.rawValue`), for the reader's
/// custom page colour (P5.4a): the drawer warns when the text would be hard to read on its background.
public enum ColourContrast {
    /// The contrast WCAG asks of body text (level AA).
    public static let minimumForText = 4.5

    /// From 1 (the same colour) to 21 (black on white), in either order.
    public static func ratio(_ first: Int, _ second: Int) -> Double {
        let a = luminance(first)
        let b = luminance(second)
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }

    /// Relative luminance, 0 (black) to 1 (white).
    public static func luminance(_ rgb: Int) -> Double {
        func channel(_ shift: Int) -> Double {
            let value = Double((rgb >> shift) & 0xFF) / 255
            return value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * channel(16) + 0.7152 * channel(8) + 0.0722 * channel(0)
    }

    /// Packs colour components (0…1; values outside are clamped) as `0xRRGGBB`.
    public static func packed(red: Double, green: Double, blue: Double) -> Int {
        func byte(_ value: Double) -> Int {
            Int((min(max(value, 0), 1) * 255).rounded())
        }
        return (byte(red) << 16) | (byte(green) << 8) | byte(blue)
    }
}
