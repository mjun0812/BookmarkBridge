import Foundation

enum SafariReader {
    static func read(_ url: URL, requireBookmarks: Bool = true) throws -> ParsedTree {
        try parse(readData(url), requireBookmarks: requireBookmarks)
    }

    /// Opens the file without reading its contents. Full Disk Access is enforced when a file is opened,
    /// so permission bits alone cannot tell whether the grant has taken effect.
    static func isReadable(_ url: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        try? handle.close()
        return true
    }

    static func readData(_ url: URL) throws -> Data {
        do {
            for _ in 0..<3 {
                let before = try FileManager.default.attributesOfItem(atPath: url.path)
                let data = try Data(contentsOf: url)
                let after = try FileManager.default.attributesOfItem(atPath: url.path)
                if before[.systemFileNumber] as? NSNumber == after[.systemFileNumber] as? NSNumber,
                   before[.modificationDate] as? Date == after[.modificationDate] as? Date,
                   before[.size] as? NSNumber == after[.size] as? NSNumber,
                   after[.size] as? Int == data.count { return data }
            }
            throw AcquisitionError.changedDuringRead
        } catch {
            let failure = error as NSError
            let underlying = failure.userInfo[NSUnderlyingErrorKey] as? NSError
            if (failure.domain == NSCocoaErrorDomain && failure.code == NSFileReadNoPermissionError)
                || (failure.domain == NSPOSIXErrorDomain && [1, 13].contains(failure.code))
                || (underlying?.domain == NSPOSIXErrorDomain && [1, 13].contains(underlying!.code)) {
                throw AcquisitionError.permissionDenied
            }
            throw error
        }
    }

    static func parse(_ data: Data, requireBookmarks: Bool = true) throws -> ParsedTree {
        guard let root = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else {
            throw AcquisitionError.malformed
        }
        return try parseDocument(root, requireBookmarks: requireBookmarks)
    }

    static func parseDocument(_ root: [String: Any], requireBookmarks: Bool = true) throws -> ParsedTree {
        guard root["WebBookmarkFileVersion"] as? Int == 1,
              root["WebBookmarkType"] as? String == "WebBookmarkTypeList" else {
            throw AcquisitionError.malformed
        }
        var nodes: [ExternalNode] = [], warnings: [String] = [], syncRoots: [String: SyncRoot] = [:]
        func visit(_ raw: [String: Any], parent: String?, position: Int, depth: Int) throws {
            guard depth < 256 else { throw AcquisitionError.malformed }
            let type = raw["WebBookmarkType"] as? String
            if type == "WebBookmarkTypeProxy" { return }
            if type == "WebBookmarkTypeList", depth == 1, raw["Title"] as? String == "com.apple.ReadingList" { return }
            guard ["WebBookmarkTypeList", "WebBookmarkTypeLeaf"].contains(type) else {
                warnings.append(String(localized: "An unsupported Safari item was excluded."))
                return
            }
            guard let id = raw["WebBookmarkUUID"] as? String, !id.isEmpty else { throw AcquisitionError.malformed }
            let isFolder = type == "WebBookmarkTypeList"
            guard let title = isFolder ? raw["Title"] as? String : (raw["URIDictionary"] as? [String: Any])?["title"] as? String else {
                throw AcquisitionError.malformed
            }
            let url = raw["URLString"] as? String
            guard isFolder || url != nil else { throw AcquisitionError.malformed }
            guard raw["Children"] == nil || (isFolder && raw["Children"] is [[String: Any]]) else { throw AcquisitionError.malformed }
            let syncRoot = depth == 1 ? ["BookmarksBar": SyncRoot.bar, "BookmarksMenu": .menu][title] : nil
            if isFolder, let syncRoot { syncRoots[id] = syncRoot }
            nodes.append(ExternalNode(externalID: id, title: title, url: isFolder ? nil : url,
                                      parentID: parent, position: position,
                                      protectedRoot: depth == 0 || syncRoot != nil))
            for (index, child) in (raw["Children"] as? [[String: Any]] ?? []).enumerated() {
                try visit(child, parent: id, position: index, depth: depth + 1)
            }
        }
        try visit(root, parent: nil, position: 0, depth: 0)
        return try validateTree(ParsedTree(nodes: nodes, warnings: warnings, syncRoots: syncRoots), requireBookmarks: requireBookmarks)
    }
}

enum ChromeReader {
    static func parse(_ data: Data, requireBookmarks: Bool = true) throws -> ParsedTree {
        let roots = try JSONDecoder().decode([ChromeBookmark].self, from: data)
        guard roots.count == 1, roots[0].id == "0", roots[0].url == nil, roots[0].parentId == nil,
              roots[0].children != nil else { throw AcquisitionError.malformed }
        var nodes: [ExternalNode] = [], syncRoots: [String: SyncRoot] = [:], accountRoots: Set<String> = []
        func visit(_ raw: ChromeBookmark, parent: String?, position: Int, depth: Int) throws {
            guard depth < 256, !raw.id.isEmpty,
                  (raw.url == nil && raw.children != nil) || (raw.url != nil && raw.children == nil),
                  raw.parentId == parent, raw.index == nil || raw.index == position else { throw AcquisitionError.malformed }
            // Chrome may keep an account copy and a local copy of the same root under different IDs, so only folderType identifies the kind.
            if depth == 1, let syncRoot = ["bookmarks-bar": SyncRoot.bar, "other": .menu][raw.folderType ?? ""] {
                syncRoots[raw.id] = syncRoot
                if raw.syncing == true { accountRoots.insert(raw.id) }
            }
            nodes.append(ExternalNode(externalID: raw.id, title: raw.title, url: raw.url, parentID: parent,
                                      position: position, protectedRoot: depth == 0 || raw.folderType != nil || (depth == 1 && raw.url == nil),
                                      unmodifiable: raw.unmodifiable != nil || (parent.flatMap { id in nodes.first { $0.externalID == id }?.unmodifiable } ?? false)))
            for (index, child) in (raw.children ?? []).enumerated() {
                try visit(child, parent: raw.id, position: index, depth: depth + 1)
            }
        }
        try visit(roots[0], parent: nil, position: 0, depth: 0)
        return try validateTree(ParsedTree(nodes: nodes, warnings: [], syncRoots: syncRoots, accountRoots: accountRoots),
                                requireBookmarks: requireBookmarks)
    }
}

private func validateTree(_ tree: ParsedTree, requireBookmarks: Bool = true) throws -> ParsedTree {
    guard Set(tree.nodes.map(\.externalID)).count == tree.nodes.count else { throw AcquisitionError.malformed }
    guard !requireBookmarks || tree.nodes.contains(where: { $0.url != nil }) else { throw AcquisitionError.empty }
    return tree
}

/// A Chrome profile that has the BookmarkBridge extension. Profiles that share a name show their folder name after it.
struct ChromeProfile: Equatable, Identifiable, Sendable {
    let directory: String
    let name: String
    var id: String { directory }
}

enum ChromeProfileError: LocalizedError, Equatable {
    case notFound, unreadable

    var errorDescription: String? {
        switch self {
        case .notFound: String(localized: "Google Chrome profiles were not found. Install Google Chrome and open it once.")
        case .unreadable: String(localized: "Chrome’s profile files could not be read. Chrome may have changed how it saves them; update BookmarkBridge.")
        }
    }
}

enum ChromeProfileReader {
    /// The profiles in `userData` that have the extension, by name. Chrome saves extension settings in Secure Preferences on macOS,
    /// and both files are read so that a change in where Chrome protects them does not hide the extension.
    static func profiles(in userData: URL) throws -> [ChromeProfile] {
        let localState = userData.appendingPathComponent("Local State")
        guard FileManager.default.fileExists(atPath: localState.path) else { throw ChromeProfileError.notFound }
        guard let cache = (try object(at: localState)["profile"] as? [String: Any])?["info_cache"] as? [String: Any] else {
            throw ChromeProfileError.unreadable
        }
        var found: [(directory: String, name: String)] = []
        for (directory, info) in cache {
            let hasExtension = try ["Secure Preferences", "Preferences"].contains { file in
                let url = userData.appendingPathComponent(directory).appendingPathComponent(file)
                // A newly made profile may not have written its settings yet.
                guard FileManager.default.fileExists(atPath: url.path) else { return false }
                let settings = (try object(at: url)["extensions"] as? [String: Any])?["settings"] as? [String: Any]
                // Chrome leaves an empty entry when the extension is removed. Only an installed extension's entry has its folder.
                return (settings?[BridgePaths.extensionID] as? [String: Any])?["path"] != nil
            }
            if hasExtension { found.append((directory, (info as? [String: Any])?["name"] as? String ?? directory)) }
        }
        let sharedNames = Dictionary(grouping: found, by: \.name).filter { $0.value.count > 1 }.keys
        return found.map { ChromeProfile(directory: $0.directory, name: sharedNames.contains($0.name) ? "\($0.name) (\($0.directory))" : $0.name) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private static func object(at url: URL) throws -> [String: Any] {
        guard let data = try? Data(contentsOf: url),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw ChromeProfileError.unreadable }
        return object
    }
}
