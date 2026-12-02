# BookmarkBridge

[日本語](README_ja.md)

BookmarkBridge is a macOS menu bar app that keeps all of your Safari and Chrome bookmarks in sync in both directions.
When you add, update, move, reorder, or delete a folder or bookmark in one browser, it carries the change to the other.
It talks to Chrome through a bundled extension and Native Messaging, and does all comparison, backups, and syncing on your Mac.

## Features

- Syncs Safari Favorites with the Chrome bookmarks bar, and the Safari Bookmarks Menu with Chrome Other bookmarks, including every folder below them
- Writes nothing for the first sync, conflicts, deletions, or large changes until you review and approve them
- Saves a full copy of both browsers before writing, which you can export as HTML and restore with the browser's standard import
- Lets you leave items out of sync with folder, URL, and domain exclusion rules
- Shows both browsers' trees side by side, can narrow them to the items that differ, and lets you delete and move items
- If a sync stops partway, reads both browsers again and checks them against the saved sync record before continuing
- Available in English and Japanese. The app follows the app language in macOS, and the extension follows the Chrome display language

## Requirements

- macOS 14 or later. Tested on macOS 27.2.1 on Apple Silicon
- Google Chrome 134 or later, standard channel. Other channels and browsers, such as Beta, Canary, or Chromium, are not supported

## Installation

Run the following command in Terminal to install the latest version with Homebrew.

```sh
brew install --cask mjun0812/tap/bookmarkbridge
```

Homebrew taps `mjun0812/tap`, downloads a zip with the app and the Chrome extension from the GitHub releases, and checks its SHA-256.
It places the app in `/Applications/BookmarkBridge.app` and the extension in `$(brew --prefix)/share/bookmarkbridge/ChromeExtension`.
On Apple Silicon, the extension is in `/opt/homebrew/share/bookmarkbridge/ChromeExtension`.
Homebrew does not open the app.

The app is ad-hoc signed and is not notarized by Apple.
Gatekeeper blocks the app if you download the release zip in a browser and open it, so install it with Homebrew or with install.sh below.
Homebrew adds the quarantine attribute `com.apple.quarantine` to the files it downloads, so the cask removes it from the installed app and signs the app again with an ad-hoc signature on your Mac.
The app does not use App Sandbox.
See [Development and testing](docs/development.md#building-from-source) to build the app from source.

### Without Homebrew

If you do not use Homebrew, run the following command in Terminal to install the latest version.

```sh
curl -fsSL https://raw.githubusercontent.com/mjun0812/BookmarkBridge/main/scripts/install.sh | sh
```

The command downloads a zip with the app and the Chrome extension from the GitHub releases and checks its SHA-256.
It quits BookmarkBridge if it is running, places the app in `~/Applications/BookmarkBridge/BookmarkBridge.app` and the extension in `~/Applications/BookmarkBridge/ChromeExtension/`, and opens the app.
install.sh also signs the extracted app again with an ad-hoc signature on your Mac.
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

1. **Grant Full Disk Access.** If you installed with Homebrew, open `/Applications/BookmarkBridge.app`. If you installed with install.sh, install.sh opens the app. If it cannot read Safari, the Full Disk Access guide window opens. Click **Open Full Disk Access Settings** and turn on `BookmarkBridge` in the list. If it is not in the list, click the add button (+) and add the `BookmarkBridge.app` that **Show in Finder** reveals. Once access is confirmed, the guide window closes on its own. If nothing changes, click **Restart BookmarkBridge**.
2. **Load the Chrome extension.** In the Chrome profile you want to sync, open `chrome://extensions` and turn on **Developer mode**. Click **Load unpacked** and select the extension folder. The extension installed with Homebrew is in a folder that Finder hides, so in the folder selection window press Command-Shift-G to open **Go to Folder**, enter `/opt/homebrew/share/bookmarkbridge/ChromeExtension`, and select it. On a Mac with an Intel processor, enter the path of `share/bookmarkbridge/ChromeExtension` under the location that `brew --prefix` shows. If you installed with install.sh, select `~/Applications/BookmarkBridge/ChromeExtension/`. You do not need the Chrome Web Store.
3. **Connect the profile.** Choose **Open BookmarkBridge** from the book icon in the menu bar. Within seconds, the app finds the profiles that have the extension. If only one does, the app opens a tab in that profile, connects on its own, and closes the tab. If two or more do, click **Sync with This Profile** for the profile you want in the list under **Needs Your Attention** on the **Sync** page. You are connected when the top of the **Sync** page shows a check mark and an item count for both browsers.
4. **Start the first sync.** Once both browsers are read, **Needs Your Attention** shows **Review the first sync**. Use **Show Contents…** to review the changes to Safari and to Chrome, then click **Start Sync**. Nothing is written to either browser until you do. To leave a folder out of sync, first right-click it on the **Bookmarks** page and choose **Don’t Sync**.

If you are signed in to a Google Account in Chrome without Chrome sync, read [Bookmarks saved to your Google Account](docs/guide.md#bookmarks-saved-to-your-google-account) before the first sync.
If the app does not connect, follow the steps in [If Chrome does not connect](docs/guide.md#if-chrome-does-not-connect).

## Updating

If you installed with Homebrew, update with `brew upgrade`.
Homebrew quits BookmarkBridge if it is running, replaces the app and the extension with the new version, and opens the app again.
If you installed with install.sh, run the same command as for installation again.
With either method, the app's data and settings stay as they are.
After every update, do the following two things.

1. **Grant Full Disk Access again.** macOS treats each build of an ad-hoc signed app as a different app, so the access you granted to the previous version does not carry over to the new one. When the Full Disk Access guide window opens, click **Open Full Disk Access Settings**, then turn `BookmarkBridge` in the list off and on again. If the guide window still does not close, remove it from the list with the remove button (−), and add the app again with the add button (+). The app is in `/Applications/BookmarkBridge.app` if you installed with Homebrew, and in `~/Applications/BookmarkBridge/BookmarkBridge.app` if you installed with install.sh.
2. **Reload the Chrome extension.** On `chrome://extensions` in the synced profile, click the reload button of the BookmarkBridge extension. The extension ID stays the same, so you do not need to load it again.

## Basic use

The app lives in the menu bar and normally shows the sync status in one line.
The menu has the status line and **Open BookmarkBridge**, **Sync Now**, **Pause Sync**, and **Quit**.
While sync is paused, **Pause Sync** becomes **Resume Sync**.
When something needs you, the menu bar icon changes from a book to a warning sign, and clicking the status line opens the **Sync** page.

The window switches between these five pages in the sidebar.

| Page       | Purpose                                                                                                    |
| ---------- | ---------------------------------------------------------------------------------------------------------- |
| Sync       | The current status, the read status of both browsers, **Needs Your Attention**, starting and approving syncs, and pausing |
| Sync Scope | The folder pairs that sync and their counts, and the list of exclusion rules where you add more            |
| Bookmarks  | Both browsers' trees. **Show Differences Only** narrows them to the items that differ. Right-click to delete or leave out items, and drag to move them |
| History    | **Sync Log** for the record of syncs and events, and **Browser Changes** for what changed between reads    |
| Settings   | The Chrome connection (to choose another profile) and **Open at Login**                                    |

The [user guide](docs/guide.md) explains each page and the sync rules in detail.

## Things to know

**Writing to Safari waits for Safari to quit.** The app never changes the Safari file while Safari is running. When the status line reads **Will write to Safari when you quit it**, quitting Safari writes the changes at once, and the changes to Chrome follow.

**Some changes need your approval.** After the first sync, small changes with no deletions or conflicts apply automatically. Conflicts, deletions, and large changes are not written until you review them in **Needs Your Attention** and click **Approve and Sync**.

**The app backs up before writing.** It keeps full copies of both browsers, up to the last 30 versions and 100 MiB in total. You can export one as HTML from a sync row on the **History** page and restore it with the browser's standard import. See [Recovering from a backup](docs/guide.md#recovering-from-a-backup) for the steps.

## Data and uninstalling

The app keeps its data in `~/Library/Application Support/BookmarkBridge/`.
This includes `observations.sqlite`, the SQLite database with sync records and backups; `Acquisition Backups/`, with backups taken before a read; and `Safari Backups/`, with the Safari plist as it was before each write. All of them contain bookmark titles and URLs.
Each time the app starts from under `Applications`, it places the Chrome registration `~/Library/Application Support/Google/Chrome/NativeMessagingHosts/com.mjun0812.bookmarkbridge.json`.

To uninstall, follow these steps in order.

1. Turn off **Open at Login** on the **Settings** page and quit BookmarkBridge.
2. Remove the BookmarkBridge extension on `chrome://extensions` in Chrome.
3. Delete the Chrome registration `~/Library/Application Support/Google/Chrome/NativeMessagingHosts/com.mjun0812.bookmarkbridge.json`.
4. Remove the app and the extension. If you installed with Homebrew, run `brew uninstall --cask mjun0812/tap/bookmarkbridge`. If you installed with install.sh, delete `~/Applications/BookmarkBridge/`. If you granted Full Disk Access, remove BookmarkBridge from it in System Settings.

To remove the sync records and backups too, export any backups you need, then delete `~/Library/Application Support/BookmarkBridge/`.
If you installed with Homebrew, you can instead run `brew uninstall --cask --zap mjun0812/tap/bookmarkbridge` in step 4.
This command moves this folder, the Chrome registration, and the app's settings to the Trash together with the app and the extension.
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
Both files are bundled in the app's `Contents/Resources/`.
