import Foundation
import GRDB
import OSLog

private let applyLog = Logger(subsystem: "com.mjun0812.BookmarkBridge", category: "apply")

/// The enabled sync: both root pairs of this Safari data and Chrome profile, reached through one extension installation.
struct SyncScope: Codable, Sendable {
    let id: UUID
    let safariKey: SourceKey
    let chromeKey: SourceKey
    let installationID: UUID
    var ignore: SyncIgnoreSettings? = nil
}

/// The Chrome profile the app syncs with and the extension installation paired in it.
struct ChromeConnection: Equatable, Sendable {
    let profileDirectory: String
    let installationID: UUID

    /// Chrome reads are kept per installation, since Chrome numbers bookmark IDs within one profile.
    var chromeKey: SourceKey { SourceKey(source: .chrome, profile: installationID.uuidString) }

    func owns(_ scope: SyncScope) -> Bool { scope.chromeKey == chromeKey && scope.installationID == installationID }
}

struct ApplyLink: Codable, Sendable {
    let sourceID: String
    let targetID: String
    let source: BookmarkNode
    let target: BookmarkNode
}

struct CreateReview: Codable, Sendable {
    let recordedAt: Date
    let finding: String
}

struct ApplyHold: Codable, Equatable, Sendable {
    enum Reason: Codable, Equatable, Sendable {
        case overlappingConflicts, differentItemTypes(String)
        case chromeItemMissing(String), safariItemMissing(String), invalidHierarchy, unresolvedCreate
        case excludedDescendant(BrowserSource, String), returningDeletion(BrowserSource, String), resultWouldBeExcluded
        case syncedItemInUnmatchedFolder(BrowserSource, String)
        case recorded(String)
    }

    let reason: Reason

    init(_ reason: Reason) { self.reason = reason }

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        // Older operation records stored rendered text.
        if let text = try? container.decode(String.self) { reason = .recorded(text) }
        else { reason = try container.decode(Reason.self) }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(reason)
    }

    var label: String {
        switch reason {
        case .overlappingConflicts:
            String(localized: "Subtree conflicts overlap. Choose the same browser for overlapping conflicts.")
        case .differentItemTypes(let title):
            String(localized: "The item types do not match. \(title)")
        case .chromeItemMissing(let title):
            String(localized: "A matched item disappeared from Chrome before sync was confirmed. \(title)")
        case .safariItemMissing(let title):
            String(localized: "A matched item disappeared from Safari before sync was confirmed. \(title)")
        case .invalidHierarchy:
            String(localized: "The selected changes would create a missing parent or a folder cycle. Check the hierarchy in both browsers.")
        case .unresolvedCreate:
            String(localized: "An item creation is unresolved. Check History and the temporary title.")
        case .excludedDescendant(let browser, let path):
            String(localized: "A change in \(browser.label) was put on hold because the folder contains excluded items. \(path)")
        case .returningDeletion(let browser, let path):
            String(localized: "A deletion in \(browser.label) was put on hold because the item is returning to sync. \(path)")
        case .resultWouldBeExcluded:
            String(localized: "Changes are on hold because combining them would create an item that matches an exclusion rule.")
        case .syncedItemInUnmatchedFolder(let browser, let path):
            String(localized: "A synced item in \(browser.label) is inside a folder that could not be matched. Move the item out of that folder, or remove the duplicate folders. \(path)")
        case .recorded(let text):
            text
        }
    }
}

enum ApplyRunNotice: Codable, Equatable, Sendable {
    case cancelled, closedForReview, waitingForSafari, safariVerified
    case applyingChrome, uncertainCreate, completed, failed(SyncLogReason)

    var label: String {
        switch self {
        case .cancelled:
            String(localized: "The sync was cancelled. Its record and backup were kept.")
        case .closedForReview:
            String(localized: "Your Chrome findings were recorded and the sync was closed. After both browsers are read again, approve the new contents on the Sync page.")
        case .waitingForSafari:
            String(localized: "Writes to Safari when you quit it. Keep Chrome open.")
        case .safariVerified:
            String(localized: "Changes were verified in Safari. \(SyncPollStatus.waitingForChrome.message)")
        case .applyingChrome:
            String(localized: "Changing bookmarks in Chrome")
        case .uncertainCreate:
            String(localized: "Item creation in Chrome could not be verified. The operation was not retried to avoid a duplicate.")
        case .completed:
            String(localized: "Checked the results in both browsers.")
        case .failed(let reason):
            reason.label
        }
    }
}

struct ApplyPlan: Codable, Identifiable, Sendable {
    let id: UUID
    var scope: SyncScope
    var safari: BrowserSnapshot
    var chrome: BrowserSnapshot
    var links: [ApplyLink]
    let held: [ApplyHold]
    let requiresLargeApproval: Bool
    var status = "prepared"
    var message: String?
    var notice: ApplyRunNotice?
    var sync: SyncBatch? = nil
    var createReview: CreateReview? = nil
    var backupObservedAt: Date? = nil

    var statusDetail: String? { notice?.label ?? message }
}

enum ApplyError: Error, LocalizedError {
    case stopped(String, reason: SyncLogReason = .other)
    var errorDescription: String? {
        switch self { case let .stopped(message, _): return message }
    }

    var logReason: SyncLogReason {
        switch self { case let .stopped(_, reason): return reason }
    }
}

// Lives beside ApplyError rather than in Models.swift, which the standalone Safari writer tool compiles without the sync layer.
extension SyncRoot {
    /// The one root folder of each kind in `snapshot`, or of two or more, the one Chrome saves to the Google Account.
    /// Sync cannot pick between other duplicates or write into a root the browser locks.
    static func nodes(in snapshot: BrowserSnapshot) throws -> [SyncRoot: BookmarkNode] {
        let kinds = snapshot.syncRoots ?? [:], deviceRoots = Set(snapshot.deviceOnlyRoots.map(\.id))
        let roots = Dictionary(grouping: snapshot.nodes.filter { kinds[$0.externalID] != nil && !deviceRoots.contains($0.id) }, by: { kinds[$0.externalID]! })
        guard allCases.allSatisfy({ roots[$0]?.count == 1 }), roots.values.joined().allSatisfy({ $0.unmodifiable != true }) else {
            let message = snapshot.key.source == .safari
                ? String(localized: "Sync needs exactly one Favorites folder and one Bookmarks Menu folder in Safari.")
                : String(localized: "Sync needs one bookmarks bar and one Other bookmarks folder in Chrome that can be changed. When Chrome has two of either folder, it must show which one is saved to your Google Account.")
            throw ApplyError.stopped(message, reason: .folderUnavailable)
        }
        return roots.mapValues { $0[0] }
    }
}

enum BackupOrigin: String, Codable, Hashable, Sendable {
    case manual
    case beforeSync
}

struct BackupRecord: Identifiable, Sendable {
    let id: UUID
    let origin: BackupOrigin
    let createdAt: Date
    let safariCount: Int
    let chromeCount: Int
    let scope: SyncScope?
}

struct BackupSnapshotPair: Sendable {
    let record: BackupRecord
    let safari: BrowserSnapshot
    let chrome: BrowserSnapshot
}

enum BookmarkBackup: Sendable {
    case beforeSync(UUID)
    case manual(UUID)
}

extension SnapshotStore {
    func prepareApplyStorage() throws {
        try database.write { db in
            try db.execute(sql: """
                CREATE TABLE IF NOT EXISTS sync_scope (id INTEGER PRIMARY KEY CHECK(id = 1), payload BLOB NOT NULL);
                CREATE TABLE IF NOT EXISTS apply_links (scope TEXT PRIMARY KEY, payload BLOB NOT NULL);
                CREATE TABLE IF NOT EXISTS sync_baselines (scope TEXT PRIMARY KEY, payload BLOB NOT NULL);
                CREATE TABLE IF NOT EXISTS sync_completions (scope TEXT PRIMARY KEY, completedAt DATETIME NOT NULL);
                CREATE TABLE IF NOT EXISTS apply_runs (id TEXT PRIMARY KEY, status TEXT NOT NULL, payload BLOB NOT NULL);
                CREATE TABLE IF NOT EXISTS apply_backups (runID TEXT PRIMARY KEY, safari BLOB NOT NULL, chrome BLOB NOT NULL);
                CREATE TABLE IF NOT EXISTS manual_backups (
                    id TEXT PRIMARY KEY,
                    createdAt REAL NOT NULL,
                    safariCount INTEGER NOT NULL,
                    chromeCount INTEGER NOT NULL,
                    safari BLOB NOT NULL,
                    chrome BLOB NOT NULL
                );
                CREATE TABLE IF NOT EXISTS sync_review_required (scope TEXT PRIMARY KEY);
                """)
        }
    }

    func savedScope() throws -> SyncScope? {
        try database.read { db in
            try Data.fetchOne(db, sql: "SELECT payload FROM sync_scope WHERE id = 1")
                .map { try JSONDecoder().decode(SyncScope.self, from: $0) }
        }
    }

    func saveScope(_ scope: SyncScope) throws {
        try database.write { db in
            guard try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM apply_runs WHERE status = 'prepared'") == 0 else {
                throw ApplyError.stopped(String(localized: "An approved plan is still pending. Apply or cancel it first."), reason: .activePlan)
            }
            try db.execute(sql: "INSERT OR REPLACE INTO sync_scope VALUES (1, ?)", arguments: [try JSONEncoder().encode(scope)])
        }
    }

    func applyLinks(_ scope: SyncScope) throws -> [ApplyLink] {
        try database.read { db in
            guard let data = try Data.fetchOne(db, sql: "SELECT payload FROM apply_links WHERE scope = ?", arguments: [scope.id.uuidString]) else { return [] }
            return try JSONDecoder().decode([ApplyLink].self, from: data)
        }
    }

    func activeRun() throws -> ApplyPlan? {
        try database.read { db in
            try Data.fetchOne(db, sql: "SELECT payload FROM apply_runs WHERE status = 'prepared' ORDER BY rowid LIMIT 1")
                .map { try JSONDecoder().decode(ApplyPlan.self, from: $0) }
        }
    }

    func applyHistory() throws -> [ApplyPlan] {
        try database.read { db in
            try Data.fetchAll(db, sql: "SELECT payload FROM apply_runs ORDER BY rowid DESC")
                .map { data in
                    var run = try JSONDecoder().decode(ApplyPlan.self, from: data)
                    if run.backupObservedAt == nil {
                        let time = try Double.fetchOne(db, sql: """
                            SELECT max(json_extract(CAST(safari AS TEXT), '$.observedAt'),
                                       json_extract(CAST(chrome AS TEXT), '$.observedAt'))
                            FROM apply_backups WHERE runID = ?
                            """, arguments: [run.id.uuidString])
                        run.backupObservedAt = time.map(Date.init(timeIntervalSinceReferenceDate:))
                    }
                    return run
                }
        }
    }

    /// `drops` are the waiting reads `run` was made from. They are accepted only together with it.
    func saveRun(_ run: ApplyPlan, backup: Bool = false, baseline: [SyncItem]? = nil, confirming drops: [AcquisitionDrop] = []) throws {
        try database.write { db in
            for drop in drops { try confirmDrop(drop, in: db) }
            var run = run
            if backup {
                run.backupObservedAt = max(run.safari.observedAt, run.chrome.observedAt)
                try db.execute(sql: "INSERT INTO apply_backups VALUES (?, ?, ?)", arguments: [run.id.uuidString,
                    try JSONEncoder().encode(run.safari), try JSONEncoder().encode(run.chrome)])
                // Automatic preparation is gated until a new approval saves its backup.
                try db.execute(sql: "DELETE FROM sync_review_required WHERE scope = ?", arguments: [run.scope.id.uuidString])
            }
            if run.status == "reviewed" {
                try db.execute(sql: "INSERT OR REPLACE INTO sync_review_required VALUES (?)", arguments: [run.scope.id.uuidString])
            }
            try db.execute(sql: "INSERT OR REPLACE INTO apply_runs VALUES (?, ?, ?)",
                           arguments: [run.id.uuidString, run.status, try JSONEncoder().encode(run)])
            if run.status != "prepared" { try writeApplyLinks(run.links, scope: run.scope, in: db) }
            if let baseline {
                try writeSyncBaseline(baseline, scope: run.scope, in: db)
                if run.scope.ignore?.needsApproval == true {
                    var scope = run.scope
                    scope.ignore?.removedRules = []
                    scope.ignore?.needsApproval = false
                    try db.execute(sql: "UPDATE sync_scope SET payload = ? WHERE id = 1", arguments: [try JSONEncoder().encode(scope)])
                }
                try db.execute(sql: "INSERT OR REPLACE INTO sync_completions VALUES (?, ?)", arguments: [run.scope.id.uuidString, Date()])
            }
            if backup || run.status != "prepared" { try pruneBackups(in: db) }
        }
    }

    private func pruneBackups(in db: Database) throws {
        let rows = try Row.fetchAll(db, sql: """
            SELECT apply_runs.id, status, length(safari) + length(chrome) AS bytes
            FROM apply_runs JOIN apply_backups ON apply_runs.id = apply_backups.runID ORDER BY apply_runs.rowid
            """)
        var count = rows.count
        var bytes = rows.reduce(0) { $0 + ($1["bytes"] as Int) }
        for row in rows where count > 30 || bytes > 100 * 1024 * 1024 {
            let id: String = row["id"]
            let status: String = row["status"]
            guard status != "prepared", status != "reviewed" else { continue }
            try db.execute(sql: "DELETE FROM apply_backups WHERE runID = ?", arguments: [id])
            try db.execute(sql: "DELETE FROM apply_runs WHERE id = ?", arguments: [id])
            count -= 1
            bytes -= row["bytes"] as Int
        }
        guard bytes <= 100 * 1024 * 1024 else {
            throw ApplyError.stopped(String(localized: "Backups reached the 100 MiB limit. Changes are on hold and unresolved operation records were kept."), reason: .backupLimit)
        }
    }

    func saveManualBackup(safari: BrowserSnapshot, chrome: BrowserSnapshot, createdAt: Date = Date()) throws -> BackupRecord {
        try prepareApplyStorage()
        let record = BackupRecord(id: UUID(), origin: .manual, createdAt: createdAt,
                                  safariCount: safari.nodes.count, chromeCount: chrome.nodes.count, scope: nil)
        try database.write { db in
            try db.execute(sql: "INSERT INTO manual_backups VALUES (?, ?, ?, ?, ?, ?)",
                           arguments: [record.id.uuidString, createdAt.timeIntervalSinceReferenceDate,
                                       record.safariCount, record.chromeCount,
                                       try JSONEncoder().encode(safari), try JSONEncoder().encode(chrome)])
        }
        return record
    }

    func deleteManualBackup(_ id: UUID) throws {
        try prepareApplyStorage()
        try database.write { db in
            try db.execute(sql: "DELETE FROM manual_backups WHERE id = ?", arguments: [id.uuidString])
        }
    }

    func backups() throws -> [BackupRecord] {
        try prepareApplyStorage()
        return try database.read { db in
            let manual = try Row.fetchAll(db, sql: """
                SELECT id, createdAt, safariCount, chromeCount FROM manual_backups ORDER BY createdAt DESC
                """).compactMap { row -> BackupRecord? in
                guard let id = UUID(uuidString: row["id"] as String) else { return nil }
                return BackupRecord(id: id, origin: .manual,
                                    createdAt: Date(timeIntervalSinceReferenceDate: row["createdAt"] as Double),
                                    safariCount: row["safariCount"] as Int, chromeCount: row["chromeCount"] as Int, scope: nil)
            }
            let automatic = try Row.fetchAll(db, sql: """
                SELECT apply_backups.runID, apply_backups.safari, apply_backups.chrome, apply_runs.payload
                FROM apply_backups JOIN apply_runs ON apply_backups.runID = apply_runs.id
                ORDER BY apply_runs.rowid DESC
                """).compactMap { row -> BackupRecord? in
                guard let id = UUID(uuidString: row["runID"] as String) else { return nil }
                let run = try JSONDecoder().decode(ApplyPlan.self, from: row["payload"] as Data)
                let safari = try JSONDecoder().decode(BrowserSnapshot.self, from: row["safari"] as Data)
                let chrome = try JSONDecoder().decode(BrowserSnapshot.self, from: row["chrome"] as Data)
                let date = run.backupObservedAt ?? max(safari.observedAt, chrome.observedAt)
                return BackupRecord(id: id, origin: .beforeSync, createdAt: date,
                                    safariCount: safari.nodes.count, chromeCount: chrome.nodes.count, scope: run.scope)
            }
            return (manual + automatic).sorted { $0.createdAt > $1.createdAt }
        }
    }

    func loadBackup(_ id: UUID, origin: BackupOrigin) throws -> BackupSnapshotPair {
        try prepareApplyStorage()
        return try database.read { db in
            switch origin {
            case .manual:
                guard let row = try Row.fetchOne(db, sql: """
                    SELECT createdAt, safariCount, chromeCount, safari, chrome FROM manual_backups WHERE id = ?
                    """, arguments: [id.uuidString]) else {
                    throw ApplyError.stopped(String(localized: "The backup could not be found."))
                }
                let safari = try JSONDecoder().decode(BrowserSnapshot.self, from: row["safari"] as Data)
                let chrome = try JSONDecoder().decode(BrowserSnapshot.self, from: row["chrome"] as Data)
                let record = BackupRecord(id: id, origin: .manual,
                                          createdAt: Date(timeIntervalSinceReferenceDate: row["createdAt"] as Double),
                                          safariCount: row["safariCount"] as Int, chromeCount: row["chromeCount"] as Int, scope: nil)
                return BackupSnapshotPair(record: record, safari: safari, chrome: chrome)
            case .beforeSync:
                guard let row = try Row.fetchOne(db, sql: """
                    SELECT apply_backups.safari, apply_backups.chrome, apply_runs.payload
                    FROM apply_backups JOIN apply_runs ON apply_backups.runID = apply_runs.id
                    WHERE apply_backups.runID = ?
                    """, arguments: [id.uuidString]) else {
                    throw ApplyError.stopped(String(localized: "The backup could not be found."))
                }
                let run = try JSONDecoder().decode(ApplyPlan.self, from: row["payload"] as Data)
                let safari = try JSONDecoder().decode(BrowserSnapshot.self, from: row["safari"] as Data)
                let chrome = try JSONDecoder().decode(BrowserSnapshot.self, from: row["chrome"] as Data)
                let date = run.backupObservedAt ?? max(safari.observedAt, chrome.observedAt)
                let record = BackupRecord(id: id, origin: .beforeSync, createdAt: date,
                                          safariCount: safari.nodes.count, chromeCount: chrome.nodes.count, scope: run.scope)
                return BackupSnapshotPair(record: record, safari: safari, chrome: chrome)
            }
        }
    }

    func exportBackup(_ backup: BookmarkBackup, to parent: URL) throws -> URL {
        let safari: BrowserSnapshot
        let chrome: BrowserSnapshot
        var files: [String: Data] = [:]
        switch backup {
        case .beforeSync(let id):
            // The run's own snapshots advance during sync. Only apply_backups keeps the original pair.
            (safari, chrome, files["journal.json"]) = try database.read { db in
                guard let row = try Row.fetchOne(db, sql: "SELECT safari, chrome, payload FROM apply_backups JOIN apply_runs ON runID = id WHERE runID = ?", arguments: [id.uuidString]) else {
                    throw ApplyError.stopped(String(localized: "The backup could not be found."))
                }
                return (try JSONDecoder().decode(BrowserSnapshot.self, from: row["safari"] as Data),
                        try JSONDecoder().decode(BrowserSnapshot.self, from: row["chrome"] as Data), row["payload"] as Data)
            }
        case .manual(let id):
            let loaded = try loadBackup(id, origin: .manual)
            safari = loaded.safari
            chrome = loaded.chrome
        }
        files["safari.html"] = Data(backupHTML(safari).utf8)
        files["chrome.html"] = Data(backupHTML(chrome).utf8)
        files["safari.json"] = try JSONEncoder().encode(safari)
        files["chrome.json"] = try JSONEncoder().encode(chrome)
        let exportID = UUID().uuidString
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        let date = formatter.string(from: max(safari.observedAt, chrome.observedAt))
        let temporary = parent.appendingPathComponent(".BookmarkBridge-export-" + exportID)
        let directory = parent.appendingPathComponent("BookmarkBridge-backup-\(date)-\(exportID.prefix(8))")
        try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: temporary) }
        for (name, data) in files {
            let url = temporary.appendingPathComponent(name)
            try data.write(to: url, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        }
        try FileManager.default.moveItem(at: temporary, to: directory)
        return directory
    }

    func backupHTML(_ snapshot: BrowserSnapshot) -> String {
        func escape(_ text: String) -> String {
            text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "\"", with: "&quot;")
                .replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
        }
        let children = Dictionary(grouping: snapshot.nodes, by: \.parentID)
        func render(_ node: BookmarkNode) -> String {
            if let url = node.url { return "<DT><A HREF=\"\(escape(url))\">\(escape(node.title))</A>\n" }
            let contents = (children[node.id] ?? []).sorted { $0.position < $1.position }.map(render).joined()
            return "<DT><H3>\(escape(node.title))</H3>\n<DL><p>\n\(contents)</DL><p>\n"
        }
        let contents = (children[nil] ?? []).sorted { $0.position < $1.position }.map(render).joined()
        return "<!DOCTYPE NETSCAPE-Bookmark-file-1>\n<META HTTP-EQUIV=\"Content-Type\" CONTENT=\"text/html; charset=UTF-8\">\n<TITLE>BookmarkBridge backup</TITLE>\n<H1>BookmarkBridge backup</H1>\n<DL><p>\n\(contents)</DL><p>\n"
    }
}

enum ChromePlanner {
    static func descendants(_ root: BookmarkNode, in snapshot: BrowserSnapshot) -> [BookmarkNode] {
        var ids: Set<UUID> = [root.id]
        var result: [BookmarkNode] = []
        var remaining = snapshot.nodes.filter { $0.id != root.id }
        while true {
            let children = remaining.filter { $0.parentID.map(ids.contains) == true }
            if children.isEmpty { return result }
            result += children.sorted { $0.position < $1.position }
            ids.formUnion(children.map(\.id))
            remaining.removeAll { ids.contains($0.id) }
        }
    }
}

extension SyncCoordinator {
    /// `reviewRequired` is true after a plan was closed for review, until a new preview is approved for the scope.
    /// `syncedChromeRoots` are the Chrome roots the scope last synced; nil before its first sync.
    func applyState() throws -> (scope: SyncScope?, history: [ApplyPlan], lastSyncedAt: Date?, reviewRequired: Bool,
                                 syncedChromeRoots: [SyncRoot: String]?) {
        try store.prepareApplyStorage()
        let scope = try store.savedScope()
        let lastSyncedAt = try scope.flatMap { try store.lastSyncedAt(for: $0) }
        let reviewRequired = try scope.map { try store.requiresSyncReview(for: $0) } ?? false
        let syncedChromeRoots = try scope.flatMap { try store.syncedChromeRoots(for: $0) }
        return (scope, try store.applyHistory(), lastSyncedAt, reviewRequired, syncedChromeRoots)
    }

    /// Saves both root pairs of these browsers as the sync scope. The same connection keeps its scope, baseline, and exclusion rules
    /// while Chrome's roots are the ones it last synced; a different connection or other Chrome roots start again from a first sync.
    func enableSync(safari: BrowserSnapshot, chrome: BrowserSnapshot, installationID: UUID) throws -> SyncScope {
        try store.prepareApplyStorage()
        _ = try SyncRoot.nodes(in: safari)
        let chromeRoots = try SyncRoot.nodes(in: chrome).mapValues(\.externalID)
        let scope: SyncScope
        if let previous = try store.savedScope(), previous.safariKey == safari.key, previous.chromeKey == chrome.key,
           previous.installationID == installationID, try store.syncedChromeRoots(for: previous).map({ $0 == chromeRoots }) ?? true {
            scope = previous
        } else {
            scope = SyncScope(id: UUID(), safariKey: safari.key, chromeKey: chrome.key, installationID: installationID)
        }
        try store.saveScope(scope)
        lastPollHold = nil
        events.record(.syncEnabled)
        return scope
    }

    func approveApply(_ plan: ApplyPlan, largeApproved: Bool, confirming drops: [AcquisitionDrop] = []) throws {
        guard !paused else { throw ApplyError.stopped(String(localized: "Sync is paused. Resume it and refresh both browsers.")) }
        guard try store.activeRun() == nil, let scope = try store.savedScope(), scope.id == plan.scope.id,
              scope.ignore == plan.scope.ignore else {
            throw ApplyError.stopped(String(localized: "The sync settings, exclusion rules, or approved plan changed. Review the new contents on the Sync page."), reason: .scopeChanged)
        }
        guard !plan.requiresLargeApproval || largeApproved else { throw ApplyError.stopped(String(localized: "Approve the large changes again."), reason: .largeApproval) }
        do { try store.saveRun(plan, backup: true, confirming: drops) }
        catch { applyLog.error("Approval failed; backup and journal unchanged"); throw error }
        for drop in drops { events.record(.acquisitionConfirmed(drop.previous.key.source)) }
        events.record(.approved, planID: plan.id)
        let count = plan.sync.map { $0.safariEdits.count + $0.chromeEdits.count } ?? 0
        applyLog.notice("Approved operations=\(count) held=\(plan.held.count)")
    }

    func exportBackup(_ backup: BookmarkBackup, to parent: URL) throws -> URL {
        try store.exportBackup(backup, to: parent)
    }

    func backups() throws -> [BackupRecord] {
        try store.backups()
    }

    func saveManualBackup(safari: BrowserSnapshot, chrome: BrowserSnapshot) throws -> BackupRecord {
        try store.saveManualBackup(safari: safari, chrome: chrome)
    }

    func deleteManualBackup(_ id: UUID) throws {
        try store.deleteManualBackup(id)
    }

    func loadBackup(_ id: UUID, origin: BackupOrigin) throws -> BackupSnapshotPair {
        try store.loadBackup(id, origin: origin)
    }

    /// A sync approved for another connection can be cancelled even while its write result awaits verification:
    /// its extension no longer reports, so nothing can verify the result or carry the sync on.
    func cancelApply(connection: ChromeConnection?) throws {
        guard var run = try store.activeRun() else { return }

        if connection?.owns(run.scope) == true, let batch = run.sync,
           batch.chromePending != nil || batch.staged || batch.expectedSafari != nil {
            throw ApplyError.stopped(String(localized: "The write result is awaiting verification. Refresh bookmarks and check History and the backup."), reason: .resultPending)
        }
        if let batch = run.sync { run.links = batch.links(in: run) }
        run.status = "held"
        run.notice = .cancelled
        try store.saveRun(run)
        events.record(.cancelled, planID: run.id)
        applyLog.notice("Apply cancelled")
    }
}
