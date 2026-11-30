# Audit stage 2 — findings

Results of the audit planned in [`audit-stage-2.md`](audit-stage-2.md), run on 2026-11-29 against `main` at `6b687f9`. The code under audit is the P5.1 branch head merged in Nick-McCarthy/Mobile-Ereader#22, whose CI run 46292713195 is green (199 package tests, every UI test).

## Summary

| Severity | Count | Fix by |
|---|---|---|
| Critical | 0 | — |
| High | 2 | before P5.2 |
| Medium | 3 | before P5.8 (or the task named in Action) |
| Low | 10 | when the file is next touched |

**Verdict: P5.2 can start once `A2.1` (F2-A1) and `A2.2` (F2-C1) are fixed.**
- **Network access from books:** book content can reach the network, against `SECURITY_AND_APP_STORE.md`. Readium's web view runs book JavaScript and blocks no remote loads, and only link taps reach our delegate.
- **Delete All App Data:** it can finish while a sync is still writing, so books and sources may come back afterwards (guideline 5.1.1(v)).
- **What holds:** no credential, path, or parsing limit from stage 1 has regressed. The new DRM check and the saved `Locator` are handled defensively. Every resolved package has its licence.

**How the evidence was gathered:**
- Code reading (the file:line cited in each finding).
- Readium 3.11.1 source, read with `gh api` (`Sources/Navigator/EPUB/EPUBSpreadView.swift`, `EPUBNavigatorViewModel.swift`, `EPUBNavigatorViewController.swift`, `Navigator.swift`, `Publication.swift`).
- CI run 46292713195 (its step timings), and the P4.4 UI-test failure quoted in F2-F1.

The audit changed no code, so no new CI run was needed. Each fix task brings its own test and CI run.

**Deferred: these need a device, so they were not checked:**
- What VoiceOver reads inside Readium's web view, and manual Dynamic Type passes.
- Library and Collections performance with a large library.
- Background behaviour: a sync or download as the app is suspended, and the reader's flush before suspension.
- Navigator memory leaks (Instruments, part of P5.8).

## Findings

Ordered by severity. "Rule" cites the skill reference or project doc each finding is judged against.

| Id | Area | Severity | File:line | Finding | Evidence | Rule | Action |
|---|---|---|---|---|---|---|---|
| F2-A1 | A | **High** | Readium `EPUBSpreadView.swift:74-76`, `:651-665`; `App/Features/Reader/ReaderView.swift` | Book content can reach the network. Readium builds each spread's `WKWebView` with a default configuration plus its `readium:` scheme handler, with JavaScript on, and adds no content blocking. A book's `<img src="https://…">`, CSS `@import`, `fetch()`, or `<iframe>` loads from the internet: a tracking pixel can report what is being read. `decidePolicyFor` only intercepts `.linkActivated`; every other navigation (a script setting `location`, `<meta http-equiv="refresh">`) is allowed, so a book can replace its own page with a remote web page inside the reader. Confirms lead L1. | Readium source as cited. No `WKContentRuleList`, no `limitsNavigationsToAppBoundDomains`, no policy for non-link navigations. ATS doesn't stop HTTPS loads. | `READER.md` Performance & safety ("Block external network loads from book content"); `SECURITY_AND_APP_STORE.md` "WebView content" | `A2.1` (fixed) |
| F2-C1 | C | **High** | `App/Features/Settings/SyncCoordinator.swift:41-66`; `LibraryServices/SyncEngine.swift:114-121` | `reset()`, used by *Delete All App Data*, cancels and awaits only the task that reads the progress stream. Cancelling it ends the stream, whose `onTermination` cancels the engine's own task, but nothing waits for that task to stop. `eraseAll()` can then run while the engine is still in `applyListing` or a metadata save, and the books, or the source's cursor, come back after the erase. There is also a gap: `running` is set only after `await bookSources.linkedSources()`, so a reset in that window waits for nothing and the sync then starts on the erased database. | Code reading. No test erases during a sync. | Guideline 5.1.1(v) (account / data deletion); `cancellation.md`, `unstructured.md` | `A2.2` (fixed) |
| F2-B1 | B / C | Medium | `LibraryServices/DownloadManager.swift:59-72` | Actor reentrancy: `download` checks `tasks[bookId]`, then awaits `books.book(id:)`, and only then registers its task. Two calls that arrive together, such as a quick double tap on a book that isn't downloaded, both pass the check and start two downloads into the same `<bookId>.partial`. The second `tasks[bookId] = task` overwrites the first, so *Cancel* stops only one of them. | The test "Two requests for the same book share one download" waits until the first download is already running (`waitForHeldDownloads(1)`), so it never covers this. | `actors.md` (reentrancy: no await between check and update) | `A2.3` (fixed) |
| F2-F1 | F | Medium | `UITests/AuditSupport.swift:59-65`, `:82` | `lowerListCellFrames` skips Dynamic Type reports for every list or form row below the first, on screen or not. The rows it was added for (P4.4) were on screen: Settings' "Storage" at y 621 and "About & Privacy" at y 673 on an 844-pt screen. So the exclusion may hide real Dynamic Type problems on every Settings and manage screen. Confirms lead L7. | The P4.4 UI-test failure that led to the exclusion: "Dynamic Type font sizes are partially unsupported on … "Storage" (32.0, 621.8, 60.0, 20.3)". | `testing-automated.md` (exclusions must be narrow); `UI_SPEC.md#all-screens` | `A2.4` (fixed) |
| F2-J1 | J | Medium | `.github/workflows/ci.yml:106` | The UI-test step took 26 min 32 s of its 30-minute timeout (CI run 46292713195, 18:02:36 to 18:29:08). The P5.2–P5.8 tests will push it over, and a timeout looks like a flake. | Step timings from `gh run view --json jobs`. | `CI_AND_BUILD.md` | `A2.5` (fixed) |
| F2-A2 | A | Low | Readium `EPUBSpreadView.swift:550-560`, `:634-640` | Readium's script message handlers (`tap`, `keyEventReceived`, `selectionChanged`, `log`, …) are registered in the book's own frame, so book JavaScript can post fake taps, key presses, or selections. None of them is app-privileged: the worst outcome is a chrome toggle or a page turn. | Readium source. | `READER.md` ("never inject app-privileged JS bridges") | Won't fix (Readium's design); note it in `READER.md` with A2.1, and recheck when P5.2 handles taps. |
| F2-B2 | B | Low | `DownloadManager.swift:181-195` | If the download is cancelled after `commitDownload` moved the file into place but before the database update, GRDB refuses the write from the cancelled task. The catch block then restores the old state and leaves an unreferenced `Books/remote/<bookId>.epub` that nothing counts or deletes. | Code reading. The `Task {}` in the catch block shows GRDB rejects cancelled writes. | `cancellation.md` | With `A2.3` (fixed) |
| F2-C2 | C / H | Low | `ReaderView.swift:41-43`; `LibraryServices/ReadingPositionSaver.swift` | The flush when the scene leaves `.active` runs in an unstructured `Task` with no background-task assertion, so a quick suspension can drop the last second of reading. A failed save is kept only in the saver's memory and is lost with the reader. Confirms part of lead L5. A late `locationDidChange` after *Close* only saves a correct position, so it is harmless. | Code reading. | `background-execution` `task-assertions.md` | Fixed with P5.2 (`BackgroundTaskAssertion`). A failed save is still kept only in memory and retried on the next change or close. |
| F2-D1 | D | Low | `Tests/LibraryServicesTests/ReadingPositionSaverTests.swift:34-38`; `UITests/AuditSupport.swift`; `UITests/LibraryOpenTests.swift` | Timing-based waits: the debounce test polls up to 5 s, the audits re-run after 2 s, and UI tests poll with `RunLoop`. Each has a generous bound and none has flaked, but an injected clock would make the saver test exact. Confirms lead L6. | Code reading. | `swift-testing-pro` `async-tests.md` | Fixed with `A2.6`: the saver takes an injected sleep and the test releases it. The audit re-run and the UI tests' `RunLoop` waits stay (bounded, needed for the simulator). |
| F2-D2 | D | Low | `UITests/LibraryOpenTests.swift` | Reader UI gaps: no test for the *Protected Book* and *Book File Missing* states, and no Dark Mode audit of the reader's failure screen. The DRM logic itself is unit-tested (`EPUBReadabilityTests`). | Code reading. | Action plan P5.1 "Graceful DRM / corrupt-file errors" | Fixed with P5.2: `testProtectedAndMissingBooksExplain`. |
| F2-E1 | E | Low | `App/Resources/Localizable.xcstrings` | The string catalog holds no strings, although `CONVENTIONS.md` says every user-facing string is in it. Views use `LocalizedStringKey` and `String(localized:)`, so strings are extractable, but extraction only happens in Xcode's IDE, which this project never runs. | `json.load(…)["strings"]` is empty. | `CONVENTIONS.md`; `swiftui-pro` `localization.md` | Fixed with `A2.6`: the convention now says strings must be localisable and the catalog is filled by `xcodebuild -exportLocalizations` before translation work. |
| F2-G1 | G | Low | `App/AppEnvironment.swift:154`; `App/UITestBook.swift` | `-UITestMode` (an in-memory library, seed data) is honoured in release builds, and the UI-test EPUB (about 2 KB) ships in the binary. Users can't pass launch arguments to an App Store build, so it isn't reachable. Confirms lead L8. | Code reading. | `appstore-review` 1.8 (no debug features in release) | Fixed with `A2.6`: UI-test mode and the test books are `#if DEBUG` (the UI tests build Debug). |
| F2-G2 | G | Low | `Persistence/AppDatabase.swift:49-58` | *Delete All App Data* uses `DELETE FROM`, which leaves the old rows in SQLite's free pages and in the WAL until they are overwritten. Data Protection still covers the file. | Code reading. No `secure_delete`, `VACUUM`, or `wal_checkpoint(TRUNCATE)`. | `SECURITY_AND_APP_STORE.md`; guideline 5.1.1(v) | With `A2.2` (fixed) |
| F2-I1 | I | Low | `ReaderView.swift:124-150` | `ReaderModel` never calls `publication.close()`. Readium's `Publication` is `Closeable` and has no `deinit` that closes it, so the archive stays open until its objects are freed. Confirms lead L9. | Readium `Publication.swift:12`. | `readium-mobile` (close publications); `READER.md` Performance | No change needed: Readium 3.11 deprecates `close()` and releases the archive on `deinit`. Noted in `READER.md`. |
| F2-J2 | J | Low | `docs/SECURITY_AND_APP_STORE.md:13` | The checklist says book content can't reach the network, which F2-A1 shows is not yet true. | — | `AGENTS.md` rule 2 (keep docs in sync) | With `A2.1` |

## Workstream checks

Every check in [`audit-stage-2.md`](audit-stage-2.md) is listed with its result. "OK" means checked with no finding.

**A. Reader web content and links**
- Network from book content: **F2-A1**.
- Book JavaScript and bridges: **F2-A2**. No app-privileged handler is reachable.
- `presentExternalURL`: OK. Only `http`/`https`, only from a `.linkActivated` tap (Readium's `didTapOnExternalURL`), and only in `SFSafariViewController`. `mailto:`, `tel:`, and custom schemes are ignored. Plain `http` is kept: Safari View Controller shows the address and marks it *Not Secure*, and the user tapped it.
- Internal links: OK. Readium relativises them against `publicationBaseURL` and navigates itself.
- `presentError` / `didFailToLoadResourceAt`: OK. `NavigatorError` has one case, `copyForbidden` (DRM only). Resource failures are logged by Readium.

**B. Untrusted input**
- `EPUBReadability` limits: OK (it reads through `EPUBArchive` and `Markup.parse`).
- DRM detection: OK. Lead L2 is dismissed: Readium can decrypt nothing without content protections, so any cipher other than font obfuscation is right to block, and a missing `Algorithm` is malformed.
- Synced names never become device paths: OK (files and covers are named by book id).
- Downloads: **F2-B1**, **F2-B2**. The size check, atomic rename, backup exclusion, and partial-file cleanup are otherwise OK.
- Custom covers: OK. `CoverThumbnail.make(fromUserImage:limits:)` is used, and picked files over the size limit are refused (`BookDetailsSheet.readImage`).
- Saved `Locator`: OK. It is parsed with `JSONSerialization` and Readium's failable init, and starts the book at the beginning on failure.

**C. Concurrency**
- Button-started `Task`s: lead L3 is dismissed. Destructive actions confirm first; *Delete All App Data* swaps its button for a progress view while running; a repeat of *Remove Downloads* or a shelf edit is idempotent.
- `SyncEngine` / `SyncCoordinator`: **F2-C1**. Bounded concurrency, cursor-after-success, and per-source failure isolation are OK and tested.
- `DownloadManager`: **F2-B1**.
- `@unchecked Sendable`: lead L4 is dismissed. `CoverImageCache` wraps `NSCache` (thread-safe), and every member of `DownloadProgressCenter` holds its lock.
- Reader hand-offs: **F2-C2**. Saves stay in order through the chained tasks.
- `openPublication`: OK. It is `nonisolated` with a `sending` result, so Readium's parsing runs off the main actor.

**D. Tests**
- Timing-based waits: **F2-D1**.
- "Done when" gaps: **F2-B1** (concurrent download start), **F2-C1** (erase during sync), **F2-D2** (reader states).
- UI tests touch neither the network nor the Keychain: OK. `App/UITestBook.swift` is original text.
- Temporary-folder cleanup: OK (`defer { cleanUp() }` throughout).

**E. SwiftUI**
- Navigation: OK (value-based routes; a single full-screen cover for the reader).
- Data flow: OK. Every `@AppStorage` key is reset in UI-test mode, and observations are tied to `.task`.
- Performance: deferred (needs a large library on a device).
- Localisation: **F2-E1**.
- Error messages: OK (friendly text, no internal details).

**F. Accessibility**
- Audit exclusions: **F2-F1**. The search-field and lazy-grid exclusions are still narrow.
- Audits in light and Dark Mode for P3–P4 screens: OK. Reader: **F2-D2**.
- Context-menu actions: OK. Shelf headers also have swipe actions, and SwiftUI exposes context menus to VoiceOver. A manual check is deferred.
- Destructive confirmations: OK.
- Reader with VoiceOver: deferred.

**G. Compliance**
- Privacy manifest: OK. `UserDefaults` (CA92.1) and file timestamps (C617.1, 3B52.1) are declared. *Storage* uses file sizes, not disk-space APIs. Readium's needs were covered by A1.10.
- 5.1.1(v): **F2-C1**, **F2-G2**.
- Licences: OK. All ten resolved packages have a file in `App/Resources/Licenses/`.
- Privacy policy link: still hidden (open question 4). It is a release blocker, not a finding.
- Release builds: **F2-G1**.

**H. Background work**
- A sync or download being suspended: deferred to a device and P6. Downloads use a foreground `URLSession`.
- Reader flush: **F2-C2**.

**I. Readium integration**
- Opening shape: OK. `AssetRetriever` → `PublicationOpener` → navigator, with every error case mapped. `EPUBParser` alone is enough for an EPUB-only reader.
- Close and leaks: **F2-I1**. The delegate is weak, and the navigator is owned by `ReaderModel` only. Instruments is deferred.
- Locator persisted whole, progression updated: OK.
- Linked products: OK. GCDWebServer is resolved (Readium declares it) but not linked or used.

**J. Docs, process, supply chain**
- Ticked tasks P2.7–P5.1 have merged pull requests and green CI: OK.
- "As implemented" sections match the code: OK, except **F2-J2**.
- Stage 1 fixes still hold: OK. A1.1 compressed-size check (`EPUBArchive.swift`), A1.2 launch cleanup, A1.5 `@concurrent` walk with cancellation checks, and A1.9 audits are all in place.
- `Package.resolved` holds only Readium, GRDB, ZIPFoundation, and their dependencies: OK.
- CI timing: **F2-J1**.
- `skills/README.md` pins every skill: OK.

## Leads

| Lead | Result |
|---|---|
| L1 | Confirmed: F2-A1. |
| L2 | Dismissed (see B). |
| L3 | Dismissed (see C). |
| L4 | Dismissed (see C). |
| L5 | Partly confirmed: F2-C2. |
| L6 | Confirmed: F2-D1. |
| L7 | Confirmed: F2-F1. |
| L8 | Confirmed: F2-G1. |
| L9 | Confirmed: F2-I1. |
