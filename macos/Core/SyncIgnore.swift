import Foundation

enum SyncIgnoreRule: Codable, Hashable, Sendable {
    /// Folder titles below a root pair. An empty path stands for the root pair itself.
    case folder(SyncRoot, [String])
    case url(String)
    case literalURL(String)
    case domain(String)

    init(pattern: String) throws {
        let pattern = pattern.trimmingCharacters(in: .whitespacesAndNewlines)
        if pattern.contains(":"), !pattern.contains(where: \.isWhitespace),
           let url = URLComponents(string: pattern.replacingOccurrences(of: "*", with: "x")),
           url.scheme != nil, (!pattern.contains("://") || url.host?.isEmpty == false) {
            self = .url(pattern)
            return
        }
        let domain = pattern.lowercased()
        if domain.range(of: #"\A(?:\*\.)?[a-z0-9](?:[a-z0-9-]*[a-z0-9])?(?:\.[a-z0-9](?:[a-z0-9-]*[a-z0-9])?)*\z"#,
                        options: .regularExpression) != nil {
            self = .domain(domain)
            return
        }
        throw ApplyError.stopped(String(localized: "Enter a domain (such as *.example.com) or a URL with a scheme (such as https://example.com/private/*)."))
    }

    var label: String {
        switch self {
        case .folder(let root, let path):
            return ([root.label] + path.map { $0.isEmpty || $0.contains(" / ") ? String(reflecting: $0) : $0 }).joined(separator: " / ")
        case .url(let pattern), .literalURL(let pattern), .domain(let pattern): return pattern
        }
    }
}

struct SyncIgnoreSettings: Codable, Equatable, Sendable {
    let revision: UUID
    var rules: [SyncIgnoreRule]
    var removedRules: [SyncIgnoreRule]
    var needsApproval: Bool
}

struct SyncExcludedItem: Identifiable, Sendable {
    let browser: BrowserSource
    let node: BookmarkNode
    let path: String

    var id: String { "\(browser.rawValue):\(node.externalID)" }
}

struct SyncIgnoreMatcher {
    private var folders: [(root: SyncRoot, path: [String])] = []
    private var literalURLs: Set<String> = []
    private var urls: [NSRegularExpression] = []
    private var domains: [String] = []

    init(_ rules: [SyncIgnoreRule]) {
        for rule in rules {
            switch rule {
            case .folder(let root, let path):
                folders.append((root, path))
            case .literalURL(let url): literalURLs.insert(url)
            case .url(let pattern):
                let parts = pattern.components(separatedBy: "*").map(NSRegularExpression.escapedPattern(for:))
                urls.append(try! NSRegularExpression(pattern: "\\A" + parts.joined(separator: ".*") + "\\z"))
            case .domain(let domain): domains.append(domain)
            }
        }
    }

    /// IDs in `tree` matching a rule. Folder rules follow titles down from the root pair's item, so a tree without that item matches nothing.
    func matches(in tree: [UUID: SyncValue]) -> Set<UUID> {
        var result: Set<UUID> = []
        if !literalURLs.isEmpty || !urls.isEmpty || !domains.isEmpty {
            for (id, value) in tree where value.url.map(matches) == true { result.insert(id) }
        }
        if !folders.isEmpty {
            let children = Dictionary(grouping: tree.filter { $0.value.url == nil }, by: { $0.value.parent })
            for (root, path) in folders where tree[root.id] != nil {
                var parents = [root.id]
                for title in path {
                    parents = parents.flatMap { children[$0, default: []].filter { $0.value.title == title }.map(\.key) }
                }
                result.formUnion(parents)
            }
        }
        return result
    }

    private func matches(_ url: String) -> Bool {
        if literalURLs.contains(url) { return true }
        let range = NSRange(url.startIndex..<url.endIndex, in: url)
        if urls.contains(where: { $0.firstMatch(in: url, range: range) != nil }) { return true }
        guard !domains.isEmpty, var host = URLComponents(string: url)?.host?.lowercased() else { return false }
        if host.hasSuffix(".") { host.removeLast() }
        return domains.contains { domain in
            domain.hasPrefix("*.") ? host.hasSuffix(domain.dropFirst()) : host == domain
        }
    }
}
