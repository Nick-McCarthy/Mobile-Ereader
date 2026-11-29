import LibraryServices
import Persistence
import SwiftUI

/// What tapping a book does, handed down by `BookOpeningHost` to the grid, list, and collection rows.
struct OpenBookAction {
    let handler: @MainActor (Book) -> Void

    @MainActor
    func callAsFunction(_ book: Book) {
        handler(book)
    }
}

extension EnvironmentValues {
    @Entry var openBook = OpenBookAction { _ in }
}

/// What tapping and long-pressing a book does, for the Library and Collections tabs: provides `openBook` and the
/// long-press menu (`BookMenuHost`) to the books inside, shows the opened book in the reader, and explains a tap
/// that couldn't open one.
struct BookOpeningHost: ViewModifier {
    @Environment(\.appEnvironment) private var environment
    /// The book open in the reader (a placeholder until Phase 5), and the last tap that couldn't open one.
    @State private var reading: Book?
    @State private var openFailure: OpenFailure?

    func body(content: Content) -> some View {
        content
            .environment(\.openBook, OpenBookAction { book in Task { await open(book) } })
            .fullScreenCover(item: $reading) { book in ReaderPlaceholderView(book: book) }
            .modifier(BookMenuHost(openFailure: $openFailure))
            .alert(
                openFailure?.alertTitle ?? "",
                isPresented: Binding(get: { openFailure != nil }, set: { if !$0 { openFailure = nil } }),
                presenting: openFailure
            ) { _ in
                Button("OK", role: .cancel) {}
            } message: { failure in
                Text(failure.message)
            }
    }

    /// Opens the tapped book, downloading it first if needed; a tap on a downloading book cancels it (P3.5).
    private func open(_ book: Book) async {
        guard let environment else { return }
        switch await environment.opener.tap(book.id) {
        case .open(let opened): reading = opened
        case .cancelled: break
        case .failed(let reason): openFailure = OpenFailure(title: book.title, reason: reason)
        }
    }
}

/// A tap that couldn't open its book, for the library's alert.
struct OpenFailure: Identifiable {
    let id = UUID()
    let title: String
    let reason: BookOpenError

    var alertTitle: LocalizedStringKey {
        switch reason {
        case .offline: "You're Offline"
        case .needsRelink: "Link the Folder Again"
        case .missingFromSource: "Book Not Found"
        case .changedInSource: "Book Changed"
        case .notDownloadable: "Can't Download"
        case .fileMissing: "Book File Missing"
        case .downloadFailed: "Download Failed"
        }
    }

    var message: String {
        switch reason {
        case .offline:
            String(localized: "Connect to the internet to download “\(title)”.")
        case .needsRelink:
            String(localized: "The app lost access to the folder “\(title)” is in. Choose it again in Settings.")
        case .missingFromSource:
            String(localized: "“\(title)” is no longer in the linked folder.")
        case .changedInSource:
            String(localized: "“\(title)” changed since the last sync. Pull down to sync, then try again.")
        case .notDownloadable:
            String(localized: "“\(title)” can't be downloaded: its source isn't linked, or this version can't read it.")
        case .fileMissing:
            String(localized: "The file for “\(title)” is no longer on this iPhone. Import it again to read it.")
        case .downloadFailed:
            String(localized: "“\(title)” couldn't be downloaded. Try again.")
        }
    }
}

/// Stands in for the reader until Phase 5 (docs/READER.md): the book that would open, and a way back.
struct ReaderPlaceholderView: View {
    let book: Book
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ContentUnavailableView(
                book.title,
                systemImage: "book",
                description: Text("The reader arrives in a later version.").foregroundStyle(.secondaryText)
            )
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    // An icon: text in the navigation bar doesn't grow with Dynamic Type, which the audit flags.
                    Button("Close", systemImage: "xmark") { dismiss() }
                }
            }
        }
        // A full-screen cover doesn't always take the tab view's tint.
        .tint(.accessibleAccent)
    }
}
