# Reads and differences

[日本語](reading_ja.md)

## Reading Safari

Unless sync is paused, the app reads `~/Library/Safari/Bookmarks.plist` at startup, about every two minutes, and when the Mac wakes from sleep.
You can read it again right away with **Sync Now** in the menu while sync is on, or with **Check Current Contents** on the **Sync** page while paused.
The app compares the file's size, modification time, and file number before and after the read.
When access is missing, the app shows it in the menu bar status line and in **Needs Your Attention**, and opens the guide window with the steps to grant access.
The Safari plist uses a private format, so the app does not update comparisons when it finds unknown items.

## Read status

The app shows a short read status for each browser on the **Sync** page and in the pane headers on the **Bookmarks** page.
After a successful read it shows a check mark, the item count, and the time of the last read. When a browser cannot be read it shows **Can’t read**, and **Needs Your Attention** explains why.
The time alone does not tell whether the browser is still running or whether cloud sync has finished.
A clock icon means the app is showing the tree saved before it restarted. During a read error or a refresh, only the saved tree is available. Differences appear only after a successful read.

If more than five minutes pass without a successful Chrome read, the app marks the Chrome read as awaiting refresh at its next scheduled check.
When a scheduled read brings the same contents, the app keeps the changes it found last time and the sync contents, and updates only the last observation time.
The first read is saved as the starting point for later comparisons and shows no changes.

## Show Differences Only

**Show Differences Only** on the **Bookmarks** page is available once both browsers have been read successfully since the app started.
When it is on, both trees show only the items that differ between the browsers and the folders that contain them.
Safari Favorites and the Chrome bookmarks bar, and the Safari Bookmarks Menu and Chrome Other bookmarks, count as the same place, so different root names are not differences.
When Chrome has two roots of the same kind and the app can identify the Google Account root, it compares only that root. Turn off **Show Differences Only** to see bookmarks saved only on this device.

The comparison counts the items that share a folder path, title, and URL, and an item differs when the counts differ.
A differing item is marked **Safari only** or **Chrome only** when the other browser has none, or shows the count in each browser otherwise.
Row colors show the difference as seen from the **Base Browser** chosen next to the switch, which starts at Safari. Items only in the base browser are red with a minus sign, items only in the other browser are green with a plus sign, and items in both with different counts are yellow.
Switching the base swaps red and green, and folders that only contain differing items stay uncolored.
The comparison does not guess which items are the same or which way changes should go. Order is not a difference either, so turn the switch off to compare order.

## When many bookmarks disappear

The app does not update comparisons for the following reads.
These are reads in which all URLs disappeared from a browser, and reads in which the app found malformed data, unknown items, or missing protected roots.

Even when the tree can be read, the app holds the read for confirmation if at least 25 items disappeared or if more than `max(2, previous item count / 10)` items disappeared (the division drops any fraction).
While the read awaits confirmation, the app keeps the last good observation and stops sync.
In **Needs Your Attention**, check how many items disappeared from the whole browser and from the synced bookmarks. If the deletion was intended, click **Confirm Deletion and Save Backup Before Read**.
The app saves the previous observation as HTML in `~/Library/Application Support/BookmarkBridge/Acquisition Backups/` and makes the sync contents again from the new read.
You can use this HTML to recover by hand with the browser's standard import. Even after you confirm, deletions that sync would make still need approval in **Changes to Review**.
