# Daily sync and approvals

[日本語](sync_ja.md)

After the [first sync](first-sync.md), BookmarkBridge syncs small changes automatically when they do not include deletions or conflicts.
For example, adding a bookmark in Safari also adds it to Chrome. Deleting a bookmark in Safari leaves it in Chrome until you approve the deletion.

The following diagram shows how detected changes flow through automatic sync, approval, and browser writes.

![Sync flow from change detection through approval and writes](../assets/sync-flow.svg)

## Check sync status

Click the bookmark icon in the menu bar to check the current status. When the icon shows an attention badge, click the top status item in the menu to open the item that needs action.

The following table lists the next step for each status.

| Status | Next step |
| --- | --- |
| Synced | Shows the last time both browsers matched. Check [History](history.md) for past changes. |
| Waiting for Safari | [Save your work and quit Safari](#waiting-for-safari-to-quit), or wait until the next time you quit it. |
| Approval or conflict | Review conflicts or deletions, choose what to keep, and approve the sync. |
| Connection or read error | Check connection and permissions in [When sync stops](troubleshooting.md). |

## Waiting for Safari to quit

While Safari is open, BookmarkBridge waits to write changes to Safari. You can continue working without interruption.
To apply changes immediately, save your work and quit Safari. You can also choose **Quit Safari…** from the menu or **Sync** and click **Quit Safari**. Choosing **Keep Safari Open** waits until you next quit Safari.

When Safari quits, BookmarkBridge clears the waiting state, reads Safari again, and asks the Chrome extension for a check. After confirming Chrome has not changed, it writes to Safari. If BookmarkBridge is not connected to the extension, it writes on the extension’s next check (within about 2 minutes).
After writing to Safari, BookmarkBridge requests another check from the extension to continue applying changes to Chrome.

## Resolve conflicts

When the same bookmark is renamed differently in both browsers, sync pauses until you choose which version to keep. The value you do not choose is overwritten.

When conflicts exist, **Needs Your Attention** lists each conflict type with its count and **Resolve**, with **Resolve All** above the list.

![Sync view showing conflicts waiting for selection](../assets/screen-sync-conflicts-ja.png)

1. Check the conflict types and counts under **Needs Your Attention** on **Sync**, then click **Resolve All**. To go through one type at a time, click **Resolve** on its row.
2. Compare the left and right columns and click **Use Safari** or **Use Chrome**. Conflicts appear one after another. Click **Later** to resume from the remaining items next time.
3. The sheet closes after the last conflict. Review your choices with **Review Choices** or **Details…** under **Changes to Review**, then click **Approve and Sync**. For the first sync, follow the [first sync instructions](first-sync.md).

If a conflicting value changes before approval, choose again.
For order conflicts, items in different positions and items on only one side are marked. Runs of three or more matching items can be expanded with **Show Full Order**.

If two different bookmarks were paired by mistake, change the title in one browser (and the URL if both share the same URL) before choosing, then refresh. The pair splits and each item is added to the other browser.
If a folder was deleted on one side while items inside it were edited on the other side, choose which side to keep for the whole folder.

## Approve deletions

1. Under **Changes to Review** on **Sync**, click the button with the deletion count, such as **Review Deletions (4)…**.
2. Check the target browser, path, and URL. If all deletions are intended, check the approval box and click **Done**.
3. Once deletions are approved, click **Approve and Sync**. If the changes update before approval, the checkbox resets so you can review them again.

## Approve large changes

Changes affecting 25 or more items per target browser, or 2 or more items covering at least 10% of the synced items before sync, require approval. This includes adding 2 or more items to an empty browser.
Open **Details…** and review **Scale of Changes** for the per-browser counts, percentages, and re-approval reason, then click **Approve and Sync**. For the first sync, follow the [first sync instructions](first-sync.md).

## Cancel an approved sync

While an approved sync is waiting, the status heading on **Sync** reads **Syncing…** and **Cancel Approved Sync** appears. Clicking it cancels the approved sync and rebuilds the planned changes.

## Pause and resume

After the first sync starts, turn off the **Automatic Sync** switch in the toolbar or choose **Pause Sync** from the menu to pause sync. Sync stays paused after restarting the app.
While paused, BookmarkBridge does not send sync writes, run scheduled Safari reads, or build sync plans. Manual edits in **Bookmarks** still work while paused.
Commands already sent before pausing may still run afterward, so check [History](history.md) and Chrome.

### Preview changes before resuming

While paused, click **Check Current Contents** on **Sync** to read Safari again and view per-browser change counts under **Contents to Sync When Resumed**. If counts cannot be finalized, BookmarkBridge shows the number of conflicts or items that need fixing instead.
Click **Details…** to inspect the change list and scope. Even when counts are not finalized, you can still inspect ID differences against the sync baseline. You cannot approve changes or resolve conflicts from this preview.

Pausing marks the Chrome read as stale, so a waiting notice appears until a fresh read arrives. If the extension is connected, clicking **Check Current Contents** fetches it within seconds; otherwise it arrives on the next extension check (within about 2 minutes).

To resume, turn the switch back on or choose **Resume Sync** from the menu and wait for both browsers to be read. Chrome must be open with the extension running to refresh Chrome and resume sync.

## After waking from sleep

When your Mac wakes from sleep, BookmarkBridge stops comparing and reads both browsers again.
If sync is not paused and the extension is connected, BookmarkBridge requests an immediate full read from Chrome. Otherwise Chrome refreshes on the next bookmark change or scheduled check (within about 2 minutes).

If the refreshed reads confirm the result of the previous operation, BookmarkBridge continues the active plan. If conflicts or unconfirmed writes remain, it holds the sync.

For pairing and comparison details, see [How sync and reading work](rules.md). If sync does not progress, see [When sync stops](troubleshooting.md).
