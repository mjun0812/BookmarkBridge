# Backups and restore

[日本語](backups_ja.md)

BookmarkBridge automatically backs up all bookmarks from both browsers before writing changes.
You can also save a manual copy at any time and restore bookmarks into your browser from the exported HTML files.

## Export an automatic pre-sync backup

To revert to an earlier state, choose an automatic backup by timestamp and export it.

![Backups tab in History](../assets/screen-backups-ja.png)

1. Open **History**, switch to the **Backups** tab, and open **Automatic Backups Before Sync**.
2. Check the pre-sync read time and list of changes.
3. Click **Export Backup** and choose a destination folder.

The exported folder contains `safari.html` and `chrome.html` with the full bookmark trees, along with `safari.json`, `chrome.json`, and the sync journal `journal.json`. Backups include bookmark titles and URLs.

## Save a manual copy

To save a copy of both browsers at any time, open the **Backups** tab in **History**, check both browsers’ read times and item counts, and click **Save a Copy…**. Before the first sync, you can also click **Save a Copy…** under **Changes to Review** on **Sync**.

Both browsers must be read before saving. If **Check Current Contents** appears while paused, click it first to refresh both browsers.
Because scheduled Safari reads stop while paused, clicking **Save a Copy…** reads Safari again and cancels if that read fails. Chrome bookmarks use the latest snapshot received from the extension.

BookmarkBridge creates a timestamped folder at the chosen destination and writes `safari.html`, `chrome.html`, `safari.json`, and `chrome.json`, including excluded items. Manual copies do not count toward the automatic backup retention limit.

## Restore from a backup

Browser import adds items alongside existing bookmarks. Pause sync before importing so duplicates or unintended deletions do not propagate to the other browser.

Follow these four steps to restore from a backup.

![Four-step backup restore workflow](../assets/restore-flow.svg)

### 1. Pause sync

1. Finish or cancel any active sync or edit. Commands already sent may still run after pausing, so check [History](history.md) and Chrome. If [an item created in Chrome cannot be verified](troubleshooting.md#cannot-verify-an-item-created-in-chrome), record the verification and hold the plan first.
2. Choose **Pause Sync** from the menu bar and confirm sync is paused.
3. [Export the automatic backup](#export-an-automatic-pre-sync-backup) from the date you want to restore, or use a manual copy folder.

### 2. Import into the browser

Use the browser’s built-in bookmark import feature and choose `safari.html` in Safari or `chrome.html` in Chrome. **Do not replace Safari’s `Bookmarks.plist` directly with a backup file.**

Compare the imported items with existing bookmarks and clean up duplicates.

### 3. Review before resuming

1. While still paused, open the **Backups** tab in **History** and click **Review Before Resuming**.
2. If a sharp drop appears, check the [missing item count](rules.md#when-bookmarks-drop-sharply). Click **Confirm as Intended Deletion and Save Pre-Read Backup** only if the cleanup was intentional.
3. Open **Details…** under **Changes on Resume** and inspect **ID Differences from Sync Baseline** along with the planned changes for both browsers.

Because importing assigns new IDs, bookmarks with the same title and URL appear under both **IDs Not in Baseline** and **Baseline IDs Missing on Re-read**. That results in deletions and additions in the other browser, so stay paused if anything looks unintended. There is no option to rebuild the sync baseline from scratch.

### 4. Resume sync

If the preview looks right, choose **Resume Sync** from the menu. If you held a previous plan, review the rebuilt plan and click **Approve and Sync**. If unintended deletions appear, do not approve—pause sync again.

## Backup retention

Automatic backups store full pre-sync snapshots of both browsers in SQLite, normally keeping the latest 30 generations. When the total exceeds 100 MiB, BookmarkBridge removes the oldest finalized records first.

Active plans and evidence for unconfirmed operations are protected from deletion, so more than 30 generations may remain. If protected records alone reach the size limit, BookmarkBridge stops creating new backups and blocks new sync approvals.
This limit applies to SQLite snapshots; pre-write Safari plists are stored separately in `Safari Backups/`.
