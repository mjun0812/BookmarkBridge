# Verifying Safari Plist Writeback

[Japanese](safari-plist-writeback_ja.md)

Verify file updates on a copy of a synthetic plist, then test local changes in Safari under a dedicated macOS user. Use a dedicated Apple Account and test devices for iCloud propagation. Safari profiles share bookmarks, so use separate macOS users for isolation. [Safari writeback design](../adr/safari-plist-writer.md), [Bookmark sharing across Safari profiles](https://support.apple.com/en-us/105100)

## Verification with real bookmarks

On November 20, 2026, the author approved Safari writeback based on testing with real bookmark data on a daily-use Mac and iPhone. The Safari Writer test covered all five operations in the table below. The author verified each result in the Mac's plist after restarting Safari and in Safari on the iPhone.

The test used the Safari Writer CLI from commit `ade4757` and targeted `BookmarkBridge Test` under Favorites. The author checked the diff on a working copy before applying each operation to the live file with Safari closed. All times are JST.

| Operation | Time applied | Result verified in the Mac plist and on the iPhone                               |
| --------- | ------------ | -------------------------------------------------------------------------------- |
| Add       | 07:44        | One test bookmark appeared.                                                      |
| Update    | 08:35        | The new bookmark's title and URL changed.                                        |
| Move      | 09:05        | The bookmark moved to a test subfolder and disappeared from its previous folder. |
| Reorder   | 09:16        | The bookmark moved immediately after the control bookmark in the subfolder.      |
| Delete    | 09:26        | The test bookmark disappeared and the control bookmark remained.                 |

Bookmark content, counts, hierarchy, and order outside the test folder stayed the same. The author observed no duplicates, unintended losses, or reappearing deletions. Ancillary fields, including plist sync metadata, changed. The root and Safari's internal proxy UUIDs also changed in a control run that closed and reopened Safari without the writer.

The test used daily-use devices and fell short of the procedure's minimums of 100 operations and 24 hours of observation after the final operation. The test left cross-device convergence over time, conflicts during simultaneous edits, and live writeback through the app's full sync flow unverified.

## Try it on a copy of a synthetic plist

Run the following from the repository root with the Xcode toolchain. The writer CLI takes explicit paths for both the target and baseline files.

```sh
mkdir -p .build
xcrun swiftc -swift-version 6 -warnings-as-errors -parse-as-library \
  macos/Core/AcquisitionError.swift macos/Core/Models.swift macos/Core/Message.swift \
  macos/Core/DiffEngine.swift macos/Core/Parsers.swift macos/Core/SafariWriter.swift \
  macos/Tools/SafariWriterCLI.swift -o .build/SafariWriter
writer="$PWD/.build/SafariWriter"
umask 077
work="$(mktemp -d "${TMPDIR:-/tmp}/bookmarkbridge-writer.XXXXXXXX")"
mkdir "$work/backups"
cp macos/Tests/Fixtures/safari-sample.plist "$work/before.plist"
cp "$work/before.plist" "$work/copy.plist"
cat > "$work/operations.json" <<'JSON'
[
  {"create":{"id":"E7AAE761-2E32-4D98-B8D8-6EAE920036C2","parentID":"4","position":0,"title":"Writer test","url":"https://writer.example/item?a=1&b=2#part"}}
]
JSON
"$writer" preview "$work/before.plist" 4 "$work/operations.json"
"$writer" apply "$work/copy.plist" 4 "$work/operations.json" "$work/backups" "$work/before.plist"
"$writer" list "$work/copy.plist"
cmp "$work/before.plist" "$work"/backups/*/Bookmarks.plist
```

`list` prints `externalID`, `parentID`, `position`, and bookmark contents to local standard output. The example adds one bookmark at the beginning of folder `4` and creates no iCloud tokens. If you repeat the same apply command, it stops because the target and baseline bytes differ.

Omit `url` from `create` to create a folder. Use `uuidgen` to generate a new UUID for each create operation. For `update`, specify `id` and the `title` or `url` to change. For `move`, specify `id`, the destination `parentID`, and the resulting `position`. For `delete`, specify `id`. Deleting a folder also deletes its descendants. Positions are zero-based indices in the plist's children array. For a move, calculate the index after removing the item from its old position.

## Verify local changes in a dedicated Safari environment

1. Open Safari as the dedicated macOS user and start with Safari in iCloud turned off. Create a test folder named `BB-Writer-<run-id>` with subfolders `A` and `B`. Put one link with the same title and URL in each and create control items outside the test folder.
2. Export bookmarks as HTML from Safari's File menu. Quit Safari and copy the live plist from the dedicated user's terminal. If access is denied, grant Full Disk Access to that terminal and relaunch it.

   ```sh
   live="$HOME/Library/Safari/Bookmarks.plist"
   baseline="$work/before-live-$(uuidgen).plist"
   cp "$live" "$baseline"
   "$writer" list "$baseline"
   ```

3. Use `list` to find the UUIDs of the managed folder and the items to change. Set `scope` to the managed folder UUID and create `operations.json` in the same format as the synthetic example. Apply one operation at a time. Apply it to a working copy of the baseline first, then compare the trees before and after.

   ```sh
   trial="$work/trial.plist"
   cp "$baseline" "$trial"
   "$writer" preview "$baseline" "$scope" "$work/operations.json"
   "$writer" apply "$trial" "$scope" "$work/operations.json" "$work/backups" "$baseline"
   "$writer" list "$trial"
   ```

4. If the diff matches expectations, apply the operation to the dedicated user's live file. Verify that the backup reported by the writer matches the baseline. Open Safari and verify the result in the bookmark editor and an HTML export. Record the result on the Mac before capturing the next baseline.

   ```sh
   "$writer" apply "$live" "$scope" "$work/operations.json" "$work/backups" "$baseline"
   ```

| Operation                                                 | What to check in Safari                                                                                                 |
| --------------------------------------------------------- | ----------------------------------------------------------------------------------------------------------------------- |
| Add or rename a link, or change its URL                   | A copy in another folder with the same original title and URL remains. Include a query and fragment in the updated URL. |
| Move or reorder within a folder                           | The source and destination counts, parent folders, and sibling order match expectations.                                |
| Create, rename, or move a folder                          | Empty folders appear and folders retain their links.                                                                    |
| Delete a link, an empty folder, or a folder with children | Only the specified UUID and descendants of a deleted folder disappear.                                                  |
| Check items outside the batch                             | The control folder, Reading List, existing duplicates, and their order are preserved.                                   |

To verify that a change before apply stops the writer, save the baseline, then edit a bookmark in the dedicated Safari environment. Quit Safari and confirm that `apply` fails with the old baseline. If you see an unexpected difference, stop and save the HTML export and both plist versions. Use Safari's standard UI and the HTML export for recovery in the dedicated environment. iCloud recovery affects every device on that dedicated account. [iCloud recovery](https://support.apple.com/guide/icloud/mmf039e1d085/icloud)

## Verify propagation to other devices through iCloud

1. Sign in to the same dedicated Apple Account on the dedicated Mac and test iPhone and iPad. Turn on Safari in iCloud. Wait for the initial tree to match on all devices and verify that a control change made in Safari on the Mac arrives on the other devices. [Setting up Safari in iCloud](https://support.apple.com/guide/icloud/mm5400ef10c4/icloud)
2. Quit Safari and capture a baseline plist immediately before each operation. Record any new tokens reported by the writer's `apply` command. Before reopening Safari, copy the live file and check for the tokens with `/usr/libexec/PlistBuddy -c 'Print :Sync:Changes' <copy-path>`. Deleting a folder also records deletions for synced descendants.
3. Open Safari and verify the local change. Add a separate control bookmark in the standard UI to prompt Safari to send the writer's records. Copy the plist at regular intervals and check for the tokens. Opening Safari alone may leave the queue pending. [Send trigger used by an existing implementation](https://github.com/lengmuning/bookmarks/blob/145a1ef81b7103e02b2fe9aef06001e57242a01d/docs/SYNC-V2.md#icloud)
4. Record when tokens disappear. On the iPhone and iPad, separately verify the title and URL as well as the parent folder, order, and deletions. Set the observation window in advance and record operations as unverified if it expires. Retrying after the window makes duplicates and reappearances harder to identify on other devices.
5. Run at least 100 operations in total. Include additions and updates as well as moves, reorders, and deletions. Before each change, confirm that all devices reflect the previous state. Observe the devices for at least 24 hours after the final operation. Check for losses and duplicates as well as reappearing items and repeated changes. Repeat these checks after restarts, wake from sleep, and a device coming back online.

For each operation, record the macOS, Safari, and iOS or iPadOS versions. Record the operation, target UUID, and expected diff, along with any changes outside the scope. Note verification times on all devices and when the change tokens disappeared. Record the results after restart and after 24 hours. Use those records for the Go or No-Go decision.
