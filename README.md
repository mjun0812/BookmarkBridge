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
- Xcode to build (tested with 27.2). The first build needs an internet connection so Swift Package Manager can fetch GRDB 6.29.3
- Google Chrome 134 or later, standard channel. Other channels and browsers, such as Beta, Canary, or Chromium, are not supported

## Installation

There is no prebuilt release, so build the app from source.
Chrome loads the extension from this repository's `ChromeExtension/` folder, so keep the repository somewhere it will stay.

```sh
git clone https://github.com/mjun0812/BookmarkBridge.git
cd BookmarkBridge
xcodebuild -project BookmarkBridge.xcodeproj -scheme BookmarkBridge \
  -configuration Debug -destination 'platform=macOS' \
  -derivedDataPath .build/DerivedData -onlyUsePackageVersionsFromResolvedFile build
```

Copy the built app under `~/Applications` or `/Applications` before you open it.
The app registers its bundled Native Host with Chrome only when you open it from one of these locations.
Quit BookmarkBridge if it is running, then run the following from the repository root to place it in `~/Applications/BookmarkBridge/`.

```sh
products="$PWD/.build/DerivedData/Build/Products/Debug"
install_dir="$HOME/Applications/BookmarkBridge"
mkdir -p "$install_dir"
ditto "$products/BookmarkBridge.app" "$install_dir/BookmarkBridge.app"
```

The app runs without App Sandbox and is built with ad hoc signing for local development.
You can also build it by opening `BookmarkBridge.xcodeproj` in Xcode and running the shared `BookmarkBridge` scheme. The commands above, however, assume the `xcodebuild` output directory.

## Getting started

Setup grants access to read Safari, connects the Chrome extension, and has you review the first sync.

1. **Grant Full Disk Access.** Open the installed `BookmarkBridge.app` without arguments. If it cannot read Safari, the Full Disk Access guide window opens. Click **Open Full Disk Access Settings** and turn on `BookmarkBridge` in the list. If it is not in the list, click the add button (+) and add the `BookmarkBridge.app` that **Show in Finder** reveals. Once access is confirmed, the guide window closes on its own. If nothing changes, click **Restart BookmarkBridge**.
2. **Load the Chrome extension.** In the Chrome profile you want to sync, open `chrome://extensions` and turn on **Developer mode**. Click **Load unpacked** and select the repository's `ChromeExtension/` folder. You do not need the Chrome Web Store.
3. **Connect the profile.** Choose **Open BookmarkBridge** from the book icon in the menu bar. Within seconds, the app finds the profiles that have the extension. If only one does, the app opens a tab in that profile, connects on its own, and closes the tab. If two or more do, click **Sync with This Profile** for the profile you want in the list under **Needs Your Attention** on the **Sync** page. You are connected when the top of the **Sync** page shows a check mark and an item count for both browsers.
4. **Start the first sync.** Once both browsers are read, **Needs Your Attention** shows **Review the first sync**. Use **Show Contents…** to review the changes to Safari and to Chrome, then click **Start Sync**. Nothing is written to either browser until you do. To leave a folder out of sync, first right-click it on the **Bookmarks** page and choose **Don’t Sync**.

If you are signed in to a Google Account in Chrome without Chrome sync, read [Bookmarks saved to your Google Account](docs/guide.md#bookmarks-saved-to-your-google-account) before the first sync.
If the app does not connect, follow the steps in [If Chrome does not connect](docs/guide.md#if-chrome-does-not-connect).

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
4. Delete the app you placed under `Applications`. If you granted Full Disk Access, remove BookmarkBridge from it in System Settings.

To remove the sync records and backups too, export any backups you need, then delete `~/Library/Application Support/BookmarkBridge/`.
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

See [Development and testing](docs/development.md) for the environment variables for testing, what CI checks, how to check the app window without your real bookmarks, and how to report bugs.

## License

BookmarkBridge is distributed under the [MIT License](LICENSE).
See [THIRD_PARTY_NOTICES](THIRD_PARTY_NOTICES) for the licenses of dependencies.
Both files are bundled in the app's `Contents/Resources/`.
