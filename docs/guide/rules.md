# Sync rules

[日本語](rules_ja.md)

## What syncs

Sync covers every folder and bookmark under these two root pairs.

- Safari Favorites (`BookmarksBar`) and the Chrome bookmarks bar
- The Safari Bookmarks Menu (`BookmarksMenu`) and Chrome Other bookmarks

The roots themselves, other items directly under Safari's top level, the Reading List, Chrome mobile bookmarks, and administrator-managed bookmarks are outside sync scope.
If a browser syncs with iCloud or a Google Account, that browser carries changes to your other devices.

## Bookmarks saved to your Google Account

If you sign in to Chrome with a Google Account without turning on Chrome sync, Chrome has two bookmarks bars and two Other bookmarks folders.
This is because Chrome keeps the bookmarks saved to your Google Account apart from those saved only on this device.
BookmarkBridge then syncs the ones saved to your Google Account and neither reads nor writes the ones saved only on this device.
Below the folder pairs on the **Sync Scope** page, the app says so and shows how many items are saved only on this device. Before the first sync starts, the **Sync** page also shows this advice below its short note.

To sync the bookmarks saved only on this device too, first save them to your Google Account from the profile menu in Chrome, then click **Start Sync**.
If you start sync before saving them, Chrome may show the same bookmarks twice.

## Pairing items

On every sync, the app pairs items that are not yet paired between the two browsers.
It starts directly under Favorites and the bookmarks bar, and under the Bookmarks Menu and Other bookmarks, and pairs items the same way inside folders it has paired.
Once items are paired, the app tracks them by the IDs it saved for both browsers.

Within corresponding parent folders, it first looks for a match with the same type, title, and URL. When that match is the only one on each side, the app pairs them even if other items share the title.
Among the remaining items, items of the same type with the same title or the same URL count as similar, and when a similar item is the only one on each side, the app pairs the two.
An item present on only one side becomes a candidate for addition to the other.

When either browser has two or more similar items in the same folder, the items can’t be matched.
For example, one browser may have two bookmarks with the same title and URL. Or one browser may have two bookmarks with the same title and different URLs, while the other has one bookmark with that title and a URL that differs from both.
Only items that can’t be matched are left out of sync, and the other items still sync. When a folder is left out, everything in it is left out too.
You can review these items with **Show Items…** under **Sync Scope**. Sync keeps running, so the menu bar icon does not change.

To get them matched, delete the duplicates in the browser when either browser has more than one item with the same type, title, and URL. Otherwise, change the items so that each browser has only one similar item. After the next read, they are paired on the next sync.
If you move a synced item into a folder that can’t be matched, sync is put on hold. Move the item out of that folder or clean up the duplicate folders.

## Comparing changes

The app compares titles, URLs, parent folders, and order against the last state confirmed in both browsers.
A move between root pairs is also a move in the other browser. For example, an item moved from Favorites to the Bookmarks Menu in Safari moves from the bookmarks bar to Other bookmarks in Chrome.
Different root names and different positions at the top level are not differences.

Sync stops if a synced item moves outside sync scope, such as into Chrome mobile bookmarks.
In that case, or if several moves would make a folder contain itself, check the folders in the browsers and read again.

## When changes are recalculated

The app makes the sync contents itself, so there is no button to make them.
It makes them again whenever a browser read, a sync setting, or an exclusion rule changes. While an approved sync is waiting, it does not make them again.

Once sync has started, turning the switch off pauses sync. There is no way to turn sync off for good.
The app ties sync to the Chrome connection (the profile and the extension installation ID). If you choose another profile, or reinstall the extension and connect to the new one with **Reconnect**, the first sync appears again as a new sync with no exclusion rules.

## Write safeguards

Before writing, the app saves snapshots of both browsers and operation IDs in SQLite.
In Chrome, it creates an item with a temporary title and sets the final title only after a fresh read confirms the new item's ID.
If the connection drops, it compares the attempt record saved by the extension with a freshly read tree before continuing.
If it cannot confirm that an item was created, it stops resending to avoid duplicates. A mismatch between a browser's URL format and the plan also puts sync on hold.

The app can write below Safari Favorites and the Bookmarks Menu. Safari’s file format is private and may change with macOS or Safari updates.

When writing, the app copies the original plist to `~/Library/Application Support/BookmarkBridge/Safari Backups/`, then replaces the plist, saving the bookmarks and `Sync.Changes` in one step.
The **History** page shows the results on the Mac after the app reads both browsers again. BookmarkBridge cannot guarantee when iCloud will deliver changes or how simultaneous edits on different devices will resolve. Check the results on each iPhone or iPad.
