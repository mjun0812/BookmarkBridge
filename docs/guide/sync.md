# Review and approve changes

[日本語](sync_ja.md)

After [the first sync](first-sync.md), small changes without conflicts or deletions apply automatically. For example, adding a single bookmark in Safari adds it in Chrome. Deleting the same bookmark in Safari leaves it in Chrome until you approve the deletion.

## Waiting for Safari to quit

While Safari is running, BookmarkBridge waits to write to it. You can keep working. To apply changes now, save your work and quit Safari.

In v0.8.0, quit Safari directly. If the menu or **Sync** offers **Quit Safari…**, you can also use that command and confirm with **Quit Safari**. Choose **Keep Safari Open** to wait until you next quit.

When Safari quits, BookmarkBridge clears the waiting message, reads Safari again and asks the extension to check Chrome. It writes to Safari once that check confirms Chrome has not changed. Without a connected extension, the write happens at the extension's next check, within about 2 minutes.
After writing to Safari, the app asks the extension for the next check at once, and the changes to Chrome follow.

## Resolve conflicts

If you give the same bookmark different titles in each browser, sync pauses until you choose which title to keep. The other value will be lost.

1. Check the conflict types and counts in **Needs Your Attention** on **Sync** and click **Choose…**.
2. Compare the two columns and choose **Use Safari** or **Use Chrome**. The next conflict appears automatically. Choose **Later** to pick up at the next unresolved conflict.
3. The sheet closes after your final choice. Check **Review Choices** or **Show Contents…** under **Changes to Review**, then click **Approve and Sync** or **Start Sync** for the first sync. If a conflicting value changes, choose again.

For order conflicts, the app marks items that differ in position or appear on just one side. Click **Show Full Order** to expand runs of three or more items in the same order.

If two unrelated bookmarks were paired, before choosing, change the item's title in one browser (and also the URL if they share it) so that they are no longer similar, and read again. The pair is split, and each item is added to the other browser.
If a folder was deleted on one side and an item inside it was edited on the other, choose which side to keep for the whole folder.

## Approve deletions

1. Open **Review Deletions** with the item count in **Changes to Review** on **Sync**. In v0.8.0, click **Show Deletions…** in **Needs Your Attention**.
2. Check the destination browser, path and URL. Select the approval checkbox only if all the deletions are intentional. Click **Done** if shown.
3. Once the deletions are approved, click **Approve and Sync**. If the contents change, review them again because the checkbox clears.

## Approve large changes

Approval is required if a change affects at least 25 items in one browser, or at least two items making up 10% or more of its previous sync scope. Adding two or more items to an empty browser also counts. Open **Show Contents…** and check the counts, percentages and reasons for renewed approval under **Scale of Changes**. Click **Approve and Sync**, or **Start Sync** for the first sync.

## Cancel an approved sync

While an approved sync waits, the status heading on the **Sync** page reads **Syncing…** and **Cancel Approved Sync** appears among the main actions. Clicking it cancels the approved sync, and the app makes the contents again.

[If sync stalls](troubleshooting.md) · [Matching and comparison rules](rules.md)
