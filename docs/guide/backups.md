# Backups and restore

[日本語](backups_ja.md)

BookmarkBridge automatically backs up all bookmarks from both browsers before writing changes.
You can also save manual backups inside the app, inspect their contents from the backup list, and apply them directly.

## Inspect and apply from the backup list

Manual backups and automatic pre-sync backups appear together in newest-first order under **Backups** in the sidebar.

![Backups view](../assets/screen-backups-ja.png)

1. Open **Backups** and select a backup from the list.
2. Switch between the **Safari** and **Chrome** tabs to inspect the bookmark tree at that point in time.
3. Click **Apply This Backup** to review the planned changes against your current bookmarks.
4. Confirm the changes and click **Apply Now**.

BookmarkBridge automatically saves a backup of your current bookmarks before applying, so you can always go back. Restoring updates synced folders and leaves excluded items untouched.

You can also apply a backup while a [sharp drop in bookmarks](rules.md#when-bookmarks-drop-sharply) is held for confirmation.

To save a copy as files on disk, open a backup and click **Export**. The exported folder contains `safari.html` and `chrome.html` with the full bookmark trees, along with `safari.json` and `chrome.json` (plus `journal.json` for pre-sync backups).

## Save a manual copy

To save a backup of both browsers at any time, open **Backups** and click **Back Up Now**. Before the first sync, you can also click **Back Up Now** under **Changes to Review** on **Sync**.

When the backup is saved, a checkmark and the save time appear on both **Sync** and **Backups**. The app stores the backup internally and adds it to the top of the list. You can delete manual backups you no longer need from their detail sheet.

Both browsers must be read before saving. If **Check Current Contents** appears while paused, click it first to refresh both browsers.
Because scheduled Safari reads stop while paused, clicking **Back Up Now** reads Safari again and cancels if that read fails. Chrome bookmarks use the latest snapshot received from the extension.

## Manual restore from exported HTML

Browser import adds items alongside existing bookmarks. Pause sync before importing so duplicates or unintended deletions do not propagate to the other browser.

Follow these four steps to restore from a backup.

![Four-step backup restore workflow](../assets/restore-flow.svg)

### 1. Pause sync

1. Finish or cancel any active sync or edit. Commands already sent may still run after pausing, so check [History](history.md) and Chrome. If [an item created in Chrome cannot be verified](troubleshooting.md#cannot-verify-an-item-created-in-chrome), record the verification and hold the plan first.
2. Choose **Pause Sync** from the menu bar and confirm sync is paused.
3. In **Backups**, open the backup from the date you want to restore and [export it](#inspect-and-apply-from-the-backup-list).

### 2. Import into the browser

Use the browser’s built-in bookmark import feature and choose `safari.html` in Safari or `chrome.html` in Chrome. **Do not replace Safari’s `Bookmarks.plist` directly with a backup file.**

Compare the imported items with existing bookmarks and clean up duplicates.

### 3. Review before resuming

1. While still paused, click **Check Current Contents** on **Sync**. If the Chrome read time is earlier than your import, wait about 2 minutes for it to update.
2. If a sharp drop appears, check the [missing item count](rules.md#when-bookmarks-drop-sharply). Click **Confirm Deletion and Save Backup Before Read** only if the cleanup was intentional.
3. Open **Details…** under **Contents to Sync When Resumed** and inspect **ID Differences from the Baseline** along with the planned changes for both browsers.

Because importing assigns new IDs, bookmarks with the same title and URL appear under both **ID absent from baseline** and **Baseline ID missing from latest read**. That results in deletions and additions in the other browser, so stay paused if anything looks unintended. There is no option to rebuild the sync baseline from scratch.

### 4. Resume sync

If the preview looks right, choose **Resume Sync** from the menu. If you held a previous plan, review the rebuilt plan and click **Approve and Sync**. If unintended deletions appear, do not approve—pause sync again.

## Backup retention

Automatic backups store full pre-sync snapshots of both browsers in SQLite, normally keeping the latest 30 generations. When the total exceeds 100 MiB, BookmarkBridge removes the oldest finalized records first.

Active plans and evidence for unconfirmed operations are protected from deletion, so more than 30 generations may remain. If protected records alone reach the size limit, BookmarkBridge stops creating new backups and blocks new sync approvals.
This limit applies to automatic backups. Manual backups stay until you delete them. Pre-write Safari plists are stored separately in `Safari Backups/`.
