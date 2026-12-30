# Exclude from sync

[日本語](exclusions_ja.md)

Excluded items stay in their browser.
For example, to keep a work folder only in Chrome, exclude it before starting the [first sync](first-sync.md).

## Add and remove exclusion rules

The following table shows how to add or remove each type of exclusion.

| Target | Action |
| --- | --- |
| Folder or bookmark | Right-click the item in **Bookmarks** and choose **Exclude from Sync**. |
| URL or domain | Enter it under **URL or domain** on **Sync Scope** and click **Add**. |
| Remove exclusion | Click **Include Again** in the exclusion rules list. |

You can change rules after connecting Chrome. Rules cannot be changed while an approved sync is waiting, so wait for the sync to finish or cancel it first.
If you change rules after the first sync has started, approve the updated changes with **Approve and Sync**. Automatic sync resumes once that sync completes.

## Rule types

There are four rule types: folder, root, URL, and domain.

### Folders and roots

A folder rule matches a root pair and folder path, excluding the matching folder and everything inside it.
For example, `Favorites / Bookmarks Bar / Work / Drafts` excludes `Drafts` inside `Work` directly under Favorites and the Bookmarks Bar in both browsers. It does not exclude a folder with the same name under Bookmarks Menu and Other Bookmarks. If multiple folders match the same path, all of them are excluded.

Choosing **Exclude from Sync** on a root creates a root-pair rule that excludes everything under that root pair. Use this when you only want to sync Favorites and the Bookmarks Bar, or only Bookmarks Menu and Other Bookmarks.

### URLs and domains

When entering a URL manually, include the scheme such as `https://example.com/private/*`. Matching is case-sensitive against the full stored URL, and `*` matches zero or more characters.
A rule added by right-clicking a bookmark matches that exact stored URL in both browsers. Any `*` in the URL is treated as a literal character rather than a wildcard.

A domain rule compares the lowercased hostname of the URL. `example.com` matches only that domain, while `*.example.com` matches subdomains such as `news.example.com`.

## How excluded items behave

If either side of a paired item matches a rule, both sides are excluded. If only one side of a newly paired item matches, both sides are excluded without creating a conflict, and the other side is not added to the opposite browser.
Excluded items remain in their respective browsers, and additions, updates, moves, reorders, and deletions are not synced. If a plan includes deleting, moving, or renaming a folder that contains excluded items, BookmarkBridge holds that change.

In **Bookmarks**, items matching saved rules appear dimmed with a **Not synced** label. Because rules are evaluated against each browser’s latest read, the label appears even when no sync plan is active (such as while paused). When paired items have different names or URLs across browsers, only the matching side gets the label. Items that cannot be paired are not evaluated against folder rules, though URL and domain rules still show the label.

When you remove a rule or an item no longer matches in either browser, the item returns to sync and BookmarkBridge compares both browsers’ current states. If you added the same item to the other browser while excluded, normal pairing rules match them.
BookmarkBridge never deletes an item on the other side based on its pre-exclusion state. An item remaining on only one side becomes an addition candidate, and differing values appear as a conflict under **Needs Your Attention**.

## Context menu actions

Right-clicking a synced root or any item inside it shows **Exclude from Sync**, including when **Differences Only** is on. Added rules also appear in the exclusion rules list on **Sync Scope**.

Right-clicking a row labeled **Not synced** shows an option to remove each rule excluding that item. On the matching item itself, the menu shows **Include Again**. On an item inside an excluded folder, it shows **Include "Rule Name" Again**, which returns the entire folder to sync.

**Exclude from Sync** and **Include Again** are unavailable in the following states.

- Before Chrome is connected and the sync scope is saved
- After reconnecting to a different profile or extension before the new sync scope is saved
- While an approved sync is waiting
- While BookmarkBridge is running another operation

**Exclude from Sync** is also unavailable for items that cannot be paired in the current sync plan and for items inside them. The menu displays the reason.

## Sync Scope and Exclusion Rules on the Sync page

Review and edit exclusion rules and item counts under **Sync Scope**, **Synced Folders**, and **Exclusion Rules** in the lower half of **Sync**.

![Sync Scope view](../assets/screen-scope-ja.png)

The page shows three sections from top to bottom.

| Section | Contents |
| --- | --- |
| Count breakdown | Counts for synced items, items excluded by rules, and items waiting to be paired |
| Synced folder pairs | A two-column diagram of the two folder pairs and their synced item counts. When Chrome has two folders of the same type, a note below the diagram explains that only the Google Account copy is synced and shows the device-only count |
| Exclusion rules | Saved rules (type icon, name, description, excluded count, **Include Again**) and the **URL or domain** input field |

Counts come from the current sync plan. A paired item counts as 1, and an unpaired folder counts as 1 including its contents (click **View Items…** to see the breakdown). Roots themselves and Chrome device-only items are not counted. An item matching two rules is counted under both rules.

When no sync plan is available—before Chrome is connected, while paused before clicking **Check Current Contents**, while an approved sync is waiting, or while rebuilding—the page hides the counts and explains that they will appear once ready.
