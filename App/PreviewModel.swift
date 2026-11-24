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
    var status: String {
        switch phase {
        case .waiting: return String(localized: "Not acquired")
        case .saved: return String(localized: "Saved, awaiting refresh")
        case .loading: return String(localized: "Reading")
        case .fresh: return String(localized: "Last read succeeded")
        case .failed: return pendingDrop == nil ? String(localized: "Read failed, comparison paused") : String(localized: "Awaiting confirmation")
        }
    }

    mutating func fail(_ error: Error, installationID: UUID? = nil) {
        phase = .failed
        self.error = error.localizedDescription
        pendingDrop = (error as? AcquisitionDrop).map { ($0, installationID) }
        needsFullDiskAccess = error as? AcquisitionError == .permissionDenied
    }
}

@MainActor
final class PreviewModel: ObservableObject {
    @Published var safari = SourceViewState()
    @Published var chrome = SourceViewState()
    @Published var profileInput: String
    @Published private(set) var profile: String
    @Published var startupError: String?
    @Published var safariFolder = "" {
        didSet { if safariFolder != oldValue { clearSyncPreview() } }
    }
    @Published var chromeFolder = "" {
        didSet { if chromeFolder != oldValue { clearSyncPreview() } }
    }
    @Published var scope: ManagedScope?
    @Published var applyPlan: ApplyPlan?
    @Published private(set) var recoveryIDChanges: [RecoveryIDChange]?
    @Published var applyHistory: [ApplyPlan] = []
    @Published var applyMessage: String?
    @Published private var pollStatus: SyncPollStatus?
    @Published private var scopeSyncedAt: Date?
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

    init(directory: URL = BridgePaths.directory, repository: (any ObservationRepository)? = nil, defaults: UserDefaults = .standard, safariURL: URL? = nil, sample: Bool = CommandLine.arguments.contains("--sample")) {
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
                    backupDirectory: directory.appendingPathComponent("Safari Backups", isDirectory: true)) : nil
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
    var lastSyncedAt: Date? {
        guard scope?.chromeKey == chromeKey, installationID == nil || scope?.installationID == installationID else { return nil }
        return scopeSyncedAt
    }

    var syncStatus: String {
        if sample { return String(localized: "Sample Mode") }
        if paused { return SyncPollStatus.paused.message }
        if startupError != nil { return String(localized: "Could not start the sync service.") }
        if let browser = BrowserSource.allCases.first(where: { pendingDrop(for: $0) != nil }) {
            return String(localized: "Review the \(browser.label) acquisition in the Sync tab to see how many items disappeared.")
        }
        if safari.phase == .failed { return String(localized: "Sync is paused because Safari could not be read. Open Comparison to see the error.") }
        if chrome.phase == .failed { return String(localized: "Chrome could not be read or synced. Open Comparison to see the error.") }
        if let pollStatus, chrome.canPreview || pollStatus.phase == .waitingForSafari { return pollStatus.message }
        if chrome.canPreview, scope?.chromeKey != chromeKey || scope?.installationID != installationID {
            return String(localized: "Open the Sync tab to approve the managed folder pairing.")
        }
        return SyncPollStatus.waitingForChrome.message
    }

    func setPaused(_ value: Bool) async {
        guard !sample else { return }
        paused = value
        invalidateSyncInputs()
        defaults.set(value, forKey: "monitorPaused")
        await applyCoordinator?.setPaused(value)
        guard paused == value else { return }
        applyMessage = value ? String(localized: "Sync is paused. Operations already sent may still finish.") : String(localized: "Sync resumed. Both browsers will be read again.")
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

    private func expireChrome() {
        guard chrome.phase == .fresh, let lastChromeSuccess, Date().timeIntervalSince(lastChromeSuccess) > 300 else { return }
        chrome.phase = .saved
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
        let changedProfile = profile != profileInput
        installationID = nil
        applyPlan = nil
        pollStatus = nil
        profile = profileInput
        if changedProfile { restoreFolderSelection() }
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
                    applyMessage = status.message
                    return encodeSyncResponse(message.requestId, count: tree.nodes.count,
                        status: status, error: error.localizedDescription)
                }
                guard chromeGeneration == generation, !paused, !stopped else {
                    return encodeSyncResponse(message.requestId, count: tree.nodes.count, status: paused ? .paused : .waitingForChrome)
                }
                processingApply = true
                let (command, status) = try await applyCoordinator.pollManagedScope(safari: source.current, chrome: observation.current,
                    installationID: identity, receipt: message.receipt, start: message.startApply == true,
                    executionProtocol: message.executionProtocol, attempt: message.attempt)
                await restoreApplyState()
                guard chromeGeneration == generation, !paused, !stopped else {
                    return encodeSyncResponse(message.requestId, count: tree.nodes.count, status: paused ? .paused : .waitingForChrome)
                }
                pollStatus = status
                applyMessage = status.message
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

    private func encodeSyncResponse(_ id: UUID, count: Int? = nil, status: SyncPollStatus, command: ChromeCommand? = nil, error: String? = nil) -> Data {
        try! JSONEncoder().encode(MessageResponse(protocolVersion: 1, requestId: id,
            type: error == nil ? "applyCommand" : "rejected", accepted: error == nil, nodeCount: count, error: error,
            command: command, syncPhase: status.phase,
            lastSyncedAt: lastSyncedAt.map { Int64($0.timeIntervalSince1970 * 1000) }))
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
            applyMessage = String(localized: "Saved a backup from before the \(browser.label) read. Check the proposed changes in the sync preview.")
        } catch {
            syncEvents?.record(.error(.acquisitionConfirmation, SyncLogReason(error)))
            applyMessage = error.localizedDescription
        }
    }

    var selectionMatchesScope: Bool {
        guard let scope else { return false }
        return scope.safariKey == safariKey && scope.chromeKey == chromeKey && scope.installationID == installationID
            && scope.safariRoot == safariFolder && scope.chromeRoot == chromeFolder
    }

    var canPreviewSync: Bool { canReviewSync && !previewingSync && selectionMatchesScope }

    var canEditIgnoreRules: Bool {
        !sample && !busyApplying && !previewingSync && scope != nil
            && !applyHistory.contains { $0.status == "prepared" }
    }

    var ignoreFolderPaths: [[String]] {
        guard let scope else { return [] }
        let sources = [(safari.observation?.current, scope.safariKey, scope.safariRoot),
                       (installationID == scope.installationID ? chrome.observation?.current : nil, scope.chromeKey, scope.chromeRoot)]
        var paths: Set<[String]> = []
        for (snapshot, key, rootID) in sources {
            guard let snapshot, snapshot.key == key,
                  let root = try? ChromePlanner.folder(rootID, in: snapshot, writable: false) else { continue }
            var byID: [UUID: [String]] = [root.id: []]
            for node in ChromePlanner.descendants(root, in: snapshot) where node.url == nil {
                let path = byID[node.parentID!]! + [node.title]
                byID[node.id] = path
                paths.insert(path)
            }
        }
        return paths.sorted { $0.lexicographicallyPrecedes($1) }
    }

    func addIgnorePattern(_ pattern: String) async -> Bool {
        do { return await editIgnoreRule(try SyncIgnoreRule(pattern: pattern), adding: true) }
        catch { applyMessage = error.localizedDescription; return false }
    }

    @discardableResult
    func editIgnoreRule(_ rule: SyncIgnoreRule, adding: Bool) async -> Bool {
        guard canEditIgnoreRules, let scope, let actor = applyCoordinator else { return false }
        var rules = scope.ignore?.rules ?? []
        if adding {
            guard !rules.contains(rule) else { applyMessage = String(localized: "This exclusion rule already exists."); return false }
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
            applyMessage = String(localized: "Exclusion rules saved. Create a new sync preview.")
            return true
        } catch { applyMessage = error.localizedDescription; return false }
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
                if changedScope { restoreFolderSelection() }
                if let plan = applyPlan, changedScope || plan.scope.ignore != state.scope?.ignore { clearSyncPreview() }
                scopeSyncedAt = state.lastSyncedAt
                applyHistory = state.history
            }
        } catch {
            syncEvents?.record(.error(.history, SyncLogReason(error)))
            applyMessage = error.localizedDescription
        }
    }

    private func restoreFolderSelection() {
        safariFolder = scope.flatMap { $0.safariKey == safariKey ? $0.safariRoot : nil } ?? ""
        chromeFolder = scope.flatMap { $0.chromeKey == chromeKey ? $0.chromeRoot : nil } ?? ""
    }

    func approveFolders() async {
        guard canReviewSync, !previewingSync, !safariFolder.isEmpty, !chromeFolder.isEmpty,
              let actor = applyCoordinator, let source = safari.observation?.current,
              let target = chrome.observation?.current, let identity = installationID else { return }
        busyApplying = true
        defer { busyApplying = false }
        do {
            let approved = try await actor.approveScope(safari: source, chrome: target, safariRoot: safariFolder,
                                                        chromeRoot: chromeFolder, installationID: identity)
            if scope?.id != approved.id {
                scopeSyncedAt = nil
                pollStatus = .initialApproval
            }
            scope = approved
            clearSyncPreview()
            applyMessage = String(localized: "Managed folder pairing approved.")
        } catch {
            syncEvents?.record(.error(.folderApproval, SyncLogReason(error)))
            applyMessage = error.localizedDescription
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
            guard canReviewSync, epoch == sourceEpoch, selectionMatchesScope, plan.scope.id == scope?.id, plan.scope.ignore == scope?.ignore,
                  safari.observation?.current.nodes == source.nodes,
                  chrome.observation?.current.nodes == target.nodes, installationID == identity else {
                syncEvents?.record(.error(.preview, .superseded))
                return
            }
            clearSyncPreview()
            recoveryIDChanges = idChanges
            applyPlan = plan
            applyMessage = nil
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
            applyMessage = error.localizedDescription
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
            applyMessage = String(localized: "The backup and operation history were saved. Changes will be verified and applied on the next Chrome read.")
            await restoreApplyState()
        } catch {
            syncEvents?.record(.error(.approval, SyncLogReason(error)), planID: plan.id)
            applyMessage = error.localizedDescription
        }
    }

    func cancelSync() async {
        guard !sample else { return }
        do {
            try await applyCoordinator?.cancelApply()
            pollStatus = nil
            applyMessage = nil
            await restoreApplyState()
        } catch {
            syncEvents?.record(.error(.cancel, SyncLogReason(error)))
            applyMessage = error.localizedDescription
        }
    }

    func closeUncertainCreate(runID: UUID, operationID: UUID, finding: String) async {
        guard !sample, !busyApplying, let actor = applyCoordinator else { return }
        busyApplying = true
        defer { busyApplying = false }
        do {
            try await actor.closeUncertainCreate(runID: runID, operationID: operationID, finding: finding)
            invalidateSyncInputs()
            applyMessage = String(localized: "The plan was closed for review. Use “Refresh Safari” and manually send bookmarks from the Chrome extension, then create a new preview.")
            await restoreApplyState()
        } catch {
            syncEvents?.record(.error(.closeReview, SyncLogReason(error)), planID: runID)
            applyMessage = error.localizedDescription
        }
    }

    func exportBackup(_ id: UUID, managedOnly: Bool = false) async {
        guard let actor = applyCoordinator else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.message = managedOnly ? String(localized: "Choose where to save the managed folders as HTML.") : String(localized: "Choose where to save the full bookmark trees and operation history.")
        guard await panel.begin() == .OK, let parent = panel.url else { return }
        do {
            let directory = try await actor.exportBackup(id, to: parent, managedOnly: managedOnly)
            NSWorkspace.shared.activateFileViewerSelecting([directory])
            applyMessage = String(localized: "Backup exported. See the README for manual recovery steps.")
        } catch { applyMessage = error.localizedDescription }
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
