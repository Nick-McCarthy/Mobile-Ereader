# UI Specification (Library, Collections, Settings)

Reader screen: see [`READER.md`](READER.md). All screens must support Dynamic Type, Dark Mode, VoiceOver labels, and the iPhone SE (small) through Pro Max size classes.

App root: `TabView` — **Library** · **Collections** · **Settings**.

## All screens
- **Secondary text** (authors, captions, empty-state descriptions) uses `.secondaryText` (`App/Features/SecondaryText.swift`), not the system `.secondary`, which falls just short of 4.5:1 contrast at small sizes.
- **Tint and destructive text:** the app tint is `.accessibleAccent` (set on the `TabView`), and destructive buttons use `.foregroundStyle(.accessibleDestructive)`. Both meet 4.5:1 in light and dark mode; the system blue and red fall just short as text on grouped backgrounds.
- **Forms:**
  - Label/value rows use `InfoRow`, which styles the value with `.secondaryText` and combines both into one VoiceOver element, because a bare value such as "0.1.0" isn't a readable label.
  - Action buttons are text-only: a Form button with an icon keeps its label on one line, which the audit reports as clipped at large Dynamic Type sizes.
  - Long explanations go in a footnote row, not a section footer, which the audit reports as not fully scaling.
  - Section headers use `.secondaryText`.
  - Hide an action that can't be used rather than disabling it, since disabled text fails the contrast check.
- **Navigation-bar buttons** are icons with a text label (`Button("Close", systemImage: "xmark")`): text in the bar doesn't grow with Dynamic Type, which the audit flags.
- **Empty states** use `EmptyStateView` (`App/Features/EmptyStateView.swift`): icon, title, description, and large bordered buttons in a scroll view. Not `ContentUnavailableView`, which can't scroll: at large Dynamic Type sizes it grows taller than the screen and the audit reports its text as clipped (P3.7).
- **Empty states under a search bar** (*No Results*) are shown centred, or in a scroll view when large Dynamic Type makes them taller than the screen (`ViewThatFits`), so they never clip. Don't size a scroll view's content from a `GeometryReader` under a collapsing search bar: the height feeds back and the layout can loop (a CI run hung that way).
- **Accessibility audit:** `auditAccessibility(_:)` (`UITests/AuditSupport.swift`) runs `performAccessibilityAudit()` and reports every issue in one failure, on one line (xcbeautify shows only a failure's first line), each naming its element. It covers the Library, empty and as a grid and a list of books, and the empty Collections and Settings tabs, each in light and Dark Mode (`AccessibilityAuditTests`, which switches the simulator with `XCUIDevice.shared.appearance`), plus Settings and the source detail screen (`BookSourcesTests`), the collections view, the long-press sheets, the Collections tab's collections, series, *See All* grid, and *Reorder* sheet (`CollectionsTabTests`, light and dark), and Settings' manage lists (`SettingsLibraryTests`, light and dark). Add new screens. When a pass finds issues it waits two seconds and audits again, reporting only what the second pass finds: on CI the first pass sometimes measures a screen mid-transition (half-way into Dark Mode, or still laying out), and a real issue is found by both. Dark Mode tests also wait two seconds after switching the simulator before launching the app (P4.1). The exclusions:
  - UIKit's search field, which the app can't change: its clear button (×) has a 20 pt hit area, its text field is reported as a few points tall while the bar collapses, and its fixed-height text field is reported as clipping at large sizes.
  - "Dynamic Type font sizes are partially unsupported" on a book cell, collection row (header, *See All*, empty-section message), or Settings manage row below the first row on screen, or on the title or author inside a lower book cell (P3.7, P4.1–P4.3). The check grows the text, which pushes lower rows off screen; the lazy grid or list unloads them, so the audit can't measure them. The first row is the same view and is still checked, so the grid stays lazy for large libraries.
- Decorative images (covers beside a title) are hidden from VoiceOver; progress indicators have a label.

## Library
- **Toolbar:** search bar (`.searchable`, always available, pulls down from nav bar), *View* menu, *Sort* menu, *Import* button (Files picker for local EPUBs). Importing a book that is already in the library asks *Replace* / *Keep Both* / *Skip* (see [`DATA_MODEL.md`](DATA_MODEL.md#series_book)).
- **View modes** (persisted in `@AppStorage`):
  - **Grid** — `LazyVGrid` of covers (adaptive ~110 pt columns), title + author under each, download badge (cloud icon when not downloaded; circular progress while downloading).
  - **List** — row with small cover, title, author (formatted per setting), publication year, progress %, download state.
  - **Collections** — books grouped by collection in collapsible sections (same component as the Collections tab, see below), plus an "Not in a collection" section.
- **Sort** (with ascending/descending toggle): Recently viewed · Title · Author · Publication date · Downloaded/Not downloaded. Rules in [`DATA_MODEL.md`](DATA_MODEL.md#display-rules).
- **Search:** FTS5 prefix match on title, author (both name orders), series, collection; results update as you type (debounce ~150 ms). Shows `ContentUnavailableView.search` on no results.
- **Tap a book:**
  - Downloaded → open reader at last position, update `lastOpenedAt`.
  - Not downloaded → start download with inline progress; open automatically when done. Tap again = cancel. Offline → alert.
- **Long-press a book** (`.contextMenu` with a cover preview):
  - **Edit Details** → sheet: title, author, author stored format (First Last / Last, First), publication date, cover (choose from Photos / Files / reset to original). Saved fields go into `userEditedFields` so sync won't overwrite them. "Revert to file metadata" button.
  - **Add to Collection** → sheet with multi-select checklist of collections + "New Collection…".
  - **Add to Series** → sheet: pick series (or "New Series…") and optional number; "Remove from series".
  - **Download** / **Remove Download** (depending on state). For a detached book (its source was unlinked) *Remove Download* is labelled **Remove Download & Book** and asks for confirmation, because the book can't be downloaded again.
  - **Remove from Library** (destructive, confirmation dialog; for local imports it deletes the file).
- **Empty state:** explains how to add books, with buttons for *Connect iCloud Drive*, *Connect Dropbox*, *Connect OneDrive*, and *Import a File*.
  *As implemented (P3.7):* `LibraryEmptyView`: *No Books Yet*, a line on importing or connecting a folder, *Connect iCloud Drive* (picks a folder and links it, as Settings does, through `FolderLinking`), and *Import a File* (the library's EPUB picker), as large bordered buttons (plain text buttons are under the audit's minimum hit area). *Connect Dropbox* and *Connect OneDrive* appear once their adapters ship (P2.5, P2.6), keyed on `BookSources.isAvailable`. It's a scroll view of its own rather than `ContentUnavailableView`, which can't scroll: with the buttons it grows taller than the screen at large sizes, and the audit reports every element as not supporting Dynamic Type (so did wrapping it in `ScrollableUnavailableView`, whose `ViewThatFits` swaps views).
- **Source indicator:** a small source glyph (iCloud / Dropbox / OneDrive / device) in list rows and the Edit Details sheet. Detached books show the glyph crossed out, with "Not linked" in Edit Details. *Missing from source* books show a subtle badge.
  *As implemented (P3.7):* `BookSourceGlyph` sits before the year and progress in list rows and beside the source in Edit Details; a detached book's is crossed with a diagonal line, and VoiceOver adds "Not linked" to the book's value. *Missing from source* uses the status badge (`questionmark.folder`) and the value "Missing from source".
- **Sync banner:** slim progress banner at top while a sync is running.
- **As implemented (P3.6):**
  - Grid cells, list rows, and collection covers carry `.bookContextMenu` (`App/Features/Library/BookMenu.swift`): a `.contextMenu` with a larger cover as its preview. Items call the `bookMenu` environment action, which `LibraryView` handles. The menu offers, by the book's state (`BookMenuItems`):
    - *Edit Details*, *Add to Collection*, *Add to Series*: always.
    - *Download*: a linked source's book that isn't downloaded (or failed). It downloads without opening (`BookOpener.download`); failures use the same alerts as a tap. *Cancel Download* while one runs.
    - *Remove Download*: a remote book's downloaded copy (`DownloadManager.removeDownload`). On a detached book it's *Remove Download & Book*, with a confirmation.
    - *Remove from Library*: local imports (the file is deleted) and detached books without a file, with a confirmation. **Not offered for a linked source's book**, because the next sync would add it back (open question 3 in the action plan).
  - **Edit Details** (`BookDetailsSheet`): title, author, *Name Order* (First Last / Last, First / As Written, i.e. `AuthorStoredFormat.unknown`), publication date (`YYYY`, `YYYY-MM`, or `YYYY-MM-DD`; anything else is refused with an alert), the source (with "Not linked" for a detached book), and the cover. The text fields apply on *Save*; *Choose from Photos* (`PhotosPicker`, which needs no photo-library permission), *Choose from Files* (images up to 50 MB), *Reset to Original*, and *Revert to File Metadata* (with a confirmation) apply at once. Captions sit above the fields so neither is squeezed at large sizes.
  - `BookEditor` (LibraryServices) does the edits. Only fields that changed are saved and added to `userEditedFields`; an empty title or author goes back to the placeholder; an edited author drops the file's file-as. A picked image is untrusted: it's downscaled with ImageIO under the same pixel limit as EPUB covers (`CoverThumbnail.make(fromUserImage:)`) and saved as `<id>-custom-<uuid>.jpg`, so a cached earlier choice never shows; the file's own cover (`<id>.jpg`) is kept for *Reset*. *Revert* re-reads the EPUB's metadata when it's on the device; otherwise it clears `remoteVersion` so the next sync refreshes the book.
  - **Add to Collection** (`BookCollectionsSheet`): every collection with a checkmark (VoiceOver: selected) on those holding the book; a tap adds or removes it at once. *New Collection…* asks for a name and adds the book.
  - **Add to Series** (`BookSeriesSheet`): pick one series (or *New Series…*, which reuses a series of the same name), an optional number ("2.5" or "2,5"), *Save*; *Remove from Series* when it's in one.
  - Tests: `BookEditorTests` (changed fields only, author format and placeholders, dates, covers with downscaling and reset, revert local and remote, remove rules) and `BookOpenerTests.downloadOnly`. UI test `LibraryMenuTests`: the menu's items for a local book, the Edit Details and Add to Collection sheets (audited), saving a title, removing a book from a collection, and Remove from Library with its confirmation.
- **As implemented (P3.5):**
  - Each grid cell, list row, and collection cover is a button that calls the `openBook` environment action. `LibraryView` passes the tap to `BookOpener` (LibraryServices):
    - A downloaded book with its file on the device opens at once.
    - A book that isn't downloaded is downloaded through `DownloadManager`, with its progress badge, then opens.
    - Tapping a book that is downloading cancels the download.
    - A downloaded copy that changed in its source (`isDownloadStale`) is downloaded again first, but opens as it is if that fails, so it still reads offline.
    - Opening sets `lastOpenedAt`, which moves the book to the front of Recently Viewed.
  - The reader is `ReaderPlaceholderView` (a full-screen cover with the title and a *Close* button, an `xmark` icon) until P5.1.
  - A failed tap shows an alert named for `BookOpenError`: *You're Offline* (URL errors such as no connection or timeout), *Link the Folder Again*, *Book Not Found* (missing from the source), *Book Changed* (size mismatch: sync and retry), *Can't Download* (no adapter for the source in this version), *Book File Missing* (a local or detached book whose file is gone), *Download Failed*.
  - VoiceOver: each book has the button trait and a hint: "Opens the book.", "Downloads and opens the book.", or "Cancels the download."
  - Tests: `BookOpenerTests` (open, download then open, tap again cancels, failures, missing local file, stale copy online and offline, error mapping). UI test `LibraryOpenTests`: opening the seeded downloaded book (which has a stand-in file), Recently Viewed order after it, and the alert for a book with no file.
- **As implemented (P3.4):**
  - *Collections* is the third choice in the *View* menu (`LibraryViewMode.collections`). `LibraryCollectionsView` is an inset-grouped `List` of `CollapsibleBookSection`s (`App/Features/Collections/`, shared with the Collections tab in P4.1): one per collection in the user's order, then *Not in a Collection*. A book in several collections shows in each.
  - The books are the library's current results, so the sort order and search apply inside each section. `LibrarySection.byCollection` (Persistence) does the grouping and leaves out sections with no books (empty collections, or none matching the search). The memberships come from `CollectionRepository.observeMemberships()`.
  - The header is the section's first row (a section header's text is dimmed below the audit's contrast), one button: name, "N books" (inflected), and a chevron, read by VoiceOver as "Le Guin, 2 books" with the value Expanded / Collapsed. Expanded sections show a horizontal row of covers with download badges. Each cover is one VoiceOver element, labelled like a grid cell.
  - Collapsed sections are kept in `@AppStorage("libraryCollapsedSections")` as a JSON array of ids (`StoredIDSet`). Sections start expanded.
  - UI test: `LibraryCollectionsTests` (two seeded collections: section order, counts, collapse and expand, and an audit with one section collapsed, since the lowest header otherwise trips the off-screen Dynamic Type report noted under P3.7).
- **As implemented (P3.3):**
  - `.searchable` on the library, with the default "Search" prompt (a longer one is clipped at large Dynamic Type sizes). It uses the default placement, which pulls down from the navigation bar (it starts collapsed when the books arrive after launch). An always-visible bar pushed the grid down far enough to trip the lazy-grid audit issue noted under P3.7. It's left out while the library is empty and nothing is typed: there's nothing to find, and the bar leaves *No Books Yet* too little room at large sizes. The typed text reaches `LibraryQuery.searchText` after a 150 ms pause (`task(id:)` restarts on each keystroke, which cancels the wait); clearing the field applies at once. The query and its ordering are the repository's FTS5 search ([`DATA_MODEL.md`](DATA_MODEL.md#repositories)), which matches every word as a prefix, so "ursula le guin" and "le guin, ursula" both find a book stored either way.
  - No matches shows "No Results" with the text searched for. It's a plain `ContentUnavailableView` rather than `ContentUnavailableView.search`, whose description uses the system secondary colour that the audit flags for contrast.
  - Tests: `RepositoryTests` (both name orders, both stored formats, series names, a live search updating); UI test `LibrarySearchTests` (both name orders, "No Results" with an audit, clearing restores every book).
- **As implemented (P3.2):**
  - `LibrarySortMenu`, next to the *View* menu, has two pickers: *Sort By* (Recently Viewed, Title, Author, Publication Date, Downloaded) and *Order*, whose two choices are named for the key (Most Recent First / Least Recent First, A to Z / Z to A, Oldest First / Newest First, Downloaded First / Not Downloaded First). The natural direction is the first.
  - Both are kept in `@AppStorage` (`librarySort`, `librarySortReversed`); the default is Recently Viewed, most recent first. The library's observation restarts with the new `LibraryQuery` when either changes. The ordering itself is the repository's (`DatabaseBookRepository.orderClause`, rules in [`DATA_MODEL.md`](DATA_MODEL.md#display-rules)).
  - UI test: `LibrarySortTests` sorts the seeded books by title both ways (the placeholder title stays last), checks the list keeps the order, and audits the list (the grid's audit is flaky after re-sorting; see P3.7 in the action plan). Book cells and rows have the identifier `library-book`.
- **As implemented (P3.1):**
  - `LibraryViewMode` (`grid` / `list`, `@AppStorage("libraryViewMode")`, grid by default) is picked from the *View* menu at the leading edge of the toolbar. Both views pull to refresh.
  - `LibraryGridView`: `LazyVGrid` with adaptive columns of at least 110 pt. The width isn't scaled with Dynamic Type: when larger type changes the column count, cells move rows and the audit reports their text as not supporting Dynamic Type. The list view suits the largest sizes. Each cell is the cover, the title, and the author, wrapped rather than line-limited, because the audit reports a line limit as text that won't grow with Dynamic Type.
  - `LibraryListView`: plain `List`; each row has the cover (44 pt wide, scaled), title, author, a "1971 · 42%" line (year and reading progress, each left out when unknown), and the status glyph.
  - `BookCover` (shared by both, and later by Collections) shows the extracted cover from `CoverImageCache`, or the generated placeholder: title and author in white on one of eight dark tints, drawn in a `Canvas` so the audit doesn't treat the cover-sized type as text that ignores Dynamic Type, picked by `PlaceholderCover.tintIndex` (FNV-1a of the title, stable across launches).
  - Download state comes from `Book.fileStatus(downloadProgress:)` (Persistence), using the live progress from `DownloadManager.observeProgress()`: no glyph when downloaded; `icloud.and.arrow.down` when not; a progress ring while downloading; `exclamationmark.icloud` when it failed; `questionmark.folder` when the file is missing from its source and there's no downloaded copy. On the grid the glyph sits on a small material disc in the cover's top corner.
  - Reading progress is `Book.readingPercent`: nil until started, at least 1 %, and 100 % only when finished.
  - VoiceOver reads each cell or row as one element: label "Title, Author", value such as "Not downloaded" or "Downloaded, 42% read, Published 1971". Covers and glyphs are hidden.
  - UI tests: `-UITestSeedBooks` seeds four books (downloaded and part-read, placeholder not downloaded, failed, missing), and `AccessibilityAuditTests` audits the grid and the list. UI-test launches reset the view mode.

## Collections tab
Chosen layout: **collapsible sections (accordion) inside a `List`** with `.listStyle(.insetGrouped)` — native, VoiceOver-friendly, comfortable one-handed.
- Each section header: collection name, book count, chevron; tapping toggles expansion (state persisted).
- Expanded section: horizontal scrolling row of covers (fast to scan), with "See All" that pushes a full grid of that collection.
- A **Series** segment at the top (`Picker` with *Collections | Series*) uses the same accordion, books ordered by series position and labelled "#1, #2…".
- Swipe on a header → Rename / Delete (delete never deletes books). Drag to reorder collections (`sortOrder`).
- `+` button creates a collection (same flow as Settings).
- **As implemented (P4.1):**
  - `CollectionsView` puts a segmented *Collections | Series* picker above the list (in a top safe-area inset, so it stays over the empty states too); the choice and each list's collapsed sections are kept in `@AppStorage`. Both lists reuse `CollapsibleBookSection` (P3.4) and come from one stream each: `CollectionRepository.observeShelves()` (collections in the user's order, books by title) and `SeriesRepository.observeShelves()` (series by name, numbered books first in order, then unnumbered ones by title). Empty collections and series are shown, with a hint to add books from the library's long-press menu.
  - Series covers have a "#2" label (positions such as 1.5 show as "#1.5"), read by VoiceOver after the title.
  - An expanded section with books ends in a *See All* row that pushes the library grid (`LibraryGridView`) of that collection or series, with the same labels. Tapping and long-pressing books behave as in the library (`BookOpeningHost`, shared with the Library tab).
  - Swiping a header row, or long-pressing it, offers *Rename* (a name prompt, prefilled) and *Delete* (confirmation: "Its books stay in your library."). An empty or duplicate name (ignoring case) is explained in an alert. VoiceOver offers the swipe actions as actions. UI tests use the long-press menu: XCUITest's swipe on the header button doesn't open the swipe actions.
  - Reordering is a *Reorder* toolbar button (with two or more collections) that opens a sheet with the collections in an edit-mode list: drag handles, plus *Move Up* / *Move Down* accessibility actions. Each move saves at once. A sheet rather than dragging sections in place, which `List` doesn't support for sections. Series are ordered by name and have no manual order.
  - `+` in the toolbar creates a collection or a series, whichever is showing; the empty states have the same button. Settings has the same create and manage actions (P4.2).

## Settings
Grouped `Form`:
- **Book Sources** (details in [`REMOTE_SOURCES.md`](REMOTE_SOURCES.md))
  - One row per service: **iCloud Drive / Files**, **Dropbox**, **OneDrive**. Each shows *Not linked* or the account label + chosen folder path + last-synced time; a warning badge if it needs re-linking. The user can link any combination.
  - Tapping an unlinked row: iCloud → system folder picker; Dropbox / OneDrive → sign-in sheet (`ASWebAuthenticationSession`), then the in-app folder browser (*This Folder* / *Whole Dropbox/OneDrive*).
  - Tapping a linked row → detail screen: *Change Folder*, *Sync This Source*, *Unlink*, with a confirmation that states the outcome: not-downloaded books from that source are removed from the library, downloaded books stay (detached), and the remote files aren't changed. See [`REMOTE_SOURCES.md`](REMOTE_SOURCES.md#unlinking--detached-books).
  - **Sync Now** button (syncs all linked sources) with live progress per source (found / processed / errors). *Cancel* while running.
  - Footer text: access is read-only, the app never modifies your files, and nothing is sent anywhere except the service you linked. iCloud footer notes that other installed file providers (such as Google Drive) also work through this option.
- **As implemented (P2.8):**
  - `BookSourcesSection` shows the three rows. iCloud links through `.fileImporter` for folders, then syncs that source. Dropbox and OneDrive say "Coming in a later version" until P2.5 and P2.6; their sign-in sheet and in-app folder browser come with those adapters.
  - A linked row shows the folder path and "Synced <relative time>", or the sync's progress while it runs, and a red warning glyph for `needsRelink` or `error`.
  - `SourceDetailView` has Folder, Last Synced, and (after a sync) Books Found / Couldn't Read, plus *Sync This Source*, *Change Folder…* (*Choose Folder Again…* when access was lost), and *Unlink…*. The unlink confirmation reads: "N books not downloaded will be removed from your library. M downloaded books will stay. Your files in <service> won't be changed."
  - `SyncCoordinator` (App, `@MainActor @Observable`) runs one sync at a time for *Sync Now*, *Sync This Source*, and pull-to-refresh on the library list, and keeps each source's latest `SyncProgress`. *Cancel Sync* replaces the sync buttons while one runs.
  - `SyncBanner` sits at the top of the library: "<service>: Looking for books…" / "Reading 12 of 40" while syncing, otherwise "<service> needs to be linked again. Open Settings to choose the folder." when a source is `needsRelink`.
  - UI tests: `BookSourcesTests` (with `-UITestLinkedFolder`, which links an empty temporary folder at launch) and accessibility audits of Settings and the source detail screen.
- **Library**
  - *Author name format*: As stored · First Last · Last, First (live preview row using a sample author).
  - *Create Collection…* → name prompt (validates uniqueness).
  - *Create Series…* → name prompt.
  - *Manage Collections* / *Manage Series* → lists with rename/delete.
- **As implemented (P4.2):**
  - A *Library* row (between Book Sources and About) opens its own screen, `LibrarySettingsView`, with text-only *Create Collection…* and *Create Series…* buttons and *Manage Collections* / *Manage Series* links; the author name format row joins it in P4.3. A screen of its own rather than a section, like the system Settings app, so the top level fits on one screen: the accessibility audit can't check rows pushed off screen or lying under the translucent tab bar, and a first CI run with the section inline failed for both. Later Settings groups (Storage, About & Privacy) should follow the same pattern. The Version row lost its *About* header for the same reason, until P4.4's About & Privacy screen.
  - Creating and renaming use the Collections tab's name prompt (`ShelfEditing`): names are trimmed, and an empty or duplicate name (ignoring case) is explained instead of saved.
  - `ManageShelvesView` (a large title: the audit reports a long inline title as clipped) lists every collection (in the user's order) or series (by name) with its book count, as one VoiceOver element ("Le Guin, 2 books"). Tapping a row renames it; swiping offers *Delete*, and long-pressing offers *Rename* and *Delete*. Deleting asks first and keeps the books. The toolbar has `+` and, for two or more collections, *Reorder* (the Collections tab's sheet).
  - UI tests: `SettingsLibraryTests` (create, rename, delete, order, and audits of the Library screen and the lists in light and Dark Mode).
- **As implemented (P4.3):**
  - Settings › Library starts with an *Author Names* row showing the current choice, which opens `AuthorFormatView` (its own screen, so the Library screen stays within one screen for the audit).
  - An inline picker (*As Stored* · *First Last* · *Last, First*, checkmarked) and a *Preview* row of two sample authors, one stored each way ("Ursula K. Le Guin" and "Stephenson, Neal"), so *As Stored* visibly differs from the other two. No footnote below them: the audit's larger text pushed one off screen in CI.
  - The choice is `@AppStorage(AuthorDisplayFormat.storageKey)`, the key every view reads, so the library, collections, series, and book details change at once. UI tests reset it at launch.
  - UI test: `SettingsLibraryTests.testAuthorFormatPreviewsAndAppliesAppWide` (preview, the row's value, and the library and Collections tab labels, plus an audit).
- **Reading defaults** — default font, size, page colour (reader drawer edits per-session values; these are the starting defaults).
- **Storage** — space used by downloads, *Remove All Downloads* (its confirmation says how many detached books will also be removed from the library).
- **About & Privacy** — version, privacy policy link, open-source licences (acknowledgements for Readium and its dependencies, GRDB, ZIPFoundation), *Delete All App Data*.
