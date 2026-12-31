import AppKit
import Combine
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
    /// What the browser held at its latest read, including a read whose missing items wait for confirmation. Nil after a failed read.
    var latestRead: BrowserSnapshot? {
        switch phase {
        case .fresh: observation?.current
        case .failed: pendingDrop?.drop.current
        case .waiting, .saved, .loading: nil
        }
    }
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
    case sync, bookmarks, history, backups, settings
}

/// Details shared by the Sync and Sync Scope pages.
enum SyncSheet: Hashable, Identifiable {
    case conflicts, choices, contents, deletions, unmatched, uncertainCreate

    var id: Self { self }
}

/// Something the person should look at or act on. The model lists these in the order the menu bar picks its first line from.
enum SyncAttention: Equatable {
    case startupFailed(reason: String)
    case safariAccess
    case safariUnreadable(reason: String)
    /// Chrome's list of profiles could not be read, so no profile can be chosen.
    case chromeUnavailable(reason: String)
    /// A sync approved for another connection, such as one approved before this version, must be cancelled before connecting.
    case connectionChanged
    case chromePairingFailed(reason: String)
    case installExtension
    case chooseChromeProfile
    /// The synced profile's extension has not reported while another one has, or the profile is gone. The app never switches
    /// profiles on its own, since it cannot tell a closed profile from a reinstalled extension.
    case chromeSilent(profile: String)
    case checkExtension(reason: String)
    /// Chrome finds the Native Host through a registration that only a copy opened from an Applications folder writes.
    case chromeNotRegistered(reason: String)
    case acquisitionReview(BrowserSource, removed: Int, synced: Int?, folders: [String])
    case uncertainCreate
    case syncStopped(reason: String)
    case foldersUnavailable(reason: String)
    /// Chrome now has another root of a kind than the one the last sync used, such as after signing in or out of Chrome,
    /// so sync is off until turned on again.
    case chromeRootsChanged
    case conflicts(Int)
    case heldChanges
    /// The count is nil when only the latest sync check reported the deletions and no sync contents hold them.
    case deletions(Int?)
    case firstSync
    case reviewChanges

    /// Only conditions that need a decision or a fix mark the menu bar.
    var needsAction: Bool {
        switch self {
        case .chromeSilent, .chromeNotRegistered: false
        default: true
        }
    }

    var title: String {
        switch self {
        case .startupFailed: String(localized: "BookmarkBridge could not start")
        case .safariAccess: String(localized: "Allow access to Safari")
        case .safariUnreadable: String(localized: "Can’t read Safari")
        case .chromeUnavailable: String(localized: "Can’t read Chrome profiles")
        case .connectionChanged: String(localized: "A sync from the previous connection remains")
        case .chromePairingFailed: String(localized: "Could not connect to Chrome")
        case .installExtension: String(localized: "Add the extension to Chrome")
        case .chooseChromeProfile: String(localized: "Choose the Chrome profile to sync")
        case .chromeSilent: String(localized: "No word from the synced Chrome profile")
        case .checkExtension: String(localized: "Check the Chrome extension")
        case .chromeNotRegistered: String(localized: "BookmarkBridge is not registered with Chrome")
        case .acquisitionReview(let browser, _, _, _): String(localized: "Many bookmarks disappeared from \(browser.label)")
        case .uncertainCreate: String(localized: "Check the item created in Chrome")
        case .syncStopped: String(localized: "Sync stopped. Review the details.")
        case .foldersUnavailable: String(localized: "Check your bookmark folders")
        case .chromeRootsChanged: String(localized: "Sync stopped because the Chrome folders changed")
        case .conflicts(let count): String(localized: "Conflicts need your choice: \(count)")
        case .heldChanges: String(localized: "Some changes need fixing before sync")
        case .deletions(let count?): String(localized: "Deletions need your review: \(count)")
        case .deletions(nil): String(localized: "Deletions need your review")
        case .firstSync: String(localized: "Review the first sync")
        case .reviewChanges: String(localized: "Review changes before syncing")
        }
    }

    /// The sheet the item's button opens, or nil when the item shows all it has in its row.
    var sheet: SyncSheet? {
        switch self {
        case .conflicts: .conflicts
        case .firstSync, .reviewChanges: .contents
        case .deletions: .deletions
        case .uncertainCreate: .uncertainCreate
        default: nil
        }
    }

    var detail: String? {
        switch self {
        case .startupFailed(let reason), .safariUnreadable(let reason), .chromeUnavailable(let reason), .chromePairingFailed(let reason),
             .checkExtension(let reason), .chromeNotRegistered(let reason), .syncStopped(let reason), .foldersUnavailable(let reason):
            reason
        case .safariAccess: String(localized: "BookmarkBridge needs Full Disk Access to read Safari bookmarks.")
        case .connectionChanged: String(localized: "Cancel it to connect to Chrome. Sync then starts again from a first sync.")
        case .installExtension: nil
        case .chooseChromeProfile:
            String(localized: "These profiles have the BookmarkBridge extension. When you choose one, Chrome opens a tab in that profile, and the tab closes automatically when the extension connects.")
        case .chromeSilent(let profile):
            String(localized: "The extension in “\(profile)” has not reported. Open this profile in Chrome. If you reinstalled the extension or made the profile again, reconnect.")
        case .acquisitionReview(_, let removed, let synced, let folders):
            [String(localized: "Items missing since the last read: \(removed)."),
             folders.isEmpty ? nil : String(localized: "Top-level folders missing since the last read: \(folders.formatted(.list(type: .and)))."),
             synced.map { String(localized: "Missing items in the synced bookmarks: \($0).") } ?? String(localized: "Sync is not on for these bookmarks.")]
                .compactMap { $0 }.joined(separator: " ")
        case .uncertainCreate: nil
        case .chromeRootsChanged: String(localized: "Chrome now has a different bookmarks bar or Other bookmarks folder to sync, for example after you signed in to or out of Chrome. Choose Start a New First Sync to start again from a first sync.")
        case .firstSync, .conflicts, .heldChanges, .deletions, .reviewChanges: nil
        }
    }
}

/// A failure that stops sync itself, such as a synced item moved outside the synced folders, apart from a failed read.
struct SyncFailure: Equatable {
    let reason: SyncLogReason
    let message: String
}

/// What the sync contents would change in each browser, by kind, and how many items both browsers already share.
struct SyncSummary: Equatable {
    let safari: [ChangeKind: Int]
    let chrome: [ChangeKind: Int]
    /// Paired items below the root folders. The root pairs themselves are always shared and are not counted.
    let alreadyInBoth: Int
    let conflicts: Int
    /// Changes that must be fixed in the browsers before they can sync.
    let held: Int
    /// The planner leaves both edit lists empty during a hold or an unresolved conflict.
    let hasChangeCounts: Bool

    var changeKinds: [ChangeKind] {
        ChangeKind.allCases.filter { safari[$0] != nil || chrome[$0] != nil }
    }

    var deletions: Int { (safari[.deleted] ?? 0) + (chrome[.deleted] ?? 0) }
}

/// What the Sync Scope page counts in the current contents. An item is a sync item, so a pair of copies counts once,
/// and the root pairs themselves are never counted.
struct SyncScopeCounts: Equatable {
    /// Items that take part in sync, by root pair.
    let synced: [SyncRoot: Int]
    /// Items any rule leaves out.
    let excluded: Int
    /// One per entry in the review sheet. A folder includes its descendants.
    let unmatched: Int
    /// Items each rule leaves out. An item that several rules match counts under each of them.
    let byRule: [SyncIgnoreRule: Int]

    var syncedTotal: Int { synced.values.reduce(0, +) }
}

extension SyncPreview {
    /// Keep the same order as the choices in the sheet.
    var pendingConflictCounts: [(kind: SyncConflict.Kind, count: Int)] {
        var counts: [(kind: SyncConflict.Kind, count: Int)] = []
        for conflict in conflicts where conflict.choice == nil {
            if let index = counts.firstIndex(where: { $0.kind == conflict.id.kind }) {
                counts[index].count += 1
            } else {
                counts.append((conflict.id.kind, 1))
            }
        }
        return counts
    }
}

/// A rule that leaves an item out of sync. `direct` is true when the item is the topmost item the rule leaves out in that
/// browser's read: the folder or bookmark the rule matches, rather than something inside a matching folder.
struct ItemExclusion: Equatable {
    let rule: SyncIgnoreRule
    let direct: Bool
}

/// How an approved sync stands, in the words History uses.
enum SyncHistoryStatus: Equatable {
    case synced, waiting, stopped, cancelled, closedForReview

    init(_ run: ApplyPlan) {
        switch run.status {
        case "complete": self = .synced
        case "reviewed": self = .closedForReview
        case "prepared":
            switch run.notice {
            case .failed, .uncertainCreate: self = .stopped
            default: self = .waiting
            }
        // `held` is written only when a sync is cancelled.
        default: self = .cancelled
        }
    }
}

/// One row of History: an approved sync with the events recorded for it, oldest first, or an event of no listed sync.
/// An event row stands for `count` identical events listed next to each other: the newest one, and when the oldest happened.
/// Successful reads between them are not logged, so the events need not have followed one another without a break.
enum HistoryRow: Equatable, Identifiable {
    case sync(planID: UUID, date: Date, status: SyncHistoryStatus, events: [SyncLogEntry])
    case event(SyncLogEntry, count: Int, firstAt: Date)

    var id: String {
        switch self {
        case .sync(let planID, _, _, _): "sync-\(planID.uuidString)"
        case .event(let entry, _, _): "event-\(entry.id)"
        }
    }

    var date: Date {
        switch self {
        case .sync(_, let date, _, _): date
        case .event(let entry, _, _): entry.date
        }
    }

    /// Breaks ties between rows saved within the same millisecond by the order the log recorded them.
    fileprivate var logOrder: Int64 {
        switch self {
        case .sync(_, _, _, let events): events.first?.id ?? 0
        case .event(let entry, _, _): entry.id
        }
    }
}

/// The two child orders of an order conflict, lined up like a side-by-side diff.
/// Items keep their row when they belong to the longest run of items both browsers have in the same relative order.
/// Every other item takes a row of its own, at its position in the browser that has it there. Positions start at 0.
struct OrderDiff: Equatable {
    enum Row: Equatable {
        /// Each browser's own copy of the item, which can differ in title or URL.
        case same(safari: Int, SyncConflict.Item, chrome: Int, SyncConflict.Item)
        /// An item both browsers have, between different neighbors.
        case moved(BrowserSource, position: Int, SyncConflict.Item)
        case only(BrowserSource, position: Int, SyncConflict.Item)
        /// Stands for `count` consecutive `same` rows.
        case sameRun(count: Int)
    }

    let rows: [Row]
    /// Moved items, each counted once, plus the items only one browser has.
    let differences: Int

    /// With `collapsing`, three or more `same` rows in a row become one `sameRun`.
    init(safari: [SyncConflict.Item], chrome: [SyncConflict.Item], collapsing: Bool) {
        // common[i][j] is the length of the longest common subsequence of safari[i...] and chrome[j...].
        var common = Array(repeating: Array(repeating: 0, count: chrome.count + 1), count: safari.count + 1)
        for i in safari.indices.reversed() {
            for j in chrome.indices.reversed() {
                common[i][j] = safari[i].id == chrome[j].id ? common[i + 1][j + 1] + 1 : max(common[i + 1][j], common[i][j + 1])
            }
        }
        let safariIDs = Set(safari.map(\.id)), chromeIDs = Set(chrome.map(\.id))
        var rows: [Row] = []
        var i = 0, j = 0
        while i < safari.count || j < chrome.count {
            if i < safari.count, j < chrome.count, safari[i].id == chrome[j].id {
                rows.append(.same(safari: i, safari[i], chrome: j, chrome[j]))
                i += 1; j += 1
            } else if j == chrome.count || (i < safari.count && common[i + 1][j] >= common[i][j + 1]) {
                rows.append(chromeIDs.contains(safari[i].id) ? .moved(.safari, position: i, safari[i]) : .only(.safari, position: i, safari[i]))
                i += 1
            } else {
                rows.append(safariIDs.contains(chrome[j].id) ? .moved(.chrome, position: j, chrome[j]) : .only(.chrome, position: j, chrome[j]))
                j += 1
            }
        }
        let moved = safariIDs.intersection(chromeIDs).count - common[0][0]
        differences = moved + safariIDs.symmetricDifference(chromeIDs).count
        self.rows = collapsing ? Self.collapsed(rows) : rows
    }

    private static func collapsed(_ rows: [Row]) -> [Row] {
        var result: [Row] = []
        var run: [Row] = []
        func flush() {
            result += run.count >= 3 ? [.sameRun(count: run.count)] : run
            run = []
        }
        for row in rows {
            if case .same = row { run.append(row); continue }
            flush()
            result.append(row)
        }
        flush()
        return result
    }
}

private extension SyncLogEvent {
    /// Older logs still hold read starts, successful reads, and the contents the app made, which History leaves out.
    var isListedInHistory: Bool {
        switch self {
        case .acquiring, .acquired, .preview: false
        default: true
        }
    }
}

/// The reads and settings one build of the sync contents starts from.
private struct SyncContentsInputs {
    let epoch: UUID
    let scope: SyncScope
    let safari: BrowserSnapshot
    let chrome: BrowserSnapshot
    let installationID: UUID

    /// Read times are left out, so an unchanged read that arrives during a build does not discard it.
    func hasSameSource(as other: Self) -> Bool {
        epoch == other.epoch && scope.id == other.scope.id && scope.ignore == other.scope.ignore
            && safari.nodes == other.safari.nodes && chrome.nodes == other.chrome.nodes && installationID == other.installationID
    }
}

private extension ApplyPlan {
    var hasChanges: Bool {
        guard let batch = sync else { return false }
        return !batch.safariEdits.isEmpty || !batch.chromeEdits.isEmpty || !held.isEmpty || batch.preview?.conflicts.isEmpty == false
    }

    var conflictChoices: [SyncConflict.ID: BrowserSource] {
        Dictionary(uniqueKeysWithValues: (sync?.preview?.conflicts ?? []).compactMap { conflict in conflict.choice.map { (conflict.id, $0) } })
    }
}

/// The messages an extension sends about its bookmarks. Pairing, the remaining kind, is answered before the installation is checked.
private enum ChromeReport: String { case ping, snapshot, readError, applyPoll }

/// Opens a URL in a Chrome profile, given its folder name, or throws why Chrome could not open.
typealias ChromeOpener = @MainActor (_ profileDirectory: String, _ url: URL) async throws -> Void

enum ChromeProfileState: Equatable {
    case unread
    /// The profiles with the extension, by name.
    case listed([ChromeProfile])
    case unreadable(reason: String)
}

/// A pairing in progress, or one that got no reply. The token is valid only while the pairing waits.
struct ChromePairing: Equatable {
    enum State: Equatable {
        case waiting(token: UUID, opens: Int, lastOpenedAt: Date)
        case failed(reason: String)
    }
    let profileDirectory: String
    var state: State
    var isWaiting: Bool { if case .waiting = state { true } else { false } }
}

/// How the last pairing ended. Kept in memory only.
enum ChromePairingOutcome: Equatable {
    /// The connected installation replied, so the connection and sync stay as they were.
    case sameExtension
    case newExtension
    /// An approved sync appeared before the token arrived, so the connection was not changed.
    case keptForApprovedSync

    var message: String {
        switch self {
        case .sameExtension: String(localized: "Connected to the same extension. Sync continues as before.")
        case .newExtension: String(localized: "Connected to a new extension. Sync starts again from a first sync.")
        case .keptForApprovedSync:
            String(localized: "An approved sync remains, so the connection was not changed. Finish or cancel the sync, then connect again.")
        }
    }
}

/// Retain the reads shown in the confirmation sheet, including the contents of any folders being deleted.
enum BookmarkDeletion: Identifiable {
    struct Target {
        let node: BookmarkNode
        let snapshot: BrowserSnapshot

        var browser: BrowserSource { snapshot.key.source }
        var path: String { snapshot.path(for: node) }
    }

    case one(Target)
    case both(safari: Target, chrome: Target)

    var id: UUID {
        switch self {
        case .one(let target), .both(let target, _): target.node.id
        }
    }

    var targets: [Target] {
        switch self {
        case .one(let target): [target]
        case let .both(safari, chrome): [safari, chrome]
        }
    }

    var versionsDiffer: Bool {
        guard case let .both(safari, chrome) = self else { return false }
        return safari.node.title != chrome.node.title || safari.node.url != chrome.node.url
    }
}

/// A Safari edit made while Safari was open, written once Safari quits.
struct WaitingSafariEdit {
    let edit: BookmarkEdit
    /// The read the edit was made on. The edit is written only while the file still holds it.
    let observed: BrowserSnapshot

    var editBlocker: String {
        String(localized: "Both browsers are read-only until this change is applied or canceled.")
    }

    /// What the edit does once Safari quits. The edit was checked against `observed` before it was kept, so its items are there.
    var summary: String {
        func title(_ id: String) -> String { observed.nodes.first { $0.externalID == id }!.displayTitle(in: .safari) }
        return switch edit {
        case .delete(let id): String(localized: "Deletes “\(title(id))” when you quit Safari.")
        case .move(let id, _, _): String(localized: "Moves “\(title(id))” when you quit Safari.")
        case .createFolder(_, let name):
            String(localized: "Adds the folder “\(name.trimmingCharacters(in: .whitespacesAndNewlines))” when you quit Safari.")
        }
    }
}

@MainActor
final class PreviewModel: ObservableObject {
    @Published var safari = SourceViewState()
    @Published var chrome = SourceViewState()
    @Published private(set) var chromeProfiles = ChromeProfileState.unread
    /// Saved in the settings, so it stays across launches.
    @Published private(set) var chromeConnection: ChromeConnection?
    @Published private(set) var chromePairing: ChromePairing?
    @Published private(set) var chromePairingOutcome: ChromePairingOutcome?
    /// When the connected installation last reported, nil until it does after launch.
    @Published private(set) var chromeLastContact: Date?
    /// When another installation last reported. Kept in memory only.
    private var otherInstallationContact: Date?
    @Published var startupError: String?
    /// Why Chrome cannot reach this copy's Native Host, nil once it is registered or when separate storage keeps it from registering.
    @Published private(set) var chromeRegistrationIssue: String?
    @Published var scope: SyncScope?
    /// The sync contents: what syncing now would change. The model makes them again whenever the reads or settings change.
    @Published private(set) var applyPlan: ApplyPlan?
    @Published private(set) var recoveryIDChanges: [RecoveryIDChange]?
    /// True from the moment the contents are found outdated until a build matches the current reads or fails.
    @Published private(set) var buildingSyncContents = false
    /// True while the scope for this connection's first sync is being saved, before the contents are made from it.
    @Published private(set) var preparingFirstSync = false
    /// Conflict choices outlive each build while the same conflicts remain. Kept in memory only.
    private var conflictChoices: [SyncConflict.ID: BrowserSource] = [:]
    /// The person asked to see the contents while sync is paused, so they are made from each read until sync resumes.
    @Published private(set) var pausedContentsRequested = false
    @Published var applyHistory: [ApplyPlan] = []
    /// Why the person's last action failed. Success is not announced; the page itself shows the new state.
    @Published var actionError: String?
    @Published private(set) var syncFailure: SyncFailure?
    /// The sidebar owns its selection. Other actions can ask the window to show a page.
    let pageRequests = PassthroughSubject<WindowPage, Never>()
    /// The open sheet of the Sync page. Kept in memory only.
    @Published var sheet: SyncSheet? {
        didSet {
            if sheet != .conflicts { conflictKindFilter = nil }
        }
    }
    /// When set, the conflicts sheet steps only through unresolved conflicts of this kind.
    @Published private(set) var conflictKindFilter: SyncConflict.Kind?
    @Published private var pollStatus: SyncPollStatus?
    @Published private var scopeSyncedAt: Date?
    /// The Chrome roots the scope last synced, nil before its first sync.
    @Published private var syncedChromeRoots: [SyncRoot: String]?
    /// When a sync check last found both browsers already matching. Kept in memory only, beside the scope it was checked for.
    @Published private var matchConfirmed: (scope: UUID, date: Date)?
    /// A plan closed for review needs newly approved contents before sync continues.
    @Published private var reviewRequired = false
    @Published var deletesApproved = false {
        didSet { if deletesApproved { contentsChangedSinceReview = false } }
    }
    /// The contents were made again after the deletions in them were approved, so the approval was withdrawn.
    @Published private(set) var contentsChangedSinceReview = false
    @Published var busyApplying = false
    /// The Chrome edit waiting for the extension's checks. Only one at a time, and none survives a relaunch.
    @Published private(set) var chromeEdit: ChromeEdit?
    /// The Safari edit waiting for Safari to quit. Only one at a time, and none survives a relaunch.
    @Published private(set) var waitingSafariEdit: WaitingSafariEdit?
    @Published private(set) var paused: Bool
    @Published private(set) var backups: [BackupRecord] = []
    @Published private(set) var savingBackup = false
    @Published private(set) var lastManualBackup: BackupRecord?
    @Published private(set) var loginStatus = SMAppService.mainApp.status
    @Published var loginError: String?
    /// The access guide window is open while this is true; closing the window sets it back to false.
    @Published var showsAccessGuide = false
    @Published var showsChromeExtensionGuide = false
    @Published private(set) var mainWindowRequestCount = 0
    /// True once the Safari bookmarks file could be opened, regardless of whether the following read succeeded.
    @Published private(set) var accessGranted = false
    @Published private(set) var relaunchError: String?
    @Published private(set) var relaunching = false
    private var openedAccessGuideAutomatically = false
    private var openedMainWindowForMissingExtension = false
    private let log = Logger(subsystem: "com.mjun0812.BookmarkBridge", category: "monitor")
    private var monitorTask: Task<Void, Never>?
    private var pairingTask: Task<Void, Never>?
    private var wakeObserver: NSObjectProtocol?
    private var safariQuitObserver: NSObjectProtocol?
    private var safariReadTask: Task<Observation, Error>?
    private var safariGeneration = UUID()
    private var sourceEpoch = UUID()
    private var lastChromeSuccess: Date?
    private var stopped = false
    private let applyCoordinator: SyncCoordinator?
    var syncEvents: SyncEventLog? { applyCoordinator?.events }
    private let coordinator: (any ObservationRepository)?
    private let defaults: UserDefaults
    private let safariURL: URL
    private let isSafariRunning: @Sendable (URL) -> Bool
    private let chromeUserData: URL
    private let openChrome: ChromeOpener
    private var chromeGeneration = UUID()
    private var server: IPCServer?
    /// The connection the connected installation's extension keeps open, and the listen it opened it with. Kept in memory only.
    private var chromeListener: (connection: IPCConnection, requestId: UUID)?
    private let safariKey = SourceKey(source: .safari, profile: "default")

    /// `chromeUserData` and `openChrome` have no defaults, so a test cannot read or open the person's Chrome by leaving them out.
    init(directory: URL = BridgePaths.directory, repository: (any ObservationRepository)? = nil, defaults: UserDefaults = BridgePaths.defaults, safariURL: URL? = nil,
         chromeUserData: URL, openChrome: @escaping ChromeOpener,
         isSafariRunning: @escaping @Sendable (URL) -> Bool = { SafariWriter.isSafariRunningForLivePlist($0) }) {
        umask(0o077)
        self.defaults = defaults
        let monitoringPaused = defaults.bool(forKey: "monitorPaused")
        paused = monitoringPaused
        self.safariURL = safariURL ?? BridgePaths.safariBookmarks
        self.isSafariRunning = isSafariRunning
        self.chromeUserData = chromeUserData
        self.openChrome = openChrome
        if let saved = defaults.dictionary(forKey: "chromeConnection"), let profileDirectory = saved["profileDirectory"] as? String,
           let installation = (saved["installationID"] as? String).flatMap(UUID.init(uuidString:)) {
            chromeConnection = ChromeConnection(profileDirectory: profileDirectory, installationID: installation)
        }
        if let repository { coordinator = repository; applyCoordinator = nil }
        else {
            do {
                let target = SafariSyncTarget(url: self.safariURL,
                    backupDirectory: directory.appendingPathComponent("Safari Backups", isDirectory: true), isSafariRunning: isSafariRunning)
                let actor = try SyncCoordinator(url: directory.appendingPathComponent("observations.sqlite"), paused: monitoringPaused, safariTarget: target)
                coordinator = actor
                applyCoordinator = actor
            }
            catch { coordinator = nil; applyCoordinator = nil; startupError = String(localized: "Could not open app storage. \(error.localizedDescription)") }
        }
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil { Task { await start() } }
    }

    private func start() async {
        guard coordinator != nil else { return }
        var startingIPC = false
        do {
            try await restoreSavedState()
            startingIPC = true
            let server = try IPCServer(path: BridgePaths.socket)
            server.run { [weak self] data, connection in
                guard let self else { return Data() }
                return await self.serve(data, on: connection)
            }
            self.server = server
            registerNativeHost()
        } catch {
            startupError = String(localized: "Could not start the bookmark service. Check whether another copy of BookmarkBridge is running.")
            syncEvents?.record(.error(.startup, startingIPC ? .service : SyncLogReason(error)))
        }
        if !paused { await refreshSafari() }
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in await self?.wake() }
        }
        // The same app that keeps the file from being written, so the quit that ends a wait is the one the write checks.
        let safariApp = BridgePaths.safariApp(guarding: safariURL) ?? "com.apple.Safari"
        safariQuitObserver = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didTerminateApplicationNotification,
                                                                               object: nil, queue: .main) { [weak self] notification in
            guard (notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier == safariApp else { return }
            Task { @MainActor in await self?.safariQuit() }
        }
        await refreshChromeProfiles()
        monitorTask = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(120)) } catch { return }
                guard let self, !self.stopped else { return }
                self.refreshLoginStatus()
                self.expireChrome()
                await self.refreshChromeProfiles()
                // Edits can be made while paused, and a quit noticed while Safari still looked open would otherwise leave the edit waiting.
                await self.writeWaitingSafariEdit()
                if !self.paused { await self.refreshSafari() }
            }
        }
        // Until Chrome is connected or while no profile has the extension, read the profile list often so an install connects within seconds.
        pairingTask = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(10)) } catch { return }
                guard let self, !self.stopped else { return }
                if self.chromeConnection == nil || !self.hasChromeExtensionInstalled { await self.refreshChromeProfiles() }
                await self.checkChromePairing()
            }
        }
    }

    /// Puts back the saved scope, history, and latest read of each browser, as at launch.
    func restoreSavedState() async throws {
        guard let coordinator else { return }
        await restoreApplyState()
        safari.observation = try await coordinator.saved(safariKey)
        safari.phase = safari.observation == nil ? .waiting : .saved
        await restoreChromeObservation(generation: chromeGeneration)
    }

    /// Points Chrome's host manifest at the Native Host inside `app`. Only a copy under an Applications folder registers,
    /// so a development build or an instance with separate storage never takes the registration from the person's own copy.
    func registerNativeHost(app: URL = Bundle.main.bundleURL, home: URL = FileManager.default.homeDirectoryForCurrentUser,
                            environment: [String: String] = ProcessInfo.processInfo.environment) {
        chromeRegistrationIssue = nil
        guard environment["BOOKMARKBRIDGE_HOME"] == nil else { return }
        let app = app.resolvingSymlinksInPath()
        // The trailing slash keeps a folder such as /ApplicationsOld from counting as Applications.
        let folders = [URL(fileURLWithPath: "/Applications"), home.appendingPathComponent("Applications")].map { $0.resolvingSymlinksInPath().path + "/" }
        guard folders.contains(where: app.path.hasPrefix) else {
            chromeRegistrationIssue = String(localized: "BookmarkBridge registers with Chrome only from the Applications folder. Move it to Applications in your home folder or to /Applications, then open it again.")
            return
        }
        struct Manifest: Encodable {
            let name = "com.mjun0812.bookmarkbridge"
            let description = "Bookmark snapshots and approved Chrome changes for BookmarkBridge"
            let path: String
            let type = "stdio"
            let allowedOrigins = [BridgePaths.origin]
        }
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        // The same app always encodes to the same bytes, so an unchanged registration is left as it is.
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let manifest = home.appendingPathComponent("Library/Application Support/Google/Chrome/NativeMessagingHosts/com.mjun0812.bookmarkbridge.json")
        do {
            let data = try encoder.encode(Manifest(path: app.appendingPathComponent("Contents/MacOS/BookmarkBridgeNativeHost").path))
            if (try? Data(contentsOf: manifest)) == data { return }
            try FileManager.default.createDirectory(at: manifest.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: manifest, options: .atomic)
        } catch {
            chromeRegistrationIssue = String(localized: "Could not register BookmarkBridge with Chrome. \(error.localizedDescription)")
        }
    }

    /// Asks Chrome to check only when the contents changed, so the scheduled reads do not add a Chrome check each time.
    func refreshSafari() async {
        guard !busyApplying, safariReadTask == nil else { return }
        let before = safari.observation?.current.nodes
        _ = try? await acquireSafari()
        rebuildSyncContentsIfNeeded()
        if safari.observation?.current.nodes != before { requestChromeCheck() }
    }

    private func acquireSafari() async throws -> Observation {
        guard let coordinator else { throw AcquisitionError.transport }
        // An apply needs a read begun after its Chrome acquisition, even if a manual read was already running.
        if let pending = safariReadTask { _ = try? await pending.value }
        let generation = UUID()
        let epoch = sourceEpoch
        safariGeneration = generation
        safari.phase = .loading
        safari.error = nil
        safari.pendingDrop = nil
        let url = safariURL
        let key = safariKey
        let apply = applyCoordinator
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
                    if safari.needsFullDiskAccess {
                        accessGranted = false
                        if !openedAccessGuideAutomatically {
                            openedAccessGuideAutomatically = true
                            requestAccessGuide()
                        }
                    }
                } else { safari.phase = .saved }
                clearSyncContents()
                log.error("Safari acquisition failed; comparison stopped")
            }
            throw error
        }
    }

    private func acceptSafari(_ observation: Observation) {
        if safari.observation?.current.nodes != observation.current.nodes { clearSyncContents() }
        safari.observation = observation
        safari.phase = .fresh
        safari.error = nil
        safari.pendingDrop = nil
        safari.needsFullDiskAccess = false
        log.info("Safari acquisition succeeded nodes=\(observation.current.nodes.count)")
    }

    private func logAcquisitionError(_ error: Error, browser: BrowserSource) {
        if let drop = error as? AcquisitionDrop {
            syncEvents?.record(.acquisitionReview(browser, removed: drop.removedIDs.count))
        } else {
            syncEvents?.record(.error(browser == .safari ? .safariAcquisition : .chromeAcquisition, SyncLogReason(error)))
        }
    }

    /// Sync Now reads Safari again and asks Chrome to check at once; without a connection kept open, Chrome syncs at the
    /// extension's next check.
    var canSyncNow: Bool { syncScopeMatches && !paused }

    /// Reads Safari again and asks the extension, when it keeps a connection open, to check sync at once.
    func syncNow() async {
        await refreshSafari()
        requestChromeCheck()
    }

    /// Writes what waited for Safari to quit. A waiting edit is written here; a waiting sync writes at the extension's check,
    /// which reads Chrome again first, so Safari is not given changes from a Chrome read that is out of date.
    func safariQuit() async {
        await writeWaitingSafariEdit()
        if pollStatus?.phase == .waitingForSafari, !isSafariRunning(safariURL) {
            pollStatus = .waitingForChrome
        }
        if canSyncNow { await syncNow() }
    }

    /// When the app last made sure both browsers match: a finished sync, or a sync check that found nothing to change.
    var lastSyncedAt: Date? {
        guard let id = connectedScope?.id else { return nil }
        let confirmed = matchConfirmed.flatMap { $0.scope == id ? $0.date : nil }
        return [scopeSyncedAt, confirmed].compactMap { $0 }.max()
    }

    /// The extension shows this as the time changes were last applied, so a check that found nothing to change does not move it.
    private var lastAppliedAt: Date? { connectedScope == nil ? nil : scopeSyncedAt }

    private var connectedScope: SyncScope? {
        guard let scope, chromeConnection?.owns(scope) == true else { return nil }
        return scope
    }

    var approvedRun: ApplyPlan? { applyHistory.first { $0.status == "prepared" } }

    /// The approved sync waits for the person to check a Chrome creation the extension could not confirm.
    var approvedSyncAwaitsCreateReview: Bool {
        approvedRun?.sync.map { $0.uncertainCreateAttempt != nil && $0.chromePending != nil } == true
    }

    /// History newest first. Events recorded under a plan that is no longer kept, or that was never approved, stand alone.
    /// Identical events next to each other on the same day share one row, so a failure that recurs at every check takes one line.
    func historyRows(_ entries: [SyncLogEntry]) -> [HistoryRow] {
        let listed = entries.filter(\.event.isListedInHistory)
        let kept = Set(applyHistory.map(\.id))
        let byPlan = Dictionary(grouping: listed.filter { $0.planID.map(kept.contains) == true }, by: { $0.planID! })
        let syncs = applyHistory.map { run in
            let events = (byPlan[run.id] ?? []).sorted { $0.id < $1.id }
            return HistoryRow.sync(planID: run.id, date: events.first?.date ?? run.backupObservedAt ?? .distantPast,
                                   status: SyncHistoryStatus(run), events: events)
        }
        let others = listed.filter { $0.planID.map(kept.contains) != true }.map { HistoryRow.event($0, count: 1, firstAt: $0.date) }
        return (syncs + others).sorted { ($0.date, $0.logOrder) > ($1.date, $1.logOrder) }.reduce(into: []) { rows, row in
            if case .event(let newer, let count, _) = rows.last, case .event(let older, _, _) = row,
               newer.event == older.event, newer.planID == older.planID, Calendar.current.isDate(newer.date, inSameDayAs: older.date) {
                rows[rows.count - 1] = .event(newer, count: count + 1, firstAt: older.date)
            } else {
                rows.append(row)
            }
        }
    }

    /// Everything that needs the person, highest priority first. Derived from the current state each time, never stored.
    var attention: [SyncAttention] {
        var items: [SyncAttention] = []
        if let startupError { items.append(.startupFailed(reason: startupError)) }
        if canShowAccessGuide {
            items.append(.safariAccess)
        } else if safari.phase == .failed, safari.pendingDrop == nil {
            items.append(.safariUnreadable(reason: safari.error ?? ""))
        }
        items += chromeConnectionAttention
        if chrome.phase == .failed, chrome.pendingDrop == nil {
            items.append(.checkExtension(reason: chrome.error ?? ""))
        } else if let pollStatus, pollStatus.phase == .reloadExtension {
            items.append(.checkExtension(reason: pollStatus.message))
        }
        if let chromeRegistrationIssue { items.append(.chromeNotRegistered(reason: chromeRegistrationIssue)) }
        for browser in BrowserSource.allCases {
            guard let pending = pendingDrop(for: browser) else { continue }
            items.append(.acquisitionReview(browser, removed: pending.drop.removedIDs.count,
                                            synced: pending.drop.syncedRemovalCount(scope: scope, installationID: pending.installationID),
                                            folders: pending.drop.removedTopLevelFolders))
        }
        let uncertainCreate = approvedSyncAwaitsCreateReview
        if uncertainCreate { items.append(.uncertainCreate) }
        if let syncFailure {
            items.append(.syncStopped(reason: syncFailure.message))
        } else if let pollStatus, pollStatus.phase == .review, !uncertainCreate {
            items.append(.syncStopped(reason: pollStatus.message))
        }
        if let syncRootIssue { items.append(.foldersUnavailable(reason: syncRootIssue)) }
        if connectionMatches, chromeRootsChanged { items.append(.chromeRootsChanged) }
        if syncScopeMatches, !paused, approvedRun == nil { items += approvalAttention }
        return items
    }

    /// What keeps the app from reaching the chosen Chrome profile, or what the person must choose before it can.
    private var chromeConnectionAttention: [SyncAttention] {
        var items: [SyncAttention] = []
        if case .unreadable(let reason) = chromeProfiles { items.append(.chromeUnavailable(reason: reason)) }
        if let approvedRun, chromeConnection?.owns(approvedRun.scope) != true { items.append(.connectionChanged) }
        if case .failed(let reason) = chromePairing?.state { items.append(.chromePairingFailed(reason: reason)) }
        guard case .listed(let profiles) = chromeProfiles else { return items }
        if profiles.isEmpty {
            items.append(.installExtension)
        } else if let chromeConnection {
            if chromeIsSilent { items.append(.chromeSilent(profile: chromeProfileName(chromeConnection.profileDirectory))) }
        } else if profiles.count > 1 {
            items.append(.chooseChromeProfile)
        }
        return items
    }

    /// The chosen profile is gone, or, while the connected installation's read is not fresh, another installation reported
    /// after it last did.
    private var chromeIsSilent: Bool {
        guard let chromeConnection, case .listed(let profiles) = chromeProfiles else { return false }
        if !profiles.contains(where: { $0.directory == chromeConnection.profileDirectory }) { return true }
        guard chrome.phase != .fresh, let otherInstallationContact else { return false }
        return chromeLastContact.map { otherInstallationContact > $0 } ?? true
    }

    /// Reconnecting is offered only while the connection has a problem: the last pairing got no reply, or the profile is silent.
    /// A failed pairing with another profile leaves the connection working, so it counts only when it was for the connected profile.
    var chromeConnectionNeedsRepair: Bool {
        guard let chromeConnection else { return false }
        if let chromePairing, !chromePairing.isWaiting, chromePairing.profileDirectory == chromeConnection.profileDirectory { return true }
        return chromeIsSilent
    }

    /// Dismisses a pairing that got no reply and keeps syncing with the connection there is, which the pairing never changed.
    func keepCurrentChromeConnection() {
        guard chromeConnection != nil, chromePairing?.isWaiting == false else { return }
        chromePairing = nil
    }

    /// The profile's name in Chrome, or its folder name once it is no longer listed.
    func chromeProfileName(_ directory: String) -> String {
        guard case .listed(let profiles) = chromeProfiles, let profile = profiles.first(where: { $0.directory == directory }) else { return directory }
        return profile.name
    }

    /// What must be approved before sync continues: from the sync contents when there are any, otherwise from the last sync
    /// check. The check stands in while the contents are being made, so an item does not vanish and return on each change,
    /// and it is cleared whenever a read fails, so nothing stale stands in for contents that cannot be made.
    private var approvalAttention: [SyncAttention] {
        if let plan = applyPlan { return approvalAttention(for: plan) }
        // A failure to make the contents means the holds the last check reported may no longer apply.
        guard syncFailure == nil, let pollStatus, pollStatus.phase == .waitingForApproval else { return [] }
        switch pollStatus.logEvent {
        case .conflict(let unresolved, let held):
            return (unresolved > 0 ? [.conflicts(unresolved)] : []) + (held > 0 ? [.heldChanges] : [])
        case .held(.deleteApproval): return [.deletions(nil)]
        case .held(.firstApproval): return [.firstSync]
        case .held(.largeApproval), .held(.rulesChanged), .held(.reviewClosed): return [.reviewChanges]
        default: return []
        }
    }

    /// The same holds a sync check applies, so contents without any are the ones the next check syncs on its own.
    private func approvalAttention(for plan: ApplyPlan) -> [SyncAttention] {
        guard let batch = plan.sync, let preview = batch.preview else { return [] }
        var items: [SyncAttention] = []
        let unresolved = preview.conflicts.count { $0.choice == nil }
        if unresolved > 0 { items.append(.conflicts(unresolved)) }
        if !plan.held.isEmpty { items.append(.heldChanges) }
        let deletions = (batch.safariEdits + batch.chromeEdits).count { $0.kind == .deleted }
        if deletions > 0 && !deletesApproved { items.append(.deletions(deletions)) }
        if batch.initial { items.append(.firstSync) }
        // A conflict already chosen still holds the sync check, which plans without the choice.
        else if deletesApproved || reviewRequired || plan.scope.ignore?.needsApproval == true || plan.requiresLargeApproval
                    || (unresolved == 0 && !preview.conflicts.isEmpty) {
            items.append(.reviewChanges)
        }
        return items
    }

    /// The current contents need the person's approval before they are synced.
    var needsSyncReview: Bool { applyPlan.map { !approvalAttention(for: $0).isEmpty } ?? false }

    var syncReviewSummary: SyncSummary? {
        guard paused || needsSyncReview, let summary = syncSummary else { return nil }
        guard paused || summary.hasChangeCounts || canOpenSheet(.choices) else { return nil }
        return summary
    }

    var syncSummary: SyncSummary? {
        guard let plan = applyPlan, let batch = plan.sync, let preview = batch.preview else { return nil }
        func counts(_ edits: [SyncEdit]) -> [ChangeKind: Int] { Dictionary(grouping: edits, by: \.kind).mapValues(\.count) }
        let shared = batch.items.count { $0.excluded != true && $0.safariID != nil && $0.chromeID != nil && !SyncRoot.itemIDs.contains($0.id) }
        return SyncSummary(safari: counts(batch.safariEdits), chrome: counts(batch.chromeEdits), alreadyInBoth: shared,
                           conflicts: preview.conflicts.count, held: plan.held.count,
                           hasChangeCounts: plan.held.isEmpty && !preview.hasUnresolvedConflicts)
    }

    var needsAttention: Bool { attention.contains(where: \.needsAction) }

    /// Sync is on and nothing is left to sync: the current contents change nothing, or, while there are none, the latest sync
    /// check found both browsers matching.
    var bothBrowsersMatch: Bool {
        guard !paused, syncScopeMatches, chrome.canPreview, approvedRun == nil, !buildingSyncContents else { return false }
        if let plan = applyPlan { return !plan.hasChanges && !needsSyncReview }
        return pollStatus?.phase == .upToDate || pollStatus?.phase == .synced
    }

    /// Sync is on and changes are on their way: approved and waiting, or small enough to sync at Chrome's next check
    /// without approval.
    var syncInProgress: Bool {
        guard !paused, syncScopeMatches, chrome.canPreview else { return false }
        if approvedRun != nil { return !approvedSyncStopped && !waitingForSafari }
        return applyPlan.map { $0.hasChanges && !needsSyncReview } ?? false
    }

    /// The approved sync stopped on a failure, as the attention list shows, rather than syncing.
    var approvedSyncStopped: Bool {
        approvedRun != nil && (syncFailure != nil || pollStatus?.phase == .review)
    }

    /// A write waits for Safari to quit: an edit made while Safari was open, or an approved sync that reached Safari while it was.
    var waitingForSafari: Bool {
        waitingSafariEdit != nil || (approvedRun != nil && syncFailure == nil && pollStatus?.phase == .waitingForSafari)
    }

    /// A separate verification instance can have a different app guarding its test file. Never quit it or the user's Safari.
    private var safariToQuit: NSRunningApplication? {
        guard waitingForSafari, let bundleID = BridgePaths.safariApp(guarding: safariURL, environment: [:]) else { return nil }
        return NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first
    }

    var canRequestSafariQuit: Bool { safariToQuit != nil }

    func confirmSafariQuit() {
        guard let app = safariToQuit else { return }
        let alert = NSAlert()
        alert.messageText = String(localized: "Quit Safari to apply changes?")
        alert.informativeText = String(localized: "Save any work in Safari first. You can also leave it open and apply the changes the next time you quit.")
        alert.addButton(withTitle: String(localized: "Keep Safari Open"))
        alert.addButton(withTitle: String(localized: "Quit Safari"))
        NSApp.activate()
        guard alert.runModal() == .alertSecondButtonReturn, safariToQuit == app else { return }
        // Sending a quit request does not imply Safari has exited. The existing termination observer resumes writes.
        if !app.terminate() {
            actionError = String(localized: "Could not ask Safari to quit. Quit Safari from its menu to apply changes.")
        }
    }

    enum SyncState: Equatable {
        case paused, off, connecting, stopped, needsAttention, synced(lastSync: Date?), syncing, waitingForChrome, waitingForSafari
    }

    /// How sync is doing apart from anything that needs the person, which the status line shows.
    var syncState: SyncState {
        if paused { return .paused }
        if !syncScopeMatches {
            if chromeConnection == nil { return chromePairing?.isWaiting == true ? .connecting : .off }
            // Once Chrome reports, the app prepares the first sync on its own, so until then it is waiting rather than off.
            return chrome.canPreview ? .off : .waitingForChrome
        }
        if approvedSyncStopped { return .stopped }
        if needsAttention { return .needsAttention }
        if waitingForSafari { return .waitingForSafari }
        if bothBrowsersMatch { return .synced(lastSync: lastSyncedAt) }
        // With Chrome connected, what is left is the app reading Safari or working out the contents.
        if syncInProgress || buildingSyncContents || chrome.canPreview { return .syncing }
        return .waitingForChrome
    }

    /// The menu bar's first line: the most urgent item that needs the person, otherwise how sync is doing.
    var statusLine: String {
        if let item = attention.first(where: \.needsAction) { return item.title }
        switch syncState {
        case .paused: return String(localized: "Sync is paused")
        case .off: return String(localized: "Sync is off")
        case .connecting: return String(localized: "Connecting to Chrome…")
        // The attention list names the reason first, so these only stand in if it ever does not.
        case .stopped, .needsAttention: return SyncAttention.syncStopped(reason: "").title
        case .synced(let lastSync):
            let result: String
            if let preview = applyPlan?.sync?.preview, !preview.unmatched.isEmpty {
                result = String(localized: "Synced: \(preview.syncedItems.values.reduce(0, +)) · Unmatched: \(preview.unmatched.count)")
            } else {
                result = String(localized: "Synced")
            }
            return lastSync.map { String(localized: "\(result) · Last sync \($0.shortDisplay)") } ?? result
        case .syncing: return String(localized: "Syncing…")
        case .waitingForChrome: return String(localized: "Waiting for Chrome")
        case .waitingForSafari: return String(localized: "Will write to Safari when you quit it")
        }
    }

    /// Opens the access guide when Safari access comes first; otherwise selects the Sync page for the window to show.
    func performStatusLineAction() {
        if attention.first(where: \.needsAction) == .safariAccess { requestAccessGuide() }
        else { pageRequests.send(.sync) }
    }

    var syncIsOn: Bool { syncScopeMatches && !paused }

    /// The first sync of this connection's scope was approved: it is waiting or done.
    var syncStarted: Bool { syncScopeMatches && (approvedRun != nil || syncedChromeRoots != nil) }

    /// The switch pauses and resumes a sync that has started. A sync paused before its first sync can still be resumed.
    var showsSyncSwitch: Bool { paused || syncStarted }

    var canToggleSync: Bool { showsSyncSwitch && startupError == nil && !busyApplying }

    /// Off pauses and on resumes. Starting sync is Start Sync's job, so the switch never saves a scope.
    func setSyncOn(_ on: Bool) async {
        guard canToggleSync, on == paused else { return }
        await setPaused(!on)
    }

    enum SyncSetupState: Equatable {
        case connecting(profile: String)
        case waitingForChrome(profile: String)
        case reviewFirstSync
        case foldersChanged
        /// The attention list says what to do, such as choosing a profile or fixing the folders.
        case needsAttention
    }

    /// What sync waits for before it starts, while there is no switch to pause or resume it.
    var syncSetupState: SyncSetupState? {
        guard !showsSyncSwitch else { return nil }
        guard let chromeConnection else {
            guard let chromePairing, chromePairing.isWaiting else { return .needsAttention }
            return .connecting(profile: chromeProfileName(chromePairing.profileDirectory))
        }
        if connectionMatches, chromeRootsChanged { return .foldersChanged }
        if !chrome.canPreview { return .waitingForChrome(profile: chromeProfileName(chromeConnection.profileDirectory)) }
        return syncScopeMatches ? .reviewFirstSync : .needsAttention
    }

    func setPaused(_ value: Bool) async {
        defer { settleSheet() }
        paused = value
        invalidateSyncInputs()
        conflictChoices = [:]
        pausedContentsRequested = false
        if value { syncFailure = nil }
        defaults.set(value, forKey: "monitorPaused")
        await applyCoordinator?.setPaused(value)
        guard paused == value else { return }
        actionError = nil
        log.notice("Monitoring paused=\(value)")
        guard !value else { return }
        await refreshSafari()
        requestChromeCheck()
    }

    private func invalidateSyncInputs() {
        chromeGeneration = UUID()
        sourceEpoch = UUID()
        chrome.phase = chrome.observation == nil ? .waiting : .saved
        safari.phase = safari.observation == nil ? .waiting : .saved
        pollStatus = nil
        clearSyncContents()
    }

    func wake() async {
        defer { settleSheet() }
        chromeGeneration = UUID()
        sourceEpoch = UUID()
        safari.phase = safari.observation == nil ? .waiting : .saved
        chrome.phase = chrome.observation == nil ? .waiting : .saved
        lastChromeSuccess = nil
        pollStatus = nil
        clearSyncContents()
        log.notice("Wake; fresh browser observations required")
        guard !paused else { return }
        await refreshSafari()
        requestChromeCheck()
    }

    /// `now` lets a test reach the deadline without waiting five minutes.
    func expireChrome(now: Date = Date()) {
        defer { settleSheet() }
        // The edit keeps its own clock, since waking or pausing leaves the Chrome read stale and the check below would never run.
        if let edit = chromeEdit, edit.hasGoneSilent(at: now) {
            endChromeEdit(reason: .waitingForChrome, sent: edit.sentCommand)
            rebuildSyncContentsIfNeeded()
        }
        guard chrome.phase == .fresh, let lastChromeSuccess, now.timeIntervalSince(lastChromeSuccess) > 300 else { return }
        chrome.phase = .saved
        // Until Chrome checks in again, the last sync check no longer describes the browsers.
        pollStatus = nil
        chrome.error = String(localized: "Waiting for the next scheduled Chrome read. Check that Chrome is open and the extension is connected.")
        syncEvents?.record(.held(.waitingForChrome))
        clearSyncContents()
    }

    var loginEnabled: Bool { loginStatus == .enabled }
    var loginDescription: String {
        switch loginStatus {
        case .enabled: return String(localized: "Open at Login is enabled.")
        case .notRegistered: return String(localized: "Open at Login is disabled.")
        case .requiresApproval: return String(localized: "Approve Open at Login in System Settings.")
        case .notFound: return String(localized: "The app could not be found for Open at Login.")
        @unknown default: return String(localized: "Check the Open at Login status.")
        }
    }
    func refreshLoginStatus() { loginStatus = SMAppService.mainApp.status }
    func setLoginEnabled(_ value: Bool) async {
        loginError = nil
        do {
            if value { try SMAppService.mainApp.register() }
            else { try await SMAppService.mainApp.unregister() }
        } catch { loginError = String(localized: "Could not change Open at Login. \(error.localizedDescription)") }
        refreshLoginStatus()
        log.notice("Login registration status=\(self.loginStatus.rawValue)")
    }
    func openLoginSettings() { SMAppService.openSystemSettingsLoginItems() }

    var canShowAccessGuide: Bool { safari.needsFullDiskAccess }

    var hasChromeExtensionInstalled: Bool {
        if case .listed(let profiles) = chromeProfiles { !profiles.isEmpty } else { false }
    }

    var canShowChromeExtensionGuide: Bool {
        if case .listed(let profiles) = chromeProfiles { profiles.isEmpty } else { false }
    }

    func requestChromeExtensionGuide() {
        guard canShowChromeExtensionGuide else { return }
        showsChromeExtensionGuide = true
    }

    /// Keep the instructions chosen when the guide opened, even after the first successful read.
    private(set) var restoringSafariAccess = false

    func requestAccessGuide() {
        guard canShowAccessGuide else { return }
        if !showsAccessGuide { restoringSafariAccess = safari.observation != nil }
        showsAccessGuide = true
    }

    func requestMainWindow(page: WindowPage = .sync) {
        pageRequests.send(page)
        mainWindowRequestCount += 1
    }

    /// Checks only whether the file opens, so a denied check leaves the sync log and Safari state untouched.
    /// The single read after access is granted is not retried; scheduled and manual reads cover later failures.
    func checkAccess() async {
        guard !accessGranted, SafariReader.isReadable(safariURL) else { return }
        accessGranted = true
        if showsAccessGuide {
            showsAccessGuide = false
            if canShowChromeExtensionGuide { openedMainWindowForMissingExtension = true }
            requestMainWindow(page: .sync)
        }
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

    /// Neither an approved sync nor a running operation may be left behind on another connection: the approved sync could
    /// then neither finish nor be replaced by the new connection's scope.
    var canChangeChromeConnection: Bool { approvedRun == nil && !busyApplying }

    /// Reads which Chrome profiles have the extension, then pairs on its own when only one has.
    func refreshChromeProfiles() async {
        let userData = chromeUserData
        do { chromeProfiles = .listed(try await Task.detached { try ChromeProfileReader.profiles(in: userData) }.value) }
        catch { chromeProfiles = .unreadable(reason: error.localizedDescription) }
        if case .listed(let profiles) = chromeProfiles, profiles.isEmpty,
           !openedMainWindowForMissingExtension, !showsAccessGuide, !canShowAccessGuide {
            openedMainWindowForMissingExtension = true
            requestMainWindow(page: .sync)
        }
        await pairAutomatically()
    }

    /// Only once per launch: a pairing that got no reply stays until the person tries again, so Chrome does not keep opening tabs.
    private func pairAutomatically() async {
        guard chromeConnection == nil, chromePairing == nil, case .listed(let profiles) = chromeProfiles, profiles.count == 1 else { return }
        await connectChrome(to: profiles[0].directory)
    }

    /// Opens the pairing page in the profile, whose extension sends the page's token back with its installation ID.
    /// Choosing a profile, reconnecting, and trying again all start here.
    func connectChrome(to profileDirectory: String) async {
        // Chrome makes a new profile for a folder name it does not know, so only a listed profile is opened.
        guard canChangeChromeConnection, case .listed(let profiles) = chromeProfiles,
              profiles.contains(where: { $0.directory == profileDirectory }) else { return }
        chromePairingOutcome = nil
        chromePairing = ChromePairing(profileDirectory: profileDirectory, state: .waiting(token: UUID(), opens: 1, lastOpenedAt: Date()))
        await openPairingPage()
    }

    /// Opens the page again when no token arrived, since a page opened while Chrome starts may not reach the extension.
    /// `now` lets a test reach each deadline without waiting.
    func checkChromePairing(now: Date = Date()) async {
        guard let pairing = chromePairing, case .waiting(let token, let opens, let lastOpenedAt) = pairing.state else { return }
        let waited = now.timeIntervalSince(lastOpenedAt)
        if opens < 3, waited >= 10 {
            chromePairing?.state = .waiting(token: token, opens: opens + 1, lastOpenedAt: now)
            await openPairingPage()
        } else if opens >= 3, waited >= 20 {
            let name = chromeProfileName(pairing.profileDirectory)
            chromePairing?.state = .failed(reason: String(localized: "The extension in the “\(name)” profile did not reply. In that profile, open chrome://extensions, check that the BookmarkBridge extension is on, and reload it so that it is the same version as this app. If it still does not connect, open BookmarkBridge again from the Applications folder."))
        }
    }

    private func openPairingPage() async {
        guard let pairing = chromePairing, case .waiting(let token, _, _) = pairing.state else { return }
        do { try await openChrome(pairing.profileDirectory, BridgePaths.pairingURL(token: token)) }
        catch {
            // The token may have arrived, or a newer pairing started, while Chrome was opening.
            guard case .waiting(let current, _, _) = chromePairing?.state, current == token else { return }
            chromePairing?.state = .failed(reason: error.localizedDescription)
        }
    }

    /// Ends a pairing whose token came back. Changing the connection is checked again here, because an approved sync can
    /// appear between opening Chrome and the token's arrival.
    private func pair(_ message: MessageEnvelope) async -> Data {
        let sender = message.installationID
        var waitingToken: UUID?
        if case .waiting(let token, _, _) = chromePairing?.state { waitingToken = token }
        guard let pairing = chromePairing, let waitingToken, message.pairingToken == waitingToken else {
            // A second page opened by a retry sends the token again after the first one connected.
            if waitingToken == nil, sender == chromeConnection?.installationID {
                return encodeResponse(message.requestId, type: "paired", accepted: true)
            }
            return encodeResponse(message.requestId, type: "paired", accepted: false,
                                  error: String(localized: "This pairing page is no longer valid. Connect again from BookmarkBridge."))
        }
        chromePairing = nil
        if sender == chromeConnection?.installationID {
            chromeLastContact = Date()
            chromePairingOutcome = .sameExtension
            return encodeResponse(message.requestId, type: "paired", accepted: true)
        }
        guard canChangeChromeConnection else {
            chromePairingOutcome = .keptForApprovedSync
            return encodeResponse(message.requestId, type: "paired", accepted: false, error: ChromePairingOutcome.keptForApprovedSync.message)
        }
        let connection = ChromeConnection(profileDirectory: pairing.profileDirectory, installationID: sender)
        // A first connection has no earlier sync to start again, so only a replaced connection reports how it ended.
        chromePairingOutcome = chromeConnection == nil ? nil : .newExtension
        if let edit = chromeEdit { endChromeEdit(reason: .superseded, sent: edit.sentCommand) }
        chromeConnection = connection
        closeChromeListener()
        defaults.set(["profileDirectory": connection.profileDirectory, "installationID": sender.uuidString], forKey: "chromeConnection")
        chromeGeneration = UUID()
        chrome = SourceViewState()
        lastChromeSuccess = nil
        chromeLastContact = Date()
        otherInstallationContact = nil
        pollStatus = nil
        syncFailure = nil
        clearSyncContents()
        await restoreChromeObservation(generation: chromeGeneration)
        return encodeResponse(message.requestId, type: "paired", accepted: true)
    }

    private func restoreChromeObservation(generation: UUID) async {
        guard let key = chromeConnection?.chromeKey else { return }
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

    /// The server's entry. A listen from the connected installation keeps `connection` open and returns nil, so the server
    /// neither replies nor closes it. Every other message is answered as `receive(_:)` answers it.
    func serve(_ data: Data, on connection: IPCConnection) async -> Data? {
        // Only the type is read first, so a snapshot's tree is not decoded twice.
        struct Header: Decodable { let type: MessageEnvelope.Kind }
        guard (try? JSONDecoder().decode(Header.self, from: data))?.type == .listen,
              let message = try? JSONDecoder().decode(MessageEnvelope.self, from: data),
              (try? message.validate()) != nil else { return await receive(data) }
        guard let chromeConnection, message.installationID == chromeConnection.installationID else {
            otherInstallationContact = Date()
            return encodeNotSelected(message.requestId)
        }
        chromeLastContact = Date()
        closeChromeListener()
        chromeListener = (connection, message.requestId)
        requestChromeCheck()
        return nil
    }

    /// Asks the connected installation's extension to check sync now, through the connection it keeps open.
    /// Without one, sync waits for the extension's next check.
    func requestChromeCheck() {
        guard let listener = chromeListener else { return }
        do { try listener.connection.send(encodeResponse(listener.requestId, type: "checkNow", accepted: true)) }
        // The extension closed the connection. It opens a new one when it can, and checks on its own until then.
        catch { closeChromeListener() }
    }

    private func closeChromeListener() {
        chromeListener?.connection.close()
        chromeListener = nil
    }

    /// The response does not wait for the sync contents, which are made again after it whenever the message changed the reads.
    func receive(_ data: Data) async -> Data {
        let response = await handle(data)
        rebuildSyncContentsIfNeeded()
        return response
    }

    private func handle(_ data: Data) async -> Data {
        let message: MessageEnvelope
        do { message = try JSONDecoder().decode(MessageEnvelope.self, from: data) }
        catch {
            chromeGeneration = UUID()
            logAcquisitionError(error, browser: .chrome)
            chrome.fail(error)
            pollStatus = nil
            clearSyncContents()
            return encodeResponse(UUID(), type: "rejected", accepted: false, error: error.localizedDescription)
        }
        if message.type == .pair { return await pair(message) }
        // A listen keeps its connection open, which only the server's entry can do.
        guard let report = ChromeReport(rawValue: message.type.rawValue) else {
            return encodeResponse(message.requestId, type: "rejected", accepted: false)
        }
        // Other profiles' extensions may be installed for other uses, so their reports are neither read nor logged.
        guard let chromeConnection, message.installationID == chromeConnection.installationID else {
            otherInstallationContact = Date()
            return encodeNotSelected(message.requestId)
        }
        chromeLastContact = Date()
        // A new pairing or a newer acquisition also invalidates continuations for the same installation.
        let generation = UUID()
        chromeGeneration = generation
        let key = chromeConnection.chromeKey
        chrome.pendingDrop = nil
        var processingApply = false
        var planning = false
        do {
            try message.validate()
            guard let coordinator else { throw AcquisitionError.transport }
            switch report {
            case .ping:
                chrome.phase = .loading
                chrome.error = nil
                return encodeResponse(message.requestId, type: "pong", accepted: true)
            case .readError:
                chrome.phase = .failed
                pollStatus = nil
                clearSyncContents()
                chrome.error = String(localized: "Could not read Chrome bookmarks. Check the connection and try again.")
                syncEvents?.record(.error(.chromeAcquisition, .browserRead))
                log.error("Chrome acquisition failed; comparison stopped")
                return encodeResponse(message.requestId, type: "readErrorReceived", accepted: true)
            case .applyPoll:
                guard !busyApplying, let applyCoordinator else {
                    processingApply = true
                    throw ApplyError.stopped(String(localized: "Sync is applying changes or the live extension installation ID is missing."),
                                             reason: busyApplying ? .applying : .missingInstallation)
                }
                busyApplying = true
                defer { busyApplying = false }
                let tree = try ChromeReader.parse(JSONEncoder().encode(message.payload!.nodes), requireBookmarks: false)
                let observation = try await applyCoordinator.ingestForSync(tree, for: key, installationID: message.installationID,
                    receipt: message.receipt, attempt: message.attempt, editResult: chromeEdit?.isResult(of: tree.nodes) == true)
                guard chromeGeneration == generation, !stopped else { throw AcquisitionError.transport }
                acceptChrome(observation)
                // The edit goes first, even while paused, so it and a sync never take turns changing the same Chrome tree.
                if var edit = chromeEdit {
                    switch edit.advance(tree.nodes, receipt: message.receipt, attempt: message.attempt) {
                    case .send(let command):
                        chromeEdit = edit
                        return encodeSyncResponse(message.requestId, count: tree.nodes.count,
                                                  status: SyncPollStatus(.applying, ApplyRunNotice.applyingChrome.label), command: command)
                    case .finished:
                        chromeEdit = nil
                        syncEvents?.record(.edited(.chrome, edit.edit.logPhase))
                    case .failed(let reason, let sent):
                        endChromeEdit(reason: reason, sent: sent)
                    }
                }
                if paused {
                    if message.attempt != nil { await restoreApplyState() }
                    return encodeSyncResponse(message.requestId, count: tree.nodes.count, status: .paused)
                }
                // A sync would change the Safari tree the waiting edit was made on, and the edit would then be dropped.
                if waitingSafariEdit != nil {
                    return encodeSyncResponse(message.requestId, count: tree.nodes.count,
                                              status: SyncPollStatus(.waitingForSafari, ApplyRunNotice.waitingForSafari.label))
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
                    installationID: message.installationID, receipt: message.receipt,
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
                // The check wrote Safari, and the approved sync needs a Chrome read made after that write to go on.
                // That next check sends a command or finishes, so checks do not keep asking for each other.
                if command == nil, status.phase == .waitingForChrome, approvedRun != nil { requestChromeCheck() }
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
                    acceptChrome(observation)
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
                    clearSyncContents()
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
                clearSyncContents()
                if drop != nil, message.attempt != nil || message.receipt != nil {
                    await restoreApplyState()
                }
                log.error("Chrome request failed; dispatch stopped")
            }
            if let drop, report == .applyPoll {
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

    private func acceptChrome(_ observation: Observation) {
        if chrome.observation?.current.nodes != observation.current.nodes { clearSyncContents() }
        chrome.observation = observation
        chrome.phase = .fresh
        chrome.error = nil
        chrome.pendingDrop = nil
        lastChromeSuccess = Date()
        otherInstallationContact = nil
        log.info("Chrome acquisition succeeded nodes=\(observation.current.nodes.count)")
    }

    private func encodeResponse(_ id: UUID, type: String, accepted: Bool, count: Int? = nil, error: String? = nil) -> Data {
        // Responses contain only fixed metadata and a bounded diagnostic, never the bookmark tree.
        try! JSONEncoder().encode(MessageResponse(protocolVersion: 1, requestId: id, type: type,
                                                  accepted: accepted, nodeCount: count, error: error))
    }

    private func encodeNotSelected(_ id: UUID) -> Data {
        try! JSONEncoder().encode(MessageResponse(protocolVersion: 1, requestId: id, type: "notSelected",
                                                  accepted: false, nodeCount: nil, error: nil, syncPhase: .notSelected))
    }

    /// Only the connected installation's reads are accepted, so a fresh Chrome read is always the connection's.
    var hasFreshReads: Bool { safari.canPreview && chrome.canPreview }
    var canReviewSync: Bool { hasFreshReads && !busyApplying }

    func pendingDrop(for browser: BrowserSource) -> (drop: AcquisitionDrop, installationID: UUID?)? {
        let state = browser == .safari ? safari : chrome
        return state.phase == .failed && applyCoordinator != nil ? state.pendingDrop : nil
    }

    func confirmDrop(for browser: BrowserSource, id: UUID) async {
        guard !busyApplying, !stopped, let actor = applyCoordinator,
              let drop = pendingDrop(for: browser)?.drop, drop.id == id else { return }
        busyApplying = true
        defer { busyApplying = false; rebuildSyncContentsIfNeeded() }
        do {
            _ = try await actor.confirmDrop(drop)
            acceptConfirmed([drop])
            pollStatus = nil
            actionError = nil
        } catch {
            syncEvents?.record(.error(.acquisitionConfirmation, SyncLogReason(error)))
            actionError = error.localizedDescription
        }
    }

    /// Shows the reads of `drops` as the browsers' contents, except one that a newer read replaced while it was confirmed.
    private func acceptConfirmed(_ drops: [AcquisitionDrop]) {
        for drop in drops where pendingDrop(for: drop.previous.key.source)?.drop.id == drop.id {
            switch drop.previous.key.source {
            case .safari: acceptSafari(drop.confirmed)
            case .chrome: acceptChrome(drop.confirmed)
            }
        }
    }

    /// The saved scope belongs to this Safari data and Chrome profile, and Chrome still has the roots it last synced.
    var syncScopeMatches: Bool { connectionMatches && !chromeRootsChanged }

    /// The saved scope belongs to this Safari data and the Chrome connection, which is known from the settings before Chrome
    /// reports after launch, so sync that is on is not shown as off in the meantime.
    private var connectionMatches: Bool {
        guard let scope, let chromeConnection else { return false }
        return scope.safariKey == safariKey && chromeConnection.owns(scope)
    }

    /// Chrome now has other roots than the ones the last sync used, such as after signing in to or out of Chrome.
    /// Before the first sync, or while the latest Chrome read has no roots sync can use, nothing has changed.
    private var chromeRootsChanged: Bool {
        guard let syncedChromeRoots, let snapshot = chrome.observation?.current,
              let roots = try? SyncRoot.nodes(in: snapshot) else { return false }
        return roots.mapValues(\.externalID) != syncedChromeRoots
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

    /// Items below the Chrome roots that sync leaves alone because Chrome also keeps an account copy of them,
    /// or nil unless Chrome has two roots of a kind and sync can choose the account one.
    var chromeDeviceOnlyItems: Int? {
        guard let snapshot = chrome.observation?.current, (try? SyncRoot.nodes(in: snapshot)) != nil else { return nil }
        let deviceRoots = snapshot.deviceOnlyRoots
        guard !deviceRoots.isEmpty else { return nil }
        return deviceRoots.reduce(0) { $0 + ChromePlanner.descendants($1, in: snapshot).count }
    }

    var canStartNewFirstSync: Bool { canReviewSync && !syncScopeMatches && syncRootIssue == nil }

    /// A build running meanwhile is discarded when the rules change, so editing does not wait for it. The rules belong to the
    /// saved scope, so they wait while that scope is another connection's, until both reads of this one save its own scope.
    var canEditIgnoreRules: Bool {
        !busyApplying && connectionMatches && approvedRun == nil
    }

    /// The counts the Sync Scope page shows, from the current contents of the saved scope and rules, or nil while there are none.
    var syncScopeCounts: SyncScopeCounts? {
        guard let plan = applyPlan, plan.scope.id == scope?.id, plan.scope.ignore == scope?.ignore,
              let batch = plan.sync, let preview = batch.preview else { return nil }
        return SyncScopeCounts(synced: preview.syncedItems,
                               excluded: batch.items.count { $0.excluded == true && !SyncRoot.itemIDs.contains($0.id) },
                               unmatched: preview.unmatched.count,
                               byRule: preview.excludedByRule.mapValues { $0.subtracting(SyncRoot.itemIDs).count })
    }

    /// The rule that Don’t Sync adds for `node`: a folder rule for a folder, a URL rule for a bookmark, or nil outside the synced folders.
    func exclusionRule(for node: BookmarkNode, in browser: BrowserSource) -> SyncIgnoreRule? {
        guard let snapshot = (browser == .safari ? safari : chrome).observation?.current,
              let roots = try? SyncRoot.nodes(in: snapshot) else { return nil }
        let rootPairs = Dictionary(uniqueKeysWithValues: roots.map { ($1.id, $0) })
        let byID = Dictionary(uniqueKeysWithValues: snapshot.nodes.map { ($0.id, $0) })
        var path: [String] = [], current = node
        while true {
            if let root = rootPairs[current.id] {
                guard let url = node.url else { return .folder(root, path) }
                return url.contains("*") ? .literalURL(url) : .url(url)
            }
            guard let parent = current.parentID.flatMap({ byID[$0] }) else { return nil }
            path.insert(current.title, at: 0)
            current = parent
        }
    }

    /// The external IDs of the items in `browser`'s latest read that the saved rules leave out, each with those rules in rule order.
    /// The rules are matched against the read itself, so the marks also show while there are no sync contents.
    func excludingRules(in browser: BrowserSource) -> [String: [ItemExclusion]] {
        guard let scope, let rules = scope.ignore?.rules, !rules.isEmpty,
              let snapshot = (browser == .safari ? safari : chrome).observation?.current,
              let roots = try? SyncRoot.nodes(in: snapshot) else { return [:] }
        // Folder rules follow titles down from the fixed root pair IDs, so the read's root items take those IDs, as in a sync plan.
        let ids = Dictionary(uniqueKeysWithValues: roots.map { ($1.id, $0.id) })
        var nodes = Dictionary(uniqueKeysWithValues: roots.map { ($0.id, $1) })
        var tree = Dictionary(uniqueKeysWithValues: roots.map { root, node in
            (root.id, SyncValue(title: node.title, url: nil, parent: scope.id, position: 0))
        })
        for node in roots.values.flatMap({ ChromePlanner.descendants($0, in: snapshot) }) {
            nodes[node.id] = node
            tree[node.id] = SyncValue(title: node.title, url: node.url, parent: ids[node.parentID!] ?? node.parentID!, position: node.position)
        }
        let children = Dictionary(grouping: tree.keys, by: { tree[$0]!.parent })
        var result: [String: [ItemExclusion]] = [:]
        for rule in rules {
            let matches = SyncIgnoreMatcher([rule]).matches(in: tree)
            var pending = Array(matches), inside: Set<UUID> = []
            while let id = pending.popLast() {
                for child in children[id, default: []] where inside.insert(child).inserted { pending.append(child) }
            }
            for id in matches { result[nodes[id]!.externalID, default: []].append(ItemExclusion(rule: rule, direct: true)) }
            for id in inside { result[nodes[id]!.externalID, default: []].append(ItemExclusion(rule: rule, direct: false)) }
        }
        return result
    }

    /// Why Don’t Sync cannot be chosen for `node`, or nil. The current contents set aside an item that can’t be matched,
    /// with everything inside it, and rules do not apply there.
    func exclusionBlocker(for node: BookmarkNode, in browser: BrowserSource) -> String? {
        guard applyPlan?.sync?.items.contains(where: { $0.unmatched == true && $0.externalID(in: browser) == node.externalID }) == true else {
            return nil
        }
        return String(localized: "Items that can’t be matched, and the items inside them, can’t be left out of sync.")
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
        defer { busyApplying = false; rebuildSyncContentsIfNeeded() }
        do {
            self.scope = try await actor.updateIgnoreRules(rules, for: scope)
            clearSyncContents()
            pollStatus = nil
            actionError = nil
            return true
        } catch { actionError = error.localizedDescription; return false }
    }

    var canApproveSync: Bool {
        guard !paused, !buildingSyncContents, syncContentsInputs != nil, let plan = applyPlan,
              plan.scope.id == scope?.id, plan.scope.ignore == scope?.ignore, let batch = plan.sync, let preview = batch.preview else { return false }
        return plan.held.isEmpty && !preview.hasUnresolvedConflicts && (!batch.deletes || deletesApproved)
    }

    func restoreApplyState() async {
        do {
            if let state = try await applyCoordinator?.applyState() {
                let changedScope = scope?.id != state.scope?.id
                scope = state.scope
                if let plan = applyPlan, changedScope || plan.scope.ignore != state.scope?.ignore { clearSyncContents() }
                if changedScope { syncFailure = nil; conflictChoices = [:] }
                scopeSyncedAt = state.lastSyncedAt
                syncedChromeRoots = state.syncedChromeRoots
                reviewRequired = state.reviewRequired
                applyHistory = state.history
                backups = try await applyCoordinator?.backups() ?? []
            }
        } catch {
            syncEvents?.record(.error(.history, SyncLogReason(error)))
            actionError = error.localizedDescription
        }
        // The saved scope, rules, or approved sync may have changed, such as after a cancelled sync.
        rebuildSyncContentsIfNeeded()
    }

    /// Saves both browsers' roots as the sync scope. The scope of a new connection or of new Chrome folders has no baseline,
    /// so nothing is written to either browser and every sync check waits until the first sync is approved with Start Sync.
    /// A failure stops sync rather than an action of the person's, so it is listed under Needs Your Attention.
    func startNewFirstSync() async {
        guard canStartNewFirstSync, let actor = applyCoordinator, let source = safari.observation?.current,
              let target = chrome.observation?.current, let identity = chromeConnection?.installationID else { return }
        busyApplying = true
        defer { busyApplying = false; rebuildSyncContentsIfNeeded() }
        do {
            let enabled = try await actor.enableSync(safari: source, chrome: target, installationID: identity)
            if scope?.id != enabled.id {
                scopeSyncedAt = nil
                syncedChromeRoots = nil
                reviewRequired = false
                syncFailure = nil
                conflictChoices = [:]
                pollStatus = .initialApproval
            }
            scope = enabled
            clearSyncContents()
        } catch {
            syncEvents?.record(.error(.syncEnablement, SyncLogReason(error)))
            syncFailure = SyncFailure(reason: SyncLogReason(error), message: error.localizedDescription)
        }
    }

    func chooseConflict(_ id: SyncConflict.ID, browser: BrowserSource) {
        guard applyPlan?.sync?.preview?.conflicts.contains(where: { $0.id == id }) == true else { return }
        conflictChoices[id] = browser
        rebuildSyncContentsIfNeeded()
        if sheet == .conflicts, conflictToChoose == nil { sheet = nil }
    }

    /// The conflict the conflicts sheet shows: the first in the current contents that has no choice yet. The choices are
    /// kept apart from the contents, which are made again after each choice, so the next conflict shows while they are.
    /// Paused contents cannot be approved, so their conflicts are not chosen.
    var conflictToChoose: SyncConflict? {
        guard !paused else { return nil }
        return applyPlan?.sync?.preview?.conflicts.first {
            conflictChoices[$0.id] == nil && (conflictKindFilter == nil || $0.id.kind == conflictKindFilter)
        }
    }

    /// Whether `sheet` has something to show now.
    func canOpenSheet(_ sheet: SyncSheet) -> Bool {
        switch sheet {
        case .conflicts: conflictToChoose != nil
        case .choices:
            !paused && applyPlan?.sync?.preview?.conflicts.isEmpty == false && applyPlan?.sync?.preview?.hasUnresolvedConflicts == false
        case .contents: applyPlan?.sync?.preview != nil
        case .deletions: applyPlan?.sync?.deletes == true
        case .unmatched: applyPlan?.sync?.preview?.unmatched.isEmpty == false
        case .uncertainCreate: approvedSyncAwaitsCreateReview
        }
    }

    func openSheet(_ sheet: SyncSheet) {
        if sheet == .conflicts { conflictKindFilter = nil }
        guard canOpenSheet(sheet) else { return }
        self.sheet = sheet
    }

    func openConflicts(kind: SyncConflict.Kind? = nil) {
        conflictKindFilter = kind
        guard canOpenSheet(.conflicts) else {
            conflictKindFilter = nil
            return
        }
        sheet = .conflicts
    }

    /// Keeps a sheet whose subject is gone open while new contents are on their way, showing that they are being updated,
    /// and closes it when none will come. While `busyApplying` is set, the operation that set it decides at its end.
    private func settleSheet() {
        guard let sheet, !busyApplying, !canOpenSheet(sheet), !buildingSyncContents, !preparingFirstSync else { return }
        self.sheet = nil
    }

    /// Paused sync reads neither browser on its own, so the contents are made only on request, with the item ID differences
    /// from the last sync that recovery checks before resuming. Pausing marks the Chrome read stale, so the contents may
    /// wait for Chrome's next read; the request stays until sync resumes.
    func checkContentsWhilePaused() async {
        guard paused else { return }
        pausedContentsRequested = true
        await refreshSafari()
        requestChromeCheck()
    }

    /// Contents were asked for while paused, and they wait for a fresh Chrome read.
    var pausedContentsWaitForChrome: Bool { paused && pausedContentsRequested && applyPlan == nil && !chrome.canPreview }

    /// The contents are outdated when there are none or a conflict choice changed since they were made.
    private var syncContentsOutdated: Bool {
        guard let plan = applyPlan else { return true }
        return plan.conflictChoices != conflictChoices
    }

    /// The inputs for new contents, or nil while they cannot be made: a read is missing or stale, sync is not on for this
    /// connection, the folders cannot be paired, something else is changing the state, an approved sync is still waiting, or an
    /// edit is being written to Chrome or waits for Safari to quit.
    private var syncContentsInputs: SyncContentsInputs? {
        guard !busyApplying, !paused || pausedContentsRequested, approvedRun == nil, chromeEdit == nil, waitingSafariEdit == nil,
              syncScopeMatches, syncRootIssue == nil,
              safari.canPreview, chrome.canPreview, let scope, let installationID = chromeConnection?.installationID,
              let safari = safari.observation?.current, let chrome = chrome.observation?.current else { return nil }
        return SyncContentsInputs(epoch: sourceEpoch, scope: scope, safari: safari, chrome: chrome, installationID: installationID)
    }

    /// The single place that makes the sync contents. Every operation that changes a read or a setting ends by calling it.
    /// The inputs are taken when the triggering operation ends, so the build stands for that state. A read that arrives
    /// before the build finishes makes its result outdated, and the loop builds again from the newer reads.
    private func rebuildSyncContentsIfNeeded() {
        defer { settleSheet() }
        if needsFirstSyncScope {
            preparingFirstSync = true
            Task {
                await startNewFirstSync()
                preparingFirstSync = false
                settleSheet()
            }
            return
        }
        guard !buildingSyncContents, syncContentsOutdated, var inputs = syncContentsInputs else { return }
        buildingSyncContents = true
        Task {
            while await buildSyncContents(from: inputs), syncContentsOutdated, let next = syncContentsInputs {
                inputs = next
            }
            buildingSyncContents = false
            settleSheet()
        }
    }

    /// Both browsers are read for a connection that has no scope of its own yet. Changed Chrome folders of the connection's own
    /// scope wait for the person instead, and a failed save is not retried until something clears the failure.
    private var needsFirstSyncScope: Bool {
        guard let chromeConnection, !preparingFirstSync, startupError == nil, !paused, !busyApplying, approvedRun == nil,
              syncFailure == nil, safari.canPreview, chrome.canPreview, syncRootIssue == nil else { return false }
        return scope.map { $0.safariKey != safariKey || !chromeConnection.owns($0) } ?? true
    }

    /// Returns false when the contents could not be made, so the same failure is not retried until something changes.
    private func buildSyncContents(from inputs: SyncContentsInputs) async -> Bool {
        guard let actor = applyCoordinator else { return false }
        let result: Result<(plan: ApplyPlan, idChanges: [RecoveryIDChange]?), Error>
        do {
            let plan = try await actor.previewSync(safari: inputs.safari, chrome: inputs.chrome, installationID: inputs.installationID,
                                                   choices: conflictChoices)
            result = .success((plan, paused ? try await actor.recoveryIDChanges(in: plan) : nil))
        } catch { result = .failure(error) }
        // A result from reads or settings that changed meanwhile is dropped without a trace; the caller builds again from the new ones.
        guard let current = syncContentsInputs, current.hasSameSource(as: inputs) else { return true }
        switch result {
        case .success(let built):
            clearSyncContents()
            recoveryIDChanges = built.idChanges
            applyPlan = built.plan
            if built.plan.sync?.deletes != true { contentsChangedSinceReview = false }
            let conflicts = Set((built.plan.sync?.preview?.conflicts ?? []).map(\.id))
            conflictChoices = conflictChoices.filter { conflicts.contains($0.key) }
            syncFailure = nil
            return true
        case .failure(let error):
            clearSyncContents()
            reportSyncFailure(error)
            return false
        }
    }

    private func clearSyncContents() {
        applyPlan = nil
        recoveryIDChanges = nil
        if deletesApproved { contentsChangedSinceReview = true }
        deletesApproved = false
    }

    /// Approves the contents as a whole. Large changes need no separate check: choosing the button after seeing the counts
    /// approves them. Deletions are approved only when their own box is checked.
    func approveSync() async {
        guard canApproveSync, let actor = applyCoordinator, let plan = applyPlan else { return }
        busyApplying = true
        defer { busyApplying = false; settleSheet() }
        do {
            try await actor.approveSync(plan, largeApproved: true, deletesApproved: deletesApproved)
            deletesApproved = false
            contentsChangedSinceReview = false
            clearSyncContents()
            conflictChoices = [:]
            pollStatus = .waitingForChrome
            actionError = nil
            await restoreApplyState()
            // Nothing is awaited after this, so the extension's check cannot reach the model before busyApplying is cleared.
            requestChromeCheck()
        } catch {
            syncEvents?.record(.error(.approval, SyncLogReason(error)), planID: plan.id)
            actionError = error.localizedDescription
        }
    }

    func cancelSync() async {
        do {
            try await applyCoordinator?.cancelApply(connection: chromeConnection)
            pollStatus = nil
            actionError = nil
            await restoreApplyState()
            // A sync approved for another connection was what kept Chrome from connecting.
            await pairAutomatically()
        } catch {
            syncEvents?.record(.error(.cancel, SyncLogReason(error)))
            actionError = error.localizedDescription
        }
    }

    func closeUncertainCreate(runID: UUID, operationID: UUID, finding: String) async {
        guard !busyApplying, let actor = applyCoordinator else { return }
        busyApplying = true
        defer { busyApplying = false; settleSheet() }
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

    var canSaveBackup: Bool { !savingBackup && !(paused && busyApplying) }

    /// While paused, Chrome keeps reporting but Safari has no scheduled reads, so Safari is read again before saving.
    func saveCopy() async {
        guard canSaveBackup, let actor = applyCoordinator else { return }
        savingBackup = true
        lastManualBackup = nil
        actionError = nil
        defer { savingBackup = false }
        if paused { await refreshSafari() }
        guard hasFreshReads, let safari = safari.observation?.current, let chrome = chrome.observation?.current else {
            actionError = String(localized: "Could not save the backup. Read both browsers and try again.")
            return
        }
        do {
            lastManualBackup = try await actor.saveManualBackup(safari: safari, chrome: chrome)
            backups = try await actor.backups()
        } catch {
            actionError = error.localizedDescription
        }
    }

    func loadBackup(_ record: BackupRecord) async -> BackupSnapshotPair? {
        guard let actor = applyCoordinator else { return nil }
        do {
            actionError = nil
            return try await actor.loadBackup(record.id, origin: record.origin)
        } catch {
            actionError = error.localizedDescription
            return nil
        }
    }

    func deleteBackup(_ record: BackupRecord) async {
        guard record.origin == .manual, let actor = applyCoordinator else { return }
        do {
            try await actor.deleteManualBackup(record.id)
            if lastManualBackup?.id == record.id { lastManualBackup = nil }
            backups = try await actor.backups()
            actionError = nil
        } catch {
            actionError = error.localizedDescription
        }
    }

    var restoreBlocker: String? {
        guard applyCoordinator != nil else { return String(localized: "The app’s storage could not be opened.") }
        if paused { return String(localized: "Resume sync to apply a backup.") }
        if approvedRun != nil { return String(localized: "Finish or cancel the active sync before applying a backup.") }
        if chromeEdit != nil || waitingSafariEdit != nil {
            return String(localized: "Finish or cancel pending changes before applying a backup.")
        }
        if safari.latestRead == nil || chrome.latestRead == nil || chromeConnection == nil {
            return String(localized: "Read both browsers before applying a backup.")
        }
        if let issue = syncRootIssue { return issue }
        if !syncScopeMatches {
            return String(localized: "The first sync for these browsers is not ready yet. Check the Sync page.")
        }
        return nil
    }

    func previewRestore(from record: BackupRecord, source: BrowserSource) async throws -> ApplyPlan {
        guard let actor = applyCoordinator, let installationID = chromeConnection?.installationID,
              let safari = safari.latestRead, let chrome = chrome.latestRead else {
            throw ApplyError.stopped(restoreBlocker ?? String(localized: "Read both browsers before applying a backup."))
        }
        return try await actor.previewRestore(backupID: record.id, origin: record.origin, source: source,
                                              safari: safari, chrome: chrome, installationID: installationID)
    }

    /// Approves a restore as previewed. A read that waits for confirmation is accepted with it, because the preview showed
    /// what the backup changes from that read.
    func approveRestore(_ plan: ApplyPlan) async throws {
        guard restoreBlocker == nil, !busyApplying, let actor = applyCoordinator else {
            throw ApplyError.stopped(restoreBlocker ?? String(localized: "Wait for the current task to finish, then try again."))
        }
        busyApplying = true
        defer { busyApplying = false; settleSheet() }
        do {
            guard plan.safari.nodes == safari.latestRead?.nodes, plan.chrome.nodes == chrome.latestRead?.nodes else {
                throw ApplyError.stopped(String(localized: "Bookmarks changed after the preview. Choose Apply This Backup again to see the current differences."),
                                         reason: .superseded)
            }
            let drops = BrowserSource.allCases.compactMap { pendingDrop(for: $0)?.drop }
            try await actor.approveSync(plan, largeApproved: true, deletesApproved: true, confirming: drops)
            acceptConfirmed(drops)
            deletesApproved = false
            contentsChangedSinceReview = false
            clearSyncContents()
            conflictChoices = [:]
            pollStatus = .waitingForChrome
            actionError = nil
            await restoreApplyState()
            pageRequests.send(.sync)
            requestChromeCheck()
        } catch {
            syncEvents?.record(.error(.approval, SyncLogReason(error)), planID: plan.id)
            throw error
        }
    }

    func exportBackup(_ backup: BookmarkBackup) async {
        guard let actor = applyCoordinator else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        switch backup {
        case .manual: panel.message = String(localized: "Choose where to save the backup of both browsers’ bookmarks.")
        case .beforeSync: panel.message = String(localized: "Choose where to save the backup of both browsers’ bookmarks and the record of this sync.")
        }
        guard await panel.begin() == .OK, let parent = panel.url else { return }
        do {
            let directory = try await actor.exportBackup(backup, to: parent)
            NSWorkspace.shared.activateFileViewerSelecting([directory])
            actionError = nil
        } catch { actionError = error.localizedDescription }
    }

    /// Why `browser`'s bookmarks cannot be changed now, or nil when they can. `busyApplying` is not a reason: it is set briefly
    /// at every extension check, so `edit` asks the person to wait instead.
    func editBlocker(_ browser: BrowserSource) -> String? {
        guard applyCoordinator != nil else { return String(localized: "The app’s storage could not be opened, so bookmarks can’t be changed.") }
        if approvedRun != nil {
            return String(localized: "Bookmarks can’t be changed until the approved sync finishes or you cancel it on the Sync page.")
        }
        if chromeEdit != nil {
            return browser == .chrome ? String(localized: "Writing the change to Chrome…") : String(localized: "Wait until the change is written to Chrome.")
        }
        if let waitingSafariEdit { return waitingSafariEdit.editBlocker }
        // While a read waits for confirmation, the page keeps the tree from before the items disappeared.
        if pendingDrop(for: browser) != nil {
            return String(localized: "Many bookmarks disappeared from \(browser.label). Check them on the Sync page before changing bookmarks.")
        }
        let state = browser == .safari ? safari : chrome
        if state.phase == .failed {
            return String(localized: "\(browser.label) can’t be read, so its bookmarks can’t be changed. Check the reason on the Sync page.")
        }
        guard let snapshot = state.observation?.current, browser == .safari || (chromeConnection != nil && chrome.canPreview) else {
            return browser == .safari ? String(localized: "Safari bookmarks can be changed once Safari is read.")
                : String(localized: "Open Chrome with the extension enabled to reconnect.")
        }
        do { _ = try SyncRoot.nodes(in: snapshot) } catch { return error.localizedDescription }
        return nil
    }

    /// The other browser's copy that the current sync contents pair with `node`, or nil.
    func counterpart(of node: BookmarkNode, in browser: BrowserSource) -> BookmarkNode? {
        guard let items = applyPlan?.sync?.items, let safariRead = safari.observation?.current,
              let chromeRead = chrome.observation?.current,
              let item = items.first(where: { $0.externalID(in: browser) == node.externalID }),
              item.unmatched != true, !SyncRoot.itemIDs.contains(item.id),
              let safariID = item.safariID, let chromeID = item.chromeID,
              let safariNode = safariRead.nodes.first(where: { $0.externalID == safariID }),
              let chromeNode = chromeRead.nodes.first(where: { $0.externalID == chromeID }) else { return nil }
        return browser == .safari ? chromeNode : safariNode
    }

    /// Writes Safari edits at once, or keeps one until Safari quits, and queues Chrome edits for the extension's next check.
    /// A failure sets `actionError`.
    func edit(_ edit: BookmarkEdit, in browser: BrowserSource) async {
        if let blocker = editBlocker(browser) {
            actionError = blocker
            return
        }
        guard !busyApplying else {
            actionError = String(localized: "Wait for the current task to finish, then try again.")
            return
        }
        switch browser {
        case .safari: await editSafari(edit, observed: safari.observation!.current, waits: true)
        case .chrome: editChrome(edit)
        }
    }

    private func editChrome(_ edit: BookmarkEdit) {
        do {
            chromeEdit = try ChromeEdit(edit, in: chrome.observation!.current, installationID: chromeConnection!.installationID)
        } catch {
            syncEvents?.record(.error(.edit, SyncLogReason(error)))
            actionError = error.localizedDescription
            return
        }
        actionError = nil
        // The contents and the last sync check describe Chrome before the edit, and nothing syncs until it is written.
        pollStatus = nil
        clearSyncContents()
        requestChromeCheck()
    }

    /// Stops the Chrome edit and says what the person should check. The reason the extension gave is never shown or logged.
    private func endChromeEdit(reason: SyncLogReason, sent: Bool) {
        let safariDeletion = chromeEdit?.safariDeletion
        chromeEdit = nil
        // The item is left only in Chrome, where the next sync would bring it back or ask to delete it, so the person is
        // asked to finish the deletion there rather than to try again.
        if let safariDeletion {
            syncEvents?.record(.error(.deleteFromBoth, reason))
            actionError = String(localized: "“\(safariDeletion)” was deleted from Safari but not from Chrome. In the Chrome pane, delete it with Delete from Chrome….")
            return
        }
        syncEvents?.record(.error(.edit, reason))
        actionError = sent
            ? String(localized: "Could not confirm the change in Chrome. Check the bookmarks in Chrome.")
            : String(localized: "Chrome was not changed, because Chrome changed or the extension did not report. Try again.")
    }

    /// Writes `edit`, made on the Safari read `observed`, and returns whether Safari was changed. When Safari is open, an edit
    /// that `waits` is kept until Safari quits instead of failing.
    @discardableResult
    private func editSafari(_ edit: BookmarkEdit, observed: BrowserSnapshot, waits: Bool) async -> Bool {
        busyApplying = true
        // A read that started earlier would save its tree from before the edit after it.
        while let pending = safariReadTask {
            _ = try? await pending.value
            await Task.yield()
        }
        do {
            let observation = try await applyCoordinator!.editSafari(edit, observed: observed)
            busyApplying = false
            waitingSafariEdit = nil
            acceptSafari(observation)
            actionError = nil
            requestChromeCheck()
            rebuildSyncContentsIfNeeded()
            return true
        } catch {
            busyApplying = false
            if waits, case SafariWriteError.safariRunning = error {
                // A waiting edit that finds Safari still open stays as it is, with nothing to report.
                guard waitingSafariEdit == nil else { return false }
                waitingSafariEdit = WaitingSafariEdit(edit: edit, observed: observed)
                actionError = nil
                // The contents and the last sync check describe Safari before the edit, and nothing syncs until it is written.
                pollStatus = nil
                clearSyncContents()
                return false
            }
            let waited = waitingSafariEdit != nil
            waitingSafariEdit = nil
            syncEvents?.record(.error(.edit, SyncLogReason(error)))
            switch error {
            case SafariWriteError.safariRunning:
                actionError = String(localized: "Quit Safari, then try again.")
            case SafariWriteError.staleSnapshot:
                await refreshSafari()
                // A read that now waits for confirmation or fails would refuse the edit again, so it is not offered as a retry.
                actionError = editBlocker(.safari) ?? (waited
                    ? String(localized: "Safari bookmarks changed while the change waited, so it was not written. Make the change again.")
                    : String(localized: "Safari changed since it was last read. It was read again, so try again."))
            default:
                actionError = error.localizedDescription
            }
            rebuildSyncContentsIfNeeded()
            return false
        }
    }

    /// Writes the edit that waits for Safari to quit, unless Safari is still open. Nothing is written while another task runs,
    /// since an extension check may be reading or writing Safari.
    func writeWaitingSafariEdit() async {
        guard let waiting = waitingSafariEdit, !busyApplying else { return }
        await editSafari(waiting.edit, observed: waiting.observed, waits: true)
    }

    /// Drops the edit that waits for Safari to quit, so sync goes on with Safari as it is.
    func cancelWaitingSafariEdit() {
        guard waitingSafariEdit != nil, !busyApplying else { return }
        waitingSafariEdit = nil
        rebuildSyncContentsIfNeeded()
        requestChromeCheck()
    }

    /// Moves the row at `source` of `rows` to the gap before `destination`, as a drop in the list reports it.
    func move(_ rows: [BookmarkTreeRow], from source: Int, to destination: Int, in browser: BrowserSource) async {
        guard let target = BookmarkTreeRow.moveTarget(rows, from: source, to: destination),
              let snapshot = (browser == .safari ? safari : chrome).observation?.current,
              let parent = snapshot.nodes.first(where: { $0.id == target.parentID }) else { return }
        let item = rows[source].node
        guard snapshot.canEdit(item), snapshot.canHold(parent) else {
            actionError = String(localized: "Bookmarks can be moved only within the folders that sync.")
            return
        }
        await edit(.move(id: item.externalID, parentID: parent.externalID, position: target.position), in: browser)
    }

    func delete(_ deletion: BookmarkDeletion) async {
        for target in deletion.targets {
            let current = (target.browser == .safari ? safari : chrome).observation?.current
            guard current?.key == target.snapshot.key, current?.nodes == target.snapshot.nodes else {
                actionError = String(localized: "Bookmarks changed during confirmation. Review the items again before deleting.")
                return
            }
        }
        switch deletion {
        case .one(let target): await edit(.delete(id: target.node.externalID), in: target.browser)
        case let .both(safari, chrome): await deleteFromBothBrowsers(safari: safari.node, chrome: chrome.node)
        }
    }

    /// Deletes the pair from Safari first, then queues the deletion in Chrome. Nothing changes when Safari fails.
    private func deleteFromBothBrowsers(safari item: BookmarkNode, chrome copy: BookmarkNode) async {
        if let blocker = editBlocker(.safari) ?? editBlocker(.chrome) {
            actionError = blocker
            return
        }
        guard !busyApplying else {
            actionError = String(localized: "Wait for the current task to finish, then try again.")
            return
        }
        guard safari.observation!.current.canEdit(item) else {
            actionError = String(localized: "Only items in the folders that sync can be changed.")
            return
        }
        // Made before Safari changes, so a deletion Chrome would refuse leaves both browsers as they are.
        var deletion: ChromeEdit
        do {
            deletion = try ChromeEdit(.delete(id: copy.externalID), in: chrome.observation!.current,
                                      installationID: chromeConnection!.installationID)
        } catch {
            actionError = error.localizedDescription
            return
        }
        // Deleting from Safari first relies on Safari failing without changes, so the deletion does not wait for Safari to quit.
        guard await editSafari(.delete(id: item.externalID), observed: safari.observation!.current, waits: false) else { return }
        deletion.safariDeletion = item.displayTitle(in: .safari)
        chromeEdit = deletion
        pollStatus = nil
        clearSyncContents()
        requestChromeCheck()
    }

    func stop() {
        stopped = true
        monitorTask?.cancel()
        monitorTask = nil
        pairingTask?.cancel()
        pairingTask = nil
        if let wakeObserver { NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver) }
        wakeObserver = nil
        if let safariQuitObserver { NSWorkspace.shared.notificationCenter.removeObserver(safariQuitObserver) }
        safariQuitObserver = nil
        safariGeneration = UUID()
        chromeGeneration = UUID()
        server?.stop()
        server = nil
        closeChromeListener()
    }
}

enum ChromeLaunchError: LocalizedError {
    case notFound, couldNotOpen(String), testHost

    var errorDescription: String? {
        switch self {
        case .notFound: String(localized: "Google Chrome was not found. Install Google Chrome, then try again.")
        case .couldNotOpen(let reason): String(localized: "Google Chrome could not be opened. \(reason)")
        case .testHost: String(localized: "Chrome is not opened while tests run.")
        }
    }
}

enum ChromeLauncher {
    /// Separate storage records the launch in its folder instead: the person's Chrome reaches only the person's own
    /// storage through its Native Host, so opening it could never pair.
    @MainActor
    static func open(profileDirectory: String, url: URL) async throws {
        if ProcessInfo.processInfo.environment["BOOKMARKBRIDGE_HOME"] != nil {
            let record = try JSONSerialization.data(withJSONObject: ["profileDirectory": profileDirectory, "url": url.absoluteString])
            try record.write(to: BridgePaths.directory.appendingPathComponent("chrome-launch.json"), options: .atomic)
            return
        }
        // Tests always pass an opener of their own; this keeps one that does not from opening the person's Chrome.
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { throw ChromeLaunchError.testHost }
        guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.google.Chrome") else { throw ChromeLaunchError.notFound }
        let configuration = NSWorkspace.OpenConfiguration()
        // Arguments reach only a new instance, which hands them to a running Chrome and exits.
        configuration.createsNewApplicationInstance = true
        configuration.arguments = ["--profile-directory=\(profileDirectory)", url.absoluteString]
        do { _ = try await NSWorkspace.shared.openApplication(at: app, configuration: configuration) }
        catch { throw ChromeLaunchError.couldNotOpen(error.localizedDescription) }
    }

    @MainActor
    static func activateChrome() async {
        // Keep isolated storage runs and tests from activating the person's Chrome.
        guard ProcessInfo.processInfo.environment["BOOKMARKBRIDGE_HOME"] == nil,
              ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }
        guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.google.Chrome") else { return }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        _ = try? await NSWorkspace.shared.openApplication(at: app, configuration: configuration)
    }
}

/// One visible row of a browser's tree on the Bookmarks page. The tree is drawn as one flat list, because SwiftUI reorders
/// rows by dragging only within a single ForEach.
struct BookmarkTreeRow: Identifiable, Equatable {
    let node: BookmarkNode
    let depth: Int
    /// A folder whose children are shown below it.
    let expanded: Bool
    var id: UUID { node.id }

    /// The rows of `snapshot` from the top, with the children of the folders in `expanded`.
    static func rows(_ snapshot: BrowserSnapshot, expanded: Set<UUID>) -> [BookmarkTreeRow] {
        let children = Dictionary(grouping: snapshot.nodes, by: \.parentID)
        func rows(below parent: UUID?, depth: Int) -> [BookmarkTreeRow] {
            (children[parent] ?? []).sorted { $0.position < $1.position }.flatMap { node in
                let open = node.url == nil && expanded.contains(node.id)
                return [BookmarkTreeRow(node: node, depth: depth, expanded: open)] + (open ? rows(below: node.id, depth: depth + 1) : [])
            }
        }
        return rows(below: nil, depth: 0)
    }

    /// The folders open when the tree is first shown: the top folder named after the browser, so the folders inside it
    /// are listed but stay closed.
    static func initiallyExpanded(_ snapshot: BrowserSnapshot) -> Set<UUID> {
        Set(snapshot.nodes.filter { $0.parentID == nil && $0.url == nil }.map(\.id))
    }

    /// Where the row at `source` lands when dropped before the row at `destination`: just below the row above the gap, or
    /// first in it when that row is an open folder. Nil when nothing would change or a folder would go into itself.
    static func moveTarget(_ rows: [BookmarkTreeRow], from source: Int, to destination: Int) -> (parentID: UUID, position: Int)? {
        guard destination > 0 else { return nil }
        let moved = rows[source], above = rows[destination - 1]
        let parentID: UUID
        var position: Int
        if above.expanded {
            parentID = above.node.id
            position = 0
        } else {
            guard let parent = above.node.parentID else { return nil }
            parentID = parent
            position = above.node.position + 1
        }
        // The rows below an open folder that are deeper than it are its contents, and any folder a gap can drop into is shown.
        let end = rows[(source + 1)...].firstIndex { $0.depth <= moved.depth } ?? rows.count
        guard !rows[source..<end].contains(where: { $0.node.id == parentID }) else { return nil }
        if parentID == moved.node.parentID {
            if position > moved.node.position { position -= 1 }
            if position == moved.node.position { return nil }
        }
        return (parentID, position)
    }
}
