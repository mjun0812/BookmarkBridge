import Foundation
import GRDB

final class SnapshotStore {
    let database: DatabaseQueue

    init(url: URL) throws {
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
        guard tree.warnings.isEmpty else { throw AcquisitionError.incomplete }
        return try database.write { db in
            let saved = try load(key, in: db)
            let previous = saved?.current
            if let previous, !confirmedChange {
                let incomingIDs = Set(tree.nodes.map(\.externalID))
                let removed = previous.nodes.filter { !incomingIDs.contains($0.externalID) }
                if removed.contains(where: \.protectedRoot) || removed.count >= 25
                    || removed.count > max(2, previous.nodes.count / 10) { throw AcquisitionError.incomplete }
            }
            var ids: [String: UUID] = [:]
            for node in tree.nodes {
                let stored = try String.fetchOne(db,
                    sql: "SELECT canonicalID FROM mappings WHERE source = ? AND profile = ? AND externalID = ?",
                    arguments: [key.source.rawValue, key.profile, node.externalID])
                let id = stored.flatMap(UUID.init(uuidString:)) ?? UUID()
                ids[node.externalID] = id
                try db.execute(sql: "INSERT OR IGNORE INTO mappings VALUES (?, ?, ?, ?)",
                               arguments: [key.source.rawValue, key.profile, node.externalID, id.uuidString])
            }
            let current = BrowserSnapshot(key: key, observedAt: date, nodes: tree.nodes.map {
                BookmarkNode(id: ids[$0.externalID]!, externalID: $0.externalID, title: $0.title,
                             url: $0.url, parentID: $0.parentID.flatMap { ids[$0] },
                             position: $0.position, protectedRoot: $0.protectedRoot, unmodifiable: $0.unmodifiable)
            })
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
    var paused: Bool
    let safariTarget: SafariSyncTarget?

    init(url: URL, paused: Bool = false, safariTarget: SafariSyncTarget? = nil) throws {
        store = try SnapshotStore(url: url)
        self.paused = paused
        self.safariTarget = safariTarget
    }
    func setPaused(_ value: Bool) { paused = value }
    func saved(_ key: SourceKey) throws -> Observation? { try store.observation(for: key) }
    func ingest(_ tree: ParsedTree, for key: SourceKey) throws -> Observation { try store.accept(tree, for: key) }
}
