---
sources:
  - repo: mobile
    sha: c90836db0442
    paths: [README.md]
  - repo: kotlin-toolkit
    sha: 1b1f6b308a7b
    paths: [docs/guides/open-publication.md, docs/guides/navigator/navigator.md]
  - repo: swift-toolkit
    sha: 9595172fa951
    paths: ["docs/Guides/Open Publication.md", docs/NavigatorOverview.md]
generated: 2026-09-26
---

# Readium Mobile: concepts shared by Kotlin and Swift

The two toolkits are deliberately parallel — same architecture, same names where the
languages allow. Learn it once:

| Layer | Module (Kotlin / Swift) | Job |
| --- | --- | --- |
| Shared | `readium-shared` / `ReadiumShared` | `Publication`, `Manifest`, `Link`, `Locator`, `AssetRetriever`, HTTP client, services (positions, search, content) |
| Streamer | `readium-streamer` / `ReadiumStreamer` | `DefaultPublicationParser` for EPUB, PDF, CBZ, audio, RWPM |
| Navigator | `readium-navigator` / `ReadiumNavigator` | Renders: EPUB, PDF, images/comics, audio, TTS; preferences; decorations; selection |
| OPDS | `readium-opds` / `ReadiumOPDS` | OPDS 1.x/2.0 catalog parsing |
| LCP | `readium-lcp` / `ReadiumLCP` | Protected publications (needs EDRLab's private liblcp — readium-lcp skill) |

## Opening a publication (same shape on both)

1. `AssetRetriever(…)` → `retrieve(url)` sniffs the media type and returns an `Asset`
   (store the media type to skip sniffing next time).
2. `PublicationOpener(DefaultPublicationParser(…), contentProtections)` →
   `open(asset, allowUserInteraction)` returns a `Publication` (or an error type to handle).
3. Hand the `Publication` to a navigator with the saved `Locator` as the initial location.

Kotlin: `val asset = assetRetriever.retrieve(url)`;
`publicationOpener.open(asset, allowUserInteraction = true)` (both `suspend`, return `Try`).
Swift: `await assetRetriever.retrieve(url:)`; `await publicationOpener.open(asset:…)` (both
return `Result`). Exact parameters: the open-publication guides in each repo.

## Navigators

- **Position** comes from `currentLocator` (Kotlin `StateFlow`) / `currentLocation` + delegate
  (Swift). Persist the whole Locator; restore via the initial locator or `go(…)`.
- **Preferences**: `PreferencesEditor` per navigator type (EPUB, PDF adapter…); submit
  preferences, read settings. Same model as the web toolkit.
- **Decorations & selection**: `DecorableNavigator`, `SelectableNavigator` — see the
  readium-locators-annotations skill.
- **Readium CSS** is bundled for reflowable EPUB.

The **test apps** (`kotlin-toolkit/test-app`, `swift-toolkit/TestApp`) are the most complete,
working integration examples; read them before designing screens.
