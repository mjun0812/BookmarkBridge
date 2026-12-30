import Foundation

struct SyncItem: Codable, Equatable, Sendable {
    let id: UUID
    var safariID: String?
    var chromeID: String?
    var value: SyncValue
    var excluded: Bool? = nil
    /// Set aside in this plan because the item could not be paired one-to-one. It gets a new ID in every plan and never enters the baseline.
    var unmatched: Bool? = nil

    func externalID(in browser: BrowserSource) -> String? {
        browser == .safari ? safariID : chromeID
    }
}

struct SyncValue: Codable, Equatable, Sendable {
    let title: String
    let url: String?
    let parent: UUID
    var position: Int
}

struct SyncEdit: Codable, Identifiable, Sendable {
    struct MovePaths: Codable, Sendable {
        let before: String
        let after: String
    }

    let id: UUID
    let item: UUID
    let kind: ChangeKind
    let before: SyncValue?
    let after: SyncValue?
    let path: String
    var movePaths: MovePaths? = nil
}

struct SyncConflict: Identifiable, Sendable {
    enum Kind: String, Sendable {
        case title, url, parent, order, deletion, subtree

        var label: String {
            switch self {
            case .title: String(localized: "Title conflict")
            case .url: String(localized: "URL conflict")
            case .parent: String(localized: "Destination folder conflict")
            case .order: String(localized: "Order conflict")
            case .deletion: String(localized: "Deletion and edit conflict")
            case .subtree: String(localized: "Folder deletion and subtree edit conflict")
            }
        }
    }

    struct ID: Hashable, Sendable {
        let kind: Kind
        let safari: String?
        let chrome: String?
        let compared: Compared

        enum Compared: Hashable, Sendable {
            case values(String, String)
            case parents(String, String, String?, String?)
            case nodes(Set<BookmarkNode>, Set<BookmarkNode>)
        }
    }

    /// A bookmark or folder as one browser has it. `id` is the item's ID in sync, shared by both browsers' copies.
    struct Item: Equatable, Sendable {
        let id: UUID
        let title: String
        /// Nil for a folder.
        let url: String?
    }

    /// What each browser has, so the page can show the two versions side by side.
    enum Contents: Equatable, Sendable {
        case title(safari: String, chrome: String)
        case url(safari: String, chrome: String)
        /// The paths of the destination folders.
        case parent(safari: String, chrome: String)
        /// The folder's children in each browser, in order.
        case order(safari: [Item], chrome: [Item])
        /// One browser deleted the item and the other edited it into `kept`.
        case deletion(deletedIn: BrowserSource, kept: Item)
        /// One browser deleted the folder and the other edited something inside it.
        case subtree(deletedIn: BrowserSource)

        var kind: Kind {
            switch self {
            case .title: .title
            case .url: .url
            case .parent: .parent
            case .order: .order
            case .deletion: .deletion
            case .subtree: .subtree
            }
        }
    }

    let id: ID
    let safariPath: String
    let chromePath: String
    let contents: Contents
    let choice: BrowserSource?
}

struct SyncImpact: Sendable {
    let affected: Int
    let existing: Int

    var percentage: Double? { existing == 0 ? nil : Double(affected) / Double(existing) }
    var reachesCountLimit: Bool { affected >= 25 }
    var reachesPercentageLimit: Bool { affected >= 2 && existing > 0 && affected * 10 >= existing }
    var addsMultipleToEmptyFolder: Bool { affected >= 2 && existing == 0 }
    var requiresApproval: Bool { reachesCountLimit || reachesPercentageLimit || addsMultipleToEmptyFolder }
}

struct SyncPreview: Sendable {
    let conflicts: [SyncConflict]
    let safariImpact: SyncImpact
    let chromeImpact: SyncImpact
    let excluded: [SyncExcludedItem]
    /// The items that could not be paired and their candidates in the other browser. Their descendants are counted, not listed.
    let unmatched: [SyncUnmatchedItem]
    /// The items below each root pair that take part in sync, a pair of copies counted once. The root pairs themselves are not counted.
    let syncedItems: [SyncRoot: Int]
    /// The sync item IDs each rule leaves out: its matches in either browser and their descendants. Rules can overlap.
    let excludedByRule: [SyncIgnoreRule: Set<UUID>]

    var hasUnresolvedConflicts: Bool { conflicts.contains { $0.choice == nil } }
}

struct SyncUnmatchedItem: Identifiable, Sendable {
    let browser: BrowserSource
    let node: BookmarkNode
    let path: String
    let descendants: Int

    var id: String { "\(browser.rawValue):\(node.externalID)" }
}

struct SyncBatch: Codable, Sendable {
    let initial: Bool
    var items: [SyncItem]
    let desired: [SyncItem]
    let safariEdits: [SyncEdit]
    let chromeEdits: [SyncEdit]
    var chromeIndex = 0
    var staged = false
    var chromePending: ChromeCommand?
    var uncertainCreateAttempt: ApplyAttempt?
    var expectedSafari: [ExternalNode]?
    var safariVerified = false
    var failure: String?
    var failureReason: SyncLogReason?
    var preview: SyncPreview? = nil

    // Conflict choices and approval details are used before the run is saved.
    private enum CodingKeys: String, CodingKey {
        case initial, items, desired, safariEdits, chromeEdits, chromeIndex, staged, chromePending, uncertainCreateAttempt
        case expectedSafari, safariVerified, failure, failureReason
    }

    var deletes: Bool { (safariEdits + chromeEdits).contains { $0.kind == .deleted } }
    var baseline: [SyncItem] { desired + items.filter { $0.excluded == true } }
}

enum SyncPlanner {
    static func plan(scope: SyncScope, safari: BrowserSnapshot, chrome: BrowserSnapshot,
                     baseline: [SyncItem]?, links: [ApplyLink], choices: [SyncConflict.ID: BrowserSource] = [:]) throws -> ApplyPlan {
        guard safari.key == scope.safariKey, chrome.key == scope.chromeKey else { throw AcquisitionError.invalidProfile }
        let safariRoots = try SyncRoot.nodes(in: safari)
        let chromeRoots = try SyncRoot.nodes(in: chrome)
        let left = SyncRoot.allCases.flatMap { ChromePlanner.descendants(safariRoots[$0]!, in: safari) }
        let right = SyncRoot.allCases.flatMap { ChromePlanner.descendants(chromeRoots[$0]!, in: chrome) }
        let safariRootNames = Dictionary(uniqueKeysWithValues: safariRoots.map { ($0.id, $1.title) })
        let chromeRootNames = Dictionary(uniqueKeysWithValues: chromeRoots.map { ($0.id, $1.title) })
        for nodes in [left, right] {
            guard Dictionary(grouping: nodes, by: \.parentID).values.allSatisfy({
                      $0.map(\.position).sorted() == Array($0.indices)
                  }) else {
                throw ApplyError.stopped(String(localized: "The synced bookmarks contain protected or unsupported items."), reason: .folderUnavailable)
            }
        }
        var items = baseline ?? []
        // Each browser root is bound to a fixed item that keeps the same value in every tree, so the roots themselves never change.
        var safariIDs = Dictionary(uniqueKeysWithValues: safariRoots.map { ($1.id, $0.id) })
        var chromeIDs = Dictionary(uniqueKeysWithValues: chromeRoots.map { ($1.id, $0.id) })
        let allSafari = Dictionary(uniqueKeysWithValues: safari.nodes.map { ($0.externalID, $0) })
        let allChrome = Dictionary(uniqueKeysWithValues: chrome.nodes.map { ($0.externalID, $0) })
        let leftIDs = Set((left + safariRoots.values).map(\.externalID)), rightIDs = Set((right + chromeRoots.values).map(\.externalID))
        let knownSafari = Dictionary(uniqueKeysWithValues: items.enumerated().compactMap { index, item in item.safariID.map { ($0, index) } })
        let knownChrome = Dictionary(uniqueKeysWithValues: items.enumerated().compactMap { index, item in item.chromeID.map { ($0, index) } })
        // A stopped run can leave verified pairs with new external IDs before the common baseline advances.
        for link in links {
            if let index = knownSafari[link.sourceID] ?? knownChrome[link.targetID] {
                items[index].safariID = link.sourceID
                items[index].chromeID = link.targetID
            } else {
                items.append(SyncItem(id: UUID(), safariID: link.sourceID, chromeID: link.targetID,
                                      value: SyncValue(title: link.source.title, url: link.source.url, parent: scope.id, position: 0)))
            }
        }
        var outside: [(UUID, BrowserSource)] = []
        var unpaired: [UUID: UUID] = [:]
        for item in items {
            // A one-sided exclusion records no pairing. Its counterpart may have appeared since the last read.
            if item.excluded == true && (item.safariID == nil || item.chromeID == nil) {
                if let node = item.safariID.flatMap({ allSafari[$0] }) ?? item.chromeID.flatMap({ allChrome[$0] }) {
                    unpaired[node.id] = item.id
                }
                continue
            }
            if let externalID = item.safariID, let node = allSafari[externalID] {
                if leftIDs.contains(externalID) { safariIDs[node.id] = item.id }
                else { outside.append((item.id, .safari)) }
            }
            if let externalID = item.chromeID, let node = allChrome[externalID] {
                if rightIDs.contains(externalID) { chromeIDs[node.id] = item.id }
                else { outside.append((item.id, .chrome)) }
            }
        }
        let safariChildren = Dictionary(grouping: left, by: \.parentID)
        let chromeChildren = Dictionary(grouping: right, by: \.parentID)
        var held: [ApplyHold] = []
        var conflicts: [SyncConflict] = []
        var matchedParents: Set<UUID> = []
        var ambiguous: [(BookmarkNode, [BookmarkNode])] = []

        func match(_ leftParent: UUID, _ rightParent: UUID) {
            guard matchedParents.insert(leftParent).inserted else { return }
            let l = safariChildren[leftParent] ?? []
            let r = chromeChildren[rightParent] ?? []
            // Identical items are paired first, so a sibling that only shares the title does not leave them unmatched.
            // What this pass leaves undecided is dropped: identical items also resemble each other, so the next pass reports them.
            _ = pairOneToOne(l, r) { $0.title == $1.title && $0.url == $1.url }
            ambiguous += pairOneToOne(l, r, by: resembles)
            let rightByID = Dictionary(uniqueKeysWithValues: r.compactMap { node in chromeIDs[node.id].map { ($0, node) } })
            for source in l where source.url == nil {
                let target = safariIDs[source.id].flatMap { rightByID[$0] }
                if let target, target.url == nil { match(source.id, target.id) }
            }
        }

        /// Pairs each unpaired item with its only related unpaired counterpart when that counterpart is related to no other item.
        /// Returns the items left without such a counterpart although something is related to them, with their candidates.
        func pairOneToOne(_ l: [BookmarkNode], _ r: [BookmarkNode],
                          by related: (BookmarkNode, BookmarkNode) -> Bool) -> [(BookmarkNode, [BookmarkNode])] {
            let unpairedLeft = l.filter { safariIDs[$0.id] == nil }
            let unpairedRight = r.filter { chromeIDs[$0.id] == nil }
            var undecided: [(BookmarkNode, [BookmarkNode])] = []
            for source in unpairedLeft {
                let candidates = unpairedRight.filter { related(source, $0) }
                guard !candidates.isEmpty else { continue }
                if candidates.count == 1, let target = candidates.first,
                   unpairedLeft.filter({ related($0, target) }).count == 1 {
                    let id = UUID()
                    safariIDs[source.id] = id
                    chromeIDs[target.id] = id
                } else {
                    undecided.append((source, candidates))
                }
            }
            return undecided
        }

        for root in SyncRoot.allCases { match(safariRoots[root]!.id, chromeRoots[root]!.id) }
        let leftFolders = Dictionary(uniqueKeysWithValues: left.filter { $0.url == nil }.map { ($0.externalID, $0.id) })
        let rightFolders = Dictionary(uniqueKeysWithValues: right.filter { $0.url == nil }.map { ($0.externalID, $0.id) })
        // Previously paired folders can have different parents this time.
        for item in items {
            if let l = item.safariID.flatMap({ leftFolders[$0] }), let r = item.chromeID.flatMap({ rightFolders[$0] }) {
                match(l, r)
            }
        }
        for node in left where safariIDs[node.id] == nil {
            safariIDs[node.id] = unpaired[node.id] ?? UUID()
        }
        for node in right where chromeIDs[node.id] == nil {
            chromeIDs[node.id] = unpaired[node.id] ?? UUID()
        }
        let fixed = Dictionary(uniqueKeysWithValues: SyncRoot.allCases.enumerated().map { index, root in
            (root.id, SyncValue(title: root.rawValue, url: nil, parent: scope.id, position: index))
        })
        let safariTree = project(left, ids: safariIDs).merging(fixed) { $1 }
        let chromeTree = project(right, ids: chromeIDs).merging(fixed) { $1 }
        let oldTree = Dictionary(uniqueKeysWithValues: (baseline ?? []).map { ($0.id, $0.value) })
        let lExternal = Dictionary(uniqueKeysWithValues: (left + safariRoots.values).map { (safariIDs[$0.id]!, $0.externalID) })
        let rExternal = Dictionary(uniqueKeysWithValues: (right + chromeRoots.values).map { (chromeIDs[$0.id]!, $0.externalID) })
        let matcher = SyncIgnoreMatcher(scope.ignore?.rules ?? [])
        let ruleMatches = matchingSubtrees(matcher, in: [safariTree, chromeTree])
        // A pair whose Safari item or every candidate matches an exclusion rule is left to the rules.
        let unmatchedSeeds = ambiguous.reduce(into: Set<UUID>()) { seeds, pair in
            let (source, candidates) = pair
            let remaining = candidates.map { chromeIDs[$0.id]! }.filter { !ruleMatches.contains($0) }
            guard !ruleMatches.contains(safariIDs[source.id]!), !remaining.isEmpty else { return }
            seeds.insert(safariIDs[source.id]!)
            seeds.formUnion(remaining)
        }
        // Rules are not applied below an unmatched folder: its counterpart, and so the folder's place in sync, is unknown.
        let unmatched = subtrees(of: unmatchedSeeds, in: [safariTree, chromeTree])
        let excluded = ruleMatches.subtracting(unmatched)
        let excludedBefore = Set((baseline ?? []).filter { $0.excluded == true }.map(\.id))
            .union(matchingSubtrees(matcher, in: [oldTree]))
        let removedRules = scope.ignore?.removedRules ?? []
        var rejoining = excludedBefore
        if !removedRules.isEmpty {
            let removedMatcher = SyncIgnoreMatcher(removedRules)
            rejoining.formUnion(matchingSubtrees(removedMatcher, in: [oldTree, safariTree, chromeTree]))
            // A missing copy may have matched a removed rule after the last shared baseline.
            rejoining.formUnion(Set(safariTree.keys).symmetricDifference(chromeTree.keys))
        }
        rejoining.subtract(excluded)
        let participating = left.filter { !excluded.contains(safariIDs[$0.id]!) }
            + right.filter { !excluded.contains(chromeIDs[$0.id]!) }
        guard participating.allSatisfy({ !$0.protectedRoot && $0.unmodifiable != true }) else {
            throw ApplyError.stopped(String(localized: "The synced bookmarks contain protected or unsupported items."), reason: .folderUnavailable)
        }
        if let (_, browser) = outside.first(where: { !excluded.contains($0.0) }) {
            throw ApplyError.stopped(String(localized: "A synced item in \(browser.label) moved outside the synced bookmarks."), reason: .outsideFolder)
        }
        let known = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0) })
        // Setting a synced item aside would drop it from the baseline and break its pairing with the other browser.
        // Only the outermost synced item under an unmatched folder is reported.
        for (browser, tree, roots) in [(BrowserSource.safari, safariTree, safariRootNames), (.chrome, chromeTree, chromeRootNames)] {
            let inside = unmatched.filter { id in
                guard known[id] != nil, let parent = tree[id]?.parent else { return false }
                let parentIsSetAside = unmatched.contains(parent)
                let parentIsSynced = known[parent] != nil
                return parentIsSetAside && !parentIsSynced
            }
            for itemPath in inside.map({ path($0, tree: tree, roots: roots) }).sorted() {
                held.append(ApplyHold(.syncedItemInUnmatchedFolder(browser, itemPath)))
            }
        }
        let skipped = excluded.union(unmatched)
        let l = safariTree.filter { !skipped.contains($0.key) }
        let r = chromeTree.filter { !skipped.contains($0.key) }
        let base = oldTree.filter { !skipped.contains($0.key) && !rejoining.contains($0.key) }
        let ids = Set(l.keys).union(r.keys).union(base.keys).sorted { $0.uuidString < $1.uuidString }
        items = ids.map { id in
            SyncItem(id: id, safariID: lExternal[id] ?? known[id]?.safariID,
                     chromeID: rExternal[id] ?? known[id]?.chromeID, value: l[id] ?? r[id] ?? base[id]!)
        }
        items += excluded.sorted { $0.uuidString < $1.uuidString }.map { id in
            SyncItem(id: id, safariID: lExternal[id] ?? known[id]?.safariID, chromeID: rExternal[id] ?? known[id]?.chromeID,
                     value: safariTree[id] ?? chromeTree[id]!, excluded: true)
        }
        items += unmatched.sorted { $0.uuidString < $1.uuidString }.map { id in
            SyncItem(id: id, safariID: lExternal[id], chromeID: rExternal[id], value: safariTree[id] ?? chromeTree[id]!, unmatched: true)
        }

        var desired: [UUID: SyncValue] = [:]
        let baseChildren = children(of: base)
        let lChildren = children(of: l), rChildren = children(of: r)

        func edited(_ id: UUID, on side: [UUID: SyncValue], orders: [UUID: [UUID]]) -> Bool {
            guard let previous = base[id], let current = side[id] else { return true }
            if previous.title != current.title || previous.url != current.url || previous.parent != current.parent { return true }
            let currentOrder = orders[current.parent] ?? []
            let previousOrder = baseChildren[previous.parent] ?? []
            let peers = Set(currentOrder).intersection(previousOrder)
            let before = Set(previousOrder.prefix { $0 != id }).intersection(peers)
            let after = Set(currentOrder.prefix { $0 != id }).intersection(peers)
            if before != after { return true }
            return baseChildren[id] != orders[id] || (baseChildren[id] ?? []).contains { edited($0, on: side, orders: orders) }
        }

        func conflict(_ contents: SyncConflict.Contents, at id: UUID, members: Set<UUID> = []) -> BrowserSource {
            // A new plan assigns fresh sync IDs to new items. Keep choices tied to the browser nodes instead.
            let compared: SyncConflict.ID.Compared
            switch contents {
            case let .title(first, second), let .url(first, second):
                compared = .values(first, second)
            case let .parent(first, second):
                compared = .parents(first, second, lExternal[l[id]!.parent], rExternal[r[id]!.parent])
            case .order, .deletion, .subtree:
                let ids: Set<UUID> = contents.kind == .order
                    ? Set(lChildren[id] ?? []).union(rChildren[id] ?? [])
                    : members.union([id])
                compared = .nodes(Set(ids.compactMap { lExternal[$0].flatMap { allSafari[$0] } }),
                                  Set(ids.compactMap { rExternal[$0].flatMap { allChrome[$0] } }))
            }
            let key = SyncConflict.ID(kind: contents.kind, safari: lExternal[id], chrome: rExternal[id], compared: compared)
            conflicts.append(SyncConflict(id: key, safariPath: path(id, tree: l[id] == nil ? base : l, roots: safariRootNames),
                                          chromePath: path(id, tree: r[id] == nil ? base : r, roots: chromeRootNames),
                                          contents: contents, choice: choices[key]))
            return choices[key] ?? .safari
        }

        func merge<T: Equatable>(_ before: T?, _ first: T, _ second: T, choose: () -> BrowserSource) -> T {
            if first == second || second == before { return first }
            if first == before { return second }
            return choose() == .safari ? first : second
        }

        let deletedFolders = Dictionary(uniqueKeysWithValues: ids.compactMap { id -> (UUID, BrowserSource)? in
            guard base[id] != nil else { return nil }
            if let folder = l[id], folder.url == nil, r[id] == nil, edited(id, on: l, orders: lChildren) { return (id, .chrome) }
            if let folder = r[id], folder.url == nil, l[id] == nil, edited(id, on: r, orders: rChildren) { return (id, .safari) }
            return nil
        })
        var subtreeChoices: [UUID: BrowserSource] = [:]
        let subtreeRoots = ids.filter { id in
            guard let deletedOn = deletedFolders[id] else { return false }
            var parent = base[id]?.parent
            while let ancestor = parent {
                if deletedFolders[ancestor] == deletedOn { return false }
                parent = base[ancestor]?.parent
            }
            return true
        }
        var overlappingChoices = false
        for id in subtreeRoots {
            var members: Set<UUID> = []
            // Nodes moved into or out of the folder belong to the choice as well.
            for groups in [baseChildren, lChildren, rChildren] {
                var pending = [id]
                while let member = pending.popLast() {
                    members.insert(member)
                    pending.append(contentsOf: groups[member] ?? [])
                }
            }
            let choice = conflict(.subtree(deletedIn: deletedFolders[id]!), at: id, members: members)
            for member in members {
                if let earlier = subtreeChoices[member], earlier != choice { overlappingChoices = true }
                subtreeChoices[member] = choice
            }
        }
        if overlappingChoices {
            held.append(ApplyHold(.overlappingConflicts))
        }

        for id in ids {
            if let choice = subtreeChoices[id] {
                desired[id] = choice == .safari ? l[id] : r[id]
                continue
            }
            let previous = base[id]
            switch (l[id], r[id]) {
            case let (first?, second?):
                guard (first.url == nil) == (second.url == nil) else {
                    held.append(ApplyHold(.differentItemTypes(first.title)))
                    continue
                }
                desired[id] = SyncValue(
                    title: merge(previous?.title, first.title, second.title) {
                        conflict(.title(safari: first.title, chrome: second.title), at: id)
                    },
                    // Both are bookmarks here: the guard above holds mixed types, and two folders have the same nil URL.
                    url: merge(previous.map(\.url), first.url, second.url) {
                        conflict(.url(safari: first.url!, chrome: second.url!), at: id)
                    },
                    parent: merge(previous?.parent, first.parent, second.parent) {
                        conflict(.parent(safari: path(first.parent, tree: l, roots: safariRootNames),
                                         chrome: path(second.parent, tree: r, roots: chromeRootNames)), at: id)
                    },
                    position: 0)
            case let (first?, nil):
                if previous == nil {
                    if known[id]?.chromeID != nil && baseline != nil && !rejoining.contains(id) {
                        held.append(ApplyHold(.chromeItemMissing(first.title)))
                    }
                    desired[id] = first
                } else if edited(id, on: l, orders: lChildren),
                          conflict(.deletion(deletedIn: .chrome, kept: item(id, in: l)), at: id) == .safari {
                    desired[id] = first
                }
            case let (nil, second?):
                if previous == nil {
                    if known[id]?.safariID != nil && baseline != nil && !rejoining.contains(id) {
                        held.append(ApplyHold(.safariItemMissing(second.title)))
                    }
                    desired[id] = second
                } else if edited(id, on: r, orders: rChildren),
                          conflict(.deletion(deletedIn: .safari, kept: item(id, in: r)), at: id) == .chrome {
                    desired[id] = second
                }
            case (nil, nil): break
            }
        }

        let desiredChildren = Dictionary(grouping: desired.keys, by: { desired[$0]!.parent })
        for parent in desiredChildren.keys.sorted(by: { $0.uuidString < $1.uuidString }) {
            let members = desiredChildren[parent]!
            let wanted = Set(members)
            let leftOrder = (lChildren[parent] ?? []).filter(wanted.contains)
            let rightOrder = (rChildren[parent] ?? []).filter(wanted.contains)
            let shared = Set(leftOrder).intersection(rightOrder)
            let old = (baseChildren[parent] ?? []).filter(shared.contains)
            let stable = Set(old)
            let leftStable = leftOrder.filter(stable.contains), rightStable = rightOrder.filter(stable.contains)
            let stableOrder = leftStable == old ? rightStable : leftStable
            let stableConflict = leftStable != rightStable && leftStable != old && rightStable != old
            let ordered: [UUID]
            if let choice = subtreeChoices[parent] {
                ordered = order(members, stable: choice == .safari ? leftOrder : rightOrder, left: [], right: [])!
            } else if !stableConflict, let merged = order(members, stable: stableOrder, left: leftOrder, right: rightOrder) {
                ordered = merged
            } else {
                let choice = conflict(.order(safari: (lChildren[parent] ?? []).map { item($0, in: l) },
                                             chrome: (rChildren[parent] ?? []).map { item($0, in: r) }), at: parent)
                let preferred = choice == .safari ? leftOrder : rightOrder
                let other = choice == .safari ? rightOrder : leftOrder
                ordered = order(members, stable: preferred, left: [], right: other)
                    ?? order(members, stable: preferred, left: [], right: [])!
            }
            for (index, id) in ordered.enumerated() { desired[id]!.position = index }
        }
        let ordered = preorder(desired, root: scope.id)
        if ordered.count != desired.count {
            held.append(ApplyHold(.invalidHierarchy))
        }
        if participating.contains(where: { $0.title.hasPrefix("BookmarkBridge pending ") }) {
            held.append(ApplyHold(.unresolvedCreate))
        }
        var safariEdits: [SyncEdit] = []
        var chromeEdits: [SyncEdit] = []
        if held.isEmpty && conflicts.allSatisfy({ $0.choice != nil }) {
            safariEdits = edits(from: safariTree, to: desired, order: ordered, exclude: skipped, root: scope.id, roots: safariRootNames)
            chromeEdits = edits(from: chromeTree, to: desired, order: ordered, exclude: skipped, root: scope.id, roots: chromeRootNames)
            for (tree, changes, browser) in [(safariTree, safariEdits, BrowserSource.safari), (chromeTree, chromeEdits, .chrome)] {
                let ancestors = ancestors(of: excluded, in: tree)
                for edit in changes where ancestors.contains(edit.item) && [.deleted, .moved, .updated].contains(edit.kind) {
                    held.append(ApplyHold(.excludedDescendant(browser, edit.path)))
                }
                for edit in changes where edit.kind == .deleted && rejoining.contains(edit.item) {
                    held.append(ApplyHold(.returningDeletion(browser, edit.path)))
                }
            }
            if !matcher.matches(in: desired).isEmpty {
                held.append(ApplyHold(.resultWouldBeExcluded))
            }
            if !held.isEmpty { safariEdits = []; chromeEdits = [] }
        }
        let excludedItems = [(BrowserSource.safari, left, safariIDs, safariTree, safariRootNames),
                             (.chrome, right, chromeIDs, chromeTree, chromeRootNames)].flatMap { browser, nodes, ids, tree, roots in
            nodes.filter { excluded.contains(ids[$0.id]!) }.map { node in
                SyncExcludedItem(browser: browser, node: node, path: path(ids[node.id]!, tree: tree, roots: roots))
            }.sorted { ($0.path, $0.id) < ($1.path, $1.id) }
        }
        let unmatchedItems = [(BrowserSource.safari, left, safariIDs, safariTree, safariRootNames),
                              (.chrome, right, chromeIDs, chromeTree, chromeRootNames)].flatMap { browser, nodes, ids, tree, roots in
            nodes.filter { unmatchedSeeds.contains(ids[$0.id]!) }.map { node in
                SyncUnmatchedItem(browser: browser, node: node, path: path(ids[node.id]!, tree: tree, roots: roots),
                                  descendants: subtrees(of: [ids[node.id]!], in: [tree]).count - 1)
            }.sorted { ($0.path, $0.id) < ($1.path, $1.id) }
        }
        // The fixed root items are not bookmarks, so they stay out of the counts that decide whether approval is required.
        let safariImpact = SyncImpact(affected: Set(safariEdits.map(\.item)).count, existing: l.keys.count { fixed[$0] == nil })
        let chromeImpact = SyncImpact(affected: Set(chromeEdits.map(\.item)).count, existing: r.keys.count { fixed[$0] == nil })
        let sortedConflicts = conflicts.sorted {
            ($0.safariPath, $0.chromePath, $0.id.kind.rawValue, $0.id.safari ?? "", $0.id.chrome ?? "")
                < ($1.safariPath, $1.chromePath, $1.id.kind.rawValue, $1.id.safari ?? "", $1.id.chrome ?? "")
        }
        // A pair has one ID in both trees, so it counts once, under its Safari place when Safari has it.
        var syncedItems = Dictionary(uniqueKeysWithValues: SyncRoot.allCases.map { ($0, 0) })
        for id in Set(l.keys).union(r.keys).subtracting(SyncRoot.itemIDs) {
            let tree = l[id] != nil ? l : r
            var parent = tree[id]!.parent
            while !SyncRoot.itemIDs.contains(parent), let next = tree[parent]?.parent { parent = next }
            if let root = SyncRoot.allCases.first(where: { $0.id == parent }) { syncedItems[root]! += 1 }
        }
        var excludedByRule: [SyncIgnoreRule: Set<UUID>] = [:]
        for rule in scope.ignore?.rules ?? [] {
            excludedByRule[rule] = matchingSubtrees(SyncIgnoreMatcher([rule]), in: [safariTree, chromeTree]).intersection(excluded)
        }
        let batch = SyncBatch(initial: baseline == nil, items: items,
                              desired: items.compactMap { item in desired[item.id].map {
                                  SyncItem(id: item.id, safariID: lExternal[item.id], chromeID: rExternal[item.id], value: $0)
                              } }, safariEdits: safariEdits, chromeEdits: chromeEdits,
                              preview: SyncPreview(conflicts: sortedConflicts, safariImpact: safariImpact, chromeImpact: chromeImpact,
                                                   excluded: excludedItems, unmatched: unmatchedItems,
                                                   syncedItems: syncedItems, excludedByRule: excludedByRule))
        return ApplyPlan(id: UUID(), scope: scope, safari: safari, chrome: chrome, links: links,
                         held: held, requiresLargeApproval: safariImpact.requiresApproval || chromeImpact.requiresApproval, sync: batch)
    }

    /// Builds an `ApplyPlan` that brings both browsers' synced folders to the state captured in `target`.
    /// Existing exclusion rules are respected so excluded items stay untouched.
    static func planRestore(scope: SyncScope, safari: BrowserSnapshot, chrome: BrowserSnapshot,
                            target: BrowserSnapshot, links: [ApplyLink]) throws -> ApplyPlan {
        guard safari.key == scope.safariKey, chrome.key == scope.chromeKey else { throw AcquisitionError.invalidProfile }
        let safariRoots = try SyncRoot.nodes(in: safari)
        let chromeRoots = try SyncRoot.nodes(in: chrome)
        let targetRoots = try SyncRoot.nodes(in: target)
        let left = SyncRoot.allCases.flatMap { ChromePlanner.descendants(safariRoots[$0]!, in: safari) }
        let right = SyncRoot.allCases.flatMap { ChromePlanner.descendants(chromeRoots[$0]!, in: chrome) }
        let targetNodes = SyncRoot.allCases.flatMap { ChromePlanner.descendants(targetRoots[$0]!, in: target) }
        let safariRootNames = Dictionary(uniqueKeysWithValues: safariRoots.map { ($0.id, $1.title) })
        let chromeRootNames = Dictionary(uniqueKeysWithValues: chromeRoots.map { ($0.id, $1.title) })
        for nodes in [left, right, targetNodes] {
            guard Dictionary(grouping: nodes, by: \.parentID).values.allSatisfy({
                      $0.map(\.position).sorted() == Array($0.indices)
                  }) else {
                throw ApplyError.stopped(String(localized: "The synced bookmarks contain protected or unsupported items."), reason: .folderUnavailable)
            }
        }
        var targetIDs = Dictionary(uniqueKeysWithValues: targetRoots.map { ($1.id, $0.id) })
        for node in targetNodes { targetIDs[node.id] = UUID() }
        let targetChildren = Dictionary(grouping: targetNodes, by: \.parentID)

        func mapBrowser(_ nodes: [BookmarkNode], roots: [SyncRoot: BookmarkNode], source: BrowserSource) -> [UUID: UUID] {
            var ids = Dictionary(uniqueKeysWithValues: roots.map { ($1.id, $0.id) })
            var usedTargets: Set<UUID> = []
            if target.key.source == source {
                let targetByExternal = Dictionary(uniqueKeysWithValues: targetNodes.map { ($0.externalID, $0) })
                for node in nodes {
                    if let matched = targetByExternal[node.externalID], (matched.url == nil) == (node.url == nil) {
                        let mapped = targetIDs[matched.id]!
                        ids[node.id] = mapped
                        usedTargets.insert(mapped)
                    }
                }
            }
            let browserChildren = Dictionary(grouping: nodes, by: \.parentID)
            var visited: Set<UUID> = []
            func match(_ browserParent: UUID, _ targetParent: UUID) {
                guard visited.insert(browserParent).inserted else { return }
                let current = (browserChildren[browserParent] ?? []).filter { ids[$0.id] == nil }
                let wanted = (targetChildren[targetParent] ?? []).filter { !usedTargets.contains(targetIDs[$0.id]!) }
                for node in current {
                    let candidates = wanted.filter { !usedTargets.contains(targetIDs[$0.id]!) && $0.title == node.title && $0.url == node.url }
                    if candidates.count == 1, let matched = candidates.first,
                       current.filter({ ids[$0.id] == nil && $0.title == matched.title && $0.url == matched.url }).count == 1 {
                        let mapped = targetIDs[matched.id]!
                        ids[node.id] = mapped
                        usedTargets.insert(mapped)
                    }
                }
                let wantedByID = Dictionary(uniqueKeysWithValues: (targetChildren[targetParent] ?? []).map { (targetIDs[$0.id]!, $0) })
                for node in browserChildren[browserParent] ?? [] where node.url == nil {
                    if let mapped = ids[node.id], let matched = wantedByID[mapped], matched.url == nil {
                        match(node.id, matched.id)
                    }
                }
            }
            for root in SyncRoot.allCases { match(roots[root]!.id, targetRoots[root]!.id) }
            for node in nodes where ids[node.id] == nil { ids[node.id] = UUID() }
            return ids
        }

        let safariIDs = mapBrowser(left, roots: safariRoots, source: .safari)
        let chromeIDs = mapBrowser(right, roots: chromeRoots, source: .chrome)
        let fixed = Dictionary(uniqueKeysWithValues: SyncRoot.allCases.enumerated().map { index, root in
            (root.id, SyncValue(title: root.rawValue, url: nil, parent: scope.id, position: index))
        })
        let safariTree = project(left, ids: safariIDs).merging(fixed) { $1 }
        let chromeTree = project(right, ids: chromeIDs).merging(fixed) { $1 }
        let targetTree = project(targetNodes, ids: targetIDs).merging(fixed) { $1 }
        let lExternal = Dictionary(uniqueKeysWithValues: (left + safariRoots.values).map { (safariIDs[$0.id]!, $0.externalID) })
        let rExternal = Dictionary(uniqueKeysWithValues: (right + chromeRoots.values).map { (chromeIDs[$0.id]!, $0.externalID) })

        let matcher = SyncIgnoreMatcher(scope.ignore?.rules ?? [])
        let excluded = matchingSubtrees(matcher, in: [safariTree, chromeTree, targetTree])
        var desired = targetTree.filter { fixed[$0.key] != nil || !excluded.contains($0.key) }
        // Compact sibling positions after removing excluded items from the target tree.
        let desiredGroups = children(of: desired)
        for (_, members) in desiredGroups {
            for (index, id) in members.enumerated() where fixed[id] == nil {
                desired[id]!.position = index
            }
        }
        let ordered = preorder(desired, root: scope.id)
        var held: [ApplyHold] = []
        if ordered.count != desired.count {
            held.append(ApplyHold(.invalidHierarchy))
        }
        var safariEdits: [SyncEdit] = []
        var chromeEdits: [SyncEdit] = []
        if held.isEmpty {
            safariEdits = edits(from: safariTree, to: desired, order: ordered, exclude: excluded, root: scope.id, roots: safariRootNames)
            chromeEdits = edits(from: chromeTree, to: desired, order: ordered, exclude: excluded, root: scope.id, roots: chromeRootNames)
            for (tree, changes, browser) in [(safariTree, safariEdits, BrowserSource.safari), (chromeTree, chromeEdits, .chrome)] {
                let ancestors = ancestors(of: excluded, in: tree)
                for edit in changes where ancestors.contains(edit.item) && [.deleted, .moved, .updated].contains(edit.kind) {
                    held.append(ApplyHold(.excludedDescendant(browser, edit.path)))
                }
            }
            if !held.isEmpty { safariEdits = []; chromeEdits = [] }
        }
        let allIDs = Set(safariTree.keys).union(chromeTree.keys).union(desired.keys)
        let items = allIDs.map { id in
            SyncItem(id: id, safariID: lExternal[id], chromeID: rExternal[id],
                     value: desired[id] ?? safariTree[id] ?? chromeTree[id]!,
                     excluded: excluded.contains(id) ? true : nil)
        }
        let desiredItems = desired.map { id, value in
            SyncItem(id: id, safariID: lExternal[id], chromeID: rExternal[id], value: value)
        }
        let safariImpact = SyncImpact(affected: Set(safariEdits.map(\.item)).count,
                                      existing: safariTree.keys.count { fixed[$0] == nil && !excluded.contains($0) })
        let chromeImpact = SyncImpact(affected: Set(chromeEdits.map(\.item)).count,
                                      existing: chromeTree.keys.count { fixed[$0] == nil && !excluded.contains($0) })
        let preview = SyncPreview(conflicts: [], safariImpact: safariImpact, chromeImpact: chromeImpact,
                                  excluded: [], unmatched: [], syncedItems: [:], excludedByRule: [:])
        let batch = SyncBatch(initial: false, items: items, desired: desiredItems,
                              safariEdits: safariEdits, chromeEdits: chromeEdits, preview: preview)
        return ApplyPlan(id: UUID(), scope: scope, safari: safari, chrome: chrome, links: links,
                         held: held, requiresLargeApproval: safariImpact.requiresApproval || chromeImpact.requiresApproval, sync: batch)
    }

    private static func matchingSubtrees(_ matcher: SyncIgnoreMatcher, in trees: [[UUID: SyncValue]]) -> Set<UUID> {
        subtrees(of: trees.reduce(into: Set<UUID>()) { $0.formUnion(matcher.matches(in: $1)) }, in: trees)
    }

    /// `seeds` and their descendants in every tree.
    private static func subtrees(of seeds: Set<UUID>, in trees: [[UUID: SyncValue]]) -> Set<UUID> {
        guard !seeds.isEmpty else { return [] }
        let groups = trees.map(children(of:))
        var result = seeds
        var pending = Array(seeds)
        // A known counterpart may have different descendants after a manual move.
        while let id = pending.popLast() {
            for children in groups {
                for child in children[id, default: []] where result.insert(child).inserted { pending.append(child) }
            }
        }
        return result
    }

    private static func ancestors(of ids: Set<UUID>, in tree: [UUID: SyncValue]) -> Set<UUID> {
        var ancestors: Set<UUID> = []
        for id in ids {
            var parent = tree[id]?.parent
            while let id = parent, ancestors.insert(id).inserted { parent = tree[id]?.parent }
        }
        return ancestors
    }

    /// Titles from the browser's own root name down to `id`. `roots` maps the fixed root items to those names, which differ by browser and language.
    private static func path(_ id: UUID, tree: [UUID: SyncValue], roots: [UUID: String]) -> String {
        var parts: [String] = []
        var current: UUID? = id
        while let id = current {
            if let root = roots[id] { parts.append(root); break }
            guard let value = tree[id] else { break }
            parts.append(value.title)
            current = value.parent
        }
        return parts.reversed().joined(separator: " / ")
    }

    private static func item(_ id: UUID, in tree: [UUID: SyncValue]) -> SyncConflict.Item {
        let value = tree[id]!
        return SyncConflict.Item(id: id, title: value.title, url: value.url)
    }

    private static func resembles(_ first: BookmarkNode, _ second: BookmarkNode) -> Bool {
        (first.url == nil) == (second.url == nil) && (first.title == second.title || (first.url != nil && first.url == second.url))
    }

    private static func project(_ nodes: [BookmarkNode], ids: [UUID: UUID]) -> [UUID: SyncValue] {
        Dictionary(uniqueKeysWithValues: nodes.map { node in
            (ids[node.id]!, SyncValue(title: node.title, url: node.url, parent: ids[node.parentID!]!, position: node.position))
        })
    }

    private static func children(of tree: [UUID: SyncValue]) -> [UUID: [UUID]] {
        Dictionary(grouping: tree.keys, by: { tree[$0]!.parent }).mapValues { ids in
            ids.sorted { tree[$0]!.position < tree[$1]!.position }
        }
    }

    private static func order(_ members: [UUID], stable: [UUID], left: [UUID], right: [UUID]) -> [UUID]? {
        let fixed = Set(stable)
        var next: [UUID: Set<UUID>] = [:]
        var incoming = Dictionary(uniqueKeysWithValues: members.map { ($0, 0) })
        func edges(_ ids: [UUID], preservingStable: Bool) {
            for (a, b) in zip(ids, ids.dropFirst()) where !preservingStable || !fixed.contains(a) || !fixed.contains(b) {
                if next[a, default: []].insert(b).inserted { incoming[b]! += 1 }
            }
        }
        edges(stable, preservingStable: false)
        edges(left, preservingStable: true)
        edges(right, preservingStable: true)
        // Stable even when two independent insertions have equivalent anchors.
        let priority = (left + right + stable + members.sorted { $0.uuidString < $1.uuidString })
        var ordered: [UUID] = []
        while let id = priority.first(where: { incoming[$0] == 0 }) {
            incoming.removeValue(forKey: id)
            ordered.append(id)
            for child in next[id] ?? [] { incoming[child]! -= 1 }
        }
        return ordered.count == members.count ? ordered : nil
    }

    private static func preorder(_ tree: [UUID: SyncValue], root: UUID) -> [UUID] {
        let groups = children(of: tree)
        var pending = Array((groups[root] ?? []).reversed())
        var result: [UUID] = []
        while let id = pending.popLast() {
            result.append(id)
            pending.append(contentsOf: (groups[id] ?? []).reversed())
        }
        return result
    }

    private static func edits(from input: [UUID: SyncValue], to desired: [UUID: SyncValue], order: [UUID], exclude: Set<UUID>, root: UUID,
                              roots: [UUID: String]) -> [SyncEdit] {
        var current = input
        var siblings = children(of: input)
        var edits: [SyncEdit] = []
        func value(_ id: UUID) -> SyncValue? {
            guard var item = current[id] else { return nil }
            item.position = siblings[item.parent]!.firstIndex(of: id)!
            return item
        }
        func record(_ id: UUID, _ kind: ChangeKind, _ after: SyncValue?) {
            let before = value(id)
            let movePaths = kind == .moved ? SyncEdit.MovePaths(before: path(input[id]!.parent, tree: input, roots: roots),
                                                               after: path(after!.parent, tree: desired, roots: roots)) : nil
            let shown = after.map { ($0, desired) } ?? (before!, input)
            edits.append(SyncEdit(id: UUID(), item: id, kind: kind, before: before, after: after,
                                  path: path(shown.0.parent, tree: shown.1, roots: roots) + " / " + shown.0.title, movePaths: movePaths))
            if kind != .updated {
                if let before { siblings[before.parent]!.remove(at: before.position) }
                if let after { siblings[after.parent, default: []].insert(id, at: after.position) }
            }
            current[id] = after
        }
        for id in order {
            var target = desired[id]!
            if let before = value(id) {
                guard before.parent != target.parent else { continue }
                target = SyncValue(title: before.title, url: before.url, parent: target.parent, position: siblings[target.parent]?.count ?? 0)
                record(id, .moved, target)
            } else {
                target.position = siblings[target.parent]?.count ?? 0
                record(id, .added, target)
            }
        }
        for id in preorder(input, root: root).reversed() where desired[id] == nil && !exclude.contains(id) {
            record(id, .deleted, nil)
        }
        for id in order {
            let target = desired[id]!
            var before = value(id)!
            let siblings = siblings[target.parent]!
            // Merge positions count synced siblings, while browser operations use the full child list.
            let visibleIndices = siblings.indices.filter { !exclude.contains(siblings[$0]) }
            let position = visibleIndices[target.position]
            if before.position != position {
                before.position = position
                record(id, .reordered, before)
            }
            if before.title != target.title || before.url != target.url {
                record(id, .updated, SyncValue(title: target.title, url: target.url, parent: target.parent, position: before.position))
            }
        }
        return edits
    }
}
