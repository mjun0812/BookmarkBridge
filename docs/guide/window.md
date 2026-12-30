# Menus and windows

[日本語](window_ja.md)

This page describes BookmarkBridge’s menu bar items and main window views. For everyday sync operations, see [Daily sync and approvals](sync.md).

## Menu bar

The menu bar menu lists a status line along with **Open BookmarkBridge**, **Sync Now**, and **Quit**. Depending on the current state, it also shows **Quit Safari…** and **Pause Sync** or **Resume Sync**.

The status line displays only the highest-priority item. When action is needed, it shows that notice; otherwise it shows one of **Sync is paused**, **Sync is off**, **Waiting for Chrome**, **Syncing…**, **Will write to Safari when you quit it**, or **Synced · Last sync time**. **Last sync** advances whenever both browsers are confirmed to match, even if no changes were needed. When items are waiting to be paired, the synced and waiting counts are also shown.

When user action is required—including approving the first sync or when Chrome’s synced folder changes—the menu bar icon switches from a bookmark to an attention badge. Clicking the status line opens **Sync**, or opens the Full Disk Access guide if Safari permission is needed.

The icon does not change in the following states.

- Waiting for Chrome to connect or waiting for Safari to quit
- BookmarkBridge is not registered with Chrome
- Sync is paused or off with no other action required
- No response from the synced profile’s extension
- Only unpaired items are present

**Open BookmarkBridge** opens **Sync**. **Sync Now** is enabled while sync is on; it refreshes Safari and immediately requests a check from the connected Chrome extension. After the first sync starts, **Pause Sync** appears and toggles to **Resume Sync** while paused.

## The Sync view

**Sync** displays the current status heading and icon, followed by the read status of Safari and Chrome.

After the first sync starts, an **Automatic Sync** switch appears in the toolbar. While paused, **Check Current Contents** next to the switch previews changes on resume. Approved syncs can be canceled with **Cancel Approved Sync** (except while [waiting to verify writes](update.md#updating-from-older-versions)).

The sections on **Sync** serve the following roles.

| Section | Contents |
| --- | --- |
| Needs Your Attention | Connection issues, conflicts, and other items requiring action; hidden when empty |
| Changes to Review | Planned changes for Safari and Chrome once conflicts and holds are resolved; deletions are marked in red, followed by **Start Sync** or **Approve and Sync** |
| Contents to Sync When Resumed | Shown when clicking **Check Current Contents** while paused; read-only preview |
| Sync Scope | Counts for **In scope**, **Excluded by rules**, and **Unmatched** |
| Synced Folders | The two folder pairs and their item counts |
| Exclusions | Saved rules and the **URL or Domain** input field |

If a user action such as adding an exclusion rule or approving a sync fails, a banner at the top of the window explains why. It clears on the next successful action or when dismissed.

## Priority order in Needs Your Attention

**Needs Your Attention** lists actionable items one per row in the following priority order, omitting text that duplicates the status heading.

1. BookmarkBridge cannot start
2. Safari access permission required or Safari cannot be read
3. Chrome connection (profile unreadable, previous connection’s sync still open, connection failed, extension setup or profile selection, no response from synced extension)
4. Chrome extension check (unreadable, reload required)
5. BookmarkBridge is not registered with Chrome
6. Large bookmark drop confirmation
7. Unverified Chrome item creation
8. Failure stopping sync (such as a synced item moved outside synced roots)
9. Root folders cannot be determined
10. Synced Chrome folders changed
11. Conflict choices and items that must be fixed before syncing

Waiting for Safari to quit does not appear here because it requires no action. If a read fails, earlier sync review notices are cleared so the read error appears first.

Clicking **Resolve**, **Resolve All**, **Check…**, **Details…**, or the **Unmatched** count opens a detail sheet. If the plan rebuilds while a sheet is open, it shows **Updating the contents…** and refreshes in place if the item still exists; otherwise, or on a read failure, the sheet closes.

## Sidebar views

Switch between five views in the sidebar. **Sync** opens by default.

| View | Contents and actions |
| --- | --- |
| Sync | Current status, browser read statuses, primary actions, **Needs Your Attention**, **Changes to Review**, **Sync Scope**, **Synced Folders**, and **Exclusions** |
| Bookmarks | Side-by-side browser trees, **Differences Only** and **Base** controls, delete, move, create folder, and exclude |
| History | **Sync Log** and **Browser Changes** tabs |
| Backups | **Back Up Now** and the list of saved backups. Open one to inspect, apply, or export it, or to delete a manual backup |
| Settings | **Appearance**, **Chrome Connection**, and **Open at Login** |

### Settings and display language

Choose **Light** or **Dark** under **Appearance** in **Settings** to change only BookmarkBridge’s theme. The default **System** follows macOS appearance.

**Open at Login** is off by default. Place the app in a permanent location before enabling it. This switch reflects `SMAppService.mainApp` registration; a note and **Login Items…** button appear below it only when OS approval is needed or registration fails.

The app and Chrome extension support Japanese and English. The macOS app follows macOS per-app language settings, the Chrome extension follows Chrome’s display language, and other languages fall back to English. Restart the app or Chrome after changing language. Bookmark titles and folder names appear as stored.

## Where to find diagnostic IDs and values

Use the following locations when inspecting sync details or reporting issues.

| Value | Where to find it |
| --- | --- |
| Plan ID and operation ID | Open **Show Details…** on a sync row in **History**, then check **Details** |
| Extension installation ID | **Chrome Connection** on **Settings** |
| Creation verification operation ID | Creation verification sheet on **Sync** |
| Change scope percentage | **Details…** under **Changes to Review** on **Sync** |
| ID differences from sync baseline | **Details…** after clicking **Check Current Contents** while paused |
