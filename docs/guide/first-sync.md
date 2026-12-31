# First sync

[日本語](first-sync_ja.md)

BookmarkBridge does not write to either browser until you click **Start Sync**.
For example, if a bookmark named "Travel" exists only in Safari Favorites, it appears as an addition to the Chrome Bookmarks Bar.

## Check the synced folders

The following diagram shows the two synced folder pairs and the folders excluded from sync.

![Synced folder pairs and excluded folders](../assets/folder-pairs.svg)

| Safari | Chrome |
| --- | --- |
| Favorites | Bookmarks Bar |
| Bookmarks Menu | Other Bookmarks |

BookmarkBridge syncs the contents of these two pairs, including subfolders.
Reading List, Chrome Mobile Bookmarks, and managed bookmarks are not synced.

If Chrome shows two folders of the same type, only the Google Account copy is synced.
To include bookmarks saved only on this device without creating duplicates, [save them to your Google Account](rules.md#bookmarks-saved-to-a-google-account) in Chrome first.

## Review changes before writing

On the first sync, **Sync** shows the planned changes along with synced and unpaired item counts.

![First sync review screen](../assets/screen-first-sync-ja.png)

1. Check the Safari and Chrome item counts on **Sync**. If Chrome counts do not appear, check [Load the Chrome extension](../start.md#load-the-chrome-extension).
2. To skip a folder, right-click it in **Bookmarks** and choose **Don’t Sync**. You can also [exclude URLs or domains](exclusions.md).
3. Return to **Sync**. If **Needs Your Attention** lists any [conflicts](sync.md#resolve-conflicts), choose which version to keep.
4. Click **Details…** under **Changes to Review**.
5. Review which items will be added or updated in Safari and Chrome, including their folder locations.

To keep the current state before syncing, click **Back Up Now** under **Changes to Review** to [save a backup of both browsers](backups.md#save-a-manual-copy). A checkmark and the save time appear next to the button when the backup is saved.

## Start syncing

When the changes look right, click **Start Sync**. This also approves large changes.
While Safari is open, writes to Safari wait [until you quit Safari](sync.md#waiting-for-safari-to-quit).

After sync finishes, open **Show Details…** on the sync row in **History** to verify the result.
From then on, small changes without deletions or conflicts sync automatically.

If the first sync does not appear, see [First sync does not appear](troubleshooting.md#first-sync-does-not-appear). For everyday sync operations, see [Daily sync and approvals](sync.md).
