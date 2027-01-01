# Comics

Task `P7.1`, asked for by the owner after 1.0. The *Comics* tab reads comics from cloud folders of their own, linked, synced, and unlinked separately from the books, so changing one never affects the other.

Owner's decisions: one folder per comic with a CBZ per chapter; chapters scroll from top to bottom; comics folders are linked apart from the EPUB library, with the folder structure explained in the app.

## Folder structure

```
Comics/                    ← the linked folder
├─ One Comic/              ← a comic
│  ├─ Chapter 1.cbz        ← a chapter
│  ├─ Chapter 2.cbz
│  └─ Volume 2/
│     └─ Chapter 1.cbz     ← "Volume 2 · Chapter 1" of One Comic
└─ One Shot.cbz            ← a comic with one chapter
```

- `ComicPath` (Core) turns a path into a comic and a chapter. The comic is the first folder under the linked one, ignoring case.
- Chapters are in natural order (`localizedStandardCompare`), so "Chapter 2" is before "Chapter 10". So are the pages in a chapter.
- A page is a JPEG, PNG, GIF, WebP, AVIF, or BMP file (`ComicArchive.mediaTypes`). Hidden files, `__MACOSX`, and everything else are ignored.
- Only `.cbz` is read. CBR (RAR) would need a new dependency.
- The app explains the structure in the empty Comics tab and in Settings › Comic Sources (`ComicFolderExample`).

## Data

Migration `v3: comics` adds `comic_source` (the same columns as `library_source`), `comic`, and `comic_chapter`; see [`DATA_MODEL.md`](DATA_MODEL.md#comics). Feature code uses `ComicRepository` and `DatabaseRepositories.comicSources`.

## Sync

`ComicSyncEngine` uses the books' source adapters with `LibraryContent.comics`, which makes them list `.cbz` instead of `.epub`. The app runs it through a second `SyncCoordinator` (`EnvironmentValues.comicsSync`; `View.forComics` hands it to the screens both libraries share).

- Each link has its own source id and so its own sign-in in the Keychain, even for the same Dropbox or OneDrive account. `OrphanedTokenCleanup` counts both libraries' sources as owners.
- The listing is saved in one transaction (`applyListing`). A chapter that left the folder is flagged, and hidden unless it's downloaded.
- The cover is the first page of the first chapter, read with ranged reads where the service has them, and read again when that file changes. A tall strip is cut to its top.

## Downloads

`ComicDownloadManager` downloads a chapter when it's opened, or from its long-press menu, to `Application Support/Comics/<chapterId>.cbz`, with Data Protection and left out of backups. A chapter that changed in the folder is downloaded again when opened; offline, the old copy opens.

## Unlinking

As for books: chapters that aren't downloaded go, downloaded ones stay (detached, now included in backups), and the files in the service aren't touched. Removing a detached chapter's download removes the chapter, and its comic with the last one. Linking a folder with the same comic again attaches it, with what was read.

## Screens

- **Comics tab** (`ComicsView`): grid or list, *Sort* (Recently Viewed, Title, Date Added), search, pull to refresh, and the sync banner. View and sort are kept apart from the library's.
- **Chapters** (`ComicChaptersView`): a title card (cover, title, chapters, how many read, service), then the chapters with "42% read" or "Read" and the download state. Long-press: *Mark as Read* / *Mark as Unread*, *Download* / *Cancel Download*, *Remove Download*.
- **Chapter viewer** (`ComicReaderView`): a full-screen cover. Small controls float over the page, with no bars behind them (P7.2, the owner's request, so the page isn't covered): a round *Back to Chapters* at the top left, a square chapter menu at the top right (the open chapter is ticked in it), a round *Back to Top* at the bottom right, and round *Previous Chapter* and *Next Chapter* arrows at the bottom in the middle with the open chapter's number between them (P7.4). Moving to a chapter that isn't downloaded downloads it, showing the progress; the arrows stay, so the reader can move on. At the first or last chapter that arrow is left out, and a comic with one chapter has neither. The number is read from the title (`ComicPath.chapterNumber`), and a chapter without one shows its title. Scrolling hides them, and a tap or reaching the end shows them. Each has its own opaque background, so its contrast doesn't depend on the page, and is 36 pt with a 44 pt area to tap. The status bar is hidden while a chapter shows.
- **Settings › Comic Sources** (`ComicSourcesView`): the same service rows as Book Sources, with the folder guide above them until a folder is linked, then folded into a row below them (above, it pushed *Sync Now* behind the tab bar).
- **Settings › Storage** has a *Comics* row; *Delete All App Data* deletes comics too.

## Reading a chapter

- Readium's own CBZ support turns pages one at a time and its `scroll` preference works only for reflowable EPUB. So `ComicPublication` builds a publication in memory: one XHTML page with the chapter's pictures stacked, opened in `EPUBNavigatorViewController` with `scroll: true`.
- `ComicArchive` finds the pages and their sizes first (reading only each picture's header). The HTML has every size, so the page has its full height at once and the saved place is right. Pictures load as they come near.
- The place is saved with the books' `ReadingPositionSaver` (through `ChapterPositions`). Reaching the end by scrolling marks the chapter read, and one left at its end opens at its top next time.
- Every CBZ is untrusted. Names from the archive never go into the HTML; entries over 40 MB or pictures over 100 megapixels are left out; and the web view has the same `BookContentBlocker` as the book reader, so nothing loads from the network.

## Tests

`ComicPathTests`, `ComicArchiveTests`, `ComicSchemaTests`, `ComicLibraryTests` (sync, downloads, and unlinking with `FakeRemoteSource(content: .comics)`), and `UITests/ComicsTests` (`-UITestLinkedComics` links a generated folder).

## Not included

Importing single CBZ files, CBR, pinch to zoom, and page-by-page reading.
