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
            ReaderStepper("Text Size", value: model.formatted(\.fontSize)) { up in
                model.step(\.fontSize, up: up)
            }
        } footer: {
            if model.isFixedLayout {
                Text("This book has a fixed layout, like a printed page, so its text can't be changed.")
            }
        }
        .disabled(model.isFixedLayout)

        Section("Spacing") {
            ReaderStepper("Line Height", value: model.formatted(\.lineHeight)) {
                model.step(\.lineHeight, up: $0)
            }
            ReaderStepper("Letter Spacing", value: model.formatted(\.letterSpacing)) {
                model.step(\.letterSpacing, up: $0)
            }
            ReaderStepper("Word Spacing", value: model.formatted(\.wordSpacing)) {
                model.step(\.wordSpacing, up: $0)
            }
            ReaderStepper("Paragraph Spacing", value: model.formatted(\.paragraphSpacing)) {
                model.step(\.paragraphSpacing, up: $0)
            }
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
        Section("Page Colour") {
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
        }
        .disabled(model.isFixedLayout)

        Section {
            Toggle(
                "Continuous Scrolling",
                isOn: Binding(get: { model.scroll }, set: { model.setScroll($0) })
            )
            .disabled(!model.canScroll)
        }

        Section("Alignment") {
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
            Text("Orientation")
        } footer: {
            Text("Applies while a book is open.")
        }
        .onChange(of: orientation) { _, lock in OrientationController.apply(lock) }
    }
}

/// A setting stepped up and down, showing its value, or "Book's Own" until it's changed.
struct ReaderStepper: View {
    let title: LocalizedStringKey
    let value: String?
    let step: (_ up: Bool) -> Void

    init(_ title: LocalizedStringKey, value: String?, step: @escaping (_ up: Bool) -> Void) {
        self.title = title
        self.value = value
        self.step = step
    }

    var body: some View {
        Stepper {
            LabeledContent(title) {
                if let value { Text(value) } else { Text("Book's Own") }
            }
        } onIncrement: {
            step(true)
        } onDecrement: {
            step(false)
        }
    }
}
