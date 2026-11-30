# BookmarkBridge

[Japanese](README_ja.md)

BookmarkBridge is a macOS menu bar app that compares Safari and Chrome bookmarks and syncs all bookmarks in both browsers. It can add, update, move, reorder and delete folders and bookmarks. Once Chrome is connected and both browsers are read, the **Sync** page shows the first sync. Sync starts when you review it and click **Start Sync**. Conflicts, deletions and large changes are reviewed before they sync.

Comparison, backups, and sync run locally on your Mac. If a sync is interrupted, the app reads both browsers again and checks what happened against the saved sync record before continuing.

## Display language

The Mac app follows the app language in macOS. The Chrome extension follows the Chrome display language. Both support Japanese and English, with English as the fallback. After changing the language, restart the app or Chrome. Bookmark titles and folder names retain their original wording.

## Build and run

Build the app from source. The Chrome Native Host is built into the app at `BookmarkBridge.app/Contents/MacOS/BookmarkBridgeNativeHost`. The Xcode project targets macOS 14 or later. Manual testing used macOS 27.2.1 and Xcode 27.2 on Apple Silicon. The first build requires an internet connection so Swift Package Manager can fetch GRDB 6.29.3. To connect Chrome, you also need Google Chrome.

Choose a permanent location for the repository before building. Chrome loads the extension from its `ChromeExtension/` folder. After building, copy the app under `~/Applications` or `/Applications` before you open it. The app registers its Native Host with Chrome only when you open it from one of these locations. The examples use `~/Applications/BookmarkBridge/`.

```sh
git clone https://github.com/mjun0812/BookmarkBridge.git
cd BookmarkBridge
xcodebuild -project BookmarkBridge.xcodeproj -scheme BookmarkBridge \
  -configuration Debug -destination 'platform=macOS' \
  -derivedDataPath .build/DerivedData -onlyUsePackageVersionsFromResolvedFile build
```

You can also open `BookmarkBridge.xcodeproj` in Xcode and run the shared `BookmarkBridge` scheme. The remaining commands use the build output directory above. The app uses ad hoc signing for local development and runs without App Sandbox.

## First connection

1. Quit any running instance of BookmarkBridge. Run the following from the repository root to place the app in `~/Applications/BookmarkBridge/`.

   ```sh
   products="$PWD/.build/DerivedData/Build/Products/Debug"
   install_dir="$HOME/Applications/BookmarkBridge"
   mkdir -p "$install_dir"
   ditto "$products/BookmarkBridge.app" "$install_dir/BookmarkBridge.app"
   ```

2. Launch the installed `BookmarkBridge.app` without arguments. When it starts, the app registers itself with Chrome, so you do not need to register anything in Terminal. Choose **Open BookmarkBridge** from the menu to open the window, and check the Safari read status at the top of the **Sync** page.

   If reading Safari fails with a permission error, an access guide window opens automatically and shows how to grant Full Disk Access. In the access guide, click **Open Full Disk Access Settings** and turn on `BookmarkBridge` in the list. If it is not in the list, click the add button (+) and add the installed `BookmarkBridge.app`, which **Show in Finder** reveals. Within a few seconds of granting access, the access guide shows that access is confirmed and Safari is read again. The access guide then closes by itself. If it does not change, click **Restart BookmarkBridge** in the access guide. After you close the access guide, you can reopen it from the status line in the menu, or from **Allow Access to Safari Bookmarks** in **Needs Your Attention** on the **Sync** page, while the permission error remains.

3. Open `chrome://extensions` in the Chrome profile you want to sync. Enable **Developer mode**, choose **Load unpacked**, and select the repository’s `ChromeExtension/` folder. The extension contacts the app as soon as it is loaded.
4. In the app, choose **Open BookmarkBridge** from the menu to open the window. Within seconds, the app finds the Chrome profiles that have the extension.
   When only one profile has the extension, the app opens a tab in that profile in Chrome to connect. Once connected, the tab closes on its own.
   When two or more profiles have it, **Needs Your Attention** on the **Sync** page lists the profiles by name. Click **Sync with This Profile** for the profile you want to sync.
5. Once connected, the extension sends the Chrome bookmarks to the app. After that, the extension keeps a connection open to the app, and the app asks it to check Chrome as soon as it accepts the connection. The app reads Safari when it starts and about every two minutes.
   The connection is ready when the top of the **Sync** page shows a check mark and an item count for both browsers.
   To send them without waiting for the app to ask or for the extension’s next check, open the extension in the connected profile and click **Read and Send to App**.

If you cannot connect, check the read status and **Needs Your Attention** on the **Sync** page. If the app gets no reply about 10 seconds after opening Chrome, it opens Chrome again. If it still gets no reply after opening Chrome three times, **Needs Your Attention** shows **Could not connect to Chrome** with **Connect Again**. Check on `chrome://extensions` in the chosen profile that the extension is on, reload it, and click **Connect Again**. If it still does not connect, open BookmarkBridge again from the `Applications` folder. If Chrome fails to update, verify that the app is open and that the extension is loaded in the profile chosen under **Chrome Connection** on the **Settings** page. While the app is not running, the extension tries to connect again about every 30 seconds, so a Chrome read arrives within about 30 seconds of opening the app. If **Needs Your Attention** shows **BookmarkBridge is not registered with Chrome**, follow its description.

### Reconnect after an update or move

If you are updating from an earlier version that synced one folder you chose in each browser, first make sure no approved sync plan is still waiting to run. A remaining plan prevents the first sync from starting after the update.
If the **History** page shows a sync marked **Waiting to sync** or **Stopped**, let it finish or cancel it. To cancel it, click **Cancel Approved Sync** on the **Sync** page.
A plan whose write result is awaiting verification cannot be cancelled. Refresh both browsers to let it continue.
If item creation in Chrome cannot be verified, **Needs Your Attention** shows **Check the item created in Chrome** instead of the cancel button. Click **Check…** in that item to open a sheet, enter what you found in Chrome under **Findings from Chrome**, and click **Record Findings and Close Plan for Review**.
The folder pair, sync baseline, and exclusion rules from the earlier version are not carried over. After the update, once both browsers are read, the **Sync** page shows the first sync; review it and click **Start Sync**.

When you update to the version in which the app chooses the Chrome profile from an earlier version, update the app and the extension together. Before the update, let any approved sync finish or cancel it. The Chrome reads, sync baseline, and exclusion rules saved by the earlier version are not carried over. After the update, choose the Chrome profile again and start from a first sync. If an approved sync remains when you update, **Needs Your Attention** shows **A sync from the previous connection remains**, and the app does not connect to Chrome. Click **Cancel Approved Sync** in that item to cancel it, even while its write result awaits verification, and the app then connects to Chrome. Changes the sync already wrote appear in the next first sync as the current state of both browsers. If Chrome still has an item with a temporary title that starts with `BookmarkBridge pending`, it also appears in the first sync, so check it and clean it up in Chrome.

Quit the app before replacing the app under `Applications` with a new build. If the new build is in the same place, the Chrome registration still works. Reload the extension on `chrome://extensions` in the relevant profile after updating it. If you moved `ChromeExtension/`, load it from the new location. If Safari reports a permission error after an update or move, follow the access guide to check Full Disk Access for the current app and restart it.

If you move the app to another place under `Applications`, open it again there. The app updates the Chrome registration to point to the moved app. The app also replaces a Chrome registration that an earlier version created in Terminal the first time it starts. After that, a Native Host that an earlier version placed apart from the app, such as `~/Applications/BookmarkBridge/BookmarkBridgeNativeHost`, is no longer used, and you can delete it.

After the update or move, launch the app and repeat step 5 to check the connection.

## Reading Safari

While sync is not paused, the app reads `~/Library/Safari/Bookmarks.plist` about every two minutes and when the Mac wakes. While sync is on, **Sync Now** in the menu reads the file right away. When the extension is connected, **Sync Now** also starts a Chrome check right away. While sync is paused, **Check Current Contents** on the **Sync** page reads it. The app compares file size, modification time, and file number before and after the read.

If access is missing, the app shows it in the menu bar status line and in **Needs Your Attention** on the **Sync** page, and opens the access guide with the steps to grant access. Safari uses a private plist format. When the app encounters unknown items, it pauses comparison updates until it can read the input successfully.

## Connecting Chrome

BookmarkBridge works with one Chrome profile at a time. Load `ChromeExtension/` unpacked in Developer mode without the Chrome Web Store. The extension requires Chrome 134 or later. When you click a button in the extension to read bookmarks, it calls `getTree()`. The data reaches the app through the Native Host and a UNIX socket restricted to the current user.

The extension also reads the full tree at startup, when bookmarks change, and on an alarm about every two minutes. Reads and writes run serially, and overlapping change events are combined. **Read and Send to App** reads the bookmarks. **Check and Apply Sync** reads them and checks for sync changes. The extension uses the bookmarks API to apply changes from approved plans or plans that qualify for automatic sync.

When the extension starts, it opens a connection to the app with `connectNative` and keeps a connection open. While it is open, the Native Host keeps running and the extension does not stop. The app uses this connection only to ask the extension to check Chrome. Reads and sync checks still go one message at a time, as before. The app asks at these times: right after it accepts the connection; when you approve a sync or choose **Sync Now** from the menu; when a Safari read finds changed contents; when Safari quits; when an extension check has written a sync to Safari; when sync resumes from a pause or the Mac wakes; and when you click **Check Current Contents** while sync is paused. The extension checks at once, and sync continues within seconds. When the connection closes, such as when the app quits, the extension connects again after about 30 seconds. While it is not connected, sync waits for the extension’s next check, within about 2 minutes. The alarm check about every two minutes continues while connected too. The extension in a profile the app does not sync with does not keep a connection. It remembers that it was not selected until Chrome quits and does not connect again in the meantime.

The extension ID is `hgimejephbekmgjfehlmgafofnamihog`. The Native Host name is `com.mjun0812.bookmarkbridge`. Each time the app starts from under `~/Applications` or `/Applications`, it places `com.mjun0812.bookmarkbridge.json` in the per-user location of standard Google Chrome, `~/Library/Application Support/Google/Chrome/NativeMessagingHosts/`. The registration points to the Native Host inside the app that started and restricts `allowed_origins` to that extension ID. The app leaves a registration with the same contents as it is and replaces one with different contents. Chrome reads the registration each time the extension contacts the app, so the extension connects at its next contact without restarting Chrome. The app does not register with browsers other than standard Google Chrome, such as Chrome Beta, Chrome Canary, or Chromium. The P0 test extension shares the ID. Load the product extension and the P0 extension in separate profiles.

The app reads profile names from `Local State` in Google Chrome’s user data folder, `~/Library/Application Support/Google/Chrome`. It reads `Secure Preferences` and `Preferences` in each profile to find whether the extension is there. It reads them again every 10 seconds until Chrome is connected, and after that about every two minutes and when the **Settings** page opens. Other Chrome channels, such as Chrome Beta, and other Chromium-based browsers are not supported. When the files are missing or cannot be read, **Needs Your Attention** shows the reason. When no profile has the extension, it shows how to add it.

The app pairs with the extension in the chosen profile by opening a page. The app makes a one-time token and has Chrome open the extension’s pairing page in that profile. Only that profile’s extension receives the token from the page, and it sends the token back to the app with its installation ID. The app saves that profile and installation ID as the Chrome connection in its settings, which keeps it across restarts. The app neither accepts nor records in **History** what other installations of the extension report. The extension popup in such a profile says that the profile is not the one BookmarkBridge syncs with.

If Chrome policy restricts Developer mode or Native Messaging, check with your administrator.

### Several profiles

When two or more profiles have the extension, click **Sync with This Profile** for the profile to sync, either in **Needs Your Attention** on the **Sync** page or under **Chrome Connection** on the **Settings** page. The list shows the profile names you gave in Chrome. Profiles that share a name show their folder name after it. Choosing another profile after connecting asks you to confirm first. A different profile starts again from a first sync, and exclusion rules are not carried over.

The extension runs only while its profile is open in Chrome. When the synced profile’s extension has not reported while another profile’s extension has, or when the chosen profile is gone from Chrome, **Needs Your Attention** shows **No word from the synced Chrome profile**. The app never switches profiles on its own, and the menu bar icon does not change for it. Opening the synced profile in Chrome clears it. If you reinstalled the extension or made the profile again, click **Reconnect** in that item or under **Chrome Connection**. When the same extension replies, sync continues as it is. When a new extension replies, sync starts again from a first sync. **Chrome Connection** shows which of the two happened in one line. While an approved sync remains or sync is processing, the profile cannot be changed.

## Menu bar and Needs Your Attention

The menu bar menu has a status line and four items: **Open BookmarkBridge**, **Sync Now**, **Pause Sync**, and **Quit**. The status line shows only the most urgent matter. When something needs you, it shows that. Otherwise it shows whichever applies of **Sync is paused**, **Sync is off**, **Waiting for Chrome**, **Syncing…**, **Will write to Safari when you quit it**, and **Synced · Last sync** with the time. When something needs you, the menu bar icon changes from the book to a warning sign. Clicking the status line then opens the **Sync** page, or the access guide when Safari needs access. The icon stays the same while the app waits for Chrome, while a write waits for Safari to quit, while BookmarkBridge is not registered with Chrome, before the first sync starts, while sync is paused or off (including when it stopped because the Chrome folders to sync changed), while the synced Chrome profile has not reported, and when the only matter is items that can’t be matched. **Last sync** in the app is the last time the app confirmed that both browsers match, including checks that found nothing to change.

**Open BookmarkBridge** opens the **Sync** page. **Sync Now** reads Safari again and, when the extension is connected, starts a Chrome check right away. When it is not connected, syncing with Chrome waits for the extension’s next check, within about 2 minutes. **Sync Now** is available only while sync is on. The third item reads **Pause Sync** once sync has started and **Resume Sync** while sync is paused. **Pause Sync** and **Resume Sync** flip the same switch as the **Sync** page. Before the first sync starts, the menu has no third item. Review the first sync on the **Sync** page, which **Open BookmarkBridge** opens.

The **Sync** page shows only the following, from the top.

- The status heading: the same words as the menu bar status line in large type, with a short note on what to do below it and the read status of both browsers. The note says that sync writes nothing while it is paused, that the app is connecting to Chrome or waiting for word from the extension, why approval cannot be given yet or what approval writes, how to check what needs you, that changes sync at Chrome’s next check, or that the app writes to Safari when you quit it.
- The main actions, beside the heading: whichever of the switch, **Cancel Approved Sync**, **Check Current Contents** while paused, and **Start Sync** or **Approve and Sync** apply. The switch appears only once the first sync has started and while sync is paused.
- After **Check Current Contents** while paused, the **Contents to Sync When Resumed** line.
- The **Needs Your Attention** list. When nothing is listed, the heading does not appear either.
- The **Sync Scope** line: the numbers of items that sync and that are left out, a thin two-colored bar, and **Show Scope**, which opens the **Sync Scope** page.

The list orders the matters that need you by priority, one line each. Each item has a mark, a title, a short summary, and either the action you can take there or a button that opens the details. Reasons and steps are shown in full and wrap.

1. BookmarkBridge could not start
2. Safari needs access, or Safari can’t be read
3. The Chrome connection (Chrome profiles can’t be read, a sync from the previous connection remains, the app could not connect, the extension needs adding, a profile needs choosing, or the synced profile has not reported)
4. The Chrome extension needs checking (a failed read or a needed reload)
5. BookmarkBridge is not registered with Chrome (the app was opened from outside `Applications`, or the registration file could not be written)
6. A read in which many bookmarks disappeared
7. An item creation in Chrome that could not be verified
8. A failure that stops sync, such as a synced item moved outside sync scope
9. The root folders cannot be identified
10. The Chrome folders to sync changed (**Start a New First Sync** starts again from a first sync)
11. Conflicts to choose and changes to fix before sync
12. Deletions to review, the first sync to review, and other approvals
13. Items that can’t be matched

Waiting for Safari to quit needs nothing from you, so it is not listed. While an approved sync waits for Safari to quit before writing to it, the status line shows **Will write to Safari when you quit it**, and the note says that quitting Safari writes the changes at once and sync continues.

When a read fails, the app drops guidance left from earlier sync checks and shows the read failure first. Conflicts, the first sync’s contents, contents to approve, deletions, items that can’t be matched, and unverified creations in Chrome open in a sheet from the item’s button: **Choose…**, **Show Contents…**, **Show Deletions…**, **Show Items…**, or **Check…**. A long sheet scrolls inside itself. The profile list stays below its item, because choosing a profile is the action itself.
If the contents change while a sheet is open, for example after a read, and the app makes them again, the sheet stays open and shows **Updating the contents…**, then shows the new contents if they still hold what the sheet is about. The sheet closes when the app will not make the contents again, such as after a pause, a stale Chrome read, or a failed read, and when the new contents no longer hold what the sheet is about.
The single approval button sits among the main actions of the **Sync** page and approves the contents as a whole. When it cannot be clicked yet, the reason appears in the short note under the status heading.
When both browsers match, the status heading reads **Synced · Last sync** with the time.

When one of your actions fails, such as adding an exclusion rule or approving changes, the reason appears at the top of the window. It disappears after your next successful action or when you close it. Successful actions show no message.

## Viewing and comparing bookmarks

The app shows a short read status for each browser at the top of the **Sync** page and in the page headers on the **Bookmarks** page. After a successful read, it shows a check mark, the item count, and the time of the last read. When a browser cannot be read, it shows **Can’t read**, and **Needs Your Attention** on the **Sync** page explains why. The time alone does not tell whether the browser is still running or whether cloud sync has finished. A clock icon means the app shows the tree saved before it restarted. Comparisons become available after a successful read. During a refresh or after an error, only the saved tree is available.

If more than five minutes pass without a successful Chrome read, the app marks it as awaiting refresh at the next scheduled check. When a scheduled read finds identical data, the app keeps the previous changes and sync contents and updates the observation time.

The window switches between five pages in the sidebar. It opens on the **Sync** page.

| Page      | What it shows                                                                                                                                                                                                       |
| --------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Sync      | The status heading with a short note, the read status of both browsers, the main actions (the switch, **Start Sync** or **Approve and Sync**, and others), **Needs Your Attention** with one line per item, and a one-line summary of the sync scope. Conflicts, sync contents, deletions, and other details open in sheets. |
| Sync Scope | The counts, the folder pairs, the number of Chrome items saved only on this device, and **Left Out of Sync**, with the exclusion rules and the **URL or Domain** field. |
| Bookmarks | The last successful read from each browser, including original order and duplicates. **Show Differences Only** narrows both trees to the items that differ between the browsers. Items in both browsers can be deleted, reordered, and moved, and new folders made. |
| History   | Two tabs. **Sync Log** is one list of sync rows and event rows, newest first. **Browser Changes** shows additions, updates, moves, reorders, and deletions between the last two successful reads for the same browser and profile. |
| Settings  | The Chrome connection and **Open at Login**. |

On the **History** page, plan IDs and operation IDs appear under **Details** in the sheet that **Show Details…** opens from a sync row. On the **Settings** page, the extension installation ID always appears under **Chrome Connection**. On the **Sync** page, the operation ID appears in the sheet for checking a creation in Chrome, and the share of items a change affects appears in the contents sheet. Backup retention appears at the top of **Sync Log** on the **History** page. ID differences from the baseline appear in the contents sheet for the contents made by **Check Current Contents** while sync is paused.

The first read establishes the starting point and shows no changes. When an item changes and moves, both appear in **Browser Changes**. The sync contents on the **Sync** page show which items match and where changes would apply.

**Show Differences Only** is available once both browsers have been read successfully in this session. When it is on, both trees show only the items that differ between the browsers and the folders that contain them. Safari Favorites and the Chrome bookmarks bar, and the Safari Bookmarks Menu and Chrome Other bookmarks, count as the same place, so different root names are not differences. The app counts the items that share a folder path, title, and URL, and an item differs when the counts differ. Each differing item is marked **Safari only** or **Chrome only** when the other browser has none, or shows the count in each browser otherwise. Differing rows are colored as changes seen from the browser chosen in **Base Browser** next to the switch, which starts at Safari. Items only in the base browser are red with a minus sign, items only in the other browser are green with a plus sign, and items in both browsers with different counts are yellow. Switching the base swaps red and green. Folders that only contain differing items stay uncolored. The comparison does not infer item identity or sync direction. Order is not a difference; turn the switch off to compare order on the **Bookmarks** page.

Comparison updates pause when all previously present URLs disappear or when the app detects malformed data, unknown items, or missing protected roots. Even after a successful read, the app asks for confirmation if at least 25 items disappeared or if the count exceeds `max(2, previous item count / 10)`, using integer division. It keeps the last successful observation while waiting for confirmation.

Check **Needs Your Attention** on the **Sync** page to see how many items disappeared from the browser and from the synced bookmarks. If the deletion was intentional, click **Confirm Deletion and Save Backup Before Read**. This saves the previous observation as HTML under `Acquisition Backups/` in `~/Library/Application Support/BookmarkBridge/`. The app then makes the sync contents again from the new read. Use the browser’s standard import to recover from the HTML backup.

### Editing bookmarks

On the **Bookmarks** page, the Safari and Chrome panes let you delete, reorder, and move items and make new folders. Editing works before the first sync starts, after it, and while sync is paused. Removing unneeded items and sorting them into folders before the first sync lets you start sync with the contents you want. Renaming, changing URLs, and adding bookmarks are not available.

Right-clicking an item shows **Delete from Safari…** or **Delete from Chrome…**, and for a folder also **New Folder…**. A deletion asks for confirmation first, and for a folder it shows how many items the folder holds. When the other browser has a matching item, the confirmation also says what becomes of it. Before the first sync, the item comes back at the first sync. After the first sync starts, the next sync asks whether to delete it from the other browser too. **New Folder…** asks for a name and adds an empty folder at the end of the folder. Spaces around the name are removed, and a name of only spaces cannot be used. A folder is made even when one with the same name exists.

To reorder or move items, turn **Show Differences Only** off, drag an item, and drop it between rows. Folders open and close with the mark at the start of their row. At first, only the folder named after the browser is open, and the folders inside it are closed. When the row just above the gap is an open folder, the item goes first in that folder. Otherwise, it goes right after that row, in the same folder. To place an item after a folder, close the folder before dropping. Dropping a folder into itself, or an item where it already is, changes nothing. Items cannot be dropped into the other browser’s pane. While **Show Differences Only** is on, some siblings are hidden, so items cannot be dragged, but the right-click menu still works.

Only the items below the roots that sync can be edited: Safari Favorites and the Bookmarks Menu, and the Chrome bookmarks bar and Other bookmarks. When Chrome has two roots of a kind, only the one sync uses can be edited. The roots themselves cannot be deleted or moved, and only receive new folders and moved items. The menu items cannot be chosen for items outside the roots or items Chrome does not let change. A drop that would place an item outside the roots changes nothing, and the top of the window says that bookmarks can be moved only within the folders that sync.

Each Safari edit is written at once while Safari is not running. Before writing, the app copies the original plist into `Safari Backups`. When the Safari file changed since it was last read, nothing changes; the app reads Safari again and asks you to try again. When the extension is connected, the app asks it to check Chrome right after the write.

While Safari is running, the app leaves the file as it is and keeps the edit, one at a time, in the app. It does not report this as a failure. Meanwhile, the Safari pane shows below its header what the edit does when you quit Safari, such as **Deletes “name” when you quit Safari.**, and **Cancel Change**. The pane’s tree shows Safari as it is now. While the edit waits, neither browser can be edited, the app makes no sync contents, no sync can be approved, and extension checks do not move sync forward. When sync is on, the status line shows **Will write to Safari when you quit it**. While sync is paused or before the first sync starts, the status line keeps showing that state.

When the app notices that Safari quit, it writes the waiting edit with the same steps and checks as an edit made while Safari is closed, and asks the extension to check. When Safari still looks open at that moment, the edit keeps waiting, and the app tries again at its check about every two minutes. When the Safari bookmarks changed while the edit waited, the app drops the edit without writing it and shows why at the top of the window. **Cancel Change** drops the waiting edit, leaves Safari unchanged, and lets sync continue. The app keeps the waiting edit only in memory, so quitting the app discards it.

Each Chrome edit is written at the extension’s next check. The app asks the extension to check as soon as it accepts the edit, so the edit is written within seconds when the extension is connected, and within about 2 minutes otherwise. Until it is written, the Chrome pane shows **Writing the change to Chrome…** below its header. Meanwhile, neither browser can be edited, the app makes no sync contents, and no sync can be approved. The extension carries out one command at a time, and the app checks the Chrome tree and result that the next check reports before it sends the next command. A folder is deleted one item at a time, starting with its contents, and a new folder is made under a temporary title and then named. Edit commands are sent even while sync is paused. The app does not save a Chrome edit, so an edit still being written does not survive restarting the app.

The app stops writing to Chrome and shows why at the top of the window in these cases:

- Chrome changed before the command was sent.
- Chrome changed after the command was sent, before its result arrived.
- The extension refused the command.
- The result did not match what was expected.
- The creation of a folder could not be confirmed.
- The extension did not report for 5 minutes.
- The app was connected to another extension.

When it stops after a command was sent, the app asks you to check the bookmarks in Chrome. When Chrome has not changed and neither the extension’s record of receiving the command nor its result has arrived, the app sends the same command again. A create command is not sent again, and the edit stops, when only that record arrives without a result. The extension refuses to create an item when one with the same temporary title already exists, so the same folder is never made twice.

Bookmarks cannot be edited in the following cases. The menu items cannot be chosen, items cannot be dragged, and the reason appears below the pane’s header.

- An approved sync is still waiting.
- The browser’s read is waiting for confirmation after many bookmarks disappeared, or it failed. Confirm the read on the **Sync** page.
- The browser has not been read yet, or its roots cannot be determined.
- Chrome is not connected, or no Chrome read has arrived from the extension within 5 minutes.
- A Chrome edit is still being written.
- An edit waits for Safari to quit.

When the app is busy with another task, such as a Chrome check, nothing changes, and the app asks you to try again once the current task finishes.

An edit only changes the browser’s bookmarks. It does not change the sync rules, approvals, or exclusion rules. After a write, the app makes the sync contents again from the new read. Deleting a folder with many items does not hold the read for confirmation. Before the first sync, an item removed from one browser comes back at the first sync when the other browser still has it. After the first sync starts, the next sync treats an edit as a change in that browser. A deletion becomes a deletion in the other browser too, so **Needs Your Attention** asks you to approve it. Reorders, moves, and new folders carry over to the other browser under the usual rules. **Sync Log** on the **History** page records only the browser and the kind of change for each edit and each failure.

**Delete from Both Browsers…** appears only for an item that the current sync contents pair with an item in the other browser. Before the first sync, the pairs come from the first sync’s contents. When there are no sync contents, for example while paused before **Check Current Contents** is clicked, it does not appear. For a folder, the confirmation shows how many items the folder holds in each browser. The app first makes sure Chrome can take the deletion, then deletes the item from Safari, and then writes the deletion to Chrome at the extension’s next check. When the Safari deletion fails, neither browser changes. While Safari is running, the deletion does not wait for Safari to quit; nothing changes, and the app asks you to try again after quitting Safari. An item deleted from both browsers does not appear in the first sync’s contents before the first sync. After the first sync starts, the next sync finds both browsers matching without asking you to approve a deletion. When writing to Chrome stops after the item was deleted from Safari, the app names the item and asks you to delete it in the Chrome pane with **Delete from Chrome…**.

The right-click menu can also leave items out of sync. Right-clicking a root that sync uses or an item below it shows **Don’t Sync**, also while **Show Differences Only** is on. For a folder, it adds an exclusion rule for that folder, with the root pair and folder names as that pane’s browser has them. For a root, the rule is for the root pair. For a bookmark, it adds a URL rule that matches the complete stored URL, so other bookmarks with the same URL stop syncing in both browsers too. The rules added this way also appear in the list of exclusion rules.

Items that a saved exclusion rule matches appear in dimmed text with a **Not Synced** tag. The tags come from matching the saved rules against each browser’s latest read, so they also show while there are no sync contents, for example while sync is paused. Right-clicking a tagged row shows, in place of **Don’t Sync**, one item for each rule that leaves the row out, which removes that rule. On the item the rule matches, it reads **Sync Again**. On an item inside a matching folder, it reads **Sync “<rule name>” Again**, and choosing it brings the whole folder back into sync.

**Don’t Sync** and **Sync Again** cannot be chosen in these cases:

- Chrome is not connected yet, so no sync scope has been saved.
- The app was connected to another profile or extension, and the new sync scope has not been saved yet, for example while sync is paused.
- An approved sync is still waiting.
- The app is busy with another task.

**Don’t Sync** also cannot be chosen for an item that the current sync contents can’t match, or an item inside one, and the menu says why. After an exclusion rule changes, the app works as described in [Exclusion rules](#exclusion-rules).

## Syncing all bookmarks

Sync covers every folder and bookmark under these two root pairs.

- Safari Favorites (`BookmarksBar`) and the Chrome bookmarks bar
- The Safari Bookmarks Menu (`BookmarksMenu`) and Chrome Other bookmarks

The roots themselves, other items directly under Safari’s top level, the Reading List, and Chrome mobile bookmarks and administrator-managed bookmarks are outside sync scope.

If you sign in to Chrome with a Google Account without turning on Chrome sync, Chrome has two bookmarks bars and two Other bookmarks folders, because it keeps the bookmarks saved to your Google Account apart from those saved only on this device. BookmarkBridge then syncs the ones saved to your Google Account and neither reads nor writes the ones saved only on this device. Below the folder pairs, the **Sync Scope** page says so and shows how many items are saved only on this device. To sync the bookmarks saved only on this device too, first save them to your Google Account from the profile menu in Chrome, then click **Start Sync**. If you start sync first, Chrome may show the same bookmarks twice. Before the first sync starts, the **Sync** page also gives this advice below its short note.

1. Once Chrome is connected, the app reads Safari and Chrome. When the extension opens its connection to the app, the app asks it to check Chrome at once, so the Chrome read arrives within seconds. If it does not arrive, click **Read and Send to App** in the Chrome extension. The first read of a new Chrome profile succeeds even if it has no bookmark URLs.
2. Once both browsers are read, the app makes the contents of the first sync and shows **Review the first sync** in **Needs Your Attention**. There is no switch to turn on. Nothing is written to either browser until you click **Start Sync**.
3. To leave out folders or bookmarks, right-click the item on the **Bookmarks** page and choose **Don’t Sync**. Add URLs and domains in the **URL or Domain** field on the **Sync Scope** page. The app makes the contents again after a rule changes.
4. In the first sync item of **Needs Your Attention**, check the changes to Safari, the changes to Chrome, and the items already in both browsers. Click **Show Contents…** to see, in a sheet, the full paths of the changes for each browser and the scale of changes.
5. Click **Start Sync**. This button also approves large changes. When the extension is connected, the app asks it to check Chrome at once, and the approved sync starts within seconds. When it is not connected, the sync starts at the extension’s next check, within about 2 minutes. Click **Check and Apply Sync** in the extension to continue without waiting.
6. On the **History** page, click **Show Details…** on the sync row to verify the results for both browsers.

The app makes the sync contents itself. It makes them again whenever a browser read, a sync setting, or an exclusion rule changes, so there is no button to create them. While an approved sync is waiting, it does not make them again.
The first sync appears once Chrome is connected, both browsers have been read, the app can identify one root of each kind in each browser, sync is not paused, and no approved sync remains. While no Chrome read has arrived yet or the last one is stale, the short note on the **Sync** page says that the app is waiting for word from the Chrome extension.
If the app cannot identify the roots, it makes no first sync and shows the reason in **Needs Your Attention** on the **Sync** page. Examples include a root missing in either browser, two or more roots of the same kind with no single one saved to the Google Account, or a Chrome root that cannot be changed.
If the roots cannot be identified after sync has started, sync is put on hold, and both the menu bar status line and **Needs Your Attention** show it. In both cases, reading and comparison keep working.
Once sync has started, turning the switch off pauses sync. **Pause Sync** in the menu does the same. There is no way to disable sync.

After upgrading the extension, reload it at `chrome://extensions`. The app ties sync to the Chrome connection, the profile and the extension installation ID. If you choose another profile, or reinstall the extension so that its installation ID changes and connect to the new extension with **Reconnect**, the first sync appears again once both browsers are read, as a new sync with no exclusion rules.

Signing in to or out of Chrome can also change the Chrome folders to sync. Sync then stops, and the app does not start again with the new folders on its own. **Needs Your Attention** shows **The Chrome folders to sync changed**. Click **Start a New First Sync** in that item to see the first sync with the new folders. If signing out removes the bookmarks saved to your Google Account from Chrome, BookmarkBridge does not delete any Safari bookmarks. The app asks you to confirm the removal as a read in which many bookmarks disappeared, even when Chrome has no bookmarks saved only on this device.

On every sync, the app pairs items that are not yet paired between the two browsers. Pairing starts directly under Favorites and the bookmarks bar, and under the Bookmarks Menu and Other bookmarks, and works the same way inside matched folders. Under corresponding parent folders, the app first looks for identical items, which are the same type and have the same title and URL. When each of two identical items is the only one on its side, the app pairs them, even if other items have the same title. Among the remaining items, items of the same type with the same title or the same URL are similar items. When each of two similar items is the only one on its side, the app pairs them. Items present on only one side are candidates for addition. If the URLs of a pair differ, the pair becomes a URL conflict. If the titles differ, it becomes a title conflict. Either way, sync is on hold until you choose which version to keep, and the value you did not choose does not remain on that item. Before you choose, if two different bookmarks were paired, change the title of one of them in its browser (and also the URL if they share the URL) so that they are no longer similar, and refresh. The pair is split, and each item is added to the other browser. When a remaining item has more than one similar item in the same folder of either browser, those items can’t be matched. Only items that could not be matched are left out of sync, and the other items still sync. For example, a folder may hold two bookmarks with the same title and URL in one browser. Items also can’t be matched when one browser has two bookmarks with the same title and different URLs, and the other has one bookmark with that title and a URL that differs from both. When a folder is left out, everything inside it is left out too. You can review these items in the sheet that **Show Items…** opens from **Items that can’t be matched** in **Needs Your Attention**. Sync keeps running while they exist, so the menu bar icon does not change for them. If a browser has more than one item with the same type, title, and URL, delete the duplicates in the browser. Otherwise, change items so that each one has only one similar item in each browser. Then refresh. The items are paired on the next sync. If you move a synced item into a folder that could not be matched, sync is put on hold. Move the item out of that folder or remove the duplicate folders. Once items are paired, the app tracks them by their IDs in both browsers.

The app compares titles, URLs, parent folders, and order against the last state verified in both browsers. A move between root pairs is also a move in the other browser. For example, an item moved from Favorites to the Bookmarks Menu in Safari moves from the bookmarks bar to Other bookmarks in Chrome. Different root names and different root positions at the top level do not count as differences. When a conflict puts sync on hold, **Needs Your Attention** shows one line, however many conflicts there are, with the number of unchosen conflicts of each kind. Click **Choose…** in that line to open a sheet. The sheet shows the first conflict not yet chosen: its kind, its position among the conflicts, and its location, with the Safari and Chrome versions in two columns below. **Use Safari** or **Use Chrome** above a column chooses the version to keep. Each choice moves the sheet to the next conflict, and choosing the last one closes it. **Later** closes the sheet without choosing, and **Choose…** picks up again at the first conflict not yet chosen. In an order conflict, items in both browsers line up on the same row, and items in a different position or in only one browser are marked. Runs of three or more items in the same order fold into one row. Select **Show Full Order** to show every item. A choice is kept when the contents are made again, as long as the same conflict remains. After choosing every conflict, click **Approve and Sync**. The chosen conflicts appear in the contents sheet (**Show Contents…**), where you can change them. If a folder was deleted on one side and its descendants were edited on the other, choose a version for the whole subtree. Sync stops if a synced item moves outside sync scope, such as into Chrome mobile bookmarks. In that case, or if combined moves would create a folder cycle, review the hierarchy in the browsers and refresh.

After the first sync, small changes without deletions or conflicts apply automatically on scheduled reads. To approve contents with deletions, click **Show Deletions…** in the deletion item of **Needs Your Attention**, review the items to delete in the sheet, and check the box that approves the deletions. The item then shows **Approved**. Click **Approve and Sync**. If the contents are made again after you check the box, the box clears and the app tells you the contents changed.
The app asks for approval again when a browser would have at least 25 affected items, or at least 2 affected items that account for 10% or more of the items previously in scope. It also asks when adding at least 2 items to a browser with no items in scope. Large changes have no checkbox. After checking the counts, click **Approve and Sync**, or **Start Sync** for the first sync, to approve them.
For each browser, **Scale of Changes** in the contents sheet compares the affected item count with the original item count and shows the percentage affected and the reason for approval.

Sync pauses after a failed read or while a large drop awaits confirmation. After confirming the drop, approve any deletions proposed by sync in **Needs Your Attention**. While an approved sync waits, the status heading of the **Sync** page reads **Syncing…**, and **Cancel Approved Sync** appears among the main actions. Clicking it cancels the approved sync, and the app makes the contents again.

Before writing, the app saves snapshots of both browsers and operation IDs in SQLite. In Chrome, it creates an item with a temporary title and reads Chrome again to confirm the item ID before setting the final title. If the connection drops, the app compares the extension’s recorded attempt with a new bookmark tree before continuing. If it cannot verify that the item was created, it stops retries to prevent duplicates.

If that happens, use the affected item and temporary title shown in **Needs Your Attention** on the **Sync** page to find the item in the Chrome profile you sync. If you find an item with the temporary title, check whether it is the intended item. Set the final title in Chrome or clear out duplicates as appropriate. Click **Check…** in that item, record what you found in the sheet, and click **Record Findings and Close Plan for Review**. The sheet closes once the findings are recorded. The row for that sync on the **History** page keeps the operation ID, recorded attempt, findings, and pre-apply backup. Choose **Sync Now** from the menu and click **Read and Send to App** to read both sides again. Review the contents the app makes again, then click **Approve and Sync**. A mismatch between the planned and actual URL also puts sync on hold.

### Exclusion rules

Exclusion rules appear on the **Sync Scope** page. The **Sync Scope** line on the **Sync** page shows only the numbers of items that sync and that are left out, and **Show Scope** opens this page. The **Sync Scope** page shows three things, from the top:

- The counts: how many items sync and how many are left out of sync, as numbers and a two-colored bar.
- The folder pairs: Favorites with the bookmarks bar, and the Bookmarks Menu with Other bookmarks, drawn in a Safari column and a Chrome column. Beside each pair is the number of items in it that sync. When Chrome has two folders of a kind, a note below the pairs says that sync uses the ones saved to your Google Account and leaves out the items saved only on this device, with their number.
- **Left Out of Sync**: an explanation, a note that you can leave items out by right-clicking them on the **Bookmarks** page, the list of exclusion rules, and the **URL or Domain** field.

The counts cover the items in the synced folders, taken from the current sync contents. A pair in both browsers counts once, and the roots themselves are not counted. Items that can’t be matched count in neither number. The Chrome items saved only on this device, whose number appears below the folder pairs, are outside the synced folders and are not counted. The folder pairs are fixed and cannot be changed. While there are no sync contents, the bar and the numbers for each pair and rule do not appear, and the section says that the counts appear once the contents are ready. Examples are the time before Chrome is connected and the time while an approved sync waits. Others are a pause in which **Check Current Contents** has not been clicked, and the time while the contents are being made again.

Each row of **Left Out of Sync** shows the rule with a mark for its kind and a description of what it leaves out. The row also shows how many items the rule leaves out, with **Sync Again** beside it. An item that two rules match counts under each rule. With no rules, the list says **Nothing is left out of sync.** Folders and bookmarks are added with **Don’t Sync** in the right-click menu on the **Bookmarks** page, as described in [Editing bookmarks](#editing-bookmarks). To add a URL or domain rule, enter it in the **URL or Domain** field and click **Add**. To remove a rule, click **Sync Again** in its row, or right-click a row tagged **Not Synced** on the **Bookmarks** page and choose **Sync Again**. The **Not Synced** tags on the **Bookmarks** page show which items are left out.
Rules can be chosen once Chrome is connected. While an approved sync is waiting, rules cannot change; let the sync finish or cancel it first. The app makes the sync contents again after each change. Approve the new contents with **Approve and Sync** and let the sync complete to resume automatic sync.

A folder rule names a root pair followed by folder names below it. It excludes the matching folders and all their descendants. A rule for `Favorites / Bookmarks Bar / Work / Drafts` excludes the `Drafts` folder within `Work` directly under Favorites and the bookmarks bar in both browsers. Folders with the same names under the Bookmarks Menu and Other bookmarks are not excluded. All folders with the same path are excluded.

Choosing **Don’t Sync** on a root adds a rule for the root pair itself, which excludes everything under it. Use this to sync only Favorites and the bookmarks bar, or only the Bookmarks Menu and Other bookmarks.

A URL rule begins with a scheme, as in `https://example.com/private/*`. It matches the complete stored URL and is case-sensitive. The wildcard `*` matches zero or more characters. Domain rules match the URL’s lowercased host name. `example.com` matches only that domain, and `*.example.com` matches subdomains such as `news.example.com`.

If a paired item matches a rule in one browser, both copies are excluded. If only one item of a newly paired pair matches a rule, both items are excluded without a conflict, and the other item is not added to the other browser either. Each browser keeps its own copy, and changes to excluded items stay local. A plan is put on hold if it would delete, move, or rename a folder containing excluded items. The **Not Synced** tags on the **Bookmarks** page come from matching the rules in each browser separately. So when the two copies of a pair have different names or URLs, only the copy that matches a rule is tagged. Rules are not applied inside items that can’t be matched, but items there that match a URL or domain rule are still tagged.

When you remove a rule or an item no longer matches in either browser, the app compares the current state of items returning to sync. A copy present in only one browser is a candidate for addition. If both copies have different values, check the conflict in **Needs Your Attention**. After removing a rule, every non-excluded item present on only one side is a candidate for addition. This preserves items whose other copy disappeared while excluded.

### Writing to Safari

Safari writeback is enabled under Favorites and the Bookmarks Menu. See the [P3 verification results](docs/p3-safari-plist-verification.md#p3-verification-with-real-data-and-go-decision).

The app does not write to Safari while it is running. When an approved sync reaches Safari while Safari is running, it waits for Safari to quit. When the app notices that Safari quit, it reads Safari again and asks the extension to check, and that check confirms Chrome has not changed before writing to Safari. Without a connected extension, the write happens at the extension’s next check, within about 2 minutes. After writing to Safari, the app asks the extension for the next check at once, so the changes to Chrome follow.
When writing, the app copies the original plist into `Safari Backups/` and replaces the file atomically with updated bookmarks and `Sync.Changes`. The **History** page shows results verified by reading both browsers again on the Mac. To verify sync to an iPhone or iPad, check each device.

## Running in the background and pausing

**Open at Login** is disabled by default. To enable it, place the app in a fixed location and turn on **Open at Login** on the **Settings** page. The switch reflects the `SMAppService.mainApp` registration status. Only when macOS needs your approval, the app cannot be found, or registration fails does an explanation and **Open Login Items Settings** appear below the switch. Use **Open Login Items Settings** to check approval.

Once sync has started, turning the switch off or choosing **Pause Sync** from the menu pauses sync. The pause stays in effect across app restarts. While paused, sync sends no new writes and the app does not read Safari on schedule, so it does not make sync contents. Edits on the **Bookmarks** page still work while paused. **Check Current Contents** on the **Sync** page reads Safari again and shows the counts for each browser in the **Contents to Sync When Resumed** line, with the number of conflicts, changes to fix, and deletions if there are any. **Show Contents…** in that line opens a sheet with the changes and the ID differences from the baseline. Those contents cannot be approved, and the sheet has no buttons for choosing conflicts. Pausing marks the Chrome read stale, so until Chrome’s next read arrives, the page says it is waiting beside the button. When the extension is connected, clicking **Check Current Contents** makes the app ask it to check Chrome at once, so the read arrives within seconds. When it is not connected, the read arrives at the extension’s next check, within about 2 minutes. To resume, turn the switch on or choose **Resume Sync** from the menu, and wait for fresh reads. When the extension is connected, resuming also makes the app ask it to check Chrome at once. The switch also appears while paused before a first sync, so you can resume there too. After resuming, if the sync scope is not the current connection’s, the first sync appears once both browsers are read. Commands already sent can finish while paused, so check the **History** page and the current Chrome state. Chrome must be open with the extension running to refresh Chrome and resume sync.

After waking the Mac, the app pauses comparison and refreshes Safari. If sync is not paused and the extension is connected, the app asks it to check Chrome at once and the extension reads the full tree again. When it is not connected, Chrome refreshes on a bookmark change after wake or at the extension’s next check, within about 2 minutes. If Safari access or the Native Host connection returns, scheduled reads refresh both sides. An active plan continues once a fresh read verifies the previous operation. Conflicts or an unverified write put the plan on hold.

## Recovering from a backup

Backups store the full trees of both browsers before changes are applied. The app normally keeps the last 30 versions. If stored snapshots exceed 100 MiB, the app deletes the oldest completed records first. It can keep more than 30 versions to retain evidence for active plans or unresolved operations. If protected records reach the limit on their own, the app stops approving new plans that require backups. This limit applies to SQLite snapshots. The Safari Writer keeps copies of the original plist in `Safari Backups/`.

Find the sync row for the right version on the **History** page. Each row shows counts by change type. **Details** in the sheet that the row’s **Show Details…** opens shows the pre-apply observation time.

1. Choose **Pause Sync** from the menu. Before importing a backup, check the results of commands already sent and complete or cancel any running plan. If item creation cannot be verified, record your findings and close the plan for review.
2. Click **Show Details…** on the sync row for the version you want to recover, click **Export Backup** in the sheet, and choose a location. The app creates a folder whose name starts with `BookmarkBridge-backup-` and writes `safari.html` and `chrome.html` with each browser’s full tree. The same folder also holds `journal.json`, `safari.json`, and `chrome.json`. They contain the full trees, item IDs, and plan details.
3. Use the browser’s standard import to load `safari.html` or `chrome.html`. The file contains the browser’s full tree. Imports add entries, so select the items to keep and resolve duplicates in the browser.

Use the HTML import for recovery. Leave Safari’s live `Bookmarks.plist` in place.

### Resuming sync after recovery

Browsers can assign new IDs during import. Even when a name and URL match, a new ID may appear in the sync contents as a deletion and an addition.

1. Keep sync paused. Run **Read and Send to App** in the extension and click **Check Current Contents** on the **Sync** page. The app reads Safari again and shows what would sync on resume. If a read needs confirmation, check the number of missing items in **Needs Your Attention**. If the removal was intended, click **Confirm Deletion and Save Backup Before Read**.
2. In the sheet that **Show Contents…** opens from **Contents to Sync When Resumed**, review **ID Differences from the Baseline** and the proposed changes to both browsers. Keep sync paused if changed IDs would cause unwanted changes.
3. **ID Differences from the Baseline** appears in the contents sheet while sync is paused. It lists the browser, title, ID, and URL of each item. Each item is marked either **ID absent from baseline** or **Baseline ID missing from latest read**. An item with the same title and URL under both marks received a new ID during import. The other browser gets a deletion and an addition for that item. There is no way to rebuild the sync baseline and pair items again from a first sync. After resuming, check contents that contain deletions in **Needs Your Attention** before approving them. If they contain deletions you did not intend, do not approve them and pause sync again.
4. If the changes look right, turn the switch on or choose **Resume Sync** from the menu to resume automatic sync. If you closed a plan for review, review the contents the app makes again and click **Approve and Sync**.

## The History Page

The **History** page shows sync rows and event rows in one list, newest first. Rows appear under **Today**, **Yesterday**, or the date for earlier days. When nothing has been recorded yet, one line says there has been no sync yet.

A sync row stands for one approved sync, including a sync that started automatically because its changes were small. The row shows the time, the status, and the number of changes for each browser. The status is one of the following.

| Status                 | Meaning                                                                                                                                                                                            |
| ---------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| **Sync finished**      | The results were verified in both browsers and the sync is done.                                                                                                                                   |
| **Waiting to sync**    | The sync is approved and continues at a Chrome extension check: within seconds when connected, otherwise within about 2 minutes. A sync waiting for Safari to quit continues when you quit Safari. |
| **Stopped**            | The sync is approved but does not continue because of a failure or an unverified item creation in Chrome.                                                                                          |
| **Cancelled**          | The approved sync was cancelled.                                                                                                                                                                   |
| **Checked and closed** | The findings about an item creation in Chrome were recorded and the sync was closed.                                                                                                               |

Click **Show Details…** on a sync row to open a sheet with why it stopped, its changes, and its steps from approval to verification, each with its time. The sheet also has **Export Backup** and **Details**. **Details** shows the reasons changes were held, the plan ID, operation IDs, and the pre-apply observation time. Event rows do not show plan IDs.

An event row describes, in one line, an event that belongs to no sync. Examples are preparing a first sync, pausing and resuming, failed reads, reads waiting for confirmation, and deletions or conflicts waiting for approval. Events of a sync whose approval failed, or whose record was removed by the retention limit, also appear as event rows. When the same event appears several times in a row on the same day, the list shows it once with the number of times and when it first happened. The app does not record when a read starts or succeeds, or when it makes sync contents. Such events recorded by earlier versions do not appear in the list either.

The **Browser Changes** tab shows what changed in each browser between its last two reads.

The event record stores the time and type of each event. Depending on the event, it also records the browser and counts, a categorized reason, or a plan ID. It excludes bookmark titles, URLs, domains, and folder paths. It also excludes extension installation IDs, item IDs, raw errors, and manual findings. The latest 5,000 events are kept in SQLite on this Mac and survive app restarts. Records of approved syncs and backups contain the titles and URLs needed for recovery.

To inspect Apple Logger diagnostics during development, run the following command.

```sh
log stream --info --predicate 'subsystem == "com.mjun0812.BookmarkBridge"'
```

## Data storage

Observations and ID mappings live in `~/Library/Application Support/BookmarkBridge/observations.sqlite`, using GRDB and SQLite WAL mode. The directory is private to the user and the app writes to the database. The app assigns UUIDs by browser, profile, and external ID and keeps the previous and most recent observations. The database stores the browsers that sync, exclusion rules, synced item mappings, and baselines. It also stores approved plans with operation IDs, pre-apply snapshots, and the event record. The database and exported backups contain bookmark titles and URLs.

The Chrome extension sends the tree to the app on the same Mac through the Native Host. Chrome stores the installation ID, write attempts, and results. The app keeps the Chrome connection, the profile’s folder name and the extension installation ID, in its settings, and keeps Chrome reads apart for each connected installation. If the browsers are configured to sync through iCloud or a Google account, they handle updates to other devices.

## Uninstall

1. Turn off **Open at Login** on the **Settings** page and quit BookmarkBridge.
2. Remove the BookmarkBridge extension on `chrome://extensions`.
3. Delete the registration the app placed for Chrome, `~/Library/Application Support/Google/Chrome/NativeMessagingHosts/com.mjun0812.bookmarkbridge.json`.
4. Remove the app you placed under `Applications`. If an earlier version placed a Native Host apart from the app, remove it too. If you granted Full Disk Access, revoke it in System Settings.

To remove observations, sync records, and backups, export any backups you need and delete `~/Library/Application Support/BookmarkBridge/` after quitting the app. Use the browser’s bookmark manager to edit any bookmarks the app applied.

## Development and testing

To isolate test data, set `BOOKMARKBRIDGE_HOME` to the same absolute path for the app and the Native Host. Keep the full path with `/bridge.sock` at or below 103 bytes for the UNIX socket. Standard Chrome registration cannot pass environment variables, so use a Native Host launcher wrapper for tests. An app started with `BOOKMARKBRIDGE_HOME` set does not register with Chrome wherever it is, and does not list the registration item in **Needs Your Attention**. With `BOOKMARKBRIDGE_HOME` set, the app also keeps its settings (whether sync is paused and the Chrome connection) apart from your usual settings, in the domain `com.mjun0812.BookmarkBridge.isolated.<identifier>`. The identifier is the first 16 hexadecimal characters of the SHA-256 of the `BOOKMARKBRIDGE_HOME` value, so each storage path gets its own domain. With `BOOKMARKBRIDGE_HOME` set, the app reads Chrome profiles from `$BOOKMARKBRIDGE_HOME/Chrome`. When pairing, it does not open Chrome and instead writes the profile folder name and the pairing page URL it would open to `$BOOKMARKBRIDGE_HOME/chrome-launch.json`. Tests pass their own Chrome folder and their own way to open Chrome, so they never open your Chrome or read its files. Set `BOOKMARKBRIDGE_SAFARI_BOOKMARKS` to an absolute path to make the app read and write that file as the Safari bookmarks instead of `~/Library/Safari/Bookmarks.plist`. Only when `BOOKMARKBRIDGE_HOME`, `BOOKMARKBRIDGE_SAFARI_BOOKMARKS`, and `BOOKMARKBRIDGE_SAFARI_APP` are all set does the app treat the app with the bundle ID in `BOOKMARKBRIDGE_SAFARI_APP` as Safari for writes to the `BOOKMARKBRIDGE_SAFARI_BOOKMARKS` file: it does not write while that app runs, and notices when it quits. Writes to `~/Library/Safari/Bookmarks.plist` always check whether Safari is running, whatever the environment.

A development build started from outside `~/Applications` and `/Applications`, such as a run from Xcode or the `xcodebuild` output directory, does not register with Chrome. The extension then connects through the Native Host of whichever build the existing registration points to, so it may not connect to a build that changed the messages the Native Host decodes. To point the registration to a new build, place that build under `Applications`, for example in `~/Applications/BookmarkBridge/`, and open it.

GitHub Actions runs the shared scheme tests, verifies the signatures of the app and the Native Host inside it, checks the bundled licenses, and runs the Safari parser and Chrome extension tests. It also checks that no page hides content behind a `DisclosureGroup` or a similar disclosure. Details are always shown, or shown in a sheet that a button opens or on another page. Opening and closing folders in the trees on the **Bookmarks** page is not covered by this rule, so the check skips the `DisclosureGroup` of the **Show Differences Only** tree. Local checks require Xcode, `jq`, and Node.js. The shared scheme covers tree structure, duplicates, and diffs. It also checks that the app retains observations after failure and handles profile isolation, WAL, and Safari permission errors. Other tests use synthetic trees and temporary plists to verify recovery after interruption, conflict and deletion approval, and two-way sync. An integration test launches the Native Host inside the app as a subprocess and sends a length-prefixed message through the UNIX socket to the app.

```sh
xcodebuild -project BookmarkBridge.xcodeproj -scheme BookmarkBridge \
  -configuration Debug -destination 'platform=macOS' \
  -derivedDataPath .build/DerivedData -onlyUsePackageVersionsFromResolvedFile test
codesign --verify --strict .build/DerivedData/Build/Products/Debug/BookmarkBridge.app
codesign --verify --strict .build/DerivedData/Build/Products/Debug/BookmarkBridge.app/Contents/MacOS/BookmarkBridgeNativeHost
scripts/check-safari.sh
```

The sync tests run the actual planner and SQLite store and check comparisons after restart. The extension tests substitute the Chrome API boundary to check write scope and protected items. Use a test Chrome profile and Safari in an isolated environment for manual Chrome connection and UI checks. Once sync starts, it covers all bookmarks in each browser, so do not test with the profile or Safari you use every day. The app reads and writes the Safari bookmarks of the signed-in macOS user, so test Safari with a dedicated macOS user.

```sh
node --check ChromeExtension/service-worker.js
node --check ChromeExtension/popup.js
node Tests/ChromeApplyTests.js
```

See the [P0 verification notes](docs/p0.md) for the initial Safari read and Chrome Native Messaging checks and the [plist writeback instructions](docs/p3-safari-plist-verification.md) for running the Safari Writer in an isolated environment.

Report bugs on [GitHub Issues](https://github.com/mjun0812/BookmarkBridge/issues). Include the macOS, Safari, and Chrome versions. Give the steps to reproduce and describe what you expected and what actually happened. Use shareable synthetic data when attaching a database, backup, or screenshot that contains bookmark titles or URLs.

### Checking the app window with a verification instance

`scripts/verify-app.sh` lets you check the sync contents and conflicts in the app window without your real bookmarks. The script starts a verification instance that reads the verification trees (`Tests/Fixtures/verify-*`). It always replaces the storage with `/tmp/bookmarkbridge-verify` and the Safari file with a copy of the baseline tree there. On start, it places a sample Chrome profile (`Chrome/Local State` and `Chrome/Default/Secure Preferences`) there. It sends the token the app wrote to `chrome-launch.json` through the Native Host inside the built app to pair, and never opens your Chrome. It sends Chrome trees through the same Native Host in the same messages the extension uses, and while the instance runs, it sends the last tree again every 60 seconds. Each subcommand prints its result as one line of JSON, so you can check it with `jq`. The script requires Python 3. The verification instance starts with `BOOKMARKBRIDGE_HOME` set, so it leaves the Chrome registration alone. The verification instance uses Calculator (`com.apple.calculator`) in place of Safari: starting Calculator stands for Safari running, and quitting it stands for Safari quitting, so you can check the screens that wait for Safari to quit. Your usual Safari being open does not stop the verification instance’s writes.

The verification instance cannot run alongside your usual BookmarkBridge. `start` stops without changing anything while any BookmarkBridge process is running or while the previous `stop` has not finished. Before verifying, quit your usual BookmarkBridge with **Quit** in its menu, and open it again afterward. The Open at Login registration is not separated from the verification instance, so do not switch **Open at Login** while verifying.

Verify in the following order. Neither browser's bookmarks are written while you follow it.

1. Start the verification instance. Its `observations` output shows 67 Safari items and 66 Chrome items.

   ```sh
   scripts/verify-app.sh start .build/DerivedData/Build/Products/Debug/BookmarkBridge.app
   ```

2. Choose **Open BookmarkBridge** from the book icon in the menu bar. The sidebar lists five pages, **Sync**, **Sync Scope**, **Bookmarks**, **History**, and **Settings**, and the **Sync** page opens. **Start Sync** sits beside the status heading, and **Needs Your Attention** has one line each for the first sync and for the items that can’t be matched. Open their sheets with **Show Contents…** and **Show Items…**, and check the **Sync Scope** page with **Show Scope**. Back on the **Sync** page, click **Start Sync**, and the switch appears.
3. Run `scripts/verify-app.sh chrome Tests/Fixtures/verify-chrome-baseline.json --poll`. The response's `syncPhase` is `synced`, and the first sync is complete.
4. Run `scripts/verify-app.sh safari Tests/Fixtures/verify-safari-changed.plist` and `scripts/verify-app.sh chrome Tests/Fixtures/verify-chrome-changed.json --poll`. **Needs Your Attention** on the **Sync** page shows one line for the six kinds of conflicts and one for the items that can’t be matched.
5. Click **Choose…** in the conflicts line and choose the conflicts one by one. Choosing the last one closes the sheet, and the deletion item appears. Check the box in **Show Deletions…**, click **Done**, and click **Approve and Sync**, and the status becomes **Syncing…**. The extension's check (`--poll`) advances an approved sync, so do not send with `--poll` after this.
6. The **History** page shows two sync rows: the approved sync that is waiting and the completed first sync.
7. Check that `safariSHA256` from `scripts/verify-app.sh status` matches the output of `safari` in step 4.
8. Stop with `scripts/verify-app.sh stop`. It removes the temporary place and the settings domain of that storage.

## Updating documentation

Use the Japanese README and the `*_ja.md` files under `docs/` as the source for documentation.
The maintainer gives update instructions in Japanese and edits the Japanese originals first.
Update the corresponding English README or document in the same change.
When changing text in the app or Chrome extension, update both English and Japanese strings.

## License

BookmarkBridge is distributed under the [MIT License](LICENSE). See [THIRD_PARTY_NOTICES](THIRD_PARTY_NOTICES) for licenses of dependencies. Both files are included in the app’s `Contents/Resources/`.
