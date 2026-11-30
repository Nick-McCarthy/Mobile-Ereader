import ReadiumNavigator
import SwiftUI

/// The reader's "Aa" drawer (P5.3–P5.4): a Font tab and a Layout tab. Every change shows in the book at once and is
/// kept for every book. See docs/READER.md#aa-drawer.
struct ReaderSettingsSheet: View {
    let model: ReaderPreferencesModel
    @Environment(\.dismiss) private var dismiss
    @State private var tab = Tab.font

    enum Tab: Hashable {
        case font, layout
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Settings", selection: $tab) {
                        Text("Font").tag(Tab.font)
                        Text("Layout").tag(Tab.layout)
                    }
                    .pickerStyle(.segmented)
                    .listRowBackground(SwiftUI.Color.clear)
                    .listRowInsets(EdgeInsets())
                }
                switch tab {
                case .font: ReaderFontSettings(model: model)
                case .layout: ReaderLayoutSettings(model: model)
                }
            }
            .navigationTitle("Text & Layout")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    // An icon: text in the navigation bar doesn't grow with Dynamic Type, which the audit flags.
                    Button("Done", systemImage: "checkmark") { dismiss() }
                }
            }
        }
        .tint(.accessibleAccent)
    }
}

/// Font family, size, and spacing (P5.3).
struct ReaderFontSettings: View {
    let model: ReaderPreferencesModel

    struct FontOption: Identifiable {
        let name: LocalizedStringKey
        let family: FontFamily?
        var id: String { family?.rawValue ?? "" }
    }

    /// The book's own font, the system fonts Readium recommends, and the accessibility fonts Readium bundles.
    static var families: [FontOption] {
        [
            FontOption(name: "Book's Own", family: nil),
            FontOption(name: "Iowan Old Style", family: .iowanOldStyle),
            FontOption(name: "Georgia", family: .georgia),
            FontOption(name: "Palatino", family: .palatino),
            FontOption(name: "Athelas", family: .athelas),
            FontOption(name: "Helvetica Neue", family: .helveticaNeue),
            FontOption(name: "Seravek", family: .seravek),
            FontOption(name: "OpenDyslexic", family: .openDyslexic),
            FontOption(name: "AccessibleDfA", family: .accessibleDfA),
            FontOption(name: "iA Writer Duospace", family: .iaWriterDuospace),
        ]
    }

    var body: some View {
        Section {
            Picker(
                "Font",
                selection: Binding(get: { model.fontFamily }, set: { model.setFontFamily($0) })
            ) {
                ForEach(Self.families) { option in
                    Text(option.name).tag(option.family)
                }
            }
            ReaderStepper("Text Size", id: "text-size", value: model.formatted(\.fontSize)) { up in
                model.step(\.fontSize, up: up)
            }
        } footer: {
            if model.isFixedLayout {
                ReaderSectionNote("This book has a fixed layout, like a printed page, so its text can't be changed.")
            }
        }
        .disabled(model.isFixedLayout)

        Section {
            ReaderStepper("Line Height", id: "line-height", value: model.formatted(\.lineHeight)) {
                model.step(\.lineHeight, up: $0)
            }
            ReaderStepper("Letter Spacing", id: "letter-spacing", value: model.formatted(\.letterSpacing)) {
                model.step(\.letterSpacing, up: $0)
            }
            ReaderStepper("Word Spacing", id: "word-spacing", value: model.formatted(\.wordSpacing)) {
                model.step(\.wordSpacing, up: $0)
            }
            ReaderStepper("Paragraph Spacing", id: "paragraph-spacing", value: model.formatted(\.paragraphSpacing)) {
                model.step(\.paragraphSpacing, up: $0)
            }
        } header: {
            ReaderSectionNote("Spacing")
        }
        .disabled(model.isFixedLayout)

        Section {
            Button("Use the Book's Font Settings") { model.resetFont() }
                .disabled(model.isFixedLayout)
        }
    }
}

/// Page colour, scrolling, alignment, and orientation (P5.4).
struct ReaderLayoutSettings: View {
    let model: ReaderPreferencesModel
    @AppStorage(OrientationLock.storageKey) private var orientation = OrientationLock.automatic

    var body: some View {
        Section {
            Picker(
                "Page Colour",
                selection: Binding(get: { model.pageColour }, set: { model.setPageColour($0) })
            ) {
                ForEach(PageColour.allCases) { colour in
                    Text(colour.title).tag(colour)
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
            if model.pageColour == .custom {
                ColorPicker("Background", selection: customBinding(\.background), supportsOpacity: false)
                ColorPicker("Text", selection: customBinding(\.text), supportsOpacity: false)
            }
        } header: {
            ReaderSectionNote("Page Colour")
        } footer: {
            if model.pageColour == .custom {
                ReaderContrastNote(colours: model.customColours)
            }
        }
        .disabled(model.isFixedLayout)

        Section {
            Toggle(
                "Continuous Scrolling",
                isOn: Binding(get: { model.scroll }, set: { model.setScroll($0) })
            )
            .disabled(!model.canScroll)
        }

        Section {
            Picker(
                "Alignment",
                selection: Binding(get: { model.alignment }, set: { model.setAlignment($0) })
            ) {
                ForEach(ReaderAlignment.allCases) { alignment in
                    Text(alignment.title).tag(alignment)
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
            Toggle("Hyphenation", isOn: Binding(get: { model.hyphens }, set: { model.setHyphens($0) }))
                .disabled(model.alignment == .publisher)
        } header: {
            ReaderSectionNote("Alignment")
        }
        .disabled(model.isFixedLayout)

        Section {
            Picker("Orientation", selection: $orientation) {
                ForEach(OrientationLock.allCases) { lock in
                    Text(lock.title).tag(lock)
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } header: {
            ReaderSectionNote("Orientation")
        } footer: {
            ReaderSectionNote("Applies while a book is open.")
        }
        .onChange(of: orientation) { _, lock in OrientationController.apply(lock) }
    }

    private func customBinding(_ keyPath: WritableKeyPath<CustomPageColours, Int>) -> Binding<SwiftUI.Color> {
        Binding {
            CustomPageColours.colour(model.customColours[keyPath: keyPath])
        } set: { colour in
            var colours = model.customColours
            colours[keyPath: keyPath] = CustomPageColours.packed(colour)
            model.setCustomColours(colours)
        }
    }
}

/// How readable the custom colours are: the contrast, with a warning below the 4.5:1 WCAG asks of body text.
struct ReaderContrastNote: View {
    let colours: CustomPageColours

    var body: some View {
        let ratio = colours.contrast.formatted(.number.precision(.fractionLength(1)))
        if colours.isReadable {
            Text("Contrast \(ratio):1.")
                .foregroundStyle(.secondaryText)
                .accessibilityIdentifier("reader-contrast")
        } else {
            Label {
                Text("Low contrast (\(ratio):1): the text may be hard to read. Aim for 4.5:1 or more.")
            } icon: {
                Image(systemName: "exclamationmark.triangle")
            }
            .foregroundStyle(.secondaryText)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("reader-contrast")
        }
    }
}

/// A section header or footer in the accessible secondary colour: the system grey falls just short of the contrast
/// the audit asks for.
struct ReaderSectionNote: View {
    let text: LocalizedStringKey

    init(_ text: LocalizedStringKey) {
        self.text = text
    }

    var body: some View {
        Text(text).foregroundStyle(.secondaryText)
    }
}

/// A setting stepped up and down, showing its value, or "Book's Own" until it's changed. The name and value are
/// texts of their own beside the stepper, which VoiceOver reads as "Text Size", "110%"; the stepper's buttons get
/// the identifier plus "-Increment" and "-Decrement".
struct ReaderStepper: View {
    let title: LocalizedStringKey
    let id: String
    let value: String?
    let step: (_ up: Bool) -> Void

    init(_ title: LocalizedStringKey, id: String, value: String?, step: @escaping (_ up: Bool) -> Void) {
        self.title = title
        self.id = id
        self.value = value
        self.step = step
    }

    private var valueText: Text {
        if let value { Text(value) } else { Text("Book's Own") }
    }

    var body: some View {
        HStack {
            VStack(alignment: .leading) {
                Text(title)
                valueText
                    .foregroundStyle(.secondaryText)
                    .accessibilityIdentifier("reader-\(id)-value")
            }
            Spacer()
            Stepper(title, onIncrement: { step(true) }, onDecrement: { step(false) })
                .labelsHidden()
                .accessibilityValue(valueText)
                .accessibilityIdentifier("reader-\(id)")
        }
    }
}
