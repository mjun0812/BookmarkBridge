# Troubleshoot sync

[日本語](troubleshooting_ja.md)

Choose **Open BookmarkBridge** in the menu bar. On **Sync**, check each browser’s read status and **Needs Your Attention**.

| Symptom | First check |
| --- | --- |
| Safari cannot be read | [Grant Full Disk Access](#safari-cannot-be-read). |
| No reply from Chrome | [Check the extension and profile](#chrome-does-not-connect). |
| First sync missing | [Check the conditions for starting](#the-first-sync-is-missing). |
| Will write to Safari when you quit it | [Save your work and quit Safari](sync.md#waiting-for-safari-to-quit). |
| Deletions or conflicts awaiting review | [Review and approve changes](sync.md). |
| Bookmarks suddenly disappeared | [Check the missing item count](reading.md#when-many-bookmarks-disappear). If unexpected, leave it unapproved and [check the recovery steps](restore.md). |
| Only some items sync | Check [exclusions](exclusions.md) and [unmatched items](rules.md#pairing-items). |

## Safari cannot be read

On first use, [grant access to Safari bookmarks](../start.md#allow-access-to-safari-bookmarks). After updating the app, [grant access again](update.md) even if the switch is already on.

After you close the Full Disk Access guide window, you can reopen it from the menu bar status line or from **Allow Access to Safari Bookmarks** in **Needs Your Attention** for as long as the Safari permission error remains.
The guide checks for access as soon as you return to BookmarkBridge and every three seconds while the guide is open. When access is granted, the app reads Safari again.

## Chrome does not connect

1. Open `chrome://extensions` in the synced profile. Check that the [BookmarkBridge extension](chrome.md) is enabled. Opening another profile does not switch connections.
2. Reload the extension. If **Needs Your Attention** shows **Could not connect to Chrome**, click **Connect Again**.
3. If the connection still fails, reopen BookmarkBridge from under `/Applications` or `~/Applications`.

BookmarkBridge waits about ten seconds for Chrome to respond before trying again. **Connect Again** appears after three unsuccessful attempts.

If the Chrome read does not update, make sure the app is running and that the extension is loaded in the profile chosen under **Chrome Connection** on the **Settings** page.
The extension keeps trying to connect about every 30 seconds even while the app is not running, so a Chrome read arrives within about 30 seconds of opening the app.
To send one without waiting for the app to ask or for the extension's next check, open the extension in the connected profile and click **Read and Send to App**.

If **Needs Your Attention** shows **BookmarkBridge is not registered with Chrome**, follow its description.
It appears when the app was opened from outside `Applications` or could not write the registration file.
If Chrome policy restricts developer extensions or Native Messaging, check the settings with your administrator.

## The first sync is missing

The first sync appears once all of the following hold.

- Chrome is connected
- Both browsers have been read
- The app can identify one root of each of the two kinds in each browser
- Sync is not paused
- No approved sync remains

The app can read a new Chrome profile with no bookmark URLs and continue reading folder changes while the profile has no URLs.
While no Chrome read has arrived yet or the last one is stale, the short note on the **Sync** page says that the app is waiting for word from the Chrome extension.

If the app cannot identify the roots, it makes no first sync and shows why in **Needs Your Attention**.
Examples are a root missing in either browser, two or more roots of the same kind with no way to tell which belongs to the Google Account, and a Chrome root that cannot be changed.
If the roots cannot be identified after sync has started, sync is put on hold, and both the menu bar status line and **Needs Your Attention** show it. In both cases, reading and comparing keep working.

## Chrome folders changed

If signing in to or out of Chrome changes the Chrome folders to sync, sync stops and does not start again with the new folders on its own.
Click the status line under the menu bar warning icon to open the **Sync** page. Under **Needs Your Attention**, click **Start a New First Sync** to review what will sync with the new folders.
If signing out removes the bookmarks saved to your Google Account from Chrome, BookmarkBridge does not delete any Safari bookmarks. The app asks you to confirm the removal as a read in which many bookmarks disappeared, even when Chrome has no bookmarks saved only on this device.

## Chrome could not confirm a new item

To avoid duplicate bookmarks, the app stops resending a creation it cannot verify.

1. Open the Chrome profile you sync, and check the item and temporary title shown in **Needs Your Attention**.
2. If an item with the temporary title remains, check whether it is the intended item, then set its final title in Chrome or remove items you do not need.
3. Click **Check…** in that item, enter in the sheet what you found or cleaned up, and click **Record Findings and Close Plan for Review**. The sheet closes once the findings are recorded.
4. Read both sides again with **Sync Now** in the menu and **Read and Send to App** in the Chrome extension, review the contents the app makes again, and click **Approve and Sync**.

The plan's operation IDs, attempt record, findings, and pre-apply backup stay in that sync's row on the **History** page.

## If the problem persists

Check [History](history.md) for the time and reason sync stopped, then [report the problem](../development.md#reporting-bugs).
