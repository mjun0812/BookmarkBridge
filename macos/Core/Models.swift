import Foundation

enum BrowserSource: String, Codable, CaseIterable, Sendable {
    case safari, chrome
    var label: String { self == .safari ? "Safari" : "Chrome" }
}

struct SourceKey: Hashable, Codable, Sendable {
    let source: BrowserSource
    let profile: String
}

struct ExternalNode: Codable, Equatable, Sendable {
    let externalID: String
    let title: String
    let url: String?
    let parentID: String?
    let position: Int
    let protectedRoot: Bool
    var unmodifiable: Bool? = nil
}

/// The pair of roots both browsers keep: Safari Favorites with the Chrome bookmarks bar, and the Safari Bookmarks Menu with Chrome Other bookmarks.
enum SyncRoot: String, Codable, CaseIterable, Sendable {
    case bar, menu

    /// Stands for the root pair in sync plans and baselines, so the browser-specific root IDs never become sync items of their own.
    var id: UUID {
        switch self {
        case .bar: UUID(uuidString: "4F1B2C3D-0000-4000-8000-0000000000BA")!
        case .menu: UUID(uuidString: "4F1B2C3D-0000-4000-8000-00000000004E")!
        }
    }

    /// The IDs of both fixed root items.
    static let itemIDs = Set(allCases.map(\.id))

    var label: String {
        switch self {
        case .bar: String(localized: "Favorites / Bookmarks Bar")
        case .menu: String(localized: "Bookmarks Menu / Other Bookmarks")
        }
    }
}

struct ParsedTree: Sendable {
    let nodes: [ExternalNode]
    let warnings: [String]
    /// Kept beside the nodes rather than on them so that node equality, which acquisitions and plans compare against saved snapshots, ignores it.
    var syncRoots: [String: SyncRoot] = [:]
    /// External IDs of the recorded roots that Chrome saves to the Google Account (`syncing: true`). Empty for Safari.
    var accountRoots: Set<String> = []
}

struct BookmarkNode: Codable, Identifiable, Hashable, Sendable {
    let id: UUID
    let externalID: String
    let title: String
    let url: String?
    let parentID: UUID?
    let position: Int
    let protectedRoot: Bool
    var unmodifiable: Bool? = nil
}

struct BrowserSnapshot: Codable, Equatable, Sendable {
    let key: SourceKey
    let observedAt: Date
    let nodes: [BookmarkNode]
    /// Folder external IDs mapped to their sync root kind. `nil` in snapshots saved before the kinds were recorded.
    var syncRoots: [String: SyncRoot]? = nil
    /// The recorded roots Chrome saves to the Google Account. `nil` in snapshots saved before they were recorded.
    var accountRoots: Set<String>? = nil

    /// Only an unambiguous account copy takes precedence over a device folder of the same kind.
    var deviceOnlyRoots: [BookmarkNode] {
        guard let accountRoots, !accountRoots.isEmpty, let syncRoots else { return [] }
        let accounts = Dictionary(grouping: accountRoots.compactMap { syncRoots[$0] }, by: { $0 })
        return nodes.filter { node in
            guard let kind = syncRoots[node.externalID] else { return false }
            return accounts[kind]?.count == 1 && !accountRoots.contains(node.externalID)
        }
    }

    func path(for node: BookmarkNode) -> String {
        let byID = Dictionary(uniqueKeysWithValues: nodes.map { ($0.id, $0) })
        var names = [node.title.isEmpty ? key.source.label : node.title]
        var parent = node.parentID
        while let id = parent, let ancestor = byID[id] {
            if !ancestor.title.isEmpty { names.insert(ancestor.title, at: 0) }
            parent = ancestor.parentID
        }
        return names.joined(separator: " / ")
    }
}

enum ChangeKind: String, Codable, CaseIterable, Sendable {
    case added, updated, moved, reordered, deleted
    var label: String {
        switch self {
        case .added: return String(localized: "Add")
        case .updated: return String(localized: "Update")
        case .moved: return String(localized: "Move")
        case .reordered: return String(localized: "Reorder")
        case .deleted: return String(localized: "Delete")
        }
    }
}

struct ObservedChange: Identifiable, Sendable {
    let kind: ChangeKind
    let before: BookmarkNode?
    let after: BookmarkNode?
    var id: String { "\(kind.rawValue)-\((after ?? before!).id)" }
}

struct Observation: Codable, Sendable {
    let previous: BrowserSnapshot
    let current: BrowserSnapshot
    var changes: [ObservedChange] { DiffEngine.changes(from: previous, to: current) }
}
