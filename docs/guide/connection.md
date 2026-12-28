# Chrome connection details

[日本語](connection_ja.md)

To set up the extension, see [Connect Chrome](chrome.md). For connection failures, see [Troubleshoot sync](troubleshooting.md).

## Chrome registration

The app works with one Chrome profile at a time.
The extension requires Chrome 134 or later. Its ID is `hgimejephbekmgjfehlmgafofnamihog`, and the Native Messaging host name is `com.mjun0812.bookmarkbridge`.
The test extension in `Probes/BrowserIntegration/chrome-extension/` uses the same ID. Do not load both extensions into the same profile.

Each time the app starts from under `~/Applications` or `/Applications`, it registers itself with Chrome.
The registration is `com.mjun0812.bookmarkbridge.json`, placed in the per-user location of standard Google Chrome, `~/Library/Application Support/Google/Chrome/NativeMessagingHosts/`.
The file points to the Native Host inside the app that started, `BookmarkBridge.app/Contents/MacOS/BookmarkBridgeNativeHost`, and its `allowed_origins` lists only the extension with that ID.
The app leaves the file alone when its contents already match, and replaces it when they differ.
Chrome reads the registration each time the extension contacts the app, so the extension connects at its next contact without restarting Chrome.
The app does not register with browsers other than standard Google Chrome, such as Beta, Canary, or Chromium.

## Reads and messaging

The extension reads bookmarks with `getTree()` and sends them to the app through the Native Host and a UNIX socket restricted to the current user.
It reads the full tree when it starts, when bookmarks change, on an alarm about every two minutes, and when you click a button in its popup.
In the popup, **Read and Send to App** only reads, and **Check and Apply Sync** reads and then checks for sync changes.
When the app has an approved sync, or the changes qualify for automatic sync, the extension writes them with the bookmarks API.
The extension runs one task at a time and combines overlapping change events.

When the extension starts, it opens a connection to the app with `connectNative` and keeps it open.
The app uses this connection only to ask the extension to check Chrome; reads and sync checks still go one message at a time.
The app asks at the following times. The extension checks at once, and sync moves on within seconds.

- Right after the app accepts the connection
- When you approve a sync, and when you choose **Sync Now** from the menu
- When a Safari read finds changed contents, and when Safari quits
- When an extension check has written to Safari
- When sync resumes from a pause, and when the Mac wakes from sleep
- When you click **Check Current Contents** while sync is paused

If the connection closes, for example when the app quits, the extension connects again after about 30 seconds.
While it is not connected, sync waits for the extension's next check, within about 2 minutes.
The alarm check about every two minutes continues while connected.
The extension in a profile that is not chosen for sync does not keep a connection, and does not connect again until Chrome quits.

## Profile discovery and pairing

The app reads profile names from `Local State` in Google Chrome's user data folder, `~/Library/Application Support/Google/Chrome`, and reads `Secure Preferences` and `Preferences` in each profile to see whether the extension is installed.
It reads them again every 10 seconds until Chrome is connected, and after that about every two minutes and whenever the **Settings** page opens.
When the files are missing or cannot be read, **Needs Your Attention** shows why. When no profile has the extension, both **Sync** and **Settings** show how to add it.
Copy `chrome://extensions` from the instructions, open it in the profile you want to sync and enable **Developer mode**. Drag the **ChromeExtension** folder from BookmarkBridge onto the Extensions page.
You can also use **Copy Path** or **Show in Finder** to locate the folder and choose **Load unpacked**. If you copied the path, press Command-Shift-G in the folder picker and paste it.

The app pairs with the extension in the chosen profile by opening a page.
It makes a one-time token and has Chrome open the extension's pairing page in that profile.
Only that profile's extension receives the token from the page, and it sends the token back to the app with its installation ID.
The app saves the profile and installation ID as the Chrome connection in its settings, which keeps it across restarts.
The app neither accepts messages from other installations of the extension nor records them in **History**. The extension popup in such a profile says that it is not the profile chosen for sync.
