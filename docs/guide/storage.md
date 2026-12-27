# Data storage

[日本語](storage_ja.md)

The app keeps its data in the user-only folder `~/Library/Application Support/BookmarkBridge/`, and only the app writes to the database.

- `observations.sqlite`: the database, stored with GRDB and SQLite WAL mode. It holds UUIDs assigned to each combination of browser, profile, and external ID, along with the previous and latest observations. It also holds the browsers that sync, exclusion rules, the mapping of synced items, the sync baseline confirmed in both browsers, approved plans, the journal with operation IDs, snapshots of both browsers right before changes were applied, and the event record
- `Acquisition Backups/`: HTML of the previous observation, saved when you confirm a read in which many bookmarks disappeared
- `Safari Backups/`: the original plist, copied before each Safari write

The SQLite data and exported backups contain bookmark titles and URLs.
The app saves your appearance choice, the Chrome connection (the profile's folder name and the extension installation ID), and whether sync is paused in its settings. Chrome reads are kept separately for each connected extension installation.
The Chrome extension keeps its installation ID and the records and results of its write attempts in Chrome.
Each time the app starts from under `Applications`, it places the Chrome registration `~/Library/Application Support/Google/Chrome/NativeMessagingHosts/com.mjun0812.bookmarkbridge.json`.
