import Core
import SwiftUI
import UIKit

// The app's text and button colours. Each one uses the Settings › Appearance palette when *Sepia* or *Custom* is
// chosen (`appPalette` in the environment), and otherwise the system colours below, which meet 4.5:1 in light and
// dark mode. See docs/UI_SPEC.md#appearance.

extension ShapeStyle where Self == SecondaryTextStyle {
    /// Secondary text that still meets the 4.5:1 contrast ratio at small sizes, in light and dark mode.
    /// The system `.secondary` falls just short, and the accessibility audit flags it (audit A1.9).
    static var secondaryText: SecondaryTextStyle { SecondaryTextStyle() }
}

extension ShapeStyle where Self == AccessibleAccentStyle {
    /// The app's tint: a blue that meets 4.5:1 as text on grouped backgrounds in light and dark mode.
    /// The system blue falls just short in light mode, and the accessibility audit flags button text.
    static var accessibleAccent: AccessibleAccentStyle { AccessibleAccentStyle() }
}

extension ShapeStyle where Self == AccessibleDestructiveStyle {
    /// Destructive button text (*Unlink*, *Cancel Sync*) that meets 4.5:1 in light and dark mode; the system red
    /// falls short on grouped backgrounds.
    static var accessibleDestructive: AccessibleDestructiveStyle { AccessibleDestructiveStyle() }
}

struct SecondaryTextStyle: ShapeStyle {
    func resolve(in environment: EnvironmentValues) -> Color {
        if let palette = environment.appPalette { return Color(rgb: palette.secondaryText) }
        return Color.primary.opacity(0.75)
    }
}

struct AccessibleAccentStyle: ShapeStyle {
    func resolve(in environment: EnvironmentValues) -> Color {
        if let palette = environment.appPalette { return Color(rgb: palette.accent) }
        return Color(uiColor: .accessibleAccent)
    }
}

struct AccessibleDestructiveStyle: ShapeStyle {
    func resolve(in environment: EnvironmentValues) -> Color {
        if let palette = environment.appPalette { return Color(rgb: palette.destructive) }
        return Color(uiColor: .accessibleDestructive)
    }
}

extension UIColor {
    /// The system-colour version of `.accessibleAccent`.
    static var accessibleAccent: UIColor {
        UIColor { traits in
            traits.userInterfaceStyle == .dark
                ? UIColor(red: 0.40, green: 0.66, blue: 1.00, alpha: 1)
                : UIColor(red: 0.00, green: 0.36, blue: 0.80, alpha: 1)
        }
    }

    /// The system-colour version of `.accessibleDestructive`.
    static var accessibleDestructive: UIColor {
        UIColor { traits in
            traits.userInterfaceStyle == .dark
                ? UIColor(red: 1.00, green: 0.45, blue: 0.42, alpha: 1)
                : UIColor(red: 0.75, green: 0.10, blue: 0.10, alpha: 1)
        }
    }
}

extension View {
    /// Tints controls with `.accessibleAccent`.
    func accessibleTint() -> some View {
        tint(AccessibleAccentStyle())
    }
}

/// A label and value row whose value uses the accessible secondary style (the system's falls just short).
struct InfoRow: View {
    let label: LocalizedStringKey
    let value: String

    var body: some View {
        LabeledContent {
            Text(value).foregroundStyle(.secondaryText)
        } label: {
            Text(label)
        }
        // One VoiceOver element ("Version, 0.1.0"): a bare value such as a version number isn't a readable label.
        .accessibilityElement(children: .combine)
    }
}
