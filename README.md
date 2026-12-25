# BookmarkBridge

[日本語](README_ja.md) · [Documentation](https://mjunya.com/BookmarkBridge/) · [llms.txt](https://mjunya.com/BookmarkBridge/llms.txt)

BookmarkBridge is a macOS menu bar app that keeps all of your Safari and Chrome bookmarks in sync in both directions.
When you add, update, move, reorder, or delete a folder or bookmark in one browser, it carries the change to the other.
It does all comparison, backups, and syncing on your Mac.

## Features

- Syncs Safari Favorites with the Chrome bookmarks bar, and the Safari Bookmarks Menu with Chrome Other bookmarks, including every folder below them
- Writes nothing for the first sync, conflicts, deletions, or large changes until you review and approve them
- Saves a full copy of both browsers before writing, which you can export as HTML and restore with the browser's standard import
- Lets you leave items out of sync with folder, URL, and domain exclusion rules
- Shows both browsers' trees side by side, can narrow them to the items that differ, and lets you delete and move items
- Available in English and Japanese. The app follows the app language in macOS, and the extension follows the Chrome display language

## Requirements

- macOS 14 or later. Tested on macOS 27.2.1 on Apple Silicon
- Google Chrome 134 or later, standard channel. Other channels and browsers, such as Beta, Canary, or Chromium, are not supported

## Installation

Run the following command in Terminal to install the latest version with Homebrew.

```sh
brew install --cask mjun0812/tap/bookmarkbridge
```

The app is not notarized by Apple, so install it with Homebrew or with install.sh below instead of downloading the release zip in a browser and opening it.
See [Development and testing](docs/development.md#building-from-source) to build the app from source.

### Without Homebrew

If you do not use Homebrew, run the following command in Terminal to install the latest version.

```sh
curl -fsSL https://raw.githubusercontent.com/mjun0812/BookmarkBridge/main/scripts/install.sh | sh
```

To pick a version, set `BOOKMARKBRIDGE_VERSION` to the release tag.

```sh
curl -fsSL https://raw.githubusercontent.com/mjun0812/BookmarkBridge/main/scripts/install.sh | BOOKMARKBRIDGE_VERSION=v0.8.0 sh
```

To read the script before running it, download it to a file, read it, and run it with `sh`.

```sh
curl -fsSL -o install.sh https://raw.githubusercontent.com/mjun0812/BookmarkBridge/main/scripts/install.sh
sh install.sh
```

## Getting started

Setup grants access to read Safari, connects the Chrome extension, and has you review the first sync.

1. **Grant Full Disk Access.** If you installed with Homebrew, open `/Applications/BookmarkBridge.app`. If you installed with install.sh, install.sh opens the app. If it cannot read Safari, the Full Disk Access guide window opens. Click **Open Full Disk Access Settings** and turn on `BookmarkBridge` in the list. If it is missing, click **Copy App Path** in the guide. Click the add button (+) in System Settings, press Command-Shift-G and paste the path to select this app. Once access is confirmed, the guide window closes on its own. If nothing changes, click **Restart BookmarkBridge**.
2. **Load the Chrome extension.** Copy `chrome://extensions` from **Sync** or **Settings** in BookmarkBridge. Open it in the Chrome profile you want to sync and enable **Developer mode**. Drag the **ChromeExtension** folder from BookmarkBridge onto the Extensions page. If no folder appears, click **Load unpacked**. For Homebrew, select `share/bookmarkbridge/ChromeExtension` under the directory printed by `brew --prefix`. For install.sh, select `~/Applications/BookmarkBridge/ChromeExtension/`.
3. **Connect the profile.** Choose **Open BookmarkBridge** from the book or warning icon in the menu bar. Within seconds, the app finds the profiles that have the extension. If only one does, the app opens a tab in that profile, connects on its own, and closes the tab. If two or more do, click **Sync with This Profile** for the profile you want in the list under **Needs Your Attention** on the **Sync** page. You are connected when the bottom of the **Sync** page shows a check mark and an item count for both browsers.
4. **Start the first sync.** Once both browsers are read, the **Sync** page shows **Changes to Review**. Click **Save a Copy…** if you want to keep a separate copy of both browsers’ bookmarks before syncing. Use **Show Contents…** to review the changes to Safari and to Chrome, then click **Start Sync**. Nothing is written to either browser until you do. To leave a folder out of sync, first right-click it on the **Bookmarks** page and choose **Don’t Sync**.

If you are signed in to a Google Account in Chrome without Chrome sync, read [Bookmarks saved to your Google Account](docs/guide.md#bookmarks-saved-to-your-google-account) before the first sync.
If the app does not connect, follow the steps in [If Chrome does not connect](docs/guide.md#if-chrome-does-not-connect).

## Updating

Update with `brew upgrade` if you installed with Homebrew, or with the same command as for installation if you installed with install.sh.
The app's data and settings stay as they are.
After every update, do the following two things.

1. **Grant Full Disk Access again.** In the guide, click **Open Full Disk Access Settings**, then turn `BookmarkBridge` off and on again. If access still fails, remove the old entry with − and use **Copy App Path** to add the app again as in the initial setup. BookmarkBridge checks access as soon as you return to it.
2. **Reload the Chrome extension.** On `chrome://extensions` in the synced profile, click the reload button of the BookmarkBridge extension.

## Basic use

The app lives in the menu bar and normally shows the sync status in one line.
The menu has the status line and **Open BookmarkBridge**, **Sync Now**, **Pause Sync**, and **Quit**. **Quit Safari…** appears when a write is waiting for Safari to quit.
While sync is paused, **Pause Sync** becomes **Resume Sync**.
When something needs you, the menu bar icon changes from a book to a warning sign, and clicking the status line opens the **Sync** page.

The window switches between these five pages in the sidebar.

| Page       | Purpose                                                                                                    |
| ---------- | ---------------------------------------------------------------------------------------------------------- |
| Sync       | The current status, the read status of both browsers, changes to review and sync scope, starting and approving syncs, and pausing |
| Sync Scope | The folder pairs that sync and their counts, and the list of exclusion rules where you add more            |
| Bookmarks  | Both browsers' trees. **Show Differences Only** narrows them to the items that differ. Right-click to delete or leave out items, and drag to move them |
| History    | Sync log, browser changes, backups and recovery instructions                                               |
| Settings   | The Chrome connection (to choose another profile) and **Open at Login**                                    |

The [user guide](docs/guide.md) explains each page and the sync rules in detail.

## How sync behaves

**Writing to Safari waits for Safari to quit.** To apply a pending change, save your work in Safari, then choose **Quit Safari…** from the menu or the **Sync** page and confirm. You can also leave Safari open until you next quit it yourself.

**Some changes need your approval.** After the first sync, small changes with no deletions or conflicts apply automatically. Conflicts, deletions, and large changes are not written until you review them on the **Sync** page and click **Approve and Sync**.

**The app backs up before syncing.** Open **History** and choose **Backups** to export a pre-sync backup by date or use **Save a Copy…** to save the latest reads. Use the browser’s built-in import to recover bookmarks. See [Recovering from a backup](docs/guide.md#recovering-from-a-backup) for the steps.

## Uninstalling

1. Turn off **Open at Login** on the **Settings** page and quit BookmarkBridge.
2. Remove the BookmarkBridge extension on `chrome://extensions` in Chrome.
3. If you installed with Homebrew, run `brew uninstall --cask --zap mjun0812/tap/bookmarkbridge`. Besides the app and the extension, this removes the sync records and backups, so export any backups you need first. If you installed with install.sh, delete `~/Applications/BookmarkBridge/` and remove the files listed in [Data storage](docs/guide.md#data-storage).
4. Remove BookmarkBridge from Full Disk Access in System Settings.

Bookmarks the app has synced stay in your browsers.

## Development

To run the tests and verify the signature, run the following from the repository root.
The Chrome extension tests need Node.js.

```sh
xcodebuild -project BookmarkBridge.xcodeproj -scheme BookmarkBridge \
  -configuration Debug -destination 'platform=macOS' \
  -derivedDataPath .build/DerivedData -onlyUsePackageVersionsFromResolvedFile test
codesign --verify --strict .build/DerivedData/Build/Products/Debug/BookmarkBridge.app
scripts/check-safari.sh
node Tests/ChromeApplyTests.js
```

See [Development and testing](docs/development.md) for building from source, the environment variables for testing, what CI checks, how to make a release, how to check the app window without your real bookmarks, and how to report bugs.

## License

BookmarkBridge is distributed under the [MIT License](LICENSE).
See [THIRD_PARTY_NOTICES](THIRD_PARTY_NOTICES) for the licenses of dependencies.
