import Observation
import ReadiumNavigator
import SwiftUI
import UIKit

/// The reader's text and layout settings (P5.3–P5.4): one set for every book, saved as Readium `EPUBPreferences`
/// JSON in UserDefaults. Per-book settings are a later enhancement. See docs/READER.md#aa-drawer.
enum ReaderPreferenceStore {
    static let storageKey = "readerPreferences"

    static func load(from defaults: UserDefaults = .standard) -> EPUBPreferences {
        guard let data = defaults.data(forKey: storageKey),
            let preferences = try? JSONDecoder().decode(EPUBPreferences.self, from: data)
        else { return EPUBPreferences() }
        return preferences
    }

    static func save(_ preferences: EPUBPreferences, to defaults: UserDefaults = .standard) {
        guard let data = try? JSONEncoder().encode(preferences) else { return }
        defaults.set(data, forKey: storageKey)
    }
}

/// Edits the open book's settings with Readium's preferences editor, which knows which settings this book can use.
/// Each change is shown at once (`submitPreferences`) and saved.
@MainActor @Observable
final class ReaderPreferencesModel {
    /// What's saved and shown. Views read the editor through this, so they update when it changes.
    private(set) var preferences: EPUBPreferences
    let editor: EPUBPreferencesEditor
    private let navigator: EPUBNavigatorViewController

    init(navigator: EPUBNavigatorViewController, preferences: EPUBPreferences) {
        self.navigator = navigator
        self.preferences = preferences
        self.editor = navigator.editor(of: preferences)
    }

    /// A fixed-layout book is laid out like a PDF, so its text settings don't apply.
    var isFixedLayout: Bool {
        editor.layout == .fixed
    }

    func change(_ edit: (EPUBPreferencesEditor) -> Void) {
        edit(editor)
        preferences = editor.preferences
        navigator.submitPreferences(preferences)
        ReaderPreferenceStore.save(preferences)
    }

    /// Spacing and alignment only apply once the book's own styles are off, so setting one turns them off.
    func withoutBookStyles(_ edit: (EPUBPreferencesEditor) -> Void) {
        change { editor in
            editor.publisherStyles.set(false)
            edit(editor)
        }
    }

    // MARK: Font

    var fontFamily: FontFamily? {
        preferences.fontFamily
    }

    func setFontFamily(_ family: FontFamily?) {
        change { $0.fontFamily.set(family) }
    }

    /// A range setting's value as the editor formats it ("120%", "1.5"), or nil while it's the book's own.
    func formatted(_ keyPath: KeyPath<EPUBPreferencesEditor, AnyRangePreference<Double>>) -> String? {
        _ = preferences
        let setting = editor[keyPath: keyPath]
        return setting.value.map { setting.format(value: $0) }
    }

    func step(_ keyPath: KeyPath<EPUBPreferencesEditor, AnyRangePreference<Double>>, up: Bool) {
        let edit: (EPUBPreferencesEditor) -> Void = { editor in
            let setting = editor[keyPath: keyPath]
            if up { setting.increment() } else { setting.decrement() }
        }
        // The text size works with the book's styles; the spacings need them off.
        let isFontSize = keyPath == \EPUBPreferencesEditor.fontSize
        if isFontSize { change(edit) } else { withoutBookStyles(edit) }
    }

    /// Back to the book's own font, size, and spacing.
    func resetFont() {
        change { editor in
            editor.fontFamily.clear()
            editor.fontSize.clear()
            editor.lineHeight.clear()
            editor.letterSpacing.clear()
            editor.wordSpacing.clear()
            editor.paragraphSpacing.clear()
            if editor.preferences.textAlign == nil, editor.preferences.hyphens == nil {
                editor.publisherStyles.clear()
            }
        }
    }

    // MARK: Layout

    var pageColour: PageColour {
        PageColour(preferences)
    }

    func setPageColour(_ colour: PageColour) {
        change { editor in
            editor.theme.set(colour.theme)
            editor.backgroundColor.set(colour.backgroundColor)
            editor.textColor.set(nil)
        }
    }

    var scroll: Bool {
        _ = preferences
        return editor.scroll.effectiveValue
    }

    var canScroll: Bool {
        _ = preferences
        return editor.scroll.isEffective
    }

    func setScroll(_ scroll: Bool) {
        change { $0.scroll.set(scroll) }
    }

    var alignment: ReaderAlignment {
        ReaderAlignment(preferences.textAlign)
    }

    func setAlignment(_ alignment: ReaderAlignment) {
        if let value = alignment.textAlign {
            withoutBookStyles { $0.textAlign.set(value) }
        } else {
            change { editor in
                editor.textAlign.clear()
                editor.hyphens.clear()
            }
        }
    }

    var hyphens: Bool {
        _ = preferences
        return editor.hyphens.effectiveValue
    }

    func setHyphens(_ hyphens: Bool) {
        withoutBookStyles { $0.hyphens.set(hyphens) }
    }
}

/// The page colours offered: Readium's three themes, and black for OLED screens (the dark theme on black).
enum PageColour: String, CaseIterable, Identifiable {
    case white, sepia, dark, black

    var id: Self { self }

    var title: LocalizedStringKey {
        switch self {
        case .white: "White"
        case .sepia: "Sepia"
        case .dark: "Dark"
        case .black: "Black"
        }
    }

    var theme: Theme? {
        switch self {
        case .white: nil
        case .sepia: .sepia
        case .dark, .black: .dark
        }
    }

    var backgroundColor: ReadiumNavigator.Color? {
        self == .black ? ReadiumNavigator.Color(hex: "#000000") : nil
    }

    init(_ preferences: EPUBPreferences) {
        switch preferences.theme {
        case .sepia: self = .sepia
        case .dark: self = preferences.backgroundColor == nil ? .dark : .black
        case .light, nil: self = .white
        }
    }
}

/// The alignments offered: the book's own, aligned to the start of the line, or justified.
enum ReaderAlignment: String, CaseIterable, Identifiable {
    case publisher, start, justify

    var id: Self { self }

    var title: LocalizedStringKey {
        switch self {
        case .publisher: "Book's Own"
        case .start: "Start"
        case .justify: "Justified"
        }
    }

    var textAlign: ReadiumNavigator.TextAlignment? {
        switch self {
        case .publisher: nil
        case .start: .start
        case .justify: .justify
        }
    }

    init(_ textAlign: ReadiumNavigator.TextAlignment?) {
        switch textAlign {
        case .justify: self = .justify
        case nil: self = .publisher
        default: self = .start
        }
    }
}

/// The reader's orientation lock (P5.4). App-level, not Readium: it applies only while the reader is open.
enum OrientationLock: String, CaseIterable, Identifiable {
    case automatic, portrait, landscape

    static let storageKey = "readerOrientationLock"

    var id: Self { self }

    var title: LocalizedStringKey {
        switch self {
        case .automatic: "Automatic"
        case .portrait: "Portrait"
        case .landscape: "Landscape"
        }
    }

    var mask: UIInterfaceOrientationMask {
        switch self {
        case .automatic: .allButUpsideDown
        case .portrait: .portrait
        case .landscape: .landscape
        }
    }
}

/// The orientations the app allows now, read by `AppDelegate`. The reader locks them while it's open.
@MainActor
enum OrientationController {
    private(set) static var mask: UIInterfaceOrientationMask = .allButUpsideDown

    static func apply(_ lock: OrientationLock) {
        guard lock.mask != mask else { return }
        mask = lock.mask
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        for scene in scenes {
            var controller = scene.keyWindow?.rootViewController
            while let current = controller {
                current.setNeedsUpdateOfSupportedInterfaceOrientations()
                controller = current.presentedViewController
            }
            scene.requestGeometryUpdate(.iOS(interfaceOrientations: lock.mask), errorHandler: nil)
        }
    }
}

/// Tells iOS which orientations the app allows now (the reader's orientation lock).
final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        supportedInterfaceOrientationsFor window: UIWindow?
    ) -> UIInterfaceOrientationMask {
        OrientationController.mask
    }
}
