import BookStorage
import LibraryServices
import Persistence
import SwiftUI

/// Settings › Storage (P4.4): the space downloads, comics, and imported books use, kept current from the library, and
/// *Remove All Downloads*, whose confirmation says how many detached books will also leave the library.
/// See docs/UI_SPEC.md#settings.
struct StorageSettingsView: View {
    @Environment(\.appEnvironment) private var environment
    @State private var summary = StorageSummary()
    @State private var comics = ComicStorageSummary()
    @State private var confirming = false
    @State private var failed = false

    var body: some View {
        Form {
            ThemedRows {
                Section {
                    sizeRow("Downloads", BookCount.text(summary.downloadedBooks), bytes: summary.downloadsBytes)
                    if comics.chapters > 0 {
                        sizeRow("Comics", ChapterCount.text(comics.chapters), bytes: comics.bytes)
                    }
                    sizeRow("Imported Books", BookCount.text(summary.importedBooks), bytes: summary.importedBytes)
                    Text("Downloads can be fetched again from their source. Imported books exist only on this iPhone.")
                        .font(.footnote)
                        .foregroundStyle(.secondaryText)
                }
                // Hidden when there's nothing to remove, rather than disabled: disabled text fails the contrast check.
                if summary.downloadedBooks > 0 || comics.chapters > 0 {
                    Section {
                        Button("Remove All Downloads…") { confirming = true }
                            .foregroundStyle(.accessibleDestructive)
                    }
                }
            }
        }
        .themedScreen()
        .navigationTitle("Storage")
        .confirmationDialog(
            "Remove All Downloads?",
            isPresented: $confirming,
            titleVisibility: .visible
        ) {
            Button("Remove Downloads", role: .destructive) { Task { await removeAll() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(confirmationMessage)
        }
        .alert("Couldn't Remove All Downloads", isPresented: $failed) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Some downloads couldn't be removed. Try again.")
        }
        .task { await observe() }
        .task { await observeComics() }
    }

    /// "Downloads, 3 books, 12.4 MB" as one VoiceOver element.
    private func sizeRow(_ label: LocalizedStringKey, _ count: String, bytes: Int64) -> some View {
        LabeledContent {
            Text("\(count), \(bytes.formatted(.byteCount(style: .file)))")
                .foregroundStyle(.secondaryText)
        } label: {
            Text(label)
        }
        .accessibilityElement(children: .combine)
    }

    private var confirmationMessage: String {
        var downloaded: [String] = []
        if summary.downloadedBooks > 0 { downloaded.append(BookCount.text(summary.downloadedBooks)) }
        if comics.chapters > 0 { downloaded.append(ChapterCount.text(comics.chapters)) }
        let removed = String(
            localized: "Downloaded files of \(downloaded.formatted(.list(type: .and))) are deleted from this iPhone."
        )
        let remaining = summary.downloadedBooks - summary.detachedBooks
        var parts = [removed]
        if remaining > 0 {
            parts.append(String(localized: "Books from linked sources stay in your library to download again."))
        }
        if summary.detachedBooks > 0 {
            let detached = BookCount.text(summary.detachedBooks)
            parts.append(String(localized: "\(detached) with no linked source will also leave your library."))
        }
        if comics.detachedChapters > 0 {
            let detached = ChapterCount.text(comics.detachedChapters)
            parts.append(String(localized: "\(detached) with no linked source will be removed from Comics."))
        }
        parts.append(String(localized: "Imported books aren't affected."))
        return parts.joined(separator: " ")
    }

    private func observe() async {
        guard let environment else { return }
        let files = environment.files
        do {
            for try await books in environment.repositories.books.observeLibrary(LibraryQuery()) {
                summary = await Self.measure(books, files: files)
            }
        } catch {
            summary = StorageSummary()
        }
    }

    private func observeComics() async {
        guard let environment else { return }
        let files = environment.files
        do {
            for try await downloads in environment.repositories.comics.observeDownloads() {
                comics = await Self.measure(downloads, files: files)
            }
        } catch {
            comics = ComicStorageSummary()
        }
    }

    @concurrent
    private static func measure(_ downloads: [DownloadedChapter], files: BookFileStore) async -> ComicStorageSummary {
        ComicStorageSummary(downloads, files: files)
    }

    /// Reads file sizes off the main actor.
    @concurrent
    private static func measure(_ books: [Book], files: BookFileStore) async -> StorageSummary {
        LibraryStorage.summary(of: books, files: files)
    }

    private func removeAll() async {
        guard let environment else { return }
        do {
            try await environment.storage.removeAllDownloads()
            try await environment.comics.downloads.removeAllDownloads()
        } catch {
            failed = true
        }
    }
}
