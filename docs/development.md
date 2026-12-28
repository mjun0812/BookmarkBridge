# Development and testing

[日本語](development_ja.md)

This document is for people developing BookmarkBridge, and covers building from source, running the tests, setting up test environments, making a release, and the rules for updating documentation.
For a released build, see [Installation](start.md). For everyday tasks, see the [user guide](guide.md).

## Project layout

The `macos/` directory contains the Mac app, sync logic, Native Host, and Swift tests. The shared `BookmarkBridge` scheme in `macos/BookmarkBridge.xcodeproj` builds the app and Native Host together and places the host at `BookmarkBridge.app/Contents/MacOS/BookmarkBridgeNativeHost`.
The only dependency is GRDB, and Swift Package Manager fetches the version pinned with `-onlyUsePackageVersionsFromResolvedFile`.

Chrome loads `chrome/extension/` directly without a build step. The extension tests live in `chrome/tests/`.
The release zip includes the contents of `chrome/extension/` under `ChromeExtension/`. Release and verification scripts live in `scripts/` and their tests in `scripts/tests/`.

## Building from source

Building requires Xcode (tested with 27.2). The first build needs an internet connection so Swift Package Manager can fetch GRDB 6.29.3.
Chrome loads the extension from the repository's `chrome/extension/` folder, so keep the repository somewhere it will stay.

```sh
git clone https://github.com/mjun0812/BookmarkBridge.git
cd BookmarkBridge
xcodebuild -project macos/BookmarkBridge.xcodeproj -scheme BookmarkBridge \
  -configuration Debug -destination 'platform=macOS' \
  -derivedDataPath .build/DerivedData -onlyUsePackageVersionsFromResolvedFile build
```

Copy the built app under `~/Applications` or `/Applications` before you open it.
The app registers its bundled Native Host with Chrome only when you open it from one of these locations.
If you installed BookmarkBridge with Homebrew, uninstall the cask before placing the build to check, so that only one app has the bundle ID.

```sh
brew uninstall --cask mjun0812/tap/bookmarkbridge
```

Quit BookmarkBridge if it is running, then run the following from the repository root to place it in `~/Applications/BookmarkBridge/`.

```sh
products="$PWD/.build/DerivedData/Build/Products/Debug"
install_dir="$HOME/Applications/BookmarkBridge"
mkdir -p "$install_dir"
ditto "$products/BookmarkBridge.app" "$install_dir/BookmarkBridge.app"
```

When you are done checking, quit BookmarkBridge, delete the build to check, and install the cask again.

```sh
rm -rf "$HOME/Applications/BookmarkBridge/BookmarkBridge.app"
brew install --cask mjun0812/tap/bookmarkbridge
```

Homebrew does not open the app, so open `/Applications/BookmarkBridge.app` once. Until you do, the Chrome registration still points to the build to check that you deleted.

The build uses ad-hoc signing for local development, and the app has no version.
You can also build it by opening `macos/BookmarkBridge.xcodeproj` in Xcode and running the shared `BookmarkBridge` scheme. The commands above, however, assume the `xcodebuild` output directory.
Start with [Safari access](start.md#allow-access-to-safari-bookmarks). When [connecting Chrome](guide/chrome.md), load the repository’s `chrome/extension/` folder.

## Development builds and Chrome registration

A development build started from outside `~/Applications` and `/Applications`, such as a run from Xcode or from the `xcodebuild` output directory, does not register with Chrome.
The extension then connects through the Native Host of whichever build the existing registration points to. As a result, it may not connect to a build that changed the messages the Native Host decodes.
To point the registration to a new build, place that build under `Applications`, for example in `~/Applications/BookmarkBridge/`, and open it.

## Isolating test data

To keep test data separate, set the environment variable `BOOKMARKBRIDGE_HOME` to the same absolute path for both the app and the Native Host.
Because of the UNIX socket path limit, the path plus `/bridge.sock` must be 103 bytes or shorter.
The standard Chrome registration cannot pass environment variables, so tests need a wrapper that launches the Native Host.

An app started with `BOOKMARKBRIDGE_HOME` set differs from your usual environment in these ways.

- It does not register with Chrome wherever it is, and does not show the registration item in **Needs Your Attention**
- It keeps its settings (whether sync is paused and the Chrome connection) in a domain separate from your usual one, `com.mjun0812.BookmarkBridge.isolated.<identifier>`. The identifier is the first 16 hexadecimal characters of the SHA-256 of the `BOOKMARKBRIDGE_HOME` value, so each storage path gets its own domain
- It reads Chrome profiles from `$BOOKMARKBRIDGE_HOME/Chrome`
- When pairing, it does not open Chrome. Instead, it writes the profile folder name and the pairing page URL it would have opened to `$BOOKMARKBRIDGE_HOME/chrome-launch.json`

You can also swap out the Safari file.
Set `BOOKMARKBRIDGE_SAFARI_BOOKMARKS` to an absolute path, and the app reads and writes that file as the Safari bookmarks instead of `~/Library/Safari/Bookmarks.plist`.
Only when `BOOKMARKBRIDGE_HOME`, `BOOKMARKBRIDGE_SAFARI_BOOKMARKS`, and `BOOKMARKBRIDGE_SAFARI_APP` are all set does the app treat the app with the bundle ID in `BOOKMARKBRIDGE_SAFARI_APP` as Safari. The app then does not write to the `BOOKMARKBRIDGE_SAFARI_BOOKMARKS` file while that app is running, and writes once it notices that the app quit.
Writes to `~/Library/Safari/Bookmarks.plist` always check whether Safari is running, whatever the environment variables.

## Tests

Run the tests with the following commands from the repository root.
Running them locally requires Xcode and Node.js.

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

The shared scheme tests cover tree structure, duplicates, diffs, keeping observations after a failure, profile isolation, WAL, and denied Safari access.
They also use synthetic trees and temporary plists to check resuming after an interrupted sync, approving conflicts and deletions, and applying changes in both directions.
The Chrome apply tests build plans with the real code, save them to SQLite, and compare them after a restart.
An integration test launches the Native Host inside the app as a child process and checks that a length-prefixed message reaches the app through the UNIX socket.
The extension write tests, `chrome/tests/ChromeApplyTests.js`, substitute the Chrome API to check the write scope and protection rules.
The tests pass in their own Chrome folder and their own way to open Chrome, so they never open your Chrome or read its files.

## What CI checks

GitHub Actions (`.github/workflows/ci.yml`) checks the following on every push to main and every pull request.

- The shared scheme tests
- The signatures of the app and of the Native Host inside it
- That `LICENSE` and `THIRD_PARTY_NOTICES` are bundled in the app's `Contents/Resources/` (compared with `cmp`)
- The standalone build of the Safari Writer CLI
- The syntax and write behavior of the Chrome extension
- That no page hides content behind a `DisclosureGroup` or similar disclosure

The last item enforces the rule that details are always shown, or shown in a sheet opened by a button or on another page.
Opening and closing folders in the trees on the **Bookmarks** page is exempt, so the check searches `macos/App` for `DisclosureGroup`, `OutlineGroup(`, and `isExpanded:`, and requires zero matches other than `DisclosureGroup(isExpanded: $expanded)`.

```sh
test "$(grep -rnE 'DisclosureGroup|OutlineGroup\(|isExpanded:' macos/App | grep -vc 'DisclosureGroup(isExpanded: \$expanded)')" = 0
```

## Releases

A release is created when you push a tag of the form `vX.Y.Z` on a commit on main that passed CI.

```sh
git tag v0.8.0
git push origin v0.8.0
```

On a tag push, GitHub Actions (`.github/workflows/release.yml`) runs the following steps in order on the `macos-26` runner.

1. `scripts/package-release.sh` builds the app in the Release configuration with code for both Apple silicon and Intel, packs the app and the Chrome extension into `BookmarkBridge.zip`, and writes its SHA-256 to `BookmarkBridge.zip.sha256`.
2. `scripts/tests/InstallTests.sh` checks the zip by installing it with install.sh into a temporary home folder.
3. It creates the release with automatically generated release notes and attaches the two files.

If the part of the tag after `v` is not three integers from 0 to 65535 joined by dots, the workflow fails without building, and no release is created. It also rejects integers that start with 0, such as 01. This is the form Chrome accepts as an extension version.
The app is built with the runner's default Xcode. The Xcode version is not pinned, and the version used appears in the log of the build step.

After the release is created, a separate `homebrew` job updates the cask `Casks/bookmarkbridge.rb` in the tap `mjun0812/homebrew-tap` on the `ubuntu-latest` runner.
The job downloads the published `BookmarkBridge.zip.sha256`, rewrites the `version` and `sha256` lines of the cask to the tag's version and that SHA-256, and pushes a commit titled `chore: bump bookmarkbridge to <version>` to the tap's main.
If the cask is already at that version and SHA-256, it ends without pushing anything.
The push to the tap runs the tap's CI, which installs the new cask to check it.

To write to the tap, register a token that can write the contents of `mjun0812/homebrew-tap` as the secret `HOMEBREW_TAP_TOKEN` of the environment `homebrew-tap` in this repository.
The `homebrew` job has only this token and does not check out this repository.
It fails without pushing to the tap if the SHA-256 is not 64 hexadecimal characters, if the cask does not have exactly one `version` line and one `sha256` line, or if the download fails.
The release stays even if the job fails.
Fix the cause and run the job again with `gh run rerun <run ID> --failed`, or fix the cask in the tap by hand.

The versions of the app and the extension come from the tag. `package-release.sh` puts the version only into the build arguments and into the extension's `manifest.json` in the zip, and does not rewrite the repository's `chrome/extension/manifest.json` or the Xcode project.
So from the next release on, the `version` in the repository's manifest no longer matches the released version. This difference only shows in the version of an extension loaded for development.

The release notes group the pull requests since the previous release under the following headings by label (`.github/release.yml`).
For pull requests from branches in this repository, `.github/workflows/label-pr.yml` adds a label based on the type at the start of the title. It runs when you open, edit, or reopen a pull request or push to its branch.
Apply labels manually for pull requests from forks and runs triggered by Dependabot, which have read-only permissions.

| Pull request title type | Label           | Release notes heading |
| ----------------------- | --------------- | --------------------- |
| `feat`                  | `enhancement`   | New Features          |
| `fix`                   | `bug`           | Bug Fixes             |
| `docs`                  | `documentation` | Documentation         |
| Other types             | None            | Other Changes         |

Changing the title does not remove a label added earlier. If you change the type, fix the label by hand.

Before tagging, you can build the same zip locally and run the install.sh tests.
The tests run in a temporary home folder with `curl`, `pgrep`, `osascript`, `open`, and `sleep` substituted, so they do not touch your app or data.

```sh
scripts/package-release.sh 0.8.0
sh scripts/tests/InstallTests.sh .build/release
```

You can also test the cask update locally.
The test takes the script of the `homebrew` job from the workflow and runs it against a tap made in a temporary location with `curl` and `git clone` substituted.
It does not touch the network, your home folder, or your Git settings.

```sh
sh scripts/tests/HomebrewCaskTests.sh
```

If the workflow fails before creating the release, merge a commit that fixes the cause into main, delete the tag with `git push --delete origin v0.8.0` and `git tag -d v0.8.0`, and tag again.

## Testing with real browsers

Check the real Chrome connection and the app window by hand, using a test Chrome profile and Safari in an isolated environment.
Once sync starts, it covers all bookmarks in each browser, so do not test with the profile or Safari you use every day.
The app reads and writes the Safari bookmarks of the macOS user who is logged in, so test Safari with a dedicated macOS user.

### Verification records and design decisions

- [Testing Safari reads and Chrome Native Messaging](verification/browser-integration.md)
- [Comparing ways to write to Safari](verification/safari-writer-investigation.md)
- [Why BookmarkBridge writes directly to the plist](adr/safari-plist-writer.md)
- [Verifying plist writeback with Safari Writer](verification/safari-plist-writeback.md)

## Checking the app window with a verification instance

`scripts/verify-app.sh` lets you check the sync contents and conflicts in the app window without your real bookmarks.
The script starts a verification instance that reads the verification trees (`macos/Tests/Fixtures/verify-*`).
It requires Python 3, and each subcommand prints its result as one line of JSON, so you can check it with `jq`.

The verification instance does not touch your usual data or Chrome.

- It always replaces the storage with `/tmp/bookmarkbridge-verify`, and the Safari file with a copy of the baseline tree there
- It starts with `BOOKMARKBRIDGE_HOME` set, so it leaves the Chrome registration alone
- On start, it places a sample Chrome profile (`Chrome/Local State` and `Chrome/Default/Secure Preferences`). It sends the token the app wrote to `chrome-launch.json` through the Native Host inside the built app to finish pairing, so it never opens your Chrome
- It sends Chrome trees through the same Native Host, in the same messages the extension uses, and while running it sends the last tree again every 60 seconds
- It uses Calculator (`com.apple.calculator`) in place of Safari. Opening Calculator stands for Safari running and quitting it stands for Safari quitting, so you can check the screens that wait for Safari to quit. Your usual Safari being open does not stop the verification instance's writes

The verification instance cannot run alongside your usual BookmarkBridge.
`start` stops without changing anything while any BookmarkBridge process is running or while the previous `stop` has not finished.
Before verifying, quit your usual BookmarkBridge with **Quit** in its menu, and open it again afterward.
The Open at Login registration is shared with the verification instance, so do not switch **Open at Login** while verifying.

Verify in the following order. Neither browser's bookmarks are written while you follow it.

1. Start the verification instance. Its `observations` output shows 67 Safari items and 66 Chrome items.

   ```sh
   scripts/verify-app.sh start .build/DerivedData/Build/Products/Debug/BookmarkBridge.app
   ```

2. Choose **Open BookmarkBridge** from the warning icon in the menu bar. Click **Details…** under **Changes to Review** on the **Sync** page. Check the **Sync Scope** counts of 62 in scope, 0 excluded by rules, and 3 unmatched. Click **Show Items…** to review the three unmatched items. Click **Show Scope** to check the folder pairs. Return to **Sync** and click **Start Sync**. The **Automatic Sync** switch appears.
3. Run `scripts/verify-app.sh chrome macos/Tests/Fixtures/verify-chrome-baseline.json --poll`. The response's `syncPhase` becomes `synced`, and the first sync is complete.
4. Run `scripts/verify-app.sh safari macos/Tests/Fixtures/verify-safari-changed.plist` and `scripts/verify-app.sh chrome macos/Tests/Fixtures/verify-chrome-changed.json --poll`. **Needs Your Attention** shows one conflict of each of the six kinds.
5. Click **Choose…** in the conflicts line and choose **Use Chrome** for all six conflicts. Under **Changes to Review**, check that Safari has three deletions and Chrome has one. Select the checkbox in **Review Deletions (4)…**, click **Done**, then click **Approve and Sync**, and the status becomes **Syncing…**. The extension's check (`--poll`) moves an approved sync forward, so do not send with `--poll` after this.
6. The **History** page shows two sync rows: the approved sync that is waiting and the completed first sync.
7. Check that `safariSHA256` from `scripts/verify-app.sh status` matches the output of `safari` in step 4.
8. Stop with `scripts/verify-app.sh stop`. It removes the temporary location and the settings domain for that storage.

## Diagnostic logs

To view Apple Logger diagnostics during development, run the following command.

```sh
log stream --info --predicate 'subsystem == "com.mjun0812.BookmarkBridge"'
```

## Reporting bugs

Report bugs on [GitHub Issues](https://github.com/mjun0812/BookmarkBridge/issues).
Include the macOS, Safari, and Chrome versions, the steps to reproduce, what you expected, and what actually happened.
If you attach a database, backup, or screenshot that would contain bookmark titles or URLs, reproduce the problem with synthetic data you can share.

## Updating documentation

`README_ja.md` and the `*_ja.md` files under `docs/` are the source for the documentation.
Edit the Japanese version first, and update the matching English `README.md` or document under `docs/` in the same change.
The English version is a translation of the Japanese one, with headings, paragraphs, lists, and tables matching one to one.
When changing text in the app or the Chrome extension, update both the English and Japanese strings.

### Preview the documentation site

Rspress builds both languages of the GitHub Pages site from Markdown in `docs/`. The site links directly to the verification records in `docs/verification/` and design decisions in `docs/adr/` on GitHub.

Write each user-facing page as a matching pair of `*_ja.md` and `*.md` files. The first heading supplies the page title. Add new pages to the appropriate group in `website/rspress.config.ts` in reading order. Use relative links to other documents so they also work on GitHub.

With Node.js 24 and npm, run these commands from the repository root.

```sh
cd website
npm ci
npm run build
npm run preview
```

On the preview server, open `/BookmarkBridge/` for English or `/BookmarkBridge/ja/` for Japanese. Each language has an `llms.txt` index linking to the individual Markdown pages and an `llms-full.txt` containing the full text. Rebuild after changing the sources or site configuration. GitHub Actions checks the build and output on pull requests and publishes the site after changes reach main.
