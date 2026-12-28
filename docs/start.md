# Install

[日本語](start_ja.md)

BookmarkBridge requires macOS 14 or later and Google Chrome 134 or later.
If you have already installed the app, jump to [Allow Safari access](#allow-safari-access), [Connect Chrome](guide/chrome.md), or [Update and uninstall](guide/update.md).

## Install with Homebrew

Run the following command in Terminal.

```sh
brew install --cask mjun0812/tap/bookmarkbridge
```

Open **Applications** in Finder and launch `BookmarkBridge.app`.

## Install with the install script

If you do not use Homebrew, run the following command in Terminal.

```sh
curl -fsSL https://raw.githubusercontent.com/mjun0812/BookmarkBridge/main/scripts/install.sh | sh
```

The script installs the app and Chrome extension into `~/Applications/BookmarkBridge/` and opens the app.
To review the script before running it or install a specific version, see [Install script options](#install-script-options).

## Allow Safari access

Grant BookmarkBridge Full Disk Access so it can read Safari bookmarks.
If the Safari item count already appears, continue to [Connect Chrome](guide/chrome.md).

The following diagram shows how to turn on BookmarkBridge under Full Disk Access in System Settings.

![Enabling BookmarkBridge under Full Disk Access in System Settings](assets/full-disk-access.svg)

1. Click **Open Full Disk Access Settings** in the BookmarkBridge prompt.
2. Turn on **BookmarkBridge** in the list.
   If it is not listed, click **+** and add the `BookmarkBridge.app` you launched. If you are not sure where the app is located, click **Copy App Path** in the prompt, click **+**, press Command-Shift-G, and paste the path. You can also click **Show in Finder** to locate it.
3. Return to BookmarkBridge. When the prompt closes automatically, open **BookmarkBridge** from the menu bar and check the Safari read status on **Sync**.

If the prompt does not close after granting access, click **Relaunch BookmarkBridge**.
If Safari cannot be read after updating the app, [grant Full Disk Access again](guide/update.md#re-grant-access-and-reload-the-extension).

Once Safari is readable, continue to [Connect Chrome](guide/chrome.md).

## Install script options

To install a specific version, set `BOOKMARKBRIDGE_VERSION` to the release tag.

```sh
curl -fsSL https://raw.githubusercontent.com/mjun0812/BookmarkBridge/main/scripts/install.sh | BOOKMARKBRIDGE_VERSION=v0.9.0 sh
```

To inspect the script before running it, download it to a file, review it, and run `sh`.

```sh
curl -fsSL -o install.sh https://raw.githubusercontent.com/mjun0812/BookmarkBridge/main/scripts/install.sh
sh install.sh
```
