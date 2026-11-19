import Foundation

private enum ReaderError: Error {
    case invalidPlist
    case invalidFolder
    case invalidBookmark
    case missingID
    case changedDuringRead
}

private struct Node: Encodable {
    let id: String
    let title: String
    let url: String?
    let children: [Node]?
}

private struct Summary: Encodable {
    var folders = 0
    var bookmarks = 0
    var maxDepth = 0
    var skippedProxies = 0
    var skippedReadingLists = 0
    var skippedUnknown = 0
}

private typealias PlistNode = [String: Any]

private func read(_ url: URL) throws -> Data {
    let manager = FileManager.default
    for _ in 0..<3 {
        let before = try manager.attributesOfItem(atPath: url.path)
        let data = try Data(contentsOf: url)
        let after = try manager.attributesOfItem(atPath: url.path)
        if before[.systemFileNumber] as? NSNumber == after[.systemFileNumber] as? NSNumber,
            before[.modificationDate] as? Date == after[.modificationDate] as? Date,
            before[.size] as? NSNumber == after[.size] as? NSNumber,
            after[.size] as? Int == data.count
        {
            return data
        }
    }
    throw ReaderError.changedDuringRead
}

private func parse(_ data: Data) throws -> (Node, Summary) {
    guard
        let root = try PropertyListSerialization.propertyList(from: data, format: nil) as? PlistNode,
        root["WebBookmarkFileVersion"] as? Int == 1,
        root["WebBookmarkType"] as? String == "WebBookmarkTypeList"
    else {
        throw ReaderError.invalidPlist
    }

    var summary = Summary()
    guard let tree = try parseNode(root, depth: 0, summary: &summary) else {
        throw ReaderError.invalidPlist
    }
    return (tree, summary)
}

private func parseNode(_ node: PlistNode, depth: Int, summary: inout Summary) throws -> Node? {
    switch node["WebBookmarkType"] as? String {
    case "WebBookmarkTypeProxy":
        summary.skippedProxies += 1
        return nil
    case "WebBookmarkTypeList":
        guard let title = node["Title"] as? String,
            node["Children"] == nil || node["Children"] is [PlistNode]
        else {
            throw ReaderError.invalidFolder
        }
        if depth == 1 && title == "com.apple.ReadingList" {
            summary.skippedReadingLists += 1
            return nil
        }
        guard let id = node["WebBookmarkUUID"] as? String, !id.isEmpty else {
            throw ReaderError.missingID
        }

        summary.folders += 1
        summary.maxDepth = max(summary.maxDepth, depth)
        let children = try (node["Children"] as? [PlistNode] ?? []).compactMap {
            try parseNode($0, depth: depth + 1, summary: &summary)
        }
        return Node(id: id, title: title, url: nil, children: children)
    case "WebBookmarkTypeLeaf":
        guard let id = node["WebBookmarkUUID"] as? String, !id.isEmpty else {
            throw ReaderError.missingID
        }
        guard let title = (node["URIDictionary"] as? PlistNode)?["title"] as? String,
            let url = node["URLString"] as? String
        else {
            throw ReaderError.invalidBookmark
        }

        summary.bookmarks += 1
        summary.maxDepth = max(summary.maxDepth, depth)
        return Node(id: id, title: title, url: url, children: nil)
    default:
        summary.skippedUnknown += 1
        return nil
    }
}

let args = Array(CommandLine.arguments.dropFirst())
guard args.count == 2, ["summary", "tree"].contains(args[0]) else {
    FileHandle.standardError.write(Data("usage: SafariReader summary|tree path-to-plist\n".utf8))
    exit(2)
}

do {
    let (tree, summary) = try parse(read(URL(fileURLWithPath: args[1])))
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    let output = try args[0] == "summary" ? encoder.encode(summary) : encoder.encode(tree)
    FileHandle.standardOutput.write(output + Data([0x0A]))
} catch let error as ReaderError {
    FileHandle.standardError.write(Data("SafariReader: \(error)\n".utf8))
    exit(1)
} catch {
    let failure = error as NSError
    let underlying = failure.userInfo[NSUnderlyingErrorKey] as? NSError
    let cause = underlying.map { " (\($0.domain) \($0.code))" } ?? ""
    FileHandle.standardError.write(Data("SafariReader: \(failure.domain) \(failure.code)\(cause)\n".utf8))
    exit(1)
}
