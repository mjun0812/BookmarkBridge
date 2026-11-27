import CryptoKit
import Foundation

struct ChromeBookmark: Codable, Sendable {
    let id: String
    let title: String
    let url: String?
    let parentId: String?
    let index: Int?
    let folderType: String?
    var unmodifiable: String? = nil
    /// True for a node Chrome saves to the signed-in Google Account rather than only on this device.
    var syncing: Bool? = nil
    let children: [ChromeBookmark]?
}

struct MessageEnvelope: Codable {
    let protocolVersion: Int
    let requestId: UUID
    let type: Kind
    let profileKey: String
    let payload: Payload?
    var installationID: UUID? = nil
    var receipt: ApplyReceipt? = nil
    var executionProtocol: Int? = nil
    var attempt: ApplyAttempt? = nil

    enum Kind: String, Codable { case ping, snapshot, readError, applyPoll }
    struct Payload: Codable { let nodes: [ChromeBookmark] }

    func validate() throws {
        guard protocolVersion == 1,
              profileKey.range(of: "^[A-Za-z0-9_-]{1,64}$", options: .regularExpression) != nil,
              ![.snapshot, .applyPoll].contains(type) || payload != nil else { throw AcquisitionError.malformed }
    }
}

struct MessageResponse: Codable {
    let protocolVersion: Int
    let requestId: UUID
    let type: String
    let accepted: Bool
    let nodeCount: Int?
    let error: String?
    var command: ChromeCommand? = nil
    var syncPhase: SyncPhase? = nil
    // Unix milliseconds for JavaScript Date.
    var lastSyncedAt: Int64? = nil
}

enum SyncPhase: String, Codable, Sendable {
    case waitingForApproval, waitingForSafari, waitingForChrome, paused, safariUnavailable, acquisitionReview
    case applying, synced, upToDate, review, reloadExtension
}

enum BridgePaths {
    static var directory: URL {
        if let path = ProcessInfo.processInfo.environment["BOOKMARKBRIDGE_HOME"] { return URL(fileURLWithPath: path) }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/BookmarkBridge")
    }
    static var socket: String { directory.appendingPathComponent("bridge.sock").path }
    static var safariBookmarks: URL {
        if let path = ProcessInfo.processInfo.environment["BOOKMARKBRIDGE_SAFARI_BOOKMARKS"] { return URL(fileURLWithPath: path) }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Safari/Bookmarks.plist")
    }
    /// Separate storage keeps its settings apart too, so pausing or choosing a profile there leaves the person's own copy unchanged.
    static var defaults: UserDefaults {
        guard let home = ProcessInfo.processInfo.environment["BOOKMARKBRIDGE_HOME"] else { return .standard }
        // The name is never the app's own domain or the global one, the only names `UserDefaults(suiteName:)` refuses.
        return UserDefaults(suiteName: isolatedDefaultsSuite(for: home))!
    }
    /// One domain per storage path, named so that scripts can derive it with a SHA-256 of the same string.
    static func isolatedDefaultsSuite(for home: String) -> String {
        let digest = SHA256.hash(data: Data(home.utf8)).map { String(format: "%02x", $0) }.joined()
        return "com.mjun0812.BookmarkBridge.isolated." + digest.prefix(16)
    }
    static let origin = "chrome-extension://hgimejephbekmgjfehlmgafofnamihog/"
}

struct ApplyReceipt: Codable, Sendable {
    let operationID: UUID
    let phase: String
    let nodeID: String?
    let error: String?
    var actualURL: String? = nil
}

struct ApplyAttempt: Codable, Sendable {
    let operationID: UUID
    let phase: String
}

struct ChromeCommand: Codable, Sendable {
    let operationID: UUID
    let phase: String
    let installationID: UUID
    let rootIDs: [String]
    let parentID: String
    let nodeID: String?
    let title: String
    let url: String?
    let expectedTitle: String?
    let expectedURL: String?
    var index: Int? = nil
    var expectedParentID: String? = nil
    var expectedIndex: Int? = nil
}
