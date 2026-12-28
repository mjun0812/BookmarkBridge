# View history

[日本語](history_ja.md)

In **History**, check sync results under **Sync Log** and per-browser changes under **Browser Changes**.
To restore bookmarks to an earlier state, see [Backups and restore](backups.md).

## Sync Log

**Sync Log** lists sync rows and event rows together in reverse chronological order under **Today**, **Yesterday**, or date headings. When no records exist, a single line indicates that no sync has run yet.

![History Sync Log view](../assets/screen-history-ja.png)

### Sync rows

Each sync row represents one approved sync, including small changes that synced automatically. A row shows the time, status, and per-browser change counts.

The five possible statuses are as follows.

| Status | Meaning |
| --- | --- |
| Synced | Results were verified in both browsers and sync completed. |
| Waiting to sync | Approved and waiting for the Chrome extension check or for Safari to quit. |
| Stopped | Approved, but halted by an error or waiting to verify a Chrome creation. |
| Canceled | The approved sync was canceled. |
| Verified and closed | The Chrome creation check was recorded and the sync was closed. |

Click **Show Details…** to view the stop reason, change list, and timestamped timeline from approval to verification. The same sheet includes **Export Backup** and **Details** (hold reason, plan ID, operation ID, and pre-sync read time).

### Event rows

Event rows show standalone events in one line without a plan ID. They include preparing the first sync, pausing and resuming, read failures, reads waiting for confirmation, deletions or conflicts waiting for approval, failed approvals, and syncs removed due to retention limits.

Repeated identical events on the same day are collapsed into one row showing the count and the first occurrence time. Routine read starts, successful reads, and plan rebuilds are not recorded, and older records of those events are hidden.

## Browser Changes

The **Browser Changes** tab compares the previous and current valid reads for the same browser and profile, showing additions and updates, moves and reorders, and deletions. If an item was both edited and moved, both changes appear.

## What is stored in history

Event records store the timestamp and event type, along with the target browser, count, categorized reason, and plan ID when relevant. They do not store bookmark titles, URLs, domains, folder paths, extension installation IDs, item IDs, raw error strings, or manually entered verification notes.

BookmarkBridge keeps the latest 5,000 event records in SQLite on your Mac, deleting older records beyond that limit. History persists across app restarts. Approved sync records and backups include titles and URLs required for recovery.
