import Core
import SwiftUI

/// The colours of the app outside the reader (Settings › Appearance), as the reader's page colours: follow the
/// iPhone, light, sepia, dark, or the user's own background and text. The reader keeps its own page colour. See
/// docs/UI_SPEC.md#appearance.
enum AppAppearance: String, CaseIterable, Identifiable {
    case system, white, sepia, dark, custom

    static let storageKey = "appAppearance"
    /// The *Custom* colours, packed `0xRRGGBB`, kept while another appearance is chosen.
    static let customBackgroundKey = "appCustomBackground"
    static let customTextKey = "appCustomText"

    var id: Self { self }

    var title: LocalizedStringKey {
        switch self {
        case .system: "System"
        case .white: "White"
        case .sepia: "Sepia"
        case .dark: "Dark"
        case .custom: "Custom"
        }
    }

    /// The colours to draw with, or nil for the system's own (*System*, *White*, and *Dark*).
    func palette(customBackground: Int, customText: Int) -> AppPalette? {
        switch self {
        case .system, .white, .dark: nil
        case .sepia: .sepia
        case .custom: AppPalette(background: customBackground, text: customText)
        }
    }

    /// Light or dark for the system's own parts (bars, menus, alerts, the keyboard), or nil to follow the iPhone.
    func colorScheme(palette: AppPalette?) -> ColorScheme? {
        switch self {
        case .system: nil
        case .white: .light
        case .dark: .dark
        case .sepia, .custom: palette?.isDark == true ? .dark : .light
        }
    }
}

extension EnvironmentValues {
    /// The *Sepia* or *Custom* colours, or nil to use the system's. The reader sets it to nil for its own controls.
    @Entry var appPalette: AppPalette? = nil
}

extension Color {
    /// A colour packed `0xRRGGBB`.
    init(rgb: Int) {
        self.init(
            .sRGB,
            red: Double((rgb >> 16) & 0xFF) / 255,
            green: Double((rgb >> 8) & 0xFF) / 255,
            blue: Double(rgb & 0xFF) / 255
        )
    }
}

/// Applies the chosen appearance to everything below: the palette, light or dark, and the button colour.
struct AppAppearanceModifier: ViewModifier {
    @AppStorage(AppAppearance.storageKey) private var appearance = AppAppearance.system
    @AppStorage(AppAppearance.customBackgroundKey) private var customBackground = CustomPageColours.initial.background
    @AppStorage(AppAppearance.customTextKey) private var customText = CustomPageColours.initial.text

    private var palette: AppPalette? {
        appearance.palette(customBackground: customBackground, customText: customText)
    }

    func body(content: Content) -> some View {
        content
            .accessibleTint()
            .environment(\.appPalette, palette)
            .preferredColorScheme(appearance.colorScheme(palette: palette))
    }
}

extension View {
    /// The background and text colour of a screen (a list, form, or scroll view) in the chosen appearance. Lists
    /// and forms also need `ThemedRows` around their content.
    func themedScreen() -> some View {
        modifier(ThemedScreenModifier())
    }
}

struct ThemedScreenModifier: ViewModifier {
    @Environment(\.appPalette) private var palette

    func body(content: Content) -> some View {
        // The same modifiers either way, so changing the appearance doesn't rebuild the screen.
        content
            .scrollContentBackground(palette == nil ? .automatic : .hidden)
            .background(palette.map { Color(rgb: $0.background) } ?? Color.clear)
            .foregroundStyle(palette.map { AnyShapeStyle(Color(rgb: $0.text)) } ?? AnyShapeStyle(.primary))
    }
}

/// A list's or form's rows in the chosen appearance's row colour (or the system's). Wrap the content of a `List` or
/// `Form`; a row that sets its own background keeps it. A plain list's rows are the screen's colour, as iOS's are.
struct ThemedRows<Content: View>: View {
    @Environment(\.appPalette) private var palette
    private let plain: Bool
    private let content: Content

    init(plain: Bool = false, @ViewBuilder content: () -> Content) {
        self.plain = plain
        self.content = content()
    }

    var body: some View {
        Group { content }
            .listRowBackground(palette.map { Color(rgb: plain ? $0.background : $0.rowBackground) })
    }
}

/// Settings › Appearance: the colours of the app outside the reader.
struct AppearanceView: View {
    @AppStorage(AppAppearance.storageKey) private var appearance = AppAppearance.system
    @AppStorage(AppAppearance.customBackgroundKey) private var customBackground = CustomPageColours.initial.background
    @AppStorage(AppAppearance.customTextKey) private var customText = CustomPageColours.initial.text

    var body: some View {
        Form {
            ThemedRows {
                Section {
                    Picker("Appearance", selection: $appearance) {
                        ForEach(AppAppearance.allCases) { option in
                            Text(option.title).tag(option)
                        }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                    if appearance == .custom {
                        ColorPicker("Background", selection: colour($customBackground), supportsOpacity: false)
                        ColorPicker("Text", selection: colour($customText), supportsOpacity: false)
                    }
                } footer: {
                    if appearance == .custom {
                        ReaderContrastNote(
                            colours: CustomPageColours(background: customBackground, text: customText)
                        )
                    } else {
                        Text("The library and settings. Books keep the page colour chosen in the reader.")
                            .foregroundStyle(.secondaryText)
                    }
                }
            }
        }
        .themedScreen()
        .navigationTitle("Appearance")
    }

    private func colour(_ packed: Binding<Int>) -> Binding<Color> {
        Binding {
            Color(rgb: packed.wrappedValue)
        } set: { colour in
            packed.wrappedValue = CustomPageColours.packed(colour)
        }
    }
}
