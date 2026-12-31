# Organize bookmarks

[日本語](editing_ja.md)

In **Bookmarks**, you can compare Safari and Chrome side by side, delete items, create folders, and move or reorder items. Editing works even before the first sync or while paused.
Use each browser itself to add bookmarks or edit titles and URLs. To keep an item in your browser without syncing it, [exclude it from sync](exclusions.md) instead of deleting it.

## Compare differences (Differences Only)

Once both browsers have been read after launch, you can turn on **Differences Only** in the toolbar to show only items that differ between Safari and Chrome, along with their parent folders.

![Bookmarks view with Differences Only enabled](../assets/screen-bookmarks-diff-ja.png)

Safari Favorites and Chrome Bookmarks Bar, and Safari Bookmarks Menu and Chrome Other Bookmarks, are compared as matching locations, so root names do not appear as differences. When Chrome has two roots of the same type and the Google Account root can be identified, only that root is compared. Turn off **Differences Only** to see items saved only on this device.

The comparison counts items with the same folder path, title, and URL. Items present on only one side are marked **Safari only** or **Chrome only**, and items with different counts on each side show both counts. Row colors indicate additions or removals relative to the **Base** browser (Safari by default).

| Row color and symbol | Meaning |
| --- | --- |
| Red (minus) | Present only in the base browser |
| Green (plus) | Present only in the other browser |
| Yellow | Present in both browsers with different counts |

Switching the base swaps red and green. Folders shown only because they contain differing items are not colored.
This view does not infer item identity or sync direction and ignores ordering differences. Turn off **Differences Only** to inspect order.

## Delete items and create folders

Right-clicking an item shows **Delete from Safari…** or **Delete from Chrome…**, and right-clicking a folder also shows **New Folder…**.

Before deleting, BookmarkBridge shows the browser name, path, URL (for bookmarks), or item count (for folders). If the item is paired with one in the other browser, it also notes what will happen next: before the first sync, the item will be restored during the first sync; after sync has started, the next sync will ask you to approve deleting it from the other browser.

**New Folder…** creates an empty folder at the end of the selected folder. Leading and trailing spaces are trimmed, and blank names are rejected. Duplicate folder names are allowed.

## Move and reorder items

With **Differences Only** turned off, drag an item and drop it between rows to move or reorder it. Use the disclosure indicator to expand or collapse folders; initially only the browser root folders are expanded.

- Dropping directly below an expanded folder places the item at the beginning of that folder.
- Otherwise, the item is placed immediately after the row above in the same folder. Collapse a folder first to drop an item after it.
- Dropping a folder into itself or into its current position makes no change. Items cannot be dragged into the other browser’s pane.

While **Differences Only** is on, dragging is disabled because sibling items are hidden, though the right-click menu remains available.

## Editable scope and sync behavior

You can edit items under the synced roots (Safari Favorites and Bookmarks Menu, Chrome Bookmarks Bar and Other Bookmarks). When Chrome has two roots of the same type, only the synced root is editable. Roots themselves cannot be deleted or moved, though they can be used as destinations for new folders and moves. Items outside synced roots and items Chrome marks as unmodifiable cannot be edited.

Manual edits change only the browser’s bookmarks and do not alter sync rules, approvals, or exclusion rules. After writing, BookmarkBridge reads again and rebuilds the sync plan. Deleting a folder with many items does not trigger the large-drop confirmation.
After sync has started, manual edits are treated as changes in that browser on the next sync: deletions require approval, while moves, reorders, and new folders propagate under normal rules. Edit outcomes and failures are recorded in **Sync Log** under **History** with only the browser and action type.

## Delete from both browsers

**Delete from Both Browsers…** appears only for items paired in the current sync plan. It does not appear when no sync plan is available (such as while paused before clicking **Check Current Contents**).

Review both paths and URLs (or item counts for folders) in **Confirm Deletion** and click **Delete from Both**. If the title or URL differs, a warning appears. If either browser changes during confirmation, deletion is canceled.

BookmarkBridge first verifies that Chrome can accept the deletion, deletes from Safari, and then writes the Chrome deletion on the next extension check. If Safari fails, neither browser is changed. If Safari is running, BookmarkBridge cancels without queuing and asks you to quit Safari first. If Chrome fails after Safari succeeds, BookmarkBridge instructs you to remove the Chrome item using **Delete from Chrome…**.

Items deleted from both browsers do not appear in the first sync if deleted beforehand, and after sync starts they are treated as already matching without prompting for deletion approval.

## When editing is unavailable

Editing is disabled in any of the following states. When a list is visible, click **Read Only** or **Saved Copy** next to the browser name to see the reason.

- An approved sync is waiting
- That browser’s read failed or is waiting for large-drop confirmation
- That browser has not been read yet or its roots cannot be determined
- BookmarkBridge is not connected to Chrome or has not received a read from the extension in the last 5 minutes
- A Chrome write is still in progress
- A Safari edit is waiting for Safari to quit

If another operation is running, a banner at the top of the window asks you to try again once it finishes.

## Writing edits to Safari

When Safari is closed, edits are written immediately after copying the original plist to `Safari Backups/`. If Safari’s file changed since the last read, BookmarkBridge refreshes Safari without writing and asks you to retry. When the Chrome extension is connected, BookmarkBridge requests an immediate Chrome check after writing.

When Safari is running, BookmarkBridge queues at most one edit in memory without changing the file. A bar above the lists shows the pending change with **Quit Safari…** and **Cancel Change**, while the lists keep showing the pre-edit state. While an edit is pending, neither browser can accept further edits and sync does not advance.

When Safari quits, BookmarkBridge writes the pending edit and requests a Chrome check. If Safari’s bookmarks changed in the meantime, the pending edit is discarded with a notice at the top of the window. Clicking **Cancel Change** discards the pending edit and resumes sync. Pending edits are not saved if you quit BookmarkBridge.

## Writing edits to Chrome

Chrome edits are written on the extension’s next check—within seconds if connected, or within about 2 minutes otherwise. While writing, check progress via the info button on the Chrome header. Neither browser can accept further edits and sync does not advance until the write finishes.

The extension executes one command at a time, and the app verifies the returned Chrome tree and result before sending the next command. Folder deletions remove children one by one, and folder creation uses a temporary name before renaming. Edit commands are sent even while paused, and in-progress edits do not survive an app restart.

Chrome writes stop with a notice at the top of the window if any of the following occur.

- Chrome changed before sending a command or before its result arrived
- The extension rejected the command or returned an unexpected result
- Folder creation could not be verified
- No report arrived from the extension for 5 minutes
- BookmarkBridge reconnected to a different extension

If writing stops after a command was sent, inspect your bookmarks in Chrome. When Chrome is unchanged and neither attempt nor result arrived, BookmarkBridge retries the same command. For folder creation, if an attempt record arrived without a result, BookmarkBridge stops without retrying to prevent duplicates.
