# Development and testing

[日本語](development_ja.md)

This page covers building BookmarkBridge from source, running tests, setting up isolated verification environments, cutting releases, and updating documentation.
For prebuilt releases, see [Install](start.md). For everyday usage, see [Daily sync and approvals](guide/sync.md).

## Repository layout

`macos/` contains the macOS app, sync engine, Native Host, and Swift tests. Building the shared `BookmarkBridge` scheme in `macos/BookmarkBridge.xcodeproj` bundles the Native Host at `BookmarkBridge.app/Contents/MacOS/BookmarkBridgeNativeHost`. The only external dependency is GRDB, fetched at its locked version via Swift Package Manager (`-onlyUsePackageVersionsFromResolvedFile`).

Chrome loads `chrome/extension/` directly without a build step, and extension tests live in `chrome/tests/`. Release zips package `chrome/extension/` as `ChromeExtension/`. Packaging and verification scripts are in `scripts/`, with tests in `scripts/tests/`.

## Build from source

Building requires Xcode (verified on 27.2) and an internet connection on the first build so Swift Package Manager can fetch GRDB 6.29.3. Keep the repository in a permanent location because Chrome loads `chrome/extension/` from it.

```sh
git clone https://github.com/mjun0812/BookmarkBridge.git
cd BookmarkBridge
xcodebuild -project macos/BookmarkBridge.xcodeproj -scheme BookmarkBridge \
  -configuration Debug -destination 'platform=macOS' \
  -derivedDataPath .build/DerivedData -onlyUsePackageVersionsFromResolvedFile build
```

Copy the built app into `~/Applications` or `/Applications` before launching it; BookmarkBridge registers its embedded Native Host with Chrome only when launched from those directories.

If you already installed BookmarkBridge via Homebrew, uninstall the cask first so only one copy with the same bundle ID exists.

```sh
brew uninstall --cask mjun0812/tap/bookmarkbridge
```

Quit any running BookmarkBridge, then install your build to `~/Applications/BookmarkBridge/` from the repository root.

```sh
products="$PWD/.build/DerivedData/Build/Products/Debug"
install_dir="$HOME/Applications/BookmarkBridge"
mkdir -p "$install_dir"
ditto "$products/BookmarkBridge.app" "$install_dir/BookmarkBridge.app"
```

When finished testing, quit BookmarkBridge, remove the local build, and reinstall the cask.

```sh
rm -rf "$HOME/Applications/BookmarkBridge/BookmarkBridge.app"
brew install --cask mjun0812/tap/bookmarkbridge
```

Homebrew does not launch the app automatically, so open `/Applications/BookmarkBridge.app` once to restore Chrome’s registration.

Local builds use ad-hoc signing without a version number. You can also build in Xcode with the shared `BookmarkBridge` scheme. For initial setup, start with [Allow Safari access](start.md#allow-safari-access) and load `chrome/extension/` during [Load the Chrome extension](start.md#load-the-chrome-extension).

## Development builds and Chrome registration

Development builds launched outside `~/Applications` and `/Applications` (such as from Xcode or `xcodebuild` output) do not write Chrome’s Native Messaging registration. The extension connects through whichever build is already registered, which can fail if message formats changed. Copy the new build under `Applications` and launch it to update the registration.

## Isolating storage for testing

To isolate storage during testing, set `BOOKMARKBRIDGE_HOME` to the same absolute path for both the app and the Native Host. Because of UNIX socket path length limits, `BOOKMARKBRIDGE_HOME` plus `/bridge.sock` must fit within 103 bytes. Standard Chrome registration cannot pass environment variables, so testing requires a wrapper script for the Native Host.

When `BOOKMARKBRIDGE_HOME` is set, the app isolates itself as follows.

- It skips Chrome registration regardless of install location and hides the registration notice.
- It stores preferences (pause state and Chrome connection) in `com.mjun0812.BookmarkBridge.isolated.<id>`, where `<id>` is the first 16 hex characters of the SHA-256 of `BOOKMARKBRIDGE_HOME`.
- It reads Chrome profiles from `$BOOKMARKBRIDGE_HOME/Chrome`.
- Instead of opening Chrome for pairing, it writes the profile directory name and pairing URL to `$BOOKMARKBRIDGE_HOME/chrome-launch.json`.

You can also override Safari’s bookmark file by setting `BOOKMARKBRIDGE_SAFARI_BOOKMARKS` to an absolute path. Only when `BOOKMARKBRIDGE_HOME`, `BOOKMARKBRIDGE_SAFARI_BOOKMARKS`, and `BOOKMARKBRIDGE_SAFARI_APP` are all set does the app treat the bundle ID in `BOOKMARKBRIDGE_SAFARI_APP` as Safari—waiting while that app runs and writing once it quits. Writes to `~/Library/Safari/Bookmarks.plist` always check whether Safari itself is running.

## Tests

Run the full test suite from the repository root (requires Xcode and Node.js).

```sh
xcodebuild -project macos/BookmarkBridge.xcodeproj -scheme BookmarkBridge \
  -configuration Debug -destination 'platform=macOS' \
  -derivedDataPath .build/DerivedData -onlyUsePackageVersionsFromResolvedFile test
codesign --verify --strict .build/DerivedData/Build/Products/Debug/BookmarkBridge.app
codesign --verify --strict .build/DerivedData/Build/Products/Debug/BookmarkBridge.app/Contents/MacOS/BookmarkBridgeNativeHost
node --check chrome/extension/service-worker.js
node --check chrome/extension/popup.js
node chrome/tests/ChromeApplyTests.js
```

The shared scheme tests verify trees, duplicates, diffs, post-failure observation retention, profile isolation, WAL mode, Safari permission denial, resume after interruption, conflict and deletion approvals, and bidirectional sync using synthetic trees and temporary plists. Chrome write tests persist plans to SQLite and verify across restarts, and integration tests spawn the bundled Native Host over UNIX sockets. `chrome/tests/ChromeApplyTests.js` mocks the Chrome API to test write scope and safeguards.

Tests mock Chrome paths and launching, so they never open or read your regular Chrome profile.

## CI checks

GitHub Actions (`.github/workflows/ci.yml`) runs the following checks on every push to `main` and every pull request.

- Shared scheme tests
- Code signing verification for the app and bundled Native Host
- Presence of `LICENSE` and `THIRD_PARTY_NOTICES` inside `Contents/Resources/` (verified with `cmp`)
- Standalone build of the Safari Writer CLI
- Chrome extension syntax and apply tests
- Ensuring views do not hide details behind disclosure controls

The last check enforces keeping details visible or in dedicated sheets/pages. Excluding the folder tree in **Bookmarks**, `macos/App` must contain zero occurrences of `DisclosureGroup`, `OutlineGroup(`, or `isExpanded:` other than `DisclosureGroup(isExpanded: $expanded)`.

```sh
test "$(grep -rnE 'DisclosureGroup|OutlineGroup\(|isExpanded:' macos/App | grep -vc 'DisclosureGroup(isExpanded: \$expanded)')" = 0
```

## Releases

Create a release by pushing a `vX.Y.Z` tag on a `main` commit that passed CI.

```sh
git tag v0.9.0
git push origin v0.9.0
```

Pushing the tag triggers `.github/workflows/release.yml` on `macos-26` in the following order.

1. `scripts/package-release.sh` builds a universal (Apple Silicon + Intel) Release app, bundles the app and extension into `BookmarkBridge.zip`, and writes `BookmarkBridge.zip.sha256`.
2. `scripts/tests/InstallTests.sh` tests installing that zip with `install.sh` into a temporary `HOME`.
3. A GitHub Release is published with both files and generated release notes.

Tags must have three dot-separated integers from 0 to 65535 without leading zeros after `v` (matching Chrome extension version rules), or the workflow fails before building. Builds use the runner’s default Xcode and log its version.

After publishing the release, the `homebrew` job on `ubuntu-latest` updates `Casks/bookmarkbridge.rb` in `mjun0812/homebrew-tap` with the new `version` and `sha256` and pushes `chore: bump bookmarkbridge to <version>` to `main` (or skips if unchanged).

The tap update uses the `HOMEBREW_TAP_TOKEN` secret in the `homebrew-tap` environment. If the job fails, the release remains published; fix the cause and run `gh run rerun <run-id> --failed` or update the cask manually.

App and extension versions are derived from the tag. `package-release.sh` injects the version into build flags and the packaged `manifest.json` without modifying `chrome/extension/manifest.json` or the Xcode project in the repository.

### Automatic release note categories

Release notes group PRs by label (`.github/release.yml`). For PRs from branches in this repository, `.github/workflows/label-pr.yml` applies labels from the PR title prefix. Add labels manually for fork PRs or Dependabot PRs.

| PR title prefix | Label | Release notes heading |
| --- | --- | --- |
| `feat` | `enhancement` | New Features |
| `fix` | `bug` | Bug Fixes |
| `docs` | `documentation` | Documentation |
| Other | None | Other Changes |

Changing the PR title does not remove existing labels; adjust labels manually if the prefix changes.

### Local pre-release checks

Before tagging, test packaging, `install.sh`, and cask updates locally. The tests mock external commands in a temporary directory and do not touch your app or settings.

```sh
scripts/package-release.sh 0.9.0
sh scripts/tests/InstallTests.sh .build/release
sh scripts/tests/HomebrewCaskTests.sh
```

If the workflow fails before creating a release, merge the fix into `main`, delete the tag with `git push --delete origin v0.9.0` and `git tag -d v0.9.0`, and tag again.

## Real-browser testing and design records

Test real Chrome connections and UI manually with a dedicated Chrome profile and a separate macOS user for Safari. Because sync covers all bookmarks in a browser, never test against your everyday profile or Safari account.

Past verification reports and design decisions are stored in the repository.

- [Safari reading and Chrome Native Messaging verification](verification/browser-integration.md)
- [Comparison of Safari write methods](verification/safari-writer-investigation.md)
- [Why BookmarkBridge writes directly to plist](adr/safari-plist-writer.md)
- [Safari Writer plist writeback verification steps](verification/safari-plist-writeback.md)

## Verify the UI with an isolated instance

Use `scripts/verify-app.sh` to inspect sync plans and conflict UI using fixture trees (`macos/Tests/Fixtures/verify-*`) without touching real bookmarks. It requires Python 3 and prints one line of JSON per subcommand.

The verification instance behaves as follows.

- It isolates storage in `/tmp/bookmarkbridge-verify` and uses a copied baseline Safari plist.
- It sets `BOOKMARKBRIDGE_HOME`, leaving Chrome’s registration untouched.
- It creates a sample Chrome profile and completes pairing by returning the token from `chrome-launch.json` through the built Native Host.
- It sends Chrome fixture trees through the Native Host and resends the latest tree every 60 seconds while running.
- It uses Calculator (`com.apple.calculator`) in place of Safari so launching and quitting Calculator tests the waiting-for-Safari UI.

Quit your regular BookmarkBridge before running `verify-app.sh`, and relaunch it afterward. Do not toggle **Open at Login** during verification because login item registration is not isolated.

Run the verification steps in order.

1. Start the instance. The `observations` output shows 67 Safari items and 66 Chrome items.

   ```sh
   scripts/verify-app.sh start .build/DerivedData/Build/Products/Debug/BookmarkBridge.app
   ```

2. Open **BookmarkBridge** from the menu bar, review **Details…** under **Changes to Review**, then click **Done**. Confirm **Sync Scope** shows 62 in scope, 0 excluded, and 3 unmatched. Click **Review 3 Items**, close the list with **Done**, then click **Sync 62 Items**.
3. Run `scripts/verify-app.sh chrome macos/Tests/Fixtures/verify-chrome-baseline.json --poll` and confirm `syncPhase` becomes `synced`.
4. Run `scripts/verify-app.sh safari macos/Tests/Fixtures/verify-safari-changed.plist` and `scripts/verify-app.sh chrome macos/Tests/Fixtures/verify-chrome-changed.json --poll`. Six conflict types appear under **Needs Your Attention**.
5. Click **Resolve All**, pick **Use Chrome** for all conflicts, approve deletions via **Review Deletions (4)…** → **Done**, and click **Approve and Sync** (do not pass `--poll` afterward).
6. Verify **History** lists both the waiting sync and the completed first sync.
7. Verify `safariSHA256` from `scripts/verify-app.sh status` matches the `safari` output from step 4.
8. Run `scripts/verify-app.sh stop` to quit and clean up the temporary directory and settings domain.

## Diagnostic logs

Stream Apple Logger diagnostics during development with the following command.

```sh
log stream --info --predicate 'subsystem == "com.mjun0812.BookmarkBridge"'
```

## Reporting bugs

Report bugs on [GitHub Issues](https://github.com/mjun0812/BookmarkBridge/issues).
Include your macOS, Safari, and Chrome versions, reproduction steps, expected behavior, and actual behavior. If attaching a database, backup, or screenshot, reproduce with synthetic data that contains no personal titles or URLs.

## Updating documentation

`README_ja.md` and `docs/*_ja.md` are the source of truth. Edit the Japanese files first and update the matching English files (`README.md` and `docs/*.md`) in the same change, keeping headings, paragraphs, lists, and tables 1-to-1. Update both languages when changing UI text in the app or extension.

### Build and preview the docs site

Rspress builds the English and Japanese site from `docs/`. `docs/verification/` and `docs/adr/` stay on GitHub and are linked directly from the site.

Update groups and order in `website/rspress.config.ts` when adding or reorganizing pages, and use relative links so they also work on GitHub. Run the following with Node.js 24 and npm to preview.

```sh
cd website
npm ci
npm run build
npm run preview
```

Open `/BookmarkBridge/` for English and `/BookmarkBridge/ja/` for Japanese. `check-build.mjs` validates both `llms.txt` and `llms-full.txt` along with every internal link and heading anchor. GitHub Actions deploys the site after merging to `main`.
