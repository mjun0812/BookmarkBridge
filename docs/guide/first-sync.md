# Your first sync

[日本語](first-sync_ja.md)

Sync writes nothing until you click **Start Sync**. For example, a “Travel” bookmark found only in Safari Favorites appears as a proposed addition to the Chrome bookmarks bar.

## Check the folders

| Safari | Chrome |
| --- | --- |
| Favorites | Bookmarks bar |
| Bookmarks Menu | Other bookmarks |

Sync covers these two folder pairs and all their subfolders. It excludes Reading List, Chrome mobile bookmarks and bookmarks managed by an administrator.

**If Chrome shows two folders of the same kind**, only the Google Account folder syncs. To include device-only bookmarks, [save them to your Google Account](rules.md#bookmarks-saved-to-your-google-account) in Chrome before you start to avoid duplicates.

## Review both browsers

1. Check the Safari and Chrome item counts on **Sync**. If the Chrome count is missing, [check the connection](chrome.md).
2. To skip a folder, right-click it in **Bookmarks** and choose **Don’t Sync**. You can also [exclude URLs or domains](exclusions.md).
3. Return to **Sync**. If **Needs Your Attention** lists [conflicts](sync.md#resolve-conflicts), choose which version to keep.
4. Click **Show Contents…** under **Changes to Review**. In v0.8.0, open it from **Review the first sync** under **Needs Your Attention**.
5. Check what will be added or changed in each browser and where it will go.

If **Save a Copy…** is available, you can [save both browsers’ bookmarks](backups.md) here. In v0.8.0 you can export the automatic pre-sync backup afterward.

## Start syncing

When the changes look right, click **Start Sync**. This also approves large changes. Writes to Safari [wait until Safari quits](sync.md#waiting-for-safari-to-quit).

In **History**, click **Show Details…** on the sync row to check the result. From now on, small changes without deletions or conflicts apply automatically.

[If the first sync is missing](troubleshooting.md#the-first-sync-is-missing) · [Using BookmarkBridge](../guide.md)
