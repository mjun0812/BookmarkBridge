import AppKit
import Foundation
import SwiftUI
import ServiceManagement
import OSLog

struct SourceViewState {
    enum Phase { case waiting, saved, loading, fresh, failed }
    var phase: Phase = .waiting
    var observation: Observation?
    var error: String?
    var pendingDrop: (drop: AcquisitionDrop, installationID: UUID?)?
    var needsFullDiskAccess = false
    var canPreview: Bool { phase == .fresh }
    /// The read state in a few words: the item count and time of the latest read, or why there is none.
    var summary: String {
        if phase == .failed { return pendingDrop == nil ? String(localized: "Can’t read") : String(localized: "Waiting for confirmation") }
        guard let snapshot = observation?.current else {
            return phase == .loading ? String(localized: "Reading") : String(localized: "Not read yet")
        }
        return String(localized: "\(snapshot.nodes.count) items · \(snapshot.observedAt.shortDisplay)")
    }

    mutating func fail(_ error: Error, installationID: UUID? = nil) {
        phase = .failed
        self.error = error.localizedDescription
        pendingDrop = (error as? AcquisitionDrop).map { ($0, installationID) }
        needsFullDiskAccess = error as? AcquisitionError == .permissionDenied
    }
}

extension Date {
    /// The time alone for today, otherwise the date and time.
    var shortDisplay: String {
        Calendar.current.isDateInToday(self) ? formatted(date: .omitted, time: .shortened) : formatted(date: .abbreviated, time: .shortened)
    }
}

enum WindowPage: CaseIterable, Hashable {
    case sync, bookmarks, history, settings
}

/// Something the person should look at or act on. The model lists these in the order the menu bar picks its first line from.
enum SyncAttention: Equatable {
    case startupFailed(reason: String)
    case safariAccess
    case safariUnreadable(reason: String)
    case checkExtension(reason: String)
    case acquisitionReview(BrowserSource, removed: Int, synced: Int?, folders: [String])
    case uncertainCreate
    case syncStopped(reason: String)
    case quitSafari
    case foldersUnavailable(reason: String)
    case conflicts(Int)
    case heldChanges
    /// The count is nil when only the latest sync check reported the deletions and no sync preview holds them.
    case deletions(Int?)
    case firstSync
    case reviewChanges
    case unmatched(Int)

    /// Unmatched items are set aside while the rest keeps syncing, so they never mark the menu bar.
    var needsAction: Bool {
        if case .unmatched = self { return false }
        return true
    }

    var title: String {
        switch self {
        case .startupFailed: String(localized: "BookmarkBridge could not start")
        case .safariAccess: String(localized: "Allow access to Safari")
        case .safariUnreadable: String(localized: "Can’t read Safari")
        case .checkExtension: String(localized: "Check the Chrome extension")
        case .acquisitionReview(let browser, _, _, _): String(localized: "Many bookmarks disappeared from \(browser.label)")
        case .uncertainCreate: String(localized: "Check the item created in Chrome")
        case .syncStopped: String(localized: "Sync stopped. Review the details.")
        case .quitSafari: String(localized: "Quit Safari to continue syncing")
        case .foldersUnavailable: String(localized: "Check your bookmark folders")
        case .conflicts(let count): String(localized: "Conflicts need your choice: \(count)")
        case .heldChanges: String(localized: "Some changes need fixing before sync")
        case .deletions(let count?): String(localized: "Deletions need your review: \(count)")
        case .deletions(nil): String(localized: "Deletions need your review")
        case .firstSync: String(localized: "Review the first sync")
        case .reviewChanges: String(localized: "Review changes before syncing")
        case .unmatched(let count): String(localized: "Items that can’t be matched: \(count)")
        }
    }

    var detail: String? {
        switch self {
        case .startupFailed(let reason), .safariUnreadable(let reason), .checkExtension(let reason),
             .syncStopped(let reason), .foldersUnavailable(let reason):
            reason
        case .safariAccess: String(localized: "BookmarkBridge needs Full Disk Access to read Safari bookmarks.")
        case .acquisitionReview(_, let removed, let synced, let folders):
            [String(localized: "Items missing since the last read: \(removed)."),
             folders.isEmpty ? nil : String(localized: "Top-level folders missing since the last read: \(folders.formatted(.list(type: .and)))."),
             synced.map { String(localized: "Missing items in the synced bookmarks: \($0).") } ?? String(localized: "Sync is not on for these bookmarks.")]
                .compactMap { $0 }.joined(separator: " ")
        case .uncertainCreate: nil
        case .quitSafari: String(localized: "After you quit Safari, sync continues at Chrome’s next check, within about 2 minutes.")
        case .conflicts, .heldChanges, .deletions, .firstSync, .reviewChanges:
            String(localized: "Review them in Sync Preview below.")
        case .unmatched:
            String(localized: "These items are not synced because they cannot be paired one-to-one with items in the other browser. Delete the duplicates or make both the title and the URL the same, then refresh bookmarks to pair them on the next sync. Changing both the title and the URL adds each item to the other browser, and keeping only one of them the same does not resolve it.")
        }
    }
}

/// A failure that stops sync itself, such as a synced item moved outside the synced folders, apart from a failed read.
struct SyncFailure: Equatable {
    let reason: SyncLogReason
    let message: String
}

@MainActor
final class PreviewModel: ObservableObject {
    @Published var safari = SourceViewState()
    @Published var chrome = SourceViewState()
    @Published var profileInput: String
    @Published private(set) var profile: String
    @Published var startupError: String?
    @Published var scope: SyncScope?
    @Published var applyPlan: ApplyPlan?
    @Published private(set) var recoveryIDChanges: [RecoveryIDChange]?
    @Published var applyHistory: [ApplyPlan] = []
    /// Why the person's last action failed. Success is not announced; the page itself shows the new state.
    @Published var actionError: String?
    @Published private(set) var syncFailure: SyncFailure?
    @Published var page = WindowPage.sync
    @Published private var pollStatus: SyncPollStatus?
    @Published private var scopeSyncedAt: Date?
    /// When a sync check last found both browsers already matching. Kept in memory only, beside the scope it was checked for.
    @Published private var matchConfirmed: (scope: UUID, date: Date)?
    /// A plan closed for review needs a newly approved preview before sync continues.
    @Published private var reviewRequired = false
    @Published var largeApproved = false
    @Published var deletesApproved = false
    @Published var busyApplying = false
    @Published private(set) var previewingSync = false
    @Published private(set) var paused: Bool
    @Published private(set) var loginStatus = SMAppService.mainApp.status
    @Published var loginError: String?
    /// The access guide window is open while this is true; closing the window sets it back to false.
    @Published var showsAccessGuide = false
    /// True once the Safari bookmarks file could be opened, regardless of whether the following read succeeded.
    @Published private(set) var accessGranted = false
    @Published private(set) var relaunchError: String?
    @Published private(set) var relaunching = false
    private var openedAccessGuideAutomatically = false
    private let log = Logger(subsystem: "com.mjun0812.BookmarkBridge", category: "monitor")
    private var monitorTask: Task<Void, Never>?
    private var wakeObserver: NSObjectProtocol?
    private var safariReadTask: Task<Observation, Error>?
    private var safariGeneration = UUID()
    private var sourceEpoch = UUID()
    private var lastChromeSuccess: Date?
    private var stopped = false
    @Published private(set) var installationID: UUID?
    private let applyCoordinator: SyncCoordinator?
    var syncEvents: SyncEventLog? { applyCoordinator?.events }
    private let coordinator: (any ObservationRepository)?
    private let defaults: UserDefaults
    private let safariURL: URL
    let safariWritebackEnabled: Bool
    private var chromeGeneration = UUID()
    private var server: IPCServer?
    let sample: Bool
    private var safariKey: SourceKey { SourceKey(source: .safari, profile: sample ? "sample" : "default") }
    private var chromeKey: SourceKey { SourceKey(source: .chrome, profile: sample ? "sample" : profile) }

    init(directory: URL = BridgePaths.directory, repository: (any ObservationRepository)? = nil, defaults: UserDefaults = .standard, safariURL: URL? = nil, sample: Bool = CommandLine.arguments.contains("--sample"),
         isSafariRunning: @escaping @Sendable (URL) -> Bool = { SafariWriter.isSafariRunningForLivePlist($0) }) {
        umask(0o077)
        self.sample = sample
        self.defaults = defaults
        safariWritebackEnabled = !sample
        let monitoringPaused = !sample && defaults.bool(forKey: "monitorPaused")
        paused = monitoringPaused
        self.safariURL = safariURL ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Safari/Bookmarks.plist")
        let selectedProfile = defaults.string(forKey: "chromeProfile") ?? "chrome-default"
        profile = selectedProfile
        profileInput = selectedProfile
        if let repository { coordinator = repository; applyCoordinator = nil }
        else {
            do {
                let target = safariWritebackEnabled ? SafariSyncTarget(url: self.safariURL,
                    backupDirectory: directory.appendingPathComponent("Safari Backups", isDirectory: true), isSafariRunning: isSafariRunning) : nil
                let actor = try SyncCoordinator(url: directory.appendingPathComponent("observations.sqlite"), paused: monitoringPaused, safariTarget: target)
                coordinator = actor
                applyCoordinator = actor
            }
            catch { coordinator = nil; applyCoordinator = nil; startupError = String(localized: "Could not open app storage. \(error.localizedDescription)") }
        }
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil { Task { await start() } }
    }

    private func start() async {
        guard let coordinator else { return }
        var startingIPC = false
        do {
            await restoreApplyState()
            safari.observation = try await coordinator.saved(safariKey)
            safari.phase = safari.observation == nil ? .waiting : .saved
            await restoreChromeObservation(generation: chromeGeneration)
            if !sample {
                startingIPC = true
                let server = try IPCServer(path: BridgePaths.socket)
                server.run { [weak self] data in
                    guard let self else { return Data() }
                    return await self.receive(data)
                }
                self.server = server
            }
        } catch {
            startupError = String(localized: "Could not start the bookmark service. Check whether another copy of BookmarkBridge is running.")
            syncEvents?.record(.error(.startup, startingIPC ? .service : SyncLogReason(error)))
        }
        if !paused { await refreshSafari() }
        if sample { await loadChromeSample(); return }
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in await self?.wake() }
        }
        monitorTask = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(120)) } catch { return }
                guard let self, !self.stopped else { return }
                self.refreshLoginStatus()
                self.expireChrome()
                if !self.paused { await self.refreshSafari() }
            }
        }
    }

    func refreshSafari() async {
        guard !busyApplying, safariReadTask == nil else { return }
        _ = try? await acquireSafari()
    }

    private func acquireSafari() async throws -> Observation {
        guard let coordinator else { throw AcquisitionError.transport }
        // An apply needs a read begun after its Chrome acquisition, even if a manual read was already running.
        if let pending = safariReadTask { _ = try? await pending.value }
        let generation = UUID()
        let epoch = sourceEpoch
        safariGeneration = generation
        syncEvents?.record(.acquiring(.safari))
        safari.phase = .loading
        safari.error = nil
        safari.pendingDrop = nil
        safari.needsFullDiskAccess = false
        let url = sample ? Bundle.main.url(forResource: "safari-sample", withExtension: "plist")! : safariURL
        let key = safariKey
        let apply = sample ? nil : applyCoordinator
        let task = Task {
            let tree = try await Task.detached { try SafariReader.read(url, requireBookmarks: apply == nil) }.value
            if let apply { return try await apply.ingestForSync(tree, for: key) }
            return try await coordinator.ingest(tree, for: key)
        }
        safariReadTask = task
        do {
            let observation = try await task.value
            guard safariGeneration == generation, sourceEpoch == epoch, !stopped else { throw AcquisitionError.transport }
            safariReadTask = nil
            acceptSafari(observation)
            return observation
        } catch {
            if sourceEpoch != epoch || safariGeneration != generation || stopped {
                syncEvents?.record(.error(.safariAcquisition, .superseded))
            } else {
                logAcquisitionError(error, browser: .safari)
            }
            if safariGeneration == generation {
                safariReadTask = nil
                if sourceEpoch == epoch, !stopped {
                    safari.fail(error)
                    // The last sync check no longer describes the browsers, and no new check can replace it until a read succeeds.
                    pollStatus = nil
                    if safari.needsFullDiskAccess, !openedAccessGuideAutomatically {
                        openedAccessGuideAutomatically = true
                        requestAccessGuide()
                    }
                } else { safari.phase = .saved }
                applyPlan = nil
                largeApproved = false
                log.error("Safari acquisition failed; comparison stopped")
            }
            throw error
        }
    }

    private func acceptSafari(_ observation: Observation) {
        if safari.observation?.current.nodes != observation.current.nodes { applyPlan = nil; largeApproved = false }
        safari.observation = observation
        safari.phase = .fresh
        safari.error = nil
        safari.pendingDrop = nil
        syncEvents?.record(.acquired(.safari, count: observation.current.nodes.count))
        log.info("Safari acquisition succeeded nodes=\(observation.current.nodes.count)")
    }

    private func logAcquisitionError(_ error: Error, browser: BrowserSource) {
        if let drop = error as? AcquisitionDrop {
            syncEvents?.record(.acquisitionReview(browser, removed: drop.removedIDs.count))
        } else {
            syncEvents?.record(.error(browser == .safari ? .safariAcquisition : .chromeAcquisition, SyncLogReason(error)))
        }
    }

    var canPause: Bool { !sample }
    /// Sync Now reads Safari again; Chrome syncs at the extension's next check.
    var canSyncNow: Bool { syncScopeMatches && !paused }

    /// When the app last made sure both browsers match: a finished sync, or a sync check that found nothing to change.
    var lastSyncedAt: Date? {
        guard let id = connectedScope?.id else { return nil }
        let confirmed = matchConfirmed.flatMap { $0.scope == id ? $0.date : nil }
        return [scopeSyncedAt, confirmed].compactMap { $0 }.max()
    }

    /// The extension shows this as the time changes were last applied, so a check that found nothing to change does not move it.
    private var lastAppliedAt: Date? { connectedScope == nil ? nil : scopeSyncedAt }

    private var connectedScope: SyncScope? {
        guard let scope, scope.chromeKey == chromeKey, installationID == nil || scope.installationID == installationID else { return nil }
        return scope
    }

    private var approvedRun: ApplyPlan? { applyHistory.first { $0.status == "prepared" } }

    /// Everything that needs the person, highest priority first. Derived from the current state each time, never stored.
    var attention: [SyncAttention] {
        var items: [SyncAttention] = []
        if let startupError { items.append(.startupFailed(reason: startupError)) }
        if canShowAccessGuide {
            items.append(.safariAccess)
        } else if safari.phase == .failed, safari.pendingDrop == nil {
            items.append(.safariUnreadable(reason: safari.error ?? ""))
        }
        if chrome.phase == .failed, chrome.pendingDrop == nil {
            items.append(.checkExtension(reason: chrome.error ?? ""))
        } else if let pollStatus, pollStatus.phase == .reloadExtension {
            items.append(.checkExtension(reason: pollStatus.message))
        }
        for browser in BrowserSource.allCases {
            guard let pending = pendingDrop(for: browser) else { continue }
            items.append(.acquisitionReview(browser, removed: pending.drop.removedIDs.count,
                                            synced: pending.drop.syncedRemovalCount(scope: scope, installationID: pending.installationID),
                                            folders: pending.drop.removedTopLevelFolders))
        }
        let uncertainCreate = approvedRun?.sync.map { $0.uncertainCreateAttempt != nil && $0.chromePending != nil } == true
        if uncertainCreate { items.append(.uncertainCreate) }
        if let syncFailure {
            items.append(.syncStopped(reason: syncFailure.message))
        } else if let pollStatus, pollStatus.phase == .review, !uncertainCreate {
            items.append(.syncStopped(reason: pollStatus.message))
        }
        if pollStatus?.phase == .waitingForSafari { items.append(.quitSafari) }
        if let syncRootIssue { items.append(.foldersUnavailable(reason: syncRootIssue)) }
        if syncScopeMatches, !paused, approvedRun == nil { items += approvalAttention }
        if let unmatched = applyPlan?.sync?.preview?.unmatched, !unmatched.isEmpty { items.append(.unmatched(unmatched.count)) }
        return items
    }

    /// What must be approved before sync continues: from the sync preview when there is one, otherwise from the last sync check.
    private var approvalAttention: [SyncAttention] {
        var items: [SyncAttention] = []
        var firstSync = false
        var review = reviewRequired || scope?.ignore?.needsApproval == true
        if let plan = applyPlan, plan.scope.id == scope?.id, let batch = plan.sync, let preview = batch.preview {
            let unresolved = preview.conflicts.count { $0.choice == nil }
            if unresolved > 0 { items.append(.conflicts(unresolved)) }
            if !plan.held.isEmpty { items.append(.heldChanges) }
            let deletions = (batch.safariEdits + batch.chromeEdits).count { $0.kind == .deleted }
            if deletions > 0 { items.append(.deletions(deletions)) }
            firstSync = batch.initial
            review = review || plan.requiresLargeApproval
        } else if let pollStatus, pollStatus.phase == .waitingForApproval {
            switch pollStatus.logEvent {
            case .conflict(let unresolved, let held):
                if unresolved > 0 { items.append(.conflicts(unresolved)) }
                if held > 0 { items.append(.heldChanges) }
            case .held(.deleteApproval): items.append(.deletions(nil))
            case .held(.firstApproval): firstSync = true
            case .held(.largeApproval), .held(.rulesChanged), .held(.reviewClosed): review = true
            default: break
            }
        }
        if firstSync { items.append(.firstSync) }
        else if review { items.append(.reviewChanges) }
        return items
    }

    var needsAttention: Bool { attention.contains(where: \.needsAction) }

    /// Sync is on and the latest sync check found both browsers matching, with nothing approved still waiting to apply.
    var bothBrowsersMatch: Bool {
        guard !sample, !paused, syncScopeMatches, chrome.canPreview, approvedRun == nil, let phase = pollStatus?.phase else { return false }
        return phase == .upToDate || phase == .synced
    }

    /// The menu bar's first line: the most urgent item that needs the person, otherwise how sync is doing.
    var statusLine: String {
        if let item = attention.first(where: \.needsAction) { return item.title }
        if sample { return String(localized: "Sample Mode") }
        if paused { return String(localized: "Sync is paused") }
        if !syncScopeMatches { return String(localized: "Sync is off") }
        if bothBrowsersMatch {
            return lastSyncedAt.map { String(localized: "Synced · Last sync \($0.shortDisplay)") } ?? String(localized: "Synced")
        }
        if chrome.canPreview, approvedRun != nil { return String(localized: "Syncing…") }
        return String(localized: "Waiting for Chrome")
    }

    /// Opens the access guide when Safari access comes first; otherwise selects the Sync page for the window to show.
    func performStatusLineAction() {
        if attention.first(where: \.needsAction) == .safariAccess { requestAccessGuide() }
        else { page = .sync }
    }

    func setPaused(_ value: Bool) async {
        guard !sample else { return }
        paused = value
        invalidateSyncInputs()
        if value { syncFailure = nil }
        defaults.set(value, forKey: "monitorPaused")
        await applyCoordinator?.setPaused(value)
        guard paused == value else { return }
        actionError = nil
        log.notice("Monitoring paused=\(value)")
        guard !value else { return }
        await refreshSafari()
    }

    private func invalidateSyncInputs() {
        chromeGeneration = UUID()
        sourceEpoch = UUID()
        chrome.phase = chrome.observation == nil ? .waiting : .saved
        safari.phase = safari.observation == nil ? .waiting : .saved
        pollStatus = nil
        clearSyncPreview()
    }

    func wake() async {
        chromeGeneration = UUID()
        sourceEpoch = UUID()
        safari.phase = safari.observation == nil ? .waiting : .saved
        chrome.phase = chrome.observation == nil ? .waiting : .saved
        lastChromeSuccess = nil
        pollStatus = nil
        applyPlan = nil
        largeApproved = false
        log.notice("Wake; fresh browser observations required")
        guard !paused else { return }
        await refreshSafari()
    }

    /// `now` lets a test reach the deadline without waiting five minutes.
    func expireChrome(now: Date = Date()) {
        guard chrome.phase == .fresh, let lastChromeSuccess, now.timeIntervalSince(lastChromeSuccess) > 300 else { return }
        chrome.phase = .saved
        // Until Chrome checks in again, the last sync check no longer describes the browsers.
        pollStatus = nil
        chrome.error = String(localized: "Waiting for the next scheduled Chrome read. Check that Chrome is open and the extension is connected.")
        syncEvents?.record(.held(.waitingForChrome))
        applyPlan = nil
        largeApproved = false
    }

    var loginEnabled: Bool { loginStatus == .enabled }
    var loginDescription: String {
        if sample { return String(localized: "Open at Login is unavailable in Sample Mode.") }
        switch loginStatus {
        case .enabled: return String(localized: "Open at Login is enabled.")
        case .notRegistered: return String(localized: "Open at Login is disabled.")
        case .requiresApproval: return String(localized: "Approve Open at Login in System Settings.")
        case .notFound: return String(localized: "The app could not be found for Open at Login.")
        @unknown default: return String(localized: "Check the Open at Login status.")
        }
    }
    var canSetLogin: Bool { !sample }
    func refreshLoginStatus() { loginStatus = SMAppService.mainApp.status }
    func setLoginEnabled(_ value: Bool) async {
        guard !sample else { return }
        loginError = nil
        do {
            if value { try SMAppService.mainApp.register() }
            else { try await SMAppService.mainApp.unregister() }
        } catch { loginError = String(localized: "Could not change Open at Login. \(error.localizedDescription)") }
        refreshLoginStatus()
        log.notice("Login registration status=\(self.loginStatus.rawValue)")
    }
    func openLoginSettings() { SMAppService.openSystemSettingsLoginItems() }

    var canShowAccessGuide: Bool { !sample && safari.needsFullDiskAccess }

    func requestAccessGuide() {
        guard canShowAccessGuide else { return }
        showsAccessGuide = true
    }

    /// Checks only whether the file opens, so a denied check leaves the sync log and Safari state untouched.
    /// The single read after access is granted is not retried; scheduled and manual reads cover later failures.
    func checkAccess() async {
        guard !accessGranted, SafariReader.isReadable(safariURL) else { return }
        accessGranted = true
        await refreshSafari()
    }

    /// The bookmark socket accepts one app at a time, so this app stops serving before the new instance starts.
    /// A second new instance could not open the socket and would fail to start, so overlapping calls do nothing.
    func relaunch() async {
        guard !relaunching else { return }
        relaunching = true
        stop()
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        configuration.arguments = Array(CommandLine.arguments.dropFirst())
        do { _ = try await NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: configuration) }
        catch {
            relaunchError = String(localized: "Could not restart BookmarkBridge. Quit the app and open it again. \(error.localizedDescription)")
            relaunching = false
            return
        }
        NSApp.terminate(nil)
    }

    private func loadChromeSample() async {
        guard let coordinator else { return }
        syncEvents?.record(.acquiring(.chrome))
        do {
            let data = try Data(contentsOf: Bundle.main.url(forResource: "chrome-get-tree", withExtension: "json")!)
            acceptChrome(try await coordinator.ingest(ChromeReader.parse(data), for: chromeKey), identity: nil)
        } catch {
            chrome.fail(error)
            logAcquisitionError(error, browser: .chrome)
        }
    }

    func selectProfile() async {
        guard !sample else { return }
        guard profileInput.range(of: "^[A-Za-z0-9_-]{1,64}$", options: .regularExpression) != nil else {
            chrome.phase = .failed
            chrome.error = String(localized: "Use 1–64 letters (A–Z or a–z), digits, hyphens, or underscores for the profile key.")
            chrome.pendingDrop = nil
            logAcquisitionError(AcquisitionError.invalidProfile, browser: .chrome)
            return
        }
        guard !busyApplying else { return }
        installationID = nil
        applyPlan = nil
        pollStatus = nil
        profile = profileInput
        defaults.set(profile, forKey: "chromeProfile")
        chromeGeneration = UUID()
        lastChromeSuccess = nil
        chrome = SourceViewState()
        await restoreChromeObservation(generation: chromeGeneration)
    }

    private func restoreChromeObservation(generation: UUID) async {
        let key = chromeKey
        do {
            let observation = try await coordinator?.saved(key)
            guard chromeGeneration == generation else { return }
            chrome.observation = observation
            chrome.phase = observation == nil ? .waiting : .saved
        } catch {
            guard chromeGeneration == generation else { return }
            chrome.phase = .failed
            chrome.error = error.localizedDescription
            logAcquisitionError(error, browser: .chrome)
        }
    }

    func receive(_ data: Data) async -> Data {
        let message: MessageEnvelope
        do { message = try JSONDecoder().decode(MessageEnvelope.self, from: data) }
        catch {
            chromeGeneration = UUID()
            logAcquisitionError(error, browser: .chrome)
            chrome.fail(error)
            pollStatus = nil
            applyPlan = nil
            return encodeResponse(UUID(), type: "rejected", accepted: false, error: error.localizedDescription)
        }
        guard message.profileKey == profile else {
            logAcquisitionError(AcquisitionError.invalidProfile, browser: .chrome)
            return encodeResponse(message.requestId, type: "rejected", accepted: false,
                                  error: AcquisitionError.invalidProfile.localizedDescription)
        }
        // A selection or a newer acquisition also invalidates continuations for the same profile.
        let generation = UUID()
        chromeGeneration = generation
        let key = chromeKey
        chrome.pendingDrop = nil
        var processingApply = false
        var planning = false
        do {
            try message.validate()
            guard let coordinator else { throw AcquisitionError.transport }
            switch message.type {
            case .ping:
                syncEvents?.record(.acquiring(.chrome))
                chrome.phase = .loading
                chrome.error = nil
                return encodeResponse(message.requestId, type: "pong", accepted: true)
            case .readError:
                chrome.phase = .failed
                pollStatus = nil
                applyPlan = nil
                chrome.error = String(localized: "Could not read Chrome bookmarks. Check the connection and try again.")
                syncEvents?.record(.error(.chromeAcquisition, .browserRead))
                log.error("Chrome acquisition failed; comparison stopped")
                return encodeResponse(message.requestId, type: "readErrorReceived", accepted: true)
            case .applyPoll:
                guard !sample, !busyApplying, let applyCoordinator, let identity = message.installationID else {
                    processingApply = true
                    throw ApplyError.stopped(String(localized: "Sync is applying changes or the live extension installation ID is missing."),
                                             reason: busyApplying ? .applying : .missingInstallation)
                }
                busyApplying = true
                defer { busyApplying = false }
                let tree = try ChromeReader.parse(JSONEncoder().encode(message.payload!.nodes), requireBookmarks: false)
                let observation = try await applyCoordinator.ingestForSync(tree, for: key, installationID: identity,
                    receipt: message.receipt, attempt: message.attempt)
                guard chromeGeneration == generation, !stopped else { throw AcquisitionError.transport }
                acceptChrome(observation, identity: identity)
                if paused {
                    if message.attempt != nil { await restoreApplyState() }
                    return encodeSyncResponse(message.requestId, count: tree.nodes.count, status: .paused)
                }
                let source: Observation
                do { source = try await acquireSafari() }
                catch {
                    if message.attempt != nil { await restoreApplyState() }
                    if paused { return encodeSyncResponse(message.requestId, count: tree.nodes.count, status: .paused) }
                    let status = error is AcquisitionDrop
                        ? SyncPollStatus(.acquisitionReview, error.localizedDescription)
                        : SyncPollStatus(.safariUnavailable, String(localized: "Changes are on hold because Safari could not be read. The app will check again on the next scheduled read."))
                    return encodeSyncResponse(message.requestId, count: tree.nodes.count,
                        status: status, error: error.localizedDescription)
                }
                guard chromeGeneration == generation, !paused, !stopped else {
                    return encodeSyncResponse(message.requestId, count: tree.nodes.count, status: paused ? .paused : .waitingForChrome)
                }
                planning = true
                let (command, status) = try await applyCoordinator.poll(safari: source.current, chrome: observation.current,
                    installationID: identity, receipt: message.receipt,
                    executionProtocol: message.executionProtocol, attempt: message.attempt)
                await restoreApplyState()
                guard chromeGeneration == generation, !paused, !stopped else {
                    return encodeSyncResponse(message.requestId, count: tree.nodes.count, status: paused ? .paused : .waitingForChrome)
                }
                pollStatus = status
                syncFailure = nil
                if status.phase == .upToDate, let id = scope?.id { matchConfirmed = (id, Date()) }
                if let command {
                    syncEvents?.record(.chromeCommand(SyncLogPhase(rawValue: command.phase)), planID: status.planID)
                }
                return encodeSyncResponse(message.requestId, count: tree.nodes.count, status: status, command: command)
            case .snapshot:
                chrome.phase = .loading
                let tree = try ChromeReader.parse(JSONEncoder().encode(message.payload!.nodes), requireBookmarks: applyCoordinator == nil)
                let observation: Observation
                if let applyCoordinator {
                    observation = try await applyCoordinator.ingestForSync(tree, for: key, installationID: message.installationID)
                } else {
                    observation = try await coordinator.ingest(tree, for: key)
                }
                if chromeGeneration == generation {
                    acceptChrome(observation, identity: message.installationID)
                }
                return encodeResponse(message.requestId, type: "snapshotReceived", accepted: true, count: tree.nodes.count)
            }
        } catch {
            // The check failed while planning from reads that both succeeded, so the cause lies in the bookmarks, not in reading Chrome.
            if planning {
                if chromeGeneration == generation, !stopped {
                    // Approvals and waits reported by the previous check would otherwise stay listed beside the failure.
                    pollStatus = nil
                    reportSyncFailure(error)
                    clearSyncPreview()
                } else {
                    syncEvents?.record(.error(.sync, SyncLogReason(error)))
                }
                log.error("Sync check failed while planning")
                return encodeResponse(message.requestId, type: "rejected", accepted: false, error: error.localizedDescription)
            }
            let drop = error as? AcquisitionDrop
            if processingApply {
                syncEvents?.record(.error(.sync, SyncLogReason(error)))
            } else if chromeGeneration == generation, !stopped {
                logAcquisitionError(error, browser: .chrome)
            } else {
                syncEvents?.record(.error(.chromeAcquisition, .superseded))
            }
            if chromeGeneration == generation {
                chrome.fail(error, installationID: message.installationID)
                pollStatus = nil
                clearSyncPreview()
                if drop != nil, message.attempt != nil || message.receipt != nil {
                    await restoreApplyState()
                }
                log.error("Chrome request failed; dispatch stopped")
            }
            if let drop, message.type == .applyPoll {
                return encodeSyncResponse(message.requestId, status: .init(.acquisitionReview, drop.localizedDescription),
                                          error: drop.localizedDescription)
            }
            return encodeResponse(message.requestId, type: "rejected", accepted: false, error: error.localizedDescription)
        }
    }

    /// Records the failure in the sync log only when its reason changed, so repeated checks failing the same way leave one entry.
    private func reportSyncFailure(_ error: Error) {
        let failure = SyncFailure(reason: SyncLogReason(error), message: error.localizedDescription)
        if failure.reason != syncFailure?.reason { syncEvents?.record(.error(.sync, failure.reason)) }
        syncFailure = failure
    }

    private func encodeSyncResponse(_ id: UUID, count: Int? = nil, status: SyncPollStatus, command: ChromeCommand? = nil, error: String? = nil) -> Data {
        try! JSONEncoder().encode(MessageResponse(protocolVersion: 1, requestId: id,
            type: error == nil ? "applyCommand" : "rejected", accepted: error == nil, nodeCount: count, error: error,
            command: command, syncPhase: status.phase,
            lastSyncedAt: lastAppliedAt.map { Int64($0.timeIntervalSince1970 * 1000) }))
    }

    private func acceptChrome(_ observation: Observation, identity: UUID?) {
        if installationID != identity { pollStatus = nil }
        if chrome.observation?.current.nodes != observation.current.nodes || installationID != identity {
            applyPlan = nil
            largeApproved = false
        }
        installationID = identity
        chrome.observation = observation
        chrome.phase = .fresh
        chrome.error = nil
        chrome.pendingDrop = nil
        lastChromeSuccess = Date()
        syncEvents?.record(.acquired(.chrome, count: observation.current.nodes.count))
        log.info("Chrome acquisition succeeded nodes=\(observation.current.nodes.count)")
    }

    private func encodeResponse(_ id: UUID, type: String, accepted: Bool, count: Int? = nil, error: String? = nil) -> Data {
        // Responses contain only fixed metadata and a bounded diagnostic, never the bookmark tree.
        try! JSONEncoder().encode(MessageResponse(protocolVersion: 1, requestId: id, type: type,
                                                  accepted: accepted, nodeCount: count, error: error))
    }

    var canReviewSync: Bool { !sample && safari.canPreview && chrome.canPreview && installationID != nil && !busyApplying }
    var canManage: Bool { !paused && canReviewSync }

    func pendingDrop(for browser: BrowserSource) -> (drop: AcquisitionDrop, installationID: UUID?)? {
        let state = browser == .safari ? safari : chrome
        return state.phase == .failed && !sample && applyCoordinator != nil ? state.pendingDrop : nil
    }

    func confirmDrop(for browser: BrowserSource, id: UUID) async {
        guard !busyApplying, !stopped, let actor = applyCoordinator,
              let pending = pendingDrop(for: browser), pending.drop.id == id else { return }
        let epoch = sourceEpoch
        let generation = browser == .safari ? safariGeneration : chromeGeneration
        busyApplying = true
        defer { busyApplying = false }
        do {
            let observation = try await actor.confirmDrop(pending.drop)
            syncEvents?.record(.acquisitionConfirmed(browser))
            guard !stopped, epoch == sourceEpoch,
                  generation == (browser == .safari ? safariGeneration : chromeGeneration) else { return }
            switch browser {
            case .safari: acceptSafari(observation)
            case .chrome: acceptChrome(observation, identity: pending.installationID)
            }
            pollStatus = nil
            actionError = nil
        } catch {
            syncEvents?.record(.error(.acquisitionConfirmation, SyncLogReason(error)))
            actionError = error.localizedDescription
        }
    }

    /// The saved scope belongs to this Safari data and Chrome profile. Until the extension first connects after launch, its
    /// installation is unknown and is not compared, so sync that is on is not shown as off in the meantime.
    var syncScopeMatches: Bool {
        guard let scope else { return false }
        return scope.safariKey == safariKey && scope.chromeKey == chromeKey && (installationID == nil || scope.installationID == installationID)
    }

    /// The saved scope belongs to this Safari data, Chrome profile, and extension installation.
    var syncEnabled: Bool {
        guard let scope else { return false }
        return scope.safariKey == safariKey && scope.chromeKey == chromeKey && scope.installationID == installationID
    }

    /// Why the latest snapshots cannot be synced, or nil when each browser has one root of each kind.
    var syncRootIssue: String? {
        do {
            for snapshot in [safari.observation?.current, chrome.observation?.current].compactMap({ $0 }) {
                _ = try SyncRoot.nodes(in: snapshot)
            }
            return nil
        } catch { return error.localizedDescription }
    }

    var canEnableSync: Bool { canReviewSync && !previewingSync && !syncEnabled && syncRootIssue == nil }

    var canPreviewSync: Bool { canReviewSync && !previewingSync && syncEnabled }

    var canEditIgnoreRules: Bool {
        !sample && !busyApplying && !previewingSync && scope != nil
            && !applyHistory.contains { $0.status == "prepared" }
    }

    /// Each root pair itself, then the folders below it in either browser.
    var ignoreFolderCandidates: [SyncIgnoreRule] {
        guard let scope else { return [] }
        let sources = [(safari.observation?.current, scope.safariKey),
                       (installationID == scope.installationID ? chrome.observation?.current : nil, scope.chromeKey)]
        var paths: [SyncRoot: Set<[String]>] = [:]
        for (snapshot, key) in sources {
            guard let snapshot, snapshot.key == key, let roots = try? SyncRoot.nodes(in: snapshot) else { continue }
            for (root, node) in roots {
                var byID: [UUID: [String]] = [node.id: []]
                for folder in ChromePlanner.descendants(node, in: snapshot) where folder.url == nil {
                    let path = byID[folder.parentID!]! + [folder.title]
                    byID[folder.id] = path
                    paths[root, default: []].insert(path)
                }
            }
        }
        return SyncRoot.allCases.flatMap { root in
            ([[]] + (paths[root] ?? []).sorted { $0.lexicographicallyPrecedes($1) }).map { SyncIgnoreRule.folder(root, $0) }
        }
    }

    func addIgnorePattern(_ pattern: String) async -> Bool {
        do { return await editIgnoreRule(try SyncIgnoreRule(pattern: pattern), adding: true) }
        catch { actionError = error.localizedDescription; return false }
    }

    @discardableResult
    func editIgnoreRule(_ rule: SyncIgnoreRule, adding: Bool) async -> Bool {
        guard canEditIgnoreRules, let scope, let actor = applyCoordinator else { return false }
        var rules = scope.ignore?.rules ?? []
        if adding {
            guard !rules.contains(rule) else { actionError = String(localized: "This exclusion rule already exists."); return false }
            rules.append(rule)
        } else {
            rules.removeAll { $0 == rule }
        }
        busyApplying = true
        defer { busyApplying = false }
        do {
            self.scope = try await actor.updateIgnoreRules(rules, for: scope)
            clearSyncPreview()
            pollStatus = nil
            actionError = nil
            return true
        } catch { actionError = error.localizedDescription; return false }
    }

    var canApproveSync: Bool {
        guard !paused, canPreviewSync, let plan = applyPlan, plan.scope.id == scope?.id, plan.scope.ignore == scope?.ignore,
              let batch = plan.sync, let preview = batch.preview else { return false }
        return plan.held.isEmpty && !preview.hasUnresolvedConflicts && (!batch.deletes || deletesApproved)
            && (!plan.requiresLargeApproval || largeApproved)
    }

    func restoreApplyState() async {
        guard !sample else { return }
        do {
            if let state = try await applyCoordinator?.applyState() {
                let changedScope = scope?.id != state.scope?.id
                scope = state.scope
                if let plan = applyPlan, changedScope || plan.scope.ignore != state.scope?.ignore { clearSyncPreview() }
                if changedScope { syncFailure = nil }
                scopeSyncedAt = state.lastSyncedAt
                reviewRequired = state.reviewRequired
                applyHistory = state.history
            }
        } catch {
            syncEvents?.record(.error(.history, SyncLogReason(error)))
            actionError = error.localizedDescription
        }
    }

    func enableSync() async {
        guard canEnableSync, let actor = applyCoordinator, let source = safari.observation?.current,
              let target = chrome.observation?.current, let identity = installationID else { return }
        busyApplying = true
        defer { busyApplying = false }
        do {
            let enabled = try await actor.enableSync(safari: source, chrome: target, installationID: identity)
            if scope?.id != enabled.id {
                scopeSyncedAt = nil
                reviewRequired = false
                syncFailure = nil
                pollStatus = .initialApproval
            }
            scope = enabled
            clearSyncPreview()
            actionError = nil
        } catch {
            syncEvents?.record(.error(.syncEnablement, SyncLogReason(error)))
            actionError = error.localizedDescription
        }
    }

    func previewSync() async {
        await buildSyncPreview(choices: [:])
    }

    func chooseConflict(_ id: SyncConflict.ID, browser: BrowserSource) async {
        guard let preview = applyPlan?.sync?.preview, preview.conflicts.contains(where: { $0.id == id }) else { return }
        var choices = Dictionary(uniqueKeysWithValues: preview.conflicts.compactMap { conflict in
            conflict.choice.map { (conflict.id, $0) }
        })
        choices[id] = browser
        await buildSyncPreview(choices: choices)
    }

    private func buildSyncPreview(choices: [SyncConflict.ID: BrowserSource]) async {
        guard canPreviewSync, let actor = applyCoordinator, let source = safari.observation?.current,
              let target = chrome.observation?.current, let identity = installationID else { return }
        let epoch = sourceEpoch
        previewingSync = true
        defer { previewingSync = false }
        do {
            let plan = try await actor.previewSync(safari: source, chrome: target, installationID: identity, choices: choices)
            let idChanges = paused ? try await actor.recoveryIDChanges(in: plan) : nil
            guard canReviewSync, epoch == sourceEpoch, syncEnabled, plan.scope.id == scope?.id, plan.scope.ignore == scope?.ignore,
                  safari.observation?.current.nodes == source.nodes,
                  chrome.observation?.current.nodes == target.nodes, installationID == identity else {
                syncEvents?.record(.error(.preview, .superseded))
                return
            }
            clearSyncPreview()
            recoveryIDChanges = idChanges
            applyPlan = plan
            syncFailure = nil
            actionError = nil
            if let batch = plan.sync, let preview = batch.preview {
                syncEvents?.record(.preview(safari: batch.safariEdits.count, chrome: batch.chromeEdits.count), planID: plan.id)
                let unresolved = preview.conflicts.count { $0.choice == nil }
                if unresolved > 0 || !plan.held.isEmpty {
                    syncEvents?.record(.conflict(unresolved: unresolved, held: plan.held.count), planID: plan.id)
                }
            }
        } catch {
            syncEvents?.record(.error(.preview, SyncLogReason(error)))
            clearSyncPreview()
            actionError = error.localizedDescription
        }
    }

    private func clearSyncPreview() {
        applyPlan = nil
        recoveryIDChanges = nil
        largeApproved = false
        deletesApproved = false
    }

    func approveSync() async {
        guard canApproveSync, let actor = applyCoordinator, let plan = applyPlan else { return }
        busyApplying = true
        defer { busyApplying = false }
        do {
            try await actor.approveSync(plan, largeApproved: largeApproved, deletesApproved: deletesApproved)
            clearSyncPreview()
            pollStatus = .waitingForChrome
            actionError = nil
            await restoreApplyState()
        } catch {
            syncEvents?.record(.error(.approval, SyncLogReason(error)), planID: plan.id)
            actionError = error.localizedDescription
        }
    }

    func cancelSync() async {
        guard !sample else { return }
        do {
            try await applyCoordinator?.cancelApply()
            pollStatus = nil
            actionError = nil
            await restoreApplyState()
        } catch {
            syncEvents?.record(.error(.cancel, SyncLogReason(error)))
            actionError = error.localizedDescription
        }
    }

    func closeUncertainCreate(runID: UUID, operationID: UUID, finding: String) async {
        guard !sample, !busyApplying, let actor = applyCoordinator else { return }
        busyApplying = true
        defer { busyApplying = false }
        do {
            try await actor.closeUncertainCreate(runID: runID, operationID: operationID, finding: finding)
            invalidateSyncInputs()
            actionError = nil
            await restoreApplyState()
        } catch {
            syncEvents?.record(.error(.closeReview, SyncLogReason(error)), planID: runID)
            actionError = error.localizedDescription
        }
    }

    func exportBackup(_ id: UUID) async {
        guard let actor = applyCoordinator else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.message = String(localized: "Choose where to save the full bookmark trees and operation history.")
        guard await panel.begin() == .OK, let parent = panel.url else { return }
        do {
            let directory = try await actor.exportBackup(id, to: parent)
            NSWorkspace.shared.activateFileViewerSelecting([directory])
            actionError = nil
        } catch { actionError = error.localizedDescription }
    }

    func stop() {
        stopped = true
        monitorTask?.cancel()
        monitorTask = nil
        if let wakeObserver { NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver) }
        wakeObserver = nil
        safariGeneration = UUID()
        chromeGeneration = UUID()
        server?.stop()
        server = nil
    }
}
