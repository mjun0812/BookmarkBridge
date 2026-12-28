# Safari Bookmark Writeback via the Plist

[Japanese](safari-plist-writer_ja.md)

On November 19, 2026, BookmarkBridge adopted direct writes to `Bookmarks.plist`, reversing the original decision to avoid editing the file. It edits the bookmark tree and records changes in `Sync.Changes` when CloudKit sync metadata is present. A single atomic replacement saves both.

## Rationale

The [preliminary Safari writer investigation](../verification/safari-writer-investigation.md) found no public API for applying incremental updates to personal Safari bookmarks. It verified Accessibility edits in a synthetic AppKit window. Committing edits in Safari and propagating them through iCloud remained untested at that point. Safari's HTML import supports additions and manual recovery.

BookMacster and Synkmark work directly with the Safari bookmarks file. Their developers reported fixing a bug that left some operations out of `Sync.Changes`. Safari Bookmarks Sync generates change records for additions and deletions and prompts Safari to save so it can process the queue. BookmarkBridge uses those references for the file format and change records, and uses Safari UUIDs to identify existing items. [Sheep Systems' read and write approach](https://sheepsystems.com/bookmacster/HelpBook/SSYMH.04.04.html), [Sheep Systems' fix report](https://sheepsystems.com/discuss/YaBB.pl?num=1671528361/16#16), [Safari Bookmarks Sync iCloud format](https://github.com/lengmuning/bookmarks/blob/145a1ef81b7103e02b2fe9aef06001e57242a01d/docs/SYNC-V2.md#icloud)

## Write conditions

The writer limits changes to the contents of `BookmarksBar` and `BookmarksMenu`. It does not edit the roots themselves, other items directly under the top level, or the Reading List. It allows moves between the two roots. It uses UUIDs to identify items for additions and updates as well as moves, reorders, and deletions. It preserves the original plist format, items outside the edit scope, existing sync metadata, and unknown keys. It verifies operations against a detached read, then uses file coordination and Safari's lock when writing. It stops if the lock is held or if the source file has changed since the read. Safari must be closed to replace its live file. The writer saves the pre-replacement bytes in a dedicated backup. [Safari Bookmarks Sync locking code](https://github.com/lengmuning/bookmarks/blob/145a1ef81b7103e02b2fe9aef06001e57242a01d/macos-app/BookmarksSyncCore/BookmarksFile.swift#L134)

Operations recorded in `Sync.Changes` remain pending until Safari processes them. The app records the write result on the Mac. Verify iCloud propagation on another device. The file format is private to Safari, so repeat verification on a copy and in an isolated environment after macOS or Safari updates. [Isolated verification procedure](../verification/safari-plist-writeback.md)

## Decision to enable writeback

On November 20, 2026, the author decided to enable Safari writeback after testing on a daily-use Mac and iPhone. The [verification results](../verification/safari-plist-writeback.md#verification-with-real-bookmarks) describe what the test covered, which criteria it did not meet, and what remained unverified at the time.
