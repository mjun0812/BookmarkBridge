# Pause and resume sync

[日本語](pause_ja.md)

Once sync has started, turning the switch off or choosing **Pause Sync** from the menu pauses sync. The pause stays in effect across app restarts.
While paused, the app sends no sync writes and does not read Safari on schedule, so it makes no sync contents. Editing on the **Bookmarks** page still works while paused.
Commands already sent can still run after the pause, so check the **History** page and the state of Chrome.

## Preview changes before resuming

While paused, **Check Current Contents** on the **Sync** page reads Safari again. **Contents to Sync When Resumed** shows change counts for each browser. If conflicts or changes to fix prevent those counts from being calculated, it shows the number of each issue instead.
**Show Contents…** lists the changes and their scale. You can check ID differences from the baseline even when change counts are unavailable. These contents cannot be approved, and the sheet has no buttons for choosing conflicts.
Pausing marks the Chrome read as stale, so until the next read arrives, the page says it is waiting below the heading. When the extension is connected, clicking **Check Current Contents** makes the app ask it to check Chrome at once, so the read arrives within seconds; otherwise it arrives at the extension's next check, within about 2 minutes.

To resume, turn the switch on or choose **Resume Sync** from the menu, and wait for both browsers to be read. When the extension is connected, the app asks it to check Chrome at once.
The switch also appears while paused, so if you paused before the first sync, you can resume there too. After resuming, if the sync scope is not the current connection's, the first sync appears once both browsers are read.
To read Chrome again and resume sync, Chrome must be open with the extension running.

## When your Mac wakes

When the Mac wakes from sleep, the app stops comparing. It reads Safari again unless sync is paused.
If sync is not paused and the extension is connected, the app asks it to check Chrome at once, and the extension reads the full tree again. When it is not connected, Chrome is read again on a bookmark change after waking or at the extension's next check, within about 2 minutes.
When Safari access or the Native Host connection comes back, scheduled reads read both sides again.
Once a fresh read confirms the result of the last operation, the running plan continues. Conflicts or writes whose results cannot be confirmed put it on hold.

## Open at login

Open at login is off by default. Place the app in a fixed location, then turn on **Open at Login** on the **Settings** page.
The switch reflects the `SMAppService.mainApp` registration status. Only when macOS needs your approval, the app cannot be found, or registration fails, an explanation and **Open Login Items Settings** appear below the switch, where you can check the approval status.
