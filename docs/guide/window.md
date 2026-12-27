# Menus and settings

[日本語](window_ja.md)

Find common tasks in the [user guide](../guide.md). This reference describes the development build. In v0.8.0, look under **Needs Your Attention** for approvals and **Show Details…** in **History** for backup exports.

## Menu bar

The menu shows the status line, **Open BookmarkBridge**, **Sync Now** and **Quit**. Depending on the sync status, it also offers **Quit Safari…** and options to pause or resume sync.
The status line shows only the most urgent matter.
When something needs you, it shows that. Otherwise it shows whichever applies of **Sync is paused**, **Sync is off**, **Waiting for Chrome**, **Syncing…**, **Will write to Safari when you quit it**, and **Synced · Last sync** with the time.
**Last sync** is the last time the app confirmed that the items in scope matched. This time advances even when nothing changed. If some items could not be matched, the status line shows both the synced and unmatched counts.

When something needs you, the menu bar icon changes from bookmarks to a warning sign. This includes the first sync awaiting approval and a change to Chrome’s sync folders that stopped sync.
Clicking the status line then opens the **Sync** page, or the access guide window when Safari needs access.
The icon does not change in these cases.

- While the app waits for Chrome, and while a write waits for Safari to quit
- While BookmarkBridge is not registered with Chrome
- While sync is paused or off and nothing else needs your attention
- While the synced profile's extension has not reported
- When the only matter is items that can’t be matched

**Open BookmarkBridge** opens the **Sync** page.
**Sync Now** reads Safari again and, when the extension is connected, starts a Chrome check right away. When it is not connected, syncing with Chrome waits for the extension's next check, within about 2 minutes. **Sync Now** is available only while sync is on.
After the first sync starts, **Pause Sync** appears and changes to **Resume Sync** while paused. It controls the same switch as the **Sync** page.

## The Sync page

The heading and icon show the current sync status. The read status for Safari and Chrome appears below the heading.

Once you start syncing, the **Automatic Sync** switch appears in the toolbar. While sync is paused, choose **Check Current Contents** next to the switch to see what would sync when you resume. To cancel a pending approved sync, choose **Cancel Approved Sync**.

- **Needs Your Attention** lists connection issues, conflicts, and other matters that need a decision. It disappears when empty.
- **Changes to Review** shows one row per browser once you resolve all conflicts and fix any issues holding up sync. If you have made a choice for every conflict, you can revisit those choices even while sync is on hold. Deletions appear in red and need separate approval before you can approve the full set of changes with **Start Sync** or **Approve and Sync**.
- While paused, **Check Current Contents** shows **Contents to Sync When Resumed**. You cannot approve changes while paused.
- **Sync Scope** lists items in scope, excluded by rules, and unmatched. Click **Show Scope** to see folder pairs and exclusion rules.

When one of your actions fails, such as adding an exclusion rule or approving changes, the reason appears at the top of the window. It disappears after your next successful action or when you close it. Successful actions show no message.

## Needs Your Attention

**Needs Your Attention** lists the matters that need you, one line each, in the following order of priority.
When the page heading already names the issue, the row goes straight to the details. Some rows have an action or a button to open more information.

1. BookmarkBridge could not start
2. Safari needs access, or Safari can’t be read
3. The Chrome connection
   - Chrome profiles can’t be read
   - A sync from the previous connection remains
   - The app could not connect
   - The extension needs adding, or a profile needs choosing
   - The synced profile's extension has not reported
4. The Chrome extension needs checking (a failed read or a needed reload)
5. BookmarkBridge is not registered with Chrome (the app was opened from outside `Applications`, or the registration file could not be written)
6. A read in which many bookmarks disappeared
7. An item creation in Chrome that could not be verified
8. A failure that stops sync, such as a synced item moved outside sync scope
9. The root folders cannot be identified
10. The Chrome folders to sync changed
11. Conflicts to choose and changes to fix before sync

Waiting for Safari to quit needs nothing from you, so it is not listed.
When a read fails, the app drops guidance left from earlier sync checks and shows the read failure first.

Click **Choose…** to resolve conflicts or **Check…** to verify an item created in Chrome. **Show Contents…** under **Changes to Review** and **Show Items…** under **Sync Scope** also open detail sheets.

A long sheet scrolls inside itself. The profile list stays below its item, because choosing a profile is the action itself.
If the contents change while a sheet is open and the app makes them again, the sheet stays open and shows **Updating the contents…**, then shows the new contents if they still hold what the sheet is about.
The sheet closes when the app does not make the contents again, such as after a pause, a stale Chrome read, or a failed read, and when the new contents no longer hold what the sheet is about.

## Other pages

Select one of the five pages in the sidebar to see its name at the top of the window. The window opens on **Sync**.
On **Bookmarks**, turn on **Show Differences Only** in the toolbar to reveal the **Base Browser** picker next to it. On **History**, use the toolbar to switch tabs.

| Page       | What it shows                                                                                                                              |
| ---------- | ------------------------------------------------------------------------------------------------------------------------------------------ |
| Sync       | The status heading, the read status of both browsers, the main actions, **Needs Your Attention**, **Changes to Review**, and **Sync Scope**              |
| Sync Scope | Item counts, the folder pairs that sync, the number of Chrome items saved only on this device, and **Left Out of Sync** (the list of exclusion rules and the **URL or Domain** field) |
| Bookmarks  | The last successful read from each browser, with the original order and duplicates. **Show Differences Only** narrows it to the items that differ. You can delete, reorder, and move items, and make new folders |
| History    | **Sync Log**, **Browser Changes** and **Backups**                                                                                          |
| Settings   | **Appearance**, **Chrome Connection**, and **Open at Login**                                                                               |

Under **Settings** → **Appearance**, select **Light** or **Dark** to change how BookmarkBridge looks immediately. The default, **Match System**, follows the macOS appearance. BookmarkBridge remembers your choice the next time it starts.

Values useful for troubleshooting appear in these places.

- Plan IDs and operation IDs: **Details** in the sheet that **Show Details…** opens from a sync row on the **History** page
- The extension installation ID: **Chrome Connection** on the **Settings** page
- The operation ID for checking a creation: the sheet for checking a creation in Chrome, on the **Sync** page
- The share of items a change affects: the contents sheet on the **Sync** page
- Backup retention appears under **Automatic Backups Before Sync** in the **Backups** tab of **History**.
- ID differences from the baseline: the contents sheet for the contents made by **Check Current Contents** while paused

## Display language

The app and the extension appear in English or Japanese.
The Mac app follows the app language in macOS and the Chrome extension follows the Chrome display language, with English for any other language.
After changing the language, restart the app or Chrome.
Bookmark titles and folder names appear as they were read.
