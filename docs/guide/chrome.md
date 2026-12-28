# Connect Chrome

[日本語](chrome_ja.md)

BookmarkBridge syncs one Chrome profile at a time. First [grant access to Safari](../start.md#allow-access-to-safari-bookmarks).

## Load the extension

1. Open Chrome in the profile you want to use and paste `chrome://extensions` in the address bar.
2. Turn on **Developer mode**.
3. Click **Load unpacked** and select the folder for your installation method.

- **Homebrew** — Run `brew --prefix` in Terminal. Starting in the directory it prints, open `share` → `bookmarkbridge` → `ChromeExtension`.
- **install.sh** — Starting in your home folder, open `Applications` → `BookmarkBridge` → `ChromeExtension`.
- **Source build** — Select `chrome/extension/` in the repository.

If BookmarkBridge shows the `ChromeExtension` folder, you can also drag it from there onto the Extensions page in Chrome. Click **Open Chrome and Guide** to copy `chrome://extensions`, bring Chrome to the front, and show a floating callout for each step; the guide closes automatically once the extension is detected.

## Check the connection

Choose **Open BookmarkBridge** in the menu bar and open **Sync**. If only one profile has the extension, the app connects automatically. A Chrome tab briefly opens and closes to establish the connection.

If several profiles have the extension, click **Sync with This Profile** under **Needs Your Attention** for the one you want. Once **Sync** shows check marks and item counts for both browsers, [review the first sync](first-sync.md).

[If Chrome does not connect](troubleshooting.md#chrome-does-not-connect) · [Chrome connection details](connection.md)

## Change profiles

When two or more profiles have the extension, click **Sync with This Profile** for the profile to sync, either in **Needs Your Attention** on the **Sync** page or under **Chrome Connection** on the **Settings** page.

The list shows the profile names you set in Chrome. Profiles that share a name show their folder name after it.
Choosing another profile after connecting asks you to confirm first. Sync with the other profile starts again from a first sync, and exclusion rules are not carried over.
The profile cannot be changed while an approved sync remains or while sync is processing.

## When the synced profile is closed

The extension runs only while its profile is open in Chrome.
When the synced profile's extension has not reported while another profile's extension has, or when the chosen profile is gone from Chrome, **Needs Your Attention** shows **No word from the synced Chrome profile**.
The app never switches to another profile on its own, and the menu bar icon does not change for it. Opening the synced profile in Chrome clears the item.

## Reconnect after reinstalling the extension

If you reinstalled the extension or made the profile again, click **Reconnect** in **Needs Your Attention** or under **Chrome Connection**.
If the same extension replies, sync continues as it is. If a new extension replies, sync starts again from a first sync as a new sync with no exclusion rules.
**Chrome Connection** shows in one line which of the two happened.
