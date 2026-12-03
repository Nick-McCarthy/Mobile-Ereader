# CI & Build (GitHub Actions macOS runners)

> **Decision:** the owner develops on Windows, so **all builds, tests, and signed releases run on GitHub-hosted macOS runners**. There is no local Mac. Nothing is "tested" until CI has run it.

## Consequences for how we work
- **The Xcode project is generated, never hand-edited.** Use **XcodeGen**: `project.yml` is the source of truth, `*.xcodeproj` is git-ignored, and CI runs `xcodegen generate` first. (A `.pbxproj` can't be edited reliably without Xcode.) XcodeGen is a build tool, not an app dependency, so it's installed in CI with `brew install xcodegen`.
- **Pure-Swift packages** (`Core`, `EPUBMetadata`, `Persistence`, `RemoteSources` logic) should stay free of UIKit where practical, so most tests run with `swift test` and fail fast.
- **Feedback loop:** push a branch, then read the workflow result. UI tests attach screenshots to the `.xcresult` bundle, which is uploaded as a workflow artifact so you can see what the app looked like without a Mac.
- **Testing on a real iPhone** happens through **TestFlight** builds uploaded by the release workflow. Install the TestFlight app on the phone.

## Workflows

### `.github/workflows/ci.yml` (every push and pull request)
- Triggers: pushes to `main`, every pull request update, and manual runs (`workflow_dispatch`, for a branch without a PR). Feature-branch pushes don't trigger it on their own, so each PR update runs CI once.
- `runs-on: macos-15` (**pin** a runner image, not `macos-latest`, so Xcode doesn't change under us). Xcode is pinned to **26.3** (`XCODE_VERSION`), simulator **iPhone 17, iOS 26.2** (`SIMULATOR`). App Store uploads must use a current SDK, so stay on the latest Xcode the image offers. Bump these deliberately in their own PR after checking the runner image's readme.
- Steps: checkout → SPM cache (`Packages/EreaderKit/.build` and `build/SourcePackages`, keyed on the Xcode version and the manifests/resolved files) → `brew install xcodegen` → write `Config/Secrets.xcconfig` from **repository variables** (Dropbox app key, Microsoft client id: public identifiers, not secrets) → `xcodegen generate` → `swift-format lint --strict` → `scripts/check-compliance.sh` (source files) → `swift test` per package → `xcodebuild test` on the simulator with `CODE_SIGNING_ALLOWED=NO` (simulator builds need no signing) → `scripts/check-compliance.sh <built .app>` → export UI-test screenshots as PNGs (`xcresulttool export attachments`) → upload the **`screenshots-<shard>`** and **`test-results-<shard>`** (`.xcresult`) artifacts, always, including on failure.
- **Two parallel jobs (P5.8):** the job runs as a matrix, *Build and test (app)* and *Build and test (reader)*, each building the app and running part of the UI tests. *reader* runs `LibraryOpenTests`, `ReaderSettingsTests`, `ReaderToolsTests`, and `ReaderQATests` (`-only-testing`); *app* runs every other class (`-skip-testing` for those four), so a new test class lands in *app* unless it's added to the reader list. The checks that only need to run once (lint, source compliance, package tests, the `package-resolved` artifact, *Require committed Package.resolved*) run in *app* only. `fail-fast: false`, so one shard's failure doesn't cancel the other's results.
- **Package pinning:** direct dependencies use exact versions (`Package.swift`, `project.yml`). Everything else is pinned by **one committed file, `Packages/EreaderKit/Package.resolved`**, covering the whole graph, app dependencies (Readium and its dependencies) included. For this project Xcode reads and writes the *local package's* resolved file, not one inside the generated `.xcodeproj`. CI enforces it with `swift test --force-resolved-versions` and `xcodebuild -onlyUsePackageVersionsFromResolvedFile -disableAutomaticPackageResolution`.

  Every run prints the resolved versions and uploads them as the **`package-resolved`** artifact. **To add or bump a package** (without a Mac): change the manifest, delete `Packages/EreaderKit/Package.resolved`, push, then commit the file from that run's `package-resolved` artifact. The run fails on purpose (*Require committed Package.resolved*) until it's committed.
- Fail on Swift warnings in **our** code only: `SWIFT_TREAT_WARNINGS_AS_ERRORS: YES` in `project.yml` and `.treatAllWarnings(as: .error)` on every `EreaderKit` target. Don't pass it on the `xcodebuild` command line: it would also reach third-party packages, which Xcode builds with `-suppress-warnings`, and the two flags conflict.
- `permissions: contents: read`. Uses **no secrets**, so it is safe for pull requests from forks.
- **Timeouts:** the job may run **75 min**, and the UI-test step **45 min**. Each test has a 300 s allowance (600 s at most), so a stuck test fails instead of hanging the step, and the step timeout is a backstop that leaves the always() upload steps time to run. Measured step times (A2.5): 26 min 32 s in run 46292713195 (P5.1), and 15–24 min in the runs after it (the tests themselves 14–19 min of that). By P5.7 the whole suite took 36 min (run 46439063489: about 6 min to build, 30 to test, 12 of them the reader classes), so P5.8 split it in two (above). When a shard's step regularly passes about 35 min, move test classes between the shards or add a third, rather than raising the limit again.
- `concurrency` group per branch with `cancel-in-progress: true` to save runner minutes.
- **Performance numbers (P6.2):** `UITests/LibraryPerformanceTests` (in *app*) uses XCTest `measure` blocks: scrolling and searching a 5 000-book library (time, CPU, memory) and launching (`XCTApplicationLaunchMetric`). They have no baselines, so they report rather than fail; read them in the job log ("measured […] average") or the `test-results-app` `.xcresult`. A shared CI simulator's numbers vary from run to run and don't predict a phone's, so the 60/120 fps and < 1 s launch targets are checked on a device (Instruments, or Xcode Organizer for TestFlight builds) once P6.6 lands. The package tests `LibraryScaleTests` and `SyncScaleTests` do fail, on limits far above what they need.

### `.github/workflows/release.yml` (manual `workflow_dispatch` or `v*` tags on `main` only)
- Archives, signs, and uploads to TestFlight / App Store Connect.
- Signing material stored as **GitHub encrypted secrets** in a protected `release` **environment** (required reviewer = owner): distribution certificate (`.p12`, base64) + its password, provisioning profile (base64), and an **App Store Connect API key** (`.p8`, key id, issuer id).
- Import into a temporary keychain created for the job, and delete it in an `if: always()` step. Never `echo` secrets; never upload them as artifacts.
- Build: `xcodebuild archive` → `xcodebuild -exportArchive` with an `ExportOptions.plist` (method `app-store`) → upload with the App Store Connect API key (`xcrun altool --upload-app` or Apple's Transporter CLI; confirm which Apple currently recommends when implementing P6.6). Auto-increment `CURRENT_PROJECT_VERSION` from `github.run_number`.

## Security rules for a public repository
- Never use the `pull_request_target` trigger, and never expose secrets to workflows that build untrusted PR code.
- Pin third-party actions to a full commit SHA (not a tag), and keep them to the essentials (`actions/checkout`, `actions/cache`, `actions/upload-artifact`).
- `GITHUB_TOKEN` permissions are read-only by default. Grant more per job only when needed.
- Enable Dependabot for GitHub Actions and SPM version updates.

## Cost
GitHub-hosted runners are free for public repositories on standard runners. If the repo becomes private, macOS minutes are billed at a much higher rate than Linux ones. Check current pricing and keep `cancel-in-progress` and caching on. Verify the current policy before relying on it.
