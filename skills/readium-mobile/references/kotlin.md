---
sources:
  - repo: kotlin-toolkit
    sha: 1b1f6b308a7b
    paths: [README.md, CHANGELOG.md, docs/guides/, docs/migration-guide.md, test-app/]
generated: 2026-09-26
---

# Kotlin toolkit (Android)

**Version at SHA: 3.4.0** (2026-09-11). Min SDK **24** (raised from 23 in 3.4.0), compile
SDK 37, Kotlin 2.4.20, Gradle 9.7.0 (the last two only matter for submodule builds).
**Core library desugaring must be enabled** in the app module.

```groovy
dependencies {
    implementation "org.readium.kotlin-toolkit:readium-shared:$readium_version"
    implementation "org.readium.kotlin-toolkit:readium-streamer:$readium_version"
    implementation "org.readium.kotlin-toolkit:readium-navigator:$readium_version"
    implementation "org.readium.kotlin-toolkit:readium-opds:$readium_version"   // optional
    implementation "org.readium.kotlin-toolkit:readium-lcp:$readium_version"    // optional, needs liblcp
}
```

Maven Central, group `org.readium.kotlin-toolkit`. Optional adapters/modules seen in the docs:
`readium-adapter-pdfium` (+ `-document`), `readium-adapter-pspdfkit`,
`readium-adapter-exoplayer`, `readium-navigator-media-audio`, `readium-navigator-media-tts`.

## Key classes

| Need | Class |
| --- | --- |
| EPUB | `EpubNavigatorFactory` → `EpubNavigatorFragment` (Android Fragment) |
| PDF | `PdfNavigatorFactory` with an engine provider (e.g. `PdfiumEngineProvider`) |
| Comics / images | `ImageNavigatorFragment` |
| Audiobooks | `AudioNavigatorFactory` + ExoPlayer adapter (`MediaNavigator`) |
| TTS | `TtsNavigatorFactory` (`readium-navigator-media-tts`) |

## Guides (`docs/guides/`)

`getting-started.md`, `open-publication.md`, `navigator/{navigator, preferences, epub-fonts,
epub-image-viewer, epub-feature-parity, media-navigator, web-navigators}.md`, `pdf.md`,
`tts.md`, `content.md` (extracting text), `accessibility.md`, `lcp.md`. Upgrading:
`docs/migration-guide.md`. Changes per release: `CHANGELOG.md`.

Recent (3.4.0): PDFium `scroll` preference (continuous vs paginated); experimental
`TapEvent.targetElement` for image taps in EPUB. Check the changelog for anything newer.
