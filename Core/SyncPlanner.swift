import Foundation

struct SyncItem: Codable, Equatable, Sendable {
    let id: UUID
    var safariID: String?
    var chromeID: String?
    var value: SyncValue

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
    let id: UUID
    let item: UUID
    let kind: ChangeKind
    let before: SyncValue?
    let after: SyncValue?
    let path: String
}

struct SyncBatch: Codable, Sendable {
    let initial: Bool
    let preference: BrowserSource?
    let conflicts: [String]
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

    var deletes: Bool { (safariEdits + chromeEdits).contains { $0.kind == .deleted } }
}

enum SyncPlanner {
    static func plan(scope: ManagedScope, safari: BrowserSnapshot, chrome: BrowserSnapshot,
                     baseline: [SyncItem]?, links: [ApplyLink], preference: BrowserSource?) throws -> ApplyPlan {
        guard safari.key == scope.safariKey, chrome.key == scope.chromeKey else { throw AcquisitionError.invalidProfile }
        let safariRoot = try ChromePlanner.folder(scope.safariRoot, in: safari, writable: true)
        let chromeRoot = try ChromePlanner.folder(scope.chromeRoot, in: chrome, writable: true)
        let left = ChromePlanner.descendants(safariRoot, in: safari)
        let right = ChromePlanner.descendants(chromeRoot, in: chrome)
        for nodes in [left, right] {
            guard nodes.allSatisfy({ !$0.protectedRoot && $0.unmodifiable != true }),
                  Dictionary(grouping: nodes, by: \.parentID).values.allSatisfy({
                      $0.map(\.position).sorted() == Array($0.indices)
                  }) else {
                throw ApplyError.stopped("管理フォルダに保護項目または未対応の項目があります。")
            }
        }
        var items = baseline ?? []
        var safariIDs = [safariRoot.id: scope.id]
        var chromeIDs = [chromeRoot.id: scope.id]
        let allSafari = Dictionary(uniqueKeysWithValues: safari.nodes.map { ($0.externalID, $0) })
        let allChrome = Dictionary(uniqueKeysWithValues: chrome.nodes.map { ($0.externalID, $0) })
        let leftIDs = Set(left.map(\.externalID)), rightIDs = Set(right.map(\.externalID))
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
        for item in items {
            if let externalID = item.safariID, let node = allSafari[externalID] {
                guard leftIDs.contains(externalID) else { throw ApplyError.stopped("Safariで同期項目が管理フォルダの外へ移動しました。") }
                safariIDs[node.id] = item.id
            }
            if let externalID = item.chromeID, let node = allChrome[externalID] {
                guard rightIDs.contains(externalID) else { throw ApplyError.stopped("Chromeで同期項目が管理フォルダの外へ移動しました。") }
                chromeIDs[node.id] = item.id
            }
        }
        let safariChildren = Dictionary(grouping: left, by: \.parentID)
        let chromeChildren = Dictionary(grouping: right, by: \.parentID)
        var held: [String] = []
        var conflicts: [String] = []
        var matchedParents: Set<UUID> = []

        func match(_ leftParent: UUID, _ rightParent: UUID) {
            guard matchedParents.insert(leftParent).inserted else { return }
            let l = safariChildren[leftParent] ?? []
            let r = chromeChildren[rightParent] ?? []
            let unpairedLeft = l.filter { safariIDs[$0.id] == nil }
            let unpairedRight = r.filter { chromeIDs[$0.id] == nil }
            for source in unpairedLeft {
                let candidates = unpairedRight.filter { resembles(source, $0) }
                guard !candidates.isEmpty else { continue }
                if candidates.count == 1, let target = candidates.first,
                   unpairedLeft.filter({ resembles($0, target) }).count == 1,
                   source.title == target.title, source.url == target.url {
                    let id = UUID()
                    safariIDs[source.id] = id
                    chromeIDs[target.id] = id
                } else {
                    held.append("対応付けが曖昧です。両ブラウザで確認してください。\(safari.path(for: source))")
                }
            }
            let rightByID = Dictionary(uniqueKeysWithValues: r.compactMap { node in chromeIDs[node.id].map { ($0, node) } })
            for source in l where source.url == nil {
                let target = safariIDs[source.id].flatMap { rightByID[$0] }
                if let target, target.url == nil { match(source.id, target.id) }
            }
        }

        match(safariRoot.id, chromeRoot.id)
        let leftFolders = Dictionary(uniqueKeysWithValues: left.filter { $0.url == nil }.map { ($0.externalID, $0.id) })
        let rightFolders = Dictionary(uniqueKeysWithValues: right.filter { $0.url == nil }.map { ($0.externalID, $0.id) })
        // Previously paired folders can have different parents this time.
        for item in items {
            if let l = item.safariID.flatMap({ leftFolders[$0] }), let r = item.chromeID.flatMap({ rightFolders[$0] }) {
                match(l, r)
            }
        }
        for node in left where safariIDs[node.id] == nil { safariIDs[node.id] = UUID() }
        for node in right where chromeIDs[node.id] == nil { chromeIDs[node.id] = UUID() }
        let l = project(left, ids: safariIDs)
        let r = project(right, ids: chromeIDs)
        let base = Dictionary(uniqueKeysWithValues: (baseline ?? []).map { ($0.id, $0.value) })
        let known = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0) })
        let lExternal = Dictionary(uniqueKeysWithValues: left.map { (safariIDs[$0.id]!, $0.externalID) })
        let rExternal = Dictionary(uniqueKeysWithValues: right.map { (chromeIDs[$0.id]!, $0.externalID) })
        let ids = Set(l.keys).union(r.keys).union(base.keys).sorted { $0.uuidString < $1.uuidString }
        items = ids.map { id in
            SyncItem(id: id, safariID: lExternal[id] ?? known[id]?.safariID,
                     chromeID: rExternal[id] ?? known[id]?.chromeID, value: l[id] ?? r[id] ?? base[id]!)
        }

        var desired: [UUID: SyncValue] = [:]
        var folderChoices: [UUID: BrowserSource] = [:]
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

        func merge<T: Equatable>(_ before: T?, _ first: T, _ second: T, _ description: String) -> T {
            if first == second || second == before { return first }
            if first == before { return second }
            conflicts.append(description)
            return preference == .chrome ? second : first
        }

        for id in ids {
            let previous = base[id]
            switch (l[id], r[id]) {
            case let (first?, second?):
                guard (first.url == nil) == (second.url == nil) else {
                    held.append("項目の種類が一致しません。\(first.title)")
                    continue
                }
                desired[id] = SyncValue(
                    title: merge(previous?.title, first.title, second.title, "タイトルの競合  Safari「\(first.title)」 / Chrome「\(second.title)」"),
                    url: merge(previous.map(\.url), first.url, second.url, "URLの競合  \(first.title)  Safari \(first.url ?? "") / Chrome \(second.url ?? "")"),
                    parent: merge(previous?.parent, first.parent, second.parent,
                                  "移動先の競合  \(first.title)  Safari「\(l[first.parent]?.title ?? safariRoot.title)」 / Chrome「\(r[second.parent]?.title ?? chromeRoot.title)」"),
                    position: 0)
            case let (first?, nil):
                if previous == nil {
                    if known[id]?.chromeID != nil && baseline != nil {
                        held.append("確定前の対応先がChromeから消えました。\(first.title)")
                    }
                    desired[id] = first
                }
                else if edited(id, on: l, orders: lChildren) {
                    conflicts.append("Chromeで削除、Safariで変更  \(first.title)")
                    if preference != .chrome { desired[id] = first }
                    if first.url == nil { folderChoices[id] = preference ?? .safari }
                }
            case let (nil, second?):
                if previous == nil {
                    if known[id]?.safariID != nil && baseline != nil {
                        held.append("確定前の対応先がSafariから消えました。\(second.title)")
                    }
                    desired[id] = second
                }
                else if edited(id, on: r, orders: rChildren) {
                    conflicts.append("Safariで削除、Chromeで変更  \(second.title)")
                    if preference == .chrome { desired[id] = second }
                    if second.url == nil { folderChoices[id] = preference ?? .safari }
                }
            case (nil, nil): break
            }
        }

        for id in ids {
            for tree in [base, l, r] {
                var ancestor: UUID? = id
                while let parent = ancestor {
                    if let choice = folderChoices[parent] {
                        desired[id] = (choice == .safari ? l : r)[id]
                        break
                    }
                    ancestor = tree[parent]?.parent
                }
            }
        }
        let desiredChildren = Dictionary(grouping: desired.keys, by: { desired[$0]!.parent })
        for (parent, members) in desiredChildren {
            let wanted = Set(members)
            let leftOrder = (lChildren[parent] ?? []).filter(wanted.contains)
            let rightOrder = (rChildren[parent] ?? []).filter(wanted.contains)
            let shared = Set(leftOrder).intersection(rightOrder)
            let old = (baseChildren[parent] ?? []).filter(shared.contains)
            let stable = Set(old)
            let leftStable = leftOrder.filter(stable.contains), rightStable = rightOrder.filter(stable.contains)
            let label = desired[parent]?.title ?? safariRoot.title
            let stableOrder = merge(old, leftStable, rightStable, "並び順の競合  \(label)")
            var ordered = order(members, stable: stableOrder, left: leftOrder, right: rightOrder)
            if ordered == nil {
                conflicts.append("追加・移動項目の並び順の競合  \(label)")
                let preferred = preference == .chrome ? rightOrder : leftOrder
                let other = preference == .chrome ? leftOrder : rightOrder
                let present = Set(preferred)
                let backbone = preferred + stableOrder.filter { !present.contains($0) }
                ordered = order(members, stable: backbone, left: [], right: other)
                if ordered == nil { ordered = backbone + members.filter { !Set(backbone).contains($0) }.sorted { $0.uuidString < $1.uuidString } }
            }
            for (index, id) in ordered!.enumerated() { desired[id]!.position = index }
        }
        let ordered = preorder(desired, root: scope.id)
        if ordered.count != desired.count {
            held.append("選んだ変更を組み合わせると、存在しない親フォルダか循環する移動が発生します。両ブラウザで階層を確認してください。")
        }
        if (left + right).contains(where: { $0.title.hasPrefix("BookmarkBridge pending ") }) {
            held.append("未確定の作成項目があります。操作記録と一時タイトルを確認してください。")
        }
        let canPlan = held.isEmpty && (conflicts.isEmpty || preference != nil)
        let safariEdits = canPlan ? edits(from: l, to: desired, order: ordered, root: scope.id) : []
        let chromeEdits = canPlan ? edits(from: r, to: desired, order: ordered, root: scope.id) : []
        let batch = SyncBatch(initial: baseline == nil, preference: preference, conflicts: conflicts, items: items,
                              desired: items.compactMap { item in desired[item.id].map {
                                  SyncItem(id: item.id, safariID: lExternal[item.id], chromeID: rExternal[item.id], value: $0)
                              } }, safariEdits: safariEdits, chromeEdits: chromeEdits)
        func large(_ edits: [SyncEdit], _ count: Int) -> Bool {
            let affected = Set(edits.map(\.item)).count
            return affected >= 25 || (affected > 0 && affected * 10 >= count)
        }
        return ApplyPlan(id: UUID(), scope: scope, safari: safari, chrome: chrome, links: links, operations: [],
                         held: held, requiresLargeApproval: large(safariEdits, left.count) || large(chromeEdits, right.count), sync: batch)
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

    private static func edits(from input: [UUID: SyncValue], to desired: [UUID: SyncValue], order: [UUID], root: UUID) -> [SyncEdit] {
        var current = input
        var siblings = children(of: input)
        var edits: [SyncEdit] = []
        func value(_ id: UUID) -> SyncValue? {
            guard var item = current[id] else { return nil }
            item.position = siblings[item.parent]!.firstIndex(of: id)!
            return item
        }
        func path(_ item: SyncValue, tree: [UUID: SyncValue]) -> String {
            var parts = [item.title]
            var next = tree[item.parent]
            while let parent = next { parts.append(parent.title); next = tree[parent.parent] }
            return parts.reversed().joined(separator: " / ")
        }
        func record(_ id: UUID, _ kind: ChangeKind, _ after: SyncValue?) {
            let before = value(id)
            edits.append(SyncEdit(id: UUID(), item: id, kind: kind, before: before, after: after,
                                  path: after.map { path($0, tree: desired) } ?? path(before!, tree: input)))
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
        for id in preorder(input, root: root).reversed() where desired[id] == nil { record(id, .deleted, nil) }
        for id in order {
            let target = desired[id]!
            var before = value(id)!
            if before.position != target.position {
                before.position = target.position
                record(id, .reordered, before)
            }
            if before.title != target.title || before.url != target.url { record(id, .updated, target) }
        }
        return edits
    }
}
