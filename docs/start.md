# Installation

[日本語](start_ja.md)

To sync Safari and Chrome bookmarks on your Mac, use macOS 14 or later and the stable release of Google Chrome 134 or later. Chrome Beta, Canary and Chromium are not supported.

If the app is already installed, [grant Safari access](#allow-access-to-safari-bookmarks), [connect Chrome](guide/chrome.md) or [update the app](guide/update.md).

The app is not notarized by Apple. Use Homebrew or the install script instead of opening a release zip downloaded in a browser.

## With Homebrew

Run this command in Terminal.

```sh
brew install --cask mjun0812/tap/bookmarkbridge
```

Open **Applications** in Finder and launch `BookmarkBridge.app`.

## Without Homebrew

Run the following command in Terminal. You can also [inspect the script or specify a version](#install-script-options).

```sh
curl -fsSL https://raw.githubusercontent.com/mjun0812/BookmarkBridge/main/scripts/install.sh | sh
```

The script installs the app and extension in `~/Applications/BookmarkBridge/` and opens the app.

## Allow access to Safari bookmarks

BookmarkBridge needs Full Disk Access to read Safari bookmarks. If you already see a Safari item count, go to [Connect Chrome](guide/chrome.md).

1. In the BookmarkBridge access guide, click **Open Full Disk Access Settings**.
2. Turn on **BookmarkBridge**. If it is missing from the list, click **+** and add the copy of `BookmarkBridge.app` you launched.
3. Return to BookmarkBridge. Once the guide closes, choose **Open BookmarkBridge** in the menu bar and check the Safari read on **Sync**.

**If you cannot find the app**, click **Show in Finder** in the v0.8.0 guide. If the guide offers **Copy App Path**, copy it, click **+**, press Command-Shift-G and paste the path.

If the guide stays open, click **Restart BookmarkBridge**. If access stopped working after an update, [grant access again](guide/update.md).

Next, [load the Chrome extension and choose a profile](guide/chrome.md).

## Install script options

To pick a version, set `BOOKMARKBRIDGE_VERSION` to the release tag.

```sh
curl -fsSL https://raw.githubusercontent.com/mjun0812/BookmarkBridge/main/scripts/install.sh | BOOKMARKBRIDGE_VERSION=v0.8.0 sh
```

To read the script before running it, download it to a file, read it, and run it with `sh`.

```sh
curl -fsSL -o install.sh https://raw.githubusercontent.com/mjun0812/BookmarkBridge/main/scripts/install.sh
sh install.sh
```
