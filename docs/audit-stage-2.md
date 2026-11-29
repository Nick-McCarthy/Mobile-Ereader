# Audit plan — stage 2

A plan for auditing everything built since [stage 1](audit-stage-1.md), before the reader grows its chrome and drawers (P5.2–P5.7). It says **what** to check, **with which guidance**, and **what counts as evidence**. The audit records its results in `docs/audit-stage-2-findings.md` (format under [Output](#output)).

## Scope

| Phase | Tasks | Where |
|---|---|---|
| P2 (second half) | P2.7 sync engine, P2.8 sources UI, P2.9 on-demand download, P2.10 unlink and detached books | `LibraryServices/SyncEngine.swift`, `DownloadManager.swift`, `SourceUnlinker.swift`, `BookSources.swift`, `RetryPolicy.swift`, `App/Features/Settings/{BookSourcesSection,SourceDetailView,FolderLinking,SyncCoordinator}.swift`, `App/Features/Library/SyncBanner.swift` |
| Stage 1 fixes | A1.1–A1.11 | As listed in [`ACTION_PLAN.md`](ACTION_PLAN.md#audit-stage-1-fixes). Check that each fix holds, not the whole area again. |
| P3 Library UI | P3.1–P3.7 | `App/Features/Library/*`, `Persistence/{LibraryGrouping,BookDisplay}.swift`, `LibraryServices/{BookOpener,BookEditor}.swift` |
| P4 Collections & settings | P4.1–P4.5 | `App/Features/Collections/*`, `App/Features/Settings/*`, `LibraryServices/LibraryStorage.swift`, `App/Resources/Licenses/` |
| P5 Reader (first step) | P5.1 | `App/Features/Reader/ReaderView.swift`, `EPUBMetadata/EPUBReadability.swift`, `LibraryServices/ReadingPositionSaver.swift`, `App/UITestBook.swift` |

Audit `main` after the P5.1 pull request is merged. Record the commit and the green CI run the audit was made against.

**Out of scope:**
- P2.5 / P2.6 (Dropbox and OneDrive adapters): not built. Their OAuth and Keychain groundwork was audited in stage 1.
- P5.2–P5.8 (reader chrome, drawers, bookmarks, progress bar, reader QA).
- Anything that needs a device: VoiceOver by hand, real iCloud placeholders, background refresh timing, memory profiling in Instruments. Record these as deferred, not passed.
- `appstore-review` Track 2 (there's no App Store Connect record yet).

## How to run the audit

The rules are the same as in [stage 1](audit-stage-1.md#how-to-run-the-audit):

1. **There is no local Mac.** Evidence is a CI run link, a test, or a quoted line of code.
2. **Use the skills in [`/skills`](../skills/README.md).** Load only the reference files named below. **Project rules win** over skill advice (iOS 17, GRDB, Readium 3.11.1, no new dependencies).
3. **Audit, don't fix.** Fixes become `A2.n` tasks. A one- or two-line fix with no behaviour change may be made directly and noted as "fixed in audit".
4. **Severity:** Critical (exploitable, or data loss), High (a wrong security boundary, silent failure, or App Store rejection risk), Medium (a correctness or robustness gap), Low (hygiene).
5. **Leads are not findings.** Confirm or dismiss each [known lead](#known-leads) with evidence.

## Workstreams

Suggested order: A and B first (the reader's new attack surface and untrusted input), then C, D, and I, then E, F, G, H, and J.

### A. Reader web content and links
**Skills:** `readium-mobile` (`SKILL.md`, `references/shared-concepts.md`, `references/swift.md`), and `swift-security-expert` for the severity scale. Read the Readium 3.11.1 source with `gh api repos/readium/swift-toolkit/contents/<path>?ref=3.11.1`: `Sources/Navigator/EPUB/` (web view setup, resource serving, link handling) and `TestApp/`.
**Project:** [`READER.md`](READER.md#performance--safety), [`SECURITY_AND_APP_STORE.md`](SECURITY_AND_APP_STORE.md) ("WebView content").
**Files:** `App/Features/Reader/ReaderView.swift`.

Check:
- [ ] Book content can't reach the network. Find out how Readium 3.11.1 serves resources (custom scheme, no HTTP server), and whether a book's `<img src="https://…">`, `<link>`, `@import`, `fetch()`, or `<iframe>` can load a remote URL. Note that ATS alone doesn't stop HTTPS loads (lead L1).
- [ ] Book JavaScript: what Readium enables by default, and whether any script message handler or JS bridge is reachable from book content. Nothing app-privileged may be exposed.
- [ ] `presentExternalURL` opens only `http`/`https` URLs, in `SFSafariViewController`, and only after a user tap. Decide whether plain `http` should be allowed. Check that `mailto:`, `tel:`, custom schemes, and `javascript:` are ignored.
- [ ] Links inside the book (`navigator(_:shouldNavigateToNoteAt:)`, internal hrefs) can't navigate the web view out of the publication.
- [ ] `presentError` and `didFailToLoadResourceAt` are silent today. Decide whether a failure the user should see is swallowed.

### B. Untrusted input: synced metadata, downloads, readability, saved positions
**Skill:** none covers this directly. Use `swift-security-expert`'s severity scale.
**Project:** [`EPUB_METADATA.md`](EPUB_METADATA.md), [`REMOTE_SOURCES.md`](REMOTE_SOURCES.md) (sync, download, and unlink sections).
**Files:** `EPUBMetadata/EPUBReadability.swift`, `LibraryServices/{SyncEngine,DownloadManager,BookEditor}.swift`, `BookStorage/BookFileStore.swift`.

Check:
- [ ] `EPUBReadability.check` stays inside `EPUBLimits` (it reads `encryption.xml` and `container.xml` through `EPUBArchive`). A hostile `encryption.xml` (deep nesting, entities, huge) fails safely.
- [ ] DRM detection: LCP, Adobe ADEPT, and a content cipher are caught; font obfuscation isn't (lead L2). A restricted publication from Readium also maps to "Protected Book".
- [ ] Sync: remote names, paths, and sizes from a source never become file names or paths on the device. A changed file's new metadata respects `userEditedFields` (P4.5 series included).
- [ ] Downloads: the size check, the atomic move, backup exclusion, and the temporary file's deletion on every path (success, throw, cancel). A download finishing after *Remove Download* or *Remove All Downloads* can't re-attach a file.
- [ ] Custom covers (P3.6): a picked image goes through the same pixel cap as EPUB covers (ImageIO thumbnail, never a full decode).
- [ ] The saved `Locator` JSON is parsed defensively: an unreadable or hostile value starts the book at the beginning and never crashes.

### C. Concurrency (Swift 6 strict)
**Skill:** `swift-concurrency-pro`: `hotspots.md`, `actors.md`, `unstructured.md`, `cancellation.md`, `structured.md`, `bug-patterns.md`; `bridging.md` for UIKit delegate callbacks.
**Files:** `LibraryServices/*`, `App/Features/**`, `App/EreaderApp.swift`.

Check:
- [ ] Unstructured `Task {}` started from buttons and alerts (about 25 in `App/Features`, for example *Delete All App Data*, *Remove Downloads*, shelf edits). Decide for each whether it should be `.task`, owned by a model, or guarded against a second tap (lead L3).
- [ ] `SyncEngine`: bounded metadata concurrency in its task group, cancellation reaching every fetch, and the cursor saved only after a full pass. `SyncCoordinator`'s task lifetime and `reset()` against a sync in flight.
- [ ] `DownloadManager`: jobs keyed by book id, `cancel` / `cancelAllAndWait` against a job that is just finishing, and the retry policy's sleeps being cancellable.
- [ ] `@unchecked Sendable` on `CoverImageCache` and `DownloadProgressCenter`: every member uses the lock (lead L4).
- [ ] Reader: `ReaderNavigatorDelegate` chains its hand-offs to `ReadingPositionSaver` so saves stay in order. Check *Close* while a save is pending, the scene-phase flush racing *Close*, and a location change arriving after the reader is dismissed (lead L5).
- [ ] `ReaderModel.openPublication` is `nonisolated` and returns `sending`. Confirm no Readium work runs on the main actor and nothing non-Sendable crosses actors unsafely.

### D. Tests
**Skills:** `swift-testing-pro` (`core-rules.md`, `writing-better-tests.md`, `async-tests.md`); `swift-concurrency-pro/references/testing.md` for timing.
**Files:** `Packages/EreaderKit/Tests/**`, `UITests/*`.

Check:
- [ ] Timing-based waits: `ReadingPositionSaverTests` polls for a debounced save; UI tests poll with `RunLoop` and `AuditSupport` waits 2 s before re-auditing. Decide where an injected clock or `confirmation` would be better (lead L6).
- [ ] Each ticked task's "Done when" has a test; list the gaps. Candidates: a download that finishes after removal, a sync cancelled mid-pass, *Delete All App Data* during a sync, and DRM / missing-file paths in the reader UI.
- [ ] UI tests never touch the network or the Keychain (`-UITestMode`), and the seeded EPUB (`App/UITestBook.swift`) is original text.
- [ ] Suites clean up their temporary folders on every path.

### E. SwiftUI
**Skill:** `swiftui-pro`: `api.md`, `views.md`, `data.md`, `navigation.md`, `localization.md`, `performance.md`, `hygiene.md`.
**Project:** [`UI_SPEC.md`](UI_SPEC.md).
**Files:** `App/Features/**`.

Check:
- [ ] Navigation: `SettingsRoute` and `ShelfRoute` value-based links, the full-screen reader cover, and sheets presented from context menus. No double presentation and no lost state on dismiss.
- [ ] Data flow: `@AppStorage` keys reset in UI-test mode match every key used; `@Observable` models are owned by the right view; database observations (`observeShelves`, library queries) stop when their view goes away.
- [ ] Performance: the library grid and list with a large library (lazy stacks, cover cache, no work in `body`). Collections rows with many books.
- [ ] Every user-facing string is in `Localizable.xcstrings`, with locale-aware counts, sizes (`ByteCountFormatStyle`), and dates.
- [ ] Errors reach the user without internal details (sync banner, open failures, the reader's failure states).

### F. Accessibility
**Skills:** `ios-accessibility` (`playbook.md`, `voiceover-swiftui.md`, `dynamic-type-swiftui.md`, `testing-automated.md`), `swiftui-pro/references/accessibility.md`.
**Files:** `App/Features/**`, `UITests/AuditSupport.swift`.

Check:
- [ ] The exclusions in `AuditSupport` (Dynamic Type reports on rows and cells below the first one, search-field system issues) are narrow and justified. Each must hide only a false positive from lazily loaded or off-screen elements, never a real clipping bug (lead L7).
- [ ] Every screen from P3–P5.1 has a light and a Dark Mode audit, including the reader's loading and failure states.
- [ ] Context-menu-only actions (shelf headers, book long-press) have an equivalent reachable by VoiceOver (`accessibilityActions`) and Voice Control.
- [ ] Destructive actions (*Delete All App Data*, *Remove All Downloads*, delete shelf) confirm first and read clearly.
- [ ] The reader: what VoiceOver reads in Readium's web view at 3.11.1, and whether *Close* is reachable. Manual checks wait for a device.

### G. Compliance and App Store readiness (Track 1)
**Skill:** `appstore-review` Track 1 (1.2, 1.5, 1.6, 1.7, 1.8); `references/appstore-review-ref.md`.
**Project:** [`SECURITY_AND_APP_STORE.md`](SECURITY_AND_APP_STORE.md), `scripts/check-compliance.sh`.

Check:
- [ ] Privacy manifest: P5.1 is the first code to call Readium's streamer and navigator. Recheck A1.10's required-reason list for what is now actually used (WebKit, file timestamps, disk space for *Storage*, `UserDefaults`).
- [ ] Guideline 5.1.1(v): *Delete All App Data* removes the database, books, covers, Keychain tokens, and settings, and the app is usable afterwards.
- [ ] Licences: every resolved package (Readium's own dependencies included) has its licence in `App/Resources/Licenses/` and in `LicencesView`.
- [ ] The privacy policy link is still hidden (open question 4). Record it as a release blocker, not a finding.
- [ ] Release builds: `-UITestMode` and its seed data (`UITestBook`, seeded books) are harmless if launched with those arguments, and nothing debug-only shows (lead L8).

### H. Background work
**Skill:** `background-execution`: `fundamentals.md`, `background-url-session.md`, `task-assertions.md`, `anti-patterns.md`.
**Files:** `DownloadManager.swift`, `SyncCoordinator.swift`, `ReaderView.swift`.

Check:
- [ ] What happens to a sync or a download when the app goes to the background mid-way: is it cancelled, finished under a task assertion, or left half-done? Decide what P6 needs (background `URLSession`, `BGAppRefreshTask`).
- [ ] The reader's position is flushed when the scene leaves `.active` and survives the app being killed in the background.

### I. Readium integration
**Skill:** `readium-mobile` (`SKILL.md`, `references/shared-concepts.md`, `references/swift.md`). Copy patterns from Readium's `TestApp` at 3.11.1, not from memory.
**Files:** `App/Features/Reader/ReaderView.swift`, `project.yml`, `Packages/EreaderKit/Package.resolved`.

Check:
- [ ] Opening follows Readium's shape: `AssetRetriever` → `PublicationOpener` → navigator, with every error case handled. Compare with the test app's `PublicationOpener` setup (it uses `DefaultPublicationParser`; we use `EPUBParser` only) and decide whether that matters.
- [ ] The `Publication` is closed when the reader goes away, and the navigator doesn't leak (lead L9). Check `EPUBNavigatorViewController` ownership between `ReaderModel` and `ReaderContainerView`.
- [ ] The whole `Locator` is persisted and restored (the skill's rule), and `totalProgression` updates `book.progression`.
- [ ] Only the Readium products we need are linked; `ReadiumAdapterGCDWebServer` isn't needed at 3.11.1. Note anything the skill flags for 4.0 that would affect an upgrade.

### J. Docs, process, and supply chain
**Project:** [`AGENTS.md`](../AGENTS.md), [`CONVENTIONS.md`](CONVENTIONS.md), [`CI_AND_BUILD.md`](CI_AND_BUILD.md).

Check:
- [ ] Every ticked box from P2.7 to P5.1 meets its "Done when", with a merged pull request and a green CI run.
- [ ] Each "As implemented" section matches the code: names, limits, strings, and error cases.
- [ ] Every stage 1 finding marked fixed is fixed in the code today (regressions since).
- [ ] `Package.resolved` holds only Readium, GRDB, ZIPFoundation, and their dependencies, pinned exactly. No new dependency arrived with P5.1.
- [ ] CI: the UI-test timeout (30 min) against actual run times; flaky tests and their reruns, recorded with run ids.
- [ ] `skills/README.md` pins the commit of every skill, `readium-mobile` included, and its omissions are listed.

## Known leads

Found while writing this plan; **unverified**. Confirm or dismiss each in the findings log.

| Id | Area | Lead |
|---|---|---|
| L1 | A | `SECURITY_AND_APP_STORE.md` says book content can't reach the network. Readium 3.11.1's EPUB web view may still load an absolute `https://` resource a book references; nothing in `ReaderView` blocks it. |
| L2 | B | `EPUBReadability` treats any `encryption.xml` algorithm outside the two font-obfuscation URIs as DRM. An unusual but harmless entry would block a readable book; a missing `Algorithm` attribute counts as DRM too. |
| L3 | C | Button handlers start unstructured `Task`s. *Delete All App Data* or *Remove Downloads* tapped twice, or a shelf edit whose sheet is dismissed mid-way, may run twice or finish with no owner. |
| L4 | C | `CoverImageCache` and `DownloadProgressCenter` are `@unchecked Sendable`. Confirm every member is protected by the lock. |
| L5 | C | `ReaderNavigatorDelegate` keeps a chain of hand-off tasks. After *Close* dismisses the reader, a late `locationDidChange` could still save; if the flush failed, `ReadingPositionSaver` keeps the location in memory only. |
| L6 | D | Several tests rely on time: `ReadingPositionSaverTests` (a 100 ms debounce, polled), and UI tests' 2 s audit re-runs and `RunLoop` polling. |
| L7 | F | `AuditSupport`'s Dynamic Type exclusions grew in P3.7 and P4.4 (lower rows, lower cells). They may now hide real clipping on lists. |
| L8 | G | `AppEnvironment.live` honours `-UITestMode` in release builds, and `UITestBook`'s EPUB ships in the release binary. |
| L9 | I | `ReaderModel` never calls `publication.close()`, so file handles may stay open after the reader closes. |

## Output

1. **`docs/audit-stage-2-findings.md`**, with a summary on top (counts by severity, what was deferred to a device, and whether P5.2 may start), then one row per finding:

   | Id | Workstream | Severity | File:line | Finding | Evidence (CI run, test, or quote) | Skill rule / project rule | Action |
   |---|---|---|---|---|---|---|---|
   | F2-A1 | A | High | `…/ReaderView.swift:42` | … | … | `READER.md` Performance & safety | `A2.1` |

   `Action` is one of: an action-plan task id, "fixed in audit (commit)", "won't fix (reason)", or "dismissed (reason)".
2. **A new "Audit stage 2 fixes" section in [`ACTION_PLAN.md`](ACTION_PLAN.md)** with tasks `A2.1`, `A2.2`, …. Fix Critical and High findings before P5.2 starts. Fix Medium ones before P5.8, unless a task is named. Fix Low ones when their file is next touched.
3. A row for the findings file in the `AGENTS.md` helper table.

## Done when

- Every checkbox in workstreams A–J is ticked, marked N/A with a reason, or linked to a finding.
- Every lead L1–L9 is confirmed (with a finding) or dismissed (with a reason).
- Every Critical and High finding has an `A2.n` task, and the findings file is committed with the CI run that backs any test-based evidence.
