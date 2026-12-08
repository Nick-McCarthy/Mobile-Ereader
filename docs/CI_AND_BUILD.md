# CI & Build (GitHub Actions macOS runners)

> **Decision:** the owner develops on Windows, so **all builds, tests, and signed releases run on GitHub-hosted macOS runners**. There is no local Mac. Nothing is "tested" until CI has run it.

## Consequences for how we work
- **The Xcode project is generated, never hand-edited.** Use **XcodeGen**: `project.yml` is the source of truth, `*.xcodeproj` is git-ignored, and CI runs `xcodegen generate` first. (A `.pbxproj` can't be edited reliably without Xcode.) XcodeGen is a build tool, not an app dependency, so it's installed in CI with `brew install xcodegen`.
- **Pure-Swift packages** (`Core`, `EPUBMetadata`, `Persistence`, `RemoteSources` logic) should stay free of UIKit where practical, so most tests run with `swift test` and fail fast.
- **Feedback loop:** push a branch, then read the workflow result. UI tests attach screenshots to the `.xcresult` bundle, which is uploaded as a workflow artifact (kept 14 days) so you can see what the app looked like without a Mac.
- **Testing on a real iPhone** happens through **TestFlight** builds uploaded by the release workflow. Install the TestFlight app on the phone.

## Workflows

### `.github/workflows/ci.yml` (every push and pull request)
- Triggers: pushes to `main`, every pull request update, and manual runs (`workflow_dispatch`, for a branch without a PR). Feature-branch pushes don't trigger it on their own, so each PR update runs CI once.
- `runs-on: macos-15` (**pin** a runner image, not `macos-latest`, so Xcode doesn't change under us). Xcode is pinned to **26.3** (`XCODE_VERSION`), simulator **iPhone 17, iOS 26.2** (`SIMULATOR`). App Store uploads must use a current SDK, so stay on the latest Xcode the image offers. Bump these deliberately in their own PR after checking the runner image's readme.
- Steps: checkout → decide what to run (`scripts/ci-scope.sh`, [below](#what-runs-when)) → SPM cache (`Packages/EreaderKit/.build` and `build/SourcePackages`, keyed on the Xcode version and the manifests/resolved files) → `brew install xcodegen` → write `Config/Secrets.xcconfig` from **repository variables** (Dropbox app key, Microsoft client id: public identifiers, not secrets) → `xcodegen generate` → `swift-format lint --strict` → `scripts/check-compliance.sh` (source files) → `swift test` per package → `xcodebuild test` on the simulator with `CODE_SIGNING_ALLOWED=NO` (simulator builds need no signing) → `scripts/check-compliance.sh <built .app>` → export UI-test screenshots as PNGs (`xcresulttool export attachments`) → upload the **`screenshots-<shard>`** and **`test-results-<shard>`** (`.xcresult`) artifacts, always, including on failure. Artifacts are kept for **14 days** (`retention-days`), not the repository's default of up to 90, to keep Actions storage down; re-run CI to get them for an older commit. The runner itself is a fresh machine for each job and is discarded afterwards, so nothing stays on it.
- **Two parallel jobs (P5.8):** the job runs as a matrix, *Build and test (app)* and *Build and test (reader)*, each building the app and running part of the UI tests. *reader* runs `LibraryOpenTests`, `ReaderSettingsTests`, `ReaderToolsTests`, and `ReaderQATests` (`-only-testing`); *app* runs every other class (`-skip-testing` for those four), so a new test class lands in *app* unless it's added to the reader list. The checks that only need to run once (lint, source compliance, package tests, the `package-resolved` artifact, *Require committed Package.resolved*) run in *app* only. `fail-fast: false`, so one shard's failure doesn't cancel the other's results.
- **Package pinning:** direct dependencies use exact versions (`Package.swift`, `project.yml`). Everything else is pinned by **one committed file, `Packages/EreaderKit/Package.resolved`**, covering the whole graph, app dependencies (Readium and its dependencies) included. For this project Xcode reads and writes the *local package's* resolved file, not one inside the generated `.xcodeproj`. CI enforces it with `swift test --force-resolved-versions` and `xcodebuild -onlyUsePackageVersionsFromResolvedFile -disableAutomaticPackageResolution`.

  Every run prints the resolved versions and uploads them as the **`package-resolved`** artifact. **To add or bump a package** (without a Mac): change the manifest, delete `Packages/EreaderKit/Package.resolved`, push, then commit the file from that run's `package-resolved` artifact. The run fails on purpose (*Require committed Package.resolved*) until it's committed.
- Fail on Swift warnings in **our** code only: `SWIFT_TREAT_WARNINGS_AS_ERRORS: YES` in `project.yml` and `.treatAllWarnings(as: .error)` on every `EreaderKit` target. Don't pass it on the `xcodebuild` command line: it would also reach third-party packages, which Xcode builds with `-suppress-warnings`, and the two flags conflict.
- <a id="what-runs-when"></a>**What runs when:** a pull request runs only what its changes need. The first step, `scripts/ci-scope.sh`, lists the files the pull request changes (the merge commit against its first parent, hence `fetch-depth: 2`) and sets `RUN_BUILD`:
  - **Docs only** (`*.md`, `docs/`, `skills/`, `site/`, `LICENSE`): both shards skip the build, package tests, and UI tests. Lint and the source compliance checks still run in *app*.
  - **Reader shard:** builds and runs its tests only when the pull request changes something they use: `App/Features/Reader/`, `App/Features/Library/` (`LibraryOpenTests` opens books from it), files directly in `App/` (entry point, environment, test books, `Info.plist`), `App/Resources/`, the reader test classes and `UITests/AuditSupport.swift`, the package manifest and `Package.resolved`, the `Core`, `Persistence`, `BookStorage`, `EPUBMetadata`, and `LibraryServices` sources, `project.yml`, `Config/`, the workflows, and `scripts/`. A change only to Settings, Collections, `RemoteSources`, or the other UI tests skips it.
  - **Pushes to `main` and manual runs always run everything**, so `main` is fully tested after every merge, and anything a pull request skipped wrongly shows up there. When in doubt, add a path to the reader list in `ci-scope.sh`.
  - A skipped shard still reports its check as passed (its heavy steps are skipped with `if: env.RUN_BUILD == 'true'`, not the job), so both check names always appear on a pull request.
- `permissions: contents: read`. Uses **no secrets**, so it is safe for pull requests from forks.
- **Timeouts:** the job may run **75 min**, and the UI-test step **45 min**. Each test has a 300 s allowance (600 s at most; `testScrollingFiveThousandBooks` sets its own 600 s, since it takes 5–6 min), so a stuck test fails instead of hanging the step, and the step timeout is a backstop that leaves the always() upload steps time to run. Measured step times (A2.5): 26 min 32 s in run 46292713195 (P5.1), and 15–24 min in the runs after it (the tests themselves 14–19 min of that). By P5.7 the whole suite took 36 min (run 46439063489: about 6 min to build, 30 to test, 12 of them the reader classes), so P5.8 split it in two (above). When a shard's step regularly passes about 35 min, move test classes between the shards or add a third, rather than raising the limit again.
- **Retries:** `-retry-tests-on-failure -test-iterations 3`. A failed test runs again, up to three times in all, and fails the job only if it fails every time. On the hosted runners a UI test now and then misses a tap, times out on a UI query, or can't stop the app, and a different one each run (main failed that way after #47, #48 and #49). A real bug fails all three times, so it still fails the job; a test that keeps needing its retries (the result bundle lists each try) should be made sturdier. A test stopped for running past its allowance fails the run even when xcbeautify shows a ✔ for it: look for a second "Selected tests" session in the log, where xcodebuild restarted the test runner. The retries can lengthen a shard's step by a few minutes.
- `concurrency` group per branch with `cancel-in-progress: true` to save runner minutes.
- **Performance numbers (P6.2):** `UITests/LibraryPerformanceTests` (in *app*) uses XCTest `measure` blocks: scrolling and searching a 5 000-book library (time, CPU, memory) and launching (`XCTApplicationLaunchMetric`). They have no baselines, so they report rather than fail; read them in the job log ("measured […] average") or the `test-results-app` `.xcresult`. A shared CI simulator's numbers vary from run to run and don't predict a phone's, so the 60/120 fps and < 1 s launch targets are checked on a device (Instruments, or Xcode Organizer for TestFlight builds) once P6.6 lands. The package tests `LibraryScaleTests` and `SyncScaleTests` do fail, on limits far above what they need.

### `.github/workflows/release.yml` (manual `workflow_dispatch` or `v*` tags on `main` only)
- Archives, signs, and uploads to TestFlight / App Store Connect.
- Signing material stored as **GitHub encrypted secrets** in a protected `release` **environment** (required reviewer = owner): distribution certificate (`.p12`, base64) + its password, provisioning profile (base64), and an **App Store Connect API key** (`.p8`, key id, issuer id).
- Import into a temporary keychain created for the job, and delete it in an `if: always()` step. Never `echo` secrets; never upload them as artifacts.
- Build: `xcodebuild archive` → `xcodebuild -exportArchive` with an `ExportOptions.plist` (method `app-store`) → upload with the App Store Connect API key (`xcrun altool --upload-app` or Apple's Transporter CLI; confirm which Apple currently recommends when implementing P6.6). Auto-increment `CURRENT_PROJECT_VERSION` from `github.run_number`.

#### As implemented (P6.6)
- **Triggers:** *Run workflow* on `main`, or pushing a `v*` tag. A first step fails the run unless it's on `main` or the tag's commit is in `main`, and the `release` environment's branch rule allows only `main` and `v*` tags. The job waits for the owner's approval (the environment's required reviewer) before it can read any secret. One release runs at a time and is never cancelled halfway.
- **Signing is manual** (no cloud signing, so the API key needs only the *App Manager* role):
  - `project.yml`'s **Release** config for the app target sets `CODE_SIGN_STYLE: Manual`, team `W4CBARCSFR`, identity *Apple Distribution*, and profile *Moth Team Profile*. These aren't secrets. Debug (CI's simulator builds) doesn't sign.
  - *Install signing material* checks every secret is set, imports the `.p12` into a keychain made for the job (random password, masked), checks it holds an Apple Distribution identity, and installs the profile after checking its name matches `Config/ExportOptions.plist`. It writes the API key to the job's temporary folder. *Remove signing material* (`if: always()`) deletes the keychain, the key, and the profiles. Nothing is echoed or uploaded as an artifact.
- **Build:** packages are resolved from `Package.resolved` only, as in CI. `xcodebuild archive -configuration Release -destination generic/platform=iOS` sets `CURRENT_PROJECT_VERSION` to the run number. The version shown to testers is `MARKETING_VERSION` in `project.yml`; raise it by hand for each new version. `scripts/check-compliance.sh` then checks the archived app.
- **Upload:** `xcodebuild -exportArchive` with `Config/ExportOptions.plist` (method `app-store-connect`, destination `upload`, manual signing, symbols included, build number left alone) signs and uploads in one step, authenticated with the API key (`-authenticationKeyPath/-authenticationKeyID/-authenticationKeyIssuerID`). This is Xcode's own upload path, so `altool` isn't needed. TestFlight takes a few minutes to process each build.
- **App icon:** `App/Resources/Assets.xcassets/AppIcon` is a single 1024×1024 PNG (a moth over a glowing open book), the size iOS 17 scales from. It must stay square and opaque (no alpha channel) with no rounded corners of its own: iOS rounds them, and App Store Connect rejects icons with transparency. Keep important artwork away from the corners.

#### One-time setup (owner, P0.1a and P6.6)
1. **App ID** (developer.apple.com → Certificates, Identifiers & Profiles → Identifiers): explicit, `io.github.nick-mccarthy.ereader`, with only **Data Protection** (*Complete Until First User Authentication*), matching `App/Ereader.entitlements`.
2. **App record** (App Store Connect → Apps → New App): iOS, that bundle id, any SKU, Full Access.
3. **Distribution certificate**, made without a Mac in a folder that isn't synced (for example `C:\apple-signing`), with Git for Windows' `openssl`:
   - `openssl genrsa -out distribution.key 2048`, then `openssl req -new -key distribution.key -out distribution.csr -subj "/emailAddress=…/CN=…/C=…"`.
   - Certificates → + → **Apple Distribution** → upload the CSR → download `distribution.cer`.
   - `openssl x509 -inform DER -in distribution.cer -out distribution.pem`, then `openssl pkcs12 -export -inkey distribution.key -in distribution.pem -out distribution.p12 -name "Apple Distribution"` (choose an export password).
4. **Provisioning profile:** Profiles → + → Distribution → **App Store Connect** → the App ID → the certificate → name **Moth Team Profile**. If you rename it, change `project.yml` and `Config/ExportOptions.plist` too.
5. **API key:** App Store Connect → Users and Access → Integrations → App Store Connect API → Team key, role **App Manager**. Note the key id and issuer id; download the `.p8` (only once).
6. **GitHub:** Settings → Environments → `release`, required reviewer = owner, deployment branches and tags = `main` and `v*`. Secrets there:

   | Secret | Value |
   |---|---|
   | `DIST_CERT_P12` | the `.p12`, base64 (PowerShell: `[Convert]::ToBase64String([IO.File]::ReadAllBytes("…\distribution.p12")) \| Set-Clipboard`) |
   | `DIST_CERT_PASSWORD` | its export password |
   | `PROVISIONING_PROFILE` | the `.mobileprovision`, base64 (same command) |
   | `ASC_KEY_ID`, `ASC_ISSUER_ID` | from the API key page |
   | `ASC_KEY_P8` | the `.p8` file's text: open it in Notepad and copy all of it, BEGIN and END lines included (the release workflow rebuilds the PEM if line breaks get lost) |
7. Keep the key, `.p12`, password, and `.p8` in a password manager. The certificate lasts a year: repeat steps 3, 4, and 6 then (the profile has to be regenerated with the new certificate).

### `.github/workflows/pages.yml` (pushes to `main` that change `site/`, or by hand)
- Publishes `site/` to GitHub Pages at <https://nick-mccarthy.github.io/Mobile-Ereader/>: the privacy policy (`site/privacy/index.html`, linked from Settings › About & Privacy), the Support page (`site/support/index.html`, the App Store's Support URL), and a short home page. Plain HTML and one stylesheet, with nothing loaded from other sites.
- Uses GitHub's own Pages actions, pinned by commit, in the `github-pages` environment. One-time setup (owner): **Settings → Pages → Build and deployment → Source: GitHub Actions**.
- A pull request that changes only `site/` builds nothing in CI (it counts as docs).

### App Store screenshots
`.github/workflows/screenshots.yml`: run by hand, and by pull requests that change it.
- Takes the App Store screenshots (P6.5) on a 6.9-inch simulator (iPhone 17 Pro Max, 1320 × 2868, the size App Store Connect asks for first; it scales them down for smaller iPhones). Run it from **Actions → App Store screenshots → Run workflow** and download the `app-store-screenshots` artifact (kept 30 days): `1 Library list.png` to `8 Library in Sepia.png`.
- The books: `scripts/screenshot-books.sh` builds 15 Standard Ebooks editions, which are dedicated to the public domain (CC0), covers included, so no copyrighted cover or text appears. Each is a shallow, sparse clone of the book's GitHub repository (only `src/`, a complete unzipped EPUB) zipped into an EPUB. Standard Ebooks' download links aren't scripted: they're for readers. The books are built on each run and never committed. Books in a subfolder (*Favourites*, *Gothic*) become collections; the two Oz books are a series from their own metadata.
- The status bar is set before the tests with `simctl status_bar … override`: 9:41, full Wi-Fi and signal, a charged battery, no carrier.
- The test is `UITests/AppStoreScreenshotTests`. It gets the books' folder from `TEST_RUNNER_SCREENSHOT_BOOKS` (xcodebuild hands it to the test runner as `SCREENSHOT_BOOKS`), and launches the app with `-UITestImportFolder <folder>`, which imports them at launch as *Import a File* would. Without the folder it skips itself; `ci.yml` leaves it out anyway.
- To change a screenshot, edit the test (and the book list in the script); a pull request that changes either runs the workflow, so the new set is in that run's artifact.

## Security rules for a public repository
- Never use the `pull_request_target` trigger, and never expose secrets to workflows that build untrusted PR code.
- Pin third-party actions to a full commit SHA (not a tag), and keep them to the essentials (`actions/checkout`, `actions/cache`, `actions/upload-artifact`).
- `GITHUB_TOKEN` permissions are read-only by default. Grant more per job only when needed.
- Enable Dependabot for GitHub Actions and SPM version updates.

## Cost
GitHub-hosted runners are free for public repositories on standard runners. If the repo becomes private, macOS minutes are billed at a much higher rate than Linux ones. Check current pricing and keep `cancel-in-progress` and caching on. Verify the current policy before relying on it.
