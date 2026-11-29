---
name: readium-mobile
description: >-
  Build iOS and Android reading apps with the Readium Swift and Kotlin toolkits: opening
  EPUB, PDF, comics and audiobooks, EPUB/PDF/audio navigators, reader preferences, SwiftUI
  or Jetpack integration, OPDS catalogs, text extraction, search and upgrading between
  toolkit versions. Use whenever the user mentions swift-toolkit, kotlin-toolkit,
  EPUBNavigatorViewController, EpubNavigatorFragment, Readium on iOS/Android, or is building
  a native ebook reader.
compatibility: Needs bash and git; building needs Xcode (iOS) or Android Studio/Gradle.
allowed-tools: Bash(${CLAUDE_SKILL_DIR}/scripts/*)
metadata:
  plugin: readium-skills
  sources: swift-toolkit kotlin-toolkit mobile architecture
---

# Readium mobile

`${CLAUDE_SKILL_DIR}` is this skill's folder (substitute it outside Claude Code).
Get source with `${CLAUDE_SKILL_DIR}/scripts/readium-src.sh swift-toolkit|kotlin-toolkit|mobile`.

## Workflow

1. **Pin the version first.** Kotlin: 3.4.0 (min SDK 24, desugaring required). Swift: 3.11.0
   stable vs 4.0.0-alpha on `develop`. Check the toolkit's `CHANGELOG.md` for anything newer
   and match the guide to the version the user is on (guides on `develop` may describe
   unreleased APIs).
2. **Learn the shared shape** in `references/shared-concepts.md` (AssetRetriever →
   PublicationOpener → navigator), then the platform file (`kotlin.md` / `swift.md`).
3. **Copy from the test app**, not from memory: `kotlin-toolkit/test-app`,
   `swift-toolkit/TestApp`. Grep them for the class you need.
4. **Grep signatures before writing code.** Most APIs are `suspend` (Kotlin) or `async`
   (Swift) and return `Try` / `Result` — handle the error cases.
5. For upgrades, follow the migration guide section for each version crossed.

## Facts that prevent common mistakes

- Kotlin 3.4.0 raised min SDK to 24; core library desugaring is mandatory.
- Swift README install snippets point at 4.0.0-alpha — use 3.x for production unless the user
  opts into the alpha.
- Swift navigators are UIKit view controllers; SwiftUI needs a `UIViewControllerRepresentable`.
- PDF on Android needs an adapter (PDFium or PSPDFKit); audio needs the ExoPlayer adapter.
- LCP support requires EDRLab's private `liblcp` — send to the readium-lcp skill.
- Persist the full `Locator`; don't store page numbers.

## Scope

Highlights/positions: readium-locators-annotations. TTS depth: readium-read-aloud.
Manifest questions: readium-publications. DRM: readium-lcp. Web: readium-web-reader.
