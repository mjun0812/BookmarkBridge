# Update and uninstall

[日本語](update_ja.md)

Finish or cancel approved syncs before updating. A routine update preserves data and settings. If you are moving from an older connection method, first check [notes on older versions](#upgrading-from-older-versions).

## Update the app

- For Homebrew, run `brew upgrade --cask mjun0812/tap/bookmarkbridge` in Terminal.
- For install.sh, rerun the [installation command](../start.md#without-homebrew).

## Grant access again and reload the extension

Distributed builds use ad hoc signing, so grant Full Disk Access again after each update.

1. Click **Open Full Disk Access Settings**. Turn **BookmarkBridge** off and back on.
2. If Safari still cannot be read, click **−** to remove the old entry and [add the current app](../start.md#allow-access-to-safari-bookmarks).
3. Open `chrome://extensions` in the synced profile and click the reload button on the BookmarkBridge extension.
4. Check **Sync** in BookmarkBridge for check marks and item counts for both browsers.

## Uninstall

**[Export backups](backups.md) you want to keep first.** Removing app data deletes sync records and automatic backups. Bookmarks already in your browsers stay there.

1. Turn off **Open at Login** in **Settings** and quit BookmarkBridge.
2. Remove the BookmarkBridge extension on `chrome://extensions` in Chrome.
3. For Homebrew, run `brew uninstall --cask --zap mjun0812/tap/bookmarkbridge`. For install.sh, remove `~/Applications/BookmarkBridge/` and the files listed in [Data storage](storage.md).
4. Revoke Full Disk Access for BookmarkBridge in System Settings.

## Moving the app

If you move the app to another place under `Applications`, open it again there. The app points the Chrome registration to the moved app.
The first launch also replaces a Chrome registration that an earlier version created in Terminal.
After that, `~/Applications/BookmarkBridge/BookmarkBridgeNativeHost`, which an earlier version placed apart from the app, is no longer used and can be deleted.
When the update or move is done, open the app and check thon the **Sync** page shows a check mark and an item count for both browsers.

## Upgrading from older versions

When updating from an earlier version, first let any approved sync finish or cancel it. If an approved plan is still waiting to run, the first sync cannot start after the update.
Updating from a version that synced one chosen folder pair, or from a version in which the app did not choose the Chrome profile, does not carry over the saved Chrome reads, folder pair, sync baseline, or exclusion rules. After the update, choose the Chrome profile again and start from a first sync.
When updating from a version in which the app did not choose the Chrome profile, update the app and the extension together.

- If the **History** page shows a sync marked **Waiting to sync** or **Stopped**, let it finish or cancel it with **Cancel Approved Sync** on the **Sync** page. A plan whose write result is awaiting verification cannot be cancelled, so read both browsers again to let it continue.
- For a plan whose item creation in Chrome cannot be verified, **Check the item created in Chrome** appears instead of the cancel button. Click **Check…** in that item to open a sheet, enter what you found in Chrome under **Findings from Chrome**, and click **Record Findings and Close Plan for Review**.
- If you update while an approved sync remains, **A sync from the previous connection remains** appears and the app does not connect to Chrome. Click **Cancel Approved Sync** in that item to cancel it, even while its write result awaits verification, and the app then connects to Chrome. Changes already partly written appear in the next first sync. If Chrome still has an item with a temporary title that starts with `BookmarkBridge pending`, it also appears in the first sync, so check it and clean it up in Chrome.
