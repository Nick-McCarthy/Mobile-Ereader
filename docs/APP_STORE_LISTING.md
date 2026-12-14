# App Store listing (P6.5, P6.7)

What goes into App Store Connect for the public release, ready to paste. The rules behind it are in
[`SECURITY_AND_APP_STORE.md`](SECURITY_AND_APP_STORE.md). Keep this file in step with the app: a change to what the
app reads, stores, or sends must update the privacy answers here and the
[privacy policy](https://nick-mccarthy.github.io/Mobile-Ereader/privacy/) (`site/privacy/index.html`).

## Decided (owner)
- **App name:** **Moth Ereader** (also the name under the icon, `CFBundleDisplayName`). App Store Connect says
  whether it's free when you enter it; if it's taken, pick another and change it in both places.
- **Price:** **$2.99** (USD), a one-time purchase; no in-app purchases. Apple sets the matching price in each
  country.
- **Seller:** the owner as an **individual**: the App Store shows **Nick McCarthy** as the seller (an individual
  account always shows the account holder's legal name). Selling under a business name would need an Organization
  account: a registered legal entity, a D-U-N-S number, and a website on the business's own domain.
- **Screenshots:** made in CI by the *App Store screenshots* workflow (see [Screenshots](#screenshots)).

## Before a paid app can be submitted (owner, in App Store Connect)
- **Business › Agreements:** accept the **Paid Apps** agreement, and add a **bank account** and the **tax forms**
  (a W-9 in the US). A paid app can't be submitted until they're active.
- **App Store Small Business Program:** apply, so Apple's commission is 15% instead of 30%. At $2.99 that's about
  $2.54 a sale before any VAT included in the price; Apple collects and pays sales tax and VAT.
- **EU trader status (Digital Services Act):** a paid app is a trader's, and the EU storefronts then show the
  seller's **address, phone number, and email** publicly. For an individual these are your own; Apple verifies
  them. The alternative is to leave the EU's countries out in *Pricing and Availability*.
- **Pricing and Availability:** choose $2.99, and the countries.

## App information
| Field | Value |
|---|---|
| Name | Moth Ereader |
| Subtitle (30 characters) | Your EPUB library, your cloud |
| Category | Books (secondary: none) |
| Privacy Policy URL | https://nick-mccarthy.github.io/Mobile-Ereader/privacy/ |
| Support URL | https://nick-mccarthy.github.io/Mobile-Ereader/support/ (`site/support/index.html`: the contact email, and help with adding books, books that won't open, and your data) |
| Marketing URL | optional: https://nick-mccarthy.github.io/Mobile-Ereader/ |
| Copyright | 2026 Nick McCarthy |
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
an account for the app, so Sign in with Apple doesn't apply (Guideline 4.8). The app is a one-time purchase, with
no in-app purchases or subscriptions.

Settings > About & Privacy has the privacy policy and "Delete All App Data", which deletes everything the app has
stored and unlinks every source. Each source can also be unlinked on its own.
```

## Promotional text (170 characters; can change without a new version)
```text
No ads, no tracking, no account. Read the EPUB books you own, from iCloud Drive, Dropbox, OneDrive, or your iPhone. Your books stay yours.
```

## Keywords (100 characters, commas, no spaces)
No service names: Apple can reject trademarks in keywords, so Dropbox, OneDrive, and iCloud are in the description
instead. The app's name is searched already, so it isn't repeated.
```text
epub,ebook,books,reading,library,offline,novel,literature,sepia,fonts,bookmarks,collections,series
```

## Description (4000 characters)
Written for about an 8th-grade reading level (short sentences, everyday words), so anyone can follow it. It
leads with what sets the app apart: **no ads**, **your books belong to you**, and **privacy**. It names no other
store: Apple can reject a description that mentions other platforms or uses their trademarks. Check each claim
against the app before submitting: a feature removed or renamed must come out of this text.
```text
Moth Ereader is a simple, private reader for the EPUB books you own.

NO ADS
• No ads. No pop-ups. No one trying to sell you something while you read.
• Pay once, and the whole app is yours. There's nothing more to buy.

YOUR BOOKS BELONG TO YOU
When you buy a book, you should get to decide what to do with it. Some stores lock the books you buy inside their own app. If you leave that store, your books can't come with you. Moth Ereader works the other way.
• Keep your books where you like: in iCloud Drive, Dropbox, or OneDrive, or right on your iPhone.
• Your books stay plain EPUB files. You can move them, back them up, or open them in another app.
• The app only reads your files. It never changes, moves, or deletes them.

YOUR PRIVACY COMES FIRST
• No account to make. You only sign in if you link Dropbox or OneDrive.
• Nothing is tracked, and nothing is sent to us. We don't even have a server.
• Your library, your place in each book, and your bookmarks stay on your iPhone.
• You can delete everything at any time in Settings.

BRING IN YOUR BOOKS
• Link a folder, and every EPUB in it shows up in your library with its title, author, and cover. Books in the folders inside it show up too.
• Sync to find new books. A book downloads when you open it, and then you can read it offline.
• Or add EPUB files from the Files app.

A TIDY LIBRARY
• See your books as a grid of covers or as a list.
• Sort by title, author, date, or what you read last. Jump to any letter with the A–Z index.
• Search by title, author, series, or collection.
• Make collections, and keep each series in order.
• Fix a book's details, or give it a new cover.

READ YOUR WAY
• Pick the font, the text size, and the spacing. Easy-to-read fonts are included.
• Choose white, sepia, or dark pages, or pick your own colors. The app warns you if the text gets hard to read.
• Turn pages, or scroll.
• Add bookmarks, jump to any chapter, or slide to any part of the book.
• Tap the page to show the controls. The rest of the time, it's just you and the book.

Moth Ereader works with VoiceOver and larger text sizes. It reads EPUB books that don't have copy protection (DRM). It doesn't sell books or come with any.
```

## Screenshots
Required: **iPhone with Dynamic Island (medium display)**, 1206 × 2622 or 1179 × 2556 (iPhone 17, 17 Pro, 18 Pro
and similar). Optional: **iPhone with Dynamic Island (large display)**, 1320 × 2868 and others (the Pro Max and Air
sizes). Each slot rejects any other size ("File dimensions are invalid"). iPhone only, so no iPad screenshots.
Public-domain books only: no copyrighted covers or text. Apple's current sizes: *Screenshot specifications* in App
Store Connect Help.

The *App Store screenshots* workflow takes them (Actions › App Store screenshots › Run workflow; details in
[`CI_AND_BUILD.md`](CI_AND_BUILD.md#app-store-screenshots)): two sets of eight PNGs with Standard Ebooks' books and
a clean status bar, in the run's artifacts. Upload `app-store-screenshots-medium-1206x2622` to the *medium display*
slot and `app-store-screenshots-large-1320x2868` to the *large display* slot, each in this order (App Store Connect
takes up to ten):
1. Library list (by title, with the letter bars and the A–Z index)
2. Library grid (by publication date)
3. Collections
4. Series
5. Reader (a page part way into *Alice's Adventures in Wonderland*)
6. Text and Layout (the Aa drawer, Sepia chosen)
7. Reader in Sepia, with its tools
8. Library in Sepia
