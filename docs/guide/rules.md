# How sync and reading work

[日本語](rules_ja.md)

This page documents how BookmarkBridge reads, pairs, compares, and writes bookmarks between Safari and Chrome.

## Sync scope

BookmarkBridge syncs all folders and bookmarks inside two root pairs.

![Synced folder pairs and excluded folders](../assets/folder-pairs.svg)

- Safari Favorites (`BookmarksBar`) and Chrome Bookmarks Bar
- Safari Bookmarks Menu (`BookmarksMenu`) and Chrome Other Bookmarks

The roots themselves, other top-level Safari items, Reading List, Chrome Mobile Bookmarks, and managed bookmarks are excluded.
If iCloud or Google Account sync is enabled in your browsers, syncing to other devices is handled by each browser.

## Bookmarks saved to a Google Account

Signing in to a Google Account in Chrome without turning on Chrome Sync produces two Bookmarks Bars and two Other Bookmarks folders: one stored in your Google Account and one stored only on this device.

BookmarkBridge syncs only the Google Account copy and does not read or write the device-only copy. **Sync Scope** displays a note with the device-only count below the folder pair diagram, and **Sync** shows the same note before the first sync starts.

To include device-only bookmarks in sync, save them to your Google Account from Chrome’s profile menu before starting sync. Starting sync first can result in duplicate bookmarks in Chrome.

## Reading Safari and Chrome

While sync is not paused, BookmarkBridge reads `~/Library/Safari/Bookmarks.plist` on launch, every ~2 minutes, and on wake from sleep. You can trigger an immediate read with **Sync Now** while sync is on, or **Check Current Contents** on **Sync** while paused.

BookmarkBridge compares file size, modification time, and inode before and after reading. Because Safari’s plist is a private format, BookmarkBridge does not update diffs if unknown items are detected.

Both **Sync** and **Bookmarks** show per-browser read status in the header: a checkmark, item count, and last read time when valid, or **Can’t read** with the reason under **Needs Your Attention**. While **Bookmarks** shows **Saved Copy**, it displays the last saved tree and refreshes diffs once a valid read succeeds.

If no valid Chrome read arrives for 5 minutes, the next scheduled check marks Chrome as waiting for a fresh read. When a scheduled read returns identical data, BookmarkBridge keeps the prior changes and plan and updates only the last observed time. The initial read is saved as the baseline with no changes.

## When bookmarks drop sharply

BookmarkBridge does not update diffs if all URLs disappear from a browser or if it detects invalid formatting, unknown items, or a missing protected root. If every URL disappeared, restore a backup [manually](backups.md#manual-restore-from-exported-html).

Even when the tree is valid, if 25 or more items disappear—or more than `max(2, floor(previous count / 10))` items—the read is held for confirmation while preserving the last valid observation and pausing sync.

Check the missing counts for the whole browser and for synced items under **Needs Your Attention**. Only if the deletion was intentional, click **Confirm Deletion and Save Backup Before Read**. BookmarkBridge exports the previous observation as HTML to `~/Library/Application Support/BookmarkBridge/Acquisition Backups/` and rebuilds the sync plan. Deletions still require approval under **Changes to Review**.

If the deletion was not intentional, do not confirm it. [Apply a backup](backups.md#inspect-and-apply-from-the-backup-list) instead. The planned changes compare the backup with the bookmarks left after the drop. Applying accepts the new read and exports the previous observation as HTML to the same folder. Missing items that are not synced do not come back, so import them from that HTML if you need them.

## Item pairing

On each sync, BookmarkBridge pairs unpaired items starting directly under each root pair and continuing inside paired folders. Once paired, items are tracked by their saved IDs in both browsers.

Within each matching parent folder, pairing follows this priority order.

1. Match items with the same type, title, and URL when unique on both sides (even if another item shares the same title).
2. Among remaining items, treat items with the same type and either the same title or the same URL as similar, and pair them if unique on both sides.
3. Items present on only one side become candidates to add to the other browser.

If two or more similar candidates exist in the same folder on either side, BookmarkBridge cannot pair them. Unpaired items (and their contents if folders) are skipped while other items continue syncing. Review skipped items from the warning before syncing or click the **Unmatched** count under **Sync Scope**. Sync does not pause and the menu bar icon does not change.

To resolve pairing, remove exact duplicates in your browser or edit items so only one similar item exists on each side, then refresh. Moving a synced item into an unpaired folder holds sync until you move it out or resolve the folder duplicates.

## Comparing changes and building plans

BookmarkBridge compares title, URL, parent folder, and order against the last mutually confirmed state. Moving an item across root pairs (for example, from Safari Favorites to Bookmarks Menu) moves it across the matching Chrome roots as well. Root names and top-level positions are ignored.

Moving a synced item outside synced roots (such as Chrome Mobile Bookmarks) or creating a folder cycle stops sync until you fix the hierarchy in the browser and refresh.

BookmarkBridge automatically rebuilds the sync plan whenever browser reads, sync settings, or exclusion rules change, except while an approved sync is waiting.
Sync state is tied to the Chrome connection (profile and extension installation ID). If you switch profiles or click **Reconnect** and connect to a new extension installation, BookmarkBridge starts a new first sync with no exclusion rules.

## Write safeguards

Before writing, BookmarkBridge saves snapshots of both browsers and operation IDs to SQLite.

In Chrome, new items are created with a temporary title and renamed to the final title only after re-reading confirms their IDs. If communication drops, BookmarkBridge compares attempt records stored in the extension against the refreshed tree before resuming. If a creation result cannot be verified or a browser URL differs from the plan, BookmarkBridge holds the sync to prevent duplicates or corruption.

Before modifying Safari Favorites or Bookmarks Menu, BookmarkBridge copies the original plist to `~/Library/Application Support/BookmarkBridge/Safari Backups/`, then replaces the plist atomically with both bookmarks and `Sync.Changes`.

After writing, BookmarkBridge reads both browsers again and records the local result in **History**. Propagation to iPhone or iPad can be verified on each device.
