import AppKit
import Foundation
import IOKit

enum SafariWriteOperation: Codable, Sendable {
    case create(id: UUID, parentID: String, position: Int, title: String, url: String?)
    case update(id: String, title: String?, url: String?)
    case move(id: String, parentID: String, position: Int)
    case delete(id: String)
}

enum SafariWriteError: String, LocalizedError, Codable, Sendable {
    case outsideScope, invalidOperation, unsupportedSync, staleSnapshot, busy, safariRunning, coordinationFailed

    var errorDescription: String? {
        switch self {
        case .outsideScope: return String(localized: "A change reached outside Favorites and the Bookmarks Menu in Safari. Check those folders and their contents.")
        case .invalidOperation: return String(localized: "The Safari operation has an invalid target, item type, or insertion position.")
        case .unsupportedSync: return String(localized: "Safari iCloud change tracking data is missing or uses an unknown format.")
        case .staleSnapshot: return String(localized: "Safari data changed after the sync contents were made. Choose Sync Now to read Safari again.")
        case .busy: return String(localized: "Safari bookmarks are locked. Wait for the current operation to finish, then try again.")
        case .safariRunning: return String(localized: "Quit Safari, then refresh its bookmarks.")
        case .coordinationFailed: return String(localized: "Could not coordinate the write to Safari bookmarks.")
        }
    }
}

struct SafariWriter {
    struct Snapshot {
        fileprivate let data: Data
        let tree: ParsedTree
    }

    struct Plan {
        fileprivate let original: Data
        fileprivate let replacement: Data?
        let tree: ParsedTree
        let changeTokens: [String]
        var hasChanges: Bool { replacement != nil }
    }

    let url: URL

    init(url: URL) {
        self.url = url.standardizedFileURL.resolvingSymlinksInPath()
    }

    func read() throws -> Snapshot {
        let data = try SafariReader.readData(url)
        let document = try SafariBookmarkDocument(data)
        return Snapshot(data: data, tree: try SafariReader.parseDocument(document.root, requireBookmarks: false))
    }

    static func plan(_ operations: [SafariWriteOperation], in scopeIDs: Set<String>, from snapshot: Snapshot) throws -> Plan {
        var document = try SafariBookmarkDocument(snapshot.data)
        let original = document.root
        let initialPaths = SafariBookmarkDocument.paths(in: snapshot.tree)
        guard !scopeIDs.isEmpty, scopeIDs.allSatisfy({ id in
            initialPaths[id].map { !$0.isEmpty && document.folder(at: $0) } ?? false
        }) else { throw SafariWriteError.outsideScope }
        var tree = snapshot.tree
        for operation in operations {
            let paths = SafariBookmarkDocument.paths(in: tree)
            // A scope nested in another scope moves when earlier siblings are added or removed, so resolve scopes in the current tree.
            try document.apply(operation, paths: paths, scopes: scopeIDs.compactMap { paths[$0] })
            tree = try SafariReader.parseDocument(document.root, requireBookmarks: false)
        }
        document.saveChanges()
        let replacement = NSDictionary(dictionary: document.root).isEqual(to: original) ? nil :
            try PropertyListSerialization.data(fromPropertyList: document.root, format: document.format, options: 0)
        return Plan(original: snapshot.data, replacement: replacement, tree: tree, changeTokens: document.newTokens)
    }

    // The returned URL holds the original bytes. A nil result means there was no change to apply.
    func apply(_ plan: Plan, backupIn directory: URL, isSafariRunning: (URL) -> Bool = Self.isSafariRunningForLivePlist) throws -> URL? {
        guard let replacement = plan.replacement else {
            guard try SafariReader.readData(url) == plan.original else { throw SafariWriteError.staleSnapshot }
            return nil
        }

        var coordinationError: NSError?
        var result: Result<URL, Error>?
        NSFileCoordinator().coordinate(writingItemAt: url, options: .forReplacing, error: &coordinationError) { target in
            result = Result {
                if isSafariRunning(target) {
                    throw SafariWriteError.safariRunning
                }
                // The iCloud agent also writes when Safari is closed and uses its own directory lock.
                let lock = try takeLock(nextTo: target)
                defer { try? FileManager.default.removeItem(at: lock) }
                guard try SafariReader.readData(target) == plan.original else { throw SafariWriteError.staleSnapshot }

                let backup = try saveBackup(plan.original, in: directory)
                try replacement.write(to: target, options: .atomic)
                return backup
            }
        }
        if let coordinationError { throw coordinationError }
        guard let result else { throw SafariWriteError.coordinationFailed }
        return try result.get()
    }

    static func isSafariRunningForLivePlist(_ target: URL) -> Bool {
        let live = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Safari/Bookmarks.plist").resolvingSymlinksInPath()
        return target.standardizedFileURL == live && !NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.Safari").isEmpty
    }

    private func takeLock(nextTo plist: URL) throws -> URL {
        let lock = plist.deletingLastPathComponent().appendingPathComponent("lock", isDirectory: true)
        guard let platformUUID = Self.platformUUID else { throw SafariWriteError.coordinationFailed }
        let details: [String: Any] = [
            "LockFileDate": Date(),
            "LockFileHostname": platformUUID,
            "LockFileProcessID": Int(getpid()),
            "LockFileProcessName": ProcessInfo.processInfo.processName,
            "LockFileUsername": NSUserName(),
        ]
        let data = try PropertyListSerialization.data(fromPropertyList: details, format: .xml, options: 0)
        if mkdir(lock.path, 0o755) != 0 {
            let code = errno
            if code == EEXIST { throw SafariWriteError.busy }
            throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
        }
        do {
            try data.write(to: lock.appendingPathComponent("details.plist"), options: .atomic)
            return lock
        } catch {
            try? FileManager.default.removeItem(at: lock)
            throw error
        }
    }

    private static let platformUUID: String? = {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPlatformExpertDevice"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        return IORegistryEntryCreateCFProperty(service, "IOPlatformUUID" as CFString, kCFAllocatorDefault, 0)?
            .takeRetainedValue() as? String
    }()

    private func saveBackup(_ data: Data, in parent: URL) throws -> URL {
        let directory = parent.appendingPathComponent("Safari-backup-" + UUID().uuidString, isDirectory: true)
        let files = FileManager.default
        try files.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        let backup = directory.appendingPathComponent("Bookmarks.plist")
        do {
            try data.write(to: backup, options: .atomic)
            try files.setAttributes([.posixPermissions: 0o600], ofItemAtPath: backup.path)
            return backup
        } catch {
            try? files.removeItem(at: directory)
            throw error
        }
    }
}

private struct SafariBookmarkDocument {
    typealias Plist = [String: Any]

    var root: Plist
    let format: PropertyListSerialization.PropertyListFormat
    private let usesICloud: Bool
    private var changes: [Plist]
    private var addedTokens: Set<String> = []
    var newTokens: [String] {
        changes.compactMap { $0["Token"] as? String }.filter { addedTokens.contains($0) }
    }

    init(_ data: Data) throws {
        var format = PropertyListSerialization.PropertyListFormat.binary
        guard let root = try PropertyListSerialization.propertyList(from: data, format: &format) as? Plist,
              format == .binary || format == .xml else { throw AcquisitionError.malformed }
        let sync = root["Sync"] as? Plist ?? [:]
        guard root["Sync"] == nil || root["Sync"] is Plist,
              sync["Changes"] == nil || sync["Changes"] is [Plist] else { throw SafariWriteError.unsupportedSync }
        self.root = root
        self.format = format
        usesICloud = sync["CloudKitMigrationState"] != nil
        changes = sync["Changes"] as? [Plist] ?? []
    }

    static func paths(in tree: ParsedTree) -> [String: [Int]] {
        var paths: [String: [Int]] = [:]
        for node in tree.nodes {
            paths[node.externalID] = node.parentID.map { paths[$0]! + [node.position] } ?? []
        }
        return paths
    }

    func folder(at path: [Int]) -> Bool { Self.isFolder(node(at: path)) }

    mutating func apply(_ operation: SafariWriteOperation, paths: [String: [Int]], scopes: [[Int]]) throws {
        func path(for id: String, allowScope: Bool = false) throws -> [Int] {
            guard let path = paths[id], scopes.contains(where: { path.starts(with: $0) }), allowScope || !scopes.contains(path) else {
                throw SafariWriteError.outsideScope
            }
            return path
        }

        switch operation {
        case let .create(id, parentID, position, title, url):
            guard !contains(id), url != "" else { throw SafariWriteError.invalidOperation }
            var node: Plist = ["WebBookmarkUUID": id.uuidString]
            if let url {
                node["WebBookmarkType"] = "WebBookmarkTypeLeaf"
                node["URIDictionary"] = ["title": title]
                node["URLString"] = url
            } else {
                node["WebBookmarkType"] = "WebBookmarkTypeList"
                node["Title"] = title
                node["Children"] = [Plist]()
            }
            try insert(node, at: position, in: path(for: parentID, allowScope: true))
            if usesICloud { record("Add", for: node) }

        case let .update(id, title, url):
            let path = try path(for: id)
            var node = node(at: path)
            var attributes: [String] = []
            let isFolder = Self.isFolder(node)
            if let title {
                if isFolder, node["Title"] as? String != title {
                    node["Title"] = title
                    attributes.append("Title")
                }
                if !isFolder, var uri = node["URIDictionary"] as? Plist, uri["title"] as? String != title {
                    uri["title"] = title
                    node["URIDictionary"] = uri
                    attributes.append("Title")
                }
            }
            if let url {
                guard !isFolder, !url.isEmpty else { throw SafariWriteError.invalidOperation }
                if node["URLString"] as? String != url {
                    node["URLString"] = url
                    attributes.append("URL")
                }
            }
            guard !attributes.isEmpty else { return }
            try recordModification(of: node, fields: ["ChangedAttributes": attributes])
            Self.edit(&root, at: path[...]) { $0 = node }

        case let .move(id, parentID, position):
            let source = try path(for: id)
            var destination = try path(for: parentID, allowScope: true)
            let parent = Array(source.dropLast())
            let sourceIndex = source[source.count - 1]
            guard !destination.starts(with: source), folder(at: destination) else {
                throw SafariWriteError.invalidOperation
            }
            if destination == parent, position == sourceIndex { return }
            let node = node(at: source)
            // Removing a sibling of the destination changes the destination's raw plist index.
            if destination.starts(with: parent), destination.count > parent.count, destination[parent.count] > sourceIndex {
                destination[parent.count] -= 1
            }
            remove(at: source)
            try insert(node, at: position, in: destination)
            try recordModification(of: node, fields: ["IsMove": true])
            if usesICloud, let parentAdd = changes.firstIndex(where: { Self.isAddition($0, of: parentID) }),
               let itemAdd = changes.firstIndex(where: { Self.isAddition($0, of: id) }), itemAdd < parentAdd {
                // Pending adds use the current tree. The new parent must upload before its moved subtree.
                let movedIDs = Set(paths.compactMap { $0.value.starts(with: source) ? $0.key : nil })
                let subtreeAdds = changes.filter { Self.isAddition($0, in: movedIDs) }
                changes.removeAll { Self.isAddition($0, in: movedIDs) }
                changes += subtreeAdds
            }

        case let .delete(id):
            let path = try path(for: id)
            try recordDeletion(of: node(at: path))
            remove(at: path)
        }
    }

    private func contains(_ id: UUID) -> Bool {
        var stack = [root]
        while let node = stack.popLast() {
            if let uuid = node["WebBookmarkUUID"] as? String, UUID(uuidString: uuid) == id { return true }
            stack.append(contentsOf: Self.children(of: node))
        }
        return false
    }

    private func node(at path: [Int]) -> Plist {
        path.reduce(root) { Self.children(of: $0)[$1] }
    }

    private mutating func insert(_ node: Plist, at position: Int, in parent: [Int]) throws {
        guard folder(at: parent) else { throw SafariWriteError.invalidOperation }
        try Self.edit(&root, at: parent[...]) { folder in
            var children = Self.children(of: folder)
            guard (0...children.count).contains(position) else { throw SafariWriteError.invalidOperation }
            children.insert(node, at: position)
            folder["Children"] = children
        }
    }

    private mutating func remove(at path: [Int]) {
        Self.edit(&root, at: path.dropLast()) { folder in
            var children = Self.children(of: folder)
            children.remove(at: path[path.count - 1])
            folder["Children"] = children
        }
    }

    private static func edit(_ node: inout Plist, at path: ArraySlice<Int>, _ change: (inout Plist) throws -> Void) rethrows {
        guard let index = path.first else { return try change(&node) }
        var children = children(of: node)
        try edit(&children[index], at: path.dropFirst(), change)
        node["Children"] = children
    }

    private static func isFolder(_ node: Plist) -> Bool { node["WebBookmarkType"] as? String == "WebBookmarkTypeList" }
    private static func children(of node: Plist) -> [Plist] { node["Children"] as? [Plist] ?? [] }

    private mutating func recordModification(of node: Plist, fields: Plist) throws {
        guard usesICloud else { return }
        let id = node["WebBookmarkUUID"] as? String
        if let serverID = try Self.serverID(of: node) {
            var fields = fields
            fields["BookmarkServerID"] = serverID
            record("Modify", for: node, fields: fields)
        } else if !changes.contains(where: { Self.isAddition($0, of: id) }) {
            throw SafariWriteError.unsupportedSync
        }
        // A pending Add uploads the item's current contents and position.
    }

    private static func isAddition(_ change: Plist, of id: String?) -> Bool {
        change["Type"] as? String == "Add" && change["BookmarkUUID"] as? String == id
    }

    private static func isAddition(_ change: Plist, in ids: Set<String>) -> Bool {
        guard let id = change["BookmarkUUID"] as? String else { return false }
        return ids.contains(id) && isAddition(change, of: id)
    }

    private mutating func recordDeletion(of node: Plist) throws {
        guard Self.isFolder(node) || node["WebBookmarkType"] as? String == "WebBookmarkTypeLeaf" else {
            throw SafariWriteError.invalidOperation
        }
        for child in Self.children(of: node) { try recordDeletion(of: child) }
        guard usesICloud else { return }
        if let serverID = try Self.serverID(of: node) {
            guard let data = (node["Sync"] as? Plist)?["Data"] as? Data else { throw SafariWriteError.unsupportedSync }
            record("Delete", for: node, fields: ["BookmarkServerID": serverID, "DeletedBookmarkSyncData": data])
        } else {
            let id = node["WebBookmarkUUID"] as? String
            // Removing a local-only item cancels its pending upload instead of creating a tombstone.
            guard !changes.contains(where: {
                $0["BookmarkUUID"] as? String == id && !["Add", "Modify"].contains($0["Type"] as? String)
            }) else { throw SafariWriteError.unsupportedSync }
            changes.removeAll { $0["BookmarkUUID"] as? String == id }
        }
    }

    private static func serverID(of node: Plist) throws -> String? {
        guard let value = node["Sync"] else { return nil }
        guard let sync = value as? Plist, let id = sync["ServerID"] as? String, !id.isEmpty else {
            throw SafariWriteError.unsupportedSync
        }
        return id
    }

    private mutating func record(_ type: String, for node: Plist, fields: Plist = [:]) {
        let token = UUID().uuidString
        var change = fields
        change["Token"] = token
        change["Type"] = type
        change["BookmarkType"] = Self.isFolder(node) ? "Folder" : "Leaf"
        change["BookmarkUUID"] = node["WebBookmarkUUID"]
        changes.append(change)
        addedTokens.insert(token)
    }

    mutating func saveChanges() {
        guard usesICloud, var sync = root["Sync"] as? Plist else { return }
        if changes.isEmpty {
            if (sync["Changes"] as? [Plist])?.isEmpty != false { return }
            sync.removeValue(forKey: "Changes")
        } else {
            sync["Changes"] = changes
        }
        root["Sync"] = sync
    }
}
