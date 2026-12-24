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
    let payload: Payload?
    /// Each Chrome profile keeps its own extension installation, so this tells the profiles apart.
    let installationID: UUID
    /// The token from the pairing page's URL, sent only with `pair`.
    var pairingToken: UUID? = nil
    var receipt: ApplyReceipt? = nil
    var executionProtocol: Int? = nil
    var attempt: ApplyAttempt? = nil

    enum Kind: String, Codable { case ping, snapshot, readError, applyPoll, pair, listen }
    struct Payload: Codable { let nodes: [ChromeBookmark] }

    func validate() throws {
        guard protocolVersion == 1,
              ![.snapshot, .applyPoll].contains(type) || payload != nil,
              type != .pair || pairingToken != nil else { throw AcquisitionError.malformed }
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
    /// The message came from an extension installation in a Chrome profile the app does not sync with.
    case notSelected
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
    /// The bundle ID of the app that must not run while `target` is written, or nil when no app guards it. The person's own
    /// Safari file is always guarded by Safari. A stand-in app guards only the Safari file of separate storage, so a
    /// verification instance can start and quit the stand-in without the person's Safari stopping its writes.
    static func safariApp(guarding target: URL, environment: [String: String] = ProcessInfo.processInfo.environment,
                          home: URL = FileManager.default.homeDirectoryForCurrentUser) -> String? {
        let path = target.resolvingSymlinksInPath().path
        if path == home.appendingPathComponent("Library/Safari/Bookmarks.plist").resolvingSymlinksInPath().path { return "com.apple.Safari" }
        guard environment["BOOKMARKBRIDGE_HOME"] != nil, let app = environment["BOOKMARKBRIDGE_SAFARI_APP"],
              let file = environment["BOOKMARKBRIDGE_SAFARI_BOOKMARKS"],
              path == URL(fileURLWithPath: file).resolvingSymlinksInPath().path else { return nil }
        return app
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
    /// Fixed by the `key` in the extension's manifest, so it is the same in every Chrome profile.
    static let extensionID = "hgimejephbekmgjfehlmgafofnamihog"
    static let origin = "chrome-extension://\(extensionID)/"
    /// Separate storage gets a Chrome folder of its own, so a verification instance never reads the person's Chrome profiles.
    static var chromeUserData: URL {
        if let path = ProcessInfo.processInfo.environment["BOOKMARKBRIDGE_HOME"] {
            return URL(fileURLWithPath: path).appendingPathComponent("Chrome", isDirectory: true)
        }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Google/Chrome", isDirectory: true)
    }
    /// install.sh keeps the extension beside the app. Homebrew puts it under its prefix.
    static func chromeExtensionFolder(app: URL = Bundle.main.bundleURL,
                                      homebrewPrefixes: [URL] = [URL(fileURLWithPath: "/opt/homebrew"), URL(fileURLWithPath: "/usr/local")]) -> URL? {
        let folders = [app.deletingLastPathComponent().appendingPathComponent("ChromeExtension", isDirectory: true)]
            + homebrewPrefixes.map { $0.appendingPathComponent("share/bookmarkbridge/ChromeExtension", isDirectory: true) }
        return folders.first { FileManager.default.isReadableFile(atPath: $0.appendingPathComponent("manifest.json").path) }
    }

    static func pairingURL(token: UUID) -> URL { URL(string: origin + "pair.html?token=" + token.uuidString)! }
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
