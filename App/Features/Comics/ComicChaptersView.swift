import BookStorage
import Core
import LibraryServices
import Persistence
import SwiftUI

/// A comic's chapters (P7): a title card with the cover, then the chapters in order, each with what's read and
/// downloaded. Tapping one opens it in the reader, which downloads it first if needed; long-pressing one downloads it,
/// removes the download, or marks it read. See docs/COMICS.md#screens.
struct ComicChaptersView: View {
    let comicId: Comic.ID
    @Environment(\.appEnvironment) private var environment
    @Environment(\.dismiss) private var dismiss
    @State private var detail: ComicDetail?
    @State private var downloadProgress: [ComicChapter.ID: Double] = [:]
    @State private var reading: ComicChapter?
    @State private var openFailure: ChapterOpenFailure?
    /// A chapter whose download is its only copy, waiting for the user to confirm removing it.
    @State private var removing: ComicChapter?

    var body: some View {
        List {
            if let detail {
                ThemedRows(plain: true) {
                    ComicTitleCard(detail: detail, files: environment?.files)
                        .listRowSeparator(.hidden, edges: .top)
                        // The full width, rather than from the title beside the cover.
                        .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
                    ForEach(detail.chapters) { chapter in
                        let status = chapter.fileStatus(downloadProgress: downloadProgress[chapter.id])
                        Button {
                            reading = chapter
                        } label: {
                            ComicChapterRow(chapter: chapter, status: status)
                        }
                        .buttonStyle(.plain)
                        .modifier(ChapterAccessibility(chapter: chapter, status: status))
                        .contextMenu { menu(for: chapter, status: status, isDetached: detail.comic.isDetached) }
                    }
                }
            }
        }
        .listStyle(.plain)
        .themedScreen()
        .navigationTitle("Chapters")
        .navigationBarTitleDisplayMode(.inline)
        .fullScreenCover(item: $reading) { chapter in
            ComicReaderView(comicId: comicId, chapter: chapter)
        }
        .confirmationDialog(
            "Remove “\(removing?.title ?? "")”?",
            isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
            titleVisibility: .visible,
            presenting: removing
        ) { chapter in
            Button("Remove Chapter", role: .destructive) { Task { await removeDownload(chapter) } }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("Its folder isn't linked, so it can't be downloaded again. It will be removed from Comics.")
        }
        .alert(
            openFailure?.alertTitle ?? "",
            isPresented: Binding(get: { openFailure != nil }, set: { if !$0 { openFailure = nil } }),
            presenting: openFailure
        ) { _ in
            Button("OK", role: .cancel) {}
        } message: { failure in
            Text(failure.message)
        }
        .task {
            guard let environment else { return }
            do {
                for try await latest in environment.repositories.comics.observeComic(id: comicId) {
                    detail = latest
                    // Gone: its folder was unlinked, or its last chapter removed.
                    if latest == nil { dismiss() }
                }
            } catch {
                detail = nil
            }
        }
        .task {
            guard let environment else { return }
            for await latest in environment.comics.downloads.observeProgress() {
                downloadProgress = latest
            }
        }
    }

    @ViewBuilder
    private func menu(for chapter: ComicChapter, status: BookFileStatus, isDetached: Bool) -> some View {
        if chapter.isRead || chapter.progression > 0 {
            Button("Mark as Unread", systemImage: "circle") { setRead(false, chapter) }
        }
        if !chapter.isRead {
            Button("Mark as Read", systemImage: "checkmark.circle") { setRead(true, chapter) }
        }
        switch status {
        case .downloading:
            Button("Cancel Download", systemImage: "xmark.circle") {
                Task { await environment?.comics.downloads.cancel(chapter.id) }
            }
        case .downloaded:
            if isDetached {
                Button("Remove Chapter", systemImage: "trash", role: .destructive) { removing = chapter }
            } else {
                Button("Remove Download", systemImage: "icloud.and.arrow.up") {
                    Task { await removeDownload(chapter) }
                }
            }
        case .notDownloaded, .failed, .missingFromSource:
            Button("Download", systemImage: "arrow.down.circle") { Task { await download(chapter) } }
        }
    }

    private func setRead(_ isRead: Bool, _ chapter: ComicChapter) {
        Task { try? await environment?.repositories.comics.setRead(isRead, chapters: [chapter.id]) }
    }

    private func download(_ chapter: ComicChapter) async {
        do {
            _ = try await environment?.comics.downloads.readyToRead(chapter.id)
        } catch let reason as BookOpenError {
            openFailure = ChapterOpenFailure(title: chapter.title, reason: reason)
        } catch {
            // Cancelled.
        }
    }

    private func removeDownload(_ chapter: ComicChapter) async {
        try? await environment?.comics.downloads.removeDownload(chapter.id)
    }
}

/// A chapter that couldn't be fetched to read, in words for chapters (`OpenFailure` has the books').
struct ChapterOpenFailure {
    let title: String
    let reason: BookOpenError

    var alertTitle: LocalizedStringKey {
        switch reason {
        case .offline: "You're Offline"
        case .needsRelink: "Link the Folder Again"
        case .missingFromSource: "Chapter Not Found"
        case .changedInSource: "Chapter Changed"
        case .notDownloadable: "Can't Download"
        case .fileMissing: "Chapter File Missing"
        case .downloadFailed: "Download Failed"
        }
    }

    var message: String {
        switch reason {
        case .offline:
            String(localized: "Connect to the internet to download “\(title)”.")
        case .needsRelink:
            String(
                localized: "The app lost access to your comics folder. Link it again in Settings, under Comic Sources.")
        case .missingFromSource:
            String(localized: "“\(title)” is no longer in the linked folder.")
        case .changedInSource:
            String(localized: "“\(title)” changed since the last sync. Pull down on Comics to sync, then try again.")
        case .notDownloadable:
            String(localized: "“\(title)” can't be downloaded: its folder isn't linked, or this version can't read it.")
        case .fileMissing:
            String(localized: "The file for “\(title)” is no longer on this iPhone, and its folder isn't linked.")
        case .downloadFailed:
            String(localized: "“\(title)” couldn't be downloaded. Try again.")
        }
    }
}

extension ComicChapter {
    /// The file status, given the progress of a running download (from `ComicDownloadManager.observeProgress()`).
    func fileStatus(downloadProgress: Double?) -> BookFileStatus {
        if let downloadProgress { return .downloading(progress: min(max(downloadProgress, 0), 1)) }
        return isDownloaded ? .downloaded : .notDownloaded
    }

    /// "Read", "42% read", or nil for a chapter that hasn't been started.
    var readingText: String? {
        if isRead { return String(localized: "Read") }
        guard progression > 0 else { return nil }
        let percent = min(max(Int((progression * 100).rounded()), 1), 99)
        return String(localized: "\(percent)% read")
    }
}

/// The card at the top of the chapters page: the cover, the title, and how many chapters are there and read.
private struct ComicTitleCard: View {
    let detail: ComicDetail
    let files: BookFileStore?
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let layout =
            dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 16))
            : AnyLayout(HStackLayout(alignment: .center, spacing: 16))
        layout {
            CoverView(title: detail.comic.title, subtitle: "", coverPath: detail.comic.coverPath, files: files)
                .frame(width: 120)
                .shadow(color: .black.opacity(0.15), radius: 3, y: 2)
            VStack(alignment: .leading, spacing: 6) {
                Text(detail.comic.title)
                    .font(.title2.bold())
                    .accessibilityAddTraits(.isHeader)
                Text(ChapterCount.text(detail.chapters.count))
                    .foregroundStyle(.secondaryText)
                let read = detail.chapters.count(where: \.isRead)
                if read > 0 {
                    Text("\(read) read").foregroundStyle(.secondaryText)
                }
                // Not a `Label`: a list gives its icon a wide column, which clips the name at large text sizes.
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: detail.comic.sourceKind.systemImage)
                        .accessibilityHidden(true)
                    Text(sourceName)
                }
                .font(.footnote)
                .foregroundStyle(.secondaryText)
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 8)
    }

    private var sourceName: String {
        detail.comic.isDetached ? String(localized: "Not linked") : detail.comic.sourceKind.serviceName
    }
}

private struct ComicChapterRow: View {
    let chapter: ComicChapter
    let status: BookFileStatus

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(chapter.title)
                if let reading = chapter.readingText {
                    Text(reading)
                        .font(.footnote)
                        .foregroundStyle(.secondaryText)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            BookFileStatusGlyph(status: status)
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
    }
}

/// One VoiceOver element per chapter: "Chapter 1", then "Downloaded, 42% read".
private struct ChapterAccessibility: ViewModifier {
    let chapter: ComicChapter
    let status: BookFileStatus

    func body(content: Content) -> some View {
        content
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(chapter.title)
            .accessibilityValue(
                [status.accessibilityText, chapter.readingText].compactMap(\.self).joined(separator: ", ")
            )
            .accessibilityHint(chapter.isDownloaded ? "Opens the chapter." : "Downloads and opens the chapter.")
            .accessibilityAddTraits(.isButton)
            .accessibilityIdentifier("chapter")
    }
}
