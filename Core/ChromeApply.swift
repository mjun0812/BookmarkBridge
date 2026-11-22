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
    var label: String { before == nil ? "追加" : "更新" }
}

struct CreateReview: Codable, Sendable {
    let recordedAt: Date
    let finding: String
}

struct ApplyPlan: Codable, Identifiable, Sendable {
    let id: UUID
    var scope: ManagedScope
    var safari: BrowserSnapshot
    var chrome: BrowserSnapshot
    var links: [ApplyLink]
    var operations: [ApplyOperation]
    let held: [String]
    let requiresLargeApproval: Bool
    var status = "prepared"
    var message: String?
    var startedAt: Date? = nil
    var sync: SyncBatch? = nil
    var createReview: CreateReview? = nil
    var backupObservedAt: Date? = nil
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
                throw ApplyError.stopped("承認済みの反映が残っています。先に反映または中止してください。", reason: .activePlan)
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
                throw ApplyError.stopped("未確定の作成記録があります。操作記録とChromeの一時タイトルを確認してください。", reason: .uncertainCreate)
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
            throw ApplyError.stopped("バックアップが100 MiBの上限に達しました。未確定の操作記録を保持して反映を停止しました。", reason: .backupLimit)
        }
    }

    func exportBackup(_ id: UUID, to parent: URL, managedOnly: Bool = false) throws -> URL {
        let (safari, chrome, journal) = try database.read { db -> (BrowserSnapshot, BrowserSnapshot, Data) in
            guard let row = try Row.fetchOne(db, sql: "SELECT safari, chrome, payload FROM apply_backups JOIN apply_runs ON runID = id WHERE runID = ?", arguments: [id.uuidString]) else {
                throw ApplyError.stopped("バックアップが見つかりません。")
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
            throw ApplyError.stopped("管理フォルダが見つからないか、保護されています。通常のフォルダを選択してください。", reason: .folderUnavailable)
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
        var held: [String] = []
        let sourceByID = Dictionary(uniqueKeysWithValues: safari.nodes.map { ($0.id, $0.externalID) })
        let targetByExternal = Dictionary(uniqueKeysWithValues: targets.map { ($0.externalID, $0) })
        let targetByID = Dictionary(uniqueKeysWithValues: chrome.nodes.map { ($0.id, $0.externalID) })
        let previous = Dictionary(uniqueKeysWithValues: links.map { ($0.sourceID, $0) })
        for source in sources {
            let path = safari.path(for: source)
            let parent = sourceByID[source.parentID!]!
            guard paired[parent] != nil || operations.contains(where: { $0.source.externalID == parent && $0.source.url == nil }) else {
                held.append("\(path): 親フォルダが保留です。")
                continue
            }
            if let old = previous[source.externalID] {
                guard let target = targetByExternal[old.targetID], target.unmodifiable != true, !target.protectedRoot,
                      targetByID[target.parentID!] == paired[parent] else {
                    held.append("\(path): 対応先の削除、移動、または保護を検出しました。")
                    continue
                }
                guard target == old.target else {
                    held.append("\(path): Chrome側の変更を検出しました。")
                    continue
                }
                guard (source.url == nil) == (target.url == nil) else {
                    held.append("\(path): 項目の種類が変わりました。")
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
                held.append("\(path): 既存項目との対応が曖昧です。既存項目を保持しました。")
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
        guard try store.activeRun() == nil else { throw ApplyError.stopped("承認済みの反映が残っています。拡張から反映を続けるか中止してください。") }
        guard let scope = try store.managedScope(), scope.installationID == installationID else {
            throw ApplyError.stopped("管理フォルダと拡張インストールの対応付けを承認してください。")
        }
        try store.checkUnresolvedCreates()
        guard scope.ignore?.rules.isEmpty != false, scope.ignore?.needsApproval != true else {
            throw ApplyError.stopped("除外ルールのある管理フォルダは双方向同期のプレビューを作成してください。")
        }
        return try ChromePlanner.plan(scope: scope, safari: safari, chrome: chrome, links: store.applyLinks(scope))
    }

    func approveApply(_ plan: ApplyPlan, largeApproved: Bool) throws {
        guard !paused else { throw ApplyError.stopped("一時停止中です。再開して再取得してください。") }
        guard try store.activeRun() == nil, let scope = try store.managedScope(), scope.id == plan.scope.id,
              scope.ignore == plan.scope.ignore else {
            throw ApplyError.stopped("対応付け、除外ルール、または承認済みの計画が変化しました。プレビューを作り直してください。", reason: .scopeChanged)
        }
        guard !plan.requiresLargeApproval || largeApproved else { throw ApplyError.stopped("大量変更の再承認が必要です。", reason: .largeApproval) }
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
            throw ApplyError.stopped("書き込み結果の確認待ちです。再取得し、操作記録とバックアップを確認してください。", reason: .resultPending)
        }
        if let batch = run.sync { run.links = batch.links(in: run) }
        run.status = "held"
        run.message = "ユーザーが中止しました。操作記録とバックアップを保持しています。"
        for index in run.operations.indices where run.operations[index].status != "done" {
            run.operations[index].status = ["pending", "cancelled"].contains(run.operations[index].status) ? "cancelled" : "held"
            run.operations[index].error = run.message
        }
        try store.saveRun(run)
        events.record(.cancelled, planID: run.id)
        applyLog.notice("Apply cancelled")
    }

    func pollApply(safari: BrowserSnapshot, chrome: BrowserSnapshot, installationID: UUID, receipt: ApplyReceipt?, start: Bool = false,
                   executionProtocol: Int? = nil, attempt: ApplyAttempt? = nil) throws -> (ChromeCommand?, SyncPollStatus) {
        try store.prepareApplyStorage()
        guard !paused else { return (nil, .paused) }
        guard var run = try store.activeRun() else { return (nil, .init(.upToDate, "承認済みの反映はありません。")) }
        guard executionProtocol == 1 || executionProtocol == 2 else { throw ApplyError.stopped("Chrome拡張を更新して再読み込みしてください。試行記録に対応した拡張が必要です。", reason: .extensionVersion) }
        guard run.scope.installationID == installationID, run.scope.chromeKey == chrome.key else {
            throw ApplyError.stopped("承認したChromeプロファイルまたは拡張インストールが一致しません。", reason: .acquisition(.invalidProfile))
        }
        guard run.startedAt != nil || start || run.operations.contains(where: { $0.status != "pending" }) else {
            return (nil, .init(.startInExtension, "承認済みです。Chrome拡張の反映ボタンで開始してください。",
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
                throw ApplyError.stopped("Safariの入力が承認後に変化しました。再取得してプレビューを作り直してください。", reason: .safariChanged)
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
                                throw ApplyError.stopped("作成の成否を確認できません。再送せず操作記録を保留しました。", reason: .uncertainCreate)
                            }
                        }
                        retrying = true
                        applyLog.notice("Retrying unreceived command phase=\(phase, privacy: .public)")
                        operation.status = phase == "finalize" ? "staged" : "pending"
                    } else {
                        if chrome.nodes == run.chrome.nodes, phase != "finalize", let error = currentReceipt?.error {
                            run.operations[index].status = "cancelled"
                            throw ApplyError.stopped(error, reason: .chromeRejected)
                        }
                        try reconcile(&operation, in: chrome, run: &run, receipt: receipt)
                    }
                    run.operations[index] = operation
                    try store.saveRun(run)
                    if !retrying { events.record(.chromeVerified(SyncLogPhase(rawValue: phase)), planID: run.id) }
                } else {
                    guard chrome.nodes == run.chrome.nodes else { throw ApplyError.stopped("Chromeが承認後に変化しました。反映を保留しました。", reason: .chromeChanged) }
                }
            } else {
                guard chrome.nodes == run.chrome.nodes else { throw ApplyError.stopped("Chromeの検証結果が一致しません。", reason: .resultMismatch(.chrome)) }
            }
            guard let index = run.operations.firstIndex(where: { $0.status != "done" }) else {
                run.status = run.held.isEmpty ? "complete" : "partial"
                run.message = "Chromeを再取得し、承認した反映を確認しました。保留 \(run.held.count)件。"
                try store.saveRun(run)
                events.record(.legacyCompleted(held: run.held.count), planID: run.id)
                applyLog.notice("Apply verified status=\(run.status, privacy: .public) held=\(run.held.count)")
                return (nil, .init(run.held.isEmpty ? .synced : .review, run.message!))
            }
            var operation = run.operations[index]
            let parentID: String
            if operation.parentSourceID == run.scope.safariRoot { parentID = run.scope.chromeRoot }
            else if let link = run.links.first(where: { $0.sourceID == operation.parentSourceID }) { parentID = link.targetID }
            else { throw ApplyError.stopped("反映先の親フォルダを確認できません。", reason: .folderUnavailable) }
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
            return (command, .init(.applying, retrying ? "再試行中" : "反映中", planID: run.id))
        } catch {
            run.status = "held"
            run.message = error.localizedDescription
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
        if let receipt, receipt.operationID == operation.id, let error = receipt.error { throw ApplyError.stopped(error, reason: .chromeRejected) }
        let expectedParent = operation.parentSourceID == run.scope.safariRoot ? run.scope.chromeRoot
            : run.links.first { $0.sourceID == operation.parentSourceID }?.targetID
        let parent = chrome.nodes.first { $0.externalID == expectedParent }
        guard let parent, parent.url == nil, parent.unmodifiable != true else { throw ApplyError.stopped("親フォルダが不在または保護されています。", reason: .folderUnavailable) }
        let target: BookmarkNode
        if operation.before == nil && operation.status == "dispatched" {
            let matches = chrome.nodes.filter { $0.title == operation.marker && $0.parentID == parent.id && ($0.url == nil) == (operation.source.url == nil) }
            guard matches.count == 1 else { throw ApplyError.stopped("作成の成否を確認できません。重複を避けるため再送せず保留しました。", reason: .uncertainCreate) }
            target = matches[0]
            guard target.unmodifiable != true, !target.protectedRoot else { throw ApplyError.stopped("作成した項目が保護されています。", reason: .folderUnavailable) }
            if let receipt, receipt.operationID == operation.id {
                guard receipt.phase == "create", receipt.nodeID == target.externalID, receipt.actualURL == target.url else {
                    throw ApplyError.stopped("作成結果の操作種別・ID・URLが一致しません。", reason: .resultMismatch(.chrome))
                }
            } else {
                guard target.url == operation.source.url else { throw ApplyError.stopped("作成後のURLを承認値として確認できません。", reason: .resultMismatch(.chrome)) }
            }
            let existing = chrome.nodes.filter { $0.externalID != target.externalID }
            guard existing == run.chrome.nodes else { throw ApplyError.stopped("作成中にChromeの別項目が変化しました。", reason: .chromeChanged) }
            operation.targetID = target.externalID
            operation.stagedNode = target
            operation.status = "staged"
        } else {
            guard let node = chrome.nodes.first(where: { $0.externalID == operation.targetID }), node.parentID == parent.id,
                  node.title == operation.source.title, node.unmodifiable != true, !node.protectedRoot else {
                throw ApplyError.stopped("更新の結果を確認できません。操作を保留しました。", reason: .resultMismatch(.chrome))
            }
            target = node
            if operation.status == "finalizing" {
                guard node.url == operation.stagedNode?.url else { throw ApplyError.stopped("作成後のURLが変化しました。", reason: .resultMismatch(.chrome)) }
                if let receipt, receipt.operationID == operation.id, receipt.phase == "finalize" {
                    guard receipt.nodeID == node.externalID, receipt.actualURL == node.url else {
                        throw ApplyError.stopped("正式タイトルへの更新結果が一致しません。", reason: .resultMismatch(.chrome))
                    }
                }
            } else if let receipt, receipt.operationID == operation.id {
                guard receipt.phase == "update", receipt.nodeID == node.externalID, node.url == receipt.actualURL else {
                    throw ApplyError.stopped("更新結果の操作種別・ID・URLが一致しません。", reason: .resultMismatch(.chrome))
                }
            } else {
                guard node.url == operation.source.url else { throw ApplyError.stopped("中断したURL更新の成否を確認できません。", reason: .resultMismatch(.chrome)) }
            }
            guard chrome.nodes.filter({ $0.externalID != node.externalID }) == run.chrome.nodes.filter({ $0.externalID != node.externalID }) else {
                throw ApplyError.stopped("反映中にChromeの別項目が変化しました。", reason: .chromeChanged)
            }
            operation.status = "done"
            run.links.removeAll { $0.sourceID == operation.source.externalID }
            run.links.append(ApplyLink(sourceID: operation.source.externalID, targetID: target.externalID, source: operation.source, target: target))
        }
        run.chrome = chrome
    }
}
