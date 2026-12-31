# Update and uninstall

[日本語](update_ja.md)

Finish or cancel any approved sync before updating. Standard updates keep your sync data and settings.
If you are updating from an older connection model, check [Updating from older versions](#updating-from-older-versions) first.

## Update the app

Update using the method you installed with.

- Homebrew: Run `brew upgrade --cask mjun0812/tap/bookmarkbridge` in Terminal.
- Install script: Run the [install script command](../start.md#install-with-the-install-script) again.

## Re-grant access and reload the extension

Distributed builds use ad-hoc signing, so Full Disk Access must be granted again after each update.

1. Click **Open Full Disk Access Settings**, then toggle **BookmarkBridge** off and back on.
2. If Safari still cannot be read, select the old entry, click **−** to remove it, and [add the current app again](../start.md#allow-safari-access).
3. Open `chrome://extensions` in the synced Chrome profile and click the reload button on the BookmarkBridge extension.
4. Confirm that **Sync** shows checkmarks and item counts for both browsers.

## Uninstall

**Export any [backups you need](backups.md) before uninstalling.** Deleting app data removes sync history and automatic backups. Bookmarks already written to Safari and Chrome remain in your browsers.

1. Turn off **Open at Login** in **Settings**, then quit BookmarkBridge.
2. Remove the BookmarkBridge extension on `chrome://extensions` in Chrome.
3. For Homebrew, run `brew uninstall --cask --zap mjun0812/tap/bookmarkbridge`. For the install script, delete `~/Applications/BookmarkBridge/` and [BookmarkBridge’s data storage](connection.md#data-storage).
4. Revoke Full Disk Access for BookmarkBridge in System Settings.

## Moving the app

If you move the app to a different `Applications` folder, launch it from the new location. BookmarkBridge automatically updates Chrome’s registration file to point to the moved app.
Any Chrome registration created manually in an older version is also replaced on first launch. Once updated, the standalone `~/Applications/BookmarkBridge/BookmarkBridgeNativeHost` from older versions is no longer used and can be deleted.

After moving the app, confirm that **Sync** shows checkmarks and item counts for both browsers.

## Updating from older versions

When updating from a version that synced a single chosen folder pair or did not select a Chrome profile in the app, finish or cancel any approved sync first. A leftover approved plan blocks starting the first sync after updating.
Updates from those older versions do not carry over saved Chrome reads, folder pairs, sync baselines, or exclusion rules; select the Chrome profile again and start from the first sync. Update the app and Chrome extension together.

If a previous sync is still open, resolve it as follows.

- If **History** shows a sync as **Waiting to sync** or **Stopped**, let it finish or click **Cancel Approved Sync** on **Sync**. A plan waiting to verify writes cannot be canceled, so refresh both browsers to let it complete.
- If a plan cannot verify a Chrome creation, click **Check…** on **Check the item created in Chrome**, record what you verified, and hold the plan.
- If you already updated with an approved sync still open, **A sync from the previous connection remains** appears and Chrome stays disconnected. Click **Cancel Approved Sync** on that notice to cancel even a plan waiting for verification and allow BookmarkBridge to connect to Chrome. Any partially written changes or temporary items starting with `BookmarkBridge pending` will appear in the next first sync so you can review and clean them up in Chrome.
