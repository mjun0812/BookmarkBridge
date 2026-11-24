import Foundation
import GRDB
import OSLog

enum SyncLogReason: Codable, Equatable, Sendable {
    case acquisition(AcquisitionError), safariWrite(SafariWriteError)
    case activePlan, scopeApproval, scopeChanged, browserRead, chromeRejected
    case resultMismatch(BrowserSource?)
    case safariChanged, chromeChanged, uncertainCreate, writebackDisabled, folderUnavailable, outsideFolder
    case deleteApproval, largeApproval, firstApproval, rulesChanged, reviewClosed, extensionVersion
    case missingInstallation, applying, backupLimit, resultPending, bookmarkMismatch, waitingForChrome, startInExtension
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
        case .activePlan: return String(localized: "An approved plan is still pending.")
        case .scopeApproval: return String(localized: "Approve the managed folder pairing.")
        case .scopeChanged: return String(localized: "The managed folders, exclusion rules, or plan changed.")
        case .browserRead: return String(localized: "The Chrome extension could not read bookmarks.")
        case .chromeRejected: return String(localized: "The Chrome extension reported an error while applying changes.")
        case .resultMismatch(let browser):
            if let browser { return String(localized: "The latest \(browser.label) read did not match the plan.") }
            return String(localized: "The latest read did not match the plan.")
        case .safariChanged: return String(localized: "Safari changed after the plan was created.")
        case .chromeChanged: return String(localized: "Chrome changed after the plan was created.")
        case .uncertainCreate: return String(localized: "Could not verify item creation in Chrome. Retrying was disabled to avoid a duplicate.")
        case .writebackDisabled: return String(localized: "Writing to Safari is disabled.")
        case .folderUnavailable: return String(localized: "The managed folder or an item in it is missing or cannot be synced.")
        case .outsideFolder: return String(localized: "A synced item moved outside the managed folder.")
        case .deleteApproval: return String(localized: "Approve the deletions in the preview.")
        case .largeApproval: return String(localized: "Approve the large changes in the preview.")
        case .firstApproval: return String(localized: "Approve the first sync preview.")
        case .rulesChanged: return String(localized: "Exclusion rules changed. Approve a new preview.")
        case .reviewClosed: return String(localized: "Approve a new preview after closing the plan for review.")
        case .extensionVersion: return String(localized: "Update or reload the Chrome extension.")
        case .missingInstallation: return String(localized: "The Chrome extension installation ID is missing.")
        case .applying: return String(localized: "Waiting for changes to finish applying.")
        case .backupLimit: return String(localized: "Backups reached the storage limit.")
        case .resultPending: return String(localized: "Waiting to verify the write result.")
        case .bookmarkMismatch: return String(localized: "Review the item matches in the preview.")
        case .waitingForChrome: return String(localized: "Scheduled Chrome reads stopped. Check that Chrome is open and the extension is connected.")
        case .startInExtension: return String(localized: "Use the sync check button in the Chrome extension to start.")
        case .superseded: return String(localized: "The result was discarded because the data or settings changed.")
        case .missingFile: return String(localized: "A required file could not be found.")
        case .fileAccess: return String(localized: "A file could not be read or written.")
        case .diskFull: return String(localized: "There is not enough free disk space.")
        case .database: return String(localized: "Could not read from or write to the local database.")
        case .service: return String(localized: "Could not start the service that accepts connections from Chrome.")
        case .other: return String(localized: "The operation failed. Check Comparison or Operation History.")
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
    case acquiring(BrowserSource)
    case acquired(BrowserSource, count: Int)
    case acquisitionReview(BrowserSource, removed: Int)
    case acquisitionConfirmed(BrowserSource)
    case foldersApproved
    case preview(safari: Int, chrome: Int)
    case conflict(unresolved: Int, held: Int)
    case approved
    case automaticPlan(safari: Int, chrome: Int)
    case applyingSafari(count: Int)
    case safariVerified(count: Int)
    case chromeCommand(SyncLogPhase?)
    case chromeVerified(SyncLogPhase?)
    case completed
    case legacyCompleted(held: Int)
    case held(SyncLogReason), applyFailed(SyncLogReason)
    case paused, resumed, cancelled, reviewClosed
    case error(Activity, SyncLogReason)
    case manualEdit(BrowserSource, SyncLogPhase)

    enum Activity: String, Codable, Sendable {
        case safariAcquisition, chromeAcquisition
        case startup, preview, folderApproval, approval, sync, acquisitionConfirmation, cancel, closeReview, history

        var label: String {
            switch self {
            case .safariAcquisition: return String(localized: "Could not read Safari")
            case .chromeAcquisition: return String(localized: "Could not read Chrome")
            case .startup: return String(localized: "Could not start the service")
            case .preview: return String(localized: "Could not create a preview")
            case .folderApproval: return String(localized: "Could not approve managed folders")
            case .approval: return String(localized: "Could not approve the sync plan")
            case .sync: return String(localized: "Sync error")
            case .acquisitionConfirmation: return String(localized: "Could not confirm the acquisition")
            case .cancel: return String(localized: "Could not cancel the plan")
            case .closeReview: return String(localized: "Could not close the plan for review")
            case .history: return String(localized: "Could not load operation history")
            }
        }
    }

    var text: (title: String, detail: String?) {
        switch self {
        case .acquiring(let browser): return (String(localized: "Started reading \(browser.label)"), nil)
        case .acquired(let browser, let count): return (String(localized: "Finished reading \(browser.label)"), String(localized: "Items read: \(count)"))
        case .acquisitionReview(let browser, let removed): return (String(localized: "Paused acquisition from \(browser.label)"), String(localized: "Items missing since the last read: \(removed)."))
        case .acquisitionConfirmed(let browser): return (String(localized: "Confirmed missing items in \(browser.label)"), String(localized: "Saved a backup from before the read."))
        case .foldersApproved: return (String(localized: "Approved managed folder pairing"), nil)
        case .preview(let safari, let chrome): return (String(localized: "Created sync preview"), editCounts(safari, chrome))
        case .conflict(let unresolved, let held): return (String(localized: "Sync on hold"), String(localized: "Unresolved conflicts: \(unresolved) • Matches on hold: \(held)"))
        case .approved: return (String(localized: "Approved sync plan"), String(localized: "Saved a backup from before applying changes."))
        case .automaticPlan(let safari, let chrome): return (String(localized: "Created an automatic sync plan"), editCounts(safari, chrome))
        case .applyingSafari(let count): return (String(localized: "Started applying changes to Safari"), String(localized: "Changes: \(count)"))
        case .safariVerified(let count): return (String(localized: "Verified changes in Safari"), String(localized: "Changes: \(count)"))
        case .chromeCommand(let phase): return (String(localized: "Prepared a change for Chrome"), phase?.label)
        case .chromeVerified(let phase): return (String(localized: "Verified changes in Chrome"), phase?.label)
        case .completed: return (String(localized: "Verified local sync results in both browsers"), nil)
        case .legacyCompleted(let held): return (String(localized: "Verified plan results in Chrome"), String(localized: "On hold: \(held)"))
        case .held(let reason): return (String(localized: "Sync on hold"), reason.label)
        case .applyFailed(let reason): return (String(localized: "Sync on hold after an apply error"), reason.label)
        case .paused: return (String(localized: "Paused sync"), nil)
        case .resumed: return (String(localized: "Resumed sync"), nil)
        case .cancelled: return (String(localized: "Cancelled sync plan"), nil)
        case .reviewClosed: return (String(localized: "Closed sync plan for review"), String(localized: "Saved the Chrome findings in Operation History."))
        case .error(let activity, let reason): return (activity.label, reason.label)
        case .manualEdit(let browser, let phase): return (String(localized: "Edited \(browser.label) manually"), phase.label)
        }
    }

    private func editCounts(_ safari: Int, _ chrome: Int) -> String {
        String(localized: "Changes • Safari: \(safari) • Chrome: \(chrome)")
    }
}

struct SyncLogEntry: Identifiable, Sendable {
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
