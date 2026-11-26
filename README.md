# BookmarkBridge

[Japanese](README_ja.md)

BookmarkBridge is a macOS menu bar app that compares Safari and Chrome bookmarks and syncs all bookmarks in both browsers. It can add, update, move, reorder and delete folders and bookmarks. Use the sync preview to review the first sync, conflicts, deletions and large changes.

Comparison, backups, and sync run locally on your Mac. If a sync is interrupted, the app reads both browsers again and checks what happened against the operation history before continuing.

## Display language

The Mac app follows the app language in macOS. The Chrome extension follows the Chrome display language. Both support Japanese and English, with English as the fallback. After changing the language, restart the app or Chrome. Bookmark titles and folder names retain their original wording.

## Build and run

Build the app and its Chrome Native Host from source. The Xcode project targets macOS 14 or later. Manual testing used macOS 27.2.1 and Xcode 27.2 on Apple Silicon. The first build requires an internet connection so Swift Package Manager can fetch GRDB 6.29.3. To connect Chrome, you also need Google Chrome and Python 3.

Choose a permanent location for the repository before building. Chrome loads the extension from its `ChromeExtension/` folder. After building, copy the app and the Native Host to a fixed location. The examples use `~/Applications/BookmarkBridge/`.

```sh
git clone https://github.com/mjun0812/BookmarkBridge.git
cd BookmarkBridge
xcodebuild -project BookmarkBridge.xcodeproj -scheme BookmarkBridge \
  -configuration Debug -destination 'platform=macOS' \
  -derivedDataPath .build/DerivedData -onlyUsePackageVersionsFromResolvedFile build
```

You can also open `BookmarkBridge.xcodeproj` in Xcode and run the shared `BookmarkBridge` scheme. The remaining commands use the build output directory above. The app uses ad hoc signing for local development and runs without App Sandbox.

## Sample Mode

Quit any running instance of BookmarkBridge and launch Sample Mode to explore the app window. Choose **Open BookmarkBridge** from the book icon in the menu bar. Sample Mode stores observations for the `sample` profile and uses the bundled [synthetic Safari plist](Tests/Fixtures/safari-sample.plist) and [Chrome test tree](P0/fixtures/chrome-get-tree.json).

```sh
open .build/DerivedData/Build/Products/Debug/BookmarkBridge.app --args --sample
```

The bundled data appears on the **Bookmarks** page of the window. Repeated reads of the same bundled data show no changes in **Recent Changes in Each Browser** on the **History** page. Sample Mode runs without Safari permissions or the Chrome extension. Connect both browsers in regular mode to enable sync, preview a sync, resolve conflicts, or see the resulting operation history.

## First connection

1. Quit any running instance of BookmarkBridge. Run the following from the repository root to install the app and Native Host.

   ```sh
   products="$PWD/.build/DerivedData/Build/Products/Debug"
   install_dir="$HOME/Applications/BookmarkBridge"
   mkdir -p "$install_dir"
   ditto "$products/BookmarkBridge.app" "$install_dir/BookmarkBridge.app"
   install -m 755 "$products/BookmarkBridgeNativeHost" "$install_dir/BookmarkBridgeNativeHost"
   ```

2. Launch the installed `BookmarkBridge.app` without arguments. Choose **Open BookmarkBridge** from the menu to open the window, and check the Safari read status at the top of the **Sync** page.

   If reading Safari fails with a permission error, an access guide window opens automatically and shows how to grant Full Disk Access. In the access guide, click **Open Full Disk Access Settings** and turn on `BookmarkBridge` in the list. If it is not in the list, click the add button (+) and add the installed `BookmarkBridge.app`, which **Show in Finder** reveals. Within a few seconds of granting access, the access guide shows that access is confirmed and Safari is read again. The access guide then closes by itself. If it does not change, click **Restart BookmarkBridge** in the access guide. After you close the access guide, you can reopen it from the status line in the menu, or from **Allow Access to Safari Bookmarks** in **Needs Your Attention** on the **Sync** page, while the permission error remains.

3. Open `chrome://extensions` in the Chrome profile you want to sync. Enable **Developer mode**, choose **Load unpacked**, and select the repository’s `ChromeExtension/` folder.
4. From the repository root, register the Native Host using its absolute path. This example uses the standard per-user registration directory for Chrome. For a test browser, use its own `NativeMessagingHosts` directory.

   ```sh
   scripts/register-native-host.sh \
     "$HOME/Applications/BookmarkBridge/BookmarkBridgeNativeHost" \
     "$HOME/Library/Application Support/Google/Chrome/NativeMessagingHosts"
   ```

5. Use the same profile key in the app and extension. The default is `chrome-default` in both.
   To change the key, enter it under **Chrome Connection** on the **Settings** page of the app and click **Select**.
   Enter the same key under **Connection Settings** in the extension. Use 1–64 letters (A–Z or a–z), digits, hyphens, or underscores.
6. In the app, choose **Open BookmarkBridge** from the menu to open the window, go to the **Bookmarks** page, and click **Read Safari Again**.
   In the Chrome profile from step 3, open the extension and click **Read and Send to App**.
   The connection is ready when the extension shows the number of items received and the top of the **Sync** page shows a check mark and an item count for both browsers.

If you cannot connect, check the read status and **Needs Your Attention** on the **Sync** page. If Chrome fails to update, verify that the app is open and the extension is loaded in the correct profile. Make sure the profile keys match and the Native Host is registered with the correct absolute path.

### Reconnect after an update or move

If you are updating from an earlier version that synced one folder you chose in each browser, first make sure no approved sync plan is still waiting to run. A remaining plan prevents you from enabling sync after the update.
If **Operation History** on the **History** page shows a plan marked **Awaiting apply**, let it finish or cancel it. To cancel it, click **Cancel Approved Plan** in **Approved Sync Plan** on the **Sync** page.
A plan whose write result is awaiting verification cannot be cancelled. Refresh both browsers to let it continue.
If item creation in Chrome cannot be verified, **Unverified Item Creation in Chrome** appears instead of the cancel button. Enter what you found in Chrome under **Findings from Chrome** and click **Record Findings and Close Plan for Review**.
The folder pair, sync baseline, and exclusion rules from the earlier version are not carried over. After the update, refresh both browsers, click **Enable Sync**, and start again from a first sync.

Quit the app before replacing the installed app and Native Host with a new build. The Native Host registration still works if its absolute path stays the same. Reload the extension on `chrome://extensions` in the relevant profile after updating it. If you moved `ChromeExtension/`, load it from the new location. If Safari reports a permission error after an update or move, follow the access guide to check Full Disk Access for the current app and restart it.

If you moved the Native Host, locate `com.mjun0812.bookmarkbridge.json` in the registration directory and move it aside. The registration script stops if a registration file already exists. Repeat step 4 with the new absolute path.

After the update or move, launch the app in regular mode and repeat step 6 to check the connection.

## Reading Safari

In regular mode with sync unpaused, the app reads `~/Library/Safari/Bookmarks.plist` about every two minutes and when the Mac wakes. While sync is enabled and not paused, **Sync Now** in the menu reads the file right away. **Read Safari Again** on the **Bookmarks** page also reads it, including while sync is paused. The app compares file size, modification time, and file number before and after the read.

If access is missing, the app shows it in the menu bar status line and in **Needs Your Attention** on the **Sync** page, and opens the access guide with the steps to grant access. Safari uses a private plist format. When the app encounters unknown items, it pauses comparison updates until it can read the input successfully.

## Connecting Chrome

BookmarkBridge works with one Chrome profile at a time. Load `ChromeExtension/` unpacked in Developer mode without the Chrome Web Store. The extension requires Chrome 134 or later. When you click a button in the extension to read bookmarks, it calls `getTree()`. The data reaches the app through the Native Host and a UNIX socket restricted to the current user.

The extension also reads the full tree at startup, when bookmarks change, and on an alarm about every two minutes. Reads and writes run serially, and overlapping change events are combined. **Read and Send to App** reads the bookmarks. **Check and Apply Sync** reads them and checks for sync changes. The extension uses the bookmarks API to apply changes from approved plans or plans that qualify for automatic sync.

The extension ID is `hgimejephbekmgjfehlmgafofnamihog`. The Native Host name is `com.mjun0812.bookmarkbridge`. The registration script restricts `allowed_origins` to that extension ID and stops if a registration already exists. The P0 test extension shares the ID. Load the product extension and the P0 extension in separate profiles.

To switch Chrome profiles, choose a different profile key and stop sending bookmarks from the old profile. A profile key is a label you choose to tell profiles apart. Chrome does not authenticate the profile. Sync is tied to the extension installation that was connected when you enabled sync.

If Chrome policy restricts Developer mode or Native Messaging, check with your administrator.

## Menu bar and Needs Your Attention

The menu bar menu has a status line and four items: **Open BookmarkBridge**, **Sync Now**, **Pause Sync**, and **Quit**. The status line shows only the most urgent matter. When something needs you, it shows that. Otherwise it shows whichever applies of **Sync is paused**, **Sync is off**, **Waiting for Chrome**, **Syncing…**, and **Synced · Last sync** with the time. When something needs you, the menu bar icon changes from the book to a warning sign. Clicking the status line then opens the **Sync** page, or the access guide when Safari needs access. The icon stays the same while the app waits for Chrome, while sync is paused or off, and when the only matter is items that can’t be matched. **Last sync** in the app is the last time the app confirmed that both browsers match, including checks that found nothing to change.

**Open BookmarkBridge** opens the **Sync** page. **Sync Now** reads Safari again. Chrome syncs at the extension’s next check, within about 2 minutes. **Sync Now** is available only while sync is enabled and not paused. The third item reads **Resume Sync** while sync is paused. Before sync is enabled, it reads **Turn On Sync…** and opens the **Sync** page.

The top of the **Sync** page shows the read status of both browsers and the **Needs Your Attention** list. The list orders the matters that need you by priority. Each item has a one-line description and the actions you can take there.

1. BookmarkBridge could not start
2. Safari needs access, or Safari can’t be read
3. The Chrome extension needs checking (a failed read or a needed reload)
4. A read in which many bookmarks disappeared
5. An item creation in Chrome that could not be verified
6. A failure that stops sync, such as a synced item moved outside sync scope
7. Safari needs to quit
8. The root folders cannot be identified
9. Conflicts to choose and changes to fix before sync
10. Deletions to review, the first sync to review, and other approvals
11. Items that can’t be matched

When a read fails, the app drops guidance left from earlier sync checks and shows the read failure first. Items whose contents you need to see, such as conflicts and deletions, are reviewed in the sync preview below. When nothing needs you, sync is enabled, and both browsers match, the page shows **Everything is in sync**.

When one of your actions fails, such as adding an exclusion rule or approving changes, the reason appears at the top of the window. It disappears after your next successful action or when you close it. Successful actions show no message.

## Viewing and comparing bookmarks

The app shows a short read status for each browser at the top of the **Sync** page and in the page headers on the **Bookmarks** page. After a successful read, it shows a check mark, the item count, and the time of the last read. When a browser cannot be read, it shows **Can’t read**, and **Needs Your Attention** on the **Sync** page explains why. The time alone does not tell whether the browser is still running or whether cloud sync has finished. A clock icon means the app shows the tree saved before it restarted. Comparisons become available after a successful read. During a refresh or after an error, only the saved tree is available.

If more than five minutes pass without a successful Chrome read, the app marks it as awaiting refresh at the next scheduled check. When a scheduled read finds identical data, the app keeps the previous changes and sync preview and updates the observation time.

The window switches between four pages in the sidebar. It opens on the **Sync** page.

| Page      | What it shows                                                                                                                                                                                                       |
| --------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Sync      | The read status of both browsers, **Needs Your Attention**, the sync status, **Enable Sync**, and the sync preview and approval.                                                                                    |
| Bookmarks | The last successful read from each browser, including original order and duplicates. **Show Differences Only** narrows both trees to the items that differ between the browsers.                                    |
| History   | Operation History, the Sync Log, and **Recent Changes in Each Browser**, which shows additions, updates, moves, reorders, and deletions between the last two successful reads for the same browser and profile. |
| Settings  | What syncs, exclusion rules, the Chrome connection, and **Open at Login**.                                                                                                                                          |

On the **Sync**, **History**, and **Settings** pages, plan IDs, operation IDs, the extension ID, the selected profile key, backup retention, and the share of items a change affects appear under the collapsed **Details** sections. ID differences from the baseline appear under **Details** in the sync preview only while sync is paused.

The first read establishes the starting point and shows no changes. When an item changes and moves, both appear in **Recent Changes in Each Browser**. Use the sync preview to see which items match and where changes would apply.

**Show Differences Only** is available once both browsers have been read successfully in this session. When it is on, both trees show only the items that differ between the browsers and the folders that contain them. Safari Favorites and the Chrome bookmarks bar, and the Safari Bookmarks Menu and Chrome Other bookmarks, count as the same place, so different root names are not differences. The app counts the items that share a folder path, title, and URL, and an item differs when the counts differ. Each differing item is marked **Safari only** or **Chrome only** when the other browser has none, or shows the count in each browser otherwise. Differing rows are colored as changes seen from the browser chosen in **Base Browser** next to the switch, which starts at Safari. Items only in the base browser are red with a minus sign, items only in the other browser are green with a plus sign, and items in both browsers with different counts are yellow. Switching the base swaps red and green. Folders that only contain differing items stay uncolored. The comparison does not infer item identity or sync direction. Order is not a difference; turn the switch off to compare order on the **Bookmarks** page.

Comparison updates pause when all previously present URLs disappear or when the app detects malformed data, unknown items, or missing protected roots. Even after a successful read, the app asks for confirmation if at least 25 items disappeared or if the count exceeds `max(2, previous item count / 10)`, using integer division. It keeps the last successful observation while waiting for confirmation.

Check **Needs Your Attention** on the **Sync** page to see how many items disappeared from the browser and from the synced bookmarks. If the deletion was intentional, click **Confirm Deletion and Save Backup Before Read**. This saves the previous observation as HTML under `Acquisition Backups/` in `~/Library/Application Support/BookmarkBridge/`. You can then preview sync against the new observation. Use the browser’s standard import to recover from the HTML backup.

## Syncing all bookmarks

Sync covers every folder and bookmark under these two root pairs.

- Safari Favorites (`BookmarksBar`) and the Chrome bookmarks bar
- The Safari Bookmarks Menu (`BookmarksMenu`) and Chrome Other bookmarks

The roots themselves, other items directly under Safari’s top level, the Reading List, and Chrome mobile bookmarks and administrator-managed bookmarks are outside sync scope.

1. Click **Read Safari Again** on the **Bookmarks** page and **Read and Send to App** in the Chrome extension. The first read of a new Chrome profile succeeds even if it has no bookmark URLs.
2. On the **Sync** page, click **Enable Sync**. Until you do, the app only reads both browsers and shows differences, and writes to neither browser.
3. To leave out folders, URLs, or domains, add rules under **Exclude from Sync** on the **Settings** page.
4. Click **Create Sync Preview** on the **Sync** page. Check the full paths of the proposed changes for each browser and any reasons the plan is on hold.
5. Click **Approve Plan and Save Backup** after checking the scope. The approved plan will start on the next Chrome read. Click **Check and Apply Sync** in the extension to check immediately.
6. Open **Operation History** on the **History** page to verify the results for both browsers.

**Enable Sync** becomes available once both browsers have been read, the Chrome extension is connected, and each browser has exactly one root of each kind.
If the app cannot identify the roots, it does not start sync and shows the reason in **Needs Your Attention** on the **Sync** page. Examples include a root missing in either browser, two or more roots of the same kind, or a Chrome root that cannot be changed.
If the roots cannot be identified after sync is enabled, sync is put on hold, and both the menu bar status line and **Needs Your Attention** show it. In both cases, reading and comparison keep working.
There is no way to disable sync. To stop it, choose **Pause Sync** from the menu.

After upgrading the extension, reload it at `chrome://extensions`. The app ties the enabled sync to the Chrome profile key and the extension installation ID. If you change the profile key, or clear the extension’s storage so that the installation ID changes, sync stays stopped until you click **Enable Sync** again. Sync then starts over from a first sync with no exclusion rules.

On every sync, the app pairs items that are not yet paired between the two browsers. Pairing starts directly under Favorites and the bookmarks bar, and under the Bookmarks Menu and Other bookmarks, and works the same way inside matched folders. Under corresponding parent folders, it pairs items when their type, title, and URL match and each is the only item on its side with the same title or URL. Items present on only one side are candidates for addition. Only items that could not be matched are left out of sync, and the other items still sync. For example, a folder may hold two bookmarks with the same title and URL in one browser, or bookmarks with the same title and different URLs in both browsers. When a folder is left out, everything inside it is left out too. After you create a sync preview, you can review these items under **Items that can’t be matched** in **Needs Your Attention**. Sync keeps running while they exist, so the menu bar icon does not change for them. Delete the duplicates in the browser, or make both the title and the URL the same, then refresh. The items are paired on the next sync. If you change both the title and the URL so that the items differ, each one is added to the other browser. If only the title or only the URL is still the same, the items stay unmatched. If you move a synced item into a folder that could not be matched, sync is put on hold. Move the item out of that folder or remove the duplicate folders. Once items are paired, the app tracks them by their IDs in both browsers.

The app compares titles, URLs, parent folders, and order against the last state verified in both browsers. A move between root pairs is also a move in the other browser. For example, an item moved from Favorites to the Bookmarks Menu in Safari moves from the bookmarks bar to Other bookmarks in Chrome. Different root names and different root positions at the top level do not count as differences. When a conflict puts sync on hold, compare the full paths and values in the preview and choose which version to keep for each conflict. If a folder was deleted on one side and its descendants were edited on the other, choose a version for the whole subtree. Sync stops if a synced item moves outside sync scope, such as into Chrome mobile bookmarks. In that case, or if combined moves would create a folder cycle, review the hierarchy in the browsers and refresh.

After the first sync, small changes without deletions or conflicts apply automatically on scheduled reads. Approve deletions for each plan.
The app asks for approval again when a browser would have at least 25 affected items, or at least 2 affected items that account for 10% or more of the items previously in scope. It also asks when adding at least 2 items to a browser with no items in scope.
For each browser, the preview compares the affected item count with the original item count and shows the percentage affected. It also shows the operation count and the reason for approval.

Sync pauses after a failed read or while a large drop awaits confirmation. After confirming the drop, approve any deletions proposed by sync in the preview.

Before writing, the app saves snapshots of both browsers and operation IDs in SQLite. In Chrome, it creates an item with a temporary title and reads Chrome again to confirm the item ID before setting the final title. If the connection drops, the app compares the extension’s recorded attempt with a new bookmark tree before continuing. If it cannot verify that the item was created, it stops retries to prevent duplicates.

If that happens, use the affected item and temporary title shown in **Needs Your Attention** on the **Sync** page to find the item in the Chrome profile you sync. The profile key is under **Details** in the same section. If you find an item with the temporary title, check whether it is the intended item. Set the final title in Chrome or clear out duplicates as appropriate. Record what you found and click **Record Findings and Close Plan for Review**. Operation History keeps the operation ID, recorded attempt, findings, and pre-apply backup. Run **Read Safari Again** on the **Bookmarks** page and **Read and Send to App**, then review and approve a new preview. A mismatch between the planned and actual URL also puts sync on hold.

### Excluding items from sync

After enabling sync on the **Sync** page, open **Exclude from Sync** on the **Settings** page. Choose a folder or enter a URL or domain pattern. Click **Add** to save it or **Delete** beside a rule to remove it.
Complete or cancel the approved plan before editing rules. Create a new preview on the **Sync** page after editing. Expand **Excluded Items** to see the path and URL for each browser. Approve and complete the new plan to resume automatic sync.

A folder rule names a root pair followed by folder names below it. It excludes the matching folders and all their descendants. A rule for `Favorites / Bookmarks Bar / Work / Drafts` excludes the `Drafts` folder within `Work` directly under Favorites and the bookmarks bar in both browsers. Folders with the same names under the Bookmarks Menu and Other bookmarks are not excluded. All folders with the same path are excluded.

The folder choices also include each root pair itself. Choosing a root pair excludes everything under it. Use this to sync only Favorites and the bookmarks bar, or only the Bookmarks Menu and Other bookmarks.

A URL rule begins with a scheme, as in `https://example.com/private/*`. It matches the complete stored URL and is case-sensitive. The wildcard `*` matches zero or more characters. Domain rules match the URL’s lowercased host name. `example.com` matches only that domain, and `*.example.com` matches subdomains such as `news.example.com`.

If a paired item matches a rule in one browser, both copies are excluded. Each browser keeps its own copy, and changes to excluded items stay local. A plan is put on hold if it would delete, move, or rename a folder containing excluded items.

When you remove a rule or an item no longer matches in either browser, the app compares the current state of items returning to sync. A copy present in only one browser is a candidate for addition. If both copies have different values, check the conflict in the preview. After removing a rule, every non-excluded item present on only one side is a candidate for addition. This preserves items whose other copy disappeared while excluded.

### Writing to Safari

In regular mode, Safari writeback is enabled under Favorites and the Bookmarks Menu. Sample Mode reads only bundled data. See the [P3 verification results](docs/p3-safari-plist-verification.md#p3-verification-with-real-data-and-go-decision).

Quit Safari before applying changes to it. The app copies the original plist into `Safari Backups/` and replaces the file atomically with updated bookmarks and `Sync.Changes`. Operation History shows results verified by reading both browsers again on the Mac. To verify sync to an iPhone or iPad, check each device.

## Running in the background and pausing

**Open at Login** is disabled by default. To enable it, place the app in a fixed location and turn on **Open at Login** on the **Settings** page. The switch reflects the `SMAppService.mainApp` registration status. Only when macOS needs your approval, the app cannot be found, or registration fails does an explanation and **Open Login Items Settings** appear below the switch. Use **Open Login Items Settings** to check approval. Sample Mode leaves the registration alone.

**Pause Sync** stays in effect across app restarts. While paused, the app sends no new writes. Choose **Resume Sync** from the menu to request fresh reads. Commands already sent can finish while paused, so check Operation History and the current Chrome state. Chrome must be open with the extension running to refresh Chrome and resume sync.

After waking the Mac, the app pauses comparison and refreshes Safari. Chrome refreshes on a bookmark change after wake or on the next alarm. If Safari access or the Native Host connection returns, scheduled reads refresh both sides. An active plan continues once a fresh read verifies the previous operation. Conflicts or an unverified write put the plan on hold.

## Recovering from a backup

Backups store the full trees of both browsers before changes are applied. The app normally keeps the last 30 versions. If stored snapshots exceed 100 MiB, the app deletes the oldest completed records first. It can keep more than 30 versions to retain evidence for active plans or unresolved operations. If protected records reach the limit on their own, the app stops approving new plans that require backups. This limit applies to SQLite snapshots. The Safari Writer keeps copies of the original plist in `Safari Backups/`.

Find the right version in **Operation History** on the **History** page. Each record shows the pre-apply observation time and counts by change type. **Details** in each record shows the Chrome profile key.

1. Choose **Pause Sync** from the menu. Before importing a backup, check the results of commands already sent and complete or cancel any running plan. If item creation cannot be verified, record your findings and close the plan for review.
2. Click **Export Full Trees and Operation History** for the version you want to recover and choose a location. The app creates a folder whose name starts with `BookmarkBridge-backup-` and writes `safari.html` and `chrome.html` with each browser’s full tree. The same folder also holds `journal.json`, `safari.json`, and `chrome.json`. They contain the full trees, item IDs, and plan details.
3. Use the browser’s standard import to load `safari.html` or `chrome.html`. The file contains the browser’s full tree. Imports add entries, so select the items to keep and resolve duplicates in the browser.

Use the HTML import for recovery. Leave Safari’s live `Bookmarks.plist` in place.

### Resuming sync after recovery

Browsers can assign new IDs during import. Even when a name and URL match, a new ID may appear in the sync preview as a deletion and an addition.

1. Keep sync paused. Run **Read Safari Again** on the **Bookmarks** page and **Read and Send to App** in the extension. If a read needs confirmation, check the number of missing items in **Needs Your Attention**. If the removal was intended, click **Confirm Deletion and Save Backup Before Read**.
2. Click **Create Sync Preview** on the **Sync** page and review **ID Differences from the Baseline** under **Details** and the proposed changes to both browsers. Keep sync paused if changed IDs would cause unwanted changes.
3. **ID Differences from the Baseline** appears under **Details** in the preview while sync is paused. It lists the browser, title, ID, and URL of each item. Each item is marked either **ID absent from baseline** or **Baseline ID missing from latest read**. An item with the same title and URL under both marks received a new ID during import. The other browser gets a deletion and an addition for that item. There is no way to rebuild the sync baseline and pair items again from a first sync. Check the preview before approving a plan that contains deletions. If it contains deletions you did not intend, do not approve it and keep sync paused.
4. If the changes look right, choose **Resume Sync** from the menu to re-enable automatic sync. If you closed a plan for review, create and approve a fresh preview.

## Sync Log and Operation History

Open **Sync Log** on the **History** page to see timestamped events from newest to oldest. The log covers Safari and Chrome reads, sync previews and approvals, and the application and verification of changes. Hold and error events show reasons such as the conflict count or a wait for Safari to quit. The log records when a command is prepared for Chrome and when another read confirms its result.

**Operation History** on the same page shows results and recovery backups for each plan. Compare the plan ID under **Details** in Operation History with the ID in the Sync Log to trace the events for that plan. The Sync Log shows each plan ID under **Details** in its row.

The Sync Log stores the time and type of each event. Depending on the event, it also records the browser and counts, a categorized reason, or a plan ID. It excludes bookmark titles, URLs, domains, and folder paths. It also excludes profile keys, item IDs, raw errors, and manual findings. The latest 5,000 events are kept in SQLite on this Mac and survive app restarts. Operation History and backups contain the titles and URLs needed for recovery.

To inspect Apple Logger diagnostics during development, run the following command.

```sh
log stream --info --predicate 'subsystem == "com.mjun0812.BookmarkBridge"'
```

## Data storage

Observations and ID mappings live in `~/Library/Application Support/BookmarkBridge/observations.sqlite`, using GRDB and SQLite WAL mode. The directory is private to the user and the app writes to the database. The app assigns UUIDs by browser, profile, and external ID and keeps the previous and most recent observations. The database stores the browsers for which sync is enabled, exclusion rules, synced item mappings, and baselines. It also stores approved plans with operation IDs, pre-apply snapshots, and the sync log. The database and exported backups contain bookmark titles and URLs.

The Chrome extension sends the tree to the app on the same Mac through the Native Host. Chrome stores the profile key, installation ID, write attempts, and results. If the browsers are configured to sync through iCloud or a Google account, they handle updates to other devices.

## Uninstall

1. Turn off **Open at Login** on the **Settings** page and quit BookmarkBridge.
2. Remove the BookmarkBridge extension on `chrome://extensions`.
3. Delete `com.mjun0812.bookmarkbridge.json` from the registration directory. Standard Chrome uses `~/Library/Application Support/Google/Chrome/NativeMessagingHosts/`.
4. Remove the built app and Native Host. If you granted Full Disk Access, revoke it in System Settings.

To remove observations, Operation History, and backups, export any backups you need and delete `~/Library/Application Support/BookmarkBridge/` after quitting the app. Use the browser’s bookmark manager to edit any bookmarks the app applied.

## Development and testing

To isolate test data, set `BOOKMARKBRIDGE_HOME` to the same absolute path for the app and the Native Host. Keep the full path with `/bridge.sock` at or below 103 bytes for the UNIX socket. Standard Chrome registration cannot pass environment variables, so use a Native Host launcher wrapper for tests.

GitHub Actions runs the shared scheme tests, verifies the signatures and bundled licenses, and runs the Safari parser and Chrome extension tests. Local checks require Xcode, `jq`, and Node.js. The shared scheme covers tree structure, duplicates, and diffs. It also checks that the app retains observations after failure and handles profile isolation, WAL, and Safari permission errors. Other tests use synthetic trees and temporary plists to verify recovery after interruption, conflict and deletion approval, and two-way sync. An integration test launches the Native Host as a subprocess and sends a length-prefixed message through the UNIX socket to the app.

```sh
xcodebuild -project BookmarkBridge.xcodeproj -scheme BookmarkBridge \
  -configuration Debug -destination 'platform=macOS' \
  -derivedDataPath .build/DerivedData -onlyUsePackageVersionsFromResolvedFile test
codesign --verify --strict .build/DerivedData/Build/Products/Debug/BookmarkBridge.app
codesign --verify --strict .build/DerivedData/Build/Products/Debug/BookmarkBridgeNativeHost
scripts/check-safari.sh
```

The sync tests run the actual planner and SQLite store and check comparisons after restart. The extension tests substitute the Chrome API boundary to check write scope and protected items. Use a test Chrome profile and Safari in an isolated environment for manual Chrome connection and UI checks. Once sync is enabled, it covers all bookmarks in each browser, so do not test with the profile or Safari you use every day. The app reads and writes the Safari bookmarks of the signed-in macOS user, so test Safari with a dedicated macOS user.

```sh
node --check ChromeExtension/service-worker.js
node --check ChromeExtension/popup.js
node Tests/ChromeApplyTests.js
```

To check that Sample Mode opens, log in to macOS, make sure Python 3 is installed, and run the following script. The app stores synthetic data in a temporary directory.

```sh
scripts/check-app.sh .build/DerivedData/Build/Products/Debug/BookmarkBridge.app
```

See the [P0 verification notes](docs/p0.md) for the initial Safari read and Chrome Native Messaging checks and the [plist writeback instructions](docs/p3-safari-plist-verification.md) for running the Safari Writer in an isolated environment.

Report bugs on [GitHub Issues](https://github.com/mjun0812/BookmarkBridge/issues). Include the macOS, Safari, and Chrome versions. Give the steps to reproduce and describe what you expected and what actually happened. Use shareable synthetic data when attaching a database, backup, or screenshot that contains bookmark titles or URLs.

## Updating documentation

Use the Japanese README and the `*_ja.md` files under `docs/` as the source for documentation.
The maintainer gives update instructions in Japanese and edits the Japanese originals first.
Update the corresponding English README or document in the same change.
When changing text in the app or Chrome extension, update both English and Japanese strings.

## License

BookmarkBridge is distributed under the [MIT License](LICENSE). See [THIRD_PARTY_NOTICES](THIRD_PARTY_NOTICES) for licenses of dependencies. Both files are included in the app’s `Contents/Resources/`.
