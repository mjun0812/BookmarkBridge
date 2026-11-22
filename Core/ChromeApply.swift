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

struct ApplyOperation: Codable, Identifiable, Sendable {
    let id: UUID
    let source: BookmarkNode
    let parentSourceID: String
    let before: BookmarkNode?
    let path: String
    var status = "pending"
    var targetID: String?
    var stagedNode: BookmarkNode?
    var error: String?
    var attemptTracked: Bool? = nil
    var marker: String { "BookmarkBridge pending \(id.uuidString)" }
    var statusLabel: String {
        switch status {
        case "pending": String(localized: "Awaiting apply")
        case "dispatched": String(localized: "Sent to Chrome")
        case "staged": String(localized: "Temporary item created")
        case "finalizing": String(localized: "Setting final title")
        case "done": String(localized: "Verified")
        case "cancelled": String(localized: "Cancelled")
        default: String(localized: "On hold")
        }
    }
}

struct CreateReview: Codable, Sendable {
    let recordedAt: Date
    let finding: String
}

struct ApplyHold: Codable, Equatable, Sendable {
    enum Reason: Codable, Equatable, Sendable {
        case parentHeld(String), matchedItemUnavailable(String), changedInChrome(String), typeChanged(String)
        case existingItemAmbiguous(String), ambiguousMatch(String), overlappingConflicts, differentItemTypes(String)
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
        case .parentHeld(let path):
            String(localized: "The parent folder is on hold. \(path)")
        case .matchedItemUnavailable(let path):
            String(localized: "The matched item was removed, moved, or protected. \(path)")
        case .changedInChrome(let path):
            String(localized: "A change was detected in Chrome. \(path)")
        case .typeChanged(let path):
            String(localized: "The item type changed. \(path)")
        case .existingItemAmbiguous(let path):
            String(localized: "The match with an existing item is ambiguous. The existing item was kept. \(path)")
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
    case cancelled, legacyCompleted(Int), closedForReview, waitingForSafari, safariVerified
    case applyingChrome, uncertainCreate, completed, failed(SyncLogReason)

    var label: String {
        switch self {
        case .cancelled:
            String(localized: "The plan was cancelled. Operation history and backups were kept.")
        case .legacyCompleted(let held):
            String(localized: "Verified the approved changes by reading Chrome again. Operations on hold: \(held).")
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
    var operations: [ApplyOperation]
    let held: [ApplyHold]
    let requiresLargeApproval: Bool
    var status = "prepared"
    var message: String?
    var notice: ApplyRunNotice?
    var startedAt: Date? = nil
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

    func checkUnresolvedCreates() throws {
        let data = try database.read { db in
            try Data.fetchAll(db, sql: "SELECT payload FROM apply_runs WHERE status = 'held'")
        }
        for entry in data {
            let run = try JSONDecoder().decode(ApplyPlan.self, from: entry)
            if run.operations.contains(where: { $0.status == "held" && $0.before == nil }) {
                throw ApplyError.stopped(String(localized: "An item creation is unresolved. Check Operation History and look for the temporary title in Chrome."), reason: .uncertainCreate)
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
            if run.sync == nil || run.status != "prepared" { try writeApplyLinks(run.links, scope: run.scope, in: db) }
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
            if status == "held" {
                // Only held candidates need their payload read to distinguish uncertain writes from cancellations.
                let data = try Data.fetchOne(db, sql: "SELECT payload FROM apply_runs WHERE id = ?", arguments: [id])!
                let run = try JSONDecoder().decode(ApplyPlan.self, from: data)
                guard !run.operations.contains(where: { ["dispatched", "finalizing", "staged", "held"].contains($0.status) }) else { continue }
            }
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

    static func plan(scope: ManagedScope, safari: BrowserSnapshot, chrome: BrowserSnapshot, links: [ApplyLink]) throws -> ApplyPlan {
        guard safari.key == scope.safariKey, chrome.key == scope.chromeKey else { throw AcquisitionError.invalidProfile }
        let sourceRoot = try folder(scope.safariRoot, in: safari, writable: false)
        let targetRoot = try folder(scope.chromeRoot, in: chrome, writable: true)
        let sources = descendants(sourceRoot, in: safari)
        let targets = descendants(targetRoot, in: chrome)
        guard !sources.isEmpty else { throw AcquisitionError.empty }
        var paired = [sourceRoot.externalID: targetRoot.externalID]
        var accepted = links
        var operations: [ApplyOperation] = []
        var held: [ApplyHold] = []
        let sourceByID = Dictionary(uniqueKeysWithValues: safari.nodes.map { ($0.id, $0.externalID) })
        let targetByExternal = Dictionary(uniqueKeysWithValues: targets.map { ($0.externalID, $0) })
        let targetByID = Dictionary(uniqueKeysWithValues: chrome.nodes.map { ($0.id, $0.externalID) })
        let previous = Dictionary(uniqueKeysWithValues: links.map { ($0.sourceID, $0) })
        for source in sources {
            let path = safari.path(for: source)
            let parent = sourceByID[source.parentID!]!
            guard paired[parent] != nil || operations.contains(where: { $0.source.externalID == parent && $0.source.url == nil }) else {
                held.append(ApplyHold(.parentHeld(path)))
                continue
            }
            if let old = previous[source.externalID] {
                guard let target = targetByExternal[old.targetID], target.unmodifiable != true, !target.protectedRoot,
                      targetByID[target.parentID!] == paired[parent] else {
                    held.append(ApplyHold(.matchedItemUnavailable(path)))
                    continue
                }
                guard target == old.target else {
                    held.append(ApplyHold(.changedInChrome(path)))
                    continue
                }
                guard (source.url == nil) == (target.url == nil) else {
                    held.append(ApplyHold(.typeChanged(path)))
                    continue
                }
                paired[source.externalID] = target.externalID
                if source.title != old.source.title || source.url != old.source.url {
                    operations.append(ApplyOperation(id: UUID(), source: source, parentSourceID: parent, before: target,
                                                     path: path, targetID: target.externalID))
                }
                continue
            }
            let siblings = targets.filter { targetByID[$0.parentID!] == paired[parent] }
            let candidates = siblings.filter { ($0.url == nil) == (source.url == nil) && ($0.title == source.title || (source.url != nil && $0.url == source.url)) }
            let sameSources = sources.filter { $0.parentID == source.parentID && ($0.url == nil) == (source.url == nil) && ($0.title == source.title || (source.url != nil && $0.url == source.url)) }
            if candidates.count == 1, sameSources.count == 1, let target = candidates.first,
               target.title == source.title, target.url == source.url, target.unmodifiable != true, !target.protectedRoot,
               !accepted.contains(where: { $0.targetID == target.externalID }) {
                paired[source.externalID] = target.externalID
                accepted.append(ApplyLink(sourceID: source.externalID, targetID: target.externalID, source: source, target: target))
                continue
            }
            if !candidates.isEmpty || source.title.hasPrefix("BookmarkBridge pending ") {
                held.append(ApplyHold(.existingItemAmbiguous(path)))
                continue
            }
            operations.append(ApplyOperation(id: UUID(), source: source, parentSourceID: parent, before: nil, path: path))
        }
        // The floor permits a small first import; larger batches always need a second approval.
        let large = operations.count >= 25 || operations.count >= max(3, Int(ceil(Double(targets.count) * 0.1)))
        return ApplyPlan(id: UUID(), scope: scope, safari: safari, chrome: chrome, links: accepted,
                         operations: operations, held: held, requiresLargeApproval: large)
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

    func previewApply(safari: BrowserSnapshot, chrome: BrowserSnapshot, installationID: UUID) throws -> ApplyPlan {
        try store.prepareApplyStorage()
        guard try store.activeRun() == nil else { throw ApplyError.stopped(String(localized: "An approved plan is still pending. Continue from the Chrome extension or cancel it.")) }
        guard let scope = try store.managedScope(), scope.installationID == installationID else {
            throw ApplyError.stopped(String(localized: "Approve the pairing between the managed folders and the extension installation."))
        }
        try store.checkUnresolvedCreates()
        guard scope.ignore?.rules.isEmpty != false, scope.ignore?.needsApproval != true else {
            throw ApplyError.stopped(String(localized: "Create a two-way sync preview for managed folders with exclusion rules."))
        }
        return try ChromePlanner.plan(scope: scope, safari: safari, chrome: chrome, links: store.applyLinks(scope))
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
        let count = plan.sync.map { $0.safariEdits.count + $0.chromeEdits.count } ?? plan.operations.count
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
        for index in run.operations.indices where run.operations[index].status != "done" {
            run.operations[index].status = ["pending", "cancelled"].contains(run.operations[index].status) ? "cancelled" : "held"
            run.operations[index].error = run.statusDetail
        }
        try store.saveRun(run)
        events.record(.cancelled, planID: run.id)
        applyLog.notice("Apply cancelled")
    }

    func pollApply(safari: BrowserSnapshot, chrome: BrowserSnapshot, installationID: UUID, receipt: ApplyReceipt?, start: Bool = false,
                   executionProtocol: Int? = nil, attempt: ApplyAttempt? = nil) throws -> (ChromeCommand?, SyncPollStatus) {
        try store.prepareApplyStorage()
        guard !paused else { return (nil, .paused) }
        guard var run = try store.activeRun() else { return (nil, .init(.upToDate, String(localized: "No approved changes are pending."))) }
        guard executionProtocol == 1 || executionProtocol == 2 else { throw ApplyError.stopped(String(localized: "Update and reload the Chrome extension. The extension must support recording attempts."), reason: .extensionVersion) }
        guard run.scope.installationID == installationID, run.scope.chromeKey == chrome.key else {
            throw ApplyError.stopped(String(localized: "The Chrome profile or extension installation does not match the approved pairing."), reason: .acquisition(.invalidProfile))
        }
        guard run.startedAt != nil || start || run.operations.contains(where: { $0.status != "pending" }) else {
            return (nil, .init(.startInExtension, String(localized: "The plan is approved. Use the sync check button in the Chrome extension to start."),
                               planID: run.id, logEvent: .held(.startInExtension)))
        }
        if run.startedAt == nil {
            run.startedAt = Date()
            try store.saveRun(run)
            applyLog.notice("Apply started operations=\(run.operations.count)")
        }
        do {
            var retrying = false
            guard safari.key == run.safari.key, safari.nodes == run.safari.nodes else {
                throw ApplyError.stopped(String(localized: "Safari data changed after approval. Refresh bookmarks and create a new preview."), reason: .safariChanged)
            }
            _ = try ChromePlanner.folder(run.scope.chromeRoot, in: chrome, writable: true)
            if let index = run.operations.firstIndex(where: { $0.status != "done" }) {
                var operation = run.operations[index]
                if operation.status == "dispatched" || operation.status == "finalizing" {
                    let phase = operation.status == "finalizing" ? "finalize" : operation.before == nil ? "create" : "update"
                    let currentReceipt = receipt.flatMap { $0.operationID == operation.id && $0.phase == phase ? $0 : nil }
                    if chrome.nodes == run.chrome.nodes, currentReceipt == nil {
                        if phase == "create" {
                            guard operation.attemptTracked == true, attempt?.operationID != operation.id else {
                                throw ApplyError.stopped(String(localized: "Item creation could not be verified. The operation was placed on hold without retrying."), reason: .uncertainCreate)
                            }
                        }
                        retrying = true
                        applyLog.notice("Retrying unreceived command phase=\(phase, privacy: .public)")
                        operation.status = phase == "finalize" ? "staged" : "pending"
                    } else {
                        if chrome.nodes == run.chrome.nodes, phase != "finalize", currentReceipt?.error != nil {
                            run.operations[index].status = "cancelled"
                            throw ApplyError.stopped(SyncLogReason.chromeRejected.label, reason: .chromeRejected)
                        }
                        try reconcile(&operation, in: chrome, run: &run, receipt: receipt)
                    }
                    run.operations[index] = operation
                    try store.saveRun(run)
                    if !retrying { events.record(.chromeVerified(SyncLogPhase(rawValue: phase)), planID: run.id) }
                } else {
                    guard chrome.nodes == run.chrome.nodes else { throw ApplyError.stopped(String(localized: "Chrome changed after approval. Changes are on hold."), reason: .chromeChanged) }
                }
            } else {
                guard chrome.nodes == run.chrome.nodes else { throw ApplyError.stopped(String(localized: "The verified result in Chrome differs from the plan."), reason: .resultMismatch(.chrome)) }
            }
            guard let index = run.operations.firstIndex(where: { $0.status != "done" }) else {
                run.status = run.held.isEmpty ? "complete" : "partial"
                let notice = ApplyRunNotice.legacyCompleted(run.held.count)
                run.notice = notice
                try store.saveRun(run)
                events.record(.legacyCompleted(held: run.held.count), planID: run.id)
                applyLog.notice("Apply verified status=\(run.status, privacy: .public) held=\(run.held.count)")
                return (nil, .init(run.held.isEmpty ? .synced : .review, notice.label))
            }
            var operation = run.operations[index]
            let parentID: String
            if operation.parentSourceID == run.scope.safariRoot { parentID = run.scope.chromeRoot }
            else if let link = run.links.first(where: { $0.sourceID == operation.parentSourceID }) { parentID = link.targetID }
            else { throw ApplyError.stopped(String(localized: "Could not verify the destination parent folder."), reason: .folderUnavailable) }
            let phase = operation.status == "staged" ? "finalize" : operation.before == nil ? "create" : "update"
            let expected = phase == "finalize" ? operation.stagedNode : operation.before
            let command = ChromeCommand(operationID: operation.id, phase: phase, installationID: installationID,
                                        rootID: run.scope.chromeRoot, parentID: parentID, nodeID: operation.targetID,
                                        title: phase == "create" ? operation.marker : operation.source.title,
                                        url: phase == "finalize" ? nil : operation.source.url,
                                        expectedTitle: expected?.title, expectedURL: expected?.url)
            operation.status = phase == "finalize" ? "finalizing" : "dispatched"
            operation.attemptTracked = true
            run.operations[index] = operation
            try store.saveRun(run)
            applyLog.info("Command dispatched phase=\(phase, privacy: .public)")
            return (command, .init(.applying, retrying ? String(localized: "Retrying") : String(localized: "Applying"), planID: run.id))
        } catch {
            run.status = "held"
            run.notice = .failed(SyncLogReason(error))
            for index in run.operations.indices where run.operations[index].status != "done" {
                run.operations[index].status = ["pending", "cancelled"].contains(run.operations[index].status) ? "cancelled" : "held"
                run.operations[index].error = error.localizedDescription
            }
            try store.saveRun(run)
            applyLog.error("Apply held for review")
            return (nil, .init(.review, error.localizedDescription, planID: run.id,
                               logEvent: .applyFailed(SyncLogReason(error))))
        }
    }

    private func reconcile(_ operation: inout ApplyOperation, in chrome: BrowserSnapshot, run: inout ApplyPlan, receipt: ApplyReceipt?) throws {
        if let receipt, receipt.operationID == operation.id, receipt.error != nil { throw ApplyError.stopped(SyncLogReason.chromeRejected.label, reason: .chromeRejected) }
        let expectedParent = operation.parentSourceID == run.scope.safariRoot ? run.scope.chromeRoot
            : run.links.first { $0.sourceID == operation.parentSourceID }?.targetID
        let parent = chrome.nodes.first { $0.externalID == expectedParent }
        guard let parent, parent.url == nil, parent.unmodifiable != true else { throw ApplyError.stopped(String(localized: "The parent folder is missing or protected."), reason: .folderUnavailable) }
        let target: BookmarkNode
        if operation.before == nil && operation.status == "dispatched" {
            let matches = chrome.nodes.filter { $0.title == operation.marker && $0.parentID == parent.id && ($0.url == nil) == (operation.source.url == nil) }
            guard matches.count == 1 else { throw ApplyError.stopped(String(localized: "Item creation could not be verified. The operation was placed on hold to avoid creating a duplicate."), reason: .uncertainCreate) }
            target = matches[0]
            guard target.unmodifiable != true, !target.protectedRoot else { throw ApplyError.stopped(String(localized: "The newly created item is protected."), reason: .folderUnavailable) }
            if let receipt, receipt.operationID == operation.id {
                guard receipt.phase == "create", receipt.nodeID == target.externalID, receipt.actualURL == target.url else {
                    throw ApplyError.stopped(String(localized: "The create result has an unexpected operation type, ID, or URL."), reason: .resultMismatch(.chrome))
                }
            } else {
                guard target.url == operation.source.url else { throw ApplyError.stopped(String(localized: "Could not verify that the newly created URL matches the approved value."), reason: .resultMismatch(.chrome)) }
            }
            let existing = chrome.nodes.filter { $0.externalID != target.externalID }
            guard existing == run.chrome.nodes else { throw ApplyError.stopped(String(localized: "Another Chrome item changed while an item was being created."), reason: .chromeChanged) }
            operation.targetID = target.externalID
            operation.stagedNode = target
            operation.status = "staged"
        } else {
            guard let node = chrome.nodes.first(where: { $0.externalID == operation.targetID }), node.parentID == parent.id,
                  node.title == operation.source.title, node.unmodifiable != true, !node.protectedRoot else {
                throw ApplyError.stopped(String(localized: "The update could not be verified. The operation is on hold."), reason: .resultMismatch(.chrome))
            }
            target = node
            if operation.status == "finalizing" {
                guard node.url == operation.stagedNode?.url else { throw ApplyError.stopped(String(localized: "The URL changed after creation."), reason: .resultMismatch(.chrome)) }
                if let receipt, receipt.operationID == operation.id, receipt.phase == "finalize" {
                    guard receipt.nodeID == node.externalID, receipt.actualURL == node.url else {
                        throw ApplyError.stopped(String(localized: "The final title update does not match the plan."), reason: .resultMismatch(.chrome))
                    }
                }
            } else if let receipt, receipt.operationID == operation.id {
                guard receipt.phase == "update", receipt.nodeID == node.externalID, node.url == receipt.actualURL else {
                    throw ApplyError.stopped(String(localized: "The update result has an unexpected operation type, ID, or URL."), reason: .resultMismatch(.chrome))
                }
            } else {
                guard node.url == operation.source.url else { throw ApplyError.stopped(String(localized: "Could not verify the interrupted URL update."), reason: .resultMismatch(.chrome)) }
            }
            guard chrome.nodes.filter({ $0.externalID != node.externalID }) == run.chrome.nodes.filter({ $0.externalID != node.externalID }) else {
                throw ApplyError.stopped(String(localized: "Another Chrome item changed while applying the plan."), reason: .chromeChanged)
            }
            operation.status = "done"
            run.links.removeAll { $0.sourceID == operation.source.externalID }
            run.links.append(ApplyLink(sourceID: operation.source.externalID, targetID: target.externalID, source: operation.source, target: target))
        }
        run.chrome = chrome
    }
}
