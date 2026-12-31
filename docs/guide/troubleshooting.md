# When sync stops

[日本語](troubleshooting_ja.md)

Open **BookmarkBridge** from the menu bar and check both browsers’ read status and **Needs Your Attention** on **Sync**.

The following table lists where to start for each symptom.

| Symptom or message | What to check first |
| --- | --- |
| Cannot read Safari | Grant [Full Disk Access](#cannot-read-safari). |
| No response from Chrome | Check the [extension and profile](#cannot-connect-to-chrome). |
| First sync does not appear | Check the [required conditions](#first-sync-does-not-appear). |
| Will write to Safari when you quit it | [Save your work and quit Safari](sync.md#waiting-for-safari-to-quit). |
| Waiting for deletion or conflict approval | [Review and approve changes](sync.md). |
| Sudden drop in bookmarks | Check the [missing item count](rules.md#when-bookmarks-drop-sharply). If unintended, do not confirm it; [apply a backup](backups.md#inspect-and-apply-from-the-backup-list). |
| Only some items do not sync | Check [exclusion rules](exclusions.md) and [item pairing](rules.md#item-pairing). |

## Cannot read Safari

For initial setup, see [Allow Safari access](../start.md#allow-safari-access). After updating the app, you must [grant Full Disk Access again](update.md#re-grant-access-and-reload-the-extension) even if it already appears turned on in System Settings.

Even after closing the Full Disk Access prompt, you can reopen it from the menu bar status line or **Allow Access to Safari Bookmarks** under **Needs Your Attention** while the error persists. Returning to BookmarkBridge with the prompt open checks access immediately; it also checks every 3 seconds while Settings is open and reloads Safari once granted.

## Cannot connect to Chrome

1. Open `chrome://extensions` in the synced profile and verify the [BookmarkBridge extension](../start.md#load-the-chrome-extension) is enabled. Opening a different profile does not change the sync target.
2. Reload the extension. If **Could not connect to Chrome** appears under **Needs Your Attention**, click **Connect Again**.
3. If it still does not connect, relaunch BookmarkBridge from `/Applications` or `~/Applications`.

BookmarkBridge waits about 10 seconds after opening Chrome and retries if there is no response. After three failed attempts, **Connect Again** appears.

If Chrome reads do not update, verify that BookmarkBridge is running and that the profile running the extension matches the one selected under **Chrome Connection** on **Settings**. The extension retries connecting every ~30 seconds while the app is closed, so a read arrives within ~30 seconds of launching the app. To send immediately, open the extension popup in the connected profile and click **Read and Send to App**.

If **BookmarkBridge is not registered with Chrome** appears under **Needs Your Attention**, follow the instructions shown. This occurs when the app was launched outside `Applications` or could not write the registration file. If Chrome enterprise policies restrict unpacked extensions or Native Messaging, check with your administrator.

## First sync does not appear

The first sync appears when all of the following conditions are met.

- BookmarkBridge is connected to Chrome
- Both browsers have been read
- Two roots can be uniquely identified in each browser
- Sync is not paused
- No approved sync is waiting

A new Chrome profile with zero URLs can still be read, including folder-only changes. If Chrome’s read has not arrived yet or is stale, the summary on **Sync** notes that it is waiting for the extension.

Roots cannot be determined if a root is missing in either browser, if two roots of the same type exist without an identifiable Google Account root, or if Chrome’s root is unmodifiable. In those cases, BookmarkBridge does not build the first sync and shows the reason under **Needs Your Attention**. If roots become ambiguous after sync has started, sync pauses while reads and diff views continue working.

## Chrome folders changed

When signing in to or out of Chrome changes the synced Chrome folders, BookmarkBridge stops syncing instead of restarting automatically with the new folders.

Click the status line under the menu bar attention icon to open **Sync**, then click **Start a New First Sync** under **Needs Your Attention** to prepare a first sync with the new folders. Signing out and clearing Google Account bookmarks in Chrome does not delete Safari bookmarks; instead, the drop is held for confirmation as a sharp decrease even if zero device-only bookmarks remain.

## Cannot verify an item created in Chrome

To prevent duplicate bookmarks, BookmarkBridge pauses retries until the creation result is confirmed.

1. Open the synced Chrome profile and check the item and temporary title listed under **Needs Your Attention**.
2. If an item with the temporary title remains, verify whether it is the intended item, then rename it to the final title or clean up unwanted items in Chrome.
3. Click **Check…** on the notice, enter what you found or cleaned up, and click **Record Findings and Close Plan for Review**.
4. Run **Sync Now** from the menu and **Read and Send to App** from the Chrome extension to refresh both sides, then review the rebuilt plan and click **Approve and Sync**.

The plan’s operation ID, attempt records, verification notes, and pre-sync backup remain on that sync row in **History**.

## Still stuck

Check the stop time and reason in [History](history.md) and file an issue following [Reporting bugs](../development.md#reporting-bugs).
