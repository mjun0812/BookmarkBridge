import Foundation

struct ChromeBookmark: Codable {
    let id: String
    let title: String
    let url: String?
    let parentId: String?
    let index: Int?
    let folderType: String?
    let children: [ChromeBookmark]?
}

struct MessageEnvelope: Codable {
    let protocolVersion: Int
    let requestId: UUID
    let type: Kind
    let profileKey: String
    let payload: Payload?

    enum Kind: String, Codable { case ping, snapshot, readError }
    struct Payload: Codable { let nodes: [ChromeBookmark] }

    func validate() throws {
        guard protocolVersion == 1,
              profileKey.range(of: "^[A-Za-z0-9_-]{1,64}$", options: .regularExpression) != nil,
              type != .snapshot || payload != nil else { throw AcquisitionError.malformed }
    }
}

struct MessageResponse: Codable {
    let protocolVersion: Int
    let requestId: UUID
    let type: String
    let accepted: Bool
    let nodeCount: Int?
    let error: String?
}

enum BridgePaths {
    static var directory: URL {
        if let path = ProcessInfo.processInfo.environment["BOOKMARKBRIDGE_HOME"] { return URL(fileURLWithPath: path) }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/BookmarkBridge")
    }
    static var socket: String { directory.appendingPathComponent("bridge.sock").path }
    static let origin = "chrome-extension://hgimejephbekmgjfehlmgafofnamihog/"
}
