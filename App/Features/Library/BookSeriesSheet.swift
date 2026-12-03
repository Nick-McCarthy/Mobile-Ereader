import Persistence
import SwiftUI

/// The long-press menu's *Add to Series* (P3.6): pick a series (or create one) and an optional number in it, or
/// take the book out of its series. Applies on *Save*. See docs/UI_SPEC.md#library.
struct BookSeriesSheet: View {
    let book: Book
    @State private var allSeries: [Series] = []
    /// The series the book was in when the sheet opened, and the one chosen now.
    @State private var current: Series.ID?
    @State private var selected: Series.ID?
    @State private var number = ""
    @State private var naming = false
    @State private var newName = ""
    @State private var errorMessage: String?
    @Environment(\.appEnvironment) private var environment
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                ThemedRows {
                    Section {
                        if allSeries.isEmpty {
                            Text("No series yet.")
                                .foregroundStyle(.secondaryText)
                        }
                        ForEach(allSeries) { series in
                            CheckmarkRow(title: series.name, isChecked: selected == series.id) {
                                selected = selected == series.id ? nil : series.id
                            }
                        }
                        // Text only: with an icon, the audit reports the text as clipped at large sizes.
                        Button("New Series…") {
                            newName = ""
                            naming = true
                        }
                    }
                    if selected != nil {
                        Section {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Number in Series")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondaryText)
                                    .accessibilityHidden(true)
                                TextField("Number in Series", text: $number, prompt: Text("None"))
                                    .keyboardType(.decimalPad)
                            }
                        }
                    }
                    if current != nil {
                        Section {
                            Button("Remove from Series") { save(series: nil) }
                                .foregroundStyle(.accessibleDestructive)
                        }
                    }
                }
            }
            .themedScreen()
            .navigationTitle("Add to Series")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                // Icons: text in the navigation bar doesn't grow with Dynamic Type, which the audit flags.
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", systemImage: "xmark") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", systemImage: "checkmark") { save(series: selected) }
                        .disabled(Self.position(from: number) == .invalid)
                }
            }
            .alert("New Series", isPresented: $naming) {
                TextField("Name", text: $newName)
                Button("Cancel", role: .cancel) {}
                Button("Create") { Task { await create() } }
            }
            .alert(
                "Couldn't Change the Series",
                isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })
            ) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(errorMessage ?? "")
            }
        }
        .accessibleTint()
        .task {
            guard let repository = environment?.repositories.series else { return }
            if let entry = try? await repository.series(containing: book.id) {
                current = entry.series.id
                selected = entry.series.id
                number = entry.position.map(Self.text(for:)) ?? ""
            }
            do {
                for try await latest in repository.observeSeries() {
                    allSeries = latest
                }
            } catch {
                allSeries = []
            }
        }
    }

    private func save(series: Series.ID?) {
        guard let repository = environment?.repositories.series else { return }
        let position = Self.position(from: number).value
        let bookId = book.id
        Task {
            do {
                try await repository.setSeries(series, position: series == nil ? nil : position, forBook: bookId)
                dismiss()
            } catch {
                errorMessage = String(localized: "The series couldn't be saved. Try again.")
            }
        }
    }

    private func create() async {
        let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, let repository = environment?.repositories.series else { return }
        do {
            selected = try await repository.findOrCreateSeries(named: name).id
        } catch {
            errorMessage = String(localized: "The series “\(name)” couldn't be created. Try again.")
        }
    }

    enum Position: Equatable {
        case empty
        case number(Double)
        case invalid

        var value: Double? {
            if case .number(let value) = self { return value }
            return nil
        }
    }

    /// The typed number: empty for none, a non-negative number ("3", "2.5", or "2,5"), or invalid.
    static func position(from text: String) -> Position {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return .empty }
        guard let value = Double(clean.replacingOccurrences(of: ",", with: ".")), value.isFinite, value >= 0 else {
            return .invalid
        }
        return .number(value)
    }

    /// "3" rather than "3.0".
    private static func text(for position: Double) -> String {
        position == position.rounded() && abs(position) < 1e15 ? String(Int(position)) : String(position)
    }
}
