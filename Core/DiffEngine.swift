import Foundation

enum DiffEngine {
    static func changes(from before: BrowserSnapshot, to after: BrowserSnapshot) -> [ObservedChange] {
        let old = Dictionary(uniqueKeysWithValues: before.nodes.map { ($0.id, $0) })
        let new = Dictionary(uniqueKeysWithValues: after.nodes.map { ($0.id, $0) })
        var changes: [ObservedChange] = []
        for node in after.nodes {
            guard let previous = old[node.id] else {
                changes.append(ObservedChange(kind: .added, before: nil, after: node))
                continue
            }
            if previous.title != node.title || previous.url != node.url {
                changes.append(ObservedChange(kind: .updated, before: previous, after: node))
            }
            if previous.parentID != node.parentID {
                changes.append(ObservedChange(kind: .moved, before: previous, after: node))
            } else if previous.position != node.position {
                changes.append(ObservedChange(kind: .reordered, before: previous, after: node))
            }
        }
        for node in before.nodes where new[node.id] == nil {
            changes.append(ObservedChange(kind: .deleted, before: node, after: nil))
        }
        return changes
    }
}

/// How a differing item reads when one browser is taken as the base: only in the base, only in the other browser, or in both with different counts.
enum DiffMark: Equatable {
    case removed, added, changed
}

struct CrossBrowserDiff: Equatable {
    struct Counts: Equatable {
        let safari: Int
        let chrome: Int

        func mark(base: BrowserSource) -> DiffMark {
            let (inBase, inOther) = base == .safari ? (safari, chrome) : (chrome, safari)
            if inOther == 0 { return .removed }
            if inBase == 0 { return .added }
            return .changed
        }
    }
    /// Differing nodes of each snapshot, keyed by node ID, with the number of nodes sharing the same key in both browsers.
    let safari: [UUID: Counts]
    let chrome: [UUID: Counts]

    /// IDs of the differing nodes in `snapshot` and all of their ancestors.
    func visibleNodeIDs(in snapshot: BrowserSnapshot) -> Set<UUID> {
        let differing = snapshot.key.source == .safari ? safari : chrome
        let parents = Dictionary(uniqueKeysWithValues: snapshot.nodes.map { ($0.id, $0.parentID) })
        var visible = Set<UUID>()
        for id in differing.keys {
            var next: UUID? = id
            while let current = next, visible.insert(current).inserted {
                next = parents[current] ?? nil
            }
        }
        return visible
    }
}

enum CrossBrowserComparison {
    // Bookmarks bar and menu/other roots are compared as the same place; their browser-specific names never count as differences.
    static func diff(safari: BrowserSnapshot, chrome: BrowserSnapshot) -> CrossBrowserDiff {
        let safariKeys = itemKeys(safari), chromeKeys = itemKeys(chrome)
        let safariCounts = Dictionary(safariKeys.values.map { ($0, 1) }, uniquingKeysWith: +)
        let chromeCounts = Dictionary(chromeKeys.values.map { ($0, 1) }, uniquingKeysWith: +)
        func differing(_ keys: [UUID: ItemKey]) -> [UUID: CrossBrowserDiff.Counts] {
            keys.compactMapValues { key in
                let counts = CrossBrowserDiff.Counts(safari: safariCounts[key, default: 0], chrome: chromeCounts[key, default: 0])
                return counts.safari == counts.chrome ? nil : counts
            }
        }
        return CrossBrowserDiff(safari: differing(safariKeys), chrome: differing(chromeKeys))
    }

    /// Keys of every node below the top-level root, except the sync roots themselves.
    private static func itemKeys(_ snapshot: BrowserSnapshot) -> [UUID: ItemKey] {
        let byID = Dictionary(uniqueKeysWithValues: snapshot.nodes.map { ($0.id, $0) })
        let syncRoots = snapshot.syncRoots ?? [:]
        let deviceRoots = Set(snapshot.deviceOnlyRoots.map(\.id))
        var keys: [UUID: ItemKey] = [:]
        items: for node in snapshot.nodes where node.parentID != nil && syncRoots[node.externalID] == nil {
            var path = [node.title]
            var root: SyncRoot?
            var parent = node.parentID
            while let id = parent, let ancestor = byID[id], ancestor.parentID != nil {
                if let syncRoot = syncRoots[ancestor.externalID] {
                    if deviceRoots.contains(id) { continue items }
                    root = syncRoot
                    break
                }
                path.insert(ancestor.title, at: 0)
                parent = ancestor.parentID
            }
            keys[node.id] = ItemKey(root: root, path: path, url: node.url)
        }
        return keys
    }

    private struct ItemKey: Hashable {
        /// `nil` when the node is not under a sync root; `path` then starts below the top-level root.
        let root: SyncRoot?
        /// Folder titles below the root followed by the node's own title, kept as separate components so a title containing " / " never collides with nested folders.
        let path: [String]
        let url: String?
    }
}
