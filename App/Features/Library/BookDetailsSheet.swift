import BookStorage
import Core
import LibraryServices
import Persistence
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// The long-press menu's *Edit Details* (P3.6): title, author and how it's written, publication date, and cover.
/// Text fields apply on *Save*; a cover choice, *Reset to Original*, and *Revert to File Metadata* apply at once.
/// Every edited field goes into `userEditedFields`, so sync keeps it. See docs/UI_SPEC.md#library.
struct BookDetailsSheet: View {
    @State private var book: Book
    @State private var details: BookDetails
    @State private var photo: PhotosPickerItem?
    @State private var showingPhotoPicker = false
    @State private var showingFileImporter = false
    @State private var confirmingRevert = false
    @State private var errorMessage: String?
    @State private var isWorking = false
    @Environment(\.appEnvironment) private var environment
    @Environment(\.dismiss) private var dismiss
    @AppStorage(AuthorDisplayFormat.storageKey) private var authorFormat = AuthorDisplayFormat.asStored
    @ScaledMetric(relativeTo: .body) private var coverWidth = 72

    /// The largest image file read from Files; ImageIO still checks the pixel count.
    nonisolated private static let maxImageFileBytes = 50 * 1024 * 1024

    init(book: Book) {
        _book = State(initialValue: book)
        _details = State(initialValue: BookDetails(book))
    }

    var body: some View {
        NavigationStack {
            form
                .disabled(isWorking)
                .navigationTitle("Edit Details")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    // Icons: text in the navigation bar doesn't grow with Dynamic Type, which the audit flags.
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel", systemImage: "xmark") { dismiss() }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Save", systemImage: "checkmark") { save() }
                            .disabled(isWorking)
                    }
                }
                .photosPicker(isPresented: $showingPhotoPicker, selection: $photo, matching: .images)
                .onChange(of: photo) { _, item in
                    guard let item else { return }
                    photo = nil
                    Task { await useImage { try await item.loadTransferable(type: Data.self) } }
                }
                .fileImporter(isPresented: $showingFileImporter, allowedContentTypes: [.image]) { result in
                    guard case .success(let url) = result else { return }
                    Task { await useImage { await Self.readImage(at: url) } }
                }
                .confirmationDialog(
                    "Revert to File Metadata?",
                    isPresented: $confirmingRevert,
                    titleVisibility: .visible
                ) {
                    Button("Revert", role: .destructive) { revert() }
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text("Your changes to this book's details and cover are undone.")
                }
                .alert(
                    "Couldn't Save",
                    isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })
                ) {
                    Button("OK", role: .cancel) {}
                } message: {
                    Text(errorMessage ?? "")
                }
        }
        .accessibleTint()
    }

    private var form: some View {
        Form {
            ThemedRows {
                fieldsSection
                coverSection
                Section {
                    BookSourceRow(book: book)
                    if book.isUserEdited {
                        Button("Revert to File Metadata") { confirmingRevert = true }
                            .foregroundStyle(.accessibleDestructive)
                    }
                }
            }
        }
        .themedScreen()
    }

    private var fieldsSection: some View {
        Section {
            LabeledField("Title") {
                TextField("Title", text: $details.title, axis: .vertical)
                    .accessibilityIdentifier("details-title")
            }
            LabeledField("Author") {
                TextField("Author", text: $details.author, axis: .vertical)
            }
            Picker("Name Order", selection: $details.authorFormat) {
                Text("First Last").tag(AuthorStoredFormat.firstLast)
                Text("Last, First").tag(AuthorStoredFormat.lastFirst)
                Text("As Written").tag(AuthorStoredFormat.unknown)
            }
            LabeledField("Publication Date") {
                // One line: it's short, and a wrapping field this narrow is reported as clipped.
                TextField("Publication Date", text: $details.publicationDate, prompt: Text("YYYY-MM-DD"))
                    .keyboardType(.numbersAndPunctuation)
            }
        }
        .autocorrectionDisabled()
    }

    private var coverSection: some View {
        Section {
            BookCover(book: book, authorFormat: authorFormat, files: environment?.files)
                .frame(width: coverWidth)
            // A plain button and `.photosPicker`: a `PhotosPicker` row doesn't grow with Dynamic Type.
            Button("Choose from Photos") { showingPhotoPicker = true }
            Button("Choose from Files") { showingFileImporter = true }
            if book.userEditedFields.contains(.cover) {
                Button("Reset to Original") { run { try await $0.resetCover(for: book.id) } }
            }
        }
    }

    private func save() {
        guard let editor = environment?.editor else { return }
        let details = details
        isWorking = true
        Task {
            defer { isWorking = false }
            do {
                try await editor.save(details.withoutLineBreaks, for: book.id)
                dismiss()
            } catch {
                errorMessage = Self.message(for: error)
            }
        }
    }

    private func revert() {
        run { editor in
            let reverted = try await editor.revertToFileMetadata(for: book.id)
            details = BookDetails(reverted)
            return reverted
        }
    }

    /// Runs a cover or revert change, which applies at once, and shows the book as it is now.
    private func run(_ change: @escaping @MainActor (BookEditor) async throws -> Book) {
        guard let environment else { return }
        isWorking = true
        Task {
            defer { isWorking = false }
            do {
                book = try await change(environment.editor)
                // The file's own cover is written again in place, so drop any copy the cache holds.
                CoverImageCache.shared.forget(environment.files.url(forCoverPath: "\(book.id).jpg"))
            } catch {
                errorMessage = Self.message(for: error)
            }
        }
    }

    private func useImage(_ load: @escaping @MainActor () async throws -> Data?) async {
        guard let data = try? await load() else {
            errorMessage = Self.message(for: BookEditError.notAnImage)
            return
        }
        run { try await $0.setCover(imageData: data, for: book.id) }
    }

    /// Reads a picked file (security-scoped) off the main actor, refusing anything too large to be a cover.
    @concurrent
    private static func readImage(at url: URL) async -> Data? {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= maxImageFileBytes else {
            return nil
        }
        return try? Data(contentsOf: url)
    }

    private static func message(for error: any Error) -> String {
        switch error as? BookEditError {
        case .invalidDate:
            String(localized: "Enter a year (1971), a year and month (1971-09), or a full date (1971-09-01).")
        case .notAnImage:
            String(localized: "That file isn't an image the app can use, or it's too large.")
        case .bookNotFound:
            String(localized: "The book is no longer in your library.")
        case .cantRemove, nil:
            String(localized: "Something went wrong. Try again.")
        }
    }
}

/// A caption above a text field, rather than beside it, so neither is squeezed at large Dynamic Type sizes. The
/// title and author wrap (`axis: .vertical`), because a single-line field clips a long value at large sizes.
private struct LabeledField<Field: View>: View {
    let title: LocalizedStringKey
    @ViewBuilder let field: Field

    init(_ title: LocalizedStringKey, @ViewBuilder field: () -> Field) {
        self.title = title
        self.field = field()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            // The field has the same name, so VoiceOver reads it once.
            Text(title)
                .font(.subheadline)
                .foregroundStyle(.secondaryText)
                .accessibilityHidden(true)
            field
        }
    }
}

/// Where the book comes from, and "Not linked" for a detached book (its source was unlinked).
private struct BookSourceRow: View {
    let book: Book

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Source")
                .font(.subheadline)
                .foregroundStyle(.secondaryText)
            Label {
                Text(book.sourceKind.displayName)
            } icon: {
                BookSourceGlyph(book: book)
            }
            if book.isDetached {
                Text("Not linked")
                    .font(.subheadline)
                    .foregroundStyle(.secondaryText)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

extension BookDetails {
    /// The fields wrap, so Return could type a line break; none of them has one.
    fileprivate var withoutLineBreaks: BookDetails {
        func oneLine(_ text: String) -> String {
            text.components(separatedBy: .newlines).joined(separator: " ")
        }
        return BookDetails(
            title: oneLine(title),
            author: oneLine(author),
            authorFormat: authorFormat,
            publicationDate: oneLine(publicationDate)
        )
    }
}
