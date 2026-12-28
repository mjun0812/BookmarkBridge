import Foundation
import GRDB

struct AcquisitionDrop: LocalizedError {
    let id = UUID()
    let previous: BrowserSnapshot
    let removedIDs: Set<String>
    fileprivate let tree: ParsedTree

    /// Titles of the missing Chrome folders directly under the root. A drop is only created when every missing protected root is such a folder.
    var removedTopLevelFolders: [String] {
        previous.nodes.filter { $0.protectedRoot && removedIDs.contains($0.externalID) }.map(\.title)
    }

    var errorDescription: String? {
        String(localized: "Items missing from \(previous.key.source.label) since the last read: \(removedIDs.count). If the deletions were intentional, confirm them on the Sync page in BookmarkBridge.")
    }

    /// Missing items among the roots sync uses and everything under them, or nil when sync is not enabled for this browser.
    /// When the previous read had no roots sync could use, every recorded root counts.
    func syncedRemovalCount(scope: SyncScope?, installationID: UUID?) -> Int? {
        guard let scope else { return nil }
        let key = previous.key
        switch key.source {
        case .safari: guard key == scope.safariKey else { return nil }
        case .chrome: guard key == scope.chromeKey, installationID == scope.installationID else { return nil }
        }
        let kinds = previous.syncRoots ?? [:]
        let roots = (try? SyncRoot.nodes(in: previous)).map { Array($0.values) } ?? previous.nodes.filter { kinds[$0.externalID] != nil }
        return (roots + roots.flatMap { ChromePlanner.descendants($0, in: previous) }).count { removedIDs.contains($0.externalID) }
    }
}

final class SnapshotStore {
    let database: DatabaseQueue
    private let acquisitionBackupDirectory: URL

    init(url: URL) throws {
        acquisitionBackupDirectory = url.deletingLastPathComponent().appendingPathComponent("Acquisition Backups", isDirectory: true)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.deletingLastPathComponent().path)
        var configuration = Configuration()
        configuration.prepareDatabase { db in try db.execute(sql: "PRAGMA journal_mode = WAL") }
        database = try DatabaseQueue(path: url.path, configuration: configuration)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        var migrator = DatabaseMigrator()
        migrator.registerMigration("observations") { db in
            try db.execute(sql: """
                CREATE TABLE mappings (
                    source TEXT NOT NULL, profile TEXT NOT NULL, externalID TEXT NOT NULL,
                    canonicalID TEXT NOT NULL UNIQUE, PRIMARY KEY(source, profile, externalID));
                CREATE TABLE observations (
                    source TEXT NOT NULL, profile TEXT NOT NULL, payload BLOB NOT NULL,
                    PRIMARY KEY(source, profile));
                """)
        }
        migrator.registerMigration("syncEvents") { db in
            try db.execute(sql: """
                CREATE TABLE sync_events (
                    id INTEGER PRIMARY KEY, date DATETIME NOT NULL, event BLOB NOT NULL, planID TEXT);
                """)
        }
        try migrator.migrate(database)
        for path in [url.path + "-wal", url.path + "-shm"] where FileManager.default.fileExists(atPath: path) {
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: path)
        }
    }

    func observation(for key: SourceKey) throws -> Observation? {
        try database.read { db in try load(key, in: db) }
    }

    private func load(_ key: SourceKey, in db: Database) throws -> Observation? {
        guard let data = try Data.fetchOne(db, sql: "SELECT payload FROM observations WHERE source = ? AND profile = ?",
                                          arguments: [key.source.rawValue, key.profile]) else { return nil }
        return try JSONDecoder().decode(Observation.self, from: data)
    }

    func accept(_ tree: ParsedTree, for key: SourceKey, at date: Date = Date(), confirmedChange: Bool = false) throws -> Observation {
        try saveObservation(tree, for: key, at: date, confirmedChange: confirmedChange)
    }

    func confirmDrop(_ drop: AcquisitionDrop) throws -> Observation {
        try saveObservation(drop.tree, for: drop.previous.key, at: Date(), confirmedChange: false, confirming: drop)
    }

    private func saveObservation(_ tree: ParsedTree, for key: SourceKey, at date: Date, confirmedChange: Bool,
                                 confirming drop: AcquisitionDrop? = nil) throws -> Observation {
        guard tree.warnings.isEmpty else { throw AcquisitionError.incomplete }
        return try database.write { db in
            let saved = try load(key, in: db)
            let previous = saved?.current
            // The top-level item only holds the other items, and Safari gives it a new ID when it rewrites the file,
            // so it is the same item whatever its ID.
            let incomingRoot = tree.nodes.first { $0.parentID == nil }
            let previousRoot = incomingRoot == nil ? nil : previous?.nodes.first { $0.parentID == nil }
            if let drop, drop.previous != previous {
                throw ApplyError.stopped(String(localized: "The bookmark snapshot changed during confirmation. Refresh bookmarks and check again."), reason: .superseded)
            }
            if let previous {
                let incomingIDs = Set(tree.nodes.map(\.externalID))
                let removed = previous.nodes.filter { !incomingIDs.contains($0.externalID) && $0.id != previousRoot?.id }
                let removedRoots = removed.filter(\.protectedRoot)
                // Chrome itself adds and removes the folders directly under its root, for example when account bookmarks
                // are turned on or off, so their removal is a change for the person to confirm rather than a broken read.
                guard removedRoots.isEmpty || (key.source == .chrome && removedRoots.allSatisfy { $0.parentID != nil }) else {
                    throw AcquisitionError.incomplete
                }
                if !removedRoots.isEmpty
                    || (!confirmedChange && (removed.count >= 25 || removed.count > max(2, previous.nodes.count / 10))) {
                    guard let drop else {
                        throw AcquisitionDrop(previous: previous, removedIDs: Set(removed.map(\.externalID)), tree: tree)
                    }
                    try FileManager.default.createDirectory(at: acquisitionBackupDirectory, withIntermediateDirectories: true,
                                                            attributes: [.posixPermissions: 0o700])
                    let filename = "\(key.source.label)-\(drop.id.uuidString).html"
                    let url = acquisitionBackupDirectory.appendingPathComponent(filename)
                    try Data(backupHTML(previous).utf8).write(to: url, options: .atomic)
                    try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
                }
            }
            var ids: [String: UUID] = [:]
            for node in tree.nodes {
                let stored = try String.fetchOne(db,
                    sql: "SELECT canonicalID FROM mappings WHERE source = ? AND profile = ? AND externalID = ?",
                    arguments: [key.source.rawValue, key.profile, node.externalID])
                let id = (node.externalID == incomingRoot?.externalID ? previousRoot?.id : nil)
                    ?? stored.flatMap(UUID.init(uuidString:)) ?? UUID()
                ids[node.externalID] = id
                try db.execute(sql: "INSERT OR IGNORE INTO mappings VALUES (?, ?, ?, ?)",
                               arguments: [key.source.rawValue, key.profile, node.externalID, id.uuidString])
            }
            let current = BrowserSnapshot(key: key, observedAt: date, nodes: tree.nodes.map {
                BookmarkNode(id: ids[$0.externalID]!, externalID: $0.externalID, title: $0.title,
                             url: $0.url, parentID: $0.parentID.flatMap { ids[$0] },
                             position: $0.position, protectedRoot: $0.protectedRoot, unmodifiable: $0.unmodifiable)
            }, syncRoots: tree.syncRoots, accountRoots: tree.accountRoots)
            let observation = Observation(previous: current.nodes == previous?.nodes ? saved!.previous : previous ?? current,
                                          current: current)
            try db.execute(sql: "INSERT OR REPLACE INTO observations VALUES (?, ?, ?)",
                           arguments: [key.source.rawValue, key.profile, try JSONEncoder().encode(observation)])
            return observation
        }
    }
}

protocol ObservationRepository: Sendable {
    func saved(_ key: SourceKey) async throws -> Observation?
    func ingest(_ tree: ParsedTree, for key: SourceKey) async throws -> Observation
}

actor SyncCoordinator: ObservationRepository {
    let store: SnapshotStore
    nonisolated let events: SyncEventLog
    var lastPollHold: (event: SyncLogEvent, planID: UUID?)?
    var paused: Bool
    let safariTarget: SafariSyncTarget?

    init(url: URL, paused: Bool = false, safariTarget: SafariSyncTarget? = nil) throws {
        let store = try SnapshotStore(url: url)
        self.store = store
        events = SyncEventLog(database: store.database)
        self.paused = paused
        self.safariTarget = safariTarget
    }
    func setPaused(_ value: Bool) {
        guard paused != value else { return }
        paused = value
        lastPollHold = nil
        events.record(value ? .paused : .resumed)
    }
    func saved(_ key: SourceKey) throws -> Observation? { try store.observation(for: key) }
    func ingest(_ tree: ParsedTree, for key: SourceKey) throws -> Observation { try store.accept(tree, for: key) }

    func confirmDrop(_ drop: AcquisitionDrop) throws -> Observation {
        try store.prepareApplyStorage()
        guard try store.activeRun() == nil else {
            throw ApplyError.stopped(String(localized: "Complete or cancel the approved plan before confirming this acquisition."), reason: .activePlan)
        }
        return try store.confirmDrop(drop)
    }
}
