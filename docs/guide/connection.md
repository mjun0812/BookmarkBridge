# Chrome connection and data storage

[日本語](connection_ja.md)

This page documents how BookmarkBridge communicates with the Chrome extension, detects profiles, and stores local data.
For setup instructions, see [Install and setup](../start.md#load-the-chrome-extension). If Chrome does not connect, see [When sync stops](troubleshooting.md).

The following diagram shows how each component and local storage location connects on your Mac.

![Local architecture connecting Chrome extension, Native Host, BookmarkBridge, Safari, and local storage](../assets/architecture.svg)

## Chrome registration

BookmarkBridge handles one Chrome profile at a time. The extension requires Chrome 134 or later, uses extension ID `hgimejephbekmgjfehlmgafofnamihog`, and connects to Native Messaging host `com.mjun0812.bookmarkbridge`.

Each time BookmarkBridge launches from `~/Applications` or `/Applications`, it registers itself at `~/Library/Application Support/Google/Chrome/NativeMessagingHosts/com.mjun0812.bookmarkbridge.json`. The manifest points to the Native Host inside the launched app (`BookmarkBridge.app/Contents/MacOS/BookmarkBridgeNativeHost`) and restricts `allowed_origins` to this extension ID.

If the manifest already matches, the app leaves it unchanged; otherwise it updates the file. Chrome reads the manifest whenever the extension connects, so changes take effect on the next connection without restarting Chrome.

## Reading and communication

The Chrome extension reads bookmarks with `getTree()` and sends them to the app through the Native Host and a per-user UNIX socket. Full reads run on extension startup, on bookmark changes, on a ~2-minute alarm, and when clicking a popup button.

In the popup, **Read and Send to App** only sends a read, while **Check and Apply Sync** also checks and applies sync. When an approved sync is waiting or automatic sync conditions are met, the extension applies changes through the bookmarks API. The extension runs operations sequentially and coalesces overlapping change events.

On startup, the extension keeps a `connectNative` channel open solely so the app can request immediate checks; actual reads and sync checks use one-shot messages. BookmarkBridge requests an immediate check in the following cases.

- Right after accepting a connection
- When a sync is approved or **Sync Now** is clicked in the menu
- When Safari’s bookmarks change or when Safari quits
- After writing to Safari during an extension check
- When resuming from pause or waking from sleep
- When clicking **Check Current Contents** while paused

If the connection drops (such as when the app quits), the extension retries after ~30 seconds. While disconnected, sync proceeds on the extension’s next check (within ~2 minutes). Extensions in non-selected profiles do not keep the connection open and do not reconnect until Chrome restarts.

## Profile detection and pairing

BookmarkBridge reads profile names from `~/Library/Application Support/Google/Chrome/Local State` and checks each profile’s `Secure Preferences` and `Preferences` for the extension. It rescans every 10 seconds while disconnected, and every ~2 minutes and on opening **Settings** while connected. Missing or unreadable files are reported under **Needs Your Attention**.

To pair with the chosen profile’s extension, BookmarkBridge opens a pairing page in that profile with a one-time token. Only that profile’s extension receives the token and returns it with its installation ID. BookmarkBridge saves the profile and installation ID pair as the Chrome connection across restarts.

Messages from any other extension installation are ignored and not recorded in **History**. The popup in non-selected profiles indicates that the profile is not selected for sync.

## Change the synced profile

When two or more profiles have the extension loaded, click **Sync with This Profile** next to the profile you want under **Needs Your Attention** on **Sync** or under **Chrome Connection** on **Settings**.

The list shows the profile names configured in Chrome. If two profiles share the same name, BookmarkBridge appends the directory name to distinguish them.
Switching to another profile after connecting opens a confirmation dialog. BookmarkBridge starts a new first sync for that profile and does not carry over exclusion rules.
You cannot switch profiles while an approved sync is waiting or while a sync is running.

## When the connected profile is closed

The Chrome extension only runs while its profile is open in Chrome.
If another profile contacts the app while the synced profile is silent, or if the chosen profile was removed from Chrome, **Needs Your Attention** shows **No word from the synced Chrome profile**.

BookmarkBridge does not switch to another profile automatically and does not change the menu bar icon. Opening the synced profile in Chrome clears the notice.

## After reinstalling the extension

If BookmarkBridge launches while the extension is missing from all Chrome profiles, it shows a warning in the menu bar and automatically opens **Sync** to guide you through reinstalling the extension.

If you reinstall the extension or recreate the Chrome profile, click **Reconnect** under **Needs Your Attention** or under **Chrome Connection** on **Settings**.
If it reconnects to the same extension installation, sync continues as before. If it connects to a new installation, BookmarkBridge starts a new first sync with no exclusion rules.
**Chrome Connection** shows which result occurred in a single line.

## Data storage

BookmarkBridge stores its data in the per-user directory `~/Library/Application Support/BookmarkBridge/`, and only the app writes to the database.

| Path | Contents |
| --- | --- |
| `observations.sqlite` | SQLite database in WAL mode managed via GRDB: UUIDs assigned per browser, profile, and external ID; prior and latest observations; exclusion rules; item pairings; sync baseline; approved plans; operation journals; pre-sync snapshots; and event history |
| `Acquisition Backups/` | HTML snapshot of the prior observation saved when accepting a read with a large bookmark drop |
| `Safari Backups/` | Copy of the original Safari plist saved before writing to Safari |

SQLite data and exported backups contain bookmark titles and URLs. Appearance, Chrome connection (profile directory name and extension installation ID), and pause state are stored in app preferences. The Chrome extension stores its installation ID and write attempt records inside Chrome.
