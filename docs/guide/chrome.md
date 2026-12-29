# Connect Chrome

[日本語](chrome_ja.md)

BookmarkBridge syncs one Chrome profile at a time.
Complete [Allow Safari access](../start.md#allow-safari-access) before starting these steps.

## Load the extension

Turn on Developer mode at `chrome://extensions` in Chrome and load the extension folder.

![Turning on Developer mode and loading ChromeExtension on chrome://extensions](../assets/chrome-extensions.svg)

1. Open the Chrome profile you want to sync and navigate to `chrome://extensions`.
2. Turn on **Developer mode**.
3. Click **Load unpacked** and choose the folder for your installation method.

| Installation method | Folder to load |
| --- | --- |
| Homebrew | Run `brew --prefix` in Terminal, then open `share` → `bookmarkbridge` → `ChromeExtension` |
| Install script | From your home folder, open `Applications` → `BookmarkBridge` → `ChromeExtension` |
| Built from source | `chrome/extension/` in the repository |

If BookmarkBridge displays the `ChromeExtension` folder in its setup guide, you can also drag that folder directly onto the Chrome extensions page. Click **Open Chrome and Guide** to copy `chrome://extensions`, bring Chrome to the front, and show a floating callout for each step; the guide closes automatically once the extension is detected.

## Verify the connection

Open **BookmarkBridge** from the menu bar and go to **Sync**.
If only one profile has the extension loaded, BookmarkBridge connects automatically. A Chrome tab opens briefly and closes during connection.

If more than one profile has the extension loaded, click **Sync This Profile** next to the profile you want under **Needs Your Attention**.
When **Sync** shows checkmarks and item counts for both Safari and Chrome, continue to [First sync](first-sync.md).

If Chrome does not connect, see [Chrome does not connect](troubleshooting.md#chrome-does-not-connect). For registration and communication details, see [Chrome connection and data storage](connection.md).

## Change the synced profile

When two or more profiles have the extension loaded, click **Sync This Profile** next to the profile you want under **Needs Your Attention** on **Sync** or under **Chrome Connection** on **Settings**.

The list shows the profile names configured in Chrome. If two profiles share the same name, BookmarkBridge appends the directory name to distinguish them.
Switching to another profile after connecting opens a confirmation dialog. BookmarkBridge starts a new first sync for that profile and does not carry over exclusion rules.
You cannot switch profiles while an approved sync is waiting or while a sync is running.

## When the connected profile is closed

The Chrome extension only runs while its profile is open in Chrome.
If another profile contacts the app while the synced profile is silent, or if the chosen profile was removed from Chrome, **Needs Your Attention** shows **No response from the synced profile’s extension**.

BookmarkBridge does not switch to another profile automatically and does not change the menu bar icon. Opening the synced profile in Chrome clears the notice.

## After reinstalling the extension

If BookmarkBridge launches while the extension is missing from all Chrome profiles, it shows a warning in the menu bar and automatically opens **Sync** to guide you through reinstalling the extension.

If you reinstall the extension or recreate the Chrome profile, click **Reconnect** under **Needs Your Attention** or under **Chrome Connection** on **Settings**.
If it reconnects to the same extension installation, sync continues as before. If it connects to a new installation, BookmarkBridge starts a new first sync with no exclusion rules.
**Chrome Connection** shows which result occurred in a single line.
