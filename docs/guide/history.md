# Check sync history

[日本語](history_ja.md)

In **History**, open **Sync Log** for sync results or **Browser Changes** to see what changed in each browser. To recover an earlier version, [restore a backup](restore.md).

## Sync Log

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

## Browser Changes

The **Browser Changes** tab compares the last two successful reads of the same browser and profile, and shows additions and updates, moves and reorders, and deletions.
When an item was edited and moved at the same time, both changes appear.

## What the event record keeps

The event record stores the time and kind of each event, and depending on the event, the browser, counts, a reason the app classified, and a plan ID.
It does not store bookmark titles, URLs, domains, folder paths, extension installation IDs, item IDs, raw error text, or findings you entered by hand.
The latest 5,000 events are kept in SQLite on this Mac, and older ones are deleted when the limit is exceeded. They remain after the app restarts.
Records of approved syncs and backups contain the titles and URLs needed for recovery.
