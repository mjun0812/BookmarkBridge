import Foundation
import GRDB
import OSLog

private let applyLog = Logger(subsystem: "com.mjun0812.BookmarkBridge", category: "apply")

struct ManagedScope: Codable, Sendable {
    let id: UUID
    let safariKey: SourceKey
    let chromeKey: SourceKey
    let safariRoot: String
    let chromeRoot: String
    let installationID: UUID
    var safariPath: String
    var chromePath: String
    var ignore: SyncIgnoreSettings? = nil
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
        case ambiguousMatch(String), overlappingConflicts, differentItemTypes(String)
        case chromeItemMissing(String), safariItemMissing(String), invalidHierarchy, unresolvedCreate
        case excludedDescendant(BrowserSource, String), returningDeletion(BrowserSource, String), resultWouldBeExcluded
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
        case .ambiguousMatch(let path):
            String(localized: "The item match is ambiguous. Check both browsers. \(path)")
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
            String(localized: "An item creation is unresolved. Check Operation History and the temporary title.")
        case .excludedDescendant(let browser, let path):
            String(localized: "A change in \(browser.label) was put on hold because the folder contains excluded items. \(path)")
        case .returningDeletion(let browser, let path):
            String(localized: "A deletion in \(browser.label) was put on hold because the item is returning to sync. \(path)")
        case .resultWouldBeExcluded:
            String(localized: "Changes are on hold because combining them would create an item that matches an exclusion rule.")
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
            String(localized: "The plan was cancelled. Operation history and backups were kept.")
        case .closedForReview:
            String(localized: "Creation findings were recorded and the plan was closed for review. Refresh both browsers and approve a new preview.")
        case .waitingForSafari:
            String(localized: "Quit Safari and keep Chrome open for the next read.")
        case .safariVerified:
            String(localized: "Changes were verified in Safari. \(SyncPollStatus.waitingForChrome.message)")
        case .applyingChrome:
            String(localized: "Applying changes to Chrome")
        case .uncertainCreate:
            String(localized: "Item creation in Chrome could not be verified. The operation was not retried to avoid a duplicate.")
        case .completed:
            String(localized: "Local sync results were verified in both browsers.")
        case .failed(let reason):
            reason.label
        }
    }
}

struct ApplyPlan: Codable, Identifiable, Sendable {
    let id: UUID
    var scope: ManagedScope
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

extension SnapshotStore {
    func prepareApplyStorage() throws {
        try database.write { db in
            try db.execute(sql: """
                CREATE TABLE IF NOT EXISTS managed_scope (id INTEGER PRIMARY KEY CHECK(id = 1), payload BLOB NOT NULL);
                CREATE TABLE IF NOT EXISTS apply_links (scope TEXT PRIMARY KEY, payload BLOB NOT NULL);
                CREATE TABLE IF NOT EXISTS sync_baselines (scope TEXT PRIMARY KEY, payload BLOB NOT NULL);
                CREATE TABLE IF NOT EXISTS sync_completions (scope TEXT PRIMARY KEY, completedAt DATETIME NOT NULL);
                CREATE TABLE IF NOT EXISTS apply_runs (id TEXT PRIMARY KEY, status TEXT NOT NULL, payload BLOB NOT NULL);
                CREATE TABLE IF NOT EXISTS apply_backups (runID TEXT PRIMARY KEY, safari BLOB NOT NULL, chrome BLOB NOT NULL);
                CREATE TABLE IF NOT EXISTS sync_review_required (scope TEXT PRIMARY KEY);
                """)
        }
    }

    func managedScope() throws -> ManagedScope? {
        try database.read { db in
            try Data.fetchOne(db, sql: "SELECT payload FROM managed_scope WHERE id = 1")
                .map { try JSONDecoder().decode(ManagedScope.self, from: $0) }
        }
    }

    func saveScope(_ scope: ManagedScope) throws {
        try database.write { db in
            guard try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM apply_runs WHERE status = 'prepared'") == 0 else {
                throw ApplyError.stopped(String(localized: "An approved plan is still pending. Apply or cancel it first."), reason: .activePlan)
            }
            try db.execute(sql: "INSERT OR REPLACE INTO managed_scope VALUES (1, ?)", arguments: [try JSONEncoder().encode(scope)])
        }
    }

    func applyLinks(_ scope: ManagedScope) throws -> [ApplyLink] {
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

    func saveRun(_ run: ApplyPlan, backup: Bool = false, baseline: [SyncItem]? = nil) throws {
        try database.write { db in
            var run = run
            if backup {
                run.backupObservedAt = max(run.safari.observedAt, run.chrome.observedAt)
                if let root = run.safari.nodes.first(where: { $0.externalID == run.scope.safariRoot }) {
                    run.scope.safariPath = run.safari.path(for: root)
                }
                if let root = run.chrome.nodes.first(where: { $0.externalID == run.scope.chromeRoot }) {
                    run.scope.chromePath = run.chrome.path(for: root)
                }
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
                    try db.execute(sql: "UPDATE managed_scope SET payload = ? WHERE id = 1", arguments: [try JSONEncoder().encode(scope)])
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

    func exportBackup(_ id: UUID, to parent: URL, managedOnly: Bool = false) throws -> URL {
        let (safari, chrome, journal) = try database.read { db -> (BrowserSnapshot, BrowserSnapshot, Data) in
            guard let row = try Row.fetchOne(db, sql: "SELECT safari, chrome, payload FROM apply_backups JOIN apply_runs ON runID = id WHERE runID = ?", arguments: [id.uuidString]) else {
                throw ApplyError.stopped(String(localized: "The backup could not be found."))
            }
            return (try JSONDecoder().decode(BrowserSnapshot.self, from: row["safari"] as Data),
                    try JSONDecoder().decode(BrowserSnapshot.self, from: row["chrome"] as Data), row["payload"] as Data)
        }
        let files: [String: Data]
        if managedOnly {
            let scope = try JSONDecoder().decode(ApplyPlan.self, from: journal).scope
            let safariRoot = try ChromePlanner.folder(scope.safariRoot, in: safari, writable: false)
            let chromeRoot = try ChromePlanner.folder(scope.chromeRoot, in: chrome, writable: false)
            files = ["safari-managed.html": Data(backupHTML(safari, root: safariRoot).utf8),
                     "chrome-managed.html": Data(backupHTML(chrome, root: chromeRoot).utf8)]
        } else {
            files = ["safari.html": Data(backupHTML(safari).utf8), "chrome.html": Data(backupHTML(chrome).utf8),
                     "safari.json": try JSONEncoder().encode(safari), "chrome.json": try JSONEncoder().encode(chrome), "journal.json": journal]
        }
        let exportID = UUID().uuidString
        let temporary = parent.appendingPathComponent(".BookmarkBridge-export-" + exportID)
        let prefix = managedOnly ? "BookmarkBridge-managed-backup-" : "BookmarkBridge-backup-"
        let directory = parent.appendingPathComponent(prefix + id.uuidString + "-" + exportID)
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

    func backupHTML(_ snapshot: BrowserSnapshot, root: BookmarkNode? = nil) -> String {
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
        let contents = root.map(render) ?? (children[nil] ?? []).sorted { $0.position < $1.position }.map(render).joined()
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

    static func folder(_ id: String, in snapshot: BrowserSnapshot, writable: Bool) throws -> BookmarkNode {
        guard let node = snapshot.nodes.first(where: { $0.externalID == id }), node.url == nil,
              !writable || (!node.protectedRoot && node.unmodifiable != true) else {
            throw ApplyError.stopped(String(localized: "The managed folder is missing or protected. Choose a regular folder."), reason: .folderUnavailable)
        }
        return node
    }

}

extension SyncCoordinator {
    func applyState() throws -> (scope: ManagedScope?, history: [ApplyPlan], lastSyncedAt: Date?) {
        try store.prepareApplyStorage()
        let scope = try store.managedScope()
        let lastSyncedAt = try scope.flatMap { try store.lastSyncedAt(for: $0) }
        return (scope, try store.applyHistory(), lastSyncedAt)
    }

    func approveScope(safari: BrowserSnapshot, chrome: BrowserSnapshot, safariRoot: String, chromeRoot: String, installationID: UUID) throws -> ManagedScope {
        try store.prepareApplyStorage()
        let source = try ChromePlanner.folder(safariRoot, in: safari, writable: false)
        let target = try ChromePlanner.folder(chromeRoot, in: chrome, writable: true)
        let previous = try store.managedScope()
        let sameScope = previous?.safariKey == safari.key && previous?.chromeKey == chrome.key
            && previous?.safariRoot == safariRoot && previous?.chromeRoot == chromeRoot && previous?.installationID == installationID
        let scope = ManagedScope(id: sameScope ? previous!.id : UUID(), safariKey: safari.key, chromeKey: chrome.key, safariRoot: safariRoot,
                                 chromeRoot: chromeRoot, installationID: installationID,
                                 safariPath: safari.path(for: source), chromePath: chrome.path(for: target),
                                 ignore: sameScope ? previous?.ignore : nil)
        try store.saveScope(scope)
        lastPollHold = nil
        events.record(.foldersApproved)
        return scope
    }

    func approveApply(_ plan: ApplyPlan, largeApproved: Bool) throws {
        guard !paused else { throw ApplyError.stopped(String(localized: "Sync is paused. Resume it and refresh both browsers.")) }
        guard try store.activeRun() == nil, let scope = try store.managedScope(), scope.id == plan.scope.id,
              scope.ignore == plan.scope.ignore else {
            throw ApplyError.stopped(String(localized: "The folder pairing, exclusion rules, or approved plan changed. Create a new preview."), reason: .scopeChanged)
        }
        guard !plan.requiresLargeApproval || largeApproved else { throw ApplyError.stopped(String(localized: "Approve the large changes again."), reason: .largeApproval) }
        do { try store.saveRun(plan, backup: true) }
        catch { applyLog.error("Approval failed; backup and journal unchanged"); throw error }
        events.record(.approved, planID: plan.id)
        let count = plan.sync.map { $0.safariEdits.count + $0.chromeEdits.count } ?? 0
        applyLog.notice("Approved operations=\(count) held=\(plan.held.count)")
    }

    func exportBackup(_ id: UUID, to parent: URL, managedOnly: Bool = false) throws -> URL {
        try store.exportBackup(id, to: parent, managedOnly: managedOnly)
    }

    func cancelApply() throws {
        guard var run = try store.activeRun() else { return }

        if let batch = run.sync, batch.chromePending != nil || batch.staged || batch.expectedSafari != nil {
            throw ApplyError.stopped(String(localized: "The write result is awaiting verification. Refresh bookmarks and check Operation History and the backup."), reason: .resultPending)
        }
        if let batch = run.sync { run.links = batch.links(in: run) }
        run.status = "held"
        run.notice = .cancelled
        try store.saveRun(run)
        events.record(.cancelled, planID: run.id)
        applyLog.notice("Apply cancelled")
    }
}
