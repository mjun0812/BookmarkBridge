# Save a backup

[日本語](backups_ja.md)

To undo a change, choose an automatic backup from before the change. If you already have the HTML files, go to [Restore a backup](restore.md).

## Export an automatic backup

1. Open **History**. In v0.8.0, click **Show Details…** for the sync you want to undo. If you have a **Backups** tab, open **Automatic Backups Before Sync** there.
2. Check the pre-apply read time and the changes.
3. Click **Export Backup** and choose a destination.

The folder contains `safari.html` and `chrome.html` with the complete bookmark trees, plus `safari.json`, `chrome.json` and the sync record `journal.json`. Backups include bookmark titles and URLs.

## Keep a separate copy of current bookmarks

This option requires a version with **Save a Copy…**. To keep a copy before your first sync in v0.8.0, export bookmarks from each browser first.

In **History**, open **Backups**, check both browsers’ read times and item counts, and click **Save a Copy…**. You can also do this in **Changes to Review** before starting the first sync. Both reads must be fresh. If **Check Current Contents** appears while sync is paused, click it to refresh both reads.

Pausing sync also stops scheduled Safari reads. While paused, clicking **Save a Copy…** reads Safari again and cancels the export if that read fails. The copy uses the latest Chrome bookmarks received from the extension.

The app captures both browsers’ bookmarks, including excluded items, before the destination picker opens. The app creates a dated folder containing `safari.html`, `chrome.html`, `safari.json` and `chrome.json`. These manual copies do not count toward the automatic backup limit.

## Backup retention

Backups store snapshots of the full trees of both browsers before changes are applied in SQLite, and the app normally keeps the last 30 versions.
When the total exceeds 100 MiB, the app deletes the oldest completed records first.
It never deletes evidence for running plans or for operations whose outcome is unresolved, so more than 30 versions can remain. If the protected records alone reach the limit, the app stops new backups and approvals.
This limit applies to the SQLite snapshots. The plist from before each Safari write is saved separately in `Safari Backups/`.
