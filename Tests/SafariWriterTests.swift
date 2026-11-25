import XCTest
@testable import BookmarkBridge

final class SafariWriterTests: XCTestCase {
    private typealias Plist = [String: Any]
    private var directory: URL!
    private var writer: SafariWriter!
    private let untouchedChange: Plist = ["Type": "FutureOperation", "BookmarkUUID": "unrelated", "Extension": Data([0x10])]

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        writer = SafariWriter(url: directory.appendingPathComponent("Bookmarks.plist"))
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: directory) }

    func testWritesTreeAndICloudRecordsInBothPlistFormats() throws {
        for format: PropertyListSerialization.PropertyListFormat in [.xml, .binary] {
            let original = try seed(syncedFixture(), format: format)
            let folder = UUID()
            let duplicate = UUID()
            let duplicateURL = "https://bookmarkbridge.example/guide?lang=en"
            let snapshot = try writer.read()
            let plan = try SafariWriter.plan([
                .update(id: "5", title: "変更 <&>", url: "https://writer.example/item?a=1&b=2#part"),
                .move(id: "5", parentID: "6", position: 1),
                .move(id: "5", parentID: "6", position: 0),
                .delete(id: "8"),
                .create(id: folder, parentID: "4", position: 1, title: "新規フォルダ", url: nil),
                .create(id: duplicate, parentID: folder.uuidString, position: 0, title: "複製", url: duplicateURL),
                .update(id: folder.uuidString, title: "改名", url: nil),
            ], in: ["4"], from: snapshot)
            XCTAssertEqual(try Data(contentsOf: writer.url), original)

            let backup = try XCTUnwrap(writer.apply(plan, backupIn: directory))
            XCTAssertEqual(try Data(contentsOf: backup), original)
            XCTAssertEqual(try mode(of: backup), 0o600)
            XCTAssertEqual(try mode(of: backup.deletingLastPathComponent()), 0o700)
            XCTAssertEqual(try mode(of: writer.url), 0o640)
            XCTAssertFalse(FileManager.default.fileExists(atPath: directory.appendingPathComponent("lock").path))

            let tree = try SafariReader.read(writer.url)
            XCTAssertEqual(tree.nodes, plan.tree.nodes)
            XCTAssertEqual(tree.nodes.filter { $0.parentID == "6" }.map(\.externalID), ["5", "7"])
            XCTAssertEqual(tree.nodes.filter { $0.parentID == "4" }.map(\.externalID), ["6", folder.uuidString])
            XCTAssertEqual(tree.nodes.filter { $0.url == duplicateURL }.map(\.externalID), ["7", duplicate.uuidString])
            XCTAssertFalse(tree.nodes.contains { $0.externalID == "8" })

            var outputFormat = PropertyListSerialization.PropertyListFormat.binary
            let root = try load(Data(contentsOf: writer.url), format: &outputFormat)
            let oldRoot = try fixture()
            XCTAssertEqual(outputFormat, format)
            XCTAssertEqual(root["FutureRoot"] as? Data, Data([0x01, 0x02]))
            let oldChildren = try XCTUnwrap(oldRoot["Children"] as? [Plist])
            let newChildren = try XCTUnwrap(root["Children"] as? [Plist])
            for index in [0, 2, 3, 4] {
                XCTAssertEqual(NSDictionary(dictionary: oldChildren[index]), NSDictionary(dictionary: newChildren[index]))
            }
            let changed = try XCTUnwrap(rawNode("5", in: root))
            XCTAssertEqual((changed["URIDictionary"] as? Plist)?["futureURIKey"] as? String, "preserve")
            XCTAssertEqual((changed["Sync"] as? Plist)?["ServerID"] as? String, "server-5")
            XCTAssertNil(rawNode(duplicate.uuidString, in: root)?["Sync"])
            XCTAssertEqual(rawNode(folder.uuidString, in: root)?["Title"] as? String, "改名")

            let sync = try XCTUnwrap(root["Sync"] as? Plist)
            XCTAssertEqual(sync["ServerData"] as? Data, Data([0x04]))
            let changes = try XCTUnwrap(sync["Changes"] as? [Plist])
            XCTAssertEqual(NSDictionary(dictionary: try XCTUnwrap(changes.first)), NSDictionary(dictionary: untouchedChange))
            let added = Array(changes.dropFirst())
            XCTAssertEqual(added.compactMap { $0["Type"] as? String }, ["Modify", "Modify", "Modify", "Delete", "Add", "Add"])
            XCTAssertEqual(added.compactMap { $0["BookmarkUUID"] as? String }, ["5", "5", "5", "8", folder.uuidString, duplicate.uuidString])
            XCTAssertEqual(added.compactMap { $0["BookmarkType"] as? String }, ["Leaf", "Leaf", "Leaf", "Leaf", "Folder", "Leaf"])
            XCTAssertEqual(added.compactMap { $0["Token"] as? String }, plan.changeTokens)
            XCTAssertEqual(Set(added.compactMap { ($0["Token"] as? String).flatMap(UUID.init(uuidString:)) }).count, added.count)
            XCTAssertEqual(added[0]["ChangedAttributes"] as? [String], ["Title", "URL"])
            XCTAssertEqual(added[0]["BookmarkServerID"] as? String, "server-5")
            XCTAssertEqual(added[1]["IsMove"] as? Bool, true)
            XCTAssertEqual(added[2]["IsMove"] as? Bool, true)
            XCTAssertEqual(added[3]["BookmarkServerID"] as? String, "server-8")
            XCTAssertEqual(added[3]["DeletedBookmarkSyncData"] as? Data, Data("sync-8".utf8))
            XCTAssertNil(added[4]["BookmarkServerID"])
        }
    }

    func testDeletesFolderWithSyncedAndPendingChildren() throws {
        _ = try seed(syncedFixture())
        let local = UUID()
        try apply([.create(id: local, parentID: "6", position: 1, title: "Pending", url: "https://writer.example/")])
        let plan = try apply([.delete(id: "6")])
        XCTAssertNil(plan.tree.nodes.first { $0.externalID == local.uuidString })
        let entries = try pendingChanges()
        XCTAssertEqual(entries.compactMap { $0["BookmarkUUID"] as? String }, ["unrelated", "7", "6"])
        XCTAssertEqual(entries.compactMap { $0["Type"] as? String }, ["FutureOperation", "Delete", "Delete"])
        XCTAssertEqual(entries.last?["BookmarkType"] as? String, "Folder")
    }

    func testMovesPendingSubtreeAfterNewParentsAddAndCancelsItOnDelete() throws {
        _ = try seed(syncedFixture())
        let previousFolder = UUID()
        let item = UUID()
        let destination = UUID()
        let plan = try apply([
            .create(id: previousFolder, parentID: "4", position: 0, title: "Initially pending", url: nil),
            .create(id: item, parentID: previousFolder.uuidString, position: 0, title: "Child", url: "https://writer.example/"),
            .create(id: destination, parentID: "4", position: 1, title: "Destination", url: nil),
            .move(id: previousFolder.uuidString, parentID: destination.uuidString, position: 0),
        ])
        XCTAssertEqual(plan.tree.nodes.first { $0.externalID == previousFolder.uuidString }?.parentID, destination.uuidString)
        XCTAssertEqual(try pendingChanges().compactMap { $0["BookmarkUUID"] as? String },
                       ["unrelated", destination.uuidString, previousFolder.uuidString, item.uuidString])
        _ = try apply([.delete(id: destination.uuidString)])
        XCTAssertEqual(try pendingChanges().compactMap { $0["BookmarkUUID"] as? String }, ["unrelated"])
    }

    func testLocalWritesAndNoOpsPreserveSyncStateWithoutCloudKit() throws {
        var root = try fixture()
        let existingSync: Plist = ["Future": Data([0x10]), "Changes": [untouchedChange]]
        root["Sync"] = existingSync
        _ = try seed(root)
        let plan = try apply([.update(id: "5", title: "Local", url: nil)])
        XCTAssertTrue(plan.changeTokens.isEmpty)
        let data = try Data(contentsOf: writer.url)
        let applied = try load(data)
        XCTAssertEqual(NSDictionary(dictionary: try XCTUnwrap(applied["Sync"] as? Plist)), NSDictionary(dictionary: existingSync))

        let before = try FileManager.default.contentsOfDirectory(atPath: directory.path)
        let noop = try apply([.update(id: "5", title: "Local", url: nil), .move(id: "5", parentID: "4", position: 0)])
        XCTAssertFalse(noop.hasChanges)
        XCTAssertEqual(try Data(contentsOf: writer.url), data)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path), before)
    }

    func testRefusesInvalidBatchWithoutWritingAnything() throws {
        let original = try seed(fixture())
        let snapshot = try writer.read()
        let valid = SafariWriteOperation.update(id: "5", title: "Must not be applied", url: nil)
        let bad: [SafariWriteOperation] = [
            .delete(id: "4"), .delete(id: "11"), .delete(id: "12"), .delete(id: "2"),
            .move(id: "6", parentID: "6", position: 0), .move(id: "5", parentID: "9", position: 0),
            .move(id: "5", parentID: "7", position: 0), .move(id: "5", parentID: "6", position: -1),
            .move(id: "5", parentID: "4", position: 3),
            .update(id: "6", title: nil, url: "https://writer.example/"),
            .create(id: UUID(), parentID: "4", position: 4, title: "Out of bounds", url: nil),
        ]
        for operation in bad {
            XCTAssertThrowsError(try SafariWriter.plan([valid, operation], in: ["4"], from: snapshot))
        }
        for scope in ["1", "5", "11", "10", "missing"] {
            XCTAssertThrowsError(try SafariWriter.plan([], in: [scope], from: snapshot))
        }
        XCTAssertEqual(try Data(contentsOf: writer.url), original)
    }

    func testRefusesMalformedChangeQueueAndMissingCloudMetadata() throws {
        var root = try fixture()
        root["Sync"] = ["CloudKitMigrationState": 1, "Changes": "unknown"]
        _ = try seed(root)
        XCTAssertThrowsError(try writer.read()) { XCTAssertEqual($0 as? SafariWriteError, .unsupportedSync) }
        root["Sync"] = ["CloudKitMigrationState": 1]
        let original = try seed(root)
        XCTAssertThrowsError(try apply([.update(id: "5", title: "Has no server ID or Add", url: nil)])) {
            XCTAssertEqual($0 as? SafariWriteError, .unsupportedSync)
        }
        XCTAssertEqual(try Data(contentsOf: writer.url), original)
    }

    func testPreservesUnknownNodesAndRefusesToDeleteTheirAncestor() throws {
        var root = try fixture()
        let unknownID = UUID()
        let unknown: Plist = ["WebBookmarkType": "FutureBookmarkType", "WebBookmarkUUID": unknownID.uuidString, "Data": Data([0xff])]
        var children = try XCTUnwrap(root["Children"] as? [Plist])
        var favorites = try XCTUnwrap(children[1]["Children"] as? [Plist])
        var scope = try XCTUnwrap(favorites[0]["Children"] as? [Plist])
        var subfolder = try XCTUnwrap(scope[1]["Children"] as? [Plist])
        subfolder.insert(unknown, at: 0)
        scope[1]["Children"] = subfolder
        favorites[0]["Children"] = scope
        children[1]["Children"] = favorites
        root["Children"] = children
        _ = try seed(root)
        XCTAssertThrowsError(try apply([.delete(id: "6")]))
        XCTAssertThrowsError(try apply([.create(id: unknownID, parentID: "4", position: 0, title: "Collision", url: nil)]))
        let plan = try apply([.move(id: "5", parentID: "6", position: 1)])
        XCTAssertEqual(plan.tree.nodes.first { $0.externalID == "5" }?.position, 1)
        let changed = try load(Data(contentsOf: writer.url))
        let unknownAfter = try XCTUnwrap(rawNode(unknownID.uuidString, in: changed))
        XCTAssertEqual(NSDictionary(dictionary: unknown), NSDictionary(dictionary: unknownAfter))
    }

    func testStaleSnapshotBusyLockAndBackupFailureLeaveOriginalInPlace() throws {
        let original = try seed(fixture())
        let plan = try SafariWriter.plan([.delete(id: "8")], in: ["4"], from: writer.read())
        let changed = try PropertyListSerialization.data(fromPropertyList: fixture(), format: .xml, options: 0)
        try changed.write(to: writer.url)
        XCTAssertThrowsError(try writer.apply(plan, backupIn: directory)) {
            XCTAssertEqual($0 as? SafariWriteError, .staleSnapshot)
        }
        XCTAssertEqual(try Data(contentsOf: writer.url), changed)
        try original.write(to: writer.url)

        let lock = directory.appendingPathComponent("lock")
        try FileManager.default.createDirectory(at: lock, withIntermediateDirectories: false)
        XCTAssertThrowsError(try writer.apply(plan, backupIn: directory)) {
            XCTAssertEqual($0 as? SafariWriteError, .busy)
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: lock.path))
        try FileManager.default.removeItem(at: lock)

        XCTAssertThrowsError(try writer.apply(plan, backupIn: directory.appendingPathComponent("missing")))
        XCTAssertEqual(try Data(contentsOf: writer.url), original)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path), ["Bookmarks.plist"])
        XCTAssertNotNil(try writer.apply(plan, backupIn: directory))
        XCTAssertThrowsError(try writer.apply(plan, backupIn: directory)) {
            XCTAssertEqual($0 as? SafariWriteError, .staleSnapshot)
        }
    }

    func testWriterCanCreateInEmptyFolderAndDeleteLastBookmark() throws {
        var root = try fixture()
        let children = try XCTUnwrap(root["Children"] as? [Plist])
        root["Children"] = [children[2]]
        let empty = try seed(root)
        XCTAssertThrowsError(try SafariReader.parse(empty))
        let id = UUID()
        _ = try apply([.create(id: id, parentID: "9", position: 0, title: "First", url: "https://writer.example/")], scopes: ["9"])
        _ = try apply([.delete(id: id.uuidString)], scopes: ["9"])
        XCTAssertEqual(try writer.read().tree.nodes.count, 2)
    }

    func testPlanAppliesOperationsUnderAnyOfSeveralScopes() throws {
        _ = try seed(fixture())
        let created = UUID()
        let plan = try apply([
            .update(id: "7", title: "Renamed in Subfolder", url: nil),
            .create(id: created, parentID: "9", position: 0, title: "Menu item", url: "https://menu.example/"),
        ], scopes: ["6", "9"])
        let tree = try SafariReader.read(writer.url)
        XCTAssertEqual(tree.nodes, plan.tree.nodes)
        XCTAssertEqual(tree.nodes.first { $0.externalID == "7" }?.title, "Renamed in Subfolder")
        XCTAssertEqual(tree.nodes.first { $0.externalID == created.uuidString }?.parentID, "9")
    }

    func testPlanMovesAnItemAcrossScopes() throws {
        _ = try seed(syncedFixture())
        let plan = try apply([.move(id: "7", parentID: "9", position: 0)], scopes: ["6", "9"])
        let tree = try SafariReader.read(writer.url)
        XCTAssertEqual(tree.nodes, plan.tree.nodes)
        XCTAssertEqual(tree.nodes.filter { $0.parentID == "9" }.map(\.externalID), ["7"])
        XCTAssertTrue(tree.nodes.filter { $0.parentID == "6" }.isEmpty)
        let added = try pendingChanges().dropFirst()
        XCTAssertEqual(added.compactMap { $0["Type"] as? String }, ["Modify"])
        XCTAssertEqual(added.first?["BookmarkUUID"] as? String, "7")
        XCTAssertEqual(added.first?["IsMove"] as? Bool, true)
    }

    func testPlanRefusesTargetsOutsideEveryScopeAndTheScopesThemselves() throws {
        let original = try seed(fixture())
        let snapshot = try writer.read()
        let scopes: Set<String> = ["6", "9"]
        let refused: [SafariWriteOperation] = [
            .update(id: "5", title: "Outside", url: nil), .delete(id: "8"),
            .create(id: UUID(), parentID: "4", position: 0, title: "Outside", url: nil),
            .move(id: "7", parentID: "4", position: 0), .move(id: "5", parentID: "9", position: 0),
            .update(id: "6", title: "Scope", url: nil), .move(id: "6", parentID: "9", position: 0),
            .delete(id: "6"), .delete(id: "9"),
        ]
        for operation in refused {
            XCTAssertThrowsError(try SafariWriter.plan([operation], in: scopes, from: snapshot)) {
                XCTAssertEqual($0 as? SafariWriteError, .outsideScope, "\(operation)")
            }
        }
        XCTAssertThrowsError(try SafariWriter.plan([.delete(id: "6")], in: ["4", "6"], from: snapshot)) {
            XCTAssertEqual($0 as? SafariWriteError, .outsideScope, "a scope nested in another scope is still a scope")
        }
        XCTAssertThrowsError(try SafariWriter.plan([], in: [], from: snapshot)) {
            XCTAssertEqual($0 as? SafariWriteError, .outsideScope)
        }
        XCTAssertEqual(try Data(contentsOf: writer.url), original)
    }

    func testPlanTreatsFavoritesAndBookmarksMenuAsScopes() throws {
        let original = try seed(fixture())
        let favorites = "3"
        let menu = "9"
        XCTAssertThrowsError(try SafariWriter.plan([.delete(id: "12")], in: [favorites, menu], from: writer.read())) {
            XCTAssertEqual($0 as? SafariWriteError, .outsideScope)
        }
        XCTAssertEqual(try Data(contentsOf: writer.url), original)

        let created = UUID()
        let plan = try apply([
            .create(id: created, parentID: favorites, position: 0, title: "Favorite", url: "https://favorite.example/"),
            .move(id: "5", parentID: menu, position: 0),
        ], scopes: [favorites, menu])
        let tree = try SafariReader.read(writer.url)
        XCTAssertEqual(tree.nodes, plan.tree.nodes)
        XCTAssertEqual(tree.nodes.filter { $0.parentID == favorites }.map(\.externalID), [created.uuidString, "4"])
        XCTAssertEqual(tree.nodes.filter { $0.parentID == menu }.map(\.externalID), ["5"])
        XCTAssertEqual(tree.nodes.filter { $0.parentID == "4" }.map(\.externalID), ["6", "8"])
    }

    @discardableResult
    private func apply(_ operations: [SafariWriteOperation], scopes: Set<String> = ["4"]) throws -> SafariWriter.Plan {
        let plan = try SafariWriter.plan(operations, in: scopes, from: writer.read())
        _ = try writer.apply(plan, backupIn: directory)
        return plan
    }

    private func fixture() throws -> Plist {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "safari-sample", withExtension: "plist"))
        return try load(Data(contentsOf: url))
    }

    private func syncedFixture() throws -> Plist {
        var root = try fixture()
        func addSync(_ node: Plist) -> Plist {
            guard let id = node["WebBookmarkUUID"] as? String, ["3", "4", "5", "6", "7", "8"].contains(id) else { return node }
            var node = node
            node["Sync"] = ["ServerID": "server-" + id, "Data": Data(("sync-" + id).utf8)]
            if let children = node["Children"] as? [Plist] { node["Children"] = children.map(addSync) }
            if id == "5", var uri = node["URIDictionary"] as? Plist {
                uri["futureURIKey"] = "preserve"
                node["URIDictionary"] = uri
            }
            return node
        }
        root["Children"] = try XCTUnwrap(root["Children"] as? [Plist]).map(addSync)
        root["Sync"] = ["CloudKitMigrationState": 1, "ServerData": Data([0x04]), "Changes": [untouchedChange]]
        root["FutureRoot"] = Data([0x01, 0x02])
        return root
    }

    private func seed(_ root: Plist, format: PropertyListSerialization.PropertyListFormat = .binary) throws -> Data {
        let data = try PropertyListSerialization.data(fromPropertyList: root, format: format, options: 0)
        try data.write(to: writer.url)
        try FileManager.default.setAttributes([.posixPermissions: 0o640], ofItemAtPath: writer.url.path)
        return data
    }

    private func load(_ data: Data) throws -> Plist {
        var format = PropertyListSerialization.PropertyListFormat.binary
        return try load(data, format: &format)
    }

    private func load(_ data: Data, format: inout PropertyListSerialization.PropertyListFormat) throws -> Plist {
        try XCTUnwrap(PropertyListSerialization.propertyList(from: data, format: &format) as? Plist)
    }

    private func rawNode(_ id: String, in root: Plist) -> Plist? {
        if root["WebBookmarkUUID"] as? String == id { return root }
        return (root["Children"] as? [Plist])?.lazy.compactMap { self.rawNode(id, in: $0) }.first
    }

    private func pendingChanges() throws -> [Plist] {
        let root = try load(Data(contentsOf: writer.url))
        let sync = try XCTUnwrap(root["Sync"] as? Plist)
        return try XCTUnwrap(sync["Changes"] as? [Plist])
    }

    private func mode(of url: URL) throws -> Int {
        try XCTUnwrap(FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int)
    }
}
