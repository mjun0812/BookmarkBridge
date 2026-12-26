# Restore a backup

[日本語](restore_ja.md)

Importing adds items to the bookmarks already in your browser. Pause sync before importing to avoid sending duplicates or unintended deletions to the other browser.

## 1. Pause sync

1. Finish or cancel pending syncs and edits. Commands already sent may still run after pausing, so check [History](history.md) and Chrome. If [Chrome could not confirm a new item](troubleshooting.md#chrome-could-not-confirm-a-new-item), record your findings and close the plan for review.
2. Choose **Pause Sync** in the menu bar and confirm that sync is paused.
3. [Export a backup](backups.md) for the date you need, or use the folder of a copy you saved earlier.

## 2. Import bookmarks

Use the bookmark import feature in the browser you want to restore. Choose `safari.html` for Safari or `chrome.html` for Chrome. **Never replace Safari’s `Bookmarks.plist` directly with a backup.**

Compare imported and existing items. Decide which ones to keep and remove duplicates.

## 3. Review changes before resuming

1. Stay paused. In **History**, open **Backups** and click **Review Before Resuming**. In v0.8.0, click **Read and Send to App** in the Chrome extension, then **Check Current Contents** on **Sync**.
2. If items disappeared, [check the counts](reading.md#when-many-bookmarks-disappear). Click **Confirm Deletion and Save Backup Before Read** only if the cleanup was intentional.
3. Open **Show Contents…** under **Contents to Sync When Resumed**. Check **ID Differences from the Baseline** and the changes planned for each browser.

If importing assigned a new ID, the same title and URL appear under both **ID absent from baseline** and **Baseline ID missing from latest read**. The other browser would see a deletion and an addition. Stay paused if any changes are unexpected. There is no command to reset the baseline and pair everything from scratch.

## 4. Resume sync

If the changes look right, choose **Resume Sync** in the menu. If you closed a plan for review, check the rebuilt changes and click **Approve and Sync**. If you see an unintended deletion, leave it unapproved and pause again.
