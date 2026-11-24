# BookmarkBridge

[Japanese](README_ja.md)

BookmarkBridge is a macOS menu bar app that compares Safari and Chrome bookmarks and syncs the contents of one folder you choose in each browser. It can add, update, move, reorder and delete folders and bookmarks. Use the sync preview to review the first sync, conflicts, deletions and large changes.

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

Quit any running instance of BookmarkBridge and launch Sample Mode to explore the comparison window. Choose **Open Comparison** from the book icon in the menu bar. Sample Mode stores observations for the `sample` profile and uses the bundled [synthetic Safari plist](Tests/Fixtures/safari-sample.plist) and [Chrome test tree](P0/fixtures/chrome-get-tree.json).

```sh
open .build/DerivedData/Build/Products/Debug/BookmarkBridge.app --args --sample
```

The bundled data appears in **Bookmark Trees**. Repeated reads of the same bundled data show no changes in **Changes Since Last Read**. Sample Mode runs without Safari permissions or the Chrome extension. Connect both browsers in regular mode to approve managed folders, preview a sync, resolve conflicts, or see the resulting operation history.

## First connection

1. Quit any running instance of BookmarkBridge. Run the following from the repository root to install the app and Native Host.

   ```sh
   products="$PWD/.build/DerivedData/Build/Products/Debug"
   install_dir="$HOME/Applications/BookmarkBridge"
   mkdir -p "$install_dir"
   ditto "$products/BookmarkBridge.app" "$install_dir/BookmarkBridge.app"
   install -m 755 "$products/BookmarkBridgeNativeHost" "$install_dir/BookmarkBridgeNativeHost"
   ```

2. Launch the installed `BookmarkBridge.app` without arguments. Choose **Open Comparison** from the menu and open **Bookmark Trees** to check the Safari read status.

   If Safari reports a permission error, click **Open Full Disk Access Settings**. You can also open **Privacy & Security** and then **Full Disk Access** in System Settings. Add and grant access to the installed `BookmarkBridge.app` and restart it.

3. Open `chrome://extensions` in the Chrome profile you want to sync. Enable **Developer mode**, choose **Load unpacked**, and select the repository’s `ChromeExtension/` folder.
4. From the repository root, register the Native Host using its absolute path. This example uses the standard per-user registration directory for Chrome. For a test browser, use its own `NativeMessagingHosts` directory.

   ```sh
   scripts/register-native-host.sh \
     "$HOME/Applications/BookmarkBridge/BookmarkBridgeNativeHost" \
     "$HOME/Library/Application Support/Google/Chrome/NativeMessagingHosts"
   ```

5. Use the same profile key in the app and extension. The default is `chrome-default` in both.
   To change the key, open **Sync** → **Managed Folders** → **Chrome Connection Details** in the app. Enter a key and click **Select**.
   Enter the same key under **Connection Settings** in the extension. Use 1–64 letters (A–Z or a–z), digits, hyphens, or underscores.
6. In the app, choose **Open Comparison**, go to **Bookmark Trees**, and click **Refresh Safari**.
   In the Chrome profile from step 3, open the extension and click **Read and Send to App**.
   The connection is ready when the extension shows the number of items received and the app shows **Last read succeeded** for both browsers.

If you cannot connect, check each browser’s read status in **Bookmark Trees**. If Chrome fails to update, verify that the app is open and the extension is loaded in the correct profile. Make sure the profile keys match and the Native Host is registered with the correct absolute path.

### Reconnect after an update or move

Quit the app before replacing the installed app and Native Host with a new build. The Native Host registration still works if its absolute path stays the same. Reload the extension on `chrome://extensions` in the relevant profile after updating it. If you moved `ChromeExtension/`, load it from the new location. If Safari reports a permission error after an update or move, check Full Disk Access for the current app and restart it.

If you moved the Native Host, locate `com.mjun0812.bookmarkbridge.json` in the registration directory and move it aside. The registration script stops if a registration file already exists. Repeat step 4 with the new absolute path.

After the update or move, launch the app in regular mode and repeat step 6 to check the connection.

## Reading Safari

In regular mode with sync unpaused, the app reads `~/Library/Safari/Bookmarks.plist` about every two minutes and when the Mac wakes. **Refresh Safari** in the menu or comparison window also reads the file, including while sync is paused. The app compares file size, modification time, and file number before and after the read.

If access is missing, the app displays an error with instructions. Safari uses a private plist format. When the app encounters unknown items, it pauses comparison updates until it can read the input successfully.

## Connecting Chrome

BookmarkBridge works with one Chrome profile at a time. Load `ChromeExtension/` unpacked in Developer mode without the Chrome Web Store. When you click a button in the extension to read bookmarks, it calls `getTree()`. The data reaches the app through the Native Host and a UNIX socket restricted to the current user.

The extension also reads the full tree at startup, when bookmarks change, and on an alarm about every two minutes. Reads and writes run serially, and overlapping change events are combined. **Read and Send to App** reads the bookmarks. **Check and Apply Sync** reads them and checks for sync changes. The extension uses the bookmarks API to apply changes from approved plans or plans that qualify for automatic sync.

The extension ID is `hgimejephbekmgjfehlmgafofnamihog`. The Native Host name is `com.mjun0812.bookmarkbridge`. The registration script restricts `allowed_origins` to that extension ID and stops if a registration already exists. The P0 test extension shares the ID. Load the product extension and the P0 extension in separate profiles.

To switch Chrome profiles, choose a different profile key and stop sending bookmarks from the old profile. A profile key is a label you choose. The app verifies the extension installation separately when you approve managed folders.

If Chrome policy restricts Developer mode or Native Messaging, check with your administrator.

## Bookmark trees and comparison

The app shows the read status for each browser. **Last read succeeded** reports the time of the last successful read. Check the browser for its current running state and cloud sync progress. **Saved, awaiting refresh** shows the tree saved before the app restarted. Comparisons become available after a successful read. During a refresh or after an error, only the saved tree is available.

If more than five minutes pass without a successful Chrome read, the app marks it as awaiting refresh at the next scheduled check. When a scheduled read finds identical data, the app keeps the previous changes and sync preview and updates the observation time.

| Tab                     | What it shows                                                                                                                                                                    |
| ----------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Bookmark Trees          | The last successful read from each browser, including original order and duplicates. **Show Differences Only** narrows both trees to the items that differ between the browsers. |
| Changes Since Last Read | Additions, updates, moves, reorders, and deletions between the last two successful reads for the same browser and profile.                                                       |
| Sync                    | The sync preview and approval, managed folder settings, operation history, and sync log.                                                                                         |

The first read establishes the starting point and shows no changes. When an item changes and moves, both appear in **Changes Since Last Read**. Use the sync preview to see which items match and where changes would apply.

**Show Differences Only** is available once both browsers have been read successfully in this session. When it is on, both trees show only the items that differ between the browsers and the folders that contain them. Safari Favorites and the Chrome bookmarks bar, and the Safari Bookmarks Menu and Chrome Other bookmarks, count as the same place, so different root names are not differences. The app counts the items that share a folder path, title, and URL, and an item differs when the counts differ. Each differing item is marked **Safari only** or **Chrome only** when the other browser has none, or shows the count in each browser otherwise. The comparison does not infer item identity or sync direction. Order is not a difference; turn the switch off to compare order in **Bookmark Trees**.

Comparison updates pause when all previously present URLs disappear or when the app detects malformed data, unknown items, or missing protected roots. Even after a successful read, the app asks for confirmation if at least 25 items disappeared or if the count exceeds `max(2, previous item count / 10)`, using integer division. It keeps the last successful observation while waiting for confirmation.

Open **Sync** → **Preview** to check how many items disappeared from the browser and from the managed folder. If the deletion was intentional, click **Confirm Deletion and Save Backup Before Read**. This saves the previous observation as HTML under `Acquisition Backups/` in `~/Library/Application Support/BookmarkBridge/`. You can then preview sync against the new observation. Use the browser’s standard import to recover from the HTML backup.

## Syncing managed folders

1. If you are starting with a new Chrome profile, create a regular folder under the bookmarks bar or another root. The app can complete the first Chrome read when such a folder exists, even if Chrome has no bookmark URLs. Choose **Refresh Safari** in the app and **Read and Send to App** in the Chrome extension.
2. In **Sync** → **Managed Folders**, select one folder from each browser, then click **Approve Folder Pairing**.
3. Click **Open Preview**, then **Create Sync Preview**. Check the full folder paths, the proposed changes for each browser, and any reasons the plan is on hold. If you change the folder selection, approve the new pairing before creating a preview.
4. Click **Approve Plan and Save Backup** after checking the scope. The approved plan will start on the next Chrome read. Click **Check and Apply Sync** in the extension to check immediately.
5. Open **Operation History** in the app to verify the results for both browsers.

After upgrading the extension, reload it at `chrome://extensions`. Choose regular managed folders. Protected roots and organization-managed items are outside sync scope. The app associates the folder pairing with the Chrome profile key and the extension installation ID. If you clear the extension’s storage, approve the pairing again to record the new installation ID.

The first sync pairs items when their title, URL, and type match under corresponding parent folders and the match is unique on both sides. Items present on only one side are candidates for addition. If duplicate names or URLs make a match ambiguous, organize those items in the browsers and refresh. Once the first sync is verified, the app tracks matched items by their IDs in both browsers.

The app compares titles, URLs, parent folders, and order against the last state verified in both browsers. When a conflict puts sync on hold, compare the full paths and values in the preview and choose which version to keep for each conflict. If a folder was deleted on one side and its descendants were edited on the other, choose a version for the whole subtree. If an item moved outside a managed folder or combined moves would create a folder cycle, review the hierarchy in the browsers and refresh.

After the first sync, small changes without deletions or conflicts apply automatically on scheduled reads. Approve deletions for each plan.
The app asks for approval again when a browser would have at least 25 affected items, or at least 2 affected items that account for 10% or more of the items previously in scope. It also asks when adding at least 2 items to a managed folder with no items in scope.
For each browser, the preview compares the affected item count with the original item count and shows the percentage affected. It also shows the operation count and the reason for approval.

Sync pauses after a failed read or while a large drop awaits confirmation. After confirming the drop, approve any deletions proposed by sync in the preview.

Before writing, the app saves snapshots of both browsers and operation IDs in SQLite. In Chrome, it creates an item with a temporary title and reads Chrome again to confirm the item ID before setting the final title. If the connection drops, the app compares the extension’s recorded attempt with a new bookmark tree before continuing. If it cannot verify that the item was created, it stops retries to prevent duplicates.

If that happens, use **Preview** to find the affected item and temporary title in the Chrome profile you sync. The profile key is under **Managed Folders** → **Chrome Connection Details**. If you find an item with the temporary title, check whether it is the intended item. Set the final title in Chrome or clear out duplicates as appropriate. Record what you found and click **Record Findings and Close Plan for Review**. Operation History keeps the operation ID, recorded attempt, findings, and pre-apply backup. Run **Refresh Safari** and **Read and Send to App**, then review and approve a new preview. A mismatch between the planned and actual URL also puts sync on hold.

### Excluding items from sync

After approving a folder pairing, open **Sync** → **Managed Folders** → **Exclude from Sync**. Choose a subfolder or enter a URL or domain pattern. Click **Add** to save it or **Delete** beside a rule to remove it.
Complete or cancel the approved plan before editing rules. Create a new preview after editing. Expand **Excluded Items** to see the path and URL for each browser. Approve and complete the new plan to resume automatic sync.

Subfolder rules match the relative path from each managed folder. A rule for `Work / Drafts` excludes the `Drafts` folder within `Work` and all its descendants in both browsers. All folders with the same relative path are excluded.

A URL rule begins with a scheme, as in `https://example.com/private/*`. It matches the complete stored URL and is case-sensitive. The wildcard `*` matches zero or more characters. Domain rules match the URL’s lowercased host name. `example.com` matches only that domain, and `*.example.com` matches subdomains such as `news.example.com`.

If a paired item matches a rule in one browser, both copies are excluded. Each browser keeps its own copy, and changes to excluded items stay local. A plan is put on hold if it would delete, move, or rename a folder containing excluded items.

When you remove a rule or an item no longer matches in either browser, the app compares the current state of items returning to sync. A copy present in only one browser is a candidate for addition. If both copies have different values, check the conflict in the preview. After removing a rule, every non-excluded item present on only one side is a candidate for addition. This preserves items whose other copy disappeared while excluded.

### Writing to Safari

In regular mode, Safari writeback is enabled for the approved managed folder. Sample Mode reads only bundled data. See the [P3 verification results](docs/p3-safari-plist-verification.md#p3-verification-with-real-data-and-go-decision).

Quit Safari before applying changes to it. The app copies the original plist into `Safari Backups/` and replaces the file atomically with updated bookmarks and `Sync.Changes`. Operation History shows results verified by reading both browsers again on the Mac. To verify sync to an iPhone or iPad, check each device.

### Editing Safari bookmarks manually

In **Bookmark Trees**, right-click an item inside the approved managed folder on the Safari side to edit it. An edit changes only the Safari bookmarks file. The next sync plans the change for Chrome.

| Menu item           | Action                                                                                                                                                |
| ------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------- |
| Delete…             | After confirmation, deletes a bookmark, or a folder with its contents. The confirmation for a folder shows how many items it holds                    |
| Move Up / Move Down | Swaps the item with the previous or next item in the same folder. **Move Up** is unavailable for the first item, and **Move Down** for the last       |
| New Folder…         | Adds an empty folder with the name you enter at the end of the selected folder. Leading and trailing spaces are removed, and a blank name is rejected |

The managed folder itself offers only **New Folder…**. Items outside the managed folder and items on the Chrome side cannot be edited. While **Show Differences Only** is on, some siblings are hidden, so **Move Up** and **Move Down** are not shown. A folder that contains items excluded from sync cannot be deleted, because the next sync would hold the deletion on the other side. An excluded item itself can be deleted.

To edit, approve the managed folder pairing and read Safari after the app starts. Editing is unavailable in Sample Mode and while sync is applying changes. Editing remains available while sync is paused. If Safari is running when you edit, the app leaves the file unchanged and asks you to quit Safari. The app also leaves the file unchanged and shows the reason if the Safari tree on screen no longer matches the bookmarks file, an approved plan is still pending, or an item creation has not been verified.

The original plist goes to `Safari Backups/`, the same place sync uses for its Safari writes. Each edit adds one manual edit event to **Sync Log**. Edits do not appear in **Operation History**. The next sync plans a deletion as a Chrome deletion, and Chrome changes only after you approve the deletion in the preview.

## Running in the background and pausing

**Open at Login** is disabled by default. To enable it, place the app in a fixed location and select **Open at Login** from the menu. The menu shows the `SMAppService.mainApp` registration status, including approval requests and registration failures. Use **Open Login Items Settings** to check approval. Sample Mode leaves the registration alone.

**Pause Sync** stays in effect across app restarts. While paused, sync sends no writes to either browser. Manual edits on the Safari side of **Bookmark Trees** remain available. After pausing, choose **Refresh Safari** to read Safari again before you edit. Choose **Resume and Refresh** to request fresh reads. Commands already sent can finish while paused, so check Operation History and the current Chrome state. Chrome must be open with the extension running to refresh Chrome and resume sync.

After waking the Mac, the app pauses comparison and refreshes Safari. Chrome refreshes on a bookmark change after wake or on the next alarm. If Safari access or the Native Host connection returns, scheduled reads refresh both sides. An active plan continues once a fresh read verifies the previous operation. Conflicts or an unverified write put the plan on hold.

## Recovering from a backup

Backups store the full trees of both browsers before changes are applied. The app normally keeps the last 30 versions. If stored snapshots exceed 100 MiB, the app deletes the oldest completed records first. It can keep more than 30 versions to retain evidence for active plans or unresolved operations. If protected records reach the limit on their own, the app stops approving new plans that require backups. This limit applies to SQLite snapshots. The Safari Writer keeps copies of the original plist in `Safari Backups/`.

Find the right version in **Sync** → **Operation History**. Each record shows the pre-apply observation time, managed folders, and counts by change type. **Operation Details** shows the Chrome profile key.

1. Choose **Pause Sync** from the menu. Before importing a backup, check the results of commands already sent and complete or cancel any running plan. If item creation cannot be verified, record your findings and close the plan for review.
2. Click **Export Managed Folders as HTML** for the version you want to recover. For the full trees, item IDs, and plan details, use **Export Full Trees and Operation History**. It saves `journal.json`, `safari.json`, and `chrome.json`.
3. Use the browser’s standard import to load `safari-managed.html` or `chrome-managed.html`. Imports add entries, so select the items to keep and resolve duplicates in the browser.

Use the HTML import for recovery. Leave Safari’s live `Bookmarks.plist` in place.

### Resuming sync after recovery

Browsers can assign new IDs during import. Even when a name and URL match, a new ID may appear in the sync preview as a deletion and an addition.

1. Keep sync paused. Run **Refresh Safari** in the app and **Read and Send to App** in the extension. If an acquisition needs confirmation, check the number of missing items. If the removal was intended, click **Confirm Deletion and Save Backup Before Read**.
2. Click **Create Sync Preview** and review **ID Differences from the Baseline** and the proposed changes to both browsers. Keep sync paused if changed IDs would cause unwanted changes.
3. To pair items using their new IDs, create a new managed folder in each browser with matching recovered content. Refresh both browsers, approve the new pairing, and review the initial matches and changes while sync is paused.
4. If the changes look right, choose **Resume and Refresh** to re-enable automatic sync. If you approved new managed folders or closed a plan for review, create and approve a fresh preview.

## Sync Log and Operation History

Open **Sync** → **Sync Log** to see timestamped events from newest to oldest. The log covers Safari and Chrome reads, sync previews and approvals, the application and verification of changes, and manual edits. Hold and error events show reasons such as the conflict count or a wait for Safari to quit. The log records when a command is prepared for Chrome and when another read confirms its result.

**Operation History** shows results and recovery backups for each plan. Compare the plan ID under **Operation Details** with the ID in the Sync Log to trace the events for that plan.

The Sync Log stores the time and type of each event. Depending on the event, it also records the browser and counts, a categorized reason, or a plan ID. It excludes bookmark titles, URLs, domains, and folder paths. It also excludes profile keys, item IDs, raw errors, and manual findings. The latest 5,000 events are kept in SQLite on this Mac and survive app restarts. Operation History and backups contain the titles and URLs needed for recovery.

To inspect Apple Logger diagnostics during development, run the following command.

```sh
log stream --info --predicate 'subsystem == "com.mjun0812.BookmarkBridge"'
```

## Data storage

Observations and ID mappings live in `~/Library/Application Support/BookmarkBridge/observations.sqlite`, using GRDB and SQLite WAL mode. The directory is private to the user and the app writes to the database. The app assigns UUIDs by browser, profile, and external ID and keeps the previous and most recent observations. The database stores folder pairings, exclusion rules, synced item mappings, and baselines. It also stores approved plans with operation IDs, pre-apply snapshots, and the sync log. The database and exported backups contain bookmark titles and URLs.

The Chrome extension sends the tree to the app on the same Mac through the Native Host. Chrome stores the profile key, installation ID, write attempts, and results. If the browsers are configured to sync through iCloud or a Google account, they handle updates to other devices.

## Uninstall

1. Disable **Open at Login** from the menu and quit BookmarkBridge.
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

The sync tests run the actual planner and SQLite store and check comparisons after restart. The extension tests substitute the Chrome API boundary to check write scope and protected items. Use test folders for manual Chrome connection and UI checks.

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
