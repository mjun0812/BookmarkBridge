import Foundation
import GRDB
import OSLog

enum SyncLogReason: Codable, Equatable, Sendable {
    case acquisition(AcquisitionError), safariWrite(SafariWriteError)
    case activePlan, scopeApproval, scopeChanged, browserRead, chromeRejected
    case resultMismatch(BrowserSource?)
    case safariChanged, chromeChanged, uncertainCreate, writebackDisabled, folderUnavailable, outsideFolder, chromeRootsChanged
    case deleteApproval, largeApproval, firstApproval, rulesChanged, reviewClosed, extensionVersion
    case missingInstallation, applying, backupLimit, resultPending, bookmarkMismatch, waitingForChrome
    case superseded, missingFile, fileAccess, diskFull, database, service, other

    init(_ error: Error) {
        switch error {
        case let error as AcquisitionError: self = .acquisition(error)
        case let error as SafariWriteError: self = .safariWrite(error)
        case let error as ApplyError: self = error.logReason
        case is DecodingError: self = .acquisition(.malformed)
        case is DatabaseError: self = .database
        default:
            let failure = error as NSError
            switch (failure.domain, failure.code) {
            case (NSCocoaErrorDomain, NSFileNoSuchFileError),
                 (NSCocoaErrorDomain, NSFileReadNoSuchFileError): self = .missingFile
            case (NSCocoaErrorDomain, NSPropertyListReadCorruptError): self = .acquisition(.malformed)
            case (NSCocoaErrorDomain, NSFileReadNoPermissionError),
                 (NSCocoaErrorDomain, NSFileWriteNoPermissionError),
                 (NSPOSIXErrorDomain, Int(EACCES)), (NSPOSIXErrorDomain, Int(EPERM)): self = .fileAccess
            case (NSCocoaErrorDomain, NSFileWriteOutOfSpaceError): self = .diskFull
            case (NSCocoaErrorDomain, NSFileReadUnknownError), (NSCocoaErrorDomain, NSFileWriteUnknownError),
                 (NSPOSIXErrorDomain, _): self = .fileAccess
            default: self = .other
            }
        }
    }

    var label: String {
        switch self {
        case .acquisition(let error): return error.localizedDescription
        case .safariWrite(let error): return error.localizedDescription
        case .activePlan: return String(localized: "An approved sync is still waiting.")
        case .scopeApproval: return String(localized: "Waiting for the first sync to be prepared.")
        case .scopeChanged: return String(localized: "The sync settings, exclusion rules, or approved sync changed.")
        case .browserRead: return String(localized: "The Chrome extension could not read bookmarks.")
        case .chromeRejected: return String(localized: "The Chrome extension reported an error while changing bookmarks.")
        case .resultMismatch(let browser):
            if let browser { return String(localized: "The latest \(browser.label) read did not match the approved changes.") }
            return String(localized: "The latest read did not match the approved changes.")
        case .safariChanged: return String(localized: "Safari changed after the sync contents were made.")
        case .chromeChanged: return String(localized: "Chrome changed after the sync contents were made.")
        case .uncertainCreate: return String(localized: "Could not verify item creation in Chrome. Retrying was disabled to avoid a duplicate.")
        case .writebackDisabled: return String(localized: "Writing to Safari is disabled.")
        case .folderUnavailable: return String(localized: "The bookmarks bar, the other bookmarks folder, or an item in them is missing, duplicated, or cannot be synced.")
        case .outsideFolder: return String(localized: "A synced item moved outside the synced bookmarks.")
        case .chromeRootsChanged: return String(localized: "The Chrome folders to sync changed. Start a new first sync on the Sync page.")
        case .deleteApproval: return String(localized: "Approve the deletions on the Sync page.")
        case .largeApproval: return String(localized: "Approve the large changes on the Sync page.")
        case .firstApproval: return String(localized: "Review the first sync and choose Start Sync.")
        case .rulesChanged: return String(localized: "Exclusion rules changed. Approve the new contents.")
        case .reviewClosed: return String(localized: "Approve new contents after closing the plan for review.")
        case .extensionVersion: return String(localized: "Update or reload the Chrome extension.")
        case .missingInstallation: return String(localized: "The Chrome extension installation ID is missing.")
        case .applying: return String(localized: "Waiting for changes to finish.")
        case .backupLimit: return String(localized: "Backups reached the storage limit.")
        case .resultPending: return String(localized: "Waiting to verify the write result.")
        case .bookmarkMismatch: return String(localized: "Review the item matches on the Sync page.")
        case .waitingForChrome: return String(localized: "Scheduled Chrome reads stopped. Check that Chrome is open and the extension is connected.")
        case .superseded: return String(localized: "The result was discarded because the data or settings changed.")
        case .missingFile: return String(localized: "A required file could not be found.")
        case .fileAccess: return String(localized: "A file could not be read or written.")
        case .diskFull: return String(localized: "There is not enough free disk space.")
        case .database: return String(localized: "Could not read from or write to the local database.")
        case .service: return String(localized: "Could not start the service that accepts connections from Chrome.")
        case .other: return String(localized: "The operation failed. Check the Sync page or History.")
        }
    }
}

private extension SyncLogReason {
    /// A hold that lasts until the person approves, chooses, checks, or fixes something, rather than until a browser,
    /// the extension, or a running write catches up.
    var waitsForThePerson: Bool {
        switch self {
        case .scopeApproval, .firstApproval, .deleteApproval, .largeApproval, .rulesChanged, .reviewClosed,
             .bookmarkMismatch, .uncertainCreate, .folderUnavailable, .outsideFolder, .chromeRootsChanged:
            true
        case .acquisition, .safariWrite, .activePlan, .scopeChanged, .browserRead, .chromeRejected, .resultMismatch,
             .safariChanged, .chromeChanged, .writebackDisabled, .extensionVersion, .missingInstallation, .applying,
             .backupLimit, .resultPending, .waitingForChrome, .superseded, .missingFile, .fileAccess, .diskFull,
             .database, .service, .other:
            false
        }
    }
}

enum SyncLogPhase: String, Codable, Sendable {
    case create, finalize, update, move, delete

    var label: String {
        switch self {
        case .create: return String(localized: "Add")
        case .finalize: return String(localized: "Set Final Title")
        case .update: return String(localized: "Update")
        case .move: return String(localized: "Move or Reorder")
        case .delete: return String(localized: "Delete")
        }
    }
}

enum SyncLogEvent: Codable, Equatable, Sendable {
    /// Read starts and successful reads are no longer recorded; failed reads are. Kept so older log entries still decode.
    case acquiring(BrowserSource)
    case acquired(BrowserSource, count: Int)
    case acquisitionReview(BrowserSource, removed: Int)
    case acquisitionConfirmed(BrowserSource)
    /// Recorded before sync covered whole profiles. Kept so older log entries still decode and display.
    case foldersApproved
    case syncEnabled
    /// Sync contents the app makes are no longer recorded. Kept so older log entries still decode.
    case preview(safari: Int, chrome: Int)
    case conflict(unresolved: Int, held: Int)
    case approved
    case automaticPlan(safari: Int, chrome: Int)
    case applyingSafari(count: Int)
    case safariVerified(count: Int)
    case chromeCommand(SyncLogPhase?)
    case chromeVerified(SyncLogPhase?)
    case completed
    case held(SyncLogReason), applyFailed(SyncLogReason)
    case paused, resumed, cancelled, reviewClosed
    case error(Activity, SyncLogReason)
    /// A change the person made on the Bookmarks page, recorded once it is checked in the browser.
    case edited(BrowserSource, SyncLogPhase)

    enum Activity: String, Codable, Sendable {
        case safariAcquisition, chromeAcquisition
        // `folderApproval` was recorded before sync covered whole profiles. Kept so older log entries still decode and display.
        case startup, preview, folderApproval, syncEnablement, approval, sync, acquisitionConfirmation, cancel, closeReview, history
        case edit
        /// A deletion from both browsers that removed the item from Safari but could not remove it from Chrome.
        case deleteFromBoth

        var label: String {
            switch self {
            case .safariAcquisition: return String(localized: "Could not read Safari")
            case .chromeAcquisition: return String(localized: "Could not read Chrome")
            case .startup: return String(localized: "Could not start the service")
            case .preview: return String(localized: "Could not make the sync contents")
            case .folderApproval: return String(localized: "Could not approve the folders to sync")
            case .syncEnablement: return String(localized: "Could not prepare the first sync")
            case .approval: return String(localized: "Could not approve the sync")
            case .sync: return String(localized: "Sync error")
            case .acquisitionConfirmation: return String(localized: "Could not confirm the missing items")
            case .cancel: return String(localized: "Could not cancel the sync")
            case .closeReview: return String(localized: "Could not close the sync")
            case .history: return String(localized: "Could not load History")
            case .edit: return String(localized: "Could not change the bookmarks")
            case .deleteFromBoth: return String(localized: "Deleted from Safari only, not from Chrome")
            }
        }
    }

    /// One short sentence in everyday words, with an optional detail. History shows it as an event row and in a sync's steps.
    var text: (title: String, detail: String?) {
        switch self {
        case .acquiring(let browser): return (String(localized: "Started reading \(browser.label)"), nil)
        case .acquired(let browser, let count): return (String(localized: "Finished reading \(browser.label)"), String(localized: "Items read: \(count)"))
        case .acquisitionReview(let browser, let removed): return (String(localized: "Many bookmarks disappeared from \(browser.label)"), String(localized: "Items missing since the last read: \(removed)."))
        case .acquisitionConfirmed(let browser): return (String(localized: "Confirmed the missing items in \(browser.label)"), String(localized: "Saved a backup from before the read."))
        case .foldersApproved: return (String(localized: "Approved the folders to sync"), nil)
        case .syncEnabled: return (String(localized: "Prepared a first sync"), nil)
        case .preview(let safari, let chrome): return (String(localized: "Made the sync contents"), editCounts(safari, chrome))
        case .conflict(let unresolved, let held):
            let counts = [unresolved > 0 ? String(localized: "Unresolved conflicts: \(unresolved)") : nil,
                          held > 0 ? String(localized: "Changes to fix: \(held)") : nil].compactMap { $0 }
            return (String(localized: "Waiting for your review"), counts.isEmpty ? nil : counts.formatted(.list(type: .and)))
        case .approved: return (String(localized: "Approved the sync"), String(localized: "Saved a backup from before the sync."))
        case .automaticPlan(let safari, let chrome): return (String(localized: "Started syncing changes automatically"), editCounts(safari, chrome))
        case .applyingSafari(let count): return (String(localized: "Started writing to Safari"), String(localized: "Changes: \(count)"))
        case .safariVerified(let count): return (String(localized: "Checked the changes in Safari"), String(localized: "Changes: \(count)"))
        case .chromeCommand(let phase): return (String(localized: "Sent a change to Chrome"), phase?.label)
        case .chromeVerified(let phase): return (String(localized: "Checked the change in Chrome"), phase?.label)
        case .completed: return (String(localized: "Checked the results in both browsers"), nil)
        case .held(.waitingForChrome): return (String(localized: "Waiting for Chrome"), SyncLogReason.waitingForChrome.label)
        // The reason's own label asks to quit Safari, which suits an edit refused for it but not a sync that waits on its own.
        case .held(.safariWrite(.safariRunning)):
            return (String(localized: "Waiting for Safari to quit"), String(localized: "Safari was open, so the write waits until Safari quits."))
        case .held(let reason) where reason.waitsForThePerson: return (String(localized: "Waiting for your review"), reason.label)
        case .held(let reason): return (String(localized: "Waiting to sync"), reason.label)
        case .applyFailed(let reason): return (String(localized: "Sync stopped after an error"), reason.label)
        case .paused: return (String(localized: "Paused sync"), nil)
        case .resumed: return (String(localized: "Resumed sync"), nil)
        case .cancelled: return (String(localized: "Cancelled the sync"), nil)
        case .reviewClosed: return (String(localized: "Checked and closed the sync"), String(localized: "Saved the Chrome findings in History."))
        case .error(let activity, let reason): return (activity.label, reason.label)
        case .edited(let browser, let phase): return (String(localized: "Changed the bookmarks in \(browser.label)"), phase.label)
        }
    }

    private func editCounts(_ safari: Int, _ chrome: Int) -> String {
        String(localized: "Changes • Safari: \(safari) • Chrome: \(chrome)")
    }
}

struct SyncLogEntry: Identifiable, Equatable, Sendable {
    let id: Int64
    let date: Date
    let event: SyncLogEvent
    let planID: UUID?
}

struct SyncEventLog: Sendable {
    static let limit = 5_000
    let database: DatabaseQueue
    private let logger = Logger(subsystem: "com.mjun0812.BookmarkBridge", category: "sync-log")

    // Only typed events enter the log. Keep browser payloads and error messages in their existing paths.
    func record(_ event: SyncLogEvent, planID: UUID? = nil) {
        do {
            let payload = try JSONEncoder().encode(event)
            try database.write { db in
                try db.execute(sql: "INSERT INTO sync_events (date, event, planID) VALUES (?, ?, ?)",
                               arguments: [Date(), payload, planID?.uuidString])
                try db.execute(sql: "DELETE FROM sync_events WHERE id <= ?", arguments: [db.lastInsertedRowID - Int64(Self.limit)])
            }
        } catch {
            logger.error("Could not save sync event")
        }
    }

    func entries() throws -> [SyncLogEntry] {
        try database.read(Self.fetchEntries)
    }

    func updates() -> AsyncValueObservation<[SyncLogEntry]> {
        ValueObservation.tracking(Self.fetchEntries)
            .values(in: database, bufferingPolicy: .bufferingNewest(1))
    }

    private static func fetchEntries(_ db: Database) throws -> [SyncLogEntry] {
        let decoder = JSONDecoder()
        return try Row.fetchAll(db, sql: "SELECT id, date, event, planID FROM sync_events ORDER BY id DESC").map { row in
            SyncLogEntry(id: row["id"], date: row["date"], event: try decoder.decode(SyncLogEvent.self, from: row["event"]),
                         planID: (row["planID"] as String?).flatMap(UUID.init(uuidString:)))
        }
    }
}
