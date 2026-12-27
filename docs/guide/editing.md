# Organize bookmarks

[日本語](editing_ja.md)

In **Bookmarks**, work with Safari and Chrome side by side, even before the first sync or while paused. Use the browser itself to add a bookmark or change its title or URL.

To keep an item in the browser without syncing it, [exclude it from sync](exclusions.md).

## Delete items and create folders

Right-clicking an item shows **Delete from Safari…** or **Delete from Chrome…**, and for a folder also **New Folder…**.
Before deleting, check the browser name, path, and URL or folder item count in the confirmation sheet. When the other browser has a matching item, the confirmation says what becomes of it. Before the first sync, that item comes back at the first sync. After the first sync starts, the next sync asks whether to delete it from the other browser too.
**New Folder…** asks for a name and adds an empty folder at the end of that folder. Spaces around the name are removed, and a name of only spaces cannot be used. A folder is made even if one with the same name exists.

## Move and reorder items

To reorder or move items, turn **Differences Only** off, drag an item, and drop it between rows.
Folders open and close with the mark at the start of their row, and at first only the folder named after the browser is open.
When the row just above the gap is an open folder, the item goes first in that folder. Otherwise it goes right after that row, in the same folder. To place an item after a folder, close the folder before dropping.
Dropping a folder into itself, or an item where it already is, changes nothing. Items cannot be dropped into the other browser's pane.
While **Differences Only** is on, some siblings are hidden, so items cannot be dragged, but the right-click menu still works.

## Which items you can edit

You can edit items below the roots that sync: Safari Favorites and the Bookmarks Menu, and the Chrome bookmarks bar and Other bookmarks.
When Chrome has two roots of a kind, only items below the one sync uses can be edited. The roots themselves cannot be deleted or moved, and only receive new folders and moved items.
The menu items cannot be chosen for items outside the roots or items Chrome does not let change. Dropping an item outside the roots changes nothing, and the top of the window says that items can be moved only within the folders that sync.

## Edits and sync

An edit only changes the browser's bookmarks. It does not change the sync rules, approvals, or exclusion rules.
After a write, the app makes the sync contents again from the new read. Deleting a folder with many items does not hold the read for confirmation.
Before the first sync, an item removed from one browser comes back at the first sync if the other browser still has it.
After the first sync starts, the next sync treats an edit as a change in that browser. A deletion becomes a deletion in the other browser too, so **Changes to Review** asks you to approve it. Reorders, moves, and new folders carry over to the other browser under the usual rules.
**Sync Log** on the **History** page records only the browser and the kind of change for each edit result and failure.

## Deleting from both browsers

**Delete from Both Browsers…** appears only for an item that the current sync contents pair with an item in the other browser.
Before the first sync, the pairs come from the first sync's contents. When there are no sync contents (for example, while paused before **Check Current Contents** is clicked), it does not appear.
Check both paths and URLs in **Confirm Deletion**, then click **Delete from Both Browsers**. A warning appears if the titles or URLs differ. For folders, the sheet shows the number of items inside each copy. If the app reads different bookmarks in either browser during confirmation, it cancels the deletion.

The app first makes sure Chrome can take the deletion, then deletes the item from Safari, and then writes the deletion to Chrome at the extension's next check.
If the Safari deletion fails, neither browser changes. While Safari is running, the deletion is not held; nothing changes, and the app asks you to try again after quitting Safari.
If writing to Chrome stops after the item was deleted from Safari, the app names the item and asks you to delete it in the Chrome pane with **Delete from Chrome…**.
An item deleted from both browsers does not appear in the first sync's contents before the first sync. After the first sync starts, the next sync finds both browsers matching without asking you to approve a deletion.

## When editing is unavailable

The following conditions disable editing by menu or drag and drop. When a list is visible, click **Read Only** or **Saved Copy** next to the browser name to see why. Before the first read, instructions appear in place of the list. Changes waiting for Safari to quit appear above both lists.

- An approved sync remains
- The browser's read is waiting for confirmation after a large drop, or it failed (confirm it on the **Sync** page)
- The browser has not been read yet, or its roots cannot be identified
- Chrome is not connected, or no read has arrived from the extension within 5 minutes
- A Chrome write has not finished
- An edit is waiting for Safari to quit

When the app is busy with another task, such as a Chrome check, nothing changes, and the app asks you to try again once the current task finishes.

## Editing Safari

While Safari is not running, each Safari edit is written right away.
Before writing, the app copies the original plist into `Safari Backups/`. If the Safari file changed since it was last read, nothing changes; the app reads Safari again and asks you to try again.
When the extension is connected, the app asks it to check Chrome right after the write.

While Safari is running, the app leaves the file as it is and holds the edit, one at a time, inside the app. It does not report this as a failure.
The pending change, **Quit Safari…** and **Cancel Change** appear above both lists. The Safari pane shows the original bookmarks until Safari quits.
While the edit is held, neither browser can be edited. The app also makes no sync contents, no sync can be approved, and extension checks do not move sync forward.
The status line reads **Will write to Safari when you quit it** while sync is on, and keeps showing its current state while paused or before the first sync starts.

When the app notices that Safari quit, it writes the held edit and asks the extension to check. The steps and checks for the write are the same as for an edit made while Safari is not running.
If Safari still looks open at that moment, the edit stays held, and the app tries to write it at its check about every two minutes.
If the Safari bookmarks changed while the edit was held, the app drops the edit without writing it and shows why at the top of the window.
**Cancel Change** drops the held edit, leaves Safari unchanged, and lets sync continue. The app keeps the held edit only in memory, so quitting the app discards it.

## Editing Chrome

Each Chrome edit is written at the extension's next check.
The app asks the extension to check as soon as it accepts the edit, so the edit is written within seconds when the extension is connected, and within about 2 minutes otherwise.
While Chrome is writing a change, click the info button in its header to check progress. Meanwhile, neither browser can be edited, the app makes no sync contents, and no sync can be approved.
The extension carries out one command at a time, and the app checks the Chrome tree and result from the next check before sending the next command. A folder is deleted one item at a time starting with its contents, and a new folder is made under a temporary name and then named.
Edit commands are sent even while paused. Chrome edits are not saved in the app, so an edit still being written does not survive restarting the app.

The app stops writing to Chrome in the following cases and shows why at the top of the window.

- Chrome changed before the command was sent
- Chrome changed after the command was sent, before its result arrived
- The extension refused the command
- The result did not match what was expected
- The creation could not be confirmed
- The extension did not report for 5 minutes
- The app was connected to another extension

When it stops after a command was sent, the app asks you to check the bookmarks in Chrome.
When Chrome has not changed and neither the record of the attempt nor its result has arrived, the app sends the same command again. A create command is not sent again, and the edit stops, when only the extension's record of receiving it arrives without a result.
The extension refuses to create an item when one with the same temporary name already exists, so the same folder is never made twice.
