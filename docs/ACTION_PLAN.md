# Action Plan — Native iPhone E-reader

Source requirements: [`/Concept.md`](../Concept.md). Supporting specs are indexed in [`/Agents.md`](../Agents.md).

Each task has an id (`P<phase>.<n>`), a short description, and **Done when** acceptance criteria. Tick the box when merged. Phases are ordered by dependency; tasks inside a phase can often run in parallel (noted with ∥).

---

## Phase 0 — Prerequisites & project setup

> iOS apps must be built with Xcode on macOS. **Decision:** development happens on Windows and every build, test run, and TestFlight upload runs on **GitHub Actions macOS runners**. See [`CI_AND_BUILD.md`](CI_AND_BUILD.md). Because CI is the only build machine, **P0.6 comes before any app code**.

- [x] **P0.1 Bundle identifier** — decided: **`io.github.nick-mccarthy.ereader`**. Used in `project.yml` from the start. Registration is deferred (see P0.1a–c); simulator builds in CI don't need it.
- [x] **P0.1a Apple App ID** — *done by the owner with P6.6 (team `W4CBARCSFR`).* Register the identifier above as an explicit App ID with the **Data Protection** capability (Complete Until First User Authentication). Needs a paid Apple Developer Program membership.
- [x] **P0.1b Dropbox app** — *done by the owner: linked and synced from a TestFlight build.* App Console: scoped access, Full Dropbox, read-only scopes. Store the app key as the `DROPBOX_APP_KEY` repository variable.
- [x] **P0.1c Microsoft Entra app registration** — *done by the owner: linked and synced from a TestFlight build. The registration is in the owner's own directory (a free Azure account), as a personal Microsoft account has none.* Personal + work/school accounts, iOS public client, redirect `msauth.io.github.nick-mccarthy.ereader://auth`. Store the client id as the `MICROSOFT_CLIENT_ID` repository variable. iCloud Drive needs no setup.
- [x] **P0.2 Repo scaffolding** — `.gitignore` (Xcode, SPM, `Secrets.xcconfig`), `.swift-format`, `Config/Secrets.example.xcconfig`, README with build steps.
- [x] **P0.3 Xcode project** — SwiftUI app target `Ereader` (iOS 17+, iPhone only, portrait + landscape), local packages `Core`, `Persistence`, `EPUBMetadata`, `RemoteSources`, `BookStorage` per [`ARCHITECTURE.md`](ARCHITECTURE.md#module-layout). Swift 6 strict concurrency on. Defined in XcodeGen `project.yml` (required; `.xcodeproj` git-ignored).
  *Done when:* empty app with three tabs (Library / Collections / Settings) builds in CI; `swift test` passes in every package; a UI-test screenshot of the app shows up in the CI artifact.
- [x] **P0.4 Dependencies** — add via SPM and pin: Readium Swift Toolkit 3.11.1 (app target), GRDB 7.12.0 and Readium's ZIPFoundation fork 3.0.2 (`EreaderKit`). Commit `Packages/EreaderKit/Package.resolved` (pins the whole graph); CI enforces it. (No vendor auth SDKs; see [`ARCHITECTURE.md`](ARCHITECTURE.md#tech-stack-decision).)
- [x] **P0.5 Compliance skeleton** — `PrivacyInfo.xcprivacy`, `ITSAppUsesNonExemptEncryption = NO`, Data Protection entitlement, no ATS exceptions, all checked in CI by `scripts/check-compliance.sh`. See [`SECURITY_AND_APP_STORE.md`](SECURITY_AND_APP_STORE.md).
- [x] **P0.6 CI** — `ci.yml` per [`CI_AND_BUILD.md`](CI_AND_BUILD.md#githubworkflowsciyml-every-push-and-pull-request): pinned macOS image + Xcode, SPM cache, XcodeGen, lint, unit + UI tests on a simulator, `.xcresult` artifact. Repository variables for the public app ids.
  *Done when:* a PR shows a green check and downloadable test results.

## Phase 1 — Local data foundation

- [x] **P1.1 Database & migrations** — GRDB `DatabaseQueue` in Application Support with file protection; migration v1 creating all tables in [`DATA_MODEL.md`](DATA_MODEL.md) incl. FTS5 + triggers.
  *Done when:* migration unit tests pass on an in-memory DB; FTS search returns rows by title and author.
- [x] **P1.2 Repositories** ∥ — `BookRepository`, `CollectionRepository`, `SeriesRepository`, `BookmarkRepository`, `ReadingPositionRepository` with async `observe…` APIs.
- [x] **P1.3 EPUB metadata parser** ∥ — OPF parsing (title, authors + roles + file-as, date, series, cover href) per [`EPUB_METADATA.md`](EPUB_METADATA.md); placeholders for missing fields; cover thumbnail generation; hardening limits.
  *Done when:* fixture tests cover EPUB 2, EPUB 3, missing fields, each cover-discovery strategy, and malformed archives (no crash).
- [x] **P1.4 Author name normalisation** ∥ — stored-format detection, component parsing, `AuthorNameFormatter` with the three display modes.
  *Done when:* the tricky-names fixture table in `EPUB_METADATA.md` passes.
- [x] **P1.5 Local import** — Files-app import (`.fileImporter` for `.epub`) and "Open in…" handling (`CFBundleDocumentTypes` for `org.idpf.epub-container`); copy into `Books/local/`, parse, insert.
  *Done when:* importing a fixture EPUB shows it in the DB with cover and metadata. This gives a usable app before any cloud source exists (also useful for App Review).

## Phase 2 — Book sources (iCloud Drive, Dropbox, OneDrive) & sync

The user can link any combination of the three. Spec: [`REMOTE_SOURCES.md`](REMOTE_SOURCES.md).

- [x] **P2.1 Source abstraction** — `RemoteSource` protocol, `RemoteFile` / `RemoteChange` / `SyncCursor` types, `library_source` repository, `FakeRemoteSource` for tests.
- [x] **P2.2 OAuth + Keychain** — shared PKCE flow on `ASWebAuthenticationSession` (state check, code exchange, refresh, revoke), `TokenStore` on the Keychain.
  *Done when:* unit tests cover PKCE generation, state mismatch rejection, refresh-before-expiry, and that tokens never touch UserDefaults or the DB.
- [x] **P2.3 Remote ZIP reader** — provider-agnostic `ByteRangeReading` → EOCD / central-directory / entry fetch, inflate, ZIP64 support, full-download fallback.
  *Done when:* reads metadata from fixture EPUBs served by a fake ranged reader in tests, issuing ≤5 reads per book.
- [x] **P2.4 iCloud Drive / Files adapter** ∥ — folder picker, bookmark persistence + security-scoped access, enumeration incl. `.icloud` placeholders, coordinated fetch + evict for metadata, copy-to-sandbox download.
- [x] **P2.5 Dropbox adapter** ∥ — app key config + URL scheme, sign-in, folder browser (the in-app browser UI moved here from P2.8; add the adapter to `BookSources.remote(for:)` and `isAvailable`), recursive `list_folder` with saved cursor (incl. `reset`), ranged and full download.
- [x] **P2.6 OneDrive adapter** ∥ — Entra client id config + redirect, sign-in, folder browser (reuse the P2.5 browser UI), BFS `children` walk (+ `delta` on personal accounts), ranged and full download via pre-authenticated URL.
  *Done when (P2.4–P2.6):* each adapter passes tests against sanitised recorded responses (or a temp directory for iCloud), including pagination, deletions, and auth expiry.
  *Status (P2.5, P2.6):* done in code. `DropboxRemoteSource` and `OneDriveRemoteSource` are tested against scripted replies in the providers' documented shapes (`DropboxRemoteSourceTests`, `OneDriveRemoteSourceTests`), and Settings links them with sign-in and the in-app folder browser (`RemoteFolderBrowser`). OneDrive lists with the breadth-first walk every time; `delta` for personal accounts is left as an optimisation. They can't be used until the owner registers the apps (P0.1b, P0.1c) and sets the `DROPBOX_APP_KEY` and `MICROSOFT_CLIENT_ID` repository variables; until then the rows say "Not available in this build". Details in [`REMOTE_SOURCES.md`](REMOTE_SOURCES.md#dropbox-specifics).
- [x] **P2.7 Sync engine** — provider-agnostic: diff (new / changed / missing), bounded-concurrency metadata fetch, respects `userEditedFields`, saves cursor only on success, progress stream, cancellation, idempotent resume, multiple sources.
  *Done when:* fake-source tests cover nested folders, pagination, cursor resume, deletions, version changes, rate-limit retry, and two sources linked at once.
  *Status:* done in `LibraryServices/SyncEngine.swift` (`SyncEngineTests`). Adds `book.localFileVersion` (migration v2) so a changed downloaded book reports `isDownloadStale`. Details in [`REMOTE_SOURCES.md`](REMOTE_SOURCES.md#as-implemented-p27-libraryservicessyncengineswift).
- [x] **P2.8 Sources UI** — Settings *Book Sources* section (link / change folder / unlink per service, with the outcome-stating unlink confirmation), in-app folder browser for Dropbox and OneDrive, *Sync Now* with per-source progress, library banner, re-link prompts.
  *Status:* done for iCloud Drive / Files, which now links, syncs and unlinks from Settings (`UITests/BookSourcesTests`, `LibraryServicesTests/BookSourcesTests`). Dropbox and OneDrive, with their sign-in and the in-app folder browser, followed in P2.5 and P2.6. Details in [`UI_SPEC.md`](UI_SPEC.md#settings).
- [x] **P2.9 On-demand download** — `DownloadManager` actor; tap-to-download with progress, cancel, atomic move, backup exclusion; *Remove Download*.
  *Status:* the `DownloadManager` actor is done (`DownloadManagerTests`). Details in [`REMOTE_SOURCES.md`](REMOTE_SOURCES.md#as-implemented-p29-libraryservicesdownloadmanagerswift). The tap and menu items are wired up in P3.5 and P3.6, once P2.8 lets a source be linked.
- [x] **P2.10 Unlink & detached books** — per [`REMOTE_SOURCES.md`](REMOTE_SOURCES.md#unlinking--detached-books): remote files untouched; not-downloaded books deleted; downloaded books detached (backup flag cleared); deleting a detached book's file deletes the book; launch-time integrity pass; re-attach on re-link.
  *Done when:* tests cover unlink with mixed downloaded/not-downloaded books, cascade cleanup, Remove Download on a detached book, a missing detached file, and re-link re-attachment without duplicates.
  *Status:* done (`SourceUnlinkTests`; Remove Download on a detached book is in `DownloadManagerTests`). Details in [`REMOTE_SOURCES.md`](REMOTE_SOURCES.md#as-implemented-p210-libraryservicessourceunlinkerswift). The Settings UI that calls it is P2.8.

## Audit stage 1 fixes
From [`audit-stage-1-findings.md`](audit-stage-1-findings.md). High before P2.5; Medium before P2.7 unless noted; each with its own test and CI run.

- [x] **A1.1 Bound remote fetches by the limits** (F-B1 High, F-B3, F-C2) — reject entries whose declared compressed size exceeds the allowed uncompressed size plus deflate overhead; clamp `expectEntry` hints to `maxEntryBytes`; overflow-safe range arithmetic in `RangeCache`; throw on a negative `length()`; document the one-read-at-a-time assumption.
  *Done when:* tests with a lying central directory (huge compressed size, `Int64.max`) fail with `entryTooLarge` and never request more than the limit.
- [x] **A1.2 Orphaned Keychain cleanup** (F-A1) — at every launch, delete Dropbox / OneDrive Keychain items whose source id isn't the linked source of that kind (`OrphanedTokenCleanup`). Comparing with the database, rather than a first-launch flag, also covers a lost or reset database.
  *Done when:* a test with an in-memory store shows orphaned items are removed once and linked sources' items are kept.
- [x] **A1.3 Token store failure paths** (F-A2, F-A3, F-A4) — undecodable items become `needsRelink` and are deletable by `signOut`; after a successful refresh whose save fails, keep the fresh tokens in memory and retry the save; replace the `status: 0` sentinel with explicit error cases.
  *Done when:* tests cover a corrupt item, a failing save after refresh, and sign-out of a corrupt item.
- [x] **A1.4 Encoding-proof entity guard** (F-B2) — abort parsing from the `XMLParserDelegate` entity-declaration callbacks instead of (or as well as) the byte search.
  *Done when:* UTF-16 and UTF-8 entity fixtures are both rejected with `malformedXML`.
- [x] **A1.5 Cancellable, off-actor folder walk** (F-C1) — run the `FilesListing` walk off the actor's executor (`@concurrent` or a dedicated task), check cancellation per item, and stream results instead of collecting them all.
  *Done when:* a test cancels a walk of a large temporary tree and the stream ends with `cancelled` promptly.
- [x] **A1.6 Test fixes** (F-D1, F-D4) — rewrite the shared-refresh test with a gated fake HTTP client (no sleep) and a short `expires_in` so a non-shared refresh would make two requests; add iCloud tests for a file deleted between listings and for the stale-bookmark path (or document why it can't be triggered).
  *Done when:* the shared-refresh test fails if sharing is removed.
- [x] **A1.7 Import completeness** (F-D2, F-D3) — save series from EPUB metadata on import; detect a re-import of the same book (package identifier, else content hash) and offer to keep or replace instead of duplicating.
  *Done when:* importer tests cover series and duplicate import.
- [x] **A1.8 Library view hygiene** (F-E1, F-E2, F-E4, F-E5) — async, cached cover loading off the main actor; per-import state in `BookImportController`; a stored `@Bindable`-friendly alert flag instead of `Binding(get:set:)`; show an error state when the library can't be read. F-E1 is done (`CoverImageCache`); the Low items F-E2, F-E4, and F-E5 move to Phase 3 with the Library rework.
- [x] **A1.9 Accessibility automation** (F-F1, F-F2) — add a UI test running `performAccessibilityAudit()` on the Library (empty and with a seeded book in `-UITestMode`); hide the decorative cover from VoiceOver; label the import progress indicator.
  *Done when:* the audit test passes in CI.
- [x] **A1.10 Privacy-manifest coverage** (F-G1, F-G2) — list the required-reason APIs used by our sources and the Readium modules we link at the pinned version, add any missing declarations (System Boot Time if confirmed), and extend `check-compliance.sh` to grep our sources for required-reason APIs and fail when the manifest lacks the category; prove each compliance check fails on a deliberately broken branch. Re-check on every Readium bump.
  *Done when:* CI fails on a branch that adds an undeclared `UserDefaults` or `systemUptime` use.
  *Status:* done. A throwaway branch that added `ProcessInfo.processInfo.systemUptime` failed the "Compliance checks (source)" step in CI run 46086173090 ("sources use a SystemBootTime API … doesn't declare it"); the branch was then deleted. `UserDefaults` is already declared, so only an undeclared category can fail the check.
- [x] **A1.11 Flaky detached-book backup assertion** (P2.10) — `SourceUnlinkTests` failed once at "detached file is included in backups" (CI run 46133247252), then passed on re-run.
  *Cause:* on macOS, where `swift test` runs, `isExcludedFromBackup` settles after a delay. Diagnostic CI runs (46138912255, 46139081624, 46139268490) repeated the unlink hundreds of times. The clear never threw and read back `false` straight away, yet a later read sometimes returned `true` for up to about 0.45 s before settling on `false` for good. `SourceUnlinker` was correct; the test read too early.
  *Fix:* tests read the flag through `backupExclusion(of:settlingOn:)`, which waits up to 5 s for the expected value and still fails if it never arrives. `DetachedBookCheck.run` now also puts every kept detached file back into backups at each launch, so a clear missed during an unlink is repaired.
  *Done when:* CI is green with the new launch-repair test.

## Phase 3 — Library UI

- [x] **P3.1 Grid & List views** with download state badges, placeholder covers, progress %.
  *Status:* done. Grid and list with a persisted *View* menu, generated placeholder covers, download badges driven by `DownloadManager` progress, and reading progress. Details in [`UI_SPEC.md`](UI_SPEC.md#library) (as implemented, P3.1). The source glyph and detached/missing details in rows come with P3.6 and P3.7.
- [x] **P3.2 Sort menu** — Recently viewed, Title, Author, Publication date, Downloaded/Not downloaded; asc/desc; persisted.
  *Status:* done. *Sort* menu with key and direction in `@AppStorage`, driving `LibraryQuery`. Details in [`UI_SPEC.md`](UI_SPEC.md#library) (as implemented, P3.2).
- [x] **P3.3 Search bar** — FTS5-backed, debounced, both author orders.
  *Status:* done. `.searchable` with a 150 ms debounce into `LibraryQuery.searchText`, and a "No Results" screen. Details in [`UI_SPEC.md`](UI_SPEC.md#library) (as implemented, P3.3).
- [x] **P3.4 Collections view mode** — grouped accordion inside the library (shares component with P4.1).
  *Status:* done. *Collections* in the *View* menu groups the library's results by collection in collapsible sections (`CollapsibleBookSection`, reused by P4.1), then *Not in a Collection*. Details in [`UI_SPEC.md`](UI_SPEC.md#library) (as implemented, P3.4).
- [x] **P3.5 Tap behaviour** — open if downloaded, otherwise download then open.
  *Status:* done. `BookOpener` (LibraryServices) opens, downloads then opens, or cancels a running download, and explains failures (offline, re-link, missing, changed). Details in [`UI_SPEC.md`](UI_SPEC.md#library) (as implemented, P3.5).
- [x] **P3.6 Long-press menu** — Edit Details sheet (incl. author stored format & custom cover), Add to Collection, Add to Series, Download/Remove Download, Remove from Library.
  *Status:* done. `.contextMenu` on every book with the five items, the Edit Details / Add to Collection / Add to Series sheets, and `BookEditor` (LibraryServices) for edits, covers, revert, and removal. *Remove from Library* is only offered for local imports and detached books (open question 3). Details in [`UI_SPEC.md`](UI_SPEC.md#library) (as implemented, P3.6).
- [x] **P3.7 Empty states & accessibility pass** (Dynamic Type, VoiceOver, dark mode).
  *Status:* done. *No Books Yet* with *Connect iCloud Drive* and *Import a File*; the source glyph (crossed out when detached, read as "Not linked"); accessible secondary text on the remaining empty states; audits of every Phase 3 screen in light and Dark Mode. The off-screen grid report (lazily unloaded cells below the first row) is excluded in `AuditSupport` rather than giving up the lazy grid. Details in [`UI_SPEC.md`](UI_SPEC.md#all-screens).
- [ ] **P3.8 Letter bars and A–Z index** (owner request, not in the concept) — sorted by Title or Author, a bar with the letter heads each letter's books in the grid and the list, and an A–Z index down the right edge scrolls to a letter when tapped or slid along, as in Kindle's app. See [`UI_SPEC.md`](UI_SPEC.md#library).
  *Phase done when:* every library item in the concept works end-to-end against the local DB and at least one linked source of each kind. *Status:* done for local imports and iCloud Drive / Files; Dropbox and OneDrive wait for their adapters (P2.5, P2.6).

## Phase 4 — Collections, series & settings

- [x] **P4.1 Collections tab** — accordion of collections, horizontal cover rows, See All grid, rename/delete/reorder; *Collections | Series* switch with series ordering. Layout rationale in [`UI_SPEC.md`](UI_SPEC.md#collections-tab).
  *Status:* done. `CollectionsView` with a *Collections | Series* picker over `CollapsibleBookSection` accordions fed by `observeShelves()` (Persistence), "#n" labels on series books, *See All* grids, swipe to rename or delete, a *Reorder* sheet for collections, and `+` to create either. Details in [`UI_SPEC.md`](UI_SPEC.md#collections-tab) (as implemented, P4.1).
- [x] **P4.2 Create collection / series from Settings** + manage lists.
  *Status:* done. Settings › Library (a screen of its own) has *Create Collection…*, *Create Series…*, and *Manage Collections* / *Manage Series* (`ManageShelvesView`: rename by tap, delete by swipe or long press, `+`, *Reorder*), sharing the Collections tab's prompts. Details in [`UI_SPEC.md`](UI_SPEC.md#settings) (as implemented, P4.2).
- [x] **P4.3 Author name format setting** with live preview; applies app-wide immediately.
  *Status:* done. Settings › Library › *Author Names*: an inline picker with a preview of two sample authors (one stored each way), on the `@AppStorage` key every view reads. Details in [`UI_SPEC.md`](UI_SPEC.md#settings) (as implemented, P4.3).
- [x] **P4.4 Storage & privacy settings** — downloads size, Remove All Downloads, Delete All App Data, licences, privacy policy link.
  *Status:* done. The privacy policy link points to the hosted policy (added with P6.5). Settings › Storage (`LibraryStorage`: sizes, *Remove All Downloads*) and Settings › About & Privacy (version, privacy statement, licences for every resolved package, *Delete All App Data* via `AppDataEraser`). Details in [`UI_SPEC.md`](UI_SPEC.md#settings) (as implemented, P4.4).
- [x] **P4.5 Series auto-population** from `calibre:series` / EPUB 3 collection metadata during sync (non-destructive to user assignments).
  *Status:* done with P2.7: sync (like local import) saves the EPUB's series unless the user already put the book in a series.
- [x] **P4.6 App appearance** (owner request, not in the concept) — Settings › Appearance: *System*, *White*, *Sepia*, *Dark*, or *Custom* background and text colours for the app outside the reader, like the reader's page colours.
  *Status:* done. `AppAppearanceModifier` at the root, `AppPalette` (Core) derives readable secondary text, row, and button colours, and each screen uses `.themedScreen()` and `ThemedRows`. The reader's *Black* page colour, too close to *Dark*, was dropped separately (with the other small owner requests). See [`UI_SPEC.md`](UI_SPEC.md#appearance).

## Audit stage 2 fixes
From [`audit-stage-2-findings.md`](audit-stage-2-findings.md). High before P5.2; Medium before P5.8 unless noted; Low when the file is next touched. Each fix has its own test and CI run.

- [x] **A2.1 Keep book content offline** (F2-A1 High, F2-A2, F2-J2). Stop every `http`/`https` load and non-link navigation from book content. The likely route is a `WKContentRuleList` that blocks remote URLs, added to each spread web view's `userContentController`: Readium 3.11.1 doesn't expose the web view configuration, so this needs the owner's choice between reaching the web views through the navigator's view hierarchy and asking Readium upstream for a hook. Add a UI-test EPUB that references a remote image and a scripted redirect, and show both are blocked. Update `READER.md` (including F2-A2's note) and the `SECURITY_AND_APP_STORE.md` checklist.
  *Status:* done. Readium already had a public hook, `EPUBNavigatorDelegate.navigator(_:setupUserScripts:)`, so nothing reaches into its views: `BookContentBlocker` adds a WebKit content rule list blocking `http(s)`, `ws(s)`, `ftp`, and `file` loads to each web view as it is created. UI test: a book whose script fetches and redirects to `https://example.com/` stays *Network blocked*. Details in [`READER.md`](READER.md#as-implemented-p51).
- [x] **A2.2 Delete All App Data waits for sync** (F2-C1 High, F2-G2). Make `SyncCoordinator.reset()` wait until the engine's own sync has stopped, not just the stream reader. Set `running` before the first `await`, so a reset or cancel in that window isn't lost. Have the erase refuse (or wait) while `SyncEngine` is syncing. Clear SQLite's free pages after the erase (`secure_delete`, or `VACUUM` plus `wal_checkpoint(TRUNCATE)`). Test: an erase during a held sync leaves the database empty.
  *Status:* done. `SyncEngine` registers each sync as a task before it suspends and has `cancelAndWait()`. `AppDataEraser` calls it before erasing, and so does `SyncCoordinator.reset()`, which now runs the whole sync, the source lookup included, inside its `running` task. `AppDatabase.eraseAllData()` deletes in one transaction, then runs `VACUUM` and a truncating WAL checkpoint. Tests: an erase while a sync's metadata read is held leaves no books, series, or source; after an erase, an on-disk database file and its log no longer contain the deleted titles or authors.
- [x] **A2.3 One download per book** (F2-B1, F2-B2). Register the download task in `DownloadManager.download` before any `await`, so concurrent calls join it. If the database update fails after `commitDownload`, delete a freshly committed file that nothing references. Test: two `download` calls started together make one remote download, and cancelling at the commit step leaves no orphaned file. *Done:* `download` registers its task before reading the book; the save after the commit runs in its own task, and a new file is deleted if it fails. Tests in `DownloadManagerTests`.
- [x] **A2.4 Narrow the list-row audit exclusion** (F2-F1). Skip a Dynamic Type report only when its element is outside the window at audit time. Re-run every audit and fix any real issues it then reports. *Done:* a list row's report is skipped only when it's outside the window. The re-run reported three on-screen rows (Settings' *Storage* and *About & Privacy*, *Delete All App Data…*); they're plain SwiftUI text, and `testLowestRowsGrowWithDynamicType` shows they grow at an accessibility size, so only those three are skipped, by name. See [`UI_SPEC.md`](UI_SPEC.md#all-screens).
- [x] **A2.5 Room for the UI tests** (F2-J1). Raise the UI-test step timeout and the job limit, or split the UI tests across parallel jobs, so P5.2–P5.8 fit. Record the step time in `CI_AND_BUILD.md`. *Done:* step timeout 30 → 45 min, job 55 → 75 min; times and the split-the-tests threshold are in [`CI_AND_BUILD.md`](CI_AND_BUILD.md).
- [x] **A2.6 Low findings** (F2-C2, F2-D1, F2-D2, F2-E1, F2-G1, F2-I1). Fix each one when its file is next touched: the reader ones (C2, D2, I1) with P5.2; the others when their files change. *Progress:* D1, E1, and G1 are fixed (the saver's injected sleep, the reworded localisation convention, and `#if DEBUG` UI-test mode); With P5.2: C2 (the position is saved under a background-task assertion) and D2 (*Protected Book* tested and audited in Dark Mode, a missing file tested) are fixed; I1 needs no change, because Readium 3.11 deprecates `Publication.close()` and releases the archive on `deinit`.

## Phase 5 — Reader

Spec: [`READER.md`](READER.md).

- [x] **P5.1 Readium integration** — open publication from local file, present `EPUBNavigatorViewController` in SwiftUI, restore/save locator, update `lastOpenedAt`. Graceful DRM / corrupt-file errors.
  *Status:* done. `ReaderView` checks the file (`EPUBReadability`, EPUBMetadata: DRM licences, encrypted content, damage), opens it with `AssetRetriever` + `PublicationOpener(parser: EPUBParser())`, and hosts `EPUBNavigatorViewController` in `ReaderContainerView`. `ReadingPositionSaver` (LibraryServices) restores the saved `Locator` and saves each new one after ~1 s, and at once on close or backgrounding. `BookOpener` already sets `lastOpenedAt`. Web links open in Safari View Controller only. Details in [`READER.md`](READER.md#as-implemented-p51).
- [x] **P5.2 Chrome & gestures** — tap toggles chrome; horizontal drag only turns pages (never toggles chrome); back button returns to library.
  *Done when:* XCUITest verifies tap shows chrome and swipe does not.
- [x] **P5.3 "Aa" drawer — Font tab** — font family (incl. bundled fonts), size, line/letter/word/paragraph spacing.
- [x] **P5.4 "Aa" drawer — Layout tab** — page colour/theme, continuous scrolling, alignment (+ hyphenation), orientation lock. *As built:* White, Sepia, and Dark page colours (Black was later dropped at the owner's request); custom colours are P5.4a. See [`READER.md`](READER.md#as-implemented-p53p54).
- [x] **P5.4a Custom page colour** — a *Custom* page colour with background and text colour pickers (`EPUBPreferences.backgroundColor`, `textColor`), checked for contrast.
- [x] **P5.5 Bookmarks** — add/remove bookmark button with filled state; bookmarks drawer (sorted, tap to jump, swipe to delete).
- [x] **P5.6 Chapter navigation drawer** — nested TOC with current-chapter highlight.
- [x] **P5.7 Progress bar** — draggable slider with percentage and chapter preview; navigates on release.
  *Status (P5.4a–P5.7):* done, in one change. See [`READER.md`](READER.md#as-implemented-p54ap57).
- [x] **P5.8 Reader QA** — test with EPUB 2, EPUB 3, fixed-layout, RTL, image-heavy and very long books; memory leak check.
  *Status:* done. Generated QA books and `ReaderQATests`; fixes for very long contents, the current chapter inside a part, and the right-to-left slider; a debug-build leak check; the UI tests split into two parallel CI jobs. See [`READER.md`](READER.md#as-implemented-p58).

## Phase 6 — Hardening & release

- [x] **P6.1 Security review** against every item in [`SECURITY_AND_APP_STORE.md`](SECURITY_AND_APP_STORE.md); parser fuzzing; log audit.
  *Status:* done. Each platform-security item was checked against the code and its notes added to the checklist. Fixed: Data Protection on cover thumbnails, the database's `-wal` and `-shm` files, and temporary book copies. Added `EPUBFuzzTests` and a CI check that fails on any logging. The unlink no-write tests and the read-only scopes are left for the Dropbox and OneDrive adapters (P2.5, P2.6); the App Store items belong to P6.5 and the release gate to P6.6.
- [x] **P6.2 Performance** — library with 5 000 books scrolls at 60/120 fps; sync of 1 000 books completes without memory spikes; cold launch < 1 s on recent devices.
  *Status:* done as far as CI can check; frame rate and launch time on a phone need a real device (after P6.6). Fixed: observations keep only the newest value for a busy consumer, so a sync doesn't queue a full library per book; the UI tests' seed books are saved in one transaction. Tests: `LibraryScaleTests` (each sort and a search of 5 000 books under 3 s, a limit for regressions such as a query per row; batch saves; a busy observer skips to the newest list), `SyncScaleTests` (1 000 books with 1 200 × 1 800 covers sync with peak memory growth under 250 MB), and `UITests/LibraryPerformanceTests` (scrolling the grid and list, and searching, with 5 000 books; launch time). The UI tests record time, CPU, and memory in the `.xcresult` without failing on them, since a CI simulator's numbers don't predict a phone's. Details in [`CI_AND_BUILD.md`](CI_AND_BUILD.md).
- [x] **P6.3 Offline behaviour** — downloaded books fully usable in airplane mode; clear messaging for undownloaded ones.
  *Status:* done. Downloaded books need no network: they open from the device, the reader blocks all network loads (A2.1), and covers are local; a stale copy that can't be refreshed opens as it is (P3.5). Tapping a book that isn't downloaded says *You're Offline* (`BookOpener`, P3.5). New: a sync that can't connect says "You're offline. Sync again when you're connected." and changes nothing (`SyncEngineTests.offline`); and an iCloud download that waits for a connection can now be cancelled by tapping the book again (`FilesRemoteSource`). Details in [`REMOTE_SOURCES.md`](REMOTE_SOURCES.md#robustness).
- [ ] **P6.4 Provider approvals** — apply for Dropbox production status; complete Microsoft publisher verification. Both are free. See [`SECURITY_AND_APP_STORE.md`](SECURITY_AND_APP_STORE.md#provider-requirements).
- [ ] **P6.5 App Store assets** — icon, screenshots (no copyrighted covers), privacy label, privacy policy page, reviewer notes (no demo account: nothing needs a sign-in).
  *Screenshots:* taken by the *App Store screenshots* workflow on two simulators (1206 × 2622, the size App Store Connect requires, and 1320 × 2868) with public-domain Standard Ebooks books and a clean status bar ([`CI_AND_BUILD.md`](CI_AND_BUILD.md#app-store-screenshots)). For those books' covers, an SVG cover is now drawn from the raster image it holds ([`EPUB_METADATA.md`](EPUB_METADATA.md)).
  *Status:* the icon is done (the owner's moth-and-book artwork, in `Assets.xcassets/AppIcon`, with P6.6). The privacy policy page is done: `site/privacy/index.html`, published to <https://nick-mccarthy.github.io/Mobile-Ereader/privacy/> by `pages.yml` and linked from Settings › About & Privacy. The App Store Connect fields, the App Privacy answers (*Data Not Collected*), and the notes for App Review are drafted in [`APP_STORE_LISTING.md`](APP_STORE_LISTING.md). The name (*Moth Ereader*), the description, subtitle, and keywords are written, and the screenshots taken. The owner decided the price ($2.99) and to sell as an individual. Still to do (owner, in App Store Connect): the Paid Apps agreement with banking and tax, the Small Business Program, EU trader status, and entering the listing and uploading the screenshots.
- [x] **P6.6 Release workflow** — `release.yml` per [`CI_AND_BUILD.md`](CI_AND_BUILD.md#githubworkflowsreleaseyml-manual-workflow_dispatch-or-v-tags-on-main-only): signing secrets in a protected `release` environment, archive, export, upload to TestFlight. Set this up early (after Phase 1) so the owner can test on a real iPhone throughout.
  *Status:* done: a run from `main` put a build in TestFlight, and the owner installed it on an iPhone. Written (`release.yml`, `Config/ExportOptions.plist`, Release signing in `project.yml`, the app icon). The owner registered the App ID, the App Store Connect app, the distribution certificate, and the *Moth Team Profile* profile, and holds the API key; setup steps are in [`CI_AND_BUILD.md`](CI_AND_BUILD.md#one-time-setup-owner-p01a-and-p66). The first runs found three problems, fixed in #41: malformed secrets now fail with a message naming the secret, the App Store Connect key is rebuilt as an exact PEM file, and the app target is iPhone only (as an iPad app, App Store Connect required all four orientations).
- [ ] **P6.7 TestFlight beta → App Store submission.**

## Phase 7 — Comics

- [x] **P7.1 Comic reader** — a Comics tab like the library, a chapters page (title card, back button, chapter list), and a vertically scrolling chapter viewer in Readium with a back button, a chapter menu, and *Back to Top*. Comics folders are linked, synced, and unlinked apart from the books', with the folder structure explained in the app. Asked for by the owner after 1.0. See [`COMICS.md`](COMICS.md).
- [x] **P7.4 Previous and next chapter** — arrows at the bottom of the chapter viewer with the chapter's number between them; a chapter that isn't downloaded is downloaded first. Asked for by the owner.
- [x] **P7.2 Smaller chapter viewer controls** — three small floating buttons in the corners replace the full-width bars, so they don't cover the page. Asked for by the owner after the first 1.1.0 TestFlight build.
- [ ] **P7.3 Linking after the first sign-in** — Dropbox and OneDrive should link on the first try. The folder browser now waits for the sign-in page to close, and the row says when a sign-in didn't finish or a folder is still to be chosen. Open until the owner confirms it on a real OneDrive account. Reported by the owner from the 1.1.0 TestFlight build.
  *Done when:* a linked folder with a folder per comic and a CBZ per chapter shows up in the tab, a chapter reads from top to bottom and keeps its place, and unlinking comics or books leaves the other as it was.

## Later / nice-to-have (not in concept, don't build without asking)
- Background sync (`BGAppRefreshTask`), multiple root folders per source, cross-source duplicate detection, built-in Google Drive (needs restricted-scope assessment), WebDAV / OPDS servers (Calibre-Web, Kavita), highlights & notes, iCloud sync of reading positions/bookmarks, per-book reader preferences, iPad layout, widgets, text-to-speech (Readium TTS).

## Open questions for the owner
1. **Distribution:** personal use only, or public App Store? (Public needs Dropbox production approval and Microsoft publisher verification, both free.)
2. **Bundled fonts:** any specific fonts wanted beyond system serif/sans and an accessibility font? *For now (P5.3):* the iOS fonts Readium recommends, plus the three accessibility fonts Readium bundles (OpenDyslexic, AccessibleDfA, iA Writer Duospace). Others, such as Literata or Atkinson Hyperlegible, would need their font files added to the app (OFL-licensed) and declared with `CSSFontFamilyDeclaration`.
3. **Remove from Library for synced books:** P3.6 offers it only for local imports and detached books, because a linked source's book would come back at the next sync. Should it be offered for synced books too, remembering the removed file so sync skips it (an "excluded files" list, with a way to undo in Settings)?
4. ~~**Privacy policy URL**~~ *Answered:* GitHub Pages from this repository, <https://nick-mccarthy.github.io/Mobile-Ereader/privacy/> (`site/privacy/index.html`). Its contact is the owner's email address, as is the Support page's (<https://nick-mccarthy.github.io/Mobile-Ereader/support/>, `site/support/index.html`), the App Store's Support URL (P6.5).
