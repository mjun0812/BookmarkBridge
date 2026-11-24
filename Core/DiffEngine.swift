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

struct CrossBrowserDifference: Identifiable {
    struct ID: Hashable {
        let pathComponents: [String]
        let url: String?
    }
    let id: ID
    let safariCount: Int
    let chromeCount: Int
    var path: String { id.pathComponents.map { String(reflecting: $0) }.joined(separator: " / ") }
    var url: String? { id.url }
}

enum CrossBrowserComparison {
    // Exact components and multiplicities expose differences without inventing shared identity.
    static func differences(safari: BrowserSnapshot, chrome: BrowserSnapshot) -> [CrossBrowserDifference] {
        func counts(_ snapshot: BrowserSnapshot) -> [CrossBrowserDifference.ID: Int] {
            let byID = Dictionary(uniqueKeysWithValues: snapshot.nodes.map { ($0.id, $0) })
            var result: [CrossBrowserDifference.ID: Int] = [:]
            for node in snapshot.nodes where node.parentID != nil {
                var components = [node.title]
                var parent = node.parentID
                while let id = parent, let ancestor = byID[id] {
                    if ancestor.parentID != nil || !ancestor.title.isEmpty { components.insert(ancestor.title, at: 0) }
                    parent = ancestor.parentID
                }
                result[CrossBrowserDifference.ID(pathComponents: components, url: node.url), default: 0] += 1
            }
            return result
        }
        let left = counts(safari), right = counts(chrome)
        return Set(left.keys).union(right.keys).filter { left[$0, default: 0] != right[$0, default: 0] }
            .sorted {
                if $0.pathComponents != $1.pathComponents {
                    return $0.pathComponents.lexicographicallyPrecedes($1.pathComponents)
                }
                return ($0.url ?? "") < ($1.url ?? "")
            }
            .map { CrossBrowserDifference(id: $0, safariCount: left[$0, default: 0], chromeCount: right[$0, default: 0]) }
    }
}

struct CrossBrowserDiff: Equatable {
    struct Counts: Equatable {
        let safari: Int
        let chrome: Int
    }
    /// Differing nodes of each snapshot, keyed by node ID, with the number of nodes sharing the same key in both browsers.
    let safari: [UUID: Counts]
    let chrome: [UUID: Counts]

    /// IDs of the differing nodes in `snapshot` and all of their ancestors.
    func visibleNodeIDs(in snapshot: BrowserSnapshot) -> Set<UUID> {
        fatalError("skeleton: not implemented")
    }
}

extension CrossBrowserComparison {
    // Bookmarks bar and menu/other roots are compared as the same place; their browser-specific names never count as differences.
    static func diff(safari: BrowserSnapshot, chrome: BrowserSnapshot) -> CrossBrowserDiff {
        fatalError("skeleton: not implemented")
    }
}
