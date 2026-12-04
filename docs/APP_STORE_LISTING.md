# App Store listing (P6.5, P6.7)

What goes into App Store Connect for the public release, ready to paste. The rules behind it are in
[`SECURITY_AND_APP_STORE.md`](SECURITY_AND_APP_STORE.md). Keep this file in step with the app: a change to what the
app reads, stores, or sends must update the privacy answers here and the
[privacy policy](https://nick-mccarthy.github.io/Mobile-Ereader/privacy/) (`site/privacy/index.html`).

## Still to decide (owner)
- **App name:** must be unique on the App Store, so "Ereader" is likely taken. The name in App Store Connect can
  differ from the name under the icon (`CFBundleDisplayName` in `App/Info.plist`), but they should match.
- **Price:** free or paid.
- **Screenshots:** from a Pro Max or Plus iPhone, or made in CI by a UI test (see [Screenshots](#screenshots)).

## App information
| Field | Value |
|---|---|
| Name | *to decide* |
| Subtitle (30 characters) | *drafted once the name is chosen* |
| Category | Books (secondary: none) |
| Privacy Policy URL | https://nick-mccarthy.github.io/Mobile-Ereader/privacy/ |
| Support URL | https://github.com/Nick-McCarthy/Mobile-Ereader/issues |
| Marketing URL | optional: https://nick-mccarthy.github.io/Mobile-Ereader/ |
| Copyright | 2026 *the owner's name or business* |
| Age rating | Answer *None* / *No* throughout the questionnaire: the app has no user-generated content it shows others, no web browsing of its own (links in books open in Safari's viewer), no chat, and no purchases. Expect 4+. |
| Content rights | Likely **No** (it doesn't contain, show, or access third-party content of its own): the app ships no books and opens only files the user brings. If the question's wording has changed, answer for that: the user's own files, nothing supplied by the app. |
| Encryption | Answered by the app: `ITSAppUsesNonExemptEncryption = NO` (only Apple's HTTPS). |
| Version | 1.0.0 (`MARKETING_VERSION` in `project.yml`); the build number is the Release run number. |

## App Privacy ("nutrition label")
Answer **Data Not Collected**. Apple counts data as collected when it leaves the device in a way the developer or
its partners can access. Nothing does:
- The library, book files, reading positions, bookmarks, and settings stay on the iPhone.
- Linked accounts' email addresses or names (shown as the account's label) stay on the iPhone.
- Requests go straight from the iPhone to Apple (iCloud Drive), Dropbox, or Microsoft, on the user's own account,
  under their policies. The developer has no server.
- No analytics, advertising, crash-reporting, or tracking code. Crash reports Apple shares with users' consent are
  Apple's, and don't count.

Re-check Apple's current definitions when submitting.

## Notes for App Review
Paste into *App Review Information › Notes*. No demo account is needed: the app works without signing in to
anything.

```text
This app is an e-book reader for EPUB files the user already has. It has no account system and no server, and
ships no books.

No sign-in is needed to test it:
1. Download a public-domain EPUB in Safari, for example https://www.gutenberg.org/ebooks/1342 (Pride and Prejudice;
   choose "EPUB3"). It is saved to Files › Downloads.
2. Open the app. On the Library tab, tap the + button (Import Books) and choose the EPUB from Downloads.
   (Or tap "Import a File" on the empty library.)
3. Tap the book to read it. Tap the page to show the controls: Aa (fonts, text size, page colour, layout),
   Bookmarks, and Contents. The slider at the bottom moves through the book.

Folders can also be linked, so new books appear by themselves: Settings > Book Sources > iCloud Drive / Files, then
choose a folder in Files. Dropbox and OneDrive work the same way after signing in to the user's own account; the app
asks for read-only access and never changes the user's files. Sign-in is used only to read the user's files, not as
an account for the app, so Sign in with Apple doesn't apply (Guideline 4.8).

Settings > About & Privacy has the privacy policy and "Delete All App Data", which deletes everything the app has
stored and unlinks every source. Each source can also be unlinked on its own.
```

## Description
*Drafted once the name is chosen.* Points to cover: your EPUB library on your iPhone; books from iCloud Drive,
Dropbox, or OneDrive, synced from a folder you choose, read-only; works offline once downloaded; library grid, list,
collections, and series, with search and sort; a reader with fonts (including accessibility fonts), text size,
spacing, page colours, scrolling or pages, bookmarks, contents, and a progress slider; app appearance (sepia, dark,
or your own colours); no account, no tracking, nothing collected.

## Screenshots
Required: the 6.9-inch iPhone size (for example 1290 × 2796 or 1320 × 2868; App Store Connect lists what it
accepts), which it scales down for smaller iPhones. iPhone only, so no iPad screenshots. Six suggested, in order:
the library grid, a page in the reader, the Aa drawer, Settings › Book Sources, the Collections tab, and the
contents or bookmarks. Public-domain books only: no copyrighted covers or text.
