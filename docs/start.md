# Install and setup

[日本語](start_ja.md)

BookmarkBridge requires macOS 14 or later and Google Chrome 134 or later.
After installing the app, grant Safari access and connect the Chrome extension to proceed to your first sync.
If you have already installed the app, jump to [Allow Safari access](#allow-safari-access), [Load the Chrome extension](#load-the-chrome-extension), or [Update and uninstall](guide/update.md).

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
If the Safari item count already appears, continue to [Load the Chrome extension](#load-the-chrome-extension).

The following diagram shows how to turn on BookmarkBridge under Full Disk Access in System Settings.

![Enabling BookmarkBridge under Full Disk Access in System Settings](assets/full-disk-access.svg)

1. Click **Open Full Disk Access Settings** in the BookmarkBridge prompt.
2. Turn on **BookmarkBridge** in the list.
   If it is not listed, click **+** and add the `BookmarkBridge.app` you launched. If you are not sure where the app is located, click **Copy App Path** in the prompt, click **+**, press Command-Shift-G, and paste the path. You can also click **Show in Finder** to locate it.
3. Return to BookmarkBridge. Once access is confirmed, the prompt closes and **Sync** opens automatically so you can check the Safari read status.

If the prompt does not close after granting access, click **Restart BookmarkBridge**.
If Safari cannot be read after updating the app, [grant Full Disk Access again](guide/update.md#re-grant-access-and-reload-the-extension).

## Load the Chrome extension

BookmarkBridge syncs one Chrome profile at a time.
Turn on Developer mode at `chrome://extensions` in Chrome and load the extension folder.

![Turning on Developer mode and loading ChromeExtension on chrome://extensions](assets/chrome-extensions.svg)

1. Open the Chrome profile you want to sync and navigate to `chrome://extensions`.
2. Turn on **Developer mode**.
3. Click **Load unpacked** and choose the folder for your installation method.

| Installation method | Folder to load |
| --- | --- |
| Homebrew | Run `brew --prefix` in Terminal, then open `share` → `bookmarkbridge` → `ChromeExtension` |
| Install script | From your home folder, open `Applications` → `BookmarkBridge` → `ChromeExtension` |
| Built from source | `chrome/extension/` in the repository |

If BookmarkBridge displays the `ChromeExtension` folder in its setup guide, you can also drag that folder directly onto the Chrome extensions page. Click **Open Chrome and Guide** to copy `chrome://extensions`, bring Chrome to the front, and show a floating callout for each step; the guide closes automatically once the extension is detected.

## Verify the Chrome connection

If **Sync** is not already open, open **BookmarkBridge** from the menu bar.
If only one profile has the extension loaded, BookmarkBridge connects automatically. A Chrome tab opens briefly and closes during connection.

If more than one profile has the extension loaded, click **Sync with This Profile** next to the profile you want under **Needs Your Attention**.
When **Sync** shows checkmarks and item counts for both Safari and Chrome, continue to [First sync](guide/first-sync.md).

If Chrome does not connect, see [Chrome does not connect](guide/troubleshooting.md#chrome-does-not-connect). For switching profiles, reconnecting, or registration and communication details, see [Chrome connection and data storage](guide/connection.md).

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
