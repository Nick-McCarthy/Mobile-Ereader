import Core
import SwiftUI

extension AuthorDisplayFormat {
    /// The `@AppStorage` key every view reads, so a change applies app-wide at once.
    static let storageKey = "authorDisplayFormat"

    var title: LocalizedStringKey {
        switch self {
        case .asStored: "As Stored"
        case .firstLast: "First Last"
        case .lastFirst: "Last, First"
        }
    }
}

/// Settings › Library › *Author Names* (P4.3).
struct AuthorFormatView: View {
    var body: some View {
        Form { AuthorFormatSection() }
            .navigationTitle("Author Names")
    }
}

/// The *Author Names* choice: *As Stored*, *First Last*, or *Last, First*, with a preview of two
/// sample authors, one written each way, so *As Stored* visibly differs. Every view reads the same `@AppStorage`
/// key, so the change shows everywhere immediately. Sorting by author always uses the family name.
/// See docs/EPUB_METADATA.md#author-name-normalisation.
struct AuthorFormatSection: View {
    @AppStorage(AuthorDisplayFormat.storageKey) private var format = AuthorDisplayFormat.asStored

    private static let samples = [AuthorName(raw: "Ursula K. Le Guin"), AuthorName(raw: "Stephenson, Neal")]

    var body: some View {
        Section {
            Picker("Author Names", selection: $format) {
                ForEach(AuthorDisplayFormat.allCases, id: \.self) { format in
                    Text(format.title).tag(format)
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
            VStack(alignment: .leading, spacing: 4) {
                Text("Preview")
                    .font(.footnote)
                    .foregroundStyle(.secondaryText)
                ForEach(Self.samples, id: \.raw) { sample in
                    Text(AuthorNameFormatter.string(for: sample, in: format))
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("author-format-preview")
            // A footnote row rather than a section footer, which the audit reports as not fully scaling.
            Text("How authors appear across the app. Sorting by author always uses the family name.")
                .font(.footnote)
                .foregroundStyle(.secondaryText)
        } header: {
            Text("Author Names").foregroundStyle(.secondaryText)
        }
    }
}
