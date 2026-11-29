---
sources:
  - repo: swift-toolkit
    sha: 9595172fa951
    paths: [README.md, CHANGELOG.md, docs/Guides/, "docs/Migration Guide.md", TestApp/]
generated: 2026-09-26
---

# Swift toolkit (iOS)

**Stable: 3.11.0** (2026-07-17). **`develop` is 4.0.0-alpha.2** (2026-09-18) — the README's
install snippets now show 4.0.0-alpha versions, so pick deliberately.

| Readium | iOS | Swift | Xcode |
| --- | --- | --- | --- |
| develop (4.0 alpha) | 15.0 | 6.2 | 26.4 |
| 3.8.0+ | 15.0 | 6.0 | 16.4 |
| 3.0.0 | 13.4 | 5.10 | 15.4 |

Install with **Swift Package Manager** (recommended): `https://github.com/readium/swift-toolkit.git`,
then add only the libraries you need — `ReadiumShared`, `ReadiumStreamer`, `ReadiumNavigator`,
`ReadiumOPDS`, `ReadiumLCP`, adapters such as `ReadiumAdapterLCPSQLite` and
`ReadiumAdapterGCDWebServer`. CocoaPods works via `source 'https://github.com/readium/podspecs'`.

## Key classes

| Need | Class |
| --- | --- |
| EPUB | `EPUBNavigatorViewController` (UIKit; wrap with `UIViewControllerRepresentable` for SwiftUI — `docs/Guides/Navigator/SwiftUI.md`) |
| PDF | `PDFNavigatorViewController` (PDFKit) |
| Comics | `CBZNavigatorViewController` |
| Audiobooks | `AudioNavigator` |
| TTS | `PublicationSpeechSynthesizer` (`docs/Guides/TTS.md`) |

## Guides (`docs/Guides/`)

`Getting Started.md`, `Open Publication.md`, `Navigator/{Navigator, Preferences, Decorations,
Highlights, Input, EPUB Fonts, EPUB Image Preview, SwiftUI}.md`, `Content.md`, `Search.md`,
`TTS.md`, `Accessibility.md`, `Readium LCP.md`. Architecture: `docs/NavigatorOverview.md`,
`docs/adr/`. Upgrades: `docs/Migration Guide.md`.

4.0.0-alpha.2 adds: mixed reflowable/fixed-layout EPUBs rendered per resource;
`Configuration.preferredResourceVariant` to pick among a resource's `alternates` (bitmap
reading-order items render as fixed layout); `navigator(_:contentInsetFor:)`;
`Navigator.readingOrder` (may differ from `publication.readingOrder`).
