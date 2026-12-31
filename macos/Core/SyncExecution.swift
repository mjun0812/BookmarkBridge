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
    static let initialApproval = Self(.waitingForApproval, String(localized: "Review the changes on the Sync page and start the first sync."),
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
    func requiresSyncReview(for scope: SyncScope) throws -> Bool {
        try database.read { db in
            try String.fetchOne(db, sql: "SELECT scope FROM sync_review_required WHERE scope = ?",
                               arguments: [scope.id.uuidString]) != nil
        }
    }

    /// The Chrome root of each kind that the scope's last verified sync used, read from the fixed root items of its baseline.
    /// Nil before the first sync completes.
    func syncedChromeRoots(for scope: SyncScope) throws -> [SyncRoot: String]? {
        try syncBaseline(for: scope).map { baseline in
            Dictionary(uniqueKeysWithValues: SyncRoot.allCases.compactMap { root in
                baseline.first { $0.id == root.id }?.chromeID.map { (root, $0) }
            })
        }
    }

    func lastSyncedAt(for scope: SyncScope) throws -> Date? {
        try database.read { db in
            try Date.fetchOne(db, sql: "SELECT completedAt FROM sync_completions WHERE scope = ?", arguments: [scope.id.uuidString])
        }
    }

    func syncBaseline(for scope: SyncScope) throws -> [SyncItem]? {
        try database.read { db in
            try Data.fetchOne(db, sql: "SELECT payload FROM sync_baselines WHERE scope = ?", arguments: [scope.id.uuidString])
                .map { try JSONDecoder().decode([SyncItem].self, from: $0) }
        }
    }

    func writeSyncBaseline(_ baseline: [SyncItem], scope: SyncScope, in db: Database) throws {
        try db.execute(sql: "INSERT OR REPLACE INTO sync_baselines VALUES (?, ?)",
                       arguments: [scope.id.uuidString, try JSONEncoder().encode(baseline)])
    }

    func writeApplyLinks(_ links: [ApplyLink], scope: SyncScope, in db: Database) throws {
        try db.execute(sql: "INSERT OR REPLACE INTO apply_links VALUES (?, ?)",
                       arguments: [scope.id.uuidString, try JSONEncoder().encode(links)])
    }
}

extension SyncCoordinator {
    func updateIgnoreRules(_ rules: [SyncIgnoreRule], for scope: SyncScope) throws -> SyncScope {
        guard var current = try store.savedScope(), current.id == scope.id, current.ignore == scope.ignore else {
            throw ApplyError.stopped(String(localized: "Sync settings or exclusion rules changed. Check the current settings."))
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
        return try SyncPlanner.plan(scope: scope, safari: safari, chrome: chrome,
                                    baseline: store.syncBaseline(for: scope), links: store.applyLinks(scope), choices: choices)
    }

    func previewRestore(backupID: UUID, origin: BackupOrigin, source: BrowserSource,
                        safari: BrowserSnapshot, chrome: BrowserSnapshot, installationID: UUID) throws -> ApplyPlan {
        try store.prepareApplyStorage()
        guard try store.activeRun() == nil else {
            throw ApplyError.stopped(String(localized: "Complete or cancel the active plan."), reason: .activePlan)
        }
        let scope = try syncScope(safari: safari, chrome: chrome, installationID: installationID)
        let loaded = try store.loadBackup(backupID, origin: origin)
        let target = source == .safari ? loaded.safari : loaded.chrome
        return try SyncPlanner.planRestore(scope: scope, safari: safari, chrome: chrome, target: target,
                                           links: store.applyLinks(scope))
    }

    func recoveryIDChanges(in plan: ApplyPlan) throws -> [RecoveryIDChange]? {
        guard let baseline = try store.syncBaseline(for: plan.scope) else { return nil }
        return try [plan.safari, plan.chrome].flatMap { snapshot in
            let browser = snapshot.key.source
            let roots = try SyncRoot.nodes(in: snapshot)
            let excluded = Set((plan.sync?.items ?? []).filter { $0.excluded == true }.compactMap { $0.externalID(in: browser) })
            let current = SyncRoot.allCases.flatMap { ChromePlanner.descendants(roots[$0]!, in: snapshot) }
                .filter { !excluded.contains($0.externalID) }
            let observed = Set(current.map(\.externalID))
            let prior = baseline.filter {
                !SyncRoot.itemIDs.contains($0.id) && $0.excluded != true && $0.externalID(in: browser).map(excluded.contains) != true
            }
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
            throw ApplyError.stopped(String(localized: "The item creation awaiting review changed. Check History again."))
        }
        run.links = batch.links(in: run)
        run.status = "reviewed"
        run.createReview = CreateReview(recordedAt: Date(), finding: finding)
        run.notice = .closedForReview
        try store.saveRun(run)
        events.record(.reviewClosed, planID: run.id)
        syncLog.notice("Sync closed after reviewing uncertain Chrome create")
    }

    func approveSync(_ plan: ApplyPlan, largeApproved: Bool, deletesApproved: Bool, confirming drops: [AcquisitionDrop] = []) throws {
        guard let batch = plan.sync, let preview = batch.preview, plan.held.isEmpty, !preview.hasUnresolvedConflicts else {
            throw ApplyError.stopped(String(localized: "Resolve pending item matches and conflicts."), reason: .bookmarkMismatch)
        }
        guard !batch.deletes || deletesApproved else { throw ApplyError.stopped(String(localized: "Confirm the deletions."), reason: .deleteApproval) }
        guard batch.safariEdits.isEmpty || safariTarget != nil else {
            throw ApplyError.stopped(String(localized: "Writing to Safari is disabled. Make the Safari changes manually and refresh bookmarks."), reason: .writebackDisabled)
        }
        try approveApply(plan, largeApproved: largeApproved, confirming: drops)
    }

    /// `editResult` is true when `tree` is the result of a Chrome edit's command, which is then kept like a confirmed change.
    func ingestForSync(_ tree: ParsedTree, for key: SourceKey, installationID: UUID? = nil,
                       receipt: ApplyReceipt? = nil, attempt: ApplyAttempt? = nil, editResult: Bool = false) throws -> Observation {
        guard tree.warnings.isEmpty else { throw AcquisitionError.incomplete }
        try store.prepareApplyStorage()
        let previous = try store.observation(for: key)?.current
        var confirmed = editResult || previous?.externalNodes == tree.nodes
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
        // A new Chrome profile may hold no bookmarks yet; its recorded roots show the read itself succeeded.
        let emptyChromeWithRoots = key.source == .chrome && !tree.syncRoots.isEmpty
            && previous?.nodes.contains(where: { $0.url != nil }) != true
        // Signing out of Chrome removes the account roots sync used and may leave only empty folders saved on this device.
        // Such a read still goes on to the person's confirmation of the missing folders instead of being refused as empty.
        let incomingIDs = Set(tree.nodes.map(\.externalID))
        let lostSyncedChromeRoot = key.source == .chrome && !tree.syncRoots.isEmpty
            && previous.flatMap({ try? SyncRoot.nodes(in: $0) })?.values.contains { !incomingIDs.contains($0.externalID) } == true
        guard confirmed || emptyChromeWithRoots || lostSyncedChromeRoot || tree.nodes.contains(where: { $0.url != nil }) else {
            throw AcquisitionError.empty
        }
        return try store.accept(tree, for: key, confirmedChange: confirmed)
    }

    func poll(safari: BrowserSnapshot, chrome: BrowserSnapshot, installationID: UUID, receipt: ApplyReceipt?,
              executionProtocol: Int?, attempt: ApplyAttempt?) throws -> (ChromeCommand?, SyncPollStatus) {
        try store.prepareApplyStorage()
        guard !paused else { return (nil, .paused) }
        let result = try pollSync(safari: safari, chrome: chrome, installationID: installationID,
                                  receipt: receipt, attempt: attempt, executionProtocol: executionProtocol)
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
        let scope: SyncScope
        do { scope = try syncScope(safari: safari, chrome: chrome, installationID: installationID) }
        catch let error as ApplyError {
            return (nil, .init(.waitingForApproval, error.localizedDescription, logEvent: .held(error.logReason)))
        }
        guard executionProtocol == 3 else {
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
            return (nil, .init(.waitingForApproval, String(localized: "The plan was closed for review. Review the contents on the Sync page and choose Approve and Sync."),
                               logEvent: .held(.reviewClosed)))
        }
        guard let baseline = try store.syncBaseline(for: scope) else {
            return (nil, .initialApproval)
        }
        if scope.ignore?.needsApproval == true {
            return (nil, .init(.waitingForApproval, String(localized: "Exclusion rules changed. Review the contents on the Sync page and choose Approve and Sync."),
                               logEvent: .held(.rulesChanged)))
        }
        let run = try SyncPlanner.plan(scope: scope, safari: safari, chrome: chrome, baseline: baseline,
                                       links: store.applyLinks(scope))
        let batch = run.sync!
        let unresolved = batch.preview!.conflicts.count { $0.choice == nil }
        if !run.held.isEmpty || unresolved > 0 {
            return (nil, .init(.waitingForApproval, String(localized: "Sync is on hold. Review the conflicts and item matches on the Sync page."),
                               logEvent: .conflict(unresolved: unresolved, held: run.held.count)))
        }
        if batch.deletes || run.requiresLargeApproval {
            return (nil, .init(.waitingForApproval, String(localized: "Sync is on hold. Approve the deletions or large changes on the Sync page."),
                               logEvent: .held(batch.deletes ? .deleteApproval : .largeApproval)))
        }
        if !batch.safariEdits.isEmpty && safariTarget == nil {
            return (nil, .init(.review, String(localized: "Writing to Safari is disabled. Check the Sync page for changes to make manually."),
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
            let preview = batch.preview!
            let message = if !preview.unmatched.isEmpty {
                String(localized: "The synced bookmarks in both browsers match. Items that could not be matched: \(preview.unmatched.count). Check them on the Sync page.")
            } else if preview.excluded.isEmpty {
                String(localized: "The bookmarks in both browsers match.")
            } else {
                String(localized: "The bookmarks in both browsers match after exclusions.")
            }
            return (nil, .init(.upToDate, message))
        }
        try store.saveRun(run, backup: true)
        events.record(.automaticPlan(safari: batch.safariEdits.count, chrome: batch.chromeEdits.count), planID: run.id)
        syncLog.notice("Automatic sync prepared safari=\(batch.safariEdits.count) chrome=\(batch.chromeEdits.count)")
        return try pollSync(safari: safari, chrome: chrome, installationID: installationID, receipt: receipt,
                            attempt: attempt, executionProtocol: executionProtocol)
    }

    /// The enabled scope for this connection, once both browsers have roots it can sync.
    private func syncScope(safari: BrowserSnapshot, chrome: BrowserSnapshot, installationID: UUID) throws -> SyncScope {
        guard let scope = try store.savedScope(), scope.installationID == installationID,
              safari.key == scope.safariKey, chrome.key == scope.chromeKey else {
            throw ApplyError.stopped(String(localized: "The first sync for these browsers is not ready yet. Check the Sync page."), reason: .scopeApproval)
        }
        _ = try SyncRoot.nodes(in: safari)
        let chromeRoots = try SyncRoot.nodes(in: chrome).mapValues(\.externalID)
        if let synced = try store.syncedChromeRoots(for: scope), synced != chromeRoots {
            throw ApplyError.stopped(SyncLogReason.chromeRootsChanged.label, reason: .chromeRootsChanged)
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
            throw ApplyError.stopped(String(localized: "Safari changed after the plan was created. Check History."), reason: .safariChanged)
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
                    throw ApplyError.stopped(String(localized: "The latest Chrome read does not match the plan. Check History."), reason: .resultMismatch(.chrome))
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
            throw ApplyError.stopped(String(localized: "Chrome changed after the plan was created. Cancel the approved sync on the Sync page to review new contents."), reason: .chromeChanged)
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
                let plan = try SafariWriter.plan(batch.safariOperations(), in: Set(batch.rootIDs(in: .safari)), from: snapshot)
                guard plan.tree.warnings.isEmpty else { throw AcquisitionError.incomplete }
                var projected = batch
                for edit in batch.safariEdits where edit.kind == .added {
                    projected.setExternalID(edit.id.uuidString, for: edit.item, browser: .safari)
                }
                try projected.verify(plan.tree.nodes, browser: .safari)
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
                    throw ApplyError.stopped(String(localized: "The latest Safari read does not match the plan. Check History and the backup."), reason: .resultMismatch(.safari))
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
        let command = batch.chromeCommand(installationID: run.scope.installationID)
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
        try batch.verify(run.safari.externalNodes, browser: .safari)
        try batch.verify(run.chrome.externalNodes, browser: .chrome)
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

    /// Verified pairs for the next plan. The fixed root items are left out: a plan without a baseline would read a root link
    /// as an ordinary item and give the browser roots a new ID.
    func links(in run: ApplyPlan) -> [ApplyLink] {
        let safari = Dictionary(uniqueKeysWithValues: run.safari.nodes.map { ($0.externalID, $0) })
        let chrome = Dictionary(uniqueKeysWithValues: run.chrome.nodes.map { ($0.externalID, $0) })
        return items.compactMap { item in
            guard !SyncRoot.itemIDs.contains(item.id), let safariID = item.safariID, let chromeID = item.chromeID,
                  let source = safari[safariID], let target = chrome[chromeID] else { return nil }
            return ApplyLink(sourceID: safariID, targetID: chromeID, source: source, target: target)
        }
    }

    /// External IDs of the roots taking part in the sync, bookmarks bar first. A root pair excluded by a rule is left out.
    func rootIDs(in browser: BrowserSource) -> [String] {
        SyncRoot.allCases.compactMap { root in desired.first { $0.id == root.id }?.externalID(in: browser) }
    }

    func verify(_ nodes: [ExternalNode], browser: BrowserSource) throws {
        let roots = rootIDs(in: browser)
        let byID = Dictionary(uniqueKeysWithValues: nodes.map { ($0.externalID, $0) })
        guard roots.allSatisfy({ byID[$0].map { $0.url == nil && $0.unmodifiable != true } == true }) else {
            throw ApplyError.stopped(String(localized: "A synced root folder is missing or cannot be changed."), reason: .folderUnavailable)
        }
        let ids = Dictionary(uniqueKeysWithValues: items.compactMap { item in item.externalID(in: browser).map { (item.id, $0) } })
        let groups = Dictionary(grouping: nodes, by: \.parentID)
        var stack = roots.flatMap { groups[$0] ?? [] }
        var actual: [String: ExternalNode] = [:]
        while let node = stack.popLast() {
            actual[node.externalID] = node
            stack.append(contentsOf: groups[node.externalID] ?? [])
        }
        let skipped = Set(items.filter { $0.excluded == true || $0.unmatched == true }.compactMap { $0.externalID(in: browser) })
        actual = actual.filter { !skipped.contains($0.key) }
        let positions = Dictionary(grouping: actual.values, by: \.parentID).values.flatMap { siblings in
            siblings.sorted { $0.position < $1.position }.enumerated().map { ($0.element.externalID, $0.offset) }
        }
        let activePositions = Dictionary(uniqueKeysWithValues: positions)
        let expected = desired.filter { !SyncRoot.itemIDs.contains($0.id) }
        guard actual.count == expected.count, expected.allSatisfy({ item in
            guard let id = ids[item.id], let node = actual[id] else { return false }
            let value = item.value
            return node.parentID == ids[value.parent] && node.title == value.title
                && node.url == value.url && activePositions[id] == value.position
        }) else { throw ApplyError.stopped(String(localized: "The synced bookmarks in \(browser.label) do not match the planned result."), reason: .resultMismatch(browser)) }
    }

    func safariOperations() -> [SafariWriteOperation] {
        var ids = Dictionary(uniqueKeysWithValues: items.compactMap { item in item.safariID.map { (item.id, $0) } })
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

    func chromeCommand(installationID: UUID) -> ChromeCommand {
        let edit = chromeEdits[chromeIndex]
        let ids = Dictionary(uniqueKeysWithValues: items.compactMap { item in item.chromeID.map { (item.id, $0) } })
        func parent(_ id: UUID) -> String { ids[id]! }
        let value = edit.after ?? edit.before!
        let marker = "BookmarkBridge pending \(edit.id.uuidString)"
        let phase: String
        switch edit.kind {
        case .added: phase = staged ? "finalize" : "create"
        case .updated: phase = "update"
        case .moved, .reordered: phase = "move"
        case .deleted: phase = "delete"
        }
        return ChromeCommand(operationID: edit.id, phase: phase, installationID: installationID,
                             rootIDs: rootIDs(in: .chrome), parentID: parent(value.parent),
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

/// A change the person makes to one browser on the Bookmarks page. IDs are the browser's own.
enum BookmarkEdit: Equatable, Sendable {
    /// Deletes the item, and a folder with everything in it.
    case delete(id: String)
    /// `position` counts the destination's children without the moved item, as `SafariWriteOperation.move` and the
    /// extension's move command do.
    case move(id: String, parentID: String, position: Int)
    /// Adds an empty folder after the last child of `parentID`. The title is used without its surrounding spaces.
    case createFolder(parentID: String, title: String)

    var logPhase: SyncLogPhase {
        switch self {
        case .delete: .delete
        case .move: .move
        case .createFolder: .create
        }
    }
}

/// What the Bookmarks page can change in one read: the items it can delete or move, and the folders that can take new
/// folders and moved items.
struct EditableNodes: Sendable {
    let items: Set<UUID>
    let folders: Set<UUID>
}

extension BrowserSnapshot {
    /// Whether `node` can be deleted or moved: it lies below a root that sync uses, and the browser lets it change.
    func canEdit(_ node: BookmarkNode) -> Bool { editableIDs().items.contains(node.id) }

    /// Whether a new folder or a moved item can go into `folder`: a root that sync uses, or a folder that can be edited.
    func canHold(_ folder: BookmarkNode) -> Bool { editableIDs().folders.contains(folder.id) }

    /// The items `canEdit` accepts and the folders `canHold` accepts, found in one pass, for a page that asks about every row.
    func editableIDs() -> EditableNodes {
        guard let roots = try? SyncRoot.nodes(in: self) else { return EditableNodes(items: [], folders: []) }
        let children = Dictionary(grouping: nodes, by: \.parentID)
        var items: Set<UUID> = [], folders = Set(roots.values.map(\.id))
        var stack = roots.values.flatMap { children[$0.id] ?? [] }
        while let node = stack.popLast() {
            guard node.unmodifiable != true else { continue }
            items.insert(node.id)
            if node.url == nil { folders.insert(node.id) }
            stack += children[node.id] ?? []
        }
        return EditableNodes(items: items, folders: folders)
    }

    /// Why the Bookmarks page would not offer `edit`, or nil when it would.
    fileprivate func refusal(of edit: BookmarkEdit) -> EditRefusal? {
        let editable = editableIDs(), items = editable.items, folders = editable.folders
        func node(_ id: String) -> BookmarkNode? { nodes.first { $0.externalID == id } }
        switch edit {
        case .delete(let id):
            return node(id).map { items.contains($0.id) } == true ? nil : .outsideFolders
        case let .move(id, parentID, position):
            guard let item = node(id), items.contains(item.id), let parent = node(parentID), folders.contains(parent.id) else {
                return .outsideFolders
            }
            let intoItself = parent.id == item.id || ChromePlanner.descendants(item, in: self).contains { $0.id == parent.id }
            let remaining = childCount(of: parent) - (parent.id == item.parentID ? 1 : 0)
            return !intoItself && (0...remaining).contains(position) ? nil : .invalidPlace
        case let .createFolder(parentID, title):
            guard !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return .noName }
            return node(parentID).map { folders.contains($0.id) } == true ? nil : .outsideFolders
        }
    }

    fileprivate func childCount(of folder: BookmarkNode) -> Int { nodes.count { $0.parentID == folder.id } }

    /// The single Safari write that makes `edit`, checked the way the Bookmarks page offers it.
    fileprivate func safariOperation(for edit: BookmarkEdit) throws -> SafariWriteOperation {
        switch refusal(of: edit) {
        case .outsideFolders: throw SafariWriteError.outsideScope
        case .invalidPlace: throw SafariWriteError.invalidOperation
        case .noName: throw EditRefusal.noName
        case nil: break
        }
        switch edit {
        case .delete(let id): return .delete(id: id)
        case let .move(id, parentID, position): return .move(id: id, parentID: parentID, position: position)
        case let .createFolder(parentID, title):
            let parent = nodes.first { $0.externalID == parentID }!
            return .create(id: UUID(), parentID: parentID, position: childCount(of: parent),
                           title: title.trimmingCharacters(in: .whitespacesAndNewlines), url: nil)
        }
    }
}

/// Why an edit the Bookmarks page would not offer is refused.
private enum EditRefusal: LocalizedError {
    case outsideFolders, invalidPlace, noName

    var errorDescription: String? {
        switch self {
        case .outsideFolders: String(localized: "Only items in the folders that sync can be changed.")
        case .invalidPlace: String(localized: "The item can’t be moved there.")
        case .noName: String(localized: "Enter a folder name.")
        }
    }
}

extension SyncCoordinator {
    /// Writes one edit to Safari now and returns the read that checked it. Safari must be closed, and the file must still
    /// hold `observed`. The sync baseline and the item pairs are left alone, so the next sync treats the edit as a Safari change.
    func editSafari(_ edit: BookmarkEdit, observed: BrowserSnapshot) throws -> Observation {
        guard let safariTarget else { throw ApplyError.stopped(SyncLogReason.writebackDisabled.label, reason: .writebackDisabled) }
        try store.prepareApplyStorage()
        guard try store.activeRun() == nil else {
            throw ApplyError.stopped(String(localized: "Bookmarks can’t be changed until the approved sync finishes or you cancel it on the Sync page."),
                                     reason: .activePlan)
        }
        let writer = SafariWriter(url: safariTarget.url)
        let snapshot = try writer.read()
        guard snapshot.tree.warnings.isEmpty, snapshot.tree.nodes == observed.externalNodes else { throw SafariWriteError.staleSnapshot }
        let operation = try observed.safariOperation(for: edit)
        let roots = try SyncRoot.nodes(in: observed)
        let plan = try SafariWriter.plan([operation], in: Set(roots.values.map(\.externalID)), from: snapshot)
        guard plan.tree.warnings.isEmpty else { throw AcquisitionError.incomplete }
        try FileManager.default.createDirectory(at: safariTarget.backupDirectory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        _ = try writer.apply(plan, backupIn: safariTarget.backupDirectory, isSafariRunning: safariTarget.isSafariRunning)
        let written = try writer.read().tree
        guard written.nodes == plan.tree.nodes, written.warnings.isEmpty else {
            throw ApplyError.stopped(String(localized: "The latest Safari read does not match the change. Check the Safari bookmarks and the backup."),
                                     reason: .resultMismatch(.safari))
        }
        // The person chose this change, so deleting a large folder is not held as a read to confirm.
        let observation = try store.accept(written, for: observed.key, confirmedChange: true)
        events.record(.edited(.safari, edit.logPhase))
        return observation
    }
}

/// How a Chrome edit stands after an extension check.
enum ChromeEditStep: Sendable {
    /// The command to return to the extension with this check.
    case send(ChromeCommand)
    case finished
    /// `sent` tells whether any command of the edit reached the extension, so Chrome may have changed in part.
    case failed(SyncLogReason, sent: Bool)
}

/// A change to Chrome made on the Bookmarks page. The extension carries it out one command at a time at its checks, the way
/// it carries out an approved sync, and each result is checked against the tree the next check reports. Kept in memory only.
struct ChromeEdit: Sendable {
    let edit: BookmarkEdit
    let installationID: UUID
    /// The title of the item already deleted from Safari, when this edit finishes a deletion from both browsers.
    var safariDeletion: String? = nil

    /// One command's worth of the edit. The extension deletes only empty folders and creates only under a temporary title,
    /// so a folder is deleted item by item and named after it is created.
    private enum Step: Sendable {
        case delete(id: String)
        case move(id: String, parentID: String, position: Int)
        case create(parentID: String, title: String)
        case finalize(id: String, operationID: UUID, title: String)
    }

    private let rootIDs: [String]
    private var steps: [Step]
    /// Chrome's tree before the command in `pending`, or before the first command until one is sent.
    private var before: [ExternalNode]
    private var pending: ChromeCommand?
    private(set) var sentCommand = false
    /// When the edit was accepted or the extension last moved it on.
    private var heardAt: Date

    /// Checks the edit against `snapshot`, the Chrome read the person changed. `date` starts the wait for the extension.
    init(_ edit: BookmarkEdit, in snapshot: BrowserSnapshot, installationID: UUID, at date: Date = Date()) throws {
        if let refusal = snapshot.refusal(of: edit) { throw refusal }
        self.edit = edit
        self.installationID = installationID
        let roots = try SyncRoot.nodes(in: snapshot)
        rootIDs = SyncRoot.allCases.map { roots[$0]!.externalID }
        before = snapshot.externalNodes
        heardAt = date
        switch edit {
        case .delete(let id):
            let children = Dictionary(grouping: snapshot.nodes, by: \.parentID)
            func contentsFirst(_ node: BookmarkNode) -> [String] {
                (children[node.id] ?? []).sorted { $0.position < $1.position }.flatMap(contentsFirst) + [node.externalID]
            }
            steps = contentsFirst(snapshot.nodes.first { $0.externalID == id }!).map { .delete(id: $0) }
        case let .move(id, parentID, position):
            steps = [.move(id: id, parentID: parentID, position: position)]
        case let .createFolder(parentID, title):
            steps = [.create(parentID: parentID, title: title.trimmingCharacters(in: .whitespacesAndNewlines))]
        }
    }

    /// Whether the extension has not checked for five minutes since the edit was accepted or last moved on, whatever
    /// state the Chrome read is in.
    func hasGoneSilent(at date: Date) -> Bool { date.timeIntervalSince(heardAt) > 300 }

    /// Whether `nodes` is the result of the command waiting for its result, so a read without bookmarks is not refused.
    func isResult(of nodes: [ExternalNode]) -> Bool {
        pending.map { ChromeSyncExecution.matches(nodes, command: $0, before: before) != nil } ?? false
    }

    /// Moves on with the tree, receipt, and attempt of one extension check made at `date`. Each command has its own
    /// operation ID, except that a folder's name is set under the ID of its creation, so no two commands share an ID and phase.
    mutating func advance(_ nodes: [ExternalNode], receipt: ApplyReceipt?, attempt: ApplyAttempt?, at date: Date = Date()) -> ChromeEditStep {
        heardAt = date
        guard let command = pending else {
            guard nodes == before else { return .failed(.chromeChanged, sent: false) }
            return sendNext()
        }
        if let created = ChromeSyncExecution.matches(nodes, command: command, before: before) {
            before = nodes
            pending = nil
            if case .create(_, let title) = steps.removeFirst() {
                steps.insert(.finalize(id: created, operationID: command.operationID, title: title), at: 0)
            }
            return steps.isEmpty ? .finished : sendNext()
        }
        guard nodes == before else { return .failed(.chromeChanged, sent: true) }
        // The extension keeps sending the last result until a newer command replaces it, so only this command's counts.
        if let receipt, receipt.operationID == command.operationID, receipt.phase == command.phase {
            return .failed(receipt.error == nil ? .resultMismatch(.chrome) : .chromeRejected, sent: true)
        }
        // A create that arrived without a result may have run, and sending it again could make the folder twice.
        if command.phase == "create", let attempt, attempt.operationID == command.operationID, attempt.phase == command.phase {
            return .failed(.uncertainCreate, sent: true)
        }
        // The extension checks each command's preconditions, so a delete or move sent again never runs twice.
        return .send(command)
    }

    private mutating func sendNext() -> ChromeEditStep {
        let command = command(for: steps[0])
        pending = command
        sentCommand = true
        return .send(command)
    }

    private func command(for step: Step) -> ChromeCommand {
        let byID = Dictionary(uniqueKeysWithValues: before.map { ($0.externalID, $0) })
        func structural(_ phase: String, operationID: UUID = UUID(), _ id: String, parentID: String? = nil,
                        title: String? = nil, index: Int? = nil) -> ChromeCommand {
            let node = byID[id]!
            return ChromeCommand(operationID: operationID, phase: phase, installationID: installationID, rootIDs: rootIDs,
                                 parentID: parentID ?? node.parentID!, nodeID: id, title: title ?? node.title, url: node.url,
                                 expectedTitle: node.title, expectedURL: node.url, index: index ?? node.position,
                                 expectedParentID: node.parentID, expectedIndex: node.position)
        }
        switch step {
        case .delete(let id):
            return structural("delete", id)
        case let .move(id, parentID, position):
            return structural("move", id, parentID: parentID, index: position)
        case let .finalize(id, operationID, title):
            return structural("finalize", operationID: operationID, id, title: title)
        case let .create(parentID, _):
            let operationID = UUID()
            return ChromeCommand(operationID: operationID, phase: "create", installationID: installationID, rootIDs: rootIDs,
                                 parentID: parentID, nodeID: nil, title: "BookmarkBridge pending \(operationID.uuidString)", url: nil,
                                 expectedTitle: nil, expectedURL: nil, index: before.count { $0.parentID == parentID })
        }
    }
}
