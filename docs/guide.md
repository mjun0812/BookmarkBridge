# BookmarkBridge User Guide

[日本語](guide_ja.md)

This guide is for people who have finished the setup in the [README](../README.md), and explains the app window and the sync rules.
The README covers installation and first-time setup, and [Development and testing](development.md) covers development and testing.

## Display language

The app and the extension appear in English or Japanese.
The Mac app follows the app language in macOS and the Chrome extension follows the Chrome display language, with English for any other language.
After changing the language, restart the app or Chrome.
Bookmark titles and folder names appear as they were read.

## Connecting Chrome

### How the connection works

The app works with one Chrome profile at a time.
The extension requires Chrome 134 or later. Its ID is `hgimejephbekmgjfehlmgafofnamihog`, and the Native Messaging host name is `com.mjun0812.bookmarkbridge`.
The P0 test extension has the same ID, so do not load both into the same profile.

Each time the app starts from under `~/Applications` or `/Applications`, it registers itself with Chrome.
The registration is `com.mjun0812.bookmarkbridge.json`, placed in the per-user location of standard Google Chrome, `~/Library/Application Support/Google/Chrome/NativeMessagingHosts/`.
The file points to the Native Host inside the app that started, `BookmarkBridge.app/Contents/MacOS/BookmarkBridgeNativeHost`, and its `allowed_origins` lists only the extension with that ID.
The app leaves the file alone when its contents already match, and replaces it when they differ.
Chrome reads the registration each time the extension contacts the app, so the extension connects at its next contact without restarting Chrome.
The app does not register with browsers other than standard Google Chrome, such as Beta, Canary, or Chromium.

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

### If Chrome does not connect

If Chrome does not connect, first check the read status and **Needs Your Attention** on the **Sync** page.
If the app gets no reply about 10 seconds after opening Chrome, it opens Chrome again.
If it still gets no reply after three tries, **Needs Your Attention** shows **Could not connect to Chrome** with **Connect Again**.
On `chrome://extensions` in the chosen profile, make sure the extension is on, reload it, and click **Connect Again**.
If it still does not connect, open BookmarkBridge again from under `Applications`.

If the Chrome read does not update, make sure the app is running and that the extension is loaded in the profile chosen under **Chrome Connection** on the **Settings** page.
The extension keeps trying to connect about every 30 seconds even while the app is not running, so a Chrome read arrives within about 30 seconds of opening the app.
To send one without waiting for the app to ask or for the extension's next check, open the extension in the connected profile and click **Read and Send to App**.

If **Needs Your Attention** shows **BookmarkBridge is not registered with Chrome**, follow its description.
It appears when the app was opened from outside `Applications` or could not write the registration file.
If Chrome policy restricts developer extensions or Native Messaging, check the settings with your administrator.

After you close the Full Disk Access guide window, you can reopen it from the menu bar status line or from **Allow Access to Safari Bookmarks** in **Needs Your Attention** for as long as the Safari permission error remains.
The guide checks for access as soon as you return to BookmarkBridge and every three seconds while the guide is open. When access is granted, the app reads Safari again.

### Several profiles

When two or more profiles have the extension, click **Sync with This Profile** for the profile to sync, either in **Needs Your Attention** on the **Sync** page or under **Chrome Connection** on the **Settings** page.
The list shows the profile names you set in Chrome. Profiles that share a name show their folder name after it.
Choosing another profile after connecting asks you to confirm first. Sync with the other profile starts again from a first sync, and exclusion rules are not carried over.
The profile cannot be changed while an approved sync remains or while sync is processing.

The extension runs only while its profile is open in Chrome.
When the synced profile's extension has not reported while another profile's extension has, or when the chosen profile is gone from Chrome, **Needs Your Attention** shows **No word from the synced Chrome profile**.
The app never switches to another profile on its own, and the menu bar icon does not change for it. Opening the synced profile in Chrome clears the item.

If you reinstalled the extension or made the profile again, click **Reconnect** in that item or under **Chrome Connection**.
If the same extension replies, sync continues as it is. If a new extension replies, sync starts again from a first sync as a new sync with no exclusion rules.
**Chrome Connection** shows in one line which of the two happened.

### Updating and moving the app

Update the app and the extension as in [Updating in the README](../README.md#updating).
If you installed with Homebrew, `brew upgrade` quits the running app, replaces the app in `/Applications/BookmarkBridge.app` and the extension in `$(brew --prefix)/share/bookmarkbridge/ChromeExtension` with the new version, and opens the app again.
If you installed with install.sh, run the install.sh command again. install.sh quits the running app, replaces the app and the extension in `~/Applications/BookmarkBridge/` with the new version, and opens the app.
With either method they stay in the same place, so the Chrome registration keeps working.
The app uses ad hoc signing, so grant Full Disk Access again after updating. If BookmarkBridge has a previous Safari read, the guide shows how to renew access. Turn BookmarkBridge off and back on. If access still fails, remove the old entry with −, click **Copy App Path**, click + in System Settings, press Command-Shift-G and paste the path to add the current app.
Reload the extension on `chrome://extensions` in the synced profile.

If you move the app to another place under `Applications`, open it again there. The app points the Chrome registration to the moved app.
The first launch also replaces a Chrome registration that an earlier version created in Terminal.
After that, `~/Applications/BookmarkBridge/BookmarkBridgeNativeHost`, which an earlier version placed apart from the app, is no longer used and can be deleted.
When the update or move is done, open the app and check that the bottom of the **Sync** page shows a check mark and an item count for both browsers.

When updating from an earlier version, first let any approved sync finish or cancel it. If an approved plan is still waiting to run, the first sync cannot start after the update.
Updating from a version that synced one chosen folder pair, or from a version in which the app did not choose the Chrome profile, does not carry over the saved Chrome reads, folder pair, sync baseline, or exclusion rules. After the update, choose the Chrome profile again and start from a first sync.
When updating from a version in which the app did not choose the Chrome profile, update the app and the extension together.

- If the **History** page shows a sync marked **Waiting to sync** or **Stopped**, let it finish or cancel it with **Cancel Approved Sync** on the **Sync** page. A plan whose write result is awaiting verification cannot be cancelled, so read both browsers again to let it continue.
- For a plan whose item creation in Chrome cannot be verified, **Check the item created in Chrome** appears instead of the cancel button. Click **Check…** in that item to open a sheet, enter what you found in Chrome under **Findings from Chrome**, and click **Record Findings and Close Plan for Review**.
- If you update while an approved sync remains, **A sync from the previous connection remains** appears and the app does not connect to Chrome. Click **Cancel Approved Sync** in that item to cancel it, even while its write result awaits verification, and the app then connects to Chrome. Changes already partly written appear in the next first sync. If Chrome still has an item with a temporary title that starts with `BookmarkBridge pending`, it also appears in the first sync, so check it and clean it up in Chrome.

## The menu and window

### Menu bar

The menu shows the status line, **Open BookmarkBridge**, **Sync Now** and **Quit**. Depending on the sync status, it also offers **Quit Safari…** and options to pause or resume sync.
The status line shows only the most urgent matter.
When something needs you, it shows that. Otherwise it shows whichever applies of **Sync is paused**, **Sync is off**, **Waiting for Chrome**, **Syncing…**, **Will write to Safari when you quit it**, and **Synced · Last sync** with the time.
**Last sync** is the last time the app confirmed that the items in scope matched. This time advances even when nothing changed. If some items could not be matched, the status line shows both the synced and unmatched counts.

When something needs you, the menu bar icon changes from a book to a warning sign. This includes the first sync awaiting approval and a change to Chrome’s sync folders that stopped sync.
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

### The Sync page

The heading and icon show the current status. The **Automatic Sync** switch appears once sync has started and while it is paused. You can cancel a pending approved sync with **Cancel Approved Sync** and check what would sync while paused with **Check Current Contents**.

- **Needs Your Attention** lists connection issues, conflicts, and other matters that need a decision. It disappears when empty.
- **Changes to Review** shows one row per browser once you resolve all conflicts and fix any issues holding up sync. If you have made a choice for every conflict, you can revisit those choices even while sync is on hold. Deletions appear in red and need separate approval before you can approve the full set of changes with **Start Sync** or **Approve and Sync**.
- While paused, **Check Current Contents** shows **Contents to Sync When Resumed**. You cannot approve changes while paused.
- **Sync Scope** lists items in scope, excluded by rules, and unmatched. Click **Show Scope** to see folder pairs and exclusion rules.
- Each browser’s read status appears below the counts.

When one of your actions fails, such as adding an exclusion rule or approving changes, the reason appears at the top of the window. It disappears after your next successful action or when you close it. Successful actions show no message.

### Needs Your Attention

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

### Other pages

The window switches between five pages in the sidebar and opens on the **Sync** page.

| Page       | What it shows                                                                                                                              |
| ---------- | ------------------------------------------------------------------------------------------------------------------------------------------ |
| Sync       | The status heading, the read status of both browsers, the main actions, **Needs Your Attention**, **Changes to Review**, and **Sync Scope**              |
| Sync Scope | Item counts, the folder pairs that sync, the number of Chrome items saved only on this device, and **Left Out of Sync** (the list of exclusion rules and the **URL or Domain** field) |
| Bookmarks  | The last successful read from each browser, with the original order and duplicates. **Show Differences Only** narrows it to the items that differ. You can delete, reorder, and move items, and make new folders |
| History    | **Sync Log**, **Browser Changes** and **Backups**                                                                                          |
| Settings   | **Chrome Connection** and **Open at Login**                                                                                                |

Values useful for troubleshooting appear in these places.

- Plan IDs and operation IDs: **Details** in the sheet that **Show Details…** opens from a sync row on the **History** page
- The extension installation ID: **Chrome Connection** on the **Settings** page
- The operation ID for checking a creation: the sheet for checking a creation in Chrome, on the **Sync** page
- The share of items a change affects: the contents sheet on the **Sync** page
- Backup retention appears under **Automatic Backups Before Sync** in the **Backups** tab of **History**.
- ID differences from the baseline: the contents sheet for the contents made by **Check Current Contents** while paused

## Reading and comparing

### Reading Safari

Unless sync is paused, the app reads `~/Library/Safari/Bookmarks.plist` at startup, about every two minutes, and when the Mac wakes from sleep.
You can read it again right away with **Sync Now** in the menu while sync is on, or with **Check Current Contents** on the **Sync** page while paused.
The app compares the file's size, modification time, and file number before and after the read.
When access is missing, the app shows it in the menu bar status line and in **Needs Your Attention**, and opens the guide window with the steps to grant access.
The Safari plist uses a private format, so the app does not update comparisons when it finds unknown items.

### Read status

The app shows a short read status for each browser at the bottom of the **Sync** page and in the pane headers on the **Bookmarks** page.
After a successful read it shows a check mark, the item count, and the time of the last read. When a browser cannot be read it shows **Can’t read**, and **Needs Your Attention** explains why.
The time alone does not tell whether the browser is still running or whether cloud sync has finished.
A clock icon means the app is showing the tree saved before it restarted. During a read error or a refresh, only the saved tree is available. Differences appear only after a successful read.

If more than five minutes pass without a successful Chrome read, the app marks the Chrome read as awaiting refresh at its next scheduled check.
When a scheduled read brings the same contents, the app keeps the changes it found last time and the sync contents, and updates only the last observation time.
The first read is saved as the starting point for later comparisons and shows no changes.

### Show Differences Only

**Show Differences Only** on the **Bookmarks** page is available once both browsers have been read successfully since the app started.
When it is on, both trees show only the items that differ between the browsers and the folders that contain them.
Safari Favorites and the Chrome bookmarks bar, and the Safari Bookmarks Menu and Chrome Other bookmarks, count as the same place, so different root names are not differences.
When Chrome has two roots of the same kind and the app can identify the Google Account root, it compares only that root. Turn off **Show Differences Only** to see bookmarks saved only on this device.

The comparison counts the items that share a folder path, title, and URL, and an item differs when the counts differ.
A differing item is marked **Safari only** or **Chrome only** when the other browser has none, or shows the count in each browser otherwise.
Row colors show the difference as seen from the **Base Browser** chosen next to the switch, which starts at Safari. Items only in the base browser are red with a minus sign, items only in the other browser are green with a plus sign, and items in both with different counts are yellow.
Switching the base swaps red and green, and folders that only contain differing items stay uncolored.
The comparison does not guess which items are the same or which way changes should go. Order is not a difference either, so turn the switch off to compare order.

### When many bookmarks disappear

The app does not update comparisons for the following reads.
These are reads in which all URLs disappeared from a browser, and reads in which the app found malformed data, unknown items, or missing protected roots.

Even when the tree can be read, the app holds the read for confirmation if at least 25 items disappeared or if more than `max(2, previous item count / 10)` items disappeared (the division drops any fraction).
While the read awaits confirmation, the app keeps the last good observation and stops sync.
In **Needs Your Attention**, check how many items disappeared from the whole browser and from the synced bookmarks. If the deletion was intended, click **Confirm Deletion and Save Backup Before Read**.
The app saves the previous observation as HTML in `~/Library/Application Support/BookmarkBridge/Acquisition Backups/` and makes the sync contents again from the new read.
You can use this HTML to recover by hand with the browser's standard import. Even after you confirm, deletions that sync would make still need approval in **Changes to Review**.

## Sync rules

### What syncs

Sync covers every folder and bookmark under these two root pairs.

- Safari Favorites (`BookmarksBar`) and the Chrome bookmarks bar
- The Safari Bookmarks Menu (`BookmarksMenu`) and Chrome Other bookmarks

The roots themselves, other items directly under Safari's top level, the Reading List, Chrome mobile bookmarks, and administrator-managed bookmarks are outside sync scope.
If a browser syncs with iCloud or a Google Account, that browser carries changes to your other devices.

### Bookmarks saved to your Google Account

If you sign in to Chrome with a Google Account without turning on Chrome sync, Chrome has two bookmarks bars and two Other bookmarks folders.
This is because Chrome keeps the bookmarks saved to your Google Account apart from those saved only on this device.
BookmarkBridge then syncs the ones saved to your Google Account and neither reads nor writes the ones saved only on this device.
Below the folder pairs on the **Sync Scope** page, the app says so and shows how many items are saved only on this device. Before the first sync starts, the **Sync** page also shows this advice below its short note.

To sync the bookmarks saved only on this device too, first save them to your Google Account from the profile menu in Chrome, then click **Start Sync**.
If you start sync before saving them, Chrome may show the same bookmarks twice.

If signing in to or out of Chrome changes the Chrome folders to sync, sync stops and does not start again with the new folders on its own.
Click the status line under the menu bar warning icon to open the **Sync** page. Under **Needs Your Attention**, click **Start a New First Sync** to review what will sync with the new folders.
If signing out removes the bookmarks saved to your Google Account from Chrome, BookmarkBridge does not delete any Safari bookmarks. The app asks you to confirm the removal as a read in which many bookmarks disappeared, even when Chrome has no bookmarks saved only on this device.

### The first sync

The app makes the sync contents itself, so there is no button to make them.
It makes them again whenever a browser read, a sync setting, or an exclusion rule changes. While an approved sync is waiting, it does not make them again.

The first sync appears once all of the following hold.

- Chrome is connected
- Both browsers have been read
- The app can identify one root of each of the two kinds in each browser
- Sync is not paused
- No approved sync remains

The app can read a new Chrome profile with no bookmark URLs and continue reading folder changes while the profile has no URLs.
While no Chrome read has arrived yet or the last one is stale, the short note on the **Sync** page says that the app is waiting for word from the Chrome extension.
**Show Contents…** under **Changes to Review** shows the full paths of the changes for each browser and the scale of changes. **Start Sync** also approves large changes.
To check the results, click **Show Details…** on the sync row on the **History** page.

If the app cannot identify the roots, it makes no first sync and shows why in **Needs Your Attention**.
Examples are a root missing in either browser, two or more roots of the same kind with no way to tell which belongs to the Google Account, and a Chrome root that cannot be changed.
If the roots cannot be identified after sync has started, sync is put on hold, and both the menu bar status line and **Needs Your Attention** show it. In both cases, reading and comparing keep working.

Once sync has started, turning the switch off pauses sync. There is no way to turn sync off for good.
The app ties sync to the Chrome connection (the profile and the extension installation ID). If you choose another profile, or reinstall the extension and connect to the new one with **Reconnect**, the first sync appears again as a new sync with no exclusion rules.

### Pairing items

On every sync, the app pairs items that are not yet paired between the two browsers.
It starts directly under Favorites and the bookmarks bar, and under the Bookmarks Menu and Other bookmarks, and pairs items the same way inside folders it has paired.
Once items are paired, the app tracks them by the IDs it saved for both browsers.

Within corresponding parent folders, it first looks for a match with the same type, title, and URL. When that match is the only one on each side, the app pairs them even if other items share the title.
Among the remaining items, items of the same type with the same title or the same URL count as similar, and when a similar item is the only one on each side, the app pairs the two.
An item present on only one side becomes a candidate for addition to the other.

When either browser has two or more similar items in the same folder, the items can’t be matched.
For example, one browser may have two bookmarks with the same title and URL. Or one browser may have two bookmarks with the same title and different URLs, while the other has one bookmark with that title and a URL that differs from both.
Only items that can’t be matched are left out of sync, and the other items still sync. When a folder is left out, everything in it is left out too.
You can review these items with **Show Items…** under **Sync Scope**. Sync keeps running, so the menu bar icon does not change.

To get them matched, delete the duplicates in the browser when either browser has more than one item with the same type, title, and URL. Otherwise, change the items so that each browser has only one similar item. After the next read, they are paired on the next sync.
If you move a synced item into a folder that can’t be matched, sync is put on hold. Move the item out of that folder or clean up the duplicate folders.

### Comparing changes and conflicts

The app compares titles, URLs, parent folders, and order against the last state confirmed in both browsers.
A move between root pairs is also a move in the other browser. For example, an item moved from Favorites to the Bookmarks Menu in Safari moves from the bookmarks bar to Other bookmarks in Chrome.
Different root names and different positions at the top level are not differences.

When a pair has different URLs it becomes a URL conflict, and when it has different titles it becomes a title conflict. Sync is on hold until you choose which side to keep, and the value you did not choose does not remain on that item.
If two unrelated bookmarks were paired, before choosing, change the item's title in one browser (and also the URL if they share it) so that they are no longer similar, and read again. The pair is split, and each item is added to the other browser.
If a folder was deleted on one side and an item inside it was edited on the other, choose which side to keep for the whole folder.

**Needs Your Attention** groups unresolved conflicts by kind and shows their counts in the order you review them. The number of columns adapts to the window width.
Click **Choose…** to open a sheet that shows the first conflict not yet chosen: its kind, its position among the conflicts, and the Safari and Chrome versions in two columns.
Choosing **Use Safari** or **Use Chrome** above a column moves to the next conflict, and choosing the last one closes the sheet. **Later** closes the sheet without choosing, and clicking **Choose…** again picks up at the first conflict not yet chosen.
In an order conflict, items in both browsers line up on the same row, and items in a different position or in only one browser are marked. Runs of three or more items in the same order fold into one row, and **Show Full Order** shows every item.
The app keeps your choices when it rebuilds the sync contents unless the conflicting values change. Once you have chosen every conflict, you can change your selections using **Review Choices** or **Show Contents…** under **Changes to Review**.

Sync stops if a synced item moves outside sync scope, such as into Chrome mobile bookmarks.
In that case, or if several moves would make a folder contain itself, check the folders in the browsers and read again.

### Changes that apply automatically and changes that need approval

After the first sync, small changes with no deletions or conflicts apply automatically at scheduled reads.
The following changes are not written until you approve them.

- For deletions, click **Review Deletions** under **Changes to Review**. The button includes the number of deletions. Check the browser, path, and URL of each item, select the approval checkbox, and click **Done**. Once you see **Deletions approved**, click **Approve and Sync**. If the contents change, the app clears the checkbox and asks you to review the changes again.
- Large changes: at least 25 affected items in a browser, or at least 2 affected items that make up 10% or more of the items in sync scope before the change. Adding 2 or more items to a browser with no items in sync scope also counts. There is no checkbox; check the counts and click **Approve and Sync** (**Start Sync** for the first sync). **Scale of Changes** in the contents sheet shows, for each browser, the number of affected items, the number of items in sync scope before the change, the percentage, and why approval is needed again.
- Conflicts: as described in the previous section, choose which side to keep, then approve.

Sync stops after a failed read and while a sudden drop in items awaits confirmation.
While an approved sync waits, the status heading on the **Sync** page reads **Syncing…** and **Cancel Approved Sync** appears among the main actions. Clicking it cancels the approved sync, and the app makes the contents again.

### Write safeguards

Before writing, the app saves snapshots of both browsers and operation IDs in SQLite.
In Chrome, it creates an item with a temporary title and sets the final title only after a fresh read confirms the new item's ID.
If the connection drops, it compares the attempt record saved by the extension with a freshly read tree before continuing.
If it cannot confirm that an item was created, it stops resending to avoid duplicates. A mismatch between a browser's URL format and the plan also puts sync on hold.

If the app could not confirm a creation, clean up as follows.

1. Open the Chrome profile you sync, and check the item and temporary title shown in **Needs Your Attention**.
2. If an item with the temporary title remains, check whether it is the intended item, then set its final title in Chrome or remove items you do not need.
3. Click **Check…** in that item, enter in the sheet what you found or cleaned up, and click **Record Findings and Close Plan for Review**. The sheet closes once the findings are recorded.
4. Read both sides again with **Sync Now** in the menu and **Read and Send to App** in the Chrome extension, review the contents the app makes again, and click **Approve and Sync**.

The plan's operation IDs, attempt record, findings, and pre-apply backup stay in that sync's row on the **History** page.

### Writing to Safari

The app can write below Safari Favorites and the Bookmarks Menu. The decision to enable writing is recorded in the [P3 verification results and go decision](p3-safari-plist-verification.md#p3-verification-with-real-data-and-go-decision).

The app does not write to Safari while Safari is running.
When an approved sync is waiting for Safari to quit, choose **Quit Safari…** from the menu or the **Sync** page. Save any work in Safari and confirm with **Quit Safari** to request a normal quit. Choose **Keep Safari Open** to wait until you next quit Safari yourself.
When Safari quits, BookmarkBridge clears the waiting message, reads Safari again and asks the extension to check Chrome. It writes to Safari once that check confirms Chrome has not changed. Without a connected extension, the write happens at the extension's next check, within about 2 minutes.
After writing to Safari, the app asks the extension for the next check at once, and the changes to Chrome follow.

When writing, the app copies the original plist to `~/Library/Application Support/BookmarkBridge/Safari Backups/`, then replaces the plist, saving the bookmarks and `Sync.Changes` in one step.
The **History** page shows the results on the Mac, confirmed by reading both browsers again. Check iPhone and iPad on each device.

## Exclusion rules

### The Sync Scope page

Exclusion rules are on the **Sync Scope** page.
Click **Show Scope** on the **Sync** page to open this page.
The page shows three things, from the top.

- The same three counts as on the **Sync** page, showing items in scope, items excluded by rules, and unmatched items
- The folder pairs that sync: Favorites with the bookmarks bar, and the Bookmarks Menu with Other bookmarks, drawn in a Safari column and a Chrome column. Beside each pair is the number of its items that sync. When Chrome has two folders of a kind, a note and a count appear below the pairs. The note says that sync uses the ones saved to your Google Account and leaves out the items saved only on this device
- **Left Out of Sync**: an explanation, a note that you can leave items out by right-clicking them on the **Bookmarks** page, the list of exclusion rules, and the **URL or Domain** field

The counts cover the items in the synced folders, taken from the current sync contents.
A pair in both browsers counts once. Each unmatched folder counts as one entry. Click **Show Items…** to see the number of items inside. The roots themselves and Chrome items saved only on this device do not count.
The folder pairs are fixed and cannot be changed.
While there are no sync contents, the totals and the numbers for each pair and rule do not appear, and the page says that the counts appear once the contents are ready. This happens before Chrome is connected, while paused before **Check Current Contents** is clicked, while an approved sync waits, and while the contents are being made again.

Each row of **Left Out of Sync** shows a mark for the kind of rule, the rule's name, a description for its kind, how many items the rule leaves out, and **Sync Again**.
An item that two rules match counts under each rule. With no rules, the list says **No exclusion rules.**

### Adding and removing rules

To add a folder or bookmark rule, right-click the item on the **Bookmarks** page and choose **Don’t Sync**.
To add a URL or domain rule, enter it in the **URL or Domain** field and click **Add**.
To remove a rule, click **Sync Again** in the list, or right-click a row tagged **Not Synced** on the **Bookmarks** page and choose **Sync Again**.

Rules can be changed once Chrome is connected. They cannot change while an approved sync waits, so let the sync finish or cancel it first.
After a rule changes, the app makes the sync contents again, so approve the new contents with **Approve and Sync**. Automatic sync resumes once that sync completes.

### Kinds of rules

A folder rule names a root pair followed by folder names below it, and excludes the matching folders and everything in them.
For example, `Favorites / Bookmarks Bar / Work / Drafts` excludes `Drafts` inside `Work` directly under Favorites and the bookmarks bar in both browsers. Folders with the same names under the Bookmarks Menu and Other bookmarks are not excluded.
If several folders have the same path, all of them are excluded.
Choosing a folder on the **Bookmarks** page makes a rule with the root pair and folder names as that pane's browser has them.

Choosing **Don’t Sync** on a root makes a rule for the root pair, which leaves everything under it out of sync.
Use this to sync only Favorites and the bookmarks bar, or only the Bookmarks Menu and Other bookmarks.

A URL rule you type starts with a scheme, as in `https://example.com/private/*`.
It is case-sensitive and matches the complete stored URL, and `*` matches zero or more characters.
Right-clicking a bookmark and choosing **Don’t Sync** excludes all bookmarks with that exact URL in both browsers. Any `*` in the stored URL matches only a literal asterisk.
A domain rule matches the URL's host name in lowercase. `example.com` matches only that domain, and `*.example.com` matches subdomains such as `news.example.com`.

### How excluded items are handled

If a paired item matches a rule in one browser, both items are excluded.
If only one item of a newly paired pair matches a rule, both are excluded without a conflict, and the item that does not match is not added to the other browser either.
Excluded items stay in each browser, and their additions, updates, moves, reorders, and deletions do not sync.
If a plan would delete, move, or rename a folder that contains excluded items, the change is put on hold.

On the **Bookmarks** page, items that a saved rule matches appear in dimmed text with a **Not Synced** tag.
The tags come from matching the rules against each browser's latest read, so they also show while there are no sync contents (for example, while paused). When the two items of a pair have different names or URLs, only the one that matches the rule is tagged.
Exclusion rules are not applied inside items that can’t be matched, but items there that match a URL or domain rule are still tagged.

When you remove a rule, or an item no longer matches in either browser, the item returns to sync scope and is compared using the current state of both browsers.
If you added a copy in the other browser during the exclusion, the app looks for a match using the usual pairing rules.
The app never deletes the item in the other browser based on its state before it was excluded. An item left in only one browser becomes a candidate for addition to the other. If the values differ between the browsers, check the conflict in **Needs Your Attention**.
Items can disappear from a browser while they are excluded, and the app cannot tell what happened, so right after a rule is removed, every item present in only one browser becomes a candidate for addition.

## Editing bookmarks

### What you can do

On the **Bookmarks** page, the Safari and Chrome panes let you delete, reorder, and move items to other folders, and make new folders.
Editing works before the first sync starts, after it, and while paused. Removing items you do not need and sorting them into folders before the first sync lets you start syncing with the contents you want.
Renaming, changing URLs, and adding bookmarks are not available.

Right-clicking an item shows **Delete from Safari…** or **Delete from Chrome…**, and for a folder also **New Folder…**.
Before deleting, check the browser name, path, and URL or folder item count in the confirmation sheet. When the other browser has a matching item, the confirmation says what becomes of it. Before the first sync, that item comes back at the first sync. After the first sync starts, the next sync asks whether to delete it from the other browser too.
**New Folder…** asks for a name and adds an empty folder at the end of that folder. Spaces around the name are removed, and a name of only spaces cannot be used. A folder is made even if one with the same name exists.

To reorder or move items, turn **Show Differences Only** off, drag an item, and drop it between rows.
Folders open and close with the mark at the start of their row, and at first only the folder named after the browser is open.
When the row just above the gap is an open folder, the item goes first in that folder. Otherwise it goes right after that row, in the same folder. To place an item after a folder, close the folder before dropping.
Dropping a folder into itself, or an item where it already is, changes nothing. Items cannot be dropped into the other browser's pane.
While **Show Differences Only** is on, some siblings are hidden, so items cannot be dragged, but the right-click menu still works.

You can edit items below the roots that sync: Safari Favorites and the Bookmarks Menu, and the Chrome bookmarks bar and Other bookmarks.
When Chrome has two roots of a kind, only items below the one sync uses can be edited. The roots themselves cannot be deleted or moved, and only receive new folders and moved items.
The menu items cannot be chosen for items outside the roots or items Chrome does not let change. Dropping an item outside the roots changes nothing, and the top of the window says that items can be moved only within the folders that sync.

### Editing Safari

While Safari is not running, each Safari edit is written right away.
Before writing, the app copies the original plist into `Safari Backups/`. If the Safari file changed since it was last read, nothing changes; the app reads Safari again and asks you to try again.
When the extension is connected, the app asks it to check Chrome right after the write.

While Safari is running, the app leaves the file as it is and holds the edit, one at a time, inside the app. It does not report this as a failure.
The Safari pane describes the pending change and offers **Quit Safari…** and **Cancel Change**. It shows the original bookmarks until Safari actually quits.
While the edit is held, neither browser can be edited. The app also makes no sync contents, no sync can be approved, and extension checks do not move sync forward.
The status line reads **Will write to Safari when you quit it** while sync is on, and keeps showing its current state while paused or before the first sync starts.

When the app notices that Safari quit, it writes the held edit and asks the extension to check. The steps and checks for the write are the same as for an edit made while Safari is not running.
If Safari still looks open at that moment, the edit stays held, and the app tries to write it at its check about every two minutes.
If the Safari bookmarks changed while the edit was held, the app drops the edit without writing it and shows why at the top of the window.
**Cancel Change** drops the held edit, leaves Safari unchanged, and lets sync continue. The app keeps the held edit only in memory, so quitting the app discards it.

### Editing Chrome

Each Chrome edit is written at the extension's next check.
The app asks the extension to check as soon as it accepts the edit, so the edit is written within seconds when the extension is connected, and within about 2 minutes otherwise.
Until the write finishes, the Chrome pane shows **Writing the change to Chrome…** below its header. Meanwhile, neither browser can be edited, the app makes no sync contents, and no sync can be approved.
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

### When editing is unavailable

Bookmarks cannot be edited in the following cases. The menu items cannot be chosen, items cannot be dragged, and the reason appears below the pane's header.

- An approved sync remains
- The browser's read is waiting for confirmation after a large drop, or it failed (confirm it on the **Sync** page)
- The browser has not been read yet, or its roots cannot be identified
- Chrome is not connected, or no read has arrived from the extension within 5 minutes
- A Chrome write has not finished
- An edit is waiting for Safari to quit

When the app is busy with another task, such as a Chrome check, nothing changes, and the app asks you to try again once the current task finishes.

### Edits and sync

An edit only changes the browser's bookmarks. It does not change the sync rules, approvals, or exclusion rules.
After a write, the app makes the sync contents again from the new read. Deleting a folder with many items does not hold the read for confirmation.
Before the first sync, an item removed from one browser comes back at the first sync if the other browser still has it.
After the first sync starts, the next sync treats an edit as a change in that browser. A deletion becomes a deletion in the other browser too, so **Changes to Review** asks you to approve it. Reorders, moves, and new folders carry over to the other browser under the usual rules.
**Sync Log** on the **History** page records only the browser and the kind of change for each edit result and failure.

### Deleting from both browsers

**Delete from Both Browsers…** appears only for an item that the current sync contents pair with an item in the other browser.
Before the first sync, the pairs come from the first sync's contents. When there are no sync contents (for example, while paused before **Check Current Contents** is clicked), it does not appear.
Check both paths and URLs in **Confirm Deletion**, then click **Delete from Both Browsers**. A warning appears if the titles or URLs differ. For folders, the sheet shows the number of items inside each copy. If the app reads different bookmarks in either browser during confirmation, it cancels the deletion.

The app first makes sure Chrome can take the deletion, then deletes the item from Safari, and then writes the deletion to Chrome at the extension's next check.
If the Safari deletion fails, neither browser changes. While Safari is running, the deletion is not held; nothing changes, and the app asks you to try again after quitting Safari.
If writing to Chrome stops after the item was deleted from Safari, the app names the item and asks you to delete it in the Chrome pane with **Delete from Chrome…**.
An item deleted from both browsers does not appear in the first sync's contents before the first sync. After the first sync starts, the next sync finds both browsers matching without asking you to approve a deletion.

### Leaving items out with the right-click menu

Right-clicking a root that syncs or an item below it shows **Don’t Sync**, also while **Show Differences Only** is on.
The rules added this way also appear in the list of exclusion rules on the **Sync Scope** page. What each rule matches is described in [Kinds of rules](#kinds-of-rules).
Right-clicking a row tagged **Not Synced** shows, in place of **Don’t Sync**, one item for each rule that leaves the row out, which removes that rule.
On the item a rule matches it reads **Sync Again**, and on an item inside a matching folder it reads **Sync “<rule name>” Again**. Choosing the latter brings the whole folder back into sync.

**Don’t Sync** and **Sync Again** cannot be chosen in these cases.

- Chrome is not connected yet, so no sync scope has been saved
- The app was connected to another profile or extension, and the new sync scope has not been saved yet (for example, while paused)
- An approved sync remains
- The app is busy with another task

**Don’t Sync** also cannot be chosen for an item that the current sync contents can’t match, or an item inside one. The menu says why.

## Pausing and running in the background

Once sync has started, turning the switch off or choosing **Pause Sync** from the menu pauses sync. The pause stays in effect across app restarts.
While paused, the app sends no sync writes and does not read Safari on schedule, so it makes no sync contents. Editing on the **Bookmarks** page still works while paused.
Commands already sent can still run after the pause, so check the **History** page and the state of Chrome.

While paused, **Check Current Contents** on the **Sync** page reads Safari again. **Contents to Sync When Resumed** shows change counts for each browser. If conflicts or changes to fix prevent those counts from being calculated, it shows the number of each issue instead.
**Show Contents…** lists the changes and their scale. You can check ID differences from the baseline even when change counts are unavailable. These contents cannot be approved, and the sheet has no buttons for choosing conflicts.
Pausing marks the Chrome read as stale, so until the next read arrives, the page says it is waiting below the heading. When the extension is connected, clicking **Check Current Contents** makes the app ask it to check Chrome at once, so the read arrives within seconds; otherwise it arrives at the extension's next check, within about 2 minutes.

To resume, turn the switch on or choose **Resume Sync** from the menu, and wait for both browsers to be read. When the extension is connected, the app asks it to check Chrome at once.
The switch also appears while paused, so if you paused before the first sync, you can resume there too. After resuming, if the sync scope is not the current connection's, the first sync appears once both browsers are read.
To read Chrome again and resume sync, Chrome must be open with the extension running.

When the Mac wakes from sleep, the app stops comparing. It reads Safari again unless sync is paused.
If sync is not paused and the extension is connected, the app asks it to check Chrome at once, and the extension reads the full tree again. When it is not connected, Chrome is read again on a bookmark change after waking or at the extension's next check, within about 2 minutes.
When Safari access or the Native Host connection comes back, scheduled reads read both sides again.
Once a fresh read confirms the result of the last operation, the running plan continues. Conflicts or writes whose results cannot be confirmed put it on hold.

Open at login is off by default. Place the app in a fixed location, then turn on **Open at Login** on the **Settings** page.
The switch reflects the `SMAppService.mainApp` registration status. Only when macOS needs your approval, the app cannot be found, or registration fails, an explanation and **Open Login Items Settings** appear below the switch, where you can check the approval status.

## Recovering from a backup

### Save the latest reads

In **History**, open **Backups**, check both browsers’ read times and item counts, and click **Save a Copy…**. You can also do this in **Changes to Review** before starting the first sync. Both reads must be fresh. If **Check Current Contents** appears while sync is paused, click it to refresh both reads.

Pausing sync also stops scheduled Safari reads. While paused, clicking **Save a Copy…** reads Safari again and cancels the export if that read fails. The copy uses the latest Chrome bookmarks received from the extension.

The app captures both browsers’ bookmarks, including excluded items, before the destination picker opens. The app creates a dated folder containing `safari.html`, `chrome.html`, `safari.json` and `chrome.json`. These manual copies do not count toward the automatic backup limit.

### Backup retention

Backups store snapshots of the full trees of both browsers before changes are applied in SQLite, and the app normally keeps the last 30 versions.
When the total exceeds 100 MiB, the app deletes the oldest completed records first.
It never deletes evidence for running plans or for operations whose outcome is unresolved, so more than 30 versions can remain. If the protected records alone reach the limit, the app stops new backups and approvals.
This limit applies to the SQLite snapshots. The plist from before each Safari write is saved separately in `Safari Backups/`.

### Recovery steps

Open **Backups** in **History**.
**Automatic Backups Before Sync** lists the times of the pre-sync reads. Choose **Show Details…** to review the changes in a sync.

1. Finish or cancel pending syncs and edits, then choose **Pause Sync**. Check the results of any operations already sent. If you cannot tell whether an item was created, record your findings and close the plan for review.
2. For an automatic backup, click **Export Backup** next to the date you want. Choose where to save the same four files as a manual copy, plus the sync record in `journal.json`. If you already have a manual copy, you can use its folder directly.
3. Import `safari.html` or `chrome.html` with the standard import of the browser you are recovering. The file holds the browser's full tree, and importing adds items, so sort out what to keep and remove duplicates in the browser.

Do not replace Safari's `Bookmarks.plist` directly with a backup.

### Resuming sync after recovery

Browsers can assign new IDs to items when importing, so review the sync contents before resuming.
Even when a name and URL match, a changed ID can appear in the sync contents as a deletion and an addition.

1. Keep sync paused and choose **Review Before Resuming** in **History** → **Backups**. BookmarkBridge opens **Sync** and waits for new reads from both browsers before showing what would sync. Sync stays paused. If a read needs confirmation, check how many items disappeared in **Needs Your Attention**, and if the cleanup was intended, click **Confirm Deletion and Save Backup Before Read**.
2. Click **Show Contents…** in **Contents to Sync When Resumed** to open a sheet, and review **ID Differences from the Baseline** and the changes to both browsers. If recovered items got new IDs and would cause changes you do not want, keep sync paused.
3. **ID Differences from the Baseline** lists, for each item, the browser, title, ID, and URL, marked either **ID absent from baseline** or **Baseline ID missing from latest read**. An item with the same title and URL under both marks received a new ID on import, and is planned as a deletion and an addition in the other browser. There is no way to rebuild the sync baseline and pair items again from a first sync. After resuming, check contents with deletions in **Changes to Review** before approving them, and if they include deletions you did not intend, do not approve them and pause sync again.
4. If the changes look right, turn the switch on or choose **Resume Sync** from the menu. If you closed a plan for review, review the contents the app makes again and click **Approve and Sync**.

## The History page

### Sync Log

**Sync Log** shows sync rows and event rows in one list, newest first.
Rows appear under **Today**, **Yesterday**, or the date for earlier days. When nothing has been recorded, one line says there has been no sync yet.

A sync row stands for one approved sync, including a sync that started automatically because its changes were small.
The row shows the time, the status, and the number of changes for each browser. The status is one of the following five.

| Status                 | Meaning                                                                                                                                                                                       |
| ---------------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| **Sync finished**      | The results were confirmed in both browsers and the sync is done                                                                                                                              |
| **Waiting to sync**    | The sync is approved and continues at a Chrome extension check: within seconds when connected, otherwise within about 2 minutes. A sync waiting for Safari to quit continues when you quit Safari |
| **Stopped**            | The sync is approved but is not moving because of a failure or an unverified item creation in Chrome                                                                                          |
| **Cancelled**          | The approved sync was cancelled                                                                                                                                                               |
| **Checked and closed** | The findings about an item creation in Chrome were recorded and the sync was closed                                                                                                           |

Clicking **Show Details…** on a sync row opens a sheet with why it stopped, its changes, and its steps from approval to verification, each with its time.
The same sheet has **Export Backup** and **Details**. **Details** shows the reasons changes were held, the plan ID, operation IDs, and the time of the pre-apply read.

An event row describes, in one line, an event that belongs to no sync, and does not show a plan ID.
Examples are preparing a first sync, pausing and resuming, failed reads, reads awaiting confirmation, and deletions or conflicts awaiting approval. Events of a sync whose approval failed, or whose record was removed by the retention limit, also appear as event rows.
When the same event happens several times in a row on the same day, it appears once with the number of times and when it first happened.
The app does not record when a read starts or succeeds, or when it makes sync contents. Such events recorded by earlier versions do not appear in the list either.

### Browser Changes

The **Browser Changes** tab compares the last two successful reads of the same browser and profile, and shows additions and updates, moves and reorders, and deletions.
When an item was edited and moved at the same time, both changes appear.

### What the event record keeps

The event record stores the time and kind of each event, and depending on the event, the browser, counts, a reason the app classified, and a plan ID.
It does not store bookmark titles, URLs, domains, folder paths, extension installation IDs, item IDs, raw error text, or findings you entered by hand.
The latest 5,000 events are kept in SQLite on this Mac, and older ones are deleted when the limit is exceeded. They remain after the app restarts.
Records of approved syncs and backups contain the titles and URLs needed for recovery.

## Data storage

The app keeps its data in the user-only folder `~/Library/Application Support/BookmarkBridge/`, and only the app writes to the database.

- `observations.sqlite`: the database, stored with GRDB and SQLite WAL mode. It holds UUIDs assigned to each combination of browser, profile, and external ID, along with the previous and latest observations. It also holds the browsers that sync, exclusion rules, the mapping of synced items, the sync baseline confirmed in both browsers, approved plans, the journal with operation IDs, snapshots of both browsers right before changes were applied, and the event record
- `Acquisition Backups/`: HTML of the previous observation, saved when you confirm a read in which many bookmarks disappeared
- `Safari Backups/`: the original plist, copied before each Safari write

The SQLite data and exported backups contain bookmark titles and URLs.
The Chrome connection (the profile's folder name and the extension installation ID) and whether sync is paused are kept in the app's settings. Chrome reads are kept separately for each connected extension installation.
The Chrome extension keeps its installation ID and the records and results of its write attempts in Chrome.
Each time the app starts from under `Applications`, it places the Chrome registration `~/Library/Application Support/Google/Chrome/NativeMessagingHosts/com.mjun0812.bookmarkbridge.json`.
