# <img src="website/docs/public/bookmark.svg" alt="App icon" width="40" height="40" align="top" hspace="6">BookmarkBridge

[日本語](README_ja.md) · [Documentation](https://mjunya.com/BookmarkBridge/) · [llms.txt](https://mjunya.com/BookmarkBridge/llms.txt)

BookmarkBridge is a macOS menu bar app that keeps your Safari and Chrome bookmarks in sync in both directions.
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

[Inspect the script or install a specific version](docs/start.md#install-script-options)

## Getting started

1. [Grant access to Safari bookmarks](docs/start.md#allow-access-to-safari-bookmarks). Open the app and turn on Full Disk Access for BookmarkBridge.
2. [Connect Chrome](docs/guide/chrome.md). Load the `ChromeExtension` folder at `chrome://extensions` in the profile you want to sync.
3. [Review the first sync](docs/guide/first-sync.md). Check the changes planned for both browsers. Sync writes nothing until you click **Start Sync**.

## Basic use

Click the bookmarks icon in the menu bar to check sync status. If you see a warning sign, click the first line of the menu to see what needs attention.

The window switches between these five pages in the sidebar.

| Page       | Purpose                                                                                                    |
| ---------- | ---------------------------------------------------------------------------------------------------------- |
| Sync       | The current status, the read status of both browsers, changes to review and sync scope, starting and approving syncs, and pausing |
| Sync Scope | The folder pairs that sync and their counts, and the list of exclusion rules where you add more            |
| Bookmarks  | Both browsers' trees. **Differences Only** narrows them to the items that differ. Right-click to delete or leave out items, and drag to move them |
| History    | Sync log, browser changes, backups and recovery instructions                                               |
| Settings   | Appearance, the Chrome connection (to choose another profile), and **Open at Login**                       |

[User guide](docs/guide.md) · [Troubleshoot sync](docs/guide/troubleshooting.md) · [Save a backup](docs/guide/backups.md) · [Restore a backup](docs/guide/restore.md)

## Updating

See [Update and uninstall](docs/guide/update.md) for your installation method. After an update, grant Full Disk Access again and reload the Chrome extension.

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
