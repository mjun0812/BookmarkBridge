import Foundation
import GRDB
import OSLog

private let syncLog = Logger(subsystem: "com.mjun0812.BookmarkBridge", category: "sync")

struct SafariSyncTarget: Sendable {
    let url: URL
    let backupDirectory: URL
    var isSafariRunning: @Sendable (URL) -> Bool = { SafariWriter.isSafariRunningForLivePlist($0) }
}

struct SyncPollStatus: Sendable {
    let phase: SyncPhase
    let message: String
    let planID: UUID?
    let logEvent: SyncLogEvent?

    init(_ phase: SyncPhase, _ message: String, planID: UUID? = nil, logEvent: SyncLogEvent? = nil) {
        self.phase = phase
        self.message = message
        self.planID = planID
        self.logEvent = logEvent
    }

    static let paused = Self(.paused, String(localized: "Sync is paused. Resume it from the menu."))
    static let waitingForChrome = Self(.waitingForChrome, String(localized: "Waiting for the next Chrome read. Keep Chrome open with the extension running."))
    static let initialApproval = Self(.waitingForApproval, String(localized: "Open the Sync tab to approve the first sync preview."),
                                      logEvent: .held(.firstApproval))
}

struct RecoveryIDChange: Identifiable, Sendable {
    let browser: BrowserSource
    let externalID: String
    let title: String
    let url: String?
    let observed: Bool

    var id: String { "\(browser.rawValue):\(externalID)" }
}

extension BrowserSnapshot {
    var externalNodes: [ExternalNode] {
        let ids = Dictionary(uniqueKeysWithValues: nodes.map { ($0.id, $0.externalID) })
        return nodes.map { node in
            ExternalNode(externalID: node.externalID, title: node.title, url: node.url, parentID: node.parentID.flatMap { ids[$0] },
                         position: node.position, protectedRoot: node.protectedRoot, unmodifiable: node.unmodifiable)
        }
    }
}

extension SnapshotStore {
    func requiresSyncReview(for scope: ManagedScope) throws -> Bool {
        try database.read { db in
            try String.fetchOne(db, sql: "SELECT scope FROM sync_review_required WHERE scope = ?",
                               arguments: [scope.id.uuidString]) != nil
        }
    }

    func lastSyncedAt(for scope: ManagedScope) throws -> Date? {
        try database.read { db in
            try Date.fetchOne(db, sql: "SELECT completedAt FROM sync_completions WHERE scope = ?", arguments: [scope.id.uuidString])
        }
    }

    func syncBaseline(for scope: ManagedScope) throws -> [SyncItem]? {
        try database.read { db in
            try Data.fetchOne(db, sql: "SELECT payload FROM sync_baselines WHERE scope = ?", arguments: [scope.id.uuidString])
                .map { try JSONDecoder().decode([SyncItem].self, from: $0) }
        }
    }

    func writeSyncBaseline(_ baseline: [SyncItem], scope: ManagedScope, in db: Database) throws {
        try db.execute(sql: "INSERT OR REPLACE INTO sync_baselines VALUES (?, ?)",
                       arguments: [scope.id.uuidString, try JSONEncoder().encode(baseline)])
    }

    func writeApplyLinks(_ links: [ApplyLink], scope: ManagedScope, in db: Database) throws {
        try db.execute(sql: "INSERT OR REPLACE INTO apply_links VALUES (?, ?)",
                       arguments: [scope.id.uuidString, try JSONEncoder().encode(links)])
    }
}

extension SyncCoordinator {
    func updateIgnoreRules(_ rules: [SyncIgnoreRule], for scope: ManagedScope) throws -> ManagedScope {
        guard var current = try store.managedScope(), current.id == scope.id, current.ignore == scope.ignore else {
            throw ApplyError.stopped(String(localized: "Managed folders or exclusion rules changed. Check the current settings."))
        }
        let previous = current.ignore?.rules ?? []
        guard rules != previous else { return current }
        var removed = current.ignore?.removedRules ?? []
        removed += previous.filter { !rules.contains($0) && !removed.contains($0) }
        current.ignore = SyncIgnoreSettings(revision: UUID(), rules: rules, removedRules: removed, needsApproval: true)
        try store.saveScope(current)
        return current
    }

    func previewSync(safari: BrowserSnapshot, chrome: BrowserSnapshot, installationID: UUID,
                     choices: [SyncConflict.ID: BrowserSource] = [:]) throws -> ApplyPlan {
        try store.prepareApplyStorage()
        guard try store.activeRun() == nil else { throw ApplyError.stopped(String(localized: "Complete or cancel the active plan."), reason: .activePlan) }
        let scope = try syncScope(safari: safari, chrome: chrome, installationID: installationID)
        try store.checkUnresolvedCreates()
        return try SyncPlanner.plan(scope: scope, safari: safari, chrome: chrome,
                                    baseline: store.syncBaseline(for: scope), links: store.applyLinks(scope), choices: choices)
    }

    func recoveryIDChanges(in plan: ApplyPlan) throws -> [RecoveryIDChange]? {
        guard let baseline = try store.syncBaseline(for: plan.scope) else { return nil }
        return try [(plan.safari, plan.scope.safariRoot), (plan.chrome, plan.scope.chromeRoot)].flatMap { snapshot, rootID in
            let browser = snapshot.key.source
            let root = try ChromePlanner.folder(rootID, in: snapshot, writable: false)
            let excluded = Set((plan.sync?.items ?? []).filter { $0.excluded == true }.compactMap { $0.externalID(in: browser) })
            let current = ChromePlanner.descendants(root, in: snapshot).filter { !excluded.contains($0.externalID) }
            let observed = Set(current.map(\.externalID))
            let prior = baseline.filter { $0.excluded != true && $0.externalID(in: browser).map(excluded.contains) != true }
            let known = Set(prior.compactMap { $0.externalID(in: browser) })
            let missing = prior.compactMap { item -> RecoveryIDChange? in
                guard let id = item.externalID(in: browser), !observed.contains(id) else { return nil }
                return RecoveryIDChange(browser: browser, externalID: id, title: item.value.title, url: item.value.url, observed: false)
            }
            let added = current.filter { !known.contains($0.externalID) }.map {
                RecoveryIDChange(browser: browser, externalID: $0.externalID, title: $0.title, url: $0.url, observed: true)
            }
            return missing + added
        }
    }

    func closeUncertainCreate(runID: UUID, operationID: UUID, finding: String) throws {
        let finding = finding.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !finding.isEmpty else { throw ApplyError.stopped(String(localized: "Enter what you found in Chrome.")) }
        guard var run = try store.activeRun(), run.id == runID, let batch = run.sync,
              batch.uncertainCreateAttempt?.operationID == operationID,
              batch.chromePending?.operationID == operationID else {
            throw ApplyError.stopped(String(localized: "The item creation awaiting review changed. Check Operation History again."))
        }
        run.links = batch.links(in: run)
        run.status = "reviewed"
        run.createReview = CreateReview(recordedAt: Date(), finding: finding)
        run.notice = .closedForReview
        try store.saveRun(run)
        events.record(.reviewClosed, planID: run.id)
        syncLog.notice("Sync closed after reviewing uncertain Chrome create")
    }

    func approveSync(_ plan: ApplyPlan, largeApproved: Bool, deletesApproved: Bool) throws {
        guard let batch = plan.sync, let preview = batch.preview, plan.held.isEmpty, !preview.hasUnresolvedConflicts else {
            throw ApplyError.stopped(String(localized: "Resolve pending item matches and conflicts."), reason: .bookmarkMismatch)
        }
        guard !batch.deletes || deletesApproved else { throw ApplyError.stopped(String(localized: "Confirm the deletions."), reason: .deleteApproval) }
        guard batch.safariEdits.isEmpty || safariTarget != nil else {
            throw ApplyError.stopped(String(localized: "Writing to Safari is disabled. Make the Safari changes manually and refresh bookmarks."), reason: .writebackDisabled)
        }
        try approveApply(plan, largeApproved: largeApproved)
    }

    func ingestForSync(_ tree: ParsedTree, for key: SourceKey, installationID: UUID? = nil,
                       receipt: ApplyReceipt? = nil, attempt: ApplyAttempt? = nil) throws -> Observation {
        guard tree.warnings.isEmpty else { throw AcquisitionError.incomplete }
        try store.prepareApplyStorage()
        let previous = try store.observation(for: key)?.current
        var confirmed = previous?.externalNodes == tree.nodes
        if var run = try store.activeRun(), var batch = run.sync {
            if key == run.safari.key, batch.expectedSafari == tree.nodes {
                confirmed = true
            }
            if key == run.chrome.key, installationID == run.scope.installationID, let command = batch.chromePending {
                if ChromeSyncExecution.matches(tree.nodes, command: command, before: run.chrome.externalNodes) != nil {
                    confirmed = true
                } else {
                    try recordUncertainCreate(&run, batch: &batch, command: command, receipt: receipt, attempt: attempt)
                }
            }
        }
        let firstChromeWithFolder = key.source == .chrome && previous == nil && tree.nodes.contains {
            $0.url == nil && !$0.protectedRoot && $0.unmodifiable != true
        }
        guard confirmed || firstChromeWithFolder || tree.nodes.contains(where: { $0.url != nil }) else { throw AcquisitionError.empty }
        return try store.accept(tree, for: key, confirmedChange: confirmed)
    }

    func pollManagedScope(safari: BrowserSnapshot, chrome: BrowserSnapshot, installationID: UUID, receipt: ApplyReceipt?,
                          start: Bool, executionProtocol: Int?, attempt: ApplyAttempt?) throws -> (ChromeCommand?, SyncPollStatus) {
        try store.prepareApplyStorage()
        guard !paused else { return (nil, .paused) }
        let result: (ChromeCommand?, SyncPollStatus)
        if let run = try store.activeRun(), run.sync == nil {
            result = try pollApply(safari: safari, chrome: chrome, installationID: installationID, receipt: receipt,
                                   start: start, executionProtocol: executionProtocol, attempt: attempt)
        } else {
            result = try pollSync(safari: safari, chrome: chrome, installationID: installationID,
                                  receipt: receipt, attempt: attempt, executionProtocol: executionProtocol)
        }
        let status = result.1
        if let event = status.logEvent {
            recordPollHold(event, planID: status.planID)
        } else {
            lastPollHold = nil
        }
        return result
    }

    private func recordPollHold(_ event: SyncLogEvent, planID: UUID?) {
        guard lastPollHold?.event != event || lastPollHold?.planID != planID else { return }
        events.record(event, planID: planID)
        lastPollHold = (event, planID)
    }

    private func pollSync(safari: BrowserSnapshot, chrome: BrowserSnapshot, installationID: UUID,
                          receipt: ApplyReceipt?, attempt: ApplyAttempt?, executionProtocol: Int?) throws -> (ChromeCommand?, SyncPollStatus) {
        let scope: ManagedScope
        do { scope = try syncScope(safari: safari, chrome: chrome, installationID: installationID) }
        catch let error as ApplyError {
            return (nil, .init(.waitingForApproval, error.localizedDescription, logEvent: .held(error.logReason)))
        }
        guard executionProtocol == 2 else {
            return (nil, .init(.reloadExtension, String(localized: "Reload the Chrome extension to use two-way sync."),
                               logEvent: .held(.extensionVersion)))
        }
        if var run = try store.activeRun() {
            guard run.scope.id == scope.id, var batch = run.sync else { throw AcquisitionError.invalidProfile }
            do {
                let command = try advanceSync(&run, batch: &batch, safari: safari, chrome: chrome, receipt: receipt, attempt: attempt)
                if let command { return (command, .init(.applying, String(localized: "Applying changes to Chrome."), planID: run.id)) }
                if run.status == "complete" { return (nil, .init(.synced, ApplyRunNotice.completed.label)) }
                return (nil, .init(.waitingForChrome, ApplyRunNotice.safariVerified.label))
            } catch {
                let status: SyncPollStatus
                let reason = SyncLogReason(error)
                let notice: ApplyRunNotice
                if case SafariWriteError.safariRunning = error {
                    notice = .waitingForSafari
                    status = .init(.waitingForSafari, notice.label,
                                   planID: run.id, logEvent: .held(reason))
                } else {
                    let event: SyncLogEvent
                    switch reason {
                    case .uncertainCreate, .safariChanged, .chromeChanged, .safariWrite(.staleSnapshot),
                         .safariWrite(.busy), .writebackDisabled:
                        event = .held(reason)
                    default: event = .applyFailed(reason)
                    }
                    notice = .failed(reason)
                    status = .init(.review, error.localizedDescription, planID: run.id, logEvent: event)
                }
                // advanceSync checkpoints before dispatch. Keep that checkpoint for re-observation.
                if var saved = try store.activeRun(), saved.notice != notice {
                    saved.notice = notice
                    try store.saveRun(saved)
                    syncLog.notice("Sync stopped pending re-observation or review")
                }
                return (nil, status)
            }
        }
        if try store.requiresSyncReview(for: scope) {
            return (nil, .init(.waitingForApproval, String(localized: "Approve the sync preview after closing the plan for review."),
                               logEvent: .held(.reviewClosed)))
        }
        guard let baseline = try store.syncBaseline(for: scope) else {
            return (nil, .initialApproval)
        }
        if scope.ignore?.needsApproval == true {
            return (nil, .init(.waitingForApproval, String(localized: "Exclusion rules changed. Approve a new sync preview."),
                               logEvent: .held(.rulesChanged)))
        }
        let run = try SyncPlanner.plan(scope: scope, safari: safari, chrome: chrome, baseline: baseline,
                                       links: store.applyLinks(scope))
        let batch = run.sync!
        let unresolved = batch.preview!.conflicts.count { $0.choice == nil }
        if !run.held.isEmpty || unresolved > 0 {
            return (nil, .init(.waitingForApproval, String(localized: "Sync is on hold. Review conflicts and item matches in the preview."),
                               logEvent: .conflict(unresolved: unresolved, held: run.held.count)))
        }
        if batch.deletes || run.requiresLargeApproval {
            return (nil, .init(.waitingForApproval, String(localized: "Sync is on hold. Approve the deletions or large changes in the preview."),
                               logEvent: .held(batch.deletes ? .deleteApproval : .largeApproval)))
        }
        if !batch.safariEdits.isEmpty && safariTarget == nil {
            return (nil, .init(.review, String(localized: "Writing to Safari is disabled. Check the preview for changes to make manually."),
                               logEvent: .held(.writebackDisabled)))
        }
        if batch.safariEdits.isEmpty && batch.chromeEdits.isEmpty {
            if batch.baseline != baseline {
                let links = batch.links(in: run)
                try store.database.write { db in
                    try store.writeSyncBaseline(batch.baseline, scope: scope, in: db)
                    try store.writeApplyLinks(links, scope: scope, in: db)
                }
            }
            let message = batch.preview!.excluded.isEmpty ? String(localized: "The managed folders match.") : String(localized: "The managed folders match after exclusions.")
            return (nil, .init(.upToDate, message))
        }
        try store.saveRun(run, backup: true)
        events.record(.automaticPlan(safari: batch.safariEdits.count, chrome: batch.chromeEdits.count), planID: run.id)
        syncLog.notice("Automatic sync prepared safari=\(batch.safariEdits.count) chrome=\(batch.chromeEdits.count)")
        return try pollSync(safari: safari, chrome: chrome, installationID: installationID, receipt: receipt,
                            attempt: attempt, executionProtocol: executionProtocol)
    }

    private func syncScope(safari: BrowserSnapshot, chrome: BrowserSnapshot, installationID: UUID) throws -> ManagedScope {
        guard let scope = try store.managedScope(), scope.installationID == installationID,
              safari.key == scope.safariKey, chrome.key == scope.chromeKey else {
            throw ApplyError.stopped(String(localized: "Open the Sync tab to approve the pairing between the managed folders and the Chrome extension."), reason: .scopeApproval)
        }
        return scope
    }

    private func advanceSync(_ run: inout ApplyPlan, batch: inout SyncBatch, safari: BrowserSnapshot, chrome: BrowserSnapshot,
                             receipt: ApplyReceipt?, attempt: ApplyAttempt?) throws -> ChromeCommand? {
        if let failure = batch.failure {
            throw ApplyError.stopped(batch.failureReason?.label ?? failure, reason: batch.failureReason ?? .resultMismatch(.chrome))
        }
        let matchedChromeID = batch.chromePending.flatMap {
            ChromeSyncExecution.matches(chrome.externalNodes, command: $0, before: run.chrome.externalNodes)
        }
        if let command = batch.chromePending, matchedChromeID == nil {
            try recordUncertainCreate(&run, batch: &batch, command: command, receipt: receipt, attempt: attempt)
            if batch.uncertainCreateAttempt != nil {
                throw ApplyError.stopped(String(localized: "Item creation in Chrome could not be verified. The operation was not retried to avoid a duplicate."), reason: .uncertainCreate)
            }
        }
        guard safari.nodes == run.safari.nodes || (!batch.safariVerified && batch.expectedSafari == safari.externalNodes) else {
            throw ApplyError.stopped(String(localized: "Safari changed after the plan was created. Check Operation History."), reason: .safariChanged)
        }
        if let command = batch.chromePending {
            if let target = matchedChromeID {
                let edit = batch.chromeEdits[batch.chromeIndex]
                if command.phase == "create" {
                    batch.setExternalID(target, for: edit.item, browser: .chrome)
                    batch.staged = true
                } else {
                    batch.staged = false
                    batch.chromeIndex += 1
                }
                batch.chromePending = nil
                batch.uncertainCreateAttempt = nil
                run.chrome = chrome
                run.sync = batch
                try store.saveRun(run)
                events.record(.chromeVerified(SyncLogPhase(rawValue: command.phase)), planID: run.id)
            } else {
                guard chrome.nodes == run.chrome.nodes else {
                    throw ApplyError.stopped(String(localized: "The latest Chrome read does not match the plan. Check Operation History."), reason: .resultMismatch(.chrome))
                }
                if let receipt, receipt.operationID == command.operationID, receipt.phase == command.phase {
                    let error = receipt.error == nil
                        ? String(localized: "Chrome reported a result, but the latest bookmark tree has not changed.")
                        : SyncLogReason.chromeRejected.label
                    let reason: SyncLogReason = receipt.error == nil ? .resultMismatch(.chrome) : .chromeRejected
                    if !batch.staged {
                        batch.chromePending = nil
                        batch.failure = error
                        batch.failureReason = reason
                        run.sync = batch
                        try store.saveRun(run)
                    }
                    throw ApplyError.stopped(error, reason: reason)
                }
                return command
            }
        }
        guard chrome.nodes == run.chrome.nodes else {
            throw ApplyError.stopped(String(localized: "Chrome changed after the plan was created. Refresh bookmarks and create a new preview."), reason: .chromeChanged)
        }
        if !batch.safariEdits.isEmpty && !batch.safariVerified {
            if batch.expectedSafari == safari.externalNodes {
                try verifySafari(safari, run: &run, batch: &batch)
            } else {
                guard let safariTarget else {
                    throw ApplyError.stopped(String(localized: "Writing to Safari is disabled. Changes to Safari are on hold."), reason: .writebackDisabled)
                }
                let writer = SafariWriter(url: safariTarget.url)
                let snapshot = try writer.read()
                guard snapshot.tree.warnings.isEmpty, snapshot.tree.nodes == run.safari.externalNodes else {
                    throw SafariWriteError.staleSnapshot
                }
                let plan = try SafariWriter.plan(batch.safariOperations(root: run.scope), in: run.scope.safariRoot, from: snapshot)
                guard plan.tree.warnings.isEmpty else { throw AcquisitionError.incomplete }
                var projected = batch
                for edit in batch.safariEdits where edit.kind == .added {
                    projected.setExternalID(edit.id.uuidString, for: edit.item, browser: .safari)
                }
                try projected.verify(plan.tree.nodes, scope: run.scope, browser: .safari)
                batch.expectedSafari = plan.tree.nodes
                run.sync = batch
                try store.saveRun(run)
                try FileManager.default.createDirectory(at: safariTarget.backupDirectory, withIntermediateDirectories: true,
                                                        attributes: [.posixPermissions: 0o700])
                events.record(.applyingSafari(count: batch.safariEdits.count), planID: run.id)
                do {
                    _ = try writer.apply(plan, backupIn: safariTarget.backupDirectory, isSafariRunning: safariTarget.isSafariRunning)
                } catch let error as SafariWriteError {
                    switch error {
                    case .staleSnapshot, .busy, .safariRunning:
                        batch.expectedSafari = nil
                        run.sync = batch
                        try store.saveRun(run)
                    default: break
                    }
                    throw error
                }
                let observed = try writer.read().tree
                guard observed.nodes == plan.tree.nodes, observed.warnings.isEmpty else {
                    throw ApplyError.stopped(String(localized: "The latest Safari read does not match the plan. Check Operation History and the backup."), reason: .resultMismatch(.safari))
                }
                let verified = try store.accept(observed, for: safari.key, confirmedChange: true).current
                try verifySafari(verified, run: &run, batch: &batch)
                // A fresh Chrome poll is required after the Safari write before sending a new command.
                run.notice = .safariVerified
                try store.saveRun(run)
                return nil
            }
        }
        guard batch.chromeIndex < batch.chromeEdits.count else {
            try finishSync(&run, batch: batch)
            return nil
        }
        let command = batch.chromeCommand(scope: run.scope)
        batch.chromePending = command
        run.sync = batch
        run.notice = .applyingChrome
        try store.saveRun(run)
        return command
    }

    private func recordUncertainCreate(_ run: inout ApplyPlan, batch: inout SyncBatch, command: ChromeCommand,
                                       receipt: ApplyReceipt?, attempt: ApplyAttempt?) throws {
        guard batch.uncertainCreateAttempt == nil, command.phase == "create", let attempt,
              attempt.operationID == command.operationID, attempt.phase == command.phase else { return }
        if let receipt, receipt.operationID == command.operationID, receipt.phase == command.phase,
           receipt.error != nil { return }
        batch.uncertainCreateAttempt = attempt
        run.sync = batch
        run.notice = .uncertainCreate
        try store.saveRun(run)
        recordPollHold(.held(.uncertainCreate), planID: run.id)
    }

    private func verifySafari(_ safari: BrowserSnapshot, run: inout ApplyPlan, batch: inout SyncBatch) throws {
        for edit in batch.safariEdits where edit.kind == .added {
            batch.setExternalID(edit.id.uuidString, for: edit.item, browser: .safari)
        }
        batch.expectedSafari = nil
        batch.safariVerified = true
        run.safari = safari
        run.sync = batch
        try store.saveRun(run)
        events.record(.safariVerified(count: batch.safariEdits.count), planID: run.id)
    }

    private func finishSync(_ run: inout ApplyPlan, batch: SyncBatch) throws {
        try batch.verify(run.safari.externalNodes, scope: run.scope, browser: .safari)
        try batch.verify(run.chrome.externalNodes, scope: run.scope, browser: .chrome)
        let actual = Dictionary(uniqueKeysWithValues: batch.items.map { ($0.id, $0) })
        let confirmed = try batch.desired.map { item in
            var item = item
            guard let ids = actual[item.id], let safariID = ids.safariID, let chromeID = ids.chromeID else {
                throw ApplyError.stopped(String(localized: "Item creation could not be verified in both browsers."), reason: .resultMismatch(nil))
            }
            item.safariID = safariID
            item.chromeID = chromeID
            return item
        }
        run.status = "complete"
        run.notice = .completed
        run.sync = batch
        run.links = batch.links(in: run)
        try store.saveRun(run, baseline: confirmed + batch.items.filter { $0.excluded == true })
        events.record(.completed, planID: run.id)
        syncLog.notice("Local sync verified safari=\(batch.safariEdits.count) chrome=\(batch.chromeEdits.count)")
    }
}

extension SyncBatch {
    mutating func setExternalID(_ id: String, for item: UUID, browser: BrowserSource) {
        let index = items.firstIndex { $0.id == item }!
        if browser == .safari { items[index].safariID = id }
        else { items[index].chromeID = id }
    }

    func links(in run: ApplyPlan) -> [ApplyLink] {
        let safari = Dictionary(uniqueKeysWithValues: run.safari.nodes.map { ($0.externalID, $0) })
        let chrome = Dictionary(uniqueKeysWithValues: run.chrome.nodes.map { ($0.externalID, $0) })
        return items.compactMap { item in
            guard let safariID = item.safariID, let chromeID = item.chromeID,
                  let source = safari[safariID], let target = chrome[chromeID] else { return nil }
            return ApplyLink(sourceID: safariID, targetID: chromeID, source: source, target: target)
        }
    }

    func verify(_ nodes: [ExternalNode], scope: ManagedScope, browser: BrowserSource) throws {
        let root = browser == .safari ? scope.safariRoot : scope.chromeRoot
        guard nodes.contains(where: { $0.externalID == root && $0.url == nil && !$0.protectedRoot && $0.unmodifiable != true }) else {
            throw ApplyError.stopped(String(localized: "The managed folder is missing or protected."), reason: .folderUnavailable)
        }
        var ids = Dictionary(uniqueKeysWithValues: items.compactMap { item in item.externalID(in: browser).map { (item.id, $0) } })
        ids[scope.id] = root
        let groups = Dictionary(grouping: nodes, by: \.parentID)
        var stack = groups[root] ?? []
        var actual: [String: ExternalNode] = [:]
        while let node = stack.popLast() {
            actual[node.externalID] = node
            stack.append(contentsOf: groups[node.externalID] ?? [])
        }
        let excluded = Set(items.filter { $0.excluded == true }.compactMap { $0.externalID(in: browser) })
        actual = actual.filter { !excluded.contains($0.key) }
        let positions = Dictionary(grouping: actual.values, by: \.parentID).values.flatMap { siblings in
            siblings.sorted { $0.position < $1.position }.enumerated().map { ($0.element.externalID, $0.offset) }
        }
        let activePositions = Dictionary(uniqueKeysWithValues: positions)
        guard actual.count == desired.count, desired.allSatisfy({ item in
            guard let id = ids[item.id], let node = actual[id] else { return false }
            let value = item.value
            return node.parentID == ids[value.parent] && node.title == value.title
                && node.url == value.url && activePositions[id] == value.position
        }) else { throw ApplyError.stopped(String(localized: "The \(browser.label) managed folder does not match the planned result."), reason: .resultMismatch(browser)) }
    }

    func safariOperations(root: ManagedScope) -> [SafariWriteOperation] {
        var ids = Dictionary(uniqueKeysWithValues: items.compactMap { item in item.safariID.map { (item.id, $0) } })
        ids[root.id] = root.safariRoot
        return safariEdits.map { edit in
            switch edit.kind {
            case .added:
                ids[edit.item] = edit.id.uuidString
                let value = edit.after!
                return .create(id: edit.id, parentID: ids[value.parent]!, position: value.position, title: value.title, url: value.url)
            case .updated:
                let value = edit.after!
                return .update(id: ids[edit.item]!, title: value.title, url: value.url)
            case .moved, .reordered:
                let value = edit.after!
                return .move(id: ids[edit.item]!, parentID: ids[value.parent]!, position: value.position)
            case .deleted:
                return .delete(id: ids[edit.item]!)
            }
        }
    }

    func chromeCommand(scope: ManagedScope) -> ChromeCommand {
        let edit = chromeEdits[chromeIndex]
        let ids = Dictionary(uniqueKeysWithValues: items.compactMap { item in item.chromeID.map { (item.id, $0) } })
        func parent(_ id: UUID) -> String { id == scope.id ? scope.chromeRoot : ids[id]! }
        let value = edit.after ?? edit.before!
        let marker = "BookmarkBridge pending \(edit.id.uuidString)"
        let phase: String
        switch edit.kind {
        case .added: phase = staged ? "finalize" : "create"
        case .updated: phase = "update"
        case .moved, .reordered: phase = "move"
        case .deleted: phase = "delete"
        }
        return ChromeCommand(operationID: edit.id, phase: phase, installationID: scope.installationID,
                             rootID: scope.chromeRoot, parentID: parent(value.parent),
                             nodeID: phase == "create" ? nil : ids[edit.item],
                             title: phase == "create" ? marker : value.title, url: value.url,
                             expectedTitle: staged ? marker : edit.before?.title,
                             expectedURL: staged ? value.url : edit.before?.url,
                             index: value.position, expectedParentID: edit.before.map { parent($0.parent) } ?? (staged ? parent(value.parent) : nil),
                             expectedIndex: edit.before?.position ?? (staged ? value.position : nil))
    }
}

enum ChromeSyncExecution {
    // Match the full re-read against the single command's expected result, including sibling shifts.
    static func matches(_ after: [ExternalNode], command: ChromeCommand, before: [ExternalNode]) -> String? {
        let bootstrap = command.phase == "create"
        let id: String
        if bootstrap {
            let markers = after.filter { $0.title == command.title }
            guard markers.count == 1, let node = markers.first,
                  !before.contains(where: { $0.externalID == node.externalID }) else { return nil }
            id = node.externalID
        } else {
            guard let nodeID = command.nodeID else { return nil }
            id = nodeID
        }
        var groups = Dictionary(grouping: before, by: \.parentID)
        guard let index = command.index else { return nil }
        let oldParent = command.expectedParentID
        let old = oldParent.flatMap { parent in groups[parent]?.first { $0.externalID == id } }
        if command.phase == "update" || command.phase == "finalize" {
            guard let old, let oldIndex = groups[oldParent]?.firstIndex(of: old) else { return nil }
            groups[oldParent]![oldIndex] = node(old, title: command.title, url: command.url, parent: old.parentID, position: old.position)
        } else {
            if !bootstrap {
                guard let old, let oldIndex = groups[oldParent]?.firstIndex(of: old) else { return nil }
                groups[oldParent]!.remove(at: oldIndex)
            }
            if command.phase == "delete", groups[id]?.isEmpty == false { return nil }
            if command.phase != "delete" {
                var siblings = groups[command.parentID] ?? []
                guard (0...siblings.count).contains(index) else { return nil }
                let item = old ?? ExternalNode(externalID: id, title: command.title, url: command.url,
                                               parentID: command.parentID, position: index, protectedRoot: false, unmodifiable: false)
                siblings.insert(item, at: index)
                groups[command.parentID] = siblings
            }
        }
        var result: [ExternalNode] = []
        func visit(_ parent: String?) {
            for (index, item) in (groups[parent] ?? []).enumerated() {
                result.append(node(item, title: item.title, url: item.url, parent: parent, position: index))
                visit(item.externalID)
            }
        }
        visit(nil)
        return result == after ? id : nil
    }

    private static func node(_ old: ExternalNode, title: String, url: String?, parent: String?, position: Int) -> ExternalNode {
        ExternalNode(externalID: old.externalID, title: title, url: url, parentID: parent, position: position,
                     protectedRoot: old.protectedRoot, unmodifiable: old.unmodifiable)
    }
}

/// A single edit that the user makes by hand in one browser's managed folder.
enum ManualEdit: Equatable, Sendable {
    case delete(id: String)
    case moveUp(id: String)
    case moveDown(id: String)
    case createFolder(parentID: String, title: String)
}

struct ManualEditOptions: Equatable, Sendable {
    var delete = false
    var moveUp = false
    var moveDown = false
    var createFolder = false
}

extension BrowserSnapshot {
    /// Edits that can be offered for `node` of the Safari snapshot inside the managed folder of `scope`.
    func manualEditOptions(for node: BookmarkNode, scope: ManagedScope) -> ManualEditOptions {
        guard let root = nodes.first(where: { $0.externalID == scope.safariRoot && $0.url == nil }) else { return ManualEditOptions() }
        if node.id == root.id { return ManualEditOptions(createFolder: true) }
        let parents = Dictionary(uniqueKeysWithValues: nodes.map { ($0.id, $0.parentID) })
        var ancestor = node.parentID
        while let id = ancestor, id != root.id { ancestor = parents[id] ?? nil }
        guard ancestor == root.id else { return ManualEditOptions() }
        let siblings = nodes.count { $0.parentID == node.parentID }
        return ManualEditOptions(delete: !containsExcludedItems(node, scope: scope), moveUp: node.position > 0,
                                 moveDown: node.position < siblings - 1, createFolder: node.url == nil)
    }

    /// Whether `node` is a synced folder that holds items excluded from sync. The planner holds the deletion of the
    /// counterpart of such a folder, so deleting it on one side leaves the sync on hold.
    fileprivate func containsExcludedItems(_ node: BookmarkNode, scope: ManagedScope) -> Bool {
        guard node.url == nil, let rules = scope.ignore?.rules, !rules.isEmpty,
              let root = nodes.first(where: { $0.externalID == scope.safariRoot }) else { return false }
        let tree = Dictionary(uniqueKeysWithValues: ChromePlanner.descendants(root, in: self).map {
            ($0.id, SyncValue(title: $0.title, url: $0.url, parent: $0.parentID!, position: $0.position))
        })
        let matched = SyncIgnoreMatcher(rules).matches(in: tree, root: root.id)
        func lineage(of id: UUID) -> UnfoldFirstSequence<UUID> { sequence(first: id) { tree[$0]?.parent } }
        // A folder that is excluded itself, or through an ancestor, is not synced, so its deletion holds nothing.
        guard matched.isDisjoint(with: lineage(of: node.id)) else { return false }
        return matched.contains { lineage(of: $0).contains(node.id) }
    }

    fileprivate func manualOperation(for edit: ManualEdit, scope: ManagedScope) throws -> (SafariWriteOperation, SyncLogPhase) {
        func node(_ id: String) throws -> BookmarkNode {
            guard let node = nodes.first(where: { $0.externalID == id }) else { throw SafariWriteError.outsideScope }
            return node
        }
        func move(_ id: String, by offset: Int) throws -> (SafariWriteOperation, SyncLogPhase) {
            let item = try node(id)
            guard let parent = nodes.first(where: { $0.id == item.parentID }) else { throw SafariWriteError.outsideScope }
            return (.move(id: id, parentID: parent.externalID, position: item.position + offset), .move)
        }
        switch edit {
        case .delete(let id):
            guard !containsExcludedItems(try node(id), scope: scope) else {
                throw ApplyError.stopped(String(localized: "This folder contains items excluded from sync, so it cannot be deleted here."))
            }
            return (.delete(id: id), .delete)
        case .moveUp(let id): return try move(id, by: -1)
        case .moveDown(let id): return try move(id, by: 1)
        case .createFolder(let parentID, let title):
            let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty else { throw ApplyError.stopped(String(localized: "Enter a folder name.")) }
            let parent = try node(parentID)
            return (.create(id: UUID(), parentID: parentID, position: nodes.count { $0.parentID == parent.id },
                            title: title, url: nil), .create)
        }
    }
}

extension SyncCoordinator {
    /// Applies one edit to Safari only. The sync baseline is left untouched so the next sync plans the change for Chrome.
    func editSafari(_ edit: ManualEdit, observed: BrowserSnapshot, scope: ManagedScope) throws -> Observation {
        guard let safariTarget else { throw ApplyError.stopped(SyncLogReason.writebackDisabled.label, reason: .writebackDisabled) }
        try store.prepareApplyStorage()
        guard try store.activeRun() == nil else {
            throw ApplyError.stopped(String(localized: "Complete or cancel the active plan."), reason: .activePlan)
        }
        try store.checkUnresolvedCreates()
        let writer = SafariWriter(url: safariTarget.url)
        let snapshot = try writer.read()
        guard snapshot.tree.warnings.isEmpty, snapshot.tree.nodes == observed.externalNodes else { throw SafariWriteError.staleSnapshot }
        let (operation, phase) = try observed.manualOperation(for: edit, scope: scope)
        let plan = try SafariWriter.plan([operation], in: scope.safariRoot, from: snapshot)
        guard plan.tree.warnings.isEmpty else { throw AcquisitionError.incomplete }
        try FileManager.default.createDirectory(at: safariTarget.backupDirectory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        _ = try writer.apply(plan, backupIn: safariTarget.backupDirectory, isSafariRunning: safariTarget.isSafariRunning)
        let written = try writer.read().tree
        guard written.nodes == plan.tree.nodes, written.warnings.isEmpty else {
            throw ApplyError.stopped(String(localized: "The latest Safari read does not match the edit. Check the Safari bookmarks and the backup."),
                                     reason: .resultMismatch(.safari))
        }
        // The user confirmed this change, so a large folder deletion is not held for acquisition review.
        let observation = try store.accept(written, for: observed.key, confirmedChange: true)
        events.record(.manualEdit(.safari, phase))
        return observation
    }
}
