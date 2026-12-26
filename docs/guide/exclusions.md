# Exclude bookmarks

[日本語](exclusions_ja.md)

Excluded items stay in the browser. For example, if you want a work folder to stay in just one browser, exclude it before [the first sync](first-sync.md).

## Exclude a folder or URL

| Target | Action |
| --- | --- |
| Folder or bookmark | Right-click it in **Bookmarks** and choose **Don’t Sync**. |
| URL or domain | Enter it in **URL or Domain** under **Sync Scope** and click **Add**. |
| Remove an exclusion | Click **Sync Again** in the list of rules. |

Rules can be changed once Chrome is connected. They cannot change while an approved sync waits, so let the sync finish or cancel it first.

When you change a rule after starting sync, review the new changes and click **Approve and Sync**. Automatic sync resumes once that sync finishes.

## Kinds of rules

A folder rule names a root pair followed by folder names below it, and excludes the matching folders and everything in them.
For example, `Favorites / Bookmarks Bar / Work / Drafts` excludes `Drafts` inside `Work` directly under Favorites and the bookmarks bar in both browsers. Folders with the same names under the Bookmarks Menu and Other bookmarks are not excluded.
If several folders have the same path, all of them are excluded.
Choosing a folder on the **Bookmarks** page makes a rule with the root pair and folder names as that pane's browser has them.

Choosing **Don’t Sync** on a root makes a rule for the root pair, which leaves everything under it out of sync.
Use this to sync only Favorites and the bookmarks bar, or only the Bookmarks Menu and Other bookmarks.

A URL rule you type starts with a scheme, as in `https://example.com/private/*`.
It is case-sensitive and matches the complete stored URL, and `*` matches zero or more characters.
Right-clicking a bookmark and choosing **Don’t Sync** excludes all bookmarks with that exact URL in both browsers. Any `*` in the stored URL matches only a literal asterisk.
A domain rule matches the URL's host name in lowercase. `example.com` matches only that domain, and `*.example.com` matches subdomains such as `news.example.com`.

## How excluded items are handled

If a paired item matches a rule in one browser, both items are excluded.
If only one item of a newly paired pair matches a rule, both are excluded without a conflict, and the item that does not match is not added to the other browser either.
Excluded items stay in each browser, and their additions, updates, moves, reorders, and deletions do not sync.
If a plan would delete, move, or rename a folder that contains excluded items, the change is put on hold.

On the **Bookmarks** page, items that a saved rule matches appear in dimmed text with a **Not Synced** tag.
The tags come from matching the rules against each browser's latest read, so they also show while there are no sync contents (for example, while paused). When the two items of a pair have different names or URLs, only the one that matches the rule is tagged.
Exclusion rules are not applied inside items that can’t be matched, but items there that match a URL or domain rule are still tagged.

When you remove a rule, or an item no longer matches in either browser, the item returns to sync scope and is compared using the current state of both browsers.
If you added a copy in the other browser during the exclusion, the app looks for a match using the usual pairing rules.
The app never deletes the item in the other browser based on its state before it was excluded. An item left in only one browser becomes a candidate for addition to the other. If the values differ between the browsers, check the conflict in **Needs Your Attention**.
Items can disappear from a browser while they are excluded, and the app cannot tell what happened, so right after a rule is removed, every item present in only one browser becomes a candidate for addition.

## Leaving items out with the right-click menu

Right-clicking a root that syncs or an item below it shows **Don’t Sync**, also while **Show Differences Only** is on.
The rules added this way also appear in the list of exclusion rules on the **Sync Scope** page. What each rule matches is described in [Kinds of rules](#kinds-of-rules).
Right-clicking a row tagged **Not Synced** shows, in place of **Don’t Sync**, one item for each rule that leaves the row out, which removes that rule.
On the item a rule matches it reads **Sync Again**, and on an item inside a matching folder it reads **Sync “rule name” Again**. Choosing the latter brings the whole folder back into sync.

**Don’t Sync** and **Sync Again** cannot be chosen in these cases.

- Chrome is not connected yet, so no sync scope has been saved
- The app was connected to another profile or extension, and the new sync scope has not been saved yet (for example, while paused)
- An approved sync remains
- The app is busy with another task

**Don’t Sync** also cannot be chosen for an item that the current sync contents can’t match, or an item inside one. The menu says why.

## The Sync Scope page

Exclusion rules are on the **Sync Scope** page.
Click **Show Scope** on the **Sync** page to open this page.
The page shows three things, from the top.

- The same three counts as on the **Sync** page, showing items in scope, items excluded by rules, and unmatched items
- The folder pairs that sync: Favorites with the bookmarks bar, and the Bookmarks Menu with Other bookmarks, drawn in a Safari column and a Chrome column. Beside each pair is the number of its items that sync. When Chrome has two folders of a kind, a note and a count appear below the pairs. The note says that sync uses the ones saved to your Google Account and leaves out the items saved only on this device
- **Left Out of Sync**: an explanation, a note that you can leave items out by right-clicking them on the **Bookmarks** page, the list of exclusion rules, and the **URL or Domain** field

The counts cover the items in the synced folders, taken from the current sync contents.
A pair in both browsers counts once. Each unmatched folder counts as one entry. Click **Show Items…** to see the number of items inside. The roots themselves and Chrome items saved only on this device do not count.
The folder pairs are fixed and cannot be changed.
While there are no sync contents, the totals and the numbers for each pair and rule do not appear, and the page says that the counts appear once the contents are ready. This happens before Chrome is connected, while paused before **Check Current Contents** is clicked, while an approved sync waits, and while the contents are being made again.

Each row of **Left Out of Sync** shows a mark for the kind of rule, the rule's name, a description for its kind, how many items the rule leaves out, and **Sync Again**.
An item that two rules match counts under each rule. With no rules, the list says **No exclusion rules.**
