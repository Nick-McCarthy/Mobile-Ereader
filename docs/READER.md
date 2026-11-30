# E-reader Screen

Engine: **Readium Swift Toolkit** (`ReadiumShared`, `ReadiumStreamer`, `ReadiumNavigator`, `ReadiumAdapterGCDWebServer` only if required by the chosen version). Open the file with `AssetRetriever` + `PublicationOpener`, present `EPUBNavigatorViewController` wrapped in a `UIViewControllerRepresentable` (`ReaderContainerView`). Pin the exact Readium version in `Package.resolved`; read its migration guide before bumping.

## As implemented (P5.1)
- **Opening** (`ReaderView`, `ReaderModel` in `App/Features/Reader`): the book's local file is checked first with `EPUBReadability.check(fileAt:)` (EPUBMetadata, within `EPUBLimits`), then opened with `AssetRetriever(httpClient: DefaultHTTPClient(configuration: .ephemeral))` and `PublicationOpener(parser: EPUBParser())`, with no content protections. Readium 3.11 needs no HTTP server, so `ReadiumAdapterGCDWebServer` isn't linked; the HTTP client is required by the API but never used for a `file:` URL.
- **DRM and damaged files:** `EPUBReadability` reports DRM when the archive has `META-INF/license.lcpl` (LCP), `META-INF/rights.xml` (Adobe ADEPT), or an `encryption.xml` using any algorithm other than font obfuscation (`http://www.idpf.org/2008/embedding`, `http://ns.adobe.com/pdf/enc#RC`). A file that isn't a ZIP, has no package document, or that Readium can't open is *unreadable*; a restricted publication is also treated as DRM. The reader then shows *Protected Book* ("… is DRM-protected and can't be opened."), *Can't Open Book*, or *Book File Missing* with a *Close* button.
- **Position:** `ReadingPositionSaver` (LibraryServices, an actor) reads the saved `Locator` JSON as the initial location (an unreadable one starts at the beginning). `ReaderNavigatorDelegate` (the `EPUBNavigatorDelegate`) hands each `locationDidChange` to it in order; it saves the last one after the reader rests ~1 s, writing `reading_position` and `book.progression` (`totalProgression`) together, and flushes at once on *Close* and when the app leaves the foreground.
- **`lastOpenedAt`** is set by `BookOpener` when the tap opens the book (P3.5).
- **External links:** `presentExternalURL` opens only `http`/`https` URLs, in `SFSafariViewController`; other schemes are ignored.
- **Offline book content (A2.1):** Readium 3.11.1 runs book JavaScript and doesn't restrict what a page loads; it only hands link taps to the delegate. So `BookContentBlocker` compiles a WebKit content rule list that blocks every `http`, `https`, `ws`, `wss`, `ftp`, and `file` load, for every resource type, including the page itself (a script or `<meta>` refresh moving it to a web site). `ReaderNavigatorDelegate` adds it in `navigator(_:setupUserScripts:)`, which Readium calls for each spread's web view as it is created. Readium's own `readium:` scheme, `data:`, and `blob:` are unaffected. If the rule list can't be compiled, the reader shows *Can't Open Book* rather than the book unprotected. Link taps still reach `presentExternalURL`.
- **Readium's script messages:** Readium registers its message handlers (`tap`, `keyEventReceived`, `selectionChanged`, `log`, …) in the book's own frame, so book JavaScript can post fake taps or key presses. None is app-privileged; P5.2's chrome handling must still treat a tap as untrusted (audit F2-A2).
- **Closing the publication (audit F2-I1):** Readium 3.11 deprecates `Publication.close()` ("Handle Resource deallocation with `deinit` instead"): the archive is released when the publication is freed, with the navigator, as the reader is dismissed. Nothing to call; the leak check is P5.8.
- **Saving on backgrounding (audit F2-C2):** when the scene leaves `.active`, the flush runs under a `UIApplication` background-task assertion (`BackgroundTaskAssertion`), so a quick suspension doesn't drop the last second of reading. A save that fails is still kept only in the saver's memory, and the next change or close tries again.

## As implemented (P5.2)
- **Chrome:** the top bar is the navigation bar: *Library* (`chevron.backward`, an icon because bar text doesn't grow with Dynamic Type) and the book's title. The bottom bar (`ReaderBottomBar`) shows the progress as a percentage ("42%", read out as "42% read"); the slider is P5.7. Both show when the book opens, so the way back is visible, and the status bar hides with them. The book is laid out under the bars (`ignoresSafeArea`), so showing or hiding them never re-lays out the page; Readium insets the text by the window's safe area.
- **Tap:** `ReaderNavigatorDelegate` implements `navigator(_:didTapAt:)` and toggles the chrome. Readium sends taps on links to its link callbacks instead, so a link doesn't toggle. No `DirectionalNavigationAdapter` handles taps (`pointerPolicy: .init(types: [])`), so a tap never turns the page. The tap can come from the book's script (F2-A2); all it can do is show or hide the bars.
- **Page turns:** Readium's own swipe turns pages and never reaches the tap callback. When the location moves to another page (a different `href` or `progression` from the last one reported; the first report, as the book opens, doesn't count), the chrome hides.
- **Keys:** a `DirectionalNavigationAdapter` bound to the navigator turns pages with the arrow keys and the space bar (keyboard policy only).
- **VoiceOver:** the book view has a *Show Controls* / *Hide Controls* accessibility action, since VoiceOver users can't tap the content to toggle.
- **Back:** *Library* flushes the position (`ReadingPositionSaver.flush()`) and dismisses. *Close* (`xmark`) stays on the loading and failure screens.
- **Tests (`LibraryOpenTests`):** `testTapTogglesChromeAndSwipeOnlyTurnsPages` opens the book with its bars showing and audits it, then checks that a tap hides them, swipes reach the second chapter without bringing them back, a tap shows them, a page turn hides them, and *Library* returns to the library. `testProtectedAndMissingBooksExplain` audits *Protected Book* in Dark Mode (`-UITestDRMBook`: the test book plus `META-INF/rights.xml`), and checks that a missing file (`-UITestMissingBookFile`) is caught by the library before the reader opens (audit F2-D2). The reader's own *Book File Missing* screen covers a file deleted between that check and opening.
- **Tests:** `EPUBReadabilityTests`, `ReadingPositionSaverTests`, and `LibraryOpenTests` (UI): the seeded downloaded book is a tiny original EPUB (`App/UITestBook.swift`) whose first chapter must appear; `-UITestCorruptBook` writes text instead, which must show *Can't Open Book*; `-UITestRemoteLoadingBook` writes a book whose script tries to fetch and redirect to `https://example.com/` (the redirect 5 s later, once Readium shows the page), which must stay *Network blocked* on its own page.

## As implemented (P5.3–P5.4)
- **Drawer:** the top bar's *Text and Layout* button (`textformat.size`, shown as "Aa") opens `ReaderSettingsSheet`, a `.sheet` with `.medium` and `.large` detents and a segmented **Font | Layout** control (`App/Features/Reader/ReaderSettingsSheet.swift`).
- **Settings:** `ReaderPreferencesModel` edits the open book's `EPUBPreferences` through Readium's `EPUBPreferencesEditor` (`navigator.editor(of:)`). Each change goes to `navigator.submitPreferences(_:)` at once and is saved by `ReaderPreferenceStore` as JSON in UserDefaults (`readerPreferences`): one set for every book, cleared by *Delete All App Data*. The navigator opens with the saved set (`Configuration(preferences:)`), so a book isn't laid out twice.
- **Font tab:** font family (*Book's Own*; the system fonts Readium recommends: Iowan Old Style, Georgia, Palatino, Athelas, Helvetica Neue, Seravek; and the three accessibility fonts Readium bundles: OpenDyslexic, AccessibleDfA, iA Writer Duospace, so the app ships no font files of its own); text size (10% steps); line height, letter, word, and paragraph spacing (Readium's ranges and steps). Each stepper shows *Book's Own* until it's changed. Setting a spacing sets `publisherStyles = false`, which Readium needs for spacing to apply; *Use the Book's Font Settings* clears them all (and `publisherStyles`, unless alignment or hyphenation still need it off).
- **Layout tab:** page colour (*White*, *Sepia*, *Dark*: Readium's themes; *Black*: the dark theme on `#000000`), *Continuous Scrolling* (`scroll`), alignment (*Book's Own*, *Start*, *Justified*; setting one turns `publisherStyles` off), *Hyphenation* (enabled once an alignment is chosen), and the orientation lock. Custom page colours are not built yet (P5.4a).
- **Fixed-layout books:** the editor's `layout` is `.fixed`, so the font controls, page colour, and alignment are disabled, with a footnote explaining why.
- **Orientation lock:** *Automatic*, *Portrait*, or *Landscape*, saved in `readerOrientationLock`. `AppDelegate` (via `@UIApplicationDelegateAdaptor`) answers `supportedInterfaceOrientationsFor` from `OrientationController.mask`; `OrientationController.apply` sets it, calls `setNeedsUpdateOfSupportedInterfaceOrientations()` on the presented view controllers, and `requestGeometryUpdate(.iOS(interfaceOrientations:))`. The reader applies the lock when it appears and goes back to *Automatic* when it closes.
- **Accessibility:** each spacing row shows its name and value ("110%", or *Book's Own*) as texts of their own beside a label-hidden stepper, which carries the name and value for VoiceOver; identifiers: `reader-text-size` (the stepper), `reader-text-size-value`, and the buttons `reader-text-size-Increment` and `-Decrement`; section headers and footers use the accessible secondary colour.
- **Sheet:** opaque (`presentationBackground`), so the drawer's text contrast doesn't depend on the page behind it; at accessibility text sizes it opens at full height only, since half height would show a row or two.
- **Tests:** `ReaderSettingsTests.testAaDrawerChangesAndKeepsSettings` steps the text size, picks *Sepia*, turns on scrolling, audits both tabs (at full height), and checks that all three are kept when the book is opened again. The drawer's audits leave out the Dynamic Type check (`auditAccessibility(_:excluding:)`), because the check grows the text until the lower rows leave the sheet and can't be measured; `testDrawerRowsGrowWithDynamicType` instead opens the drawer at an accessibility size and checks that every row on both tabs grows. Rotation isn't tested on the simulator.

## Gesture rules (concept requirement)
- **Tap** anywhere in the content → toggle the reader chrome (top bar + bottom bar). Implement via `VisualNavigatorDelegate.navigator(_:didTapAt:)`; do **not** install Readium's edge-tap-to-turn behaviour (`DirectionalNavigationAdapter`) for taps, so every tap only toggles chrome.
  - Exception: taps on links inside the book follow the link (Readium handles this before the tap callback) and don't toggle chrome.
- **Swipe / drag left or right** → page turn only. Chrome must **not** appear or disappear. Paginated mode uses Readium's native swipe; in scroll mode vertical drag scrolls.
- Chrome auto-hides when a page turn happens while it's visible. Hide status bar along with chrome. Respect safe areas.
- Optional keyboard / hardware: arrow keys turn pages (free via Readium's `DirectionalNavigationAdapter` for keys only).

## Chrome layout
**Top bar:** `‹ Library` (back) · title · `Aa` · *Add bookmark* (bookmark icon; filled when the current page is bookmarked, tap again to remove) · *Bookmarks list* · *Contents* (chapter navigation).
**Bottom bar:** draggable progress slider + label `"42%"` and chapter title / "x pages left in chapter" when available.

## Back button
Saves the current locator (also saved continuously, debounced ~1 s, from `navigator(_:locationDidChange:)`), dismisses to the library.

## "Aa" drawer
`.sheet` with `.presentationDetents([.medium, .large])`, segmented tabs **Font | Layout**. Every change applies immediately via `navigator.submitPreferences(_:)` and is persisted (global defaults; per-book override is a later enhancement).

| Tab | Control | Readium `EPUBPreferences` |
|---|---|---|
| Font | Font family (Publisher default, system serif/sans, bundled OpenDyslexic, Literata, etc.) | `fontFamily` (+ register bundled fonts via `FontFamilyDeclaration`) |
| Font | Size (stepper/slider) | `fontSize` |
| Font | Spacing: line height, letter spacing, word spacing, paragraph spacing | `lineHeight`, `letterSpacing`, `wordSpacing`, `paragraphSpacing` (set `publisherStyles = false` when the user overrides) |
| Layout | Page colour: White, Sepia, Dark, Black, + custom | `theme` (`.light/.sepia/.dark`) or `backgroundColor` / `textColor` |
| Layout | Continuous scrolling (toggle) | `scroll` |
| Layout | Alignment: start / justify (+ hyphenation toggle) | `textAlign`, `hyphens` |
| Layout | Orientation lock: Auto / Portrait / Landscape | *App-level*, not Readium: update `AppDelegate.orientationLock`, call `windowScene.requestGeometryUpdate(.iOS(interfaceOrientations:))` and `setNeedsUpdateOfSupportedInterfaceOrientations()`. Only applies while the reader is open. |

Use Readium's `PreferencesEditor` to know which settings are effective for the current publication (e.g. fixed-layout books ignore font settings — disable those controls with an explanatory footnote).

## Bookmarks
- *Add bookmark* stores the navigator's `currentLocation` (`Locator` JSON), chapter title, `totalProgression`, and a short text snippet (`locator.text.highlight` or from `navigator.currentSelection`/visible text).
- *Bookmarks list* drawer: `List` sorted by position, each row = chapter, snippet, percentage, relative date. Tap → `navigator.go(to:)` and close drawer. Swipe to delete. Empty state copy.

## Chapter navigation
Drawer listing `publication.tableOfContents()` (nested, indented, collapsible for deep TOCs). Highlight and auto-scroll to the current chapter. Tap → `navigator.go(to: link)`.

## Progress bar
- Value = `locator.locations.totalProgression` (0…1), label = rounded percentage.
- While dragging: show a floating preview (percentage + chapter title at that position via `publication.locate(progression:)`); navigate on **release** (avoid thrashing the WebView).
- Save `progression` to `book.progression` for list display.

## Performance & safety
- Open/close must not leak the navigator (verify in Instruments once).
- Book JavaScript: keep Readium defaults; never inject app-privileged JS bridges reachable from book content. Block external network loads from book content (Readium serves resources from a local server/custom scheme; links to `http(s)` open in `SFSafariViewController` only after user tap).
- Handle DRM-protected EPUBs (LCP / Adobe) gracefully: detect and show "This book is DRM-protected and can't be opened" — DRM support is out of scope.
