import XCTest
import Combine
import GRDB
@testable import BookmarkBridge

final class BookmarkTests: XCTestCase {
    private var directory: URL!
    private var fakeChrome: FakeChrome!
    private var pageSubscription: AnyCancellable?
    private var requestedPage: WindowPage?
    private let key = SourceKey(source: .chrome, profile: "profile-a")

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        fakeChrome = try FakeChrome(in: directory)
    }
    override func tearDownWithError() throws { try FileManager.default.removeItem(at: directory) }

    private func fixture(_ name: String, _ ext: String) throws -> Data {
        try Data(contentsOf: XCTUnwrap(Bundle(for: Self.self).url(forResource: name, withExtension: ext)))
    }
    private func store() throws -> SnapshotStore { try SnapshotStore(url: directory.appendingPathComponent("observations.sqlite")) }
    private func tree() throws -> ParsedTree { try ChromeReader.parse(fixture("chrome-get-tree", "json")) }

    func testOrderDiffAlignsCommonItemsAndMarksMovedOnes() {
        let (a, b, c, d, e) = (orderItem("A"), orderItem("B"), orderItem("C"), orderItem("D"), orderItem("E"))
        let diff = OrderDiff(safari: [a, b, c, d, e], chrome: [a, c, d, b, e], collapsing: false)
        XCTAssertEqual(diff.rows, [
            .same(safari: 0, a, chrome: 0, a),
            .moved(.safari, position: 1, b),
            .same(safari: 2, c, chrome: 1, c),
            .same(safari: 3, d, chrome: 2, d),
            .moved(.chrome, position: 3, b),
            .same(safari: 4, e, chrome: 4, e),
        ])
        XCTAssertEqual(diff.differences, 1)
    }

    func testOrderDiffMarksItemsOnOneSide() {
        let (a, b, c, d) = (orderItem("A"), orderItem("B"), orderItem("C"), orderItem("D"))
        // Items are told apart by their sync IDs, so the same title on both sides is still two different items.
        let safariOnly = orderItem("Same title"), chromeOnly = orderItem("Same title")
        let diff = OrderDiff(safari: [a, safariOnly, b, c, d], chrome: [a, c, d, b, chromeOnly], collapsing: false)
        XCTAssertEqual(diff.rows, [
            .same(safari: 0, a, chrome: 0, a),
            .only(.safari, position: 1, safariOnly),
            .moved(.safari, position: 2, b),
            .same(safari: 3, c, chrome: 1, c),
            .same(safari: 4, d, chrome: 2, d),
            .moved(.chrome, position: 3, b),
            .only(.chrome, position: 4, chromeOnly),
        ])
        XCTAssertEqual(diff.differences, 3)
    }

    func testOrderDiffCollapsesLongCommonRuns() {
        let items = (0..<6).map { orderItem("Item \($0)") }
        let added = orderItem("Added")
        let safari = Array(items[0..<3]) + [added] + Array(items[3...])
        let collapsed = OrderDiff(safari: safari, chrome: items, collapsing: true)
        XCTAssertEqual(collapsed.rows, [
            .sameRun(count: 3),
            .only(.safari, position: 3, added),
            .sameRun(count: 3),
        ])
        XCTAssertEqual(collapsed.differences, 1)
        let short = OrderDiff(safari: Array(safari.dropFirst()), chrome: Array(items.dropFirst()), collapsing: true)
        XCTAssertEqual(short.rows, [
            .same(safari: 0, items[1], chrome: 0, items[1]),
            .same(safari: 1, items[2], chrome: 1, items[2]),
            .only(.safari, position: 2, added),
            .sameRun(count: 3),
        ])
        let full = OrderDiff(safari: safari, chrome: items, collapsing: false)
        XCTAssertEqual(full.rows, [
            .same(safari: 0, items[0], chrome: 0, items[0]),
            .same(safari: 1, items[1], chrome: 1, items[1]),
            .same(safari: 2, items[2], chrome: 2, items[2]),
            .only(.safari, position: 3, added),
            .same(safari: 4, items[3], chrome: 3, items[3]),
            .same(safari: 5, items[4], chrome: 4, items[4]),
            .same(safari: 6, items[5], chrome: 5, items[5]),
        ])
    }

    func testOrderDiffShowsEachSidesOwnItem() {
        let (a, b, c) = (orderItem("A"), orderItem("B"), orderItem("C"))
        let chromeA = SyncConflict.Item(id: a.id, title: "A renamed in Chrome", url: "https://a-in-chrome.test")
        let chromeB = SyncConflict.Item(id: b.id, title: "B renamed in Chrome", url: "https://b-in-chrome.test")
        let diff = OrderDiff(safari: [a, b, c], chrome: [chromeA, c, chromeB], collapsing: false)
        XCTAssertEqual(diff.rows, [
            .same(safari: 0, a, chrome: 0, chromeA),
            .moved(.safari, position: 1, b),
            .same(safari: 2, c, chrome: 1, c),
            .moved(.chrome, position: 2, chromeB),
        ])
    }

    private func orderItem(_ title: String) -> SyncConflict.Item {
        SyncConflict.Item(id: UUID(), title: title, url: "https://\(title.lowercased().replacingOccurrences(of: " ", with: "-")).test")
    }

    func testParsersPreserveHierarchyOrderAndDuplicateURLs() throws {
        let chrome = try tree().nodes
        XCTAssertEqual(chrome.map(\.externalID), ["0", "1", "5", "6", "7", "8", "9", "2"])
        XCTAssertEqual(chrome.first { $0.externalID == "8" }?.parentID, "7")
        XCTAssertEqual(chrome.filter { $0.url == "https://bookmarkbridge.example/guide?lang=en" }.count, 2)
        let xml = try fixture("safari-sample", "plist")
        let safari = try SafariReader.parse(xml)
        let plist = try PropertyListSerialization.propertyList(from: xml, format: nil)
        let binary = try PropertyListSerialization.data(fromPropertyList: plist, format: .binary, options: 0)
        XCTAssertEqual(safari.nodes, try SafariReader.parse(binary).nodes)
        XCTAssertEqual(safari.nodes.map(\.externalID), ["1", "3", "4", "5", "6", "7", "8", "9", "12"])
        XCTAssertTrue(safari.warnings.isEmpty)
        XCTAssertEqual(safari.nodes.filter { $0.url != nil }.count, 4)
        XCTAssertEqual(safari.nodes.filter { $0.parentID == "4" }.map(\.externalID), ["5", "6", "8"])
        XCTAssertEqual(safari.nodes.filter { $0.url == "https://bookmarkbridge.example/guide?lang=en" }.map(\.externalID), ["5", "7"])
        XCTAssertEqual(safari.nodes.first { $0.externalID == "7" }?.parentID, "6")
    }

    func testSafariParserSkipsUnknownItemsWithAWarning() throws {
        let safari = try SafariReader.parse(safariSample(menu: [["WebBookmarkType": "UnknownBookmarkType"]]))
        XCTAssertEqual(safari.warnings.count, 1)
        XCTAssertEqual(safari.nodes, try SafariReader.parse(fixture("safari-sample", "plist")).nodes)
    }

    func testObservedChangesIncludeEditAndMoveAndReorderAndDeletion() throws {
        let store = try store()
        let initial = try store.accept(tree(), for: key)
        XCTAssertTrue(initial.changes.isEmpty)
        let changed = ParsedTree(nodes: try tree().nodes.compactMap { node in
            if node.externalID == "9" { return nil }
            if node.externalID == "6" {
                return ExternalNode(externalID: "6", title: "Edited", url: "https://example.test/edited",
                                    parentID: "2", position: 0, protectedRoot: false)
            }
            if node.externalID == "7" {
                return ExternalNode(externalID: "7", title: node.title, url: nil, parentID: "5", position: 0, protectedRoot: false)
            }
            return node
        } + [ExternalNode(externalID: "10", title: "Added", url: "https://example.test/new", parentID: "5", position: 1, protectedRoot: false)], warnings: [])
        let refreshed = try store.accept(changed, for: key)
        XCTAssertEqual(refreshed.changes.filter { $0.after?.externalID == "6" }.map(\.kind), [.updated, .moved])
        XCTAssertTrue(refreshed.changes.contains { $0.kind == .reordered && $0.after?.externalID == "7" })
        XCTAssertTrue(refreshed.changes.contains { $0.kind == .deleted && $0.before?.externalID == "9" })
        XCTAssertTrue(refreshed.changes.contains { $0.kind == .added && $0.after?.externalID == "10" })
        XCTAssertEqual(try store.accept(changed, for: key).changes.map(\.kind), refreshed.changes.map(\.kind))
    }

    func testRestartKeepsComparisonAndSourceProfileIdentity() throws {
        let initial = try store().accept(tree(), for: key)
        var nodes = try tree().nodes
        nodes.append(ExternalNode(externalID: "new", title: "New", url: "https://new.test", parentID: "2", position: 0, protectedRoot: false))
        let latest = try store().accept(ParsedTree(nodes: nodes, warnings: []), for: key)
        let reopened = try XCTUnwrap(store().observation(for: key))
        XCTAssertEqual(reopened.current, latest.current)
        XCTAssertEqual(reopened.previous, initial.current)
        XCTAssertEqual(reopened.changes.map(\.kind), [.added])
        let otherProfile = try store().accept(tree(), for: SourceKey(source: .chrome, profile: "profile-b"))
        let safari = try store().accept(tree(), for: SourceKey(source: .safari, profile: "profile-a"))
        XCTAssertNotEqual(initial.current.nodes[0].id, otherProfile.current.nodes[0].id)
        XCTAssertNotEqual(initial.current.nodes[0].id, safari.current.nodes[0].id)
        let db = try DatabaseQueue(path: directory.appendingPathComponent("observations.sqlite").path)
        XCTAssertEqual(try db.read { try String.fetchOne($0, sql: "PRAGMA journal_mode") }, "wal")
    }

    func testSyncLogKeepsNewestEventsAcrossReopen() throws {
        let log = SyncEventLog(database: try store().database)
        for index in 1...(SyncEventLog.limit + 2) {
            log.record(.acquired(.chrome, count: index))
        }
        let entries = try SyncEventLog(database: store().database).entries()
        XCTAssertEqual(entries.count, SyncEventLog.limit)
        XCTAssertEqual(entries.first?.event, .acquired(.chrome, count: SyncEventLog.limit + 2))
        XCTAssertEqual(entries.last?.event, .acquired(.chrome, count: 3))
    }

    @MainActor
    func testSyncLogObserverReceivesNewEntriesWhileOpen() async throws {
        let log = SyncEventLog(database: try store().database)
        let loaded = expectation(description: "Initial timeline loaded")
        let updated = expectation(description: "Timeline received the new event")
        let observer = Task {
            var iterator = log.updates().makeAsyncIterator()
            let initial = try await iterator.next()
            XCTAssertEqual(initial?.count, 0)
            loaded.fulfill()
            let entries = try await iterator.next()
            XCTAssertEqual(entries?.map(\.event), [.acquired(.safari, count: 9)])
            updated.fulfill()
        }
        await fulfillment(of: [loaded], timeout: 2)
        log.record(.acquired(.safari, count: 9))
        await fulfillment(of: [updated], timeout: 2)
        observer.cancel()
        try await observer.value
    }

    func testMalformedEmptyAndIncompleteReadCannotReplaceTrustedObservation() throws {
        let store = try store()
        let trusted = try store.accept(tree(), for: key)
        for data in [Data(), Data("[]".utf8), Data("[{\"id\":\"0\",\"title\":\"\",\"children\":[]}]".utf8)] {
            XCTAssertThrowsError(try store.accept(ChromeReader.parse(data), for: key))
        }
        var malformed = try JSONSerialization.jsonObject(with: fixture("chrome-get-tree", "json")) as! [[String: Any]]
        malformed[0]["children"] = [["id": "1", "title": "Broken", "parentId": "0", "children": "missing"]]
        XCTAssertThrowsError(try ChromeReader.parse(JSONSerialization.data(withJSONObject: malformed)))
        let duplicate = ParsedTree(nodes: try tree().nodes, warnings: ["Unknown item"])
        XCTAssertThrowsError(try store.accept(duplicate, for: key)) { error in
            guard case AcquisitionError.incomplete = error else { return XCTFail("Unexpected error: \(error)") }
        }
        let missingOtherBookmarks = ParsedTree(nodes: try tree().nodes.filter { $0.externalID != "2" }, warnings: [])
        XCTAssertThrowsError(try store.accept(missingOtherBookmarks, for: key)) { error in
            XCTAssertTrue(error is AcquisitionDrop, "Unexpected error: \(error)")
        }
        XCTAssertEqual(try store.observation(for: key)?.current, trusted.current)
        let reduced = ParsedTree(nodes: try tree().nodes.filter { ["0", "1", "2", "6"].contains($0.externalID) }, warnings: [])
        XCTAssertThrowsError(try store.accept(reduced, for: key))
        XCTAssertEqual(try store.observation(for: key)?.current, trusted.current)
        XCTAssertTrue(try store.accept(tree(), for: key).changes.isEmpty)
        for data in [Data(), Data("not a plist".utf8)] { XCTAssertThrowsError(try SafariReader.parse(data)) }
        XCTAssertThrowsError(try SafariReader.read(directory.appendingPathComponent("missing.plist")))
    }

    func testRemovedChromeTopLevelFolderAsksForConfirmationInsteadOfFailingForever() throws {
        let local = [link("local-news", "News", "https://news.test", in: "1")]
        for accountItems in [[], [link("account-docs", "Docs", "https://docs.test", in: "account-bar")]] {
            let key = SourceKey(source: .chrome, profile: "account-items-\(accountItems.count)")
            let store = try store()
            let trusted = try store.accept(chromeTree(local + accountItems, roots: ["1": .bar, "account-bar": .bar, "2": .menu]), for: key)
            let withoutAccountBar = chromeTree(local)
            let drop: AcquisitionDrop
            do {
                _ = try store.accept(withoutAccountBar, for: key)
                return XCTFail("A removed top-level folder must wait for confirmation")
            } catch let candidate as AcquisitionDrop { drop = candidate }
            XCTAssertEqual(drop.removedIDs, Set(["account-bar"] + accountItems.map(\.externalID)))
            XCTAssertEqual(try store.observation(for: key)?.current, trusted.current)

            let confirmed = try store.confirmDrop(drop)
            XCTAssertEqual(confirmed.previous, trusted.current)
            XCTAssertEqual(confirmed.current.externalNodes, withoutAccountBar.nodes)
            let backup = directory.appendingPathComponent("Acquisition Backups/Chrome-\(drop.id.uuidString).html")
            XCTAssertTrue(FileManager.default.fileExists(atPath: backup.path))
            XCTAssertEqual(try store.accept(withoutAccountBar, for: key).current.nodes, confirmed.current.nodes)
        }
    }

    func testRemovedChromeTopLevelFolderNeedsConfirmationEvenForAConfirmedChange() throws {
        let store = try store()
        let local = [link("local-news", "News", "https://news.test", in: "1")]
        let trusted = try store.accept(chromeTree(local, roots: ["1": .bar, "account-bar": .bar, "2": .menu]), for: key)
        XCTAssertThrowsError(try store.accept(chromeTree(local), for: key, confirmedChange: true)) { error in
            XCTAssertEqual((error as? AcquisitionDrop)?.removedIDs, ["account-bar"], "Unexpected error: \(error)")
        }
        XCTAssertEqual(try store.observation(for: key)?.current, trusted.current)
    }

    func testAcquisitionDropNamesTheRemovedChromeTopLevelFolders() throws {
        let store = try store()
        let local = [link("local-news", "News", "https://news.test", in: "1")]
        _ = try store.accept(chromeTree(local + [
            link("account-docs", "Docs", "https://docs.test", in: "account-bar"),
            ExternalNode(externalID: "3", title: "Mobile bookmarks", url: nil, parentID: "0", position: 3, protectedRoot: true),
        ], roots: ["1": .bar, "account-bar": .bar, "2": .menu]), for: key)
        XCTAssertThrowsError(try store.accept(chromeTree(local), for: key)) { error in
            XCTAssertEqual((error as? AcquisitionDrop)?.removedTopLevelFolders, ["Bookmarks bar", "Mobile bookmarks"],
                           "Unexpected error: \(error)")
        }

        let bulkKey = SourceKey(source: .chrome, profile: "bulk")
        _ = try store.accept(chromeTree((0..<5).map { link("link-\($0)", "Link \($0)", "https://link\($0).test", in: "1", at: $0) }),
                             for: bulkKey)
        XCTAssertThrowsError(try store.accept(chromeTree([]), for: bulkKey)) { error in
            guard let drop = error as? AcquisitionDrop else { return XCTFail("Unexpected error: \(error)") }
            XCTAssertEqual(drop.removedIDs.count, 5)
            XCTAssertEqual(drop.removedTopLevelFolders, [])
        }
    }

    func testSafariRootWithANewIDIsAcceptedAsTheSameRoot() throws {
        let store = try store()
        let safariKey = SourceKey(source: .safari, profile: "default")
        let safari = safariTree([link("s-news", "News", "https://news.test", in: "safari-bar")])
        let trusted = try store.accept(safari, for: safariKey)

        let reassigned = renamingRoot(of: safari, to: "safari-root-2")
        for _ in 1...2 {
            let accepted = try store.accept(reassigned, for: safariKey)
            XCTAssertEqual(accepted.current.externalNodes, reassigned.nodes)
            XCTAssertEqual(accepted.current.nodes.map(\.id), trusted.current.nodes.map(\.id))
            XCTAssertEqual(accepted.current.nodes.map(\.parentID), trusted.current.nodes.map(\.parentID))
            XCTAssertTrue(accepted.changes.isEmpty)
        }
        XCTAssertEqual(try store.observation(for: safariKey)?.current.nodes.first { $0.parentID == nil }?.externalID, "safari-root-2")
    }

    func testChromeTreeRootWithANewIDIsAcceptedAsTheSameRoot() throws {
        let store = try store()
        let chrome = chromeTree([link("c-news", "News", "https://news.test", in: "1")])
        let trusted = try store.accept(chrome, for: key)

        let reassigned = renamingRoot(of: chrome, to: "new-root")
        for _ in 1...2 {
            let accepted = try store.accept(reassigned, for: key)
            XCTAssertEqual(accepted.current.externalNodes, reassigned.nodes)
            XCTAssertEqual(accepted.current.nodes.map(\.id), trusted.current.nodes.map(\.id))
            XCTAssertEqual(accepted.current.nodes.map(\.parentID), trusted.current.nodes.map(\.parentID))
            XCTAssertTrue(accepted.changes.isEmpty)
        }
    }

    func testRemovedSafariRootFolderStaysIncomplete() throws {
        let store = try store()
        let safariKey = SourceKey(source: .safari, profile: "default")
        let safari = safariTree([link("s-news", "News", "https://news.test", in: "safari-bar")])
        let trusted = try store.accept(safari, for: safariKey)
        let withoutMenu = ParsedTree(nodes: safari.nodes.filter { $0.externalID != "safari-menu" }, warnings: [],
                                     syncRoots: ["safari-bar": .bar])
        for tree in [withoutMenu, renamingRoot(of: withoutMenu, to: "safari-root-2")] {
            XCTAssertThrowsError(try store.accept(tree, for: safariKey)) { error in
                guard case AcquisitionError.incomplete = error else { return XCTFail("Unexpected error: \(error)") }
            }
            XCTAssertEqual(try store.observation(for: safariKey)?.current, trusted.current)
        }
    }

    func testRootWithANewIDStillAsksToConfirmALargeDrop() throws {
        let store = try store()
        let links = (0..<30).map { link("link-\($0)", "Link \($0)", "https://link\($0).test", in: "1", at: $0) }
        let trusted = try store.accept(chromeTree(links), for: key)
        let reduced = renamingRoot(of: chromeTree(Array(links.prefix(4))), to: "new-root")
        let drop: AcquisitionDrop
        do {
            _ = try store.accept(reduced, for: key)
            return XCTFail("A large drop must wait for confirmation even when the root has a new ID")
        } catch let candidate as AcquisitionDrop { drop = candidate }
        XCTAssertEqual(drop.removedIDs, Set(links.dropFirst(4).map(\.externalID)))
        XCTAssertEqual(try store.observation(for: key)?.current, trusted.current)

        let confirmed = try store.confirmDrop(drop)
        XCTAssertEqual(confirmed.current.externalNodes, reduced.nodes)
        XCTAssertEqual(try nodeID("new-root", in: confirmed.current), try nodeID("0", in: trusted.current))
        XCTAssertEqual(confirmed.changes.filter { $0.kind == .deleted }.count, 26)
        XCTAssertEqual(confirmed.changes.count, 26)
    }

    func testSafariAdapterReadsWithoutChangingInputAndReportsPermissionDenial() throws {
        let path = directory.appendingPathComponent("input.plist")
        let data = try fixture("safari-sample", "plist")
        try data.write(to: path)
        XCTAssertEqual(try SafariReader.read(path).nodes.filter { $0.url != nil }.count, 4)
        XCTAssertEqual(try Data(contentsOf: path), data)
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: path.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: path.path) }
        XCTAssertThrowsError(try SafariReader.read(path)) { error in
            guard case AcquisitionError.permissionDenied = error else { return XCTFail("Permission denial must have an actionable state") }
        }
    }

    func testSavedAndFailedStatesNeverExposeActionableChanges() throws {
        var state = SourceViewState()
        state.observation = try store().accept(tree(), for: key)
        for phase in [SourceViewState.Phase.waiting, .saved, .loading, .failed] {
            state.phase = phase
            XCTAssertFalse(state.canPreview)
        }
        state.phase = .fresh
        XCTAssertTrue(state.canPreview)
    }
    @MainActor
    func testFramedNativeHostToAppRoundtripAndFailedRefresh() async throws {
        let model = PreviewModel(directory: directory, defaults: try isolatedDefaults(), chrome: fakeChrome)
        let server = try IPCServer(path: directory.appendingPathComponent("bridge.sock").path)
        server.run { data, connection in await model.serve(data, on: connection) }
        defer { server.stop() }
        let installation = UUID()
        try await model.pair(installationID: installation, through: fakeChrome)
        let sample = try JSONSerialization.jsonObject(with: fixture("chrome-get-tree", "json"))
        func request(_ type: String, payload: Any? = nil, installationID: UUID = installation) throws -> Data {
            var body: [String: Any] = ["protocolVersion": 1, "requestId": UUID().uuidString,
                                       "type": type, "installationID": installationID.uuidString]
            body["payload"] = payload
            return try JSONSerialization.data(withJSONObject: body)
        }
        let ping = try await runNativeHost(request("ping"))
        XCTAssertEqual(ping.status, 0)
        XCTAssertEqual(try decodeFramed(ping.output).type, "pong")
        let accepted = try await runNativeHost(request("snapshot", payload: ["nodes": sample]))
        XCTAssertEqual(accepted.status, 0)
        XCTAssertTrue(try decodeFramed(accepted.output).accepted)
        XCTAssertEqual(model.chrome.observation?.current.nodes.count, 8)
        XCTAssertTrue(model.chrome.canPreview)
        let trusted = model.chrome.observation?.current
        let failed = try await runNativeHost(request("snapshot", payload: ["nodes": []]))
        XCTAssertFalse(try decodeFramed(failed.output).accepted)
        XCTAssertFalse(model.chrome.canPreview)
        XCTAssertEqual(model.chrome.observation?.current, trusted)
        let unselected = try await runNativeHost(request("snapshot", payload: ["nodes": sample], installationID: UUID()))
        let refused = try decodeFramed(unselected.output)
        XCTAssertFalse(refused.accepted)
        XCTAssertEqual(refused.syncPhase, .notSelected)
        XCTAssertEqual(model.chrome.observation?.current, trusted)
        let blocked = try await runNativeHost(request("ping"), origin: "chrome-extension://unauthorized/")
        XCTAssertNotEqual(blocked.status, 0)
        XCTAssertTrue(blocked.output.isEmpty)
    }

    @MainActor
    func testNativeHostRequiresAnInstallationAndAPairingToken() async throws {
        let model = PreviewModel(directory: directory, defaults: try isolatedDefaults(), chrome: fakeChrome)
        let server = try IPCServer(path: directory.appendingPathComponent("bridge.sock").path)
        server.run { data, connection in await model.serve(data, on: connection) }
        defer { server.stop() }
        let installation = UUID()
        try await model.pair(installationID: installation, through: fakeChrome)
        let nodes = try JSONSerialization.jsonObject(with: fixture("chrome-get-tree", "json"))
        func request(_ fields: [String: Any]) throws -> Data {
            try JSONSerialization.data(withJSONObject: ["protocolVersion": 1, "requestId": UUID().uuidString].merging(fields) { _, new in new })
        }
        let snapshot = try await runNativeHost(request(["type": "snapshot", "installationID": installation.uuidString, "payload": ["nodes": nodes]]))
        XCTAssertEqual(snapshot.status, 0)
        XCTAssertTrue(try decodeFramed(snapshot.output).accepted)
        let read = try XCTUnwrap(model.chrome.observation?.current)
        XCTAssertEqual(read.nodes.count, 8)

        var changed = try XCTUnwrap(nodes as? [[String: Any]])
        changed[0]["title"] = "Changed"
        let withoutInstallation = try await runNativeHost(request(["type": "snapshot", "payload": ["nodes": changed]]))
        XCTAssertNotEqual(withoutInstallation.status, 0)
        XCTAssertTrue(withoutInstallation.output.isEmpty)
        let pairingWithoutToken = try await runNativeHost(request(["type": "pair", "installationID": UUID().uuidString]))
        XCTAssertNotEqual(pairingWithoutToken.status, 0)
        XCTAssertTrue(pairingWithoutToken.output.isEmpty)
        XCTAssertEqual(model.chrome.observation?.current, read)
        XCTAssertTrue(model.chrome.canPreview)
        XCTAssertEqual(model.chromeConnection?.installationID, installation)
    }

    @MainActor
    func testListeningNativeHostRelaysChecksUntilChromeCloses() async throws {
        let model = PreviewModel(directory: directory, defaults: try isolatedDefaults(), chrome: fakeChrome)
        let server = try IPCServer(path: directory.appendingPathComponent("bridge.sock").path)
        server.run { data, connection in await model.serve(data, on: connection) }
        defer { server.stop() }
        let installation = UUID()
        try await model.pair(installationID: installation, through: fakeChrome)
        let listen = try listenMessage(from: installation)
        let host = try startNativeHost(listen.body)
        let accepted = try await nextResponse(from: host.output)
        XCTAssertEqual(accepted.type, "checkNow")
        XCTAssertTrue(accepted.accepted)
        XCTAssertEqual(accepted.requestId, listen.requestId)

        // Longer than the socket's five-second receive timeout.
        try await Task.sleep(for: .seconds(6))
        XCTAssertTrue(host.process.isRunning, "the host keeps listening while nothing arrives")
        model.requestChromeCheck()
        let asked = try await nextResponse(from: host.output)
        XCTAssertEqual(asked.type, "checkNow")
        XCTAssertTrue(asked.accepted)
        XCTAssertEqual(asked.requestId, listen.requestId)

        try host.input.fileHandleForWriting.close()
        let ended = await exits(host.process)
        XCTAssertTrue(ended, "the host ends once Chrome closes the connection")
        XCTAssertEqual(host.process.terminationStatus, 0)
    }

    @MainActor
    func testListeningNativeHostEndsWhenTheAppLetsGo() async throws {
        let model = PreviewModel(directory: directory, defaults: try isolatedDefaults(), chrome: fakeChrome)
        let server = try IPCServer(path: directory.appendingPathComponent("bridge.sock").path)
        server.run { data, connection in await model.serve(data, on: connection) }
        defer { server.stop() }
        try await model.pair(installationID: UUID(), through: fakeChrome)
        let replaced = try startNativeHost(listenMessage(from: XCTUnwrap(model.chromeConnection?.installationID)).body)
        let replacedAccepted = try await nextResponse(from: replaced.output)
        XCTAssertEqual(replacedAccepted.type, "checkNow")
        let reinstalled = UUID()
        try await model.pair(installationID: reinstalled, through: fakeChrome)
        XCTAssertEqual(model.chromeConnection?.installationID, reinstalled)
        let replacedEnded = await exits(replaced.process)
        XCTAssertTrue(replacedEnded, "pairing with another installation ends the old one's host")

        let stopped = try startNativeHost(listenMessage(from: reinstalled).body)
        let stoppedAccepted = try await nextResponse(from: stopped.output)
        XCTAssertEqual(stoppedAccepted.type, "checkNow")
        model.stop()
        let stoppedEnded = await exits(stopped.process)
        XCTAssertTrue(stoppedEnded, "stopping the model ends the host")

        let withoutApp = directory.appendingPathComponent("without-app", isDirectory: true)
        try FileManager.default.createDirectory(at: withoutApp, withIntermediateDirectories: true)
        let alone = try startNativeHost(listenMessage(from: reinstalled).body, home: withoutApp)
        let aloneEnded = await exits(alone.process)
        XCTAssertTrue(aloneEnded)
        XCTAssertNotEqual(alone.process.terminationStatus, 0)
        XCTAssertTrue(alone.output.fileHandleForReading.readDataToEndOfFile().isEmpty)
    }

    @MainActor
    func testUnselectedInstallationCannotListen() async throws {
        let model = PreviewModel(directory: directory, defaults: try isolatedDefaults(), chrome: fakeChrome)
        let server = try IPCServer(path: directory.appendingPathComponent("bridge.sock").path)
        server.run { data, connection in await model.serve(data, on: connection) }
        defer { server.stop() }
        let installation = UUID()
        try await sendChrome(chromeSample(), to: model, .snapshot, installationID: installation)
        let read = try XCTUnwrap(model.chrome.observation?.current)
        let events = try XCTUnwrap(model.syncEvents).entries().count

        let listen = try listenMessage(from: UUID())
        let host = try startNativeHost(listen.body)
        let refused = try await nextResponse(from: host.output)
        XCTAssertFalse(refused.accepted)
        XCTAssertEqual(refused.syncPhase, .notSelected)
        XCTAssertEqual(refused.requestId, listen.requestId)
        let ended = await exits(host.process)
        XCTAssertTrue(ended, "the app closes a connection it refuses")
        XCTAssertTrue(host.output.fileHandleForReading.readDataToEndOfFile().isEmpty, "the refusal is all the host sends")
        XCTAssertEqual(model.chromeConnection?.installationID, installation)
        XCTAssertEqual(model.chrome.observation?.current, read)
        XCTAssertTrue(model.chrome.canPreview)
        XCTAssertEqual(try XCTUnwrap(model.syncEvents).entries().count, events)
    }

    @MainActor
    func testAppAsksTheListeningExtensionToCheckWhenThereIsSomethingToSync() async throws {
        let (model, input, _) = try syncModel(safari: safariSample())
        let identity = UUID()
        await model.refreshSafari()
        try await sendChrome(chromeSample(), to: model, .snapshot, installationID: identity)
        await model.syncContentsSettled()
        let listener = try await listen(model, from: identity)
        defer { Darwin.close(listener.peer) }
        XCTAssertEqual(try nextCheck(listener.peer)?.type, "checkNow", "the app asks for a check as soon as it accepts the connection")

        XCTAssertEqual(model.attention, [.firstSync])
        await model.approveSync()
        XCTAssertEqual(model.applyHistory.first?.status, "prepared")
        let approved = try XCTUnwrap(nextCheck(listener.peer))
        XCTAssertEqual(approved.type, "checkNow")
        XCTAssertTrue(approved.accepted)
        XCTAssertEqual(approved.requestId, listener.requestId)

        await model.syncNow()
        XCTAssertEqual(try nextCheck(listener.peer)?.type, "checkNow")

        await model.refreshSafari()
        XCTAssertNil(try nextCheck(listener.peer), "a Safari read that found nothing new asks for nothing")
        try safariSample(menu: [safariLeaf("safari-only", "Safari only", "https://safari-only.test/")]).write(to: input)
        await model.refreshSafari()
        XCTAssertEqual(try nextCheck(listener.peer)?.type, "checkNow")
        XCTAssertNil(try nextCheck(listener.peer))
    }

    @MainActor
    func testResumingAndWakingAskTheListeningExtensionToCheck() async throws {
        let (model, _, _) = try syncModel(safari: safariSample())
        let identity = UUID()
        try await finishFirstSync(model, chrome: chromeSample(), installationID: identity)
        let listener = try await listen(model, from: identity)
        defer { Darwin.close(listener.peer) }
        XCTAssertEqual(try nextCheck(listener.peer)?.type, "checkNow")

        await model.setSyncOn(false)
        XCTAssertTrue(model.paused)
        XCTAssertNil(try nextCheck(listener.peer), "pausing writes to neither browser, so it asks for nothing")
        await model.checkContentsWhilePaused()
        XCTAssertEqual(try nextCheck(listener.peer)?.type, "checkNow")
        await model.setSyncOn(true)
        XCTAssertFalse(model.paused)
        XCTAssertEqual(try nextCheck(listener.peer)?.type, "checkNow")
        await model.wake()
        XCTAssertEqual(try nextCheck(listener.peer)?.type, "checkNow")
        XCTAssertNil(try nextCheck(listener.peer))
    }

    @MainActor
    func testSafariEditAsksTheListeningExtensionToCheck() async throws {
        for safariRunning in [false, true] {
            let storage = directory.appendingPathComponent(UUID().uuidString, isDirectory: true)
            try FileManager.default.createDirectory(at: storage, withIntermediateDirectories: true)
            let input = storage.appendingPathComponent("Bookmarks.plist")
            try safariSample().write(to: input)
            let model = PreviewModel(directory: storage, defaults: try isolatedDefaults(), safariURL: input, chrome: fakeChrome,
                                     isSafariRunning: { _ in safariRunning })
            let identity = UUID()
            await model.refreshSafari()
            try await sendChrome(chromeSample(), to: model, .snapshot, installationID: identity)
            await model.syncContentsSettled()
            let listener = try await listen(model, from: identity)
            defer { Darwin.close(listener.peer) }
            XCTAssertEqual(try nextCheck(listener.peer)?.type, "checkNow")

            await model.edit(.delete(id: "5"), in: .safari)
            XCTAssertNil(model.actionError)
            if safariRunning {
                XCTAssertNotNil(model.waitingSafariEdit)
                XCTAssertNil(try nextCheck(listener.peer), "an edit that waits for Safari changed nothing to check")
            } else {
                XCTAssertNil(model.waitingSafariEdit)
                XCTAssertEqual(try nextCheck(listener.peer)?.type, "checkNow")
                XCTAssertNil(try nextCheck(listener.peer))
            }
        }
    }

    @MainActor
    func testChromeEditAsksTheListeningExtensionToCheck() async throws {
        let (model, _, _) = try syncModel(safari: safariSample())
        let identity = UUID()
        await model.refreshSafari()
        try await sendChrome(chromeSample(), to: model, .snapshot, installationID: identity)
        await model.syncContentsSettled()
        let listener = try await listen(model, from: identity)
        defer { Darwin.close(listener.peer) }
        XCTAssertEqual(try nextCheck(listener.peer)?.type, "checkNow")

        await model.edit(.delete(id: "6"), in: .chrome)
        XCTAssertNotNil(model.chromeEdit)
        XCTAssertEqual(try nextCheck(listener.peer)?.type, "checkNow")
        XCTAssertNil(try nextCheck(listener.peer))
    }

    @MainActor
    func testWithoutAListeningExtensionSyncWaitsForTheNextCheck() async throws {
        for extensionClosedTheConnection in [false, true] {
            // Each case keeps its own storage, so the sync approved in the first does not carry into the second.
            let storage = directory.appendingPathComponent(UUID().uuidString, isDirectory: true)
            try FileManager.default.createDirectory(at: storage, withIntermediateDirectories: true)
            let input = storage.appendingPathComponent("Bookmarks.plist")
            try safariSample(menu: [safariLeaf("safari-only", "Safari only", "https://safari-only.test/")]).write(to: input)
            let model = PreviewModel(directory: storage, defaults: try isolatedDefaults(), safariURL: input, chrome: fakeChrome,
                                     isSafariRunning: { _ in false })
            let identity = UUID()
            let chrome = try chromeSample()
            await model.refreshSafari()
            try await sendChrome(chrome, to: model, .snapshot, installationID: identity)
            await model.syncContentsSettled()
            var appEnd: Int32?
            if extensionClosedTheConnection {
                let listener = try await listen(model, from: identity)
                appEnd = listener.appEnd
                XCTAssertEqual(try nextCheck(listener.peer)?.type, "checkNow")
                Darwin.close(listener.peer)
            }
            func failures() throws -> Int {
                try XCTUnwrap(model.syncEvents).entries().count { if case .error = $0.event { true } else { false } }
            }
            let failuresBefore = try failures()

            // Writing to the closed connection would raise SIGPIPE and end the test run if the app did not turn it off.
            await model.approveSync()
            XCTAssertNil(model.actionError)
            XCTAssertEqual(model.applyHistory.first?.status, "prepared")
            XCTAssertEqual(try failures(), failuresBefore)
            if let appEnd { XCTAssertEqual(fcntl(appEnd, F_GETFD), -1, "the app lets go of a connection it could not write to") }
            model.requestChromeCheck()

            let poll = try await sendChrome(chrome, to: model, installationID: identity)
            XCTAssertEqual(poll.command?.phase, "create", "the approved sync starts at the extension's next check")
        }
    }

    func testChromeProfilesListProfilesWithTheExtensionByName() throws {
        try fakeChrome.write([
            .init(directory: "Profile 2", name: "Work"),
            .init(directory: "Default", name: "Work", extensionIn: "Preferences"),
            .init(directory: "Profile 1", name: "Personal"),
            .init(directory: "Profile 3", name: "Alpha", extensionIn: nil),
            .init(directory: "Profile 4", name: "Beta", extensionRemoved: true),
        ])
        XCTAssertEqual(try ChromeProfileReader.profiles(in: fakeChrome.userData), [
            ChromeProfile(directory: "Profile 1", name: "Personal"),
            ChromeProfile(directory: "Default", name: "Work (Default)"),
            ChromeProfile(directory: "Profile 2", name: "Work (Profile 2)"),
        ])
    }

    @MainActor
    func testChromeProfilesExplainMissingOrUnreadableFiles() async throws {
        let model = PreviewModel(directory: directory, defaults: try isolatedDefaults(), chrome: fakeChrome)
        let localState = fakeChrome.userData.appendingPathComponent("Local State")
        let securePreferences = fakeChrome.userData.appendingPathComponent("Default/Secure Preferences")
        let cases: [(String, () throws -> Void, ChromeProfileError)] = [
            ("no Local State", { try FileManager.default.removeItem(at: localState) }, .notFound),
            ("broken Local State", { try Data("{\"profile\":".utf8).write(to: localState) }, .unreadable),
            ("no profile list", { try JSONSerialization.data(withJSONObject: ["profile": [String: Any]()]).write(to: localState) }, .unreadable),
            ("broken Secure Preferences", { try Data("{\"extensions\":".utf8).write(to: securePreferences) }, .unreadable),
        ]
        for (name, breakFiles, error) in cases {
            try fakeChrome.write([.init(directory: "Default", name: "Person 1")])
            try breakFiles()
            await model.refreshChromeProfiles()
            XCTAssertEqual(model.attention, [.chromeUnavailable(reason: error.localizedDescription)], name)
            XCTAssertTrue(model.needsAttention, name)
        }
        XCTAssertNotEqual(ChromeProfileError.notFound.localizedDescription, ChromeProfileError.unreadable.localizedDescription)
        XCTAssertTrue(fakeChrome.launches.isEmpty)
    }

    func testChromeExtensionFolderUsesTheInstalledCopyWithAManifest() throws {
        let app = directory.appendingPathComponent("BookmarkBridge/BookmarkBridge.app")
        let sibling = app.deletingLastPathComponent().appendingPathComponent("ChromeExtension", isDirectory: true)
        let prefixes = ["opt/homebrew", "usr/local"].map { directory.appendingPathComponent($0) }
        func detected() -> URL? { BridgePaths.chromeExtensionFolder(app: app, homebrewPrefixes: prefixes) }

        try FileManager.default.createDirectory(at: sibling, withIntermediateDirectories: true)
        XCTAssertNil(detected())
        for prefix in prefixes.reversed() {
            let folder = prefix.appendingPathComponent("share/bookmarkbridge/ChromeExtension", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data("{}".utf8).write(to: folder.appendingPathComponent("manifest.json"))
            XCTAssertEqual(detected(), folder)
        }
        try Data("{}".utf8).write(to: sibling.appendingPathComponent("manifest.json"))
        XCTAssertEqual(detected(), sibling)
    }

    @MainActor
    func testChromeProfilesWithoutTheExtensionAskToInstallIt() async throws {
        let model = PreviewModel(directory: directory, defaults: try isolatedDefaults(), chrome: fakeChrome)
        for profile in [FakeChrome.Profile(directory: "Default", name: "Person 1", extensionIn: nil),
                        FakeChrome.Profile(directory: "Default", name: "Person 1", extensionRemoved: true)] {
            try fakeChrome.write([profile])
            await model.refreshChromeProfiles()
            XCTAssertEqual(model.chromeProfiles, .listed([]), "\(profile)")
            XCTAssertEqual(model.attention, [.installExtension], "\(profile)")
            XCTAssertTrue(model.needsAttention, "\(profile)")
            XCTAssertTrue(fakeChrome.launches.isEmpty, "\(profile)")
        }
        // Once the extension is added, the next read pairs with it.
        try fakeChrome.write([.init(directory: "Default", name: "Person 1")])
        await model.refreshChromeProfiles()
        XCTAssertEqual(fakeChrome.launches.count, 1)
        XCTAssertTrue(model.attention.isEmpty)
    }

    @MainActor
    func testChromeExtensionGuideOpensWhenMissingAndDetectsInstall() async throws {
        try fakeChrome.write([.init(directory: "Default", name: "Person 1", extensionIn: nil)])
        let model = PreviewModel(directory: directory, defaults: try isolatedDefaults(), chrome: fakeChrome)
        await model.refreshChromeProfiles()
        XCTAssertTrue(model.canShowChromeExtensionGuide)
        XCTAssertFalse(model.hasChromeExtensionInstalled)
        XCTAssertFalse(model.showsChromeExtensionGuide)

        model.requestChromeExtensionGuide()
        XCTAssertTrue(model.showsChromeExtensionGuide)

        try fakeChrome.write([.init(directory: "Default", name: "Person 1")])
        await model.refreshChromeProfiles()
        XCTAssertTrue(model.hasChromeExtensionInstalled)
        XCTAssertFalse(model.canShowChromeExtensionGuide)

        model.showsChromeExtensionGuide = false
        model.requestChromeExtensionGuide()
        XCTAssertFalse(model.showsChromeExtensionGuide)
    }

    @MainActor
    func testConnectedChromeWithoutExtensionInAnyProfilePromptsInstall() async throws {
        let (model, _, _) = try syncModel(safari: safariSample())
        try await sendChrome(chromeSample(), to: model, .snapshot, installationID: UUID())
        XCTAssertNotNil(model.chromeConnection)

        try fakeChrome.write([.init(directory: "Default", name: "Person 1", extensionRemoved: true)])
        await model.refreshChromeProfiles()

        XCTAssertEqual(model.attention, [.installExtension])
        XCTAssertTrue(model.needsAttention)
        XCTAssertTrue(model.canShowChromeExtensionGuide)
    }

    @MainActor
    func testConnectedChromeMissingExtensionRequestsMainWindowOnce() async throws {
        let (model, _, _) = try syncModel(safari: safariSample())
        try await sendChrome(chromeSample(), to: model, .snapshot, installationID: UUID())
        observePageRequests(model)

        try fakeChrome.write([.init(directory: "Default", name: "Person 1", extensionRemoved: true)])
        await model.refreshChromeProfiles()

        XCTAssertEqual(requestedPage, .sync)
        XCTAssertEqual(model.mainWindowRequestCount, 1)

        await model.refreshChromeProfiles()
        XCTAssertEqual(model.mainWindowRequestCount, 1)
    }

    @MainActor
    private func observePageRequests(_ model: PreviewModel) {
        pageSubscription = model.pageRequests.sink { [weak self] in self?.requestedPage = $0 }
    }

    @MainActor
    func testUnconnectedChromeMissingExtensionRequestsMainWindowOnce() async throws {
        try fakeChrome.write([.init(directory: "Default", name: "Person 1", extensionIn: nil)])
        let model = PreviewModel(directory: directory, defaults: try isolatedDefaults(), chrome: fakeChrome)
        observePageRequests(model)

        await model.refreshChromeProfiles()

        XCTAssertEqual(model.attention, [.installExtension])
        XCTAssertEqual(requestedPage, .sync)
        XCTAssertEqual(model.mainWindowRequestCount, 1)

        await model.refreshChromeProfiles()
        XCTAssertEqual(model.mainWindowRequestCount, 1)
    }

    @MainActor
    func testConnectedChromeMissingProfileWithOtherProfileStaysSilentWithoutOpeningMainWindow() async throws {
        let (model, _, _) = try syncModel(safari: safariSample())
        try await sendChrome(chromeSample(), to: model, .snapshot, installationID: UUID())

        try fakeChrome.write([.init(directory: "Profile 1", name: "Other")])
        await model.refreshChromeProfiles()

        XCTAssertEqual(model.attention, [.chromeSilent(profile: "Default")])
        XCTAssertFalse(model.needsAttention)
        XCTAssertEqual(model.mainWindowRequestCount, 0)
    }

    @MainActor
    func testMissingExtensionDoesNotOpenMainWindowWhileSafariAccessNeedsPermission() async throws {
        try fakeChrome.write([.init(directory: "Default", name: "Person 1", extensionIn: nil)])
        let (model, _) = try modelReadingSafari(fixture("safari-sample", "plist"), permissions: 0o000)
        await model.refreshSafari()
        XCTAssertTrue(model.showsAccessGuide)
        XCTAssertTrue(model.canShowAccessGuide)

        await model.refreshChromeProfiles()
        XCTAssertEqual(model.mainWindowRequestCount, 0)

        model.showsAccessGuide = false
        await model.refreshChromeProfiles()
        XCTAssertEqual(model.mainWindowRequestCount, 0)

        for _ in 0..<50 {
            async let safari: Void = model.refreshSafari()
            async let chrome: Void = model.refreshChromeProfiles()
            _ = await (safari, chrome)
            XCTAssertTrue(model.canShowAccessGuide)
            XCTAssertEqual(model.mainWindowRequestCount, 0)
        }
    }

    @MainActor
    func testAccessConfirmationClosesGuideAndOpensSyncPage() async throws {
        let (model, input) = try modelReadingSafari(fixture("safari-sample", "plist"), permissions: 0o000)
        await model.refreshSafari()
        XCTAssertTrue(model.showsAccessGuide)
        observePageRequests(model)

        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: input.path)
        await model.checkAccess()

        XCTAssertTrue(model.accessGranted)
        XCTAssertFalse(model.showsAccessGuide)
        XCTAssertEqual(requestedPage, .sync)
        XCTAssertEqual(model.mainWindowRequestCount, 1)
    }

    @MainActor
    func testAccessConfirmationWithoutGuideDoesNotOpenMainWindow() async throws {
        let (model, input) = try modelReadingSafari(fixture("safari-sample", "plist"), permissions: 0o000)
        await model.refreshSafari()
        model.showsAccessGuide = false

        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: input.path)
        await model.checkAccess()

        XCTAssertTrue(model.accessGranted)
        XCTAssertEqual(model.mainWindowRequestCount, 0)
    }

    @MainActor
    func testReinstallingExtensionClearsInstallPromptForConnectedProfile() async throws {
        let (model, _, _) = try syncModel(safari: safariSample())
        try await sendChrome(chromeSample(), to: model, .snapshot, installationID: UUID())

        try fakeChrome.write([.init(directory: "Default", name: "Person 1", extensionRemoved: true)])
        await model.refreshChromeProfiles()
        XCTAssertEqual(model.attention, [.installExtension])
        XCTAssertTrue(model.canShowChromeExtensionGuide)

        try fakeChrome.write([.init(directory: "Default", name: "Person 1")])
        await model.refreshChromeProfiles()
        XCTAssertTrue(model.hasChromeExtensionInstalled)
        XCTAssertFalse(model.attention.contains(.installExtension))
        XCTAssertFalse(model.canShowChromeExtensionGuide)
    }

    @MainActor
    func testSingleChromeProfileConnectsThroughThePairingPage() async throws {
        let (model, input, defaults) = try syncModel(safari: safariSample())
        await model.refreshChromeProfiles()
        let launch = try XCTUnwrap(fakeChrome.launches.first)
        XCTAssertEqual(launch.profileDirectory, "Default")
        XCTAssertTrue(launch.url.absoluteString.hasPrefix("chrome-extension://\(BridgePaths.extensionID)/pair.html?token="))
        await model.refreshChromeProfiles()
        XCTAssertEqual(fakeChrome.launches.count, 1, "a waiting pairing is not opened again by the next read")
        XCTAssertNil(model.chromeConnection)

        let identity = UUID()
        let paired = try await model.sendPairingToken(XCTUnwrap(fakeChrome.lastToken), from: identity)
        XCTAssertTrue(paired.accepted)
        let connection = ChromeConnection(profileDirectory: "Default", installationID: identity)
        XCTAssertEqual(model.chromeConnection, connection)
        XCTAssertNil(model.chromePairing)
        XCTAssertNil(model.chromePairingOutcome, "a first connection has no earlier sync to start again")
        XCTAssertEqual(PreviewModel(directory: directory, defaults: defaults, safariURL: input, chrome: fakeChrome).chromeConnection, connection)
        let read = try await sendChrome(chromeSample(), to: model, .snapshot, installationID: identity)
        XCTAssertTrue(read.accepted)
        XCTAssertTrue(model.chrome.canPreview)
        XCTAssertEqual(try store().observation(for: SourceKey(source: .chrome, profile: identity.uuidString))?.current.nodes,
                       model.chrome.observation?.current.nodes)
        XCTAssertTrue(model.attention.isEmpty)
        XCTAssertEqual(fakeChrome.launches.count, 1)
    }

    @MainActor
    func testPairingOpensChromeAgainThenOffersARetry() async throws {
        let model = PreviewModel(directory: directory, defaults: try isolatedDefaults(), chrome: fakeChrome)
        await model.refreshChromeProfiles()
        let openedAt = Date()
        XCTAssertEqual(fakeChrome.launches.count, 1)
        await model.checkChromePairing(now: openedAt.addingTimeInterval(9))
        XCTAssertEqual(fakeChrome.launches.count, 1)
        await model.checkChromePairing(now: openedAt.addingTimeInterval(10))
        XCTAssertEqual(fakeChrome.launches.count, 2)
        await model.checkChromePairing(now: openedAt.addingTimeInterval(20))
        XCTAssertEqual(fakeChrome.launches.count, 3)
        XCTAssertEqual(Set(fakeChrome.launches.map(\.url)).count, 1, "every page opened again carries the same token")
        await model.checkChromePairing(now: openedAt.addingTimeInterval(39))
        XCTAssertTrue(model.attention.isEmpty)
        await model.checkChromePairing(now: openedAt.addingTimeInterval(40))
        XCTAssertEqual(fakeChrome.launches.count, 3)
        guard case .chromePairingFailed(let reason) = model.attention.first else { return XCTFail("Unexpected attention: \(model.attention)") }
        XCTAssertTrue(reason.contains("chrome://extensions"))
        XCTAssertTrue(reason.contains("Applications"))
        XCTAssertTrue(model.needsAttention)
        let expired = try await model.sendPairingToken(XCTUnwrap(fakeChrome.lastToken), from: UUID())
        XCTAssertFalse(expired.accepted)
        XCTAssertNil(model.chromeConnection)

        await model.refreshChromeProfiles()
        await model.checkChromePairing(now: openedAt.addingTimeInterval(80))
        XCTAssertEqual(fakeChrome.launches.count, 3, "a pairing that got no reply is not opened again on its own")
        await model.connectChrome(to: "Default")
        XCTAssertEqual(fakeChrome.launches.count, 4)
        XCTAssertNotEqual(fakeChrome.launches.last?.url, fakeChrome.launches.first?.url)
        XCTAssertTrue(model.attention.isEmpty)
    }

    @MainActor
    func testPairingTokenIsAcceptedFromOneInstallationUntilPairingEnds() async throws {
        let (model, _, _) = try syncModel(safari: safariSample())
        let log = try XCTUnwrap(model.syncEvents)
        let connected = UUID(), other = UUID()
        await model.refreshChromeProfiles()
        let token = try XCTUnwrap(fakeChrome.lastToken)
        let unknown = try await model.sendPairingToken(UUID(), from: other)
        XCTAssertFalse(unknown.accepted)
        XCTAssertNil(model.chromeConnection)
        let paired = try await model.sendPairingToken(token, from: connected)
        XCTAssertTrue(paired.accepted)
        XCTAssertNil(model.chromePairingOutcome)
        // The second page a retry opened sends the same token again.
        let resent = try await model.sendPairingToken(token, from: connected)
        XCTAssertTrue(resent.accepted)
        let used = try await model.sendPairingToken(token, from: other)
        XCTAssertFalse(used.accepted)
        XCTAssertEqual(model.chromeConnection?.installationID, connected)
        XCTAssertEqual(try log.entries().count, 0)

        try await finishFirstSync(model, chrome: chromeSample(), installationID: connected)
        let scope = try XCTUnwrap(model.scope)
        await model.connectChrome(to: "Default")
        let reconnected = try await model.sendPairingToken(XCTUnwrap(fakeChrome.lastToken), from: connected)
        XCTAssertTrue(reconnected.accepted)
        XCTAssertEqual(model.chromePairingOutcome, .sameExtension)
        let launches = fakeChrome.launches.count
        for seconds in [10.0, 20, 40] { await model.checkChromePairing(now: Date().addingTimeInterval(seconds)) }
        XCTAssertEqual(fakeChrome.launches.count, launches)
        XCTAssertTrue(model.attention.isEmpty)
        XCTAssertEqual(model.chromeConnection?.installationID, connected)
        XCTAssertEqual(model.scope?.id, scope.id)
        XCTAssertTrue(model.chrome.canPreview)
        XCTAssertTrue(model.syncIsOn)

        await model.connectChrome(to: "Default")
        let reinstalled = try await model.sendPairingToken(XCTUnwrap(fakeChrome.lastToken), from: other)
        XCTAssertTrue(reinstalled.accepted)
        XCTAssertEqual(model.chromePairingOutcome, .newExtension)
        XCTAssertEqual(model.chromeConnection?.installationID, other)
    }

    @MainActor
    func testFailedPairingWithAnotherProfileKeepsTheConnection() async throws {
        try fakeChrome.write([.init(directory: "Default", name: "Work"), .init(directory: "Profile 1", name: "Personal")])
        let (model, _, _) = try syncModel(safari: safariSample())
        let connected = UUID()
        await model.refreshChromeProfiles()
        await model.connectChrome(to: "Default")
        let pairing = try await model.sendPairingToken(XCTUnwrap(fakeChrome.lastToken), from: connected)
        XCTAssertTrue(pairing.accepted)
        try await finishFirstSync(model, chrome: chromeSample(), installationID: connected)
        let scope = try XCTUnwrap(model.scope)
        func pairWithoutReply(_ profile: String) async {
            await model.connectChrome(to: profile)
            let openedAt = Date()
            for seconds in [10.0, 20, 40] { await model.checkChromePairing(now: openedAt.addingTimeInterval(seconds)) }
        }

        await pairWithoutReply("Profile 1")
        guard case .chromePairingFailed = model.attention.first else { return XCTFail("Unexpected attention: \(model.attention)") }
        XCTAssertFalse(model.chromeConnectionNeedsRepair, "the connected profile still reports")
        model.keepCurrentChromeConnection()
        XCTAssertTrue(model.attention.isEmpty)
        XCTAssertNil(model.chromePairing)
        XCTAssertEqual(model.chromeConnection, ChromeConnection(profileDirectory: "Default", installationID: connected))
        XCTAssertEqual(model.scope?.id, scope.id)
        XCTAssertTrue(model.syncIsOn)

        // A pairing with the connected profile that gets no reply is a problem with the connection.
        await pairWithoutReply("Default")
        XCTAssertTrue(model.chromeConnectionNeedsRepair)
    }

    @MainActor
    func testPairingExplainsWhyChromeCouldNotOpen() async throws {
        fakeChrome.failLaunches(with: ChromeLaunchError.notFound)
        let model = PreviewModel(directory: directory, defaults: try isolatedDefaults(), chrome: fakeChrome)
        await model.refreshChromeProfiles()
        XCTAssertEqual(fakeChrome.launches.count, 1)
        XCTAssertEqual(model.attention, [.chromePairingFailed(reason: ChromeLaunchError.notFound.localizedDescription)])
        XCTAssertTrue(model.needsAttention)
    }

    @MainActor
    func testSeveralChromeProfilesWaitForTheirChoice() async throws {
        try fakeChrome.write([.init(directory: "Default", name: "Work"), .init(directory: "Profile 1", name: "Personal")])
        let model = PreviewModel(directory: directory, defaults: try isolatedDefaults(), chrome: fakeChrome)
        await model.refreshChromeProfiles()
        XCTAssertTrue(fakeChrome.launches.isEmpty)
        XCTAssertEqual(model.chromeProfiles, .listed([ChromeProfile(directory: "Profile 1", name: "Personal"),
                                                      ChromeProfile(directory: "Default", name: "Work")]))
        XCTAssertEqual(model.attention.first, .chooseChromeProfile)
        await model.connectChrome(to: "Profile 1")
        XCTAssertEqual(fakeChrome.launches.map(\.profileDirectory), ["Profile 1"])
        // Chrome would make a new profile for a folder name it does not have.
        await model.connectChrome(to: "Profile 9")
        XCTAssertEqual(fakeChrome.launches.count, 1)
    }

    @MainActor
    func testUnselectedInstallationIsRefusedWithoutAReadOrAHistoryEntry() async throws {
        let (model, _, _) = try syncModel(safari: safariSample())
        let connected = UUID(), unselected = UUID()
        try await sendChrome(chromeSample(), to: model, .snapshot, installationID: connected)
        let read = model.chrome.observation?.current
        let log = try XCTUnwrap(model.syncEvents)
        let events = try log.entries().count
        let otherTree = try chromeSample(other: [chromeLeaf("20", "Unselected", "https://unselected.test/")])
        for type in [MessageEnvelope.Kind.ping, .snapshot, .readError, .applyPoll] {
            let response = try await sendChrome(otherTree, to: model, type, installationID: unselected)
            XCTAssertFalse(response.accepted, "\(type)")
            XCTAssertEqual(response.syncPhase, .notSelected, "\(type)")
        }
        XCTAssertEqual(model.chrome.phase, .fresh)
        XCTAssertEqual(model.chrome.observation?.current, read)
        XCTAssertNil(try store().observation(for: SourceKey(source: .chrome, profile: unselected.uuidString)))
        XCTAssertEqual(try log.entries().count, events)
        XCTAssertEqual(model.chromeConnection?.installationID, connected)
        // The same tree from the connected installation is taken in.
        let accepted = try await sendChrome(otherTree, to: model, .snapshot, installationID: connected)
        XCTAssertTrue(accepted.accepted)
        XCTAssertNotEqual(model.chrome.observation?.current, read)
    }

    @MainActor
    func testSilentConnectedInstallationIsReportedWithoutSwitching() async throws {
        let (model, _, _) = try syncModel(safari: safariSample())
        let connected = UUID(), other = UUID()
        try await sendChrome(chromeSample(), to: model, .snapshot, installationID: connected)
        // While the connected installation's read is fresh, another profile's extension reporting changes nothing.
        try await sendChrome(chromeSample(), to: model, installationID: other)
        XCTAssertTrue(model.attention.isEmpty)
        model.expireChrome(now: Date().addingTimeInterval(301))
        XCTAssertEqual(model.attention, [.chromeSilent(profile: "Person 1")])
        XCTAssertFalse(model.needsAttention)
        XCTAssertTrue(model.chromeConnectionNeedsRepair)
        XCTAssertEqual(model.chromeConnection?.installationID, connected)
        try await sendChrome(chromeSample(), to: model, .snapshot, installationID: connected)
        XCTAssertTrue(model.attention.isEmpty)
        XCTAssertFalse(model.chromeConnectionNeedsRepair)
        // A stale read alone is not reported; only another installation reporting after the connected one last did.
        model.expireChrome(now: Date().addingTimeInterval(301))
        XCTAssertTrue(model.attention.isEmpty)
        try await sendChrome(chromeSample(), to: model, .ping, installationID: other)
        XCTAssertEqual(model.attention, [.chromeSilent(profile: "Person 1")])
        XCTAssertEqual(model.chromeConnection?.installationID, connected)

        // A chosen profile that is gone from Chrome is reported even while its last read is fresh.
        try await sendChrome(chromeSample(), to: model, .snapshot, installationID: connected)
        XCTAssertTrue(model.attention.isEmpty)
        try fakeChrome.write([.init(directory: "Profile 1", name: "Other")])
        await model.refreshChromeProfiles()
        XCTAssertEqual(model.attention, [.chromeSilent(profile: "Default")])
        XCTAssertFalse(model.needsAttention)
        XCTAssertEqual(model.chromeConnection?.installationID, connected)
        XCTAssertEqual(fakeChrome.launches.count, 1)
    }

    @MainActor
    func testChangingTheChromeConnectionWaitsForAnApprovedSync() async throws {
        try fakeChrome.write([.init(directory: "Default", name: "Work"), .init(directory: "Profile 1", name: "Personal")])
        let (model, _, _) = try syncModel(safari: safariSample())
        let connected = UUID()
        await model.refreshChromeProfiles()
        await model.connectChrome(to: "Default")
        let pairing = try await model.sendPairingToken(XCTUnwrap(fakeChrome.lastToken), from: connected)
        XCTAssertTrue(pairing.accepted)
        try await approveFirstSync(model, chrome: chromeSample(other: [chromeLeaf("20", "Chrome only", "https://chrome-only.test/")]),
                                   installationID: connected)
        let launches = fakeChrome.launches.count
        func tryEveryChange() async {
            await model.refreshChromeProfiles()
            await model.connectChrome(to: "Profile 1")
            await model.connectChrome(to: "Default")
        }
        XCTAssertFalse(model.canChangeChromeConnection)
        await tryEveryChange()
        XCTAssertEqual(fakeChrome.launches.count, launches)
        XCTAssertNil(model.chromePairing)

        await model.cancelSync()
        XCTAssertTrue(model.canChangeChromeConnection)
        model.busyApplying = true
        XCTAssertFalse(model.canChangeChromeConnection)
        await tryEveryChange()
        XCTAssertEqual(fakeChrome.launches.count, launches)
        model.busyApplying = false
        // Once nothing holds it, the same choice opens Chrome.
        await model.connectChrome(to: "Profile 1")
        XCTAssertEqual(fakeChrome.launches.count, launches + 1)
        XCTAssertEqual(model.chromeConnection?.installationID, connected)
    }

    @MainActor
    func testPairingThatArrivesAfterAnApprovalKeepsTheConnection() async throws {
        let (model, _, _) = try syncModel(safari: safariSample())
        let connected = UUID()
        await model.refreshSafari()
        try await sendChrome(chromeSample(other: [chromeLeaf("20", "Chrome only", "https://chrome-only.test/")]), to: model, .snapshot,
                             installationID: connected)
        await model.syncContentsSettled()
        await model.connectChrome(to: "Default")
        let token = try XCTUnwrap(fakeChrome.lastToken)
        await model.approveSync()
        let approved = try XCTUnwrap(model.applyHistory.first { $0.status == "prepared" })
        let response = try await model.sendPairingToken(token, from: UUID())
        XCTAssertFalse(response.accepted)
        XCTAssertEqual(response.error, ChromePairingOutcome.keptForApprovedSync.message)
        XCTAssertEqual(model.chromePairingOutcome, .keptForApprovedSync)
        XCTAssertNil(model.chromePairing)
        XCTAssertEqual(model.chromeConnection?.installationID, connected)
        XCTAssertEqual(model.chromeConnection.map { $0.owns(approved.scope) }, true)
        for seconds in [10.0, 20, 40] { await model.checkChromePairing(now: Date().addingTimeInterval(seconds)) }
        XCTAssertFalse(model.attention.contains { if case .chromePairingFailed = $0 { true } else { false } })
    }

    /// Saves, as a version with profile keys did, a sync approved under the key `chrome-default` whose Chrome write awaits its result.
    @MainActor
    private func approvedSyncOfAProfileKey(installationID: UUID) async throws -> UUID {
        let actor = try SyncCoordinator(url: directory.appendingPathComponent("observations.sqlite"))
        let safari = try await actor.ingestForSync(SafariReader.parse(safariSample(menu: [safariLeaf("safari-only", "Safari only", "https://safari-only.test/")])),
                                                   for: SourceKey(source: .safari, profile: "default")).current
        let chrome = try await actor.ingestForSync(ChromeReader.parse(chromeSample()), for: SourceKey(source: .chrome, profile: "chrome-default"),
                                                   installationID: installationID).current
        _ = try await actor.enableSync(safari: safari, chrome: chrome, installationID: installationID)
        let plan = try await actor.previewSync(safari: safari, chrome: chrome, installationID: installationID)
        try await actor.approveSync(plan, largeApproved: true, deletesApproved: false)
        let dispatched = try await actor.poll(safari: safari, chrome: chrome, installationID: installationID, receipt: nil,
                                              executionProtocol: 3, attempt: nil)
        XCTAssertEqual(dispatched.0?.phase, "create")
        return plan.id
    }

    @MainActor
    func testApprovedSyncOfAnotherConnectionCanBeCancelledBeforeConnecting() async throws {
        // The extension keeps its installation ID across updates, so the same installation pairs after the update.
        let installation = UUID()
        let planID = try await approvedSyncOfAProfileKey(installationID: installation)
        let (model, _, _) = try syncModel(safari: safariSample())
        try await model.restoreSavedState()
        XCTAssertNotNil(model.applyHistory.first { $0.id == planID }?.sync?.chromePending)
        await model.refreshChromeProfiles()
        XCTAssertTrue(fakeChrome.launches.isEmpty)
        XCTAssertNil(model.chromePairing)
        XCTAssertEqual(model.attention, [.connectionChanged])
        XCTAssertTrue(model.needsAttention)

        await model.cancelSync()
        XCTAssertNil(model.actionError)
        XCTAssertEqual(model.applyHistory.first { $0.id == planID }?.status, "held")
        XCTAssertEqual(fakeChrome.launches.count, 1)
        try await model.pair(installationID: installation, through: fakeChrome)
        XCTAssertEqual(model.chromeConnection?.installationID, installation)
        XCTAssertTrue(model.attention.isEmpty)
    }

    @MainActor
    func testPendingResultOfThisConnectionStillCannotBeCancelled() async throws {
        let (model, _, _) = try syncModel(safari: safariSample(menu: [safariLeaf("safari-only", "Safari only", "https://safari-only.test/")]))
        let identity = UUID()
        try await approveFirstSync(model, chrome: chromeSample(), installationID: identity)
        let dispatched = try await sendChrome(chromeSample(), to: model, installationID: identity)
        XCTAssertEqual(dispatched.command?.phase, "create")
        await model.cancelSync()
        XCTAssertEqual(model.applyHistory.first?.status, "prepared")
        XCTAssertNotNil(model.actionError)
    }

    @MainActor
    func testDataSavedBeforeThisVersionIsLeftUntouched() async throws {
        let installation = UUID()
        let actor = try SyncCoordinator(url: directory.appendingPathComponent("observations.sqlite"))
        let oldKey = SourceKey(source: .chrome, profile: "chrome-default")
        let safari = try await actor.ingestForSync(SafariReader.parse(safariSample()), for: SourceKey(source: .safari, profile: "default")).current
        let chrome = try await actor.ingestForSync(ChromeReader.parse(chromeSample()), for: oldKey, installationID: installation).current
        _ = try await actor.enableSync(safari: safari, chrome: chrome, installationID: installation)
        let plan = try await actor.previewSync(safari: safari, chrome: chrome, installationID: installation)
        try await actor.approveSync(plan, largeApproved: true, deletesApproved: false)
        let finished = try await actor.poll(safari: safari, chrome: chrome, installationID: installation, receipt: nil,
                                            executionProtocol: 3, attempt: nil)
        XCTAssertEqual(finished.1.phase, .synced)
        func oldRows() throws -> [String] {
            try store().database.read { db in
                try String.fetchAll(db, sql: "SELECT CAST(payload AS TEXT) FROM observations WHERE source = 'chrome' AND profile = ?",
                                    arguments: [oldKey.profile])
                    + String.fetchAll(db, sql: "SELECT externalID || ' ' || canonicalID FROM mappings WHERE source = 'chrome' AND profile = ? ORDER BY externalID",
                                      arguments: [oldKey.profile])
            }
        }
        let before = try oldRows()
        XCTAssertGreaterThan(before.count, 1)

        let input = directory.appendingPathComponent("safari.plist")
        try safariSample().write(to: input)
        let defaults = try isolatedDefaults()
        defaults.set(oldKey.profile, forKey: "chromeProfile")
        let model = PreviewModel(directory: directory, defaults: defaults, safariURL: input, chrome: fakeChrome)
        try await model.restoreSavedState()
        XCTAssertNil(model.chrome.observation)
        let rows = model.historyRows(try XCTUnwrap(model.syncEvents).entries())
        XCTAssertTrue(rows.contains { row in
            guard case .sync(let id, _, let status, let events) = row else { return false }
            return id == plan.id && status == .synced && events.map(\.event) == [.approved, .completed]
        })
        XCTAssertTrue(rows.contains { row in
            guard case .event(let entry, _, _) = row else { return false }
            return entry.event == .syncEnabled
        })

        await model.refreshSafari()
        try await sendChrome(chromeSample(other: [chromeLeaf("20", "New", "https://new.test/")]), to: model, .snapshot, installationID: installation)
        XCTAssertTrue(model.chrome.canPreview)
        XCTAssertFalse(model.syncScopeMatches)
        XCTAssertEqual(try oldRows(), before)
        XCTAssertEqual(defaults.string(forKey: "chromeProfile"), oldKey.profile)
    }

    @MainActor
    func testIsolatedStorageRecordsChromeLaunchesInsteadOfOpeningChrome() async throws {
        let home = directory.appendingPathComponent("isolated", isDirectory: true)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        setEnvironment("BOOKMARKBRIDGE_HOME", home.path)
        XCTAssertEqual(BridgePaths.chromeUserData.path, home.appendingPathComponent("Chrome").path)
        let url = BridgePaths.pairingURL(token: UUID())
        try await ChromeLauncher.open(profileDirectory: "Profile 1", url: url)
        let record = try JSONSerialization.jsonObject(with: Data(contentsOf: home.appendingPathComponent("chrome-launch.json"))) as? [String: String]
        XCTAssertEqual(record, ["profileDirectory": "Profile 1", "url": url.absoluteString])

        setEnvironment("BOOKMARKBRIDGE_HOME", nil)
        do {
            try await ChromeLauncher.open(profileDirectory: "Default", url: url)
            XCTFail("Chrome must not open while tests run")
        } catch ChromeLaunchError.testHost {}
    }

    /// Runs the built Native Host as Chrome would, with the app's storage in the test directory.
    @MainActor
    private func runNativeHost(_ body: Data, origin: String = BridgePaths.origin) async throws -> (status: Int32, output: Data) {
        let host = Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/BookmarkBridgeNativeHost")
        XCTAssertTrue(FileManager.default.isExecutableFile(atPath: host.path))
        let path = directory.path
        return try await Task.detached {
            let process = Process()
            process.executableURL = host
            process.arguments = [origin]
            process.environment = ProcessInfo.processInfo.environment.merging(["BOOKMARKBRIDGE_HOME": path]) { _, new in new }
            let input = Pipe(), output = Pipe(), error = Pipe()
            process.standardInput = input; process.standardOutput = output; process.standardError = error
            try process.run()
            try FramedTransport.send(body, to: input.fileHandleForWriting.fileDescriptor, limit: FramedTransport.requestLimit)
            try input.fileHandleForWriting.close()
            let response = output.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            return (process.terminationStatus, response)
        }.value
    }

    private func decodeFramed(_ bytes: Data) throws -> MessageResponse {
        XCTAssertGreaterThan(bytes.count, 4)
        let length = bytes.prefix(4).withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }
        XCTAssertEqual(Int(length), bytes.count - 4)
        return try JSONDecoder().decode(MessageResponse.self, from: bytes.dropFirst(4))
    }

    private func listenMessage(from installationID: UUID) throws -> (requestId: UUID, body: Data) {
        let id = UUID()
        return (id, try JSONEncoder().encode(MessageEnvelope(protocolVersion: 1, requestId: id, type: .listen, payload: nil,
                                                             installationID: installationID)))
    }

    /// Starts the built Native Host with `body` as Chrome's first message and keeps its standard input open, as Chrome keeps
    /// the connection open. The app's storage is `home`, the test directory unless given. A host still running is ended after the test.
    private func startNativeHost(_ body: Data, home: URL? = nil) throws -> (process: Process, input: Pipe, output: Pipe) {
        let process = Process()
        process.executableURL = Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/BookmarkBridgeNativeHost")
        process.arguments = [BridgePaths.origin]
        process.environment = ProcessInfo.processInfo.environment.merging(["BOOKMARKBRIDGE_HOME": (home ?? directory).path]) { _, new in new }
        let input = Pipe(), output = Pipe()
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        try process.run()
        addTeardownBlock {
            guard process.isRunning else { return }
            process.terminate()
            process.waitUntilExit()
        }
        try FramedTransport.send(body, to: input.fileHandleForWriting.fileDescriptor, limit: FramedTransport.requestLimit)
        return (process, input, output)
    }

    /// Reads the next response the host sends to Chrome, failing after five seconds without one. It reads off the main actor,
    /// where the model answers the host.
    @MainActor
    private func nextResponse(from output: Pipe) async throws -> MessageResponse {
        let fd = output.fileHandleForReading.fileDescriptor
        let body = try await Task.detached {
            var watched = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            guard poll(&watched, 1, 5000) == 1 else { throw AcquisitionError.transport }
            return try FramedTransport.receive(from: fd, limit: FramedTransport.responseLimit)
        }.value
        return try JSONDecoder().decode(MessageResponse.self, from: body)
    }

    /// Whether the process ends within five seconds.
    @MainActor
    private func exits(_ process: Process) async -> Bool {
        for _ in 0..<100 where process.isRunning {
            try? await Task.sleep(for: .milliseconds(50))
        }
        return !process.isRunning
    }

    /// Hands the model a listen from `installationID` on one end of a socket pair, as the server does, and returns the other
    /// end, which stands for the extension.
    @MainActor
    private func listen(_ model: PreviewModel, from installationID: UUID) async throws -> (requestId: UUID, peer: Int32, appEnd: Int32) {
        var ends: [Int32] = [0, 0]
        XCTAssertEqual(socketpair(AF_UNIX, SOCK_STREAM, 0, &ends), 0)
        let message = try listenMessage(from: installationID)
        let kept = await model.serve(message.body, on: try IPCConnection(fd: ends[0]))
        XCTAssertNil(kept, "the model keeps the connected installation's connection instead of answering it")
        return (message.requestId, ends[1], ends[0])
    }

    /// The next response sent to the extension's end, or nil when none arrives within half a second.
    private func nextCheck(_ peer: Int32) throws -> MessageResponse? {
        var watched = pollfd(fd: peer, events: Int16(POLLIN), revents: 0)
        guard poll(&watched, 1, 500) == 1 else { return nil }
        return try JSONDecoder().decode(MessageResponse.self, from: FramedTransport.receive(from: peer, limit: FramedTransport.responseLimit))
    }

    /// Settings of the test's own, so a Chrome connection saved by one test never reaches another.
    private func isolatedDefaults() throws -> UserDefaults {
        let suite = "BookmarkBridgeTests-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { UserDefaults.standard.removePersistentDomain(forName: suite) }
        return defaults
    }

    private var registrationHome: URL { directory.appendingPathComponent("home") }
    private var chromeRegistration: URL {
        registrationHome.appendingPathComponent("Library/Application Support/Google/Chrome/NativeMessagingHosts/com.mjun0812.bookmarkbridge.json")
    }

    private func makeApp(_ relativePath: String) throws -> URL {
        let app = registrationHome.appendingPathComponent(relativePath)
        try FileManager.default.createDirectory(at: app.appendingPathComponent("Contents/MacOS"), withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: app.appendingPathComponent("Contents/MacOS/BookmarkBridgeNativeHost").path, contents: Data())
        return app
    }

    /// The file number and modification time, which change whenever the file is written again.
    private func fileIdentity(_ url: URL) throws -> String {
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        return "\(attributes[.systemFileNumber] ?? "none") \(attributes[.modificationDate] ?? "none")"
    }

    private func backdate(_ url: URL) throws {
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_000_000_000)], ofItemAtPath: url.path)
    }

    @MainActor
    private func registrationReason(_ model: PreviewModel) -> String? {
        model.attention.lazy.compactMap { if case .chromeNotRegistered(let reason) = $0 { reason } else { nil } }.first
    }

    @MainActor
    func testRegistersTheBundledNativeHostForChrome() throws {
        let model = PreviewModel(directory: directory, defaults: try isolatedDefaults(), chrome: fakeChrome)
        let app = try makeApp("Applications/BookmarkBridge/BookmarkBridge.app")
        XCTAssertFalse(FileManager.default.fileExists(atPath: registrationHome.appendingPathComponent("Library/Application Support/Google").path))
        model.registerNativeHost(app: app, home: registrationHome, environment: [:])
        let manifest = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: chromeRegistration)) as? [String: Any])
        XCTAssertEqual(manifest["name"] as? String, "com.mjun0812.bookmarkbridge")
        XCTAssertEqual(manifest["type"] as? String, "stdio")
        XCTAssertEqual(manifest["allowed_origins"] as? [String], ["chrome-extension://hgimejephbekmgjfehlmgafofnamihog/"])
        let path = try XCTUnwrap(manifest["path"] as? String)
        XCTAssertTrue(path.hasPrefix("/"))
        XCTAssertEqual(URL(fileURLWithPath: path).resolvingSymlinksInPath(),
                       app.appendingPathComponent("Contents/MacOS/BookmarkBridgeNativeHost").resolvingSymlinksInPath())
        XCTAssertNil(registrationReason(model))
    }

    @MainActor
    func testRegistrationReplacesAnEarlierRegistrationAndKeepsAMatchingOne() throws {
        let model = PreviewModel(directory: directory, defaults: try isolatedDefaults(), chrome: fakeChrome)
        let app = try makeApp("Applications/BookmarkBridge/BookmarkBridge.app")
        // The form the earlier registration script wrote, pointing at a Native Host installed beside the app.
        let earlier: [String: Any] = ["name": "com.mjun0812.bookmarkbridge", "description": "Bookmark snapshots and approved Chrome changes for BookmarkBridge",
                                      "path": registrationHome.appendingPathComponent("Applications/BookmarkBridge/BookmarkBridgeNativeHost").path,
                                      "type": "stdio", "allowed_origins": ["chrome-extension://hgimejephbekmgjfehlmgafofnamihog/"]]
        try FileManager.default.createDirectory(at: chromeRegistration.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONSerialization.data(withJSONObject: earlier, options: .prettyPrinted).write(to: chromeRegistration)
        model.registerNativeHost(app: app, home: registrationHome, environment: [:])
        let manifest = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: chromeRegistration)) as? [String: Any])
        XCTAssertEqual(URL(fileURLWithPath: try XCTUnwrap(manifest["path"] as? String)).resolvingSymlinksInPath(),
                       app.appendingPathComponent("Contents/MacOS/BookmarkBridgeNativeHost").resolvingSymlinksInPath())
        XCTAssertNil(registrationReason(model))
        try backdate(chromeRegistration)
        let registered = try fileIdentity(chromeRegistration)
        let contents = try Data(contentsOf: chromeRegistration)
        model.registerNativeHost(app: app, home: registrationHome, environment: [:])
        XCTAssertEqual(try fileIdentity(chromeRegistration), registered)
        XCTAssertEqual(try Data(contentsOf: chromeRegistration), contents)
        XCTAssertNil(registrationReason(model))
    }

    @MainActor
    func testAppOutsideApplicationsLeavesTheRegistrationAlone() throws {
        let model = PreviewModel(directory: directory, defaults: try isolatedDefaults(), chrome: fakeChrome)
        try FileManager.default.createDirectory(at: registrationHome.appendingPathComponent("Applications"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: chromeRegistration.deletingLastPathComponent(), withIntermediateDirectories: true)
        let contents = Data(#"{"name":"com.mjun0812.bookmarkbridge","path":"/Applications/BookmarkBridge.app/Contents/MacOS/BookmarkBridgeNativeHost"}"#.utf8)
        try contents.write(to: chromeRegistration)
        try backdate(chromeRegistration)
        let registered = try fileIdentity(chromeRegistration)
        let statusLine = model.statusLine
        let marked = model.needsAttention
        for location in ["Library/Developer/Xcode/DerivedData/BookmarkBridge/Build/Products/Debug/BookmarkBridge.app",
                         "ApplicationsOld/BookmarkBridge.app"] {
            model.registerNativeHost(app: try makeApp(location), home: registrationHome, environment: [:])
            XCTAssertEqual(try fileIdentity(chromeRegistration), registered, location)
            XCTAssertEqual(try Data(contentsOf: chromeRegistration), contents, location)
            let reason = String(localized: "BookmarkBridge registers with Chrome only from the Applications folder. Move it to Applications in your home folder or to /Applications, then open it again.")
            XCTAssertEqual(registrationReason(model), reason, location)
            XCTAssertFalse(SyncAttention.chromeNotRegistered(reason: reason).needsAction)
            XCTAssertEqual(model.statusLine, statusLine, location)
            XCTAssertEqual(model.needsAttention, marked, location)
        }
    }

    @MainActor
    func testIsolatedStorageNeverRegisters() throws {
        let model = PreviewModel(directory: directory, defaults: try isolatedDefaults(), chrome: fakeChrome)
        for location in ["Applications/BookmarkBridge/BookmarkBridge.app", "Build/Products/Debug/BookmarkBridge.app"] {
            model.registerNativeHost(app: try makeApp(location), home: registrationHome, environment: ["BOOKMARKBRIDGE_HOME": directory.path])
            XCTAssertFalse(FileManager.default.fileExists(atPath: chromeRegistration.deletingLastPathComponent().path), location)
            XCTAssertNil(registrationReason(model), location)
        }
    }

    @MainActor
    func testRegistrationFailureIsListed() throws {
        let model = PreviewModel(directory: directory, defaults: try isolatedDefaults(), chrome: fakeChrome)
        let app = try makeApp("Applications/BookmarkBridge/BookmarkBridge.app")
        let hosts = chromeRegistration.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: hosts.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("not a folder".utf8).write(to: hosts)
        model.registerNativeHost(app: app, home: registrationHome, environment: [:])
        let reason = try XCTUnwrap(registrationReason(model))
        let failure = String(localized: "Could not register BookmarkBridge with Chrome. \("")")
        XCTAssertTrue(reason.hasPrefix(failure), reason)
        XCTAssertGreaterThan(reason.count, failure.count, "The item explains why the registration could not be written.")
        XCTAssertEqual(try Data(contentsOf: hosts), Data("not a folder".utf8))
    }

    func testFramingRejectsOversizedAndTruncatedRequests() throws {
        let pipe = Pipe()
        var length = UInt32(FramedTransport.requestLimit + 1)
        try withUnsafeBytes(of: &length) { try pipe.fileHandleForWriting.write(contentsOf: Data($0)) }
        XCTAssertThrowsError(try FramedTransport.receive(from: pipe.fileHandleForReading.fileDescriptor, limit: FramedTransport.requestLimit))
        let truncated = Pipe()
        length = 12
        try withUnsafeBytes(of: &length) { try truncated.fileHandleForWriting.write(contentsOf: Data($0)) }
        try truncated.fileHandleForWriting.write(contentsOf: Data([1, 2]))
        try truncated.fileHandleForWriting.close()
        XCTAssertThrowsError(try FramedTransport.receive(from: truncated.fileHandleForReading.fileDescriptor, limit: FramedTransport.requestLimit))
    }

    private func folder(_ id: String, _ title: String, in parent: String, at position: Int = 0) -> ExternalNode {
        ExternalNode(externalID: id, title: title, url: nil, parentID: parent, position: position, protectedRoot: false)
    }
    private func link(_ id: String, _ title: String, _ url: String, in parent: String, at position: Int = 0) -> ExternalNode {
        ExternalNode(externalID: id, title: title, url: url, parentID: parent, position: position, protectedRoot: false)
    }
    private func safariTree(_ items: [ExternalNode]) -> ParsedTree {
        ParsedTree(nodes: [
            ExternalNode(externalID: "safari-root", title: "", url: nil, parentID: nil, position: 0, protectedRoot: true),
            ExternalNode(externalID: "safari-bar", title: "BookmarksBar", url: nil, parentID: "safari-root", position: 0, protectedRoot: true),
            ExternalNode(externalID: "safari-menu", title: "BookmarksMenu", url: nil, parentID: "safari-root", position: 1, protectedRoot: true),
        ] + items, warnings: [], syncRoots: ["safari-bar": .bar, "safari-menu": .menu])
    }
    private func safariSnapshot(_ items: [ExternalNode]) throws -> BrowserSnapshot {
        try store().accept(safariTree(items), for: SourceKey(source: .safari, profile: "comparison")).current
    }
    /// The same tree with only the ID of its top-level item changed, as Safari does when it rewrites the bookmarks file.
    private func renamingRoot(of tree: ParsedTree, to id: String) -> ParsedTree {
        let root = tree.nodes.first { $0.parentID == nil }!.externalID
        return ParsedTree(nodes: tree.nodes.map { node in
            ExternalNode(externalID: node.externalID == root ? id : node.externalID, title: node.title, url: node.url,
                         parentID: node.parentID == root ? id : node.parentID, position: node.position,
                         protectedRoot: node.protectedRoot)
        }, warnings: tree.warnings, syncRoots: tree.syncRoots)
    }
    /// Builds a Chrome tree whose top-level folders are `roots`, in order, each recorded with its kind.
    private func chromeSnapshot(_ items: [ExternalNode], roots: KeyValuePairs<String, SyncRoot> = ["1": .bar, "2": .menu]) throws -> BrowserSnapshot {
        try store().accept(chromeTree(items, roots: roots), for: SourceKey(source: .chrome, profile: "comparison")).current
    }
    private func chromeTree(_ items: [ExternalNode], roots: KeyValuePairs<String, SyncRoot> = ["1": .bar, "2": .menu]) -> ParsedTree {
        let folders = roots.enumerated().map { position, root in
            ExternalNode(externalID: root.key, title: root.value == .bar ? "Bookmarks bar" : "Other bookmarks", url: nil,
                         parentID: "0", position: position, protectedRoot: true)
        }
        return ParsedTree(
            nodes: [ExternalNode(externalID: "0", title: "", url: nil, parentID: nil, position: 0, protectedRoot: true)] + folders + items,
            warnings: [], syncRoots: Dictionary(uniqueKeysWithValues: roots.map { ($0.key, $0.value) }))
    }
    private func nodeID(_ externalID: String, in snapshot: BrowserSnapshot) throws -> UUID {
        try XCTUnwrap(snapshot.nodes.first { $0.externalID == externalID }).id
    }

    func testMappedBarRootsWithSameContentHaveNoDifferences() throws {
        let safari = try safariSnapshot([
            folder("s-work", "Work", in: "safari-bar"),
            link("s-docs", "Docs", "https://docs.test", in: "s-work"),
            link("s-news", "News", "https://news.test", in: "safari-bar", at: 1),
        ])
        let chrome = try chromeSnapshot([
            folder("c-work", "Work", in: "1"),
            link("c-docs", "Docs", "https://docs.test", in: "c-work"),
            link("c-news", "News", "https://news.test", in: "1", at: 1),
        ])
        let diff = CrossBrowserComparison.diff(safari: safari, chrome: chrome)
        XCTAssertEqual(diff.safari, [:])
        XCTAssertEqual(diff.chrome, [:])
    }

    func testMappedMenuAndOtherRootsWithSameContentHaveNoDifferences() throws {
        let safari = try safariSnapshot([
            folder("s-reading", "Reading", in: "safari-menu"),
            link("s-article", "Article", "https://article.test", in: "s-reading"),
        ])
        let chrome = try chromeSnapshot([
            folder("c-reading", "Reading", in: "2"),
            link("c-article", "Article", "https://article.test", in: "c-reading"),
        ])
        let diff = CrossBrowserComparison.diff(safari: safari, chrome: chrome)
        XCTAssertEqual(diff.safari, [:])
        XCTAssertEqual(diff.chrome, [:])
    }

    func testItemOnlyInSafariIsReportedOnTheSafariSide() throws {
        let safari = try safariSnapshot([
            link("s-shared", "Shared", "https://shared.test", in: "safari-bar"),
            link("s-only", "Only", "https://only.test", in: "safari-bar", at: 1),
        ])
        let chrome = try chromeSnapshot([link("c-shared", "Shared", "https://shared.test", in: "1")])
        let diff = CrossBrowserComparison.diff(safari: safari, chrome: chrome)
        XCTAssertEqual(diff.safari, [try nodeID("s-only", in: safari): CrossBrowserDiff.Counts(safari: 1, chrome: 0)])
        XCTAssertEqual(diff.chrome, [:])
    }

    func testCountMismatchMarksEveryItemWithBothCounts() throws {
        let safari = try safariSnapshot([link("s-dup", "Guide", "https://guide.test", in: "safari-bar")])
        let chrome = try chromeSnapshot([
            link("c-dup-1", "Guide", "https://guide.test", in: "1"),
            link("c-dup-2", "Guide", "https://guide.test", in: "1", at: 1),
            link("c-dup-3", "Guide", "https://guide.test", in: "1", at: 2),
        ])
        let diff = CrossBrowserComparison.diff(safari: safari, chrome: chrome)
        let counts = CrossBrowserDiff.Counts(safari: 1, chrome: 3)
        XCTAssertEqual(diff.safari, [try nodeID("s-dup", in: safari): counts])
        XCTAssertEqual(diff.chrome, [
            try nodeID("c-dup-1", in: chrome): counts,
            try nodeID("c-dup-2", in: chrome): counts,
            try nodeID("c-dup-3", in: chrome): counts,
        ])
    }

    func testDiffMarkWithSafariAsBase() {
        XCTAssertEqual(CrossBrowserDiff.Counts(safari: 1, chrome: 0).mark(base: .safari), .removed)
        XCTAssertEqual(CrossBrowserDiff.Counts(safari: 0, chrome: 1).mark(base: .safari), .added)
        XCTAssertEqual(CrossBrowserDiff.Counts(safari: 1, chrome: 3).mark(base: .safari), .changed)
    }

    func testDiffMarkWithChromeAsBase() {
        XCTAssertEqual(CrossBrowserDiff.Counts(safari: 1, chrome: 0).mark(base: .chrome), .added)
        XCTAssertEqual(CrossBrowserDiff.Counts(safari: 0, chrome: 1).mark(base: .chrome), .removed)
        XCTAssertEqual(CrossBrowserDiff.Counts(safari: 1, chrome: 3).mark(base: .chrome), .changed)
    }

    func testOrderOnlyDifferenceIsNotADifference() throws {
        let safari = try safariSnapshot([
            link("s-a", "A", "https://a.test", in: "safari-bar", at: 0),
            link("s-b", "B", "https://b.test", in: "safari-bar", at: 1),
        ])
        let chrome = try chromeSnapshot([
            link("c-b", "B", "https://b.test", in: "1", at: 0),
            link("c-a", "A", "https://a.test", in: "1", at: 1),
        ])
        let diff = CrossBrowserComparison.diff(safari: safari, chrome: chrome)
        XCTAssertEqual(diff.safari, [:])
        XCTAssertEqual(diff.chrome, [:])
    }

    func testItemUnderUnmappedRootIsADifference() throws {
        let safari = try safariSnapshot([link("s-shared", "Shared", "https://shared.test", in: "safari-bar")])
        let chrome = try chromeSnapshot([
            link("c-shared", "Shared", "https://shared.test", in: "1"),
            ExternalNode(externalID: "3", title: "Mobile bookmarks", url: nil, parentID: "0", position: 2, protectedRoot: true),
            link("c-phone", "Phone", "https://phone.test", in: "3"),
        ])
        let diff = CrossBrowserComparison.diff(safari: safari, chrome: chrome)
        XCTAssertEqual(diff.chrome[try nodeID("c-phone", in: chrome)], CrossBrowserDiff.Counts(safari: 0, chrome: 1))
        XCTAssertNil(diff.chrome[try nodeID("c-shared", in: chrome)])
        XCTAssertEqual(diff.safari, [:])
    }

    func testFolderTitlesContainingSeparatorsStayDistinct() throws {
        let safari = try safariSnapshot([
            folder("s-a", "A", in: "safari-bar"),
            folder("s-b", "B", in: "s-a"),
            folder("s-joined", "A / B", in: "safari-bar", at: 1),
            link("s-leaf", "Leaf", "https://same.test", in: "s-b"),
        ])
        let chrome = try chromeSnapshot([
            folder("c-a", "A", in: "1"),
            folder("c-b", "B", in: "c-a"),
            folder("c-joined", "A / B", in: "1", at: 1),
            link("c-leaf", "Leaf", "https://same.test", in: "c-joined"),
        ])
        let diff = CrossBrowserComparison.diff(safari: safari, chrome: chrome)
        XCTAssertEqual(diff.safari, [try nodeID("s-leaf", in: safari): CrossBrowserDiff.Counts(safari: 1, chrome: 0)])
        XCTAssertEqual(diff.chrome, [try nodeID("c-leaf", in: chrome): CrossBrowserDiff.Counts(safari: 0, chrome: 1)])
    }

    func testVisibleNodesAreDifferingItemsAndTheirAncestors() throws {
        let safari = try safariSnapshot([
            folder("s-outer", "Outer", in: "safari-bar"),
            folder("s-inner", "Inner", in: "s-outer"),
            link("s-same", "Same", "https://same.test", in: "s-inner"),
            link("s-deep", "Deep", "https://deep.test", in: "s-inner", at: 1),
            folder("s-other", "Other", in: "safari-bar", at: 1),
            link("s-other-link", "Other Link", "https://other.test", in: "s-other"),
        ])
        let chrome = try chromeSnapshot([
            folder("c-outer", "Outer", in: "1"),
            folder("c-inner", "Inner", in: "c-outer"),
            link("c-same", "Same", "https://same.test", in: "c-inner"),
            folder("c-other", "Other", in: "1", at: 1),
            link("c-other-link", "Other Link", "https://other.test", in: "c-other"),
        ])
        let diff = CrossBrowserComparison.diff(safari: safari, chrome: chrome)
        let expected = try Set(["safari-root", "safari-bar", "s-outer", "s-inner", "s-deep"].map { try nodeID($0, in: safari) })
        XCTAssertEqual(diff.visibleNodeIDs(in: safari), expected)
    }

    func testUserFolderNamedLikeARootIsNotMapped() throws {
        let safari = try safariSnapshot([
            folder("s-named", "BookmarksBar", in: "safari-menu"),
            link("s-inner", "Inner", "https://inner.test", in: "s-named"),
        ])
        let chrome = try chromeSnapshot([
            folder("c-named", "BookmarksBar", in: "2"),
            link("c-inner", "Inner", "https://inner.test", in: "c-named"),
        ])
        let diff = CrossBrowserComparison.diff(safari: safari, chrome: chrome)
        XCTAssertEqual(diff.safari, [:])
        XCTAssertEqual(diff.chrome, [:])
    }

    func testSideWithoutDifferencesHasNoVisibleNodes() throws {
        let safari = try safariSnapshot([
            link("s-shared", "Shared", "https://shared.test", in: "safari-bar"),
            link("s-only", "Only", "https://only.test", in: "safari-bar", at: 1),
        ])
        let chrome = try chromeSnapshot([link("c-shared", "Shared", "https://shared.test", in: "1")])
        let diff = CrossBrowserComparison.diff(safari: safari, chrome: chrome)
        XCTAssertEqual(diff.visibleNodeIDs(in: chrome), [])
        XCTAssertFalse(diff.visibleNodeIDs(in: safari).isEmpty)
    }

    func testComparisonMapsRootsByKindNotByChromeID() throws {
        let safari = try safariSnapshot([
            folder("s-work", "Work", in: "safari-bar"),
            link("s-docs", "Docs", "https://docs.test", in: "s-work"),
        ])
        let chrome = try chromeSnapshot([
            folder("c-work", "Work", in: "account-bar"),
            link("c-docs", "Docs", "https://docs.test", in: "c-work"),
        ], roots: ["account-bar": .bar, "account-other": .menu])
        let diff = CrossBrowserComparison.diff(safari: safari, chrome: chrome)
        XCTAssertEqual(diff.safari, [:])
        XCTAssertEqual(diff.chrome, [:])
    }

    func testComparisonIgnoresDeviceBookmarksWhenChromeHasAccountRoots() throws {
        let safari = try safariSnapshot([link("s", "Local", "https://local.test", in: "safari-bar")])
        var chrome = try chromeSnapshot([
            link("c", "Local", "https://local.test", in: "1"),
            folder("private", "Private", in: "1", at: 1),
            link("nested", "Nested", "https://nested.test", in: "private"),
        ], roots: ["1": .bar, "account-bar": .bar, "2": .menu])
        chrome.accountRoots = ["account-bar"]
        let diff = CrossBrowserComparison.diff(safari: safari, chrome: chrome)
        XCTAssertEqual(diff.safari, [try nodeID("s", in: safari): .init(safari: 1, chrome: 0)])
        XCTAssertTrue(diff.chrome.isEmpty)
    }

    func testComparisonTreatsTwoChromeFoldersOfOneKindAsTheSameRoot() throws {
        let safari = try safariSnapshot([
            link("s-local", "Local", "https://local.test", in: "safari-bar"),
            folder("s-work", "Work", in: "safari-bar", at: 1),
            link("s-docs", "Docs", "https://docs.test", in: "s-work"),
        ])
        let chrome = try chromeSnapshot([
            link("c-local", "Local", "https://local.test", in: "1"),
            folder("c-work", "Work", in: "account-bar"),
            link("c-docs", "Docs", "https://docs.test", in: "c-work"),
        ], roots: ["1": .bar, "account-bar": .bar, "2": .menu])
        let diff = CrossBrowserComparison.diff(safari: safari, chrome: chrome)
        XCTAssertEqual(diff.safari, [:])
        XCTAssertEqual(diff.chrome, [:])
    }

    func testSafariParserRecordsFavoritesAndBookmarksMenuAsSyncRoots() throws {
        func list(_ id: String, _ title: String, _ children: [[String: Any]] = []) -> [String: Any] {
            ["WebBookmarkType": "WebBookmarkTypeList", "WebBookmarkUUID": id, "Title": title, "Children": children]
        }
        func leaf(_ id: String, _ title: String) -> [String: Any] {
            ["WebBookmarkType": "WebBookmarkTypeLeaf", "WebBookmarkUUID": id, "URLString": "https://\(id).test/",
             "URIDictionary": ["title": title]]
        }
        var document = list("root", "", [
            list("favorites", "BookmarksBar", [list("nested-menu", "BookmarksMenu", [leaf("inner", "Inner")])]),
            list("menu", "BookmarksMenu", [list("nested-bar", "BookmarksBar")]),
            list("other", "Other"),
            leaf("top-level", "Top level"),
        ])
        document["WebBookmarkFileVersion"] = 1
        let tree = try SafariReader.parse(PropertyListSerialization.data(fromPropertyList: document, format: .xml, options: 0))
        XCTAssertEqual(tree.syncRoots, ["favorites": .bar, "menu": .menu])
    }

    func testChromeParserRecordsRootsByFolderTypeNotByID() throws {
        let data = Data("""
            [{"id":"0","title":"","children":[
              {"id":"1","title":"Bookmarks bar","parentId":"0","children":[]},
              {"id":"20","title":"Bookmarks bar","parentId":"0","folderType":"bookmarks-bar","children":[
                {"id":"21","title":"Docs","parentId":"20","url":"https://docs.test/"}
              ]},
              {"id":"30","title":"Other bookmarks","parentId":"0","folderType":"other","children":[]},
              {"id":"3","title":"Mobile bookmarks","parentId":"0","folderType":"mobile","children":[]}
            ]}]
            """.utf8)
        XCTAssertEqual(try ChromeReader.parse(data).syncRoots, ["20": .bar, "30": .menu])
    }

    func testChromeParserRecordsRootsSavedToTheAccount() throws {
        let data = Data("""
            [{"id":"0","title":"","syncing":false,"children":[
              {"id":"1","title":"Bookmarks bar","parentId":"0","folderType":"bookmarks-bar","syncing":false,"children":[
                {"id":"5","title":"Device","parentId":"1","syncing":false,"url":"https://device.test/"}
              ]},
              {"id":"2","title":"Other bookmarks","parentId":"0","folderType":"other","syncing":false,"children":[]},
              {"id":"3","title":"Mobile bookmarks","parentId":"0","folderType":"mobile","syncing":true,"children":[]},
              {"id":"20","title":"Bookmarks bar","parentId":"0","folderType":"bookmarks-bar","syncing":true,"children":[
                {"id":"21","title":"Account","parentId":"20","syncing":true,"url":"https://account.test/"}
              ]},
              {"id":"30","title":"Other bookmarks","parentId":"0","folderType":"other","syncing":true,"children":[]}
            ]}]
            """.utf8)
        let parsed = try ChromeReader.parse(data)
        XCTAssertEqual(parsed.syncRoots, ["1": .bar, "2": .menu, "20": .bar, "30": .menu])
        XCTAssertEqual(parsed.accountRoots, ["20", "30"])
        _ = try store().accept(parsed, for: key)
        XCTAssertEqual(try store().observation(for: key)?.current.accountRoots, ["20", "30"])
    }

    func testSyncRootsSurviveStoringAnObservation() throws {
        _ = try store().accept(tree(), for: key)
        XCTAssertEqual(try store().observation(for: key)?.current.syncRoots, ["1": .bar, "2": .menu])
    }

    func testObservationSavedWithoutSyncRootsStillDecodes() throws {
        let saved = try store().accept(tree(), for: key)
        try removeSyncRootsFromSavedObservation(for: key)
        let reopened = try XCTUnwrap(store().observation(for: key))
        XCTAssertNil(reopened.current.syncRoots)
        XCTAssertEqual(reopened.current.nodes, saved.current.nodes)
    }

    func testUnchangedTreeIsStillAcceptedAfterSyncRootsAreRecorded() async throws {
        let roots = try ChromeReader.parse(Data("""
            [{"id":"0","title":"","children":[
              {"id":"1","title":"Bookmarks bar","parentId":"0","folderType":"bookmarks-bar","children":[]},
              {"id":"2","title":"Other bookmarks","parentId":"0","folderType":"other","children":[]}
            ]}]
            """.utf8), requireBookmarks: false)
        let coordinator = try SyncCoordinator(url: directory.appendingPathComponent("observations.sqlite"))
        _ = try store().accept(ParsedTree(nodes: roots.nodes, warnings: []), for: key)
        try removeSyncRootsFromSavedObservation(for: key)
        let renamed = ParsedTree(nodes: roots.nodes.map { node in
            ExternalNode(externalID: node.externalID, title: node.title + " renamed", url: node.url, parentID: node.parentID,
                         position: node.position, protectedRoot: node.protectedRoot, unmodifiable: node.unmodifiable)
        }, warnings: [], syncRoots: roots.syncRoots)
        let accepted = try await coordinator.ingestForSync(roots, for: key)
        XCTAssertEqual(accepted.current.syncRoots, ["1": .bar, "2": .menu])
        let changed = try await coordinator.ingestForSync(renamed, for: key)
        XCTAssertEqual(changed.current.externalNodes, renamed.nodes)
    }

    func testSyncRootsDoNotAffectNodeEquality() throws {
        var document = try XCTUnwrap(JSONSerialization.jsonObject(with: fixture("chrome-get-tree", "json")) as? [[String: Any]])
        var roots = try XCTUnwrap(document[0]["children"] as? [[String: Any]])
        roots[0]["folderType"] = "other"
        roots[1]["folderType"] = "bookmarks-bar"
        document[0]["children"] = roots
        let original = try tree()
        let swapped = try ChromeReader.parse(JSONSerialization.data(withJSONObject: document))
        XCTAssertNotEqual(swapped.syncRoots, original.syncRoots)
        XCTAssertEqual(swapped.nodes, original.nodes)
        let store = try store()
        let stored = try store.accept(original, for: key)
        XCTAssertEqual(try store.accept(swapped, for: key).current.nodes, stored.current.nodes)
    }

    /// Rewrites the saved observation into the form stored before sync root kinds were recorded.
    private func removeSyncRootsFromSavedObservation(for key: SourceKey) throws {
        try store().database.write { db in
            let payload = try XCTUnwrap(Data.fetchOne(db, sql: "SELECT payload FROM observations WHERE source = ? AND profile = ?",
                                                      arguments: [key.source.rawValue, key.profile]))
            var observation = try XCTUnwrap(JSONSerialization.jsonObject(with: payload) as? [String: [String: Any]])
            for side in ["previous", "current"] { observation[side]?["syncRoots"] = nil }
            try db.execute(sql: "UPDATE observations SET payload = ? WHERE source = ? AND profile = ?",
                           arguments: [JSONSerialization.data(withJSONObject: observation), key.source.rawValue, key.profile])
        }
    }

    @MainActor
    func testModelConfirmsOnlyTheDisplayedChromeAcquisition() async throws {
        let suite = "BookmarkBridgeTests-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let plist = directory.appendingPathComponent("Bookmarks.plist")
        let original = try fixture("safari-sample", "plist")
        try original.write(to: plist)
        let model = PreviewModel(directory: directory, defaults: defaults, safariURL: plist, chrome: fakeChrome)
        await model.refreshSafari()

        let identity = UUID()
        func send(_ data: Data, type: MessageEnvelope.Kind = .snapshot) async throws -> MessageResponse {
            try await sendChrome(data, to: model, type, installationID: identity)
        }
        let full = try await send(fixture("chrome-get-tree", "json"))
        XCTAssertTrue(full.accepted)
        await model.syncContentsSettled()
        XCTAssertTrue(model.syncScopeMatches)
        let reduced = Data("""
            [{"id":"0","title":"","children":[
              {"id":"1","title":"Bar","parentId":"0","folderType":"bookmarks-bar","children":[
                {"id":"5","title":"Managed","parentId":"1","children":[
                  {"id":"6","title":"Kept","parentId":"5","url":"https://kept.test/"}
                ]}
              ]},
              {"id":"2","title":"Other","parentId":"0","folderType":"other","children":[]}
            ]}]
            """.utf8)
        let first = try await send(reduced)
        XCTAssertFalse(first.accepted)
        XCTAssertFalse(model.canReviewSync)
        XCTAssertEqual(model.attention.first, .acquisitionReview(.chrome, removed: 3, synced: 3, folders: []))
        XCTAssertEqual(model.statusLine, SyncAttention.acquisitionReview(.chrome, removed: 3, synced: 3, folders: []).title)
        let displayed = try XCTUnwrap(model.pendingDrop(for: .chrome))
        XCTAssertEqual(displayed.drop.removedIDs.count, 3)
        XCTAssertEqual(displayed.drop.syncedRemovalCount(scope: model.scope, installationID: displayed.installationID), 3)

        let second = try await send(reduced, type: .applyPoll)
        XCTAssertFalse(second.accepted)
        XCTAssertEqual(second.syncPhase, .acquisitionReview)
        let latest = try XCTUnwrap(model.pendingDrop(for: .chrome))
        await model.confirmDrop(for: .chrome, id: displayed.drop.id)
        XCTAssertFalse(model.canReviewSync)
        await model.confirmDrop(for: .chrome, id: latest.drop.id)
        XCTAssertTrue(model.canReviewSync)
        XCTAssertNil(model.pendingDrop(for: .chrome))
        await model.syncContentsSettled()
        XCTAssertNotNil(model.applyPlan)
        XCTAssertEqual(try Data(contentsOf: plist), original)

        await model.setPaused(true)
        await model.refreshSafari()
        _ = try await send(fixture("chrome-get-tree", "json"))
        _ = try await send(reduced)
        let pausedDrop = try XCTUnwrap(model.pendingDrop(for: .chrome))
        await model.confirmDrop(for: .chrome, id: pausedDrop.drop.id)
        XCTAssertTrue(model.paused)
        XCTAssertNil(model.pendingDrop(for: .chrome))
        await model.syncContentsSettled()
        XCTAssertNil(model.applyPlan)
        await model.checkContentsWhilePaused()
        await model.syncContentsSettled()
        XCTAssertNotNil(model.applyPlan)
        XCTAssertFalse(model.canApproveSync)
        await model.approveSync()
        XCTAssertTrue(model.applyHistory.isEmpty)
        XCTAssertEqual(try Data(contentsOf: plist), original)
    }

    @MainActor
    func testModelRecoversAfterConfirmingARemovedChromeTopLevelFolder() async throws {
        let suite = "BookmarkBridgeTests-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = PreviewModel(directory: directory, defaults: defaults,
                                 safariURL: directory.appendingPathComponent("Bookmarks.plist"), chrome: fakeChrome)
        let identity = UUID()
        func send(accountBar: Bool) async throws -> MessageResponse {
            let account = accountBar ? #"{"id":"20","title":"Bookmarks bar","parentId":"0","folderType":"bookmarks-bar","children":[]},"# : ""
            return try await sendChrome(Data("""
                [{"id":"0","title":"","children":[
                  {"id":"1","title":"Bookmarks bar","parentId":"0","folderType":"bookmarks-bar","children":[
                    {"id":"5","title":"News","parentId":"1","url":"https://news.test/"}
                  ]},
                  \(account)
                  {"id":"2","title":"Other bookmarks","parentId":"0","folderType":"other","children":[]}
                ]}]
                """.utf8), to: model, .snapshot, installationID: identity)
        }
        let initial = try await send(accountBar: true)
        XCTAssertTrue(initial.accepted)
        let removed = try await send(accountBar: false)
        XCTAssertFalse(removed.accepted)
        XCTAssertFalse(model.chrome.canPreview)
        let pending = try XCTUnwrap(model.pendingDrop(for: .chrome))
        XCTAssertEqual(pending.drop.removedIDs, ["20"])

        await model.confirmDrop(for: .chrome, id: pending.drop.id)
        XCTAssertTrue(model.chrome.canPreview)
        XCTAssertNil(model.pendingDrop(for: .chrome))
        XCTAssertEqual(model.chrome.observation?.current.nodes.map(\.externalID), ["0", "1", "5", "2"])
        let again = try await send(accountBar: false)
        XCTAssertTrue(again.accepted)
    }

    @MainActor
    func testAnotherProfilesMessageDoesNotInvalidateSelectedObservation() async throws {
        let model = PreviewModel(directory: directory, defaults: try isolatedDefaults(), chrome: fakeChrome)
        let sample = try fixture("chrome-get-tree", "json")
        try await sendChrome(sample, to: model, .snapshot, installationID: UUID())
        XCTAssertTrue(model.chrome.canPreview)
        let trusted = model.chrome.observation?.current
        let response = try await sendChrome(chromeSample(other: [chromeLeaf("20", "Other profile", "https://other.test/")]), to: model, .snapshot,
                                            installationID: UUID())
        XCTAssertFalse(response.accepted)
        XCTAssertEqual(response.syncPhase, .notSelected)
        XCTAssertTrue(model.chrome.canPreview)
        XCTAssertNil(model.chrome.error)
        XCTAssertEqual(model.chrome.observation?.current, trusted)
    }

    @MainActor
    func testOlderProfileRestoreCannotOverwriteReselectedProfilesSuccess() async throws {
        for fails in [false, true] {
            let suite = "BookmarkBridgeTests-" + UUID().uuidString
            let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            let first = UUID(), second = UUID()
            let repository = DeferredObservationRepository(url: directory.appendingPathComponent(suite).appendingPathComponent("observations.sqlite"))
            _ = try await repository.ingest(tree(), for: SourceKey(source: .chrome, profile: second.uuidString))
            let model = PreviewModel(directory: directory, repository: repository, defaults: defaults, chrome: fakeChrome)
            try await model.pair(installationID: first, through: fakeChrome)
            _ = await model.receive(try snapshotMessage(installationID: first, title: "First"))
            let firstRead = try XCTUnwrap(model.chrome.observation?.current)
            let gate = await repository.holdNext(.saved, failing: fails)
            // Pairing with another installation restores that installation's saved read, which is held here.
            let older = Task { try await model.pair(installationID: second, through: fakeChrome) }
            await gate.waitUntilPaused()
            XCTAssertEqual(model.chromeConnection?.installationID, second)
            try await model.pair(installationID: first, through: fakeChrome)
            XCTAssertEqual(model.chrome.observation?.current, firstRead)
            await gate.release()
            _ = try await older.value
            XCTAssertEqual(model.chromeConnection?.installationID, first)
            XCTAssertTrue(model.chrome.phase == .saved)
            XCTAssertNil(model.chrome.error)
            XCTAssertEqual(model.chrome.observation?.current, firstRead)
        }
    }

    @MainActor
    func testOlderIngestCannotOverwriteReselectedProfilesSuccess() async throws {
        for fails in [false, true] {
            let suite = "BookmarkBridgeTests-" + UUID().uuidString
            let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            let first = UUID(), second = UUID()
            let repository = DeferredObservationRepository(url: directory.appendingPathComponent(suite).appendingPathComponent("observations.sqlite"))
            let model = PreviewModel(directory: directory, repository: repository, defaults: defaults, chrome: fakeChrome)
            try await model.pair(installationID: first, through: fakeChrome)
            _ = await model.receive(try snapshotMessage(installationID: first, title: "Initial"))
            let gate = await repository.holdNext(.ingest, failing: fails)
            let oldMessage = try snapshotMessage(installationID: first, title: "Older")
            let older = Task { await model.receive(oldMessage) }
            await gate.waitUntilPaused()
            try await model.pair(installationID: second, through: fakeChrome)
            XCTAssertNil(model.chrome.observation)
            try await model.pair(installationID: first, through: fakeChrome)
            _ = await model.receive(try snapshotMessage(installationID: first, title: "Newest"))
            let newest = model.chrome.observation?.current
            await gate.release()
            _ = await older.value
            XCTAssertEqual(model.chromeConnection?.installationID, first)
            XCTAssertTrue(model.chrome.canPreview)
            XCTAssertNil(model.chrome.error)
            XCTAssertEqual(model.chrome.observation?.current, newest)
        }
    }

    @MainActor
    func testEnablingSyncInTheModelLeadsToTheFirstPreview() async throws {
        let input = directory.appendingPathComponent("safari.plist")
        var document = try XCTUnwrap(PropertyListSerialization.propertyList(from: fixture("safari-sample", "plist"), format: nil) as? [String: Any])
        var top = try XCTUnwrap(document["Children"] as? [[String: Any]])
        let menu = try XCTUnwrap(top.firstIndex { $0["Title"] as? String == "BookmarksMenu" })
        top[menu]["Children"] = [["WebBookmarkType": "WebBookmarkTypeList", "WebBookmarkUUID": "safari-only", "Title": "Safari only", "Children": []]]
        document["Children"] = top
        try PropertyListSerialization.data(fromPropertyList: document, format: .xml, options: 0).write(to: input)
        let suite = "BookmarkBridgeTests-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = PreviewModel(directory: directory, defaults: defaults, safariURL: input, chrome: fakeChrome)
        await model.refreshSafari()
        await model.syncContentsSettled()
        XCTAssertNil(model.scope, "the first sync waits for Chrome")

        var tree = try XCTUnwrap(JSONSerialization.jsonObject(with: fixture("chrome-get-tree", "json")) as? [[String: Any]])
        var roots = try XCTUnwrap(tree[0]["children"] as? [[String: Any]])
        roots[1]["children"] = [["id": "20", "title": "Chrome only", "parentId": "2", "index": 0, "children": [[String: Any]]()]]
        tree[0]["children"] = roots
        try await sendChrome(JSONSerialization.data(withJSONObject: tree), to: model, .snapshot, installationID: UUID())
        XCTAssertNil(model.syncRootIssue)
        await model.syncContentsSettled()
        XCTAssertTrue(model.syncScopeMatches)
        XCTAssertFalse(model.canStartNewFirstSync)
        XCTAssertEqual(model.attention, [.firstSync])
        XCTAssertEqual(model.statusLine, SyncAttention.firstSync.title)
        // Each root pair and each folder below it in either browser can be left out, with the same rule from either pane.
        for (safariID, chromeID, folder) in [("3", "1", SyncIgnoreRule.folder(.bar, [])), ("4", "5", .folder(.bar, ["Sample Folder"])),
                                             ("6", "7", .folder(.bar, ["Sample Folder", "Subfolder"])), ("9", "2", .folder(.menu, []))] {
            XCTAssertEqual(try exclusionRule(safariID, in: .safari, of: model), folder)
            XCTAssertEqual(try exclusionRule(chromeID, in: .chrome, of: model), folder)
        }
        XCTAssertEqual(try exclusionRule("20", in: .chrome, of: model), .folder(.menu, ["Chrome only"]))
        XCTAssertEqual(try exclusionRule("safari-only", in: .safari, of: model), .folder(.menu, ["Safari only"]))
        await model.syncContentsSettled()
        let plan = try XCTUnwrap(model.applyPlan)
        XCTAssertTrue(plan.sync?.initial == true)
        XCTAssertTrue(plan.held.isEmpty)
        XCTAssertEqual(plan.sync?.safariEdits.filter { $0.kind == .added }.compactMap(\.after?.title), ["Chrome only"])
        XCTAssertEqual(plan.sync?.chromeEdits.filter { $0.kind == .added }.compactMap(\.after?.title), ["Safari only"])

        let reopened = PreviewModel(directory: directory, defaults: defaults, safariURL: input, chrome: fakeChrome)
        await reopened.restoreApplyState()
        XCTAssertEqual(reopened.scope?.id, model.scope?.id)
    }

    @MainActor
    func testModelExplainsWhySyncCannotBeEnabled() async throws {
        let input = directory.appendingPathComponent("safari.plist")
        try fixture("safari-sample", "plist").write(to: input)
        let suite = "BookmarkBridgeTests-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = PreviewModel(directory: directory, defaults: defaults, safariURL: input, chrome: fakeChrome)
        await model.refreshSafari()
        let identity = UUID()
        func send(_ tree: Data) async throws { try await sendChrome(tree, to: model, .snapshot, installationID: identity) }
        var tree = try XCTUnwrap(JSONSerialization.jsonObject(with: fixture("chrome-get-tree", "json")) as? [[String: Any]])
        var roots = try XCTUnwrap(tree[0]["children"] as? [[String: Any]])
        roots.append(["id": "30", "title": "Bookmarks Bar", "parentId": "0", "index": 2, "folderType": "bookmarks-bar", "children": [[String: Any]]()])
        tree[0]["children"] = roots
        try await send(JSONSerialization.data(withJSONObject: tree))
        await model.syncContentsSettled()
        XCTAssertTrue(model.canReviewSync)
        XCTAssertNotNil(model.syncRootIssue)
        XCTAssertFalse(model.canStartNewFirstSync)
        XCTAssertNil(model.scope, "no first sync is prepared while the roots cannot be chosen")
    }

    @MainActor
    func testEditingIgnoreRulesRefreshesThePreviewAndPersistsAcrossAppRestarts() async throws {
        let input = directory.appendingPathComponent("safari.plist")
        let source = try fixture("safari-sample", "plist")
        try source.write(to: input)
        let suite = "BookmarkBridgeTests-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = PreviewModel(directory: directory, defaults: defaults, safariURL: input, chrome: fakeChrome)
        await model.refreshSafari()
        try await sendChrome(fixture("chrome-get-tree", "json"), to: model, .snapshot, installationID: UUID())
        await model.syncContentsSettled()
        XCTAssertNotNil(model.applyPlan)

        let folder = SyncIgnoreRule.folder(.bar, ["Sample Folder", "Subfolder"])
        XCTAssertEqual(try exclusionRule("6", in: .safari, of: model), folder)
        XCTAssertTrue(model.canEditIgnoreRules)
        let folderAdded = await model.editIgnoreRule(folder, adding: true)
        XCTAssertTrue(folderAdded)
        await model.syncContentsSettled()
        XCTAssertEqual(model.applyPlan?.scope.ignore?.rules, [folder])
        let patternAdded = await model.addIgnorePattern("bookmarkbridge.example")
        XCTAssertTrue(patternAdded)
        await model.syncContentsSettled()
        let excluded = try XCTUnwrap(model.applyPlan?.sync?.preview?.excluded)
        XCTAssertEqual(Set(excluded.filter { $0.browser == .chrome }.map(\.node.externalID)), ["6", "7", "8", "9"])

        let reopened = PreviewModel(directory: directory, defaults: defaults, safariURL: input, chrome: fakeChrome)
        await reopened.restoreApplyState()
        XCTAssertEqual(reopened.scope?.ignore?.rules, [folder, .domain("bookmarkbridge.example")])
        let folderRemoved = await reopened.editIgnoreRule(folder, adding: false)
        XCTAssertTrue(folderRemoved)
        XCTAssertEqual(reopened.scope?.ignore?.rules, [.domain("bookmarkbridge.example")])
        XCTAssertEqual(try Data(contentsOf: input), source)
    }

    @MainActor
    func testStableRefreshKeepsApplyPreviewAndSourceFailureClearsIt() async throws {
        let input = directory.appendingPathComponent("safari.plist")
        let data = try fixture("safari-sample", "plist")
        try data.write(to: input)
        let suite = "BookmarkBridgeTests-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = PreviewModel(directory: directory, defaults: defaults, safariURL: input, chrome: fakeChrome)
        await model.refreshSafari()
        let identity = UUID(), chromeTree = try fixture("chrome-get-tree", "json")
        try await sendChrome(chromeTree, to: model, .snapshot, installationID: identity)
        await model.syncContentsSettled()
        let planID = try XCTUnwrap(model.applyPlan?.id)
        await model.refreshSafari()
        try await sendChrome(chromeTree, to: model, .snapshot, installationID: identity)
        await model.syncContentsSettled()
        XCTAssertEqual(model.applyPlan?.id, planID)
        try FileManager.default.removeItem(at: input)
        await model.refreshSafari()
        XCTAssertFalse(model.safari.canPreview)
        XCTAssertNil(model.applyPlan)
        let log = try XCTUnwrap(model.syncEvents)
        XCTAssertEqual(try log.entries().first?.event, .error(.safariAcquisition, .missingFile))
        try data.write(to: input)
        await model.refreshSafari()
        XCTAssertTrue(model.safari.canPreview)
        XCTAssertTrue(model.canReviewSync)
        XCTAssertFalse(model.paused)
        await model.setPaused(true)
        await model.refreshSafari()
        try await sendChrome(chromeTree, to: model, .snapshot, installationID: identity)
        XCTAssertTrue(model.syncScopeMatches)
        await model.checkContentsWhilePaused()
        await model.syncContentsSettled()
        XCTAssertNotNil(model.applyPlan)
        await model.approveSync()
        XCTAssertTrue(model.applyHistory.isEmpty)
    }

    @MainActor
    func testSafariPermissionGuidanceClearsAfterSuccessfulRead() async throws {
        let input = directory.appendingPathComponent("restricted.plist")
        try fixture("safari-sample", "plist").write(to: input)
        let suite = "BookmarkBridgeTests-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = PreviewModel(directory: directory, defaults: defaults, safariURL: input, chrome: fakeChrome)

        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: input.path)
        await model.refreshSafari()
        XCTAssertFalse(model.safari.canPreview)
        XCTAssertTrue(model.safari.needsFullDiskAccess)

        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: input.path)
        await model.refreshSafari()
        XCTAssertTrue(model.safari.canPreview)
        XCTAssertFalse(model.safari.needsFullDiskAccess)
        XCTAssertNil(model.safari.error)
    }

    @MainActor
    private func modelReadingSafari(_ data: Data, permissions: Int) throws -> (model: PreviewModel, input: URL) {
        let input = directory.appendingPathComponent(UUID().uuidString + ".plist")
        try data.write(to: input)
        try FileManager.default.setAttributes([.posixPermissions: permissions], ofItemAtPath: input.path)
        let suite = "BookmarkBridgeTests-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        return (PreviewModel(directory: directory, defaults: defaults, safariURL: input, chrome: fakeChrome), input)
    }

    @MainActor
    func testPermissionDenialRequestsTheAccessGuide() async throws {
        let model = try modelReadingSafari(fixture("safari-sample", "plist"), permissions: 0o000).model
        XCTAssertFalse(model.showsAccessGuide)
        XCTAssertFalse(model.canShowAccessGuide)
        await model.refreshSafari()
        XCTAssertTrue(model.showsAccessGuide)
        XCTAssertTrue(model.canShowAccessGuide)
    }

    @MainActor
    func testSavedSafariReadDistinguishesRenewingAccessFromFirstSetup() async throws {
        let (original, input, defaults) = try syncModel(safari: safariSample())
        XCTAssertFalse(original.restoringSafariAccess)
        await original.refreshSafari()
        original.stop()

        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: input.path)
        let updated = PreviewModel(directory: directory, defaults: defaults, safariURL: input, chrome: fakeChrome)
        try await updated.restoreSavedState()
        await updated.refreshSafari()
        XCTAssertTrue(updated.showsAccessGuide)
        XCTAssertTrue(updated.restoringSafariAccess)
        XCTAssertFalse(updated.accessGranted)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: input.path)
        await updated.checkAccess()
        XCTAssertTrue(updated.accessGranted)
        XCTAssertTrue(updated.restoringSafariAccess)
        XCTAssertTrue(updated.safari.canPreview)

        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: input.path)
        await updated.refreshSafari()
        XCTAssertFalse(updated.accessGranted)
        XCTAssertTrue(updated.canShowAccessGuide)
    }

    @MainActor
    func testAccessGuideIsNotReopenedAutomaticallyAfterBeingClosed() async throws {
        let model = try modelReadingSafari(fixture("safari-sample", "plist"), permissions: 0o000).model
        await model.refreshSafari()
        XCTAssertTrue(model.showsAccessGuide)
        model.showsAccessGuide = false
        await model.refreshSafari()
        XCTAssertTrue(model.safari.needsFullDiskAccess)
        XCTAssertFalse(model.showsAccessGuide)
    }

    @MainActor
    func testAccessGuideCanBeReopenedManually() async throws {
        let model = try modelReadingSafari(fixture("safari-sample", "plist"), permissions: 0o000).model
        await model.refreshSafari()
        model.showsAccessGuide = false
        await model.refreshSafari()
        model.requestAccessGuide()
        XCTAssertTrue(model.showsAccessGuide)
    }

    func testSafariReadabilityProbeFollowsFilePermissions() throws {
        let input = directory.appendingPathComponent("probe.plist")
        try fixture("safari-sample", "plist").write(to: input)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: input.path)
        XCTAssertFalse(SafariReader.isReadable(input))
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: input.path)
        XCTAssertTrue(SafariReader.isReadable(input))
    }

    @MainActor
    func testAccessCheckLeavesNoTraceWhileDenied() async throws {
        let model = try modelReadingSafari(fixture("safari-sample", "plist"), permissions: 0o000).model
        await model.refreshSafari()
        let log = try XCTUnwrap(model.syncEvents)
        let eventCount = try log.entries().count
        let error = model.safari.error
        await model.checkAccess()
        XCTAssertEqual(try log.entries().count, eventCount)
        XCTAssertEqual(model.safari.phase, .failed)
        XCTAssertEqual(model.safari.error, error)
        XCTAssertTrue(model.safari.needsFullDiskAccess)
        XCTAssertFalse(model.accessGranted)
    }

    @MainActor
    func testFirstAccessGuideKeepsItsInstructionsUntilReopened() async throws {
        let (model, input) = try modelReadingSafari(fixture("safari-sample", "plist"), permissions: 0o000)
        await model.refreshSafari()
        XCTAssertTrue(model.showsAccessGuide)
        XCTAssertFalse(model.restoringSafariAccess)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: input.path)
        await model.checkAccess()
        XCTAssertTrue(model.safari.canPreview)
        XCTAssertFalse(model.safari.needsFullDiskAccess)
        XCTAssertTrue(model.accessGranted)
        XCTAssertFalse(model.showsAccessGuide)
        XCTAssertFalse(model.restoringSafariAccess)

        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: input.path)
        await model.refreshSafari()
        model.requestAccessGuide()
        XCTAssertTrue(model.restoringSafariAccess)
    }

    @MainActor
    func testAccessCheckDoesNotRepeatTheReadAfterAccessIsConfirmed() async throws {
        let model = try modelReadingSafari(Data("not a property list".utf8), permissions: 0o600).model
        let log = try XCTUnwrap(model.syncEvents)
        let initialCount = try log.entries().count
        await model.checkAccess()
        XCTAssertTrue(model.accessGranted)
        XCTAssertEqual(model.safari.phase, .failed)
        let countAfterRead = try log.entries().count
        XCTAssertGreaterThan(countAfterRead, initialCount)
        await model.checkAccess()
        XCTAssertEqual(try log.entries().count, countAfterRead)
        XCTAssertTrue(model.accessGranted)
    }

    @MainActor
    func testPausePersistsAndResumeAndWakeRequireNewChromeObservation() async throws {
        let input = directory.appendingPathComponent("safari.plist")
        try fixture("safari-sample", "plist").write(to: input)
        let suite = "BookmarkBridgeTests-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = PreviewModel(directory: directory, defaults: defaults, safariURL: input, chrome: fakeChrome)
        let identity = UUID()
        try await model.pair(installationID: identity, through: fakeChrome)
        _ = await model.receive(try snapshotMessage(installationID: identity, title: "Fresh"))
        await model.setPaused(true)
        let reopened = PreviewModel(directory: directory, defaults: defaults, safariURL: input, chrome: fakeChrome)
        XCTAssertTrue(reopened.paused)
        XCTAssertFalse(reopened.syncIsOn)
        await model.setPaused(false)
        XCTAssertTrue(model.safari.canPreview)
        XCTAssertFalse(model.chrome.canPreview)
        _ = await model.receive(try snapshotMessage(installationID: identity, title: "Fresh"))
        XCTAssertTrue(model.chrome.canPreview)
        await model.wake()
        XCTAssertFalse(model.chrome.canPreview)
        XCTAssertTrue(model.safari.canPreview)
    }

    @MainActor
    func testWakeAndResumeDuringSafariAcquisitionCannotExposeEarlierInput() async throws {
        for wake in [false, true] {
            let suite = "BookmarkBridgeTests-" + UUID().uuidString
            let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            let input = directory.appendingPathComponent(suite + ".plist")
            try fixture("safari-sample", "plist").write(to: input)
            let repository = DeferredObservationRepository(url: directory.appendingPathComponent(suite).appendingPathComponent("observations.sqlite"))
            let model = PreviewModel(directory: directory, repository: repository, defaults: defaults, safariURL: input, chrome: fakeChrome)
            let gate = await repository.holdNext(.ingest, failing: false)
            let earlier = Task { await model.refreshSafari() }
            await gate.waitUntilPaused()
            if wake { await model.wake() }
            else { await model.setPaused(true); await model.setPaused(false) }
            await gate.release()
            await earlier.value
            XCTAssertFalse(model.safari.canPreview)
            await model.refreshSafari()
            XCTAssertTrue(model.safari.canPreview)
            XCTAssertNil(model.safari.error)
        }
    }

    /// The bundled Safari sample, with `menu` as the children of the Bookmarks Menu.
    private func safariSample(menu: [[String: Any]] = []) throws -> Data {
        var document = try XCTUnwrap(PropertyListSerialization.propertyList(from: fixture("safari-sample", "plist"), format: nil) as? [String: Any])
        var top = try XCTUnwrap(document["Children"] as? [[String: Any]])
        let index = try XCTUnwrap(top.firstIndex { $0["Title"] as? String == "BookmarksMenu" })
        top[index]["Children"] = menu
        document["Children"] = top
        return try PropertyListSerialization.data(fromPropertyList: document, format: .xml, options: 0)
    }

    private func safariLeaf(_ id: String, _ title: String, _ url: String) -> [String: Any] {
        ["WebBookmarkType": "WebBookmarkTypeLeaf", "WebBookmarkUUID": id, "URIDictionary": ["title": title], "URLString": url]
    }

    /// The bundled Chrome tree, with `other` as the children of Other bookmarks, `removing` left out, and `extraRoots` added at the top level.
    private func chromeSample(other: [[String: Any]] = [], removing: Set<String> = [], extraRoots: [[String: Any]] = []) throws -> Data {
        var tree = try XCTUnwrap(JSONSerialization.jsonObject(with: fixture("chrome-get-tree", "json")) as? [[String: Any]])
        func pruned(_ node: [String: Any]) -> [String: Any] {
            var node = node
            if let children = node["children"] as? [[String: Any]] {
                node["children"] = children.filter { !removing.contains($0["id"] as? String ?? "") }.map(pruned)
            }
            return node
        }
        var roots = try XCTUnwrap(tree[0]["children"] as? [[String: Any]]).map(pruned)
        roots[1]["children"] = other
        tree[0]["children"] = roots + extraRoots
        return try JSONSerialization.data(withJSONObject: tree)
    }

    /// The roots Chrome adds on signing in to a Google Account without Chrome sync: account copies of the bundled bookmarks bar ("30")
    /// and of Other bookmarks holding `other` ("31"), each item under its ID prefixed "account-". Pass them as `extraRoots`.
    private func chromeAccountRoots(other: [[String: Any]] = []) throws -> [[String: Any]] {
        let tree = try XCTUnwrap(JSONSerialization.jsonObject(with: fixture("chrome-get-tree", "json")) as? [[String: Any]])
        var roots = try XCTUnwrap(tree[0]["children"] as? [[String: Any]])
        roots[1]["children"] = other
        func id(_ old: String) -> String { ["0": "0", "1": "30", "2": "31"][old] ?? "account-" + old }
        func copy(_ node: [String: Any]) -> [String: Any] {
            var node = node
            node["id"] = id(node["id"] as? String ?? "")
            node["parentId"] = id(node["parentId"] as? String ?? "")
            node["syncing"] = true
            if let children = node["children"] as? [[String: Any]] { node["children"] = children.map(copy) }
            return node
        }
        return roots.enumerated().map { index, root in
            var copied = copy(root)
            copied["index"] = roots.count + index
            return copied
        }
    }

    private func chromeLeaf(_ id: String, _ title: String, _ url: String, parent: String = "2", index: Int = 0) -> [String: Any] {
        ["id": id, "title": title, "url": url, "parentId": parent, "index": index]
    }

    @MainActor
    private func syncModel(safari data: Data, safariRunning: SafariRunning = SafariRunning(false)) throws -> (model: PreviewModel, input: URL, defaults: UserDefaults) {
        let input = directory.appendingPathComponent(UUID().uuidString + ".plist")
        try data.write(to: input)
        let suite = "BookmarkBridgeTests-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        let model = PreviewModel(directory: directory, defaults: defaults, safariURL: input, chrome: fakeChrome,
                                 isSafariRunning: { _ in safariRunning.value })
        return (model, input, defaults)
    }

    /// A model whose approved first sync adds Chrome's only item to Safari, and has stopped at writing Safari, which is running.
    @MainActor
    private func syncWaitingForSafari() async throws -> (model: PreviewModel, input: URL, safari: SafariRunning, chrome: Data, identity: UUID) {
        let safari = SafariRunning(true)
        let (model, input, _) = try syncModel(safari: safariSample(), safariRunning: safari)
        let identity = UUID()
        let chrome = try chromeSample(other: [chromeLeaf("20", "Chrome only", "https://chrome-only.test/")])
        try await approveFirstSync(model, chrome: chrome, installationID: identity)
        XCTAssertEqual(model.applyHistory.first?.sync?.safariEdits.count, 1)
        let response = try await sendChrome(chrome, to: model, installationID: identity)
        XCTAssertEqual(response.syncPhase, .waitingForSafari)
        return (model, input, safari, chrome, identity)
    }

    /// A model whose first sync is done and whose Safari edit waits for Safari, which is running, to quit. The edit deletes "5".
    @MainActor
    private func safariEditWaiting() async throws -> (model: PreviewModel, input: URL, safari: SafariRunning, identity: UUID) {
        let safari = SafariRunning(true)
        let (model, input, _) = try syncModel(safari: safariSample(), safariRunning: safari)
        let identity = UUID()
        try await finishFirstSync(model, chrome: chromeSample(), installationID: identity)
        await model.edit(.delete(id: "5"), in: .safari)
        XCTAssertEqual(model.waitingSafariEdit?.edit, .delete(id: "5"))
        return (model, input, safari, identity)
    }

    private func safariBackupCount() throws -> Int {
        let backups = directory.appendingPathComponent("Safari Backups")
        guard FileManager.default.fileExists(atPath: backups.path) else { return 0 }
        return try FileManager.default.contentsOfDirectory(at: backups, includingPropertiesForKeys: nil).count
    }

    /// Sends the tree as the extension installation would. A model not connected to Chrome yet pairs with that installation first.
    @MainActor
    @discardableResult
    private func sendChrome(_ tree: Data, to model: PreviewModel, _ type: MessageEnvelope.Kind = .applyPoll, installationID: UUID,
                            executionProtocol: Int? = 3, attempt: ApplyAttempt? = nil) async throws -> MessageResponse {
        if model.chromeConnection == nil { try await model.pair(installationID: installationID, through: fakeChrome) }
        let message = MessageEnvelope(protocolVersion: 1, requestId: UUID(), type: type,
                                      payload: .init(nodes: try JSONDecoder().decode([ChromeBookmark].self, from: tree)),
                                      installationID: installationID, executionProtocol: executionProtocol, attempt: attempt)
        return try JSONDecoder().decode(MessageResponse.self, from: await model.receive(JSONEncoder().encode(message)))
    }

    /// Reads both browsers, waits for the first sync the model prepares, and starts it without applying it.
    @MainActor
    private func approveFirstSync(_ model: PreviewModel, chrome: Data, installationID: UUID) async throws {
        await model.refreshSafari()
        try await sendChrome(chrome, to: model, .snapshot, installationID: installationID)
        await model.syncContentsSettled()
        await model.approveSync()
        XCTAssertEqual(model.applyHistory.first?.status, "prepared")
    }

    /// Completes a first sync that has nothing to change in either browser.
    @MainActor
    private func finishFirstSync(_ model: PreviewModel, chrome: Data, installationID: UUID) async throws {
        try await approveFirstSync(model, chrome: chrome, installationID: installationID)
        let finished = try await sendChrome(chrome, to: model, installationID: installationID)
        XCTAssertEqual(finished.syncPhase, .synced)
        await model.syncContentsSettled()
    }

    @MainActor
    func testStatusLineShowsSyncedWithLastSyncTime() async throws {
        let (model, _, _) = try syncModel(safari: safariSample())
        try await finishFirstSync(model, chrome: chromeSample(), installationID: UUID())
        let lastSync = try XCTUnwrap(model.lastSyncedAt)
        let result = String(localized: "Synced")
        XCTAssertEqual(model.statusLine, String(localized: "\(result) · Last sync \(lastSync.shortDisplay)"))
        XCTAssertTrue(model.attention.isEmpty)
        XCTAssertFalse(model.needsAttention)
        XCTAssertTrue(model.bothBrowsersMatch)
    }

    @MainActor
    func testStatusLineAsksForSafariAccessFirst() async throws {
        let model = try modelReadingSafari(fixture("safari-sample", "plist"), permissions: 0o000).model
        await model.refreshSafari()
        XCTAssertEqual(model.chrome.phase, .waiting)
        XCTAssertEqual(model.attention.first, .safariAccess)
        XCTAssertEqual(model.statusLine, SyncAttention.safariAccess.title)
        XCTAssertTrue(model.needsAttention)
    }

    @MainActor
    func testAttentionListsAcquisitionReviewWithRemovedCount() async throws {
        let (model, _, _) = try syncModel(safari: safariSample())
        let identity = UUID()
        await model.refreshSafari()
        try await sendChrome(chromeSample(), to: model, .snapshot, installationID: identity)
        await model.syncContentsSettled()
        let response = try await sendChrome(chromeSample(removing: ["7", "9"]), to: model, .snapshot, installationID: identity)
        XCTAssertFalse(response.accepted)
        XCTAssertEqual(model.attention.first, .acquisitionReview(.chrome, removed: 3, synced: 3, folders: []))
        XCTAssertTrue(model.needsAttention)
    }

    @MainActor
    func testWaitingForSafariIsShownAsAWait() async throws {
        let model = try await syncWaitingForSafari().model
        XCTAssertTrue(model.attention.isEmpty)
        XCTAssertFalse(model.needsAttention, "waiting for Safari to quit does not mark the menu bar")
        XCTAssertEqual(model.syncState, .waitingForSafari)
        XCTAssertFalse(model.canRequestSafariQuit, "a separate bookmarks file must never offer to quit the person's Safari")
        XCTAssertEqual(model.statusLine, String(localized: "Will write to Safari when you quit it"))
        // The approved sync is waiting for Safari, not syncing, so the page does not say it is syncing.
        XCTAssertFalse(model.syncInProgress)
        XCTAssertFalse(model.approvedSyncStopped)
        let statuses = model.historyRows(try XCTUnwrap(model.syncEvents).entries()).compactMap { row -> SyncHistoryStatus? in
            guard case .sync(_, _, let status, _) = row else { return nil }
            return status
        }
        XCTAssertEqual(statuses, [.waiting])
    }

    func testOnlyAWaitingSyncSaysTheWriteWaitsForSafari() {
        let waiting = SyncLogEvent.held(.safariWrite(.safariRunning)).text
        XCTAssertEqual(waiting.title, String(localized: "Waiting for Safari to quit"))
        XCTAssertEqual(waiting.detail, String(localized: "Safari was open, so the write waits until Safari quits."))
        let refused = SyncLogEvent.error(.edit, .safariWrite(.safariRunning)).text
        XCTAssertEqual(refused.detail, SafariWriteError.safariRunning.localizedDescription, "a refused edit asks to quit Safari instead")
        XCTAssertNotEqual(refused.detail, waiting.detail)
    }

    @MainActor
    func testQuittingSafariWritesTheWaitingSyncAtOnce() async throws {
        let waiting = try await syncWaitingForSafari()
        let listener = try await listen(waiting.model, from: waiting.identity)
        defer { Darwin.close(listener.peer) }
        XCTAssertEqual(try nextCheck(listener.peer)?.type, "checkNow")
        let before = try Data(contentsOf: waiting.input)

        waiting.safari.value = false
        await waiting.model.safariQuit()
        XCTAssertEqual(waiting.model.syncState, .syncing)
        XCTAssertEqual(try nextCheck(listener.peer)?.type, "checkNow")
        XCTAssertNil(try nextCheck(listener.peer))
        XCTAssertEqual(try Data(contentsOf: waiting.input), before, "Safari is written at the extension's check, not at the quit")

        let written = try await sendChrome(waiting.chrome, to: waiting.model, installationID: waiting.identity)
        XCTAssertEqual(written.syncPhase, .waitingForChrome)
        XCTAssertNil(written.command)
        XCTAssertTrue(try SafariReader.read(waiting.input).nodes.contains { $0.url == "https://chrome-only.test/" })
        XCTAssertEqual(try nextCheck(listener.peer)?.type, "checkNow", "the write to Safari asks for the next check at once")
        XCTAssertNil(try nextCheck(listener.peer))

        let finished = try await sendChrome(waiting.chrome, to: waiting.model, installationID: waiting.identity)
        XCTAssertEqual(finished.syncPhase, .synced)
        XCTAssertNil(try nextCheck(listener.peer), "a finished sync asks for no further check")
    }

    @MainActor
    func testQuittingSafariWhilePausedAsksForNothing() async throws {
        let (model, _, _) = try syncModel(safari: safariSample())
        let identity = UUID()
        try await finishFirstSync(model, chrome: chromeSample(), installationID: identity)
        let listener = try await listen(model, from: identity)
        defer { Darwin.close(listener.peer) }
        XCTAssertEqual(try nextCheck(listener.peer)?.type, "checkNow")

        await model.setSyncOn(false)
        await model.safariQuit()
        XCTAssertNil(try nextCheck(listener.peer))

        await model.setSyncOn(true)
        XCTAssertEqual(try nextCheck(listener.peer)?.type, "checkNow")
        await model.safariQuit()
        XCTAssertEqual(try nextCheck(listener.peer)?.type, "checkNow", "the same quit asks for a check while sync is on")
    }

    @MainActor
    func testSyncKeepsWaitingWhileSafariStillRuns() async throws {
        let waiting = try await syncWaitingForSafari()
        let before = try Data(contentsOf: waiting.input)
        await waiting.model.safariQuit()
        XCTAssertEqual(waiting.model.syncState, .waitingForSafari)
        let response = try await sendChrome(waiting.chrome, to: waiting.model, installationID: waiting.identity)
        XCTAssertEqual(try Data(contentsOf: waiting.input), before)
        XCTAssertEqual(response.syncPhase, .waitingForSafari)
        XCTAssertNil(response.command)
        XCTAssertEqual(waiting.model.syncState, .waitingForSafari)
    }

    @MainActor
    func testSafariEditWaitsWhileSafariIsRunning() async throws {
        let safari = SafariRunning(true)
        let (model, input, _) = try syncModel(safari: safariSample(), safariRunning: safari)
        let identity = UUID()
        try await finishFirstSync(model, chrome: chromeSample(), installationID: identity)
        let before = try Data(contentsOf: input)

        await model.edit(.delete(id: "5"), in: .safari)
        XCTAssertEqual(try Data(contentsOf: input), before)
        XCTAssertNil(model.actionError)
        XCTAssertEqual(model.waitingSafariEdit?.edit, .delete(id: "5"))
        let reason = String(localized: "Both browsers are read-only until this change is applied or canceled.")
        XCTAssertEqual(model.editBlocker(.safari), reason)
        XCTAssertEqual(model.editBlocker(.chrome), reason)
        await model.syncContentsSettled()
        XCTAssertNil(model.applyPlan)
        XCTAssertEqual(model.syncState, .waitingForSafari)
        XCTAssertEqual(model.statusLine, String(localized: "Will write to Safari when you quit it"))

        let response = try await sendChrome(chromeSample(other: [chromeLeaf("20", "Chrome only", "https://chrome-only.test/")]), to: model,
                                            installationID: identity)
        XCTAssertEqual(response.syncPhase, .waitingForSafari)
        XCTAssertNil(response.command)
        await model.syncContentsSettled()
        XCTAssertNil(model.applyPlan)
        XCTAssertFalse(model.canApproveSync)
        await model.approveSync()
        XCTAssertNil(model.approvedRun)
        XCTAssertEqual(try Data(contentsOf: input), before)
    }

    @MainActor
    func testWaitingSafariEditIsWrittenWhenSafariQuits() async throws {
        let waiting = try await safariEditWaiting()
        let listener = try await listen(waiting.model, from: waiting.identity)
        defer { Darwin.close(listener.peer) }
        XCTAssertEqual(try nextCheck(listener.peer)?.type, "checkNow")
        let backups = try safariBackupCount()

        waiting.safari.value = false
        await waiting.model.safariQuit()
        XCTAssertFalse(try SafariReader.read(waiting.input).nodes.contains { $0.externalID == "5" })
        XCTAssertEqual(try safariBackupCount(), backups + 1)
        XCTAssertNil(waiting.model.waitingSafariEdit)
        XCTAssertNil(waiting.model.actionError)
        XCTAssertEqual(try nextCheck(listener.peer)?.type, "checkNow")
        XCTAssertEqual(waiting.model.safari.observation?.current.nodes.contains { $0.externalID == "5" }, false)
        await waiting.model.syncContentsSettled()
        XCTAssertNotNil(waiting.model.applyPlan, "the contents are made again from the written Safari")
    }

    @MainActor
    func testWaitingSafariEditIsDroppedWhenSafariChanged() async throws {
        let waiting = try await safariEditWaiting()
        try safariSample(menu: [safariLeaf("safari-only", "Safari only", "https://safari-only.test/")]).write(to: waiting.input)
        let changed = try Data(contentsOf: waiting.input)

        waiting.safari.value = false
        await waiting.model.safariQuit()
        XCTAssertEqual(try Data(contentsOf: waiting.input), changed)
        XCTAssertNil(waiting.model.waitingSafariEdit)
        XCTAssertEqual(waiting.model.actionError,
                       String(localized: "Safari bookmarks changed while the change waited, so it was not written. Make the change again."))
    }

    @MainActor
    func testWaitingSafariEditStaysUntilSafariHasQuit() async throws {
        let waiting = try await safariEditWaiting()
        let before = try Data(contentsOf: waiting.input)
        await waiting.model.safariQuit()
        XCTAssertEqual(waiting.model.waitingSafariEdit?.edit, .delete(id: "5"))
        XCTAssertNil(waiting.model.actionError)
        XCTAssertEqual(try Data(contentsOf: waiting.input), before)

        waiting.safari.value = false
        await waiting.model.writeWaitingSafariEdit()
        XCTAssertFalse(try SafariReader.read(waiting.input).nodes.contains { $0.externalID == "5" })
        XCTAssertNil(waiting.model.waitingSafariEdit)
    }

    @MainActor
    func testWaitingSafariEditCanBeCancelled() async throws {
        let waiting = try await safariEditWaiting()
        let listener = try await listen(waiting.model, from: waiting.identity)
        defer { Darwin.close(listener.peer) }
        XCTAssertEqual(try nextCheck(listener.peer)?.type, "checkNow")
        XCTAssertNil(waiting.model.applyPlan)
        let before = try Data(contentsOf: waiting.input)

        waiting.model.cancelWaitingSafariEdit()
        XCTAssertNil(waiting.model.waitingSafariEdit)
        XCTAssertEqual(try nextCheck(listener.peer)?.type, "checkNow")
        await waiting.model.syncContentsSettled()
        XCTAssertNotNil(waiting.model.applyPlan)

        waiting.safari.value = false
        await waiting.model.safariQuit()
        XCTAssertEqual(try Data(contentsOf: waiting.input), before)
    }

    @MainActor
    func testWaitingSafariEditKeepsThePausedStatusLine() async throws {
        let (model, _, _) = try syncModel(safari: safariSample(), safariRunning: SafariRunning(true))
        try await finishFirstSync(model, chrome: chromeSample(), installationID: UUID())
        await model.setSyncOn(false)
        await model.edit(.delete(id: "5"), in: .safari)
        XCTAssertEqual(model.waitingSafariEdit?.edit, .delete(id: "5"))
        XCTAssertEqual(model.syncState, .paused)
        XCTAssertEqual(model.statusLine, String(localized: "Sync is paused"))
    }

    func testSafariStandInGuardsOnlyTheSeparateStorageFile() throws {
        let home = directory.appendingPathComponent("home")
        let live = home.appendingPathComponent("Library/Safari/Bookmarks.plist")
        try FileManager.default.createDirectory(at: live.deletingLastPathComponent(), withIntermediateDirectories: true)
        try safariSample().write(to: live)
        let linkToLive = directory.appendingPathComponent("link.plist")
        try FileManager.default.createSymbolicLink(at: linkToLive, withDestinationURL: live)
        let separate = directory.appendingPathComponent("Bookmarks.plist")
        let other = directory.appendingPathComponent("other.plist")
        let all = ["BOOKMARKBRIDGE_HOME": directory.path, "BOOKMARKBRIDGE_SAFARI_APP": "com.apple.calculator",
                   "BOOKMARKBRIDGE_SAFARI_BOOKMARKS": separate.path]
        func without(_ name: String) -> [String: String] { all.filter { $0.key != name } }
        func app(_ target: URL, _ environment: [String: String]) -> String? {
            BridgePaths.safariApp(guarding: target, environment: environment, home: home)
        }

        var liveAsSeparate = all
        liveAsSeparate["BOOKMARKBRIDGE_SAFARI_BOOKMARKS"] = live.path
        for environment in [[:], without("BOOKMARKBRIDGE_SAFARI_BOOKMARKS"), all, liveAsSeparate] {
            XCTAssertEqual(app(live, environment), "com.apple.Safari", "\(environment)")
        }
        XCTAssertEqual(app(linkToLive, [:]), "com.apple.Safari")
        XCTAssertEqual(app(separate, all), "com.apple.calculator")
        for environment in [["BOOKMARKBRIDGE_SAFARI_BOOKMARKS": separate.path], without("BOOKMARKBRIDGE_SAFARI_APP"), without("BOOKMARKBRIDGE_HOME")] {
            XCTAssertNil(app(separate, environment), "\(environment)")
        }
        for environment in [[:], all] { XCTAssertNil(app(other, environment)) }
    }

    @MainActor
    func testAttentionShowsUncertainChromeCreate() async throws {
        let (model, _, _) = try syncModel(safari: safariSample(menu: [safariLeaf("safari-only", "Safari only", "https://safari-only.test/")]))
        let identity = UUID()
        let chrome = try chromeSample()
        try await approveFirstSync(model, chrome: chrome, installationID: identity)
        let dispatched = try await sendChrome(chrome, to: model, installationID: identity)
        let create = try XCTUnwrap(dispatched.command)
        XCTAssertEqual(create.phase, "create")
        // The extension reports that it sent the creation, but the next read holds no item with the temporary title.
        try await sendChrome(chrome, to: model, installationID: identity, attempt: ApplyAttempt(operationID: create.operationID, phase: "create"))
        XCTAssertEqual(model.attention, [.uncertainCreate])
        XCTAssertEqual(model.statusLine, SyncAttention.uncertainCreate.title)
    }

    @MainActor
    func testAttentionAsksToReloadTheExtension() async throws {
        let (model, _, _) = try syncModel(safari: safariSample())
        let identity = UUID()
        await model.refreshSafari()
        try await sendChrome(chromeSample(), to: model, .snapshot, installationID: identity)
        await model.syncContentsSettled()
        let response = try await sendChrome(chromeSample(), to: model, installationID: identity, executionProtocol: 2)
        XCTAssertEqual(response.syncPhase, .reloadExtension)
        XCTAssertEqual(model.attention.first, .checkExtension(reason: String(localized: "Reload the Chrome extension to use two-way sync.")))
        XCTAssertEqual(model.statusLine, String(localized: "Check the Chrome extension"))
    }

    @MainActor
    func testAttentionExplainsWhyRootsCannotBeChosen() async throws {
        let (model, _, _) = try syncModel(safari: safariSample())
        await model.refreshSafari()
        let secondBar: [String: Any] = ["id": "30", "title": "Bookmarks Bar", "parentId": "0", "index": 2, "folderType": "bookmarks-bar",
                                        "children": [[String: Any]]()]
        try await sendChrome(chromeSample(extraRoots: [secondBar]), to: model, .snapshot, installationID: UUID())
        let reason = String(localized: "Sync needs one bookmarks bar and one Other bookmarks folder in Chrome that can be changed. When Chrome has two of either folder, it must show which one is saved to your Google Account.")
        XCTAssertEqual(model.attention, [.foldersUnavailable(reason: reason)])
        XCTAssertEqual(model.statusLine, String(localized: "Check your bookmark folders"))
        XCTAssertTrue(model.needsAttention)
    }

    @MainActor
    func testUnmatchedItemsAppearInScopeAndStatusWithoutMarkingTheMenu() async throws {
        let (model, _, _) = try syncModel(safari: safariSample(menu: [safariLeaf("dup-1", "Dup", "https://dup.test/"),
                                                                       safariLeaf("dup-2", "Dup", "https://dup.test/")]))
        try await finishFirstSync(model, chrome: chromeSample(other: [chromeLeaf("20", "Dup", "https://dup.test/")]), installationID: UUID())
        XCTAssertTrue(model.attention.isEmpty)
        XCTAssertFalse(model.needsAttention)
        let counts = try XCTUnwrap(model.syncScopeCounts)
        XCTAssertEqual(counts.unmatched, 3)
        XCTAssertEqual(counts.excluded, 0)
        let result = String(localized: "Synced: \(counts.syncedTotal) · Unmatched: \(counts.unmatched)")
        let lastSync = try XCTUnwrap(model.lastSyncedAt)
        XCTAssertEqual(model.statusLine, String(localized: "\(result) · Last sync \(lastSync.shortDisplay)"))
        model.openSheet(.unmatched)
        XCTAssertEqual(model.sheet, .unmatched)
    }

    @MainActor
    func testChromeConnectionSurvivesRelaunch() async throws {
        let (model, input, defaults) = try syncModel(safari: safariSample())
        let identity = UUID()
        await model.refreshSafari()
        try await sendChrome(chromeSample(), to: model, .snapshot, installationID: identity)
        await model.syncContentsSettled()
        let read = try XCTUnwrap(model.chrome.observation?.current)
        let reopened = PreviewModel(directory: directory, defaults: defaults, safariURL: input, chrome: fakeChrome)
        try await reopened.restoreSavedState()
        XCTAssertEqual(reopened.chromeConnection, ChromeConnection(profileDirectory: "Default", installationID: identity))
        XCTAssertEqual(reopened.chrome.observation?.current, read)
        XCTAssertEqual(reopened.chrome.phase, .saved)
        XCTAssertTrue(reopened.syncScopeMatches)
        XCTAssertNotEqual(reopened.statusLine, String(localized: "Sync is off"))
        XCTAssertEqual(reopened.statusLine, String(localized: "Waiting for Chrome"))
        await reopened.refreshChromeProfiles()
        XCTAssertEqual(fakeChrome.launches.count, 1, "a saved connection needs no new pairing")
    }

    @MainActor
    func testPlanningFailureIsReportedApartFromChromeReadFailure() async throws {
        let (model, _, _) = try syncModel(safari: safariSample())
        let identity = UUID()
        try await finishFirstSync(model, chrome: chromeSample(), installationID: identity)
        var mobile: [String: Any] = ["id": "3", "title": "Mobile Bookmarks", "parentId": "0", "index": 2, "folderType": "mobile",
                                     "children": [chromeLeaf("9", "Guide B", "https://bookmarkbridge.example/guide#part", parent: "3")]]
        let moved = try chromeSample(removing: ["9"], extraRoots: [mobile])
        let reason = String(localized: "A synced item in \(BrowserSource.chrome.label) moved outside the synced bookmarks.")
        for _ in 0..<2 {
            let response = try await sendChrome(moved, to: model, installationID: identity)
            XCTAssertFalse(response.accepted)
            XCTAssertEqual(model.attention, [.syncStopped(reason: reason)])
            XCTAssertEqual(model.statusLine, SyncAttention.syncStopped(reason: reason).title)
            XCTAssertEqual(model.chrome.phase, .fresh)
            XCTAssertNil(model.chrome.error)
        }
        let failures = try XCTUnwrap(model.syncEvents).entries().filter { $0.event == .error(.sync, .outsideFolder) }
        XCTAssertEqual(failures.count, 1)

        // Moving the item back leaves Mobile bookmarks in place, since a vanished top-level folder would ask for confirmation instead.
        mobile["children"] = [[String: Any]]()
        let restored = try await sendChrome(chromeSample(extraRoots: [mobile]), to: model, installationID: identity)
        XCTAssertEqual(restored.syncPhase, .upToDate)
        XCTAssertNil(model.syncFailure)
        XCTAssertTrue(model.attention.isEmpty)
    }

    @MainActor
    func testLastSyncTimeFollowsTheLatestConfirmedMatch() async throws {
        let (model, _, _) = try syncModel(safari: safariSample())
        let identity = UUID()
        try await finishFirstSync(model, chrome: chromeSample(), installationID: identity)
        let completedAt = try XCTUnwrap(model.lastSyncedAt)
        let first = try await sendChrome(chromeSample(), to: model, installationID: identity)
        XCTAssertEqual(first.syncPhase, .upToDate)
        let confirmedAt = try XCTUnwrap(model.lastSyncedAt)
        XCTAssertGreaterThan(confirmedAt, completedAt)
        let second = try await sendChrome(chromeSample(), to: model, installationID: identity)
        XCTAssertGreaterThan(try XCTUnwrap(model.lastSyncedAt), confirmedAt)
        // The extension keeps showing when changes were last applied.
        XCTAssertEqual(second.lastSyncedAt, first.lastSyncedAt)
        XCTAssertEqual(try XCTUnwrap(first.lastSyncedAt), Int64(completedAt.timeIntervalSince1970 * 1000))
    }

    @MainActor
    func testStatusLineActionOpensTheAccessGuideOrTheSyncPage() async throws {
        let denied = try modelReadingSafari(fixture("safari-sample", "plist"), permissions: 0o000).model
        await denied.refreshSafari()
        denied.showsAccessGuide = false
        denied.performStatusLineAction()
        XCTAssertTrue(denied.showsAccessGuide)

        let (model, _, _) = try syncModel(safari: safariSample())
        let identity = UUID()
        try await finishFirstSync(model, chrome: chromeSample(), installationID: identity)
        let deleted = try await sendChrome(chromeSample(removing: ["9"]), to: model, installationID: identity)
        XCTAssertEqual(deleted.syncPhase, .waitingForApproval)
        await model.syncContentsSettled()
        XCTAssertEqual(model.attention.first, .deletions(1))
        observePageRequests(model)
        model.performStatusLineAction()
        XCTAssertEqual(requestedPage, .sync)
        XCTAssertFalse(model.showsAccessGuide)
    }

    @MainActor
    func testFailedActionShowsItsReasonUntilTheNextSuccess() async throws {
        let (model, _, _) = try syncModel(safari: safariSample())
        await model.refreshSafari()
        try await sendChrome(chromeSample(), to: model, .snapshot, installationID: UUID())
        await model.syncContentsSettled()
        XCTAssertNil(model.actionError)
        let rejected = await model.addIgnorePattern("not a pattern")
        XCTAssertFalse(rejected)
        XCTAssertEqual(model.actionError,
                       String(localized: "Enter a domain (such as *.example.com) or a URL with a scheme (such as https://example.com/private/*)."))
        let added = await model.addIgnorePattern("example.com")
        XCTAssertTrue(added)
        XCTAssertNil(model.actionError)
        _ = await model.addIgnorePattern("not a pattern")
        XCTAssertNotNil(model.actionError)
        await model.setPaused(true)
        XCTAssertNil(model.actionError)
    }

    @MainActor
    func testPlanningFailureReplacesStaleApprovalItems() async throws {
        let (model, _, _) = try syncModel(safari: safariSample())
        let identity = UUID()
        try await finishFirstSync(model, chrome: chromeSample(), installationID: identity)
        let deleted = try await sendChrome(chromeSample(removing: ["9"]), to: model, installationID: identity)
        XCTAssertEqual(deleted.syncPhase, .waitingForApproval)
        XCTAssertEqual(model.attention, [.deletions(nil)])
        let mobile: [String: Any] = ["id": "3", "title": "Mobile Bookmarks", "parentId": "0", "index": 2, "folderType": "mobile",
                                     "children": [chromeLeaf("8", "Copy of Guide A", "https://bookmarkbridge.example/guide?lang=en", parent: "3")]]
        let response = try await sendChrome(chromeSample(removing: ["8", "9"], extraRoots: [mobile]), to: model, installationID: identity)
        XCTAssertFalse(response.accepted)
        let reason = String(localized: "A synced item in \(BrowserSource.chrome.label) moved outside the synced bookmarks.")
        XCTAssertEqual(model.attention, [.syncStopped(reason: reason)])
    }

    @MainActor
    func testExpiredChromeReadDropsStaleSyncState() async throws {
        let model = try await syncWaitingForSafari().model
        XCTAssertEqual(model.syncState, .waitingForSafari)
        model.expireChrome(now: Date().addingTimeInterval(301))
        XCTAssertEqual(model.chrome.phase, .saved)
        XCTAssertTrue(model.attention.isEmpty)
        XCTAssertEqual(model.statusLine, String(localized: "Waiting for Chrome"))
        XCTAssertFalse(model.needsAttention)
    }

    @MainActor
    func testReadFailureComesBeforeStaleSyncState() async throws {
        let (model, input, _, _, _) = try await syncWaitingForSafari()
        XCTAssertEqual(model.syncState, .waitingForSafari)
        try FileManager.default.removeItem(at: input)
        await model.refreshSafari()
        XCTAssertEqual(model.attention.first, .safariUnreadable(reason: try XCTUnwrap(model.safari.error)))
        XCTAssertNotEqual(model.syncState, .waitingForSafari)
        XCTAssertEqual(model.statusLine, String(localized: "Can’t read Safari"))
    }

    @MainActor
    func testFirstSyncContentsAppearOnceChromeIsConnected() async throws {
        let (model, input, defaults) = try syncModel(safari: safariSample())
        let identity = UUID()
        await model.refreshSafari()
        await model.refreshChromeProfiles()
        XCTAssertEqual(model.syncSetupState, .connecting(profile: "Person 1"))
        XCTAssertEqual(model.syncState, .connecting)
        let pairing = try await model.sendPairingToken(XCTUnwrap(fakeChrome.lastToken), from: identity)
        XCTAssertTrue(pairing.accepted)
        await model.syncContentsSettled()
        XCTAssertNil(model.scope, "the first sync waits for a Chrome read")
        XCTAssertEqual(model.syncSetupState, .waitingForChrome(profile: "Person 1"))
        XCTAssertEqual(model.syncState, .waitingForChrome)

        try await sendChrome(chromeSample(), to: model, .snapshot, installationID: identity)
        await model.syncContentsSettled()
        let scope = try XCTUnwrap(model.scope)
        XCTAssertEqual(scope.installationID, identity)
        XCTAssertTrue(model.syncScopeMatches)
        XCTAssertEqual(model.applyPlan?.sync?.initial, true)
        XCTAssertTrue(model.needsSyncReview)
        XCTAssertEqual(model.attention, [.firstSync])
        XCTAssertEqual(model.syncState, .needsAttention)
        XCTAssertEqual(model.syncSetupState, .reviewFirstSync)
        XCTAssertEqual(model.statusLine, SyncAttention.firstSync.title)
        XCTAssertEqual(try XCTUnwrap(model.syncEvents).entries().filter { $0.event == .syncEnabled }.count, 1)
        let reopened = PreviewModel(directory: directory, defaults: defaults, safariURL: input, chrome: fakeChrome)
        await reopened.restoreApplyState()
        XCTAssertEqual(reopened.scope?.id, scope.id)
    }

    @MainActor
    func testNothingIsWrittenBeforeTheFirstSyncStarts() async throws {
        let (model, input, _) = try syncModel(safari: safariSample(menu: [safariLeaf("safari-only", "Safari only", "https://safari-only.test/")]))
        let original = try Data(contentsOf: input)
        let identity = UUID()
        let chrome = try chromeSample()
        await model.refreshSafari()
        // The extension's sync check may be the first Chrome message, before the first sync has a scope.
        for _ in 0..<3 {
            let response = try await sendChrome(chrome, to: model, installationID: identity)
            XCTAssertNil(response.command)
            XCTAssertEqual(response.syncPhase, .waitingForApproval)
            await model.syncContentsSettled()
        }
        XCTAssertEqual(model.attention, [.firstSync])
        XCTAssertTrue(model.applyHistory.isEmpty)
        XCTAssertEqual(try Data(contentsOf: input), original)

        // Start Sync is what lets the next check write.
        await model.approveSync()
        let started = try await sendChrome(chrome, to: model, installationID: identity)
        XCTAssertEqual(started.command?.phase, "create")
    }

    @MainActor
    func testFirstSyncSummaryCountsAdditionsPerBrowser() async throws {
        let (model, _, _) = try syncModel(safari: safariSample(menu: [safariLeaf("safari-only", "Safari only", "https://safari-only.test/")]))
        await model.refreshSafari()
        try await sendChrome(chromeSample(other: [chromeLeaf("20", "Chrome only", "https://chrome-only.test/")]), to: model, .snapshot,
                             installationID: UUID())
        await model.syncContentsSettled()
        let summary = try XCTUnwrap(model.syncSummary)
        XCTAssertEqual(summary.changeKinds, [.added, .reordered])
        XCTAssertEqual(summary.safari[.added], 1)
        XCTAssertEqual(summary.chrome[.added], 1)
        // Both samples hold Sample Folder with Guide A, Subfolder, Copy of Guide A, and Guide B below the two root pairs.
        XCTAssertEqual(summary.alreadyInBoth, 5)
    }

    @MainActor
    func testFirstSyncKeepsUnmatchedItemsSeparateAfterConflictResolution() async throws {
        let (model, _, _) = try syncModel(safari: safariSample(menu: [
            safariLeaf("title", "Safari title", "https://title.test/"),
            safariLeaf("dup-1", "Dup", "https://dup.test/"),
            safariLeaf("dup-2", "Dup", "https://dup.test/")
        ]))
        let chrome = try chromeSample(other: [
            chromeLeaf("20", "Chrome title", "https://title.test/"),
            chromeLeaf("21", "Dup", "https://dup.test/", index: 1),
            chromeLeaf("22", "Dup", "https://dup.test/", index: 2),
            chromeLeaf("23", "Chrome only", "https://chrome-only.test/", index: 3)
        ])
        await model.refreshSafari()
        try await sendChrome(chrome, to: model, .snapshot, installationID: UUID())
        await model.syncContentsSettled()
        XCTAssertFalse(model.canApproveSync)

        model.chooseConflict(try XCTUnwrap(model.conflictToChoose).id, browser: .safari)
        await model.syncContentsSettled()

        let review = try XCTUnwrap(model.syncReviewSummary)
        XCTAssertEqual(review.changeKinds, [.added, .updated])
        XCTAssertEqual(review.safari, [.added: 1])
        XCTAssertEqual(review.chrome, [.updated: 1])
        XCTAssertEqual(model.syncScopeCounts?.syncedTotal, 7)
        XCTAssertEqual(model.syncScopeCounts?.unmatched, 4)
        XCTAssertTrue(model.canApproveSync)
        model.openSheet(.unmatched)
        XCTAssertEqual(model.sheet, .unmatched)
    }

    @MainActor
    func testStartingTheFirstSyncNeedsNoLargeChangeCheckbox() async throws {
        let (model, _, _) = try syncModel(safari: safariSample())
        await model.refreshSafari()
        let chrome = try chromeSample(other: [chromeLeaf("20", "One", "https://one.test/"), chromeLeaf("21", "Two", "https://two.test/", index: 1)])
        try await sendChrome(chrome, to: model, .snapshot, installationID: UUID())
        await model.syncContentsSettled()
        XCTAssertEqual(model.applyPlan?.requiresLargeApproval, true)
        XCTAssertTrue(model.canApproveSync)
        await model.approveSync()
        XCTAssertEqual(model.applyHistory.first?.status, "prepared")
        XCTAssertEqual(model.applyHistory.first?.sync?.safariEdits.count, 2)
    }

    @MainActor
    func testSyncSwitchAppearsOnceTheFirstSyncStarts() async throws {
        let (model, input, defaults) = try syncModel(safari: safariSample())
        await model.refreshSafari()
        try await sendChrome(chromeSample(), to: model, .snapshot, installationID: UUID())
        await model.syncContentsSettled()
        XCTAssertEqual(model.attention, [.firstSync])
        XCTAssertFalse(model.syncStarted)
        XCTAssertFalse(model.showsSyncSwitch)
        XCTAssertFalse(model.canToggleSync)
        await model.setSyncOn(false)
        XCTAssertFalse(model.paused, "there is nothing to pause before the first sync starts")

        await model.approveSync()
        XCTAssertTrue(model.syncStarted)
        XCTAssertTrue(model.showsSyncSwitch)
        XCTAssertNil(model.syncSetupState)
        XCTAssertTrue(model.syncIsOn)
        await model.setSyncOn(false)
        XCTAssertTrue(model.paused)
        XCTAssertFalse(model.syncIsOn)
        XCTAssertTrue(model.showsSyncSwitch)
        let reopenedWhilePaused = PreviewModel(directory: directory, defaults: defaults, safariURL: input, chrome: fakeChrome)
        await reopenedWhilePaused.restoreApplyState()
        XCTAssertTrue(reopenedWhilePaused.paused)
        XCTAssertFalse(reopenedWhilePaused.syncIsOn)
        await model.setSyncOn(true)
        XCTAssertFalse(model.paused)
        XCTAssertTrue(model.syncIsOn)
        let reopened = PreviewModel(directory: directory, defaults: defaults, safariURL: input, chrome: fakeChrome)
        await reopened.restoreApplyState()
        XCTAssertFalse(reopened.paused)
        XCTAssertTrue(reopened.syncIsOn)
        XCTAssertTrue(reopened.syncStarted)
    }

    @MainActor
    func testPausedSetupResumesIntoTheFirstSync() async throws {
        let (model, _, _) = try syncModel(safari: safariSample())
        let identity = UUID()
        await model.setPaused(true)
        XCTAssertTrue(model.showsSyncSwitch)
        XCTAssertTrue(model.canToggleSync)
        try await sendChrome(chromeSample(), to: model, .snapshot, installationID: identity)
        await model.syncContentsSettled()
        XCTAssertNil(model.scope, "a paused sync prepares no first sync")

        await model.setSyncOn(true)
        XCTAssertFalse(model.paused)
        try await sendChrome(chromeSample(), to: model, .snapshot, installationID: identity)
        await model.syncContentsSettled()
        XCTAssertEqual(model.applyPlan?.sync?.initial, true)
        XCTAssertEqual(model.attention, [.firstSync])
        XCTAssertFalse(model.showsSyncSwitch)
    }

    @MainActor
    func testReconnectingChromeShowsANewFirstSync() async throws {
        let (model, _, _) = try syncModel(safari: safariSample())
        try await finishFirstSync(model, chrome: chromeSample(), installationID: UUID())
        let firstScope = try XCTUnwrap(model.scope)
        XCTAssertTrue(model.syncStarted)
        let reinstalled = UUID()
        let paired = try await model.pair(installationID: reinstalled, through: fakeChrome)
        XCTAssertTrue(paired.accepted)
        XCTAssertEqual(model.chromePairingOutcome, .newExtension)
        XCTAssertFalse(model.syncStarted)
        XCTAssertFalse(model.showsSyncSwitch)
        XCTAssertEqual(model.syncSetupState, .waitingForChrome(profile: "Person 1"))

        let response = try await sendChrome(chromeSample(), to: model, installationID: reinstalled)
        XCTAssertNil(response.command)
        await model.syncContentsSettled()
        let scope = try XCTUnwrap(model.scope)
        XCTAssertNotEqual(scope.id, firstScope.id)
        XCTAssertEqual(scope.installationID, reinstalled)
        XCTAssertEqual(model.applyPlan?.sync?.initial, true)
        XCTAssertEqual(model.attention, [.firstSync])
        XCTAssertFalse(model.syncStarted)
    }

    @MainActor
    func testAttentionExplainsDuplicateRootsWithoutOneAccountCopy() async throws {
        let (model, _, _) = try syncModel(safari: safariSample())
        await model.refreshSafari()
        let tree = Data("""
            [{"id":"0","title":"","children":[
              {"id":"1","title":"Bookmarks bar","parentId":"0","folderType":"bookmarks-bar","syncing":true,"children":[
                {"id":"5","title":"News","parentId":"1","syncing":true,"url":"https://news.test/"}
              ]},
              {"id":"2","title":"Other bookmarks","parentId":"0","folderType":"other","syncing":true,"children":[]},
              {"id":"20","title":"Bookmarks bar","parentId":"0","folderType":"bookmarks-bar","syncing":true,"children":[]}
            ]}]
            """.utf8)
        try await sendChrome(tree, to: model, .snapshot, installationID: UUID())
        let reason = String(localized: "Sync needs one bookmarks bar and one Other bookmarks folder in Chrome that can be changed. When Chrome has two of either folder, it must show which one is saved to your Google Account.")
        await model.syncContentsSettled()
        XCTAssertEqual(model.attention, [.foldersUnavailable(reason: reason)])
        XCTAssertTrue(model.chrome.canPreview)
        XCTAssertNil(model.scope)
        XCTAssertFalse(model.syncIsOn)
    }

    @MainActor
    func testFirstSyncUsesTheAccountCopyOfEachRoot() async throws {
        let (model, _, _) = try syncModel(safari: safariSample())
        await model.refreshSafari()
        let deviceFolder: [String: Any] = ["id": "20", "title": "Device folder", "parentId": "2", "index": 0,
                                           "children": [chromeLeaf("21", "Device only", "https://device.test/", parent: "20")]]
        let accountFolder: [String: Any] = ["id": "22", "title": "Account folder", "parentId": "2", "index": 0, "children": [[String: Any]]()]
        let tree = try chromeSample(other: [deviceFolder], extraRoots: chromeAccountRoots(other: [accountFolder]))
        try await sendChrome(tree, to: model, .snapshot, installationID: UUID())
        XCTAssertFalse(model.attention.contains { if case .foldersUnavailable = $0 { true } else { false } })

        await model.syncContentsSettled()
        XCTAssertTrue(model.syncScopeMatches)
        let batch = try XCTUnwrap(model.applyPlan?.sync)
        XCTAssertTrue(batch.initial)
        XCTAssertEqual(batch.rootIDs(in: .chrome), ["30", "31"])
        XCTAssertEqual(try exclusionRule("account-22", in: .chrome, of: model), .folder(.menu, ["Account folder"]))
        XCTAssertNil(try exclusionRule("20", in: .chrome, of: model), "the folder saved only on this device is not synced")
    }

    /// The rule that Don’t Sync on the Bookmarks page adds for the item `id` of `browser`.
    @MainActor
    private func exclusionRule(_ id: String, in browser: BrowserSource, of model: PreviewModel) throws -> SyncIgnoreRule? {
        let node = try XCTUnwrap((browser == .safari ? model.safari : model.chrome).observation?.current.nodes.first { $0.externalID == id }, id)
        return model.exclusionRule(for: node, in: browser)
    }

    @MainActor
    func testModelCountsChromeItemsSavedOnlyOnThisDevice() async throws {
        let (model, _, _) = try syncModel(safari: safariSample())
        let identity = UUID()
        try await sendChrome(chromeSample(), to: model, .snapshot, installationID: identity)
        XCTAssertNil(model.chromeDeviceOnlyItems)

        let unmarkedBar: [String: Any] = ["id": "30", "title": "Bookmarks Bar", "parentId": "0", "index": 2, "folderType": "bookmarks-bar",
                                          "children": [[String: Any]]()]
        try await sendChrome(chromeSample(extraRoots: [unmarkedBar]), to: model, .snapshot, installationID: identity)
        XCTAssertNotNil(model.syncRootIssue)
        XCTAssertNil(model.chromeDeviceOnlyItems)

        let deviceFolder: [String: Any] = ["id": "20", "title": "Device folder", "parentId": "2", "index": 0,
                                           "children": [chromeLeaf("21", "Device only", "https://device.test/", parent: "20")]]
        try await sendChrome(chromeSample(other: [deviceFolder], extraRoots: chromeAccountRoots()), to: model, .snapshot,
                             installationID: identity)
        XCTAssertNil(model.syncRootIssue)
        // The bundled bookmarks bar holds a folder with two bookmarks and a subfolder with one; Other bookmarks holds a folder with one.
        XCTAssertEqual(model.chromeDeviceOnlyItems, 7)
    }

    @MainActor
    func testChromeRootsChangeOffersANewFirstSync() async throws {
        let (model, _, _) = try syncModel(safari: safariSample())
        let identity = UUID()
        try await finishFirstSync(model, chrome: chromeSample(), installationID: identity)
        let firstScope = try XCTUnwrap(model.scope)

        let signedIn = try chromeSample(extraRoots: chromeAccountRoots())
        for _ in 0..<2 {
            let response = try await sendChrome(signedIn, to: model, installationID: identity)
            XCTAssertNil(response.command)
            await model.syncContentsSettled()
        }
        XCTAssertEqual(model.scope?.id, firstScope.id, "changed folders wait for the person instead of a new scope")
        XCTAssertFalse(model.syncIsOn)
        XCTAssertEqual(model.attention, [.chromeRootsChanged])
        XCTAssertTrue(model.needsAttention)
        XCTAssertEqual(model.statusLine, SyncAttention.chromeRootsChanged.title)
        observePageRequests(model)
        model.performStatusLineAction()
        XCTAssertEqual(requestedPage, .sync)
        XCTAssertEqual(model.syncSetupState, .foldersChanged)
        XCTAssertFalse(model.showsSyncSwitch)
        XCTAssertTrue(model.canStartNewFirstSync)

        await model.startNewFirstSync()
        await model.syncContentsSettled()
        XCTAssertNotEqual(model.scope?.id, firstScope.id)
        XCTAssertTrue(model.syncIsOn)
        let batch = try XCTUnwrap(model.applyPlan?.sync)
        XCTAssertTrue(batch.initial)
        XCTAssertEqual(batch.rootIDs(in: .chrome), ["30", "31"])
        XCTAssertTrue(batch.safariEdits.isEmpty)
        XCTAssertEqual(model.attention, [.firstSync])
    }

    @MainActor
    func testChromeSignOutConfirmsTheReadThenTurnsSyncOff() async throws {
        let (model, _, _) = try syncModel(safari: safariSample())
        let identity = UUID()
        try await finishFirstSync(model, chrome: chromeSample(extraRoots: chromeAccountRoots()), installationID: identity)
        XCTAssertTrue(model.syncIsOn)
        let approvedSyncs = model.applyHistory.count

        let signedOut = try chromeSample()
        let response = try await sendChrome(signedOut, to: model, installationID: identity)
        XCTAssertEqual(response.syncPhase, .acquisitionReview)
        // Both account roots go, with the account copy of the bundled bookmarks bar's folder, two bookmarks, subfolder, and its bookmark.
        XCTAssertEqual(model.attention.first, .acquisitionReview(.chrome, removed: 7, synced: 7, folders: ["Bookmarks Bar", "Other Bookmarks"]))
        let pending = try XCTUnwrap(model.pendingDrop(for: .chrome))

        await model.confirmDrop(for: .chrome, id: pending.drop.id)
        await model.syncContentsSettled()
        XCTAssertFalse(model.syncIsOn)
        XCTAssertEqual(model.attention, [.chromeRootsChanged])
        XCTAssertTrue(model.needsAttention)
        XCTAssertEqual(model.statusLine, SyncAttention.chromeRootsChanged.title)
        XCTAssertNil(model.applyPlan)
        let next = try await sendChrome(signedOut, to: model, installationID: identity)
        XCTAssertNil(next.command)
        XCTAssertEqual(next.syncPhase, .waitingForApproval)
        XCTAssertEqual(model.applyHistory.count, approvedSyncs)
    }

    @MainActor
    func testChromeSignOutWithEmptyDeviceSideConfirmsTheReadThenTurnsSyncOff() async throws {
        let (model, _, _) = try syncModel(safari: safariSample())
        let identity = UUID()
        try await finishFirstSync(model, chrome: chromeSample(), installationID: identity)
        XCTAssertTrue(model.syncIsOn)

        let emptyDevice = Data("""
            [{"id":"0","title":"","children":[
              {"id":"40","title":"Bookmarks bar","parentId":"0","folderType":"bookmarks-bar","syncing":false,"children":[]},
              {"id":"41","title":"Other bookmarks","parentId":"0","folderType":"other","syncing":false,"children":[]}
            ]}]
            """.utf8)
        let response = try await sendChrome(emptyDevice, to: model, installationID: identity)
        XCTAssertEqual(response.syncPhase, .acquisitionReview)
        let pending = try XCTUnwrap(model.pendingDrop(for: .chrome))

        await model.confirmDrop(for: .chrome, id: pending.drop.id)
        await model.syncContentsSettled()
        XCTAssertFalse(model.syncIsOn)
        XCTAssertEqual(model.attention, [.chromeRootsChanged])
        let next = try await sendChrome(emptyDevice, to: model, installationID: identity)
        XCTAssertNil(next.command)

        await model.startNewFirstSync()
        await model.syncContentsSettled()
        let batch = try XCTUnwrap(model.applyPlan?.sync)
        XCTAssertTrue(batch.initial)
        XCTAssertFalse(batch.deletes)
        XCTAssertTrue(batch.safariEdits.isEmpty)
        XCTAssertFalse(batch.chromeEdits.isEmpty)
    }

    @MainActor
    func testContentsRebuildWhenChromeChangesAndKeepConflictChoices() async throws {
        let url = "https://shared.test/"
        let (model, input, _) = try syncModel(safari: safariSample(menu: [safariLeaf("m1", "Shared", url)]))
        let identity = UUID()
        try await finishFirstSync(model, chrome: chromeSample(other: [chromeLeaf("20", "Shared", url)]), installationID: identity)
        try safariSample(menu: [safariLeaf("m1", "Safari title", url)]).write(to: input)
        await model.refreshSafari()
        try await sendChrome(chromeSample(other: [chromeLeaf("20", "Chrome title", url)]), to: model, .snapshot, installationID: identity)
        await model.syncContentsSettled()
        let conflict = try XCTUnwrap(model.applyPlan?.sync?.preview?.conflicts.first)
        XCTAssertEqual(conflict.id.kind, .title)
        XCTAssertEqual(model.attention, [.conflicts(1)])
        XCTAssertEqual(model.syncState, .needsAttention)
        model.chooseConflict(conflict.id, browser: .chrome)
        await model.syncContentsSettled()
        let chosen = try XCTUnwrap(model.applyPlan)
        XCTAssertEqual(chosen.sync?.preview?.conflicts.map(\.choice), [.chrome])

        try await sendChrome(chromeSample(other: [chromeLeaf("20", "Chrome title", url), chromeLeaf("21", "New", "https://new.test/", index: 1)]),
                             to: model, .snapshot, installationID: identity)
        await model.syncContentsSettled()
        let rebuilt = try XCTUnwrap(model.applyPlan)
        XCTAssertNotEqual(rebuilt.id, chosen.id)
        XCTAssertEqual(rebuilt.sync?.preview?.conflicts.map(\.choice), [.chrome])
        XCTAssertEqual(rebuilt.sync?.safariEdits.compactMap(\.after?.title).sorted(), ["Chrome title", "New"])
        XCTAssertTrue(model.canApproveSync)

        try await sendChrome(chromeSample(other: [chromeLeaf("20", "Changed again", url)]),
                             to: model, .snapshot, installationID: identity)
        await model.syncContentsSettled()
        XCTAssertEqual(model.conflictToChoose?.contents, .title(safari: "Safari title", chrome: "Changed again"))
        XCTAssertFalse(model.canApproveSync)
    }

    @MainActor
    func testContentsRebuildClearsDeletionApproval() async throws {
        let (model, _, _) = try syncModel(safari: safariSample())
        let identity = UUID()
        try await finishFirstSync(model, chrome: chromeSample(), installationID: identity)
        try await sendChrome(chromeSample(removing: ["9"]), to: model, .snapshot, installationID: identity)
        await model.syncContentsSettled()
        XCTAssertEqual(model.attention.first, .deletions(1))
        model.deletesApproved = true
        XCTAssertTrue(model.canApproveSync)
        XCTAssertFalse(model.contentsChangedSinceReview)
        try await sendChrome(chromeSample(other: [chromeLeaf("20", "New", "https://new.test/")], removing: ["9"]), to: model, .snapshot,
                             installationID: identity)
        await model.syncContentsSettled()
        XCTAssertEqual(Set(model.applyPlan?.sync?.safariEdits.map(\.kind) ?? []), [.added, .deleted])
        XCTAssertFalse(model.deletesApproved)
        XCTAssertTrue(model.contentsChangedSinceReview)
        XCTAssertFalse(model.canApproveSync)
        // Contents without deletions no longer need the notice.
        try await sendChrome(chromeSample(other: [chromeLeaf("20", "New", "https://new.test/")]), to: model, .snapshot, installationID: identity)
        await model.syncContentsSettled()
        XCTAssertEqual(model.applyPlan?.sync?.deletes, false)
        XCTAssertFalse(model.contentsChangedSinceReview)
    }

    @MainActor
    func testWindowPages() async throws {
        XCTAssertEqual(WindowPage.allCases, [.sync, .bookmarks, .history, .backups, .settings])
        let (model, _, _) = try syncModel(safari: safariSample())
        let identity = UUID()
        try await finishFirstSync(model, chrome: chromeSample(), installationID: identity)
        try await sendChrome(chromeSample(removing: ["9"]), to: model, installationID: identity)
        await model.syncContentsSettled()
        XCTAssertEqual(model.attention.first, .deletions(1))
        observePageRequests(model)
        model.performStatusLineAction()
        XCTAssertEqual(requestedPage, .sync)
    }

    @MainActor
    func testConflictSheetAdvancesToTheNextConflictAndClosesAfterTheLast() async throws {
        let (model, input, _) = try syncModel(safari: safariSample(menu: [safariLeaf("m1", "First", "https://first.test/"),
                                                                           safariLeaf("m2", "Second", "https://second.test/")]))
        let identity = UUID()
        try await finishFirstSync(model, chrome: chromeSample(other: [chromeLeaf("20", "First", "https://first.test/"),
                                                                     chromeLeaf("21", "Second", "https://second.test/", index: 1)]),
                                  installationID: identity)
        try safariSample(menu: [safariLeaf("m1", "Safari first", "https://first.test/"),
                                safariLeaf("m2", "Safari second", "https://second.test/")]).write(to: input)
        await model.refreshSafari()
        try await sendChrome(chromeSample(other: [chromeLeaf("20", "Chrome first", "https://first.test/"),
                                                  chromeLeaf("21", "Chrome second", "https://second.test/", index: 1)]),
                             to: model, .snapshot, installationID: identity)
        await model.syncContentsSettled()
        XCTAssertEqual(model.attention, [.conflicts(2)])
        XCTAssertEqual(SyncAttention.conflicts(2).sheet, .conflicts)
        let conflicts = try XCTUnwrap(model.applyPlan?.sync?.preview?.conflicts)
        XCTAssertEqual(conflicts.count, 2)

        model.openSheet(.conflicts)
        XCTAssertEqual(model.sheet, .conflicts)
        let first = try XCTUnwrap(model.conflictToChoose)
        XCTAssertEqual(first.id, conflicts[0].id)
        model.chooseConflict(first.id, browser: .chrome)
        XCTAssertEqual(model.sheet, .conflicts)
        let second = try XCTUnwrap(model.conflictToChoose)
        XCTAssertNotEqual(second.id, first.id)
        await model.syncContentsSettled()
        XCTAssertEqual(model.sheet, .conflicts)
        XCTAssertEqual(model.conflictToChoose?.id, second.id)
        model.chooseConflict(second.id, browser: .safari)
        XCTAssertNil(model.sheet)
        await model.syncContentsSettled()
        XCTAssertNil(model.sheet)
        XCTAssertNil(model.conflictToChoose)
    }

    @MainActor
    func testOpenConflictsByKindFiltersAndClosesWhenThatKindIsResolved() async throws {
        let (model, input, _) = try syncModel(safari: safariSample(menu: [safariLeaf("m1", "First", "https://first.test/"),
                                                                           safariLeaf("m2", "Second", "https://second.test/")]))
        let identity = UUID()
        try await finishFirstSync(model, chrome: chromeSample(other: [chromeLeaf("20", "First", "https://first.test/"),
                                                                     chromeLeaf("21", "Second", "https://second.test/", index: 1)]),
                                  installationID: identity)
        try safariSample(menu: [safariLeaf("m1", "Safari title", "https://first.test/"),
                                safariLeaf("m2", "Second", "https://safari-url.test/")]).write(to: input)
        await model.refreshSafari()
        try await sendChrome(chromeSample(other: [chromeLeaf("20", "Chrome title", "https://first.test/"),
                                                  chromeLeaf("21", "Second", "https://chrome-url.test/", index: 1)]),
                             to: model, .snapshot, installationID: identity)
        await model.syncContentsSettled()
        XCTAssertEqual(model.attention, [.conflicts(2)])

        model.openConflicts(kind: .url)
        XCTAssertEqual(model.sheet, .conflicts)
        XCTAssertEqual(model.conflictKindFilter, .url)
        let urlConflict = try XCTUnwrap(model.conflictToChoose)
        XCTAssertEqual(urlConflict.id.kind, .url)

        model.chooseConflict(urlConflict.id, browser: .safari)
        XCTAssertNil(model.sheet)
        XCTAssertNil(model.conflictKindFilter)
        await model.syncContentsSettled()
        XCTAssertEqual(model.attention, [.conflicts(1)])

        model.openConflicts()
        XCTAssertEqual(model.sheet, .conflicts)
        XCTAssertNil(model.conflictKindFilter)
        let titleConflict = try XCTUnwrap(model.conflictToChoose)
        XCTAssertEqual(titleConflict.id.kind, .title)
        model.chooseConflict(titleConflict.id, browser: .chrome)
        XCTAssertNil(model.sheet)
    }

    @MainActor
    func testSheetOpensOnlyWithItsItemAndClosesWhenTheItemLeaves() async throws {
        let (model, _, _) = try syncModel(safari: safariSample())
        let identity = UUID()
        await model.refreshSafari()
        try await sendChrome(chromeSample(), to: model, .snapshot, installationID: identity)
        await model.syncContentsSettled()
        XCTAssertEqual(model.attention, [.firstSync])
        XCTAssertEqual(SyncAttention.firstSync.sheet, .contents)
        model.openSheet(.contents)
        XCTAssertEqual(model.sheet, .contents)
        model.sheet = nil
        await model.approveSync()
        let finished = try await sendChrome(chromeSample(), to: model, installationID: identity)
        XCTAssertEqual(finished.syncPhase, .synced)
        await model.syncContentsSettled()

        XCTAssertEqual(model.applyPlan?.sync?.deletes, false)
        model.openSheet(.deletions)
        XCTAssertNil(model.sheet)
        try await sendChrome(chromeSample(removing: ["9"]), to: model, .snapshot, installationID: identity)
        await model.syncContentsSettled()
        XCTAssertEqual(model.attention.first, .deletions(1))
        XCTAssertEqual(SyncAttention.deletions(1).sheet, .deletions)
        model.openSheet(.deletions)
        XCTAssertEqual(model.sheet, .deletions)
        try await sendChrome(chromeSample(), to: model, .snapshot, installationID: identity)
        await model.syncContentsSettled()
        XCTAssertNotNil(model.applyPlan)
        XCTAssertEqual(model.applyPlan?.sync?.deletes, false)
        XCTAssertNil(model.sheet)
    }

    @MainActor
    func testUncertainCreateSheetClosesOnceTheFindingsAreRecorded() async throws {
        let (model, _, _) = try syncModel(safari: safariSample(menu: [safariLeaf("safari-only", "Safari only", "https://safari-only.test/")]))
        let identity = UUID()
        let chrome = try chromeSample()
        try await approveFirstSync(model, chrome: chrome, installationID: identity)
        let dispatched = try await sendChrome(chrome, to: model, installationID: identity)
        let create = try XCTUnwrap(dispatched.command)
        try await sendChrome(chrome, to: model, installationID: identity, attempt: ApplyAttempt(operationID: create.operationID, phase: "create"))
        XCTAssertEqual(model.attention, [.uncertainCreate])
        XCTAssertEqual(SyncAttention.uncertainCreate.sheet, .uncertainCreate)
        model.openSheet(.uncertainCreate)
        XCTAssertEqual(model.sheet, .uncertainCreate)
        let run = try XCTUnwrap(model.applyHistory.first { $0.status == "prepared" })
        await model.closeUncertainCreate(runID: run.id, operationID: create.operationID, finding: "Found the item and kept it.")
        XCTAssertNil(model.actionError)
        XCTAssertNil(model.sheet)
    }

    @MainActor
    func testSheetStaysOpenWhenAPollRebuildsTheContents() async throws {
        let (model, _, _) = try syncModel(safari: safariSample())
        let identity = UUID()
        try await finishFirstSync(model, chrome: chromeSample(), installationID: identity)
        try await sendChrome(chromeSample(removing: ["9"]), to: model, installationID: identity)
        await model.syncContentsSettled()
        model.openSheet(.deletions)
        XCTAssertEqual(model.sheet, .deletions)
        // The check accepts the new Chrome read while it is applying, which drops the contents until it ends.
        let response = try await sendChrome(chromeSample(other: [chromeLeaf("20", "New", "https://new.test/")], removing: ["9"]),
                                            to: model, installationID: identity)
        XCTAssertEqual(response.syncPhase, .waitingForApproval)
        XCTAssertEqual(model.sheet, .deletions)
        await model.syncContentsSettled()
        XCTAssertEqual(model.sheet, .deletions)
        XCTAssertEqual(model.applyPlan?.sync?.deletes, true)
    }

    @MainActor
    func testSheetClosesWhenTheContentsWillNotBeRebuilt() async throws {
        let (paused, _, _) = try syncModel(safari: safariSample())
        let pausedIdentity = UUID()
        try await finishFirstSync(paused, chrome: chromeSample(), installationID: pausedIdentity)
        try await sendChrome(chromeSample(removing: ["9"]), to: paused, .snapshot, installationID: pausedIdentity)
        await paused.syncContentsSettled()
        paused.openSheet(.deletions)
        XCTAssertEqual(paused.sheet, .deletions)
        await paused.setPaused(true)
        XCTAssertNil(paused.sheet)

        let (stale, _, _) = try syncModel(safari: safariSample())
        let staleIdentity = UUID()
        try await finishFirstSync(stale, chrome: chromeSample(), installationID: staleIdentity)
        try await sendChrome(chromeSample(removing: ["9"]), to: stale, .snapshot, installationID: staleIdentity)
        await stale.syncContentsSettled()
        stale.openSheet(.deletions)
        XCTAssertEqual(stale.sheet, .deletions)
        stale.expireChrome(now: Date().addingTimeInterval(301))
        XCTAssertNil(stale.sheet)
    }

    @MainActor
    func testStableReadDoesNotRebuildTheContents() async throws {
        let (model, _, _) = try syncModel(safari: safariSample())
        let identity = UUID()
        await model.refreshSafari()
        try await sendChrome(chromeSample(), to: model, .snapshot, installationID: identity)
        await model.syncContentsSettled()
        let planID = try XCTUnwrap(model.applyPlan?.id)
        await model.refreshSafari()
        try await sendChrome(chromeSample(), to: model, .snapshot, installationID: identity)
        XCTAssertFalse(model.buildingSyncContents)
        XCTAssertEqual(model.applyPlan?.id, planID)
        // A read that changes the bookmarks makes new contents.
        try await sendChrome(chromeSample(other: [chromeLeaf("20", "New", "https://new.test/")]), to: model, .snapshot, installationID: identity)
        await model.syncContentsSettled()
        XCTAssertNotNil(model.applyPlan)
        XCTAssertNotEqual(model.applyPlan?.id, planID)
    }

    @MainActor
    func testNoContentsAreBuiltWhileAnApprovedSyncIsPending() async throws {
        let (model, _, _) = try syncModel(safari: safariSample())
        let identity = UUID()
        try await approveFirstSync(model, chrome: chromeSample(), installationID: identity)
        try await sendChrome(chromeSample(other: [chromeLeaf("20", "New", "https://new.test/")]), to: model, .snapshot, installationID: identity)
        await model.refreshSafari()
        XCTAssertFalse(model.buildingSyncContents)
        await model.syncContentsSettled()
        XCTAssertNil(model.applyPlan)
        XCTAssertNil(model.syncFailure)
        let events = try XCTUnwrap(model.syncEvents).entries().map(\.event)
        XCTAssertFalse(events.contains { event in
            guard case .error(let activity, _) = event else { return false }
            return activity == .preview || activity == .sync
        })
    }

    @MainActor
    func testDeletionsNeedExplicitApproval() async throws {
        let (model, _, _) = try syncModel(safari: safariSample())
        let identity = UUID()
        try await finishFirstSync(model, chrome: chromeSample(), installationID: identity)
        try await sendChrome(chromeSample(removing: ["9"]), to: model, .snapshot, installationID: identity)
        await model.syncContentsSettled()
        XCTAssertTrue(model.needsSyncReview)
        XCTAssertFalse(model.canApproveSync)
        await model.approveSync()
        XCTAssertEqual(model.applyHistory.first?.status, "complete")
        model.deletesApproved = true
        XCTAssertEqual(model.attention, [.reviewChanges])
        XCTAssertTrue(model.canApproveSync)
        await model.approveSync()
        XCTAssertEqual(model.applyHistory.first?.status, "prepared")
        XCTAssertEqual(model.applyHistory.first?.sync?.safariEdits.map(\.kind), [.deleted])
    }

    @MainActor
    func testManualBackupBeforeFirstSyncKeepsBothReadsIncludingExcludedItems() async throws {
        let original = try safariSample(menu: [safariLeaf("private", "Private", "https://private.test/")])
        let (model, input, _) = try syncModel(safari: original)
        let identity = UUID()
        await model.refreshSafari()
        XCTAssertFalse(model.hasFreshReads)
        try await sendChrome(chromeSample(), to: model, .snapshot, installationID: identity)
        await model.syncContentsSettled()
        _ = await model.editIgnoreRule(try .init(pattern: "https://private.test/"), adding: true)
        await model.syncContentsSettled()
        XCTAssertEqual(model.syncScopeCounts?.excluded, 1)
        let before = model.chrome.observation?.current
        await model.saveCopy()
        let backup = try XCTUnwrap(model.backups.first)
        XCTAssertEqual(model.lastManualBackup?.id, backup.id)
        XCTAssertEqual(model.lastManualBackup?.createdAt, backup.createdAt)
        XCTAssertFalse(model.savingBackup)

        // A newer read leaves the saved backup as it was.
        try await sendChrome(chromeSample(other: [chromeLeaf("90", "Later", "https://later.test/")]), to: model, .snapshot, installationID: identity)
        await model.syncContentsSettled()
        let folder = try store().exportBackup(.manual(backup.id), to: directory)
        XCTAssertEqual(Set(try FileManager.default.contentsOfDirectory(atPath: folder.path)),
                       ["safari.html", "chrome.html", "safari.json", "chrome.json"])
        let html = try String(contentsOf: folder.appendingPathComponent("safari.html"), encoding: .utf8)
        XCTAssertTrue(html.contains("https://private.test/"))
        let saved = try JSONDecoder().decode(BrowserSnapshot.self, from: Data(contentsOf: folder.appendingPathComponent("chrome.json")))
        XCTAssertEqual(saved, before)
        XCTAssertNotEqual(saved.nodes, model.chrome.observation?.current.nodes)
        XCTAssertTrue(model.applyHistory.isEmpty)
        XCTAssertEqual(try Data(contentsOf: input), original)

        model.expireChrome(now: Date().addingTimeInterval(301))
        XCTAssertFalse(model.hasFreshReads)
    }

    @MainActor
    func testPausedCopyReadsSafariAgainBeforeSaving() async throws {
        let (model, input, _) = try syncModel(safari: safariSample())
        let identity = UUID()
        try await finishFirstSync(model, chrome: chromeSample(), installationID: identity)
        await model.setSyncOn(false)
        await model.checkContentsWhilePaused()
        try await sendChrome(chromeSample(), to: model, installationID: identity)
        await model.syncContentsSettled()

        try safariSample(menu: [safariLeaf("new", "Restored", "https://restored.test/")]).write(to: input)
        let chrome = try chromeSample(other: [chromeLeaf("90", "Restored", "https://restored.test/")])
        try await sendChrome(chrome, to: model, installationID: identity)
        await model.syncContentsSettled()
        await model.saveCopy()
        let backups = model.backups
        let folder = try store().exportBackup(.manual(XCTUnwrap(backups.first).id), to: directory)
        for name in ["safari.html", "chrome.html"] {
            let html = try String(contentsOf: folder.appendingPathComponent(name), encoding: .utf8)
            XCTAssertTrue(html.contains("https://restored.test/"), name)
        }
        XCTAssertTrue(model.paused)
        XCTAssertNotNil(model.lastManualBackup)

        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: input.path)
        await model.saveCopy()
        XCTAssertNil(model.lastManualBackup)
        XCTAssertFalse(model.savingBackup)
        XCTAssertNotNil(model.actionError)
        XCTAssertEqual(model.backups.map(\.id), backups.map(\.id))
        XCTAssertFalse(model.hasFreshReads)
    }

    @MainActor
    func testManualBackupSavesInStoreListsWithAutomaticBackupsAndDeletes() async throws {
        let (model, _, _) = try syncModel(safari: safariSample())
        let identity = UUID()
        try await finishFirstSync(model, chrome: chromeSample(), installationID: identity)
        XCTAssertEqual(model.backups.count, 1)
        XCTAssertEqual(model.backups.first?.origin, .beforeSync)

        await model.saveCopy()
        XCTAssertEqual(model.backups.count, 2)
        let manual = try XCTUnwrap(model.backups.first)
        XCTAssertEqual(manual.origin, .manual)
        XCTAssertEqual(model.backups.last?.origin, .beforeSync)

        let loadedValue = await model.loadBackup(manual)
        let loaded = try XCTUnwrap(loadedValue)
        XCTAssertEqual(loaded.safari.nodes.count, manual.safariCount)
        XCTAssertEqual(loaded.chrome.nodes.count, manual.chromeCount)

        let exported = try store().exportBackup(.manual(manual.id), to: directory)
        XCTAssertEqual(Set(try FileManager.default.contentsOfDirectory(atPath: exported.path)),
                       ["safari.html", "chrome.html", "safari.json", "chrome.json"])

        await model.deleteBackup(manual)
        XCTAssertNil(model.lastManualBackup)
        XCTAssertEqual(model.backups.count, 1)
        XCTAssertEqual(model.backups.first?.origin, .beforeSync)
    }

    @MainActor
    func testRestoreFromBackupPreviewsDiffAndAppliesSafely() async throws {
        let initialSafari = try safariSample(menu: [safariLeaf("orig", "Original", "https://original.test/")])
        let initialChrome = try chromeSample(other: [chromeLeaf("80", "Original", "https://original.test/")])
        let (model, input, _) = try syncModel(safari: initialSafari)
        let identity = UUID()
        try await finishFirstSync(model, chrome: initialChrome, installationID: identity)

        await model.saveCopy()
        let backup = try XCTUnwrap(model.backups.first { $0.origin == .manual })

        // No differences when restoring the current state.
        let noopPlan = try await model.previewRestore(from: backup, source: .safari)
        XCTAssertTrue(try XCTUnwrap(noopPlan.sync?.safariEdits).isEmpty)
        XCTAssertTrue(try XCTUnwrap(noopPlan.sync?.chromeEdits).isEmpty)

        // Mutate both browsers after taking the backup.
        try safariSample(menu: [safariLeaf("changed", "Changed", "https://changed.test/")]).write(to: input)
        await model.refreshSafari()
        let changedChrome = try chromeSample(other: [chromeLeaf("90", "Changed", "https://changed.test/")])
        _ = try await sendChrome(changedChrome, to: model, installationID: identity)
        await model.syncContentsSettled()

        let restorePlan = try await model.previewRestore(from: backup, source: .safari)
        XCTAssertTrue(restorePlan.held.isEmpty)
        let batch = try XCTUnwrap(restorePlan.sync)
        XCTAssertTrue(batch.safariEdits.contains { $0.kind == .added && $0.after?.url == "https://original.test/" })
        XCTAssertTrue(batch.safariEdits.contains { $0.kind == .deleted && $0.before?.url == "https://changed.test/" })
        XCTAssertTrue(batch.chromeEdits.contains { $0.kind == .added && $0.after?.url == "https://original.test/" })
        XCTAssertTrue(batch.chromeEdits.contains { $0.kind == .deleted && $0.before?.url == "https://changed.test/" })

        let countBeforeApply = model.backups.count
        observePageRequests(model)
        try await model.approveRestore(restorePlan)
        XCTAssertEqual(requestedPage, .sync)
        XCTAssertNotNil(model.approvedRun)
        // Approving a restore saves a pre-sync automatic backup of the current state.
        XCTAssertEqual(model.backups.count, countBeforeApply + 1)
    }

    /// A model in sync, with a backup of both browsers. Each holds the same four links in Bookmarks Menu / Other Bookmarks,
    /// enough that losing them together waits for confirmation while losing one does not.
    @MainActor
    private func syncedModelWithBackup() async throws
        -> (model: PreviewModel, input: URL, chrome: Data, identity: UUID, backup: BackupRecord) {
        let (model, input, _) = try syncModel(safari: safariSample(menu: backupLinks.map { safariLeaf("s-\($0)", $0, "https://\($0).test/") }))
        let identity = UUID()
        let chrome = try chromeSample(other: backupLinks.enumerated().map { chromeLeaf("c-\($1)", $1, "https://\($1).test/", index: $0) })
        try await finishFirstSync(model, chrome: chrome, installationID: identity)
        await model.saveCopy()
        return (model, input, chrome, identity, try XCTUnwrap(model.backups.first { $0.origin == .manual }))
    }

    private let backupLinks = ["one", "two", "three", "four"]
    private var backupURLs: Set<String> { Set(backupLinks.map { "https://\($0).test/" }) }

    /// The URLs of the bookmarks in Safari's Bookmarks Menu.
    private func safariMenuURLs(_ file: URL) throws -> Set<String> {
        let nodes = try SafariReader.read(file).nodes
        let menu = try XCTUnwrap(nodes.first { $0.title == "BookmarksMenu" })
        return Set(nodes.filter { $0.parentID == menu.externalID }.compactMap(\.url))
    }

    @MainActor
    func testRestorePreviewComparesWithTheSafariReadWaitingForConfirmation() async throws {
        let (model, input, _, _, backup) = try await syncedModelWithBackup()
        let trusted = try store().observation(for: SourceKey(source: .safari, profile: "default"))?.current
        try safariSample().write(to: input)
        await model.refreshSafari()
        let pending = try XCTUnwrap(model.pendingDrop(for: .safari))
        XCTAssertNil(model.restoreBlocker)

        let plan = try await model.previewRestore(from: backup, source: .safari)
        let batch = try XCTUnwrap(plan.sync)
        XCTAssertEqual(batch.safariEdits.map(\.kind), [.added, .added, .added, .added])
        XCTAssertEqual(Set(batch.safariEdits.compactMap(\.after?.url)), backupURLs)
        XCTAssertTrue(batch.chromeEdits.isEmpty)
        XCTAssertEqual(model.pendingDrop(for: .safari)?.drop.id, pending.drop.id)
        XCTAssertEqual(try store().observation(for: SourceKey(source: .safari, profile: "default"))?.current, trusted)

        // A read that failed has no contents to compare the backup with.
        try Data("not a plist".utf8).write(to: input)
        await model.refreshSafari()
        XCTAssertNil(model.pendingDrop(for: .safari))
        XCTAssertNotNil(model.restoreBlocker)
    }

    @MainActor
    func testApprovingARestoreAcceptsTheWaitingSafariReadAndBringsItsItemsBack() async throws {
        let (model, input, chrome, identity, backup) = try await syncedModelWithBackup()
        try safariSample().write(to: input)
        await model.refreshSafari()
        let drop = try XCTUnwrap(model.pendingDrop(for: .safari)).drop

        try await model.approveRestore(model.previewRestore(from: backup, source: .safari))
        XCTAssertNil(model.pendingDrop(for: .safari))
        XCTAssertFalse(model.needsAttention)
        XCTAssertNotNil(model.approvedRun)
        let previous = directory.appendingPathComponent("Acquisition Backups/Safari-\(drop.id.uuidString).html")
        let html = try String(contentsOf: previous, encoding: .utf8)
        for url in backupURLs { XCTAssertTrue(html.contains(url)) }
        XCTAssertEqual(try XCTUnwrap(model.syncEvents).entries().prefix(2).map(\.event), [.approved, .acquisitionConfirmed(.safari)])

        let written = try await sendChrome(chrome, to: model, installationID: identity)
        XCTAssertEqual(written.syncPhase, .waitingForChrome)
        XCTAssertEqual(try safariMenuURLs(input), backupURLs)
        let finished = try await sendChrome(chrome, to: model, installationID: identity)
        XCTAssertEqual(finished.syncPhase, .synced)
    }

    @MainActor
    func testApprovingARestoreAcceptsTheWaitingChromeReadAndCreatesItsItemsAgain() async throws {
        let (model, _, _, identity, backup) = try await syncedModelWithBackup()
        let reduced = try chromeSample()
        let held = try await sendChrome(reduced, to: model, installationID: identity)
        XCTAssertEqual(held.syncPhase, .acquisitionReview)
        XCTAssertNil(model.restoreBlocker)

        let plan = try await model.previewRestore(from: backup, source: .chrome)
        let batch = try XCTUnwrap(plan.sync)
        XCTAssertEqual(batch.chromeEdits.map(\.kind), [.added, .added, .added, .added])
        XCTAssertEqual(Set(batch.chromeEdits.compactMap(\.after?.url)), backupURLs)
        XCTAssertTrue(batch.safariEdits.isEmpty)
        XCTAssertNotNil(model.pendingDrop(for: .chrome))
        try await model.approveRestore(plan)
        XCTAssertNil(model.pendingDrop(for: .chrome))
        XCTAssertFalse(model.needsAttention)

        let next = try await sendChrome(reduced, to: model, installationID: identity)
        XCTAssertEqual(next.command?.phase, "create")
        XCTAssertEqual(next.command?.parentID, "2")
        XCTAssertEqual(next.command?.url, "https://one.test/")
    }

    @MainActor
    func testApprovingARestoreAcceptsTheWaitingReadsOfBothBrowsers() async throws {
        let (model, input, _, identity, backup) = try await syncedModelWithBackup()
        try await sendChrome(chromeSample(), to: model, installationID: identity)
        try safariSample().write(to: input)
        await model.refreshSafari()
        let waiting = BrowserSource.allCases.filter { model.pendingDrop(for: $0) != nil }
        XCTAssertEqual(waiting, [.safari, .chrome])

        let plan = try await model.previewRestore(from: backup, source: .safari)
        XCTAssertEqual(plan.sync?.safariEdits.map(\.kind), [.added, .added, .added, .added])
        XCTAssertEqual(plan.sync?.chromeEdits.map(\.kind), [.added, .added, .added, .added])
        try await model.approveRestore(plan)
        XCTAssertFalse(model.needsAttention)
        XCTAssertNotNil(model.approvedRun)

        let written = try await sendChrome(chromeSample(), to: model, installationID: identity)
        XCTAssertEqual(written.syncPhase, .waitingForChrome)
        XCTAssertEqual(try safariMenuURLs(input), backupURLs)
        let next = try await sendChrome(chromeSample(), to: model, installationID: identity)
        XCTAssertEqual(next.command?.url, "https://one.test/")
    }

    @MainActor
    func testRestoreGoesOnWhenTheSameDropWithANewItemIsReadAgain() async throws {
        let (model, input, chrome, identity, backup) = try await syncedModelWithBackup()
        try safariSample(menu: [safariLeaf("s-new", "New", "https://new.test/")]).write(to: input)
        await model.refreshSafari()
        XCTAssertNotNil(model.pendingDrop(for: .safari))
        let plan = try await model.previewRestore(from: backup, source: .safari)

        // The scheduled read finds the same contents while the person looks at the preview.
        await model.refreshSafari()
        XCTAssertNotNil(model.pendingDrop(for: .safari))
        try await model.approveRestore(plan)
        let written = try await sendChrome(chrome, to: model, installationID: identity)
        XCTAssertEqual(written.syncPhase, .waitingForChrome)
        XCTAssertEqual(try safariMenuURLs(input), backupURLs)
        let finished = try await sendChrome(chrome, to: model, installationID: identity)
        XCTAssertEqual(finished.syncPhase, .synced)
    }

    @MainActor
    func testRestoreIsRefusedWhenBookmarksChangedAfterThePreview() async throws {
        let (model, input, _, _, backup) = try await syncedModelWithBackup()
        func assertRefused(_ plan: ApplyPlan, line: UInt = #line) async {
            do {
                try await model.approveRestore(plan)
                XCTFail("A preview of other contents must not be approved", line: line)
            } catch { XCTAssertEqual((error as? ApplyError)?.logReason, .superseded, "Unexpected error: \(error)", line: line) }
            XCTAssertNil(model.approvedRun, line: line)
        }
        let kept = backupLinks.dropLast().map { safariLeaf("s-\($0)", $0, "https://\($0).test/") }
        try safariSample(menu: kept).write(to: input)
        await model.refreshSafari()
        XCTAssertTrue(model.hasFreshReads)
        let beforeDrop = try await model.previewRestore(from: backup, source: .safari)

        try safariSample().write(to: input)
        await model.refreshSafari()
        XCTAssertNotNil(model.pendingDrop(for: .safari))
        await assertRefused(beforeDrop)
        XCTAssertNotNil(model.pendingDrop(for: .safari), "A read the preview did not show stays unconfirmed")

        let duringDrop = try await model.previewRestore(from: backup, source: .safari)
        try safariSample(menu: [safariLeaf("s-new", "New", "https://new.test/")]).write(to: input)
        await model.refreshSafari()
        await assertRefused(duringDrop)
        XCTAssertNotNil(model.pendingDrop(for: .safari))

        try safariSample(menu: kept).write(to: input)
        await model.refreshSafari()
        XCTAssertTrue(model.hasFreshReads)
        await assertRefused(duringDrop)
        try await model.approveRestore(beforeDrop)
        XCTAssertNotNil(model.approvedRun, "The same contents as in the preview can still be approved")
    }

    @MainActor
    func testRestoreThatCannotBeSavedLeavesTheDropWaitingForConfirmation() async throws {
        let (model, input, _, _, backup) = try await syncedModelWithBackup()
        let trusted = try store().observation(for: SourceKey(source: .safari, profile: "default"))?.current
        try safariSample().write(to: input)
        await model.refreshSafari()
        let plan = try await model.previewRestore(from: backup, source: .safari)
        try await DatabaseQueue(path: directory.appendingPathComponent("observations.sqlite").path).write {
            try $0.execute(sql: "CREATE TRIGGER full BEFORE INSERT ON apply_backups BEGIN SELECT RAISE(ABORT, 'full'); END")
        }

        do {
            try await model.approveRestore(plan)
            XCTFail("A restore needs its backup")
        } catch {}
        XCTAssertNil(model.approvedRun)
        XCTAssertNotNil(model.pendingDrop(for: .safari))
        XCTAssertEqual(try store().observation(for: SourceKey(source: .safari, profile: "default"))?.current, trusted)
        XCTAssertFalse(try XCTUnwrap(model.syncEvents).entries().contains { $0.event == .acquisitionConfirmed(.safari) })
    }

    @MainActor
    func testRestorePreviewIsRefusedWhenTheSyncedChromeFoldersDisappeared() async throws {
        let (model, _, _) = try syncModel(safari: safariSample())
        let identity = UUID()
        try await finishFirstSync(model, chrome: chromeSample(extraRoots: chromeAccountRoots()), installationID: identity)
        await model.saveCopy()
        let backup = try XCTUnwrap(model.backups.first { $0.origin == .manual })
        let held = try await sendChrome(chromeSample(), to: model, installationID: identity)
        XCTAssertEqual(held.syncPhase, .acquisitionReview)
        do {
            _ = try await model.previewRestore(from: backup, source: .chrome)
            XCTFail("The folders to restore into are gone")
        } catch { XCTAssertEqual((error as? ApplyError)?.logReason, .chromeRootsChanged, "Unexpected error: \(error)") }
        XCTAssertNotNil(model.pendingDrop(for: .chrome))
    }

    @MainActor
    func testPausedContentsAreBuiltOnRequestWithRecoveryIDsAndNoApproval() async throws {
        let (model, _, _) = try syncModel(safari: safariSample())
        let identity = UUID()
        try await finishFirstSync(model, chrome: chromeSample(), installationID: identity)
        await model.setSyncOn(false)
        XCTAssertFalse(model.hasFreshReads)
        // Guide B returns to Chrome under a new ID, as after restoring Chrome bookmarks from a backup.
        let restored = try chromeSample(other: [chromeLeaf("90", "Guide B", "https://bookmarkbridge.example/guide#part")], removing: ["9"])
        let response = try await sendChrome(restored, to: model, installationID: identity)
        XCTAssertEqual(response.syncPhase, .paused)
        XCTAssertTrue(model.chrome.canPreview)
        await model.syncContentsSettled()
        XCTAssertNil(model.applyPlan)
        XCTAssertFalse(model.hasFreshReads, "Safari has not been read since pausing")
        await model.checkContentsWhilePaused()
        await model.syncContentsSettled()
        XCTAssertTrue(model.paused)
        XCTAssertTrue(model.hasFreshReads)
        XCTAssertNotNil(model.applyPlan)
        let changes = try XCTUnwrap(model.recoveryIDChanges)
        XCTAssertEqual(Set(changes.map { "\($0.browser.rawValue):\($0.externalID):\($0.observed)" }), ["chrome:9:false", "chrome:90:true"])
        XCTAssertFalse(model.canApproveSync)
        await model.approveSync()
        XCTAssertEqual(model.applyHistory.first?.status, "complete")
    }

    @MainActor
    func testApprovedSyncShowsItIsWaitingAndCanBeCancelled() async throws {
        let (model, _, _) = try syncModel(safari: safariSample())
        try await approveFirstSync(model, chrome: chromeSample(other: [chromeLeaf("20", "Chrome only", "https://chrome-only.test/")]),
                                   installationID: UUID())
        XCTAssertNil(model.applyPlan)
        XCTAssertTrue(model.syncInProgress)
        XCTAssertEqual(model.statusLine, String(localized: "Syncing…"))
        XCTAssertFalse(model.needsAttention)
        await model.cancelSync()
        await model.syncContentsSettled()
        XCTAssertEqual(model.applyHistory.first?.status, "held")
        XCTAssertEqual(model.applyPlan?.sync?.initial, true)
        XCTAssertEqual(model.attention, [.firstSync])
    }

    @MainActor
    func testContentsAreRebuiltWhenInputsChangeDuringABuild() async throws {
        let (model, _, _) = try syncModel(safari: safariSample())
        let identity = UUID()
        try await finishFirstSync(model, chrome: chromeSample(), installationID: identity)
        var built: [[String]] = []
        let recording = model.$applyPlan.dropFirst().compactMap { $0 }.sink { built.append($0.sync?.safariEdits.compactMap(\.after?.title) ?? []) }
        defer { recording.cancel() }
        try await sendChrome(chromeSample(other: [chromeLeaf("20", "Older", "https://older.test/")]), to: model, .snapshot, installationID: identity)
        // The contents from the older read are still being made when the newer read arrives.
        XCTAssertTrue(model.buildingSyncContents)
        try await sendChrome(chromeSample(other: [chromeLeaf("21", "Newer", "https://newer.test/")]), to: model, .snapshot, installationID: identity)
        await model.syncContentsSettled()
        XCTAssertEqual(model.applyPlan?.sync?.safariEdits.compactMap(\.after?.title), ["Newer"])
        XCTAssertEqual(built, [["Newer"]])
        // Changes that need no approval sync at Chrome's next check, so the browsers are not reported as matching meanwhile.
        XCTAssertFalse(model.needsSyncReview)
        XCTAssertFalse(model.bothBrowsersMatch)
        XCTAssertEqual(model.statusLine, String(localized: "Syncing…"))
        XCTAssertEqual(model.syncState, .syncing)
        let events = try XCTUnwrap(model.syncEvents).entries().map(\.event)
        XCTAssertFalse(events.contains { event in
            guard case .error(let activity, let reason) = event else { return false }
            return activity == .preview || activity == .sync || reason == .superseded
        })
    }

    @MainActor
    func testPausedContentsAppearOnceChromeIsReadAgain() async throws {
        let (model, _, _) = try syncModel(safari: safariSample())
        let identity = UUID()
        try await finishFirstSync(model, chrome: chromeSample(), installationID: identity)
        await model.setSyncOn(false)
        await model.checkContentsWhilePaused()
        await model.syncContentsSettled()
        // Pausing marks the Chrome read stale, so the contents wait for Chrome's next read.
        XCTAssertNil(model.applyPlan)
        XCTAssertTrue(model.pausedContentsWaitForChrome)
        try await sendChrome(chromeSample(other: [chromeLeaf("20", "New", "https://new.test/")]), to: model, installationID: identity)
        await model.syncContentsSettled()
        XCTAssertEqual(model.applyPlan?.sync?.safariEdits.compactMap(\.after?.title), ["New"])
        XCTAssertFalse(model.pausedContentsWaitForChrome)
        XCTAssertFalse(model.canApproveSync)
        await model.setSyncOn(true)
        XCTAssertFalse(model.pausedContentsRequested)
    }

    @MainActor
    func testContentsFailureHidesApprovalsFromTheLastSyncCheck() async throws {
        let (model, _, _) = try syncModel(safari: safariSample())
        let identity = UUID()
        try await finishFirstSync(model, chrome: chromeSample(), installationID: identity)
        let deleted = try await sendChrome(chromeSample(removing: ["9"]), to: model, installationID: identity)
        XCTAssertEqual(deleted.syncPhase, .waitingForApproval)
        let mobile: [String: Any] = ["id": "3", "title": "Mobile Bookmarks", "parentId": "0", "index": 2, "folderType": "mobile",
                                     "children": [chromeLeaf("8", "Copy of Guide A", "https://bookmarkbridge.example/guide?lang=en", parent: "3")]]
        // A read alone, without a sync check, leaves the check's request to approve the deletion in place.
        try await sendChrome(chromeSample(removing: ["8", "9"], extraRoots: [mobile]), to: model, .snapshot, installationID: identity)
        await model.syncContentsSettled()
        let reason = String(localized: "A synced item in \(BrowserSource.chrome.label) moved outside the synced bookmarks.")
        XCTAssertEqual(model.syncFailure?.message, reason)
        XCTAssertEqual(model.attention, [.syncStopped(reason: reason)])
    }

    @MainActor
    func testHistoryGroupsEventsUnderTheirSync() async throws {
        let (model, _, _) = try syncModel(safari: safariSample())
        try await finishFirstSync(model, chrome: chromeSample(), installationID: UUID())
        await model.setSyncOn(false)
        let plan = try XCTUnwrap(model.applyHistory.first)
        let rows = model.historyRows(try XCTUnwrap(model.syncEvents).entries())
        guard rows.count == 3, case .event(let paused, 1, _) = rows[0], case .sync(let planID, _, let status, let events) = rows[1],
              case .event(let enabled, 1, _) = rows[2] else { return XCTFail("Unexpected history rows: \(rows)") }
        XCTAssertEqual(paused.event, .paused)
        XCTAssertEqual(planID, plan.id)
        XCTAssertEqual(status, .synced)
        XCTAssertEqual(events.map(\.event), [.approved, .completed])
        XCTAssertEqual(enabled.event, .syncEnabled)
        XCTAssertEqual(rows.map(\.date), rows.map(\.date).sorted(by: >))
    }

    @MainActor
    func testOnlyFailedReadsAreRecordedAndListed() async throws {
        let (model, input, _) = try syncModel(safari: safariSample())
        let identity = UUID()
        let log = try XCTUnwrap(model.syncEvents)
        await model.refreshSafari()
        try await sendChrome(chromeSample(), to: model, .ping, installationID: identity)
        try await sendChrome(chromeSample(), to: model, .snapshot, installationID: identity)
        XCTAssertTrue(model.safari.canPreview)
        XCTAssertTrue(model.chrome.canPreview)
        await model.syncContentsSettled()
        // The reads leave nothing; the first sync the app then prepares is what History lists.
        let prepared = try XCTUnwrap(log.entries().first)
        XCTAssertEqual(try log.entries().map(\.event), [.syncEnabled])

        try Data("not a property list".utf8).write(to: input)
        await model.refreshSafari()
        let failure = try XCTUnwrap(log.entries().first)
        guard case .error(.safariAcquisition, _) = failure.event else { return XCTFail("Unexpected event: \(failure.event)") }
        // Logs saved by earlier versions still hold successful reads, which History leaves out.
        log.record(.acquiring(.chrome))
        log.record(.acquired(.chrome, count: 3))
        XCTAssertEqual(model.historyRows(try log.entries()), [.event(failure, count: 1, firstAt: failure.date),
                                                              .event(prepared, count: 1, firstAt: prepared.date)])
    }

    @MainActor
    func testHistoryLabelsCancelledAndStoppedSyncsAndKeepsOrphanEvents() async throws {
        let (model, _, _) = try syncModel(safari: safariSample())
        let identity = UUID()
        try await approveFirstSync(model, chrome: chromeSample(), installationID: identity)
        let cancelled = try XCTUnwrap(model.applyHistory.first).id
        await model.cancelSync()
        await model.syncContentsSettled()

        // Another copy of the app storage changes the exclusion rules, so approving the contents the model holds fails.
        let other = try SyncCoordinator(url: directory.appendingPathComponent("observations.sqlite"))
        _ = try await other.updateIgnoreRules([try SyncIgnoreRule(pattern: "*.example.com")], for: XCTUnwrap(model.scope))
        let unsaved = try XCTUnwrap(model.applyPlan).id
        await model.approveSync()
        XCTAssertNotNil(model.actionError)

        await model.restoreApplyState()
        await model.syncContentsSettled()
        await model.approveSync()
        let stopped = try XCTUnwrap(model.applyHistory.first { $0.status == "prepared" }).id
        // Chrome changes after the contents were made, so the approved sync stops instead of syncing.
        let response = try await sendChrome(chromeSample(other: [chromeLeaf("20", "New", "https://new.test/")]), to: model,
                                            installationID: identity)
        XCTAssertEqual(response.syncPhase, .review)

        let rows = model.historyRows(try XCTUnwrap(model.syncEvents).entries())
        let statuses = Dictionary(uniqueKeysWithValues: rows.compactMap { row -> (UUID, SyncHistoryStatus)? in
            guard case .sync(let id, _, let status, _) = row else { return nil }
            return (id, status)
        })
        XCTAssertEqual(statuses, [cancelled: .cancelled, stopped: .stopped])
        XCTAssertTrue(rows.contains { row in
            guard case .event(let entry, _, _) = row else { return false }
            return entry.planID == unsaved && entry.event == .error(.approval, .scopeChanged)
        })
    }

    @MainActor
    func testHistoryCollapsesRepeatedEvents() async throws {
        let model = try modelReadingSafari(Data("not a property list".utf8), permissions: 0o600).model
        let log = try XCTUnwrap(model.syncEvents)
        for _ in 1...3 { await model.refreshSafari() }
        try await sendChrome(chromeSample(), to: model, .readError, installationID: UUID())
        await model.refreshSafari()
        let entries = try log.entries()
        XCTAssertEqual(entries.count, 5)
        guard case .error(.safariAcquisition, _) = entries[0].event, case .error(.chromeAcquisition, _) = entries[1].event else {
            return XCTFail("Unexpected events: \(entries.map(\.event))")
        }
        XCTAssertEqual(model.historyRows(entries), [.event(entries[0], count: 1, firstAt: entries[0].date),
                                                    .event(entries[1], count: 1, firstAt: entries[1].date),
                                                    .event(entries[2], count: 3, firstAt: entries[4].date)])
    }

    @MainActor
    func testSafariBookmarksFileFollowsTheEnvironment() async throws {
        let input = directory.appendingPathComponent("Bookmarks.plist")
        try fixture("verify-safari-baseline", "plist").write(to: input)
        setEnvironment("BOOKMARKBRIDGE_SAFARI_BOOKMARKS", input.path)
        let suite = "BookmarkBridgeTests-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        let model = PreviewModel(directory: directory, defaults: defaults, chrome: fakeChrome)
        await model.refreshSafari()
        XCTAssertEqual(model.safari.observation?.current.nodes.count, 67)

        setEnvironment("BOOKMARKBRIDGE_SAFARI_BOOKMARKS", nil)
        XCTAssertEqual(BridgePaths.safariBookmarks,
                       FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Safari/Bookmarks.plist"))
    }

    @MainActor
    func testIsolatedStorageKeepsItsOwnSettings() async throws {
        XCTAssertEqual(BridgePaths.isolatedDefaultsSuite(for: "/tmp/bookmarkbridge-verify"),
                       "com.mjun0812.BookmarkBridge.isolated.7f8fd23afd06c35a")
        // Only read here, but restored in case a broken default writes the person's own setting.
        let appSetting = UserDefaults.standard.object(forKey: "monitorPaused")
        addTeardownBlock { UserDefaults.standard.set(appSetting, forKey: "monitorPaused") }
        let home = directory.path, otherHome = directory.appendingPathComponent("other").path
        let suite = BridgePaths.isolatedDefaultsSuite(for: home), otherSuite = BridgePaths.isolatedDefaultsSuite(for: otherHome)
        XCTAssertNotEqual(suite, otherSuite)
        addTeardownBlock {
            UserDefaults.standard.removePersistentDomain(forName: suite)
            UserDefaults.standard.removePersistentDomain(forName: otherSuite)
        }
        let other = try XCTUnwrap(UserDefaults(suiteName: otherSuite))
        other.set(false, forKey: "monitorPaused")

        setEnvironment("BOOKMARKBRIDGE_HOME", home)
        let input = directory.appendingPathComponent("Bookmarks.plist")
        try fixture("verify-safari-baseline", "plist").write(to: input)
        await PreviewModel(safariURL: input, chromeUserData: BridgePaths.chromeUserData, openChrome: fakeChrome.open).setPaused(true)
        XCTAssertEqual(UserDefaults(suiteName: suite)?.object(forKey: "monitorPaused") as? Bool, true)
        XCTAssertTrue(PreviewModel(safariURL: input, chromeUserData: BridgePaths.chromeUserData, openChrome: fakeChrome.open).paused)
        XCTAssertEqual(other.object(forKey: "monitorPaused") as? Bool, false)
        XCTAssertEqual(UserDefaults.standard.object(forKey: "monitorPaused") as? Bool, appSetting as? Bool)

        setEnvironment("BOOKMARKBRIDGE_HOME", nil)
        XCTAssertTrue(BridgePaths.defaults === UserDefaults.standard)
    }

    /// Sets an environment variable for the rest of the test, then puts back the value the test run started with.
    private func setEnvironment(_ name: String, _ value: String?) {
        let original = ProcessInfo.processInfo.environment[name]
        addTeardownBlock {
            if let original { setenv(name, original, 1) } else { unsetenv(name) }
        }
        if let value { setenv(name, value, 1) } else { unsetenv(name) }
    }

    @MainActor
    func testVerificationTreesStartWithAFirstSyncSummary() async throws {
        let (model, _, _) = try syncModel(safari: fixture("verify-safari-baseline", "plist"))
        await model.refreshSafari()
        let first = try await sendChrome(fixture("verify-chrome-baseline", "json"), to: model, .snapshot, installationID: UUID())
        XCTAssertTrue(first.accepted)
        await model.syncContentsSettled()
        XCTAssertEqual(model.attention, [.firstSync])
        XCTAssertEqual(model.syncScopeCounts?.syncedTotal, 62)
        XCTAssertEqual(model.syncScopeCounts?.unmatched, 3)
        XCTAssertEqual(model.syncReviewSummary?.changeKinds, [])
        XCTAssertGreaterThan(try XCTUnwrap(model.syncSummary).alreadyInBoth, 0)
        XCTAssertEqual(model.applyPlan?.held.count, 0)
    }

    @MainActor
    func testVerificationTreesShowEveryConflictKind() async throws {
        let scenario = try await verificationConflicts()
        let model = scenario.model
        XCTAssertEqual(scenario.responses.last?.syncPhase, .waitingForApproval)
        XCTAssertNil(scenario.responses.last?.command)
        let conflicts = try XCTUnwrap(model.applyPlan?.sync?.preview?.conflicts)
        XCTAssertEqual(conflicts.map(\.id.kind.rawValue).sorted(), ["deletion", "order", "parent", "subtree", "title", "url"])
        XCTAssertEqual(model.applyPlan?.held.count, 0)
        XCTAssertEqual(model.syncSummary?.hasChangeCounts, false)
        XCTAssertNil(model.syncReviewSummary)
        XCTAssertEqual(model.attention, [.conflicts(6)])
        XCTAssertEqual(model.syncScopeCounts?.unmatched, 3)
        XCTAssertFalse(model.canOpenSheet(.choices))
        let counts = try XCTUnwrap(model.applyPlan?.sync?.preview?.pendingConflictCounts)
        XCTAssertEqual(counts.map(\.kind), conflicts.map(\.id.kind))
        XCTAssertEqual(counts.map(\.count), Array(repeating: 1, count: 6))

        model.chooseConflict(conflicts[0].id, browser: .chrome)
        await model.syncContentsSettled()
        XCTAssertEqual(model.applyPlan?.sync?.preview?.pendingConflictCounts.map(\.kind), conflicts.dropFirst().map(\.id.kind))
    }

    @MainActor
    func testVerificationTreesAskForDeletionOnceConflictsAreChosen() async throws {
        let model = try await verificationConflictsChosen().model
        XCTAssertEqual(model.syncReviewSummary?.hasChangeCounts, true)
        model.openSheet(.choices)
        XCTAssertEqual(model.sheet, .choices)
        XCTAssertTrue(model.attention.contains(.deletions(1)))
        XCTAssertFalse(model.attention.contains { if case .conflicts = $0 { true } else { false } })
        XCTAssertFalse(model.canApproveSync)
        model.deletesApproved = true
        XCTAssertTrue(model.canApproveSync)

        let conflict = try XCTUnwrap(model.applyPlan?.sync?.preview?.conflicts.first { $0.id.kind == .url })
        model.chooseConflict(conflict.id, browser: .chrome)
        await model.syncContentsSettled()
        XCTAssertEqual(model.sheet, .choices)
        XCTAssertFalse(model.deletesApproved)
        XCTAssertTrue(model.contentsChangedSinceReview)
        XCTAssertFalse(model.canApproveSync)
    }

    @MainActor
    func testVerificationScenarioWritesToNeitherBrowser() async throws {
        let scenario = try await verificationSyncApproved()
        XCTAssertEqual(scenario.model.statusLine, String(localized: "Syncing…"))
        XCTAssertEqual(scenario.responses.count, 4)
        XCTAssertTrue(scenario.responses.allSatisfy { $0.accepted && $0.command == nil })
        XCTAssertEqual(try Data(contentsOf: scenario.input), try fixture("verify-safari-changed", "plist"))
    }

    @MainActor
    func testVerificationScenarioListsBothSyncsInHistory() async throws {
        let model = try await verificationSyncApproved().model
        let syncs = model.historyRows(try XCTUnwrap(model.syncEvents).entries()).compactMap { row -> SyncHistoryStatus? in
            guard case .sync(_, _, let status, _) = row else { return nil }
            return status
        }
        XCTAssertEqual(syncs, [.waiting, .synced])
    }

    /// Completes the first sync on the baseline trees, then reads the changed trees, the way the verification instance is driven.
    /// Returns every response Chrome got, so callers can check that none carried a command.
    @MainActor
    private func verificationConflicts() async throws -> (model: PreviewModel, input: URL, identity: UUID, responses: [MessageResponse]) {
        let (model, input, _) = try syncModel(safari: fixture("verify-safari-baseline", "plist"))
        let identity = UUID()
        var responses: [MessageResponse] = []
        await model.refreshSafari()
        responses.append(try await sendChrome(fixture("verify-chrome-baseline", "json"), to: model, .snapshot, installationID: identity))
        await model.syncContentsSettled()
        await model.approveSync()
        let finished = try await sendChrome(fixture("verify-chrome-baseline", "json"), to: model, installationID: identity)
        XCTAssertEqual(finished.syncPhase, .synced)
        responses.append(finished)
        await model.syncContentsSettled()
        try fixture("verify-safari-changed", "plist").write(to: input)
        responses.append(try await sendChrome(fixture("verify-chrome-changed", "json"), to: model, installationID: identity))
        await model.syncContentsSettled()
        return (model, input, identity, responses)
    }

    /// Chooses Safari's side of every conflict in the changed trees.
    @MainActor
    private func verificationConflictsChosen() async throws -> (model: PreviewModel, input: URL, identity: UUID, responses: [MessageResponse]) {
        let scenario = try await verificationConflicts()
        for conflict in try XCTUnwrap(scenario.model.applyPlan?.sync?.preview?.conflicts) {
            scenario.model.chooseConflict(conflict.id, browser: .safari)
        }
        await scenario.model.syncContentsSettled()
        return scenario
    }

    /// Approves the deletion and the sync, then sends Chrome's changed tree again as a read, which never advances the approved sync.
    @MainActor
    private func verificationSyncApproved() async throws -> (model: PreviewModel, input: URL, responses: [MessageResponse]) {
        let scenario = try await verificationConflictsChosen()
        scenario.model.deletesApproved = true
        await scenario.model.approveSync()
        let read = try await sendChrome(fixture("verify-chrome-changed", "json"), to: scenario.model, .snapshot,
                                        installationID: scenario.identity)
        return (scenario.model, scenario.input, scenario.responses + [read])
    }

    private func snapshotMessage(installationID: UUID, title: String) throws -> Data {
        var nodes = try JSONSerialization.jsonObject(with: fixture("chrome-get-tree", "json")) as! [[String: Any]]
        nodes[0]["title"] = title
        return try JSONSerialization.data(withJSONObject: [
            "protocolVersion": 1, "requestId": UUID().uuidString, "type": "snapshot", "installationID": installationID.uuidString,
            "payload": ["nodes": nodes],
        ])
    }

}


/// Whether Safari counts as running. A test switches it while the model holds it, as Safari starting or quitting would.
final class SafariRunning: @unchecked Sendable {
    var value: Bool
    init(_ value: Bool) { self.value = value }
}

extension PreviewModel {
    /// A model whose Chrome is `chrome`, so it never reads or opens the person's Chrome.
    convenience init(directory: URL, repository: (any ObservationRepository)? = nil, defaults: UserDefaults, safariURL: URL? = nil,
                     chrome: FakeChrome, isSafariRunning: @escaping @Sendable (URL) -> Bool = { SafariWriter.isSafariRunningForLivePlist($0) }) {
        self.init(directory: directory, repository: repository, defaults: defaults, safariURL: safariURL,
                  chromeUserData: chrome.userData, openChrome: chrome.open, isSafariRunning: isSafariRunning)
    }

    /// Waits until the model has saved the first sync's scope and made the sync contents from the reads it holds, without a fixed delay.
    func syncContentsSettled() async {
        while buildingSyncContents || preparingFirstSync { await Task.yield() }
    }

    /// Pairs the way the extension installation does from the page the model asked `chrome` to open in `profile`.
    @discardableResult
    func pair(installationID: UUID, through chrome: FakeChrome, profile: String = "Default") async throws -> MessageResponse {
        await refreshChromeProfiles()
        if chromePairing?.isWaiting != true { await connectChrome(to: profile) }
        return try await sendPairingToken(XCTUnwrap(chrome.lastToken), from: installationID)
    }

    func sendPairingToken(_ token: UUID, from installationID: UUID) async throws -> MessageResponse {
        let message = MessageEnvelope(protocolVersion: 1, requestId: UUID(), type: .pair, payload: nil, installationID: installationID,
                                      pairingToken: token)
        return try JSONDecoder().decode(MessageResponse.self, from: await receive(JSONEncoder().encode(message)))
    }
}

/// A Chrome user data folder in a temporary place and an opener that records each launch, so no test reads or opens
/// the person's Chrome.
final class FakeChrome: @unchecked Sendable {
    struct Profile {
        let directory: String
        let name: String
        /// The settings file that lists the BookmarkBridge extension, or nil for a profile without it.
        var extensionIn: String? = "Secure Preferences"
        /// Chrome empties the extension's entry when it is removed, and keeps the entry.
        var extensionRemoved = false
    }

    let userData: URL
    private let lock = NSLock()
    private var recorded: [(profileDirectory: String, url: URL)] = []
    private var failure: Error?

    init(in directory: URL, profiles: [Profile] = [Profile(directory: "Default", name: "Person 1")]) throws {
        userData = directory.appendingPathComponent("Chrome", isDirectory: true)
        try write(profiles)
    }

    /// Writes the profile list the way Chrome does, each profile's settings listing another extension besides this one.
    func write(_ profiles: [Profile]) throws {
        try FileManager.default.createDirectory(at: userData, withIntermediateDirectories: true)
        let cache = Dictionary(uniqueKeysWithValues: profiles.map { ($0.directory, ["name": $0.name]) })
        try JSONSerialization.data(withJSONObject: ["profile": ["info_cache": cache]]).write(to: userData.appendingPathComponent("Local State"))
        for profile in profiles {
            let folder = userData.appendingPathComponent(profile.directory, isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            for file in ["Secure Preferences", "Preferences"] {
                let installed: [String: Any] = ["location": 4, "path": "/ChromeExtension"]
                var settings = ["aapocclcgogkmnckokdopfmhonfmgoek": installed]
                if profile.extensionIn == file { settings[BridgePaths.extensionID] = profile.extensionRemoved ? [:] : installed }
                try JSONSerialization.data(withJSONObject: ["extensions": ["settings": settings]]).write(to: folder.appendingPathComponent(file))
            }
        }
    }

    var launches: [(profileDirectory: String, url: URL)] { lock.withLock { recorded } }

    /// The token in the pairing page Chrome was last asked to open.
    var lastToken: UUID? {
        launches.last.flatMap { URLComponents(url: $0.url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "token" }?.value }
            .flatMap(UUID.init(uuidString:))
    }

    func failLaunches(with error: Error?) { lock.withLock { failure = error } }

    var open: ChromeOpener {
        { [self] directory, url in
            try lock.withLock {
                recorded.append((directory, url))
                if let failure { throw failure }
            }
        }
    }
}

private actor ObservationGate {
    private var paused = false
    private var arrived: CheckedContinuation<Void, Never>?
    private var continuation: CheckedContinuation<Void, Never>?

    func pause() async {
        paused = true
        arrived?.resume()
        arrived = nil
        await withCheckedContinuation { continuation = $0 }
    }
    func waitUntilPaused() async {
        if paused { return }
        await withCheckedContinuation { arrived = $0 }
    }
    func release() {
        continuation?.resume()
        continuation = nil
    }
}

private actor DeferredObservationRepository: ObservationRepository {
    enum Operation { case saved, ingest }
    private struct Hold {
        let operation: Operation
        let gate: ObservationGate
        let fails: Bool
    }
    private let coordinator: SyncCoordinator
    private var holds: [Hold] = []

    init(url: URL) { coordinator = try! SyncCoordinator(url: url) }
    func holdNext(_ operation: Operation, failing: Bool) -> ObservationGate {
        let gate = ObservationGate()
        holds.append(Hold(operation: operation, gate: gate, fails: failing))
        return gate
    }
    private func take(_ operation: Operation) -> Hold? {
        guard let index = holds.firstIndex(where: { $0.operation == operation }) else { return nil }
        return holds.remove(at: index)
    }
    func saved(_ key: SourceKey) async throws -> Observation? {
        let hold = take(.saved)
        if let hold, hold.fails { await hold.gate.pause(); throw AcquisitionError.transport }
        let observation = try await coordinator.saved(key)
        if let hold { await hold.gate.pause() }
        return observation
    }
    func ingest(_ tree: ParsedTree, for key: SourceKey) async throws -> Observation {
        let hold = take(.ingest)
        if let hold, hold.fails { await hold.gate.pause(); throw AcquisitionError.transport }
        let observation = try await coordinator.ingest(tree, for: key)
        if let hold { await hold.gate.pause() }
        return observation
    }
}

final class ChromeApplyTests: XCTestCase {
    private var directory: URL!
    private var fakeChrome: FakeChrome!
    private let safariKey = SourceKey(source: .safari, profile: "test-safari")
    private let chromeKey = SourceKey(source: .chrome, profile: "test-chrome")
    private let installation = UUID()
    private var url: URL { directory.appendingPathComponent("observations.sqlite") }

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        fakeChrome = try FakeChrome(in: directory)
    }
    override func tearDownWithError() throws { try FileManager.default.removeItem(at: directory) }

    private func node(_ id: String, _ title: String, url: String? = nil, parent: String? = "bar", position: Int = 0, protected: Bool = false) -> ExternalNode {
        ExternalNode(externalID: id, title: title, url: url, parentID: parent, position: position, protectedRoot: protected)
    }
    private func tree(_ children: [ExternalNode], bar: ExternalNode? = nil) -> ParsedTree {
        ParsedTree(nodes: [node("root", "Root", parent: nil, protected: true), bar ?? node("bar", "Bar", parent: "root", protected: true)]
                       + children + [node("menu", "Menu", parent: "root", position: 1, protected: true)],
                   warnings: [], syncRoots: ["bar": .bar, "menu": .menu])
    }
    private func setup(_ sources: [ExternalNode], _ targets: [ExternalNode] = []) async throws -> (SyncCoordinator, BrowserSnapshot, BrowserSnapshot) {
        let actor = try SyncCoordinator(url: url)
        let safari = try await actor.ingest(tree(sources), for: safariKey).current
        let chrome = try await actor.ingest(tree(targets), for: chromeKey).current
        _ = try await actor.enableSync(safari: safari, chrome: chrome, installationID: installation)
        return (actor, safari, chrome)
    }
    private func preview(_ actor: SyncCoordinator, _ safari: BrowserSnapshot, _ chrome: BrowserSnapshot) async throws -> ApplyPlan {
        try await actor.previewSync(safari: safari, chrome: chrome, installationID: installation)
    }
    private func poll(_ actor: SyncCoordinator, _ safari: BrowserSnapshot, _ chrome: BrowserSnapshot, installationID: UUID? = nil,
                      receipt: ApplyReceipt? = nil) async throws -> (ChromeCommand?, SyncPollStatus) {
        try await actor.poll(safari: safari, chrome: chrome, installationID: installationID ?? installation,
                             receipt: receipt, executionProtocol: 3, attempt: nil)
    }

    func testBackupExportProvidesImportableHierarchyAndPrivateFiles() async throws {
        let (actor, safari, chrome) = try await setup([node("one", "One <&> \"quoted\"", url: "https://one.test/?a=1&b=2")])
        let plan = try await preview(actor, safari, chrome)
        try await actor.approveSync(plan, largeApproved: false, deletesApproved: false)
        let exported = try await actor.exportBackup(.beforeSync(plan.id), to: directory)
        XCTAssertEqual(try JSONDecoder().decode(BrowserSnapshot.self, from: Data(contentsOf: exported.appendingPathComponent("safari.json"))), safari)
        XCTAssertEqual(try JSONDecoder().decode(BrowserSnapshot.self, from: Data(contentsOf: exported.appendingPathComponent("chrome.json"))), chrome)
        let html = try String(contentsOf: exported.appendingPathComponent("safari.html"), encoding: .utf8)
        XCTAssertTrue(html.contains("<!DOCTYPE NETSCAPE-Bookmark-file-1>"))
        XCTAssertTrue(html.contains("One &lt;&amp;&gt; &quot;quoted&quot;"))
        XCTAssertTrue(html.contains("HREF=\"https://one.test/?a=1&amp;b=2\""))
        XCTAssertTrue(html.contains("<H3>Bar</H3>"))
        let journal = try JSONDecoder().decode(ApplyPlan.self, from: Data(contentsOf: exported.appendingPathComponent("journal.json")))
        XCTAssertEqual(journal.id, plan.id)
        for name in ["safari.html", "chrome.html", "safari.json", "chrome.json", "journal.json"] {
            XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: exported.appendingPathComponent(name).path)[.posixPermissions] as? Int, 0o600)
        }
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: exported.path)[.posixPermissions] as? Int, 0o700)
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: directory.path)[.posixPermissions] as? Int, 0o700)
        let original = exported.appendingPathComponent("safari.html")
        let retained = Data("Keep the existing export untouched".utf8)
        try retained.write(to: original)
        let repeated = try await actor.exportBackup(.beforeSync(plan.id), to: directory)
        XCTAssertNotEqual(repeated, exported)
        XCTAssertEqual(try Data(contentsOf: original), retained)
        XCTAssertEqual(try String(contentsOf: repeated.appendingPathComponent("safari.html"), encoding: .utf8), html)
        XCTAssertEqual(Set(try FileManager.default.contentsOfDirectory(atPath: repeated.path)),
                       Set(["safari.html", "chrome.html", "safari.json", "chrome.json", "journal.json"]))
        XCTAssertFalse(try FileManager.default.contentsOfDirectory(atPath: directory.path).contains { $0.hasPrefix(".BookmarkBridge-export-") })
    }

    func testBackupRetentionPreservesActiveAndUncertainEvidence() async throws {
        let (actor, safari, chrome) = try await setup([node("one", "One", url: "https://one.test/")])
        let active = try await preview(actor, safari, chrome)
        try await actor.approveSync(active, largeApproved: false, deletesApproved: false)
        let store = try SnapshotStore(url: url)
        // A run closed after an uncertain Chrome create keeps its evidence as a reviewed run.
        var uncertain = try SyncPlanner.plan(scope: active.scope, safari: safari, chrome: chrome, baseline: nil, links: [])
        uncertain.status = "reviewed"
        try store.saveRun(uncertain, backup: true)
        var oldCompleteID: UUID?
        for index in 0..<35 {
            var completed = try SyncPlanner.plan(scope: active.scope, safari: safari, chrome: chrome, baseline: nil, links: [])
            completed.status = "complete"
            if index == 0 { oldCompleteID = completed.id }
            try store.saveRun(completed, backup: true)
        }
        let history = try store.applyHistory()
        XCTAssertEqual(history.count, 30)
        XCTAssertTrue(history.contains { $0.id == active.id })
        XCTAssertTrue(history.contains { $0.id == uncertain.id })
        XCTAssertFalse(history.contains { $0.id == oldCompleteID })
        let activeBackup = try store.exportBackup(.beforeSync(active.id), to: directory)
        let uncertainBackup = try store.exportBackup(.beforeSync(uncertain.id), to: directory)
        XCTAssertTrue(FileManager.default.fileExists(atPath: activeBackup.appendingPathComponent("chrome.html").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: uncertainBackup.appendingPathComponent("journal.json").path))
    }

    func testUnreceivedTrackedCommandCanResumeWithTheSameOperationID() async throws {
        let (actor, safari, chrome) = try await setup([node("one", "One", url: "https://same.test")])
        try await actor.approveSync(preview(actor, safari, chrome), largeApproved: false, deletesApproved: false)
        let response = try await poll(actor, safari, chrome)
        let first = try XCTUnwrap(response.0)
        let restarted = try SyncCoordinator(url: url)
        let retried = try await poll(restarted, safari, chrome)
        XCTAssertEqual(retried.0?.operationID, first.operationID)
        XCTAssertEqual(retried.0?.phase, "create")
        XCTAssertEqual(retried.0?.title, first.title)
    }

    func testSuccessfulCreateReceiptWithMissingNodeIsNotRetried() async throws {
        let (actor, safari, chrome) = try await setup([node("one", "One", url: "https://same.test")])
        try await actor.approveSync(preview(actor, safari, chrome), largeApproved: false, deletesApproved: false)
        let response = try await poll(actor, safari, chrome)
        let command = try XCTUnwrap(response.0)
        let receipt = ApplyReceipt(operationID: command.operationID, phase: "create", nodeID: "created-and-removed", error: nil, actualURL: "https://same.test/")
        let repeated = try await poll(actor, safari, chrome, receipt: receipt)
        XCTAssertNil(repeated.0)
        XCTAssertEqual(repeated.1.phase, .review)
        let later = try await poll(try SyncCoordinator(url: url), safari, chrome)
        XCTAssertNil(later.0)
        XCTAssertEqual(later.1.phase, .review)
    }

    func testLargeBatchRequiresAdditionalApprovalAndProfileMismatchHasNoCommand() async throws {
        let (actor, safari, chrome) = try await setup((0..<25).map { node("s\($0)", "Item \($0)", url: "https://item.test/\($0)", position: $0) })
        let plan = try await preview(actor, safari, chrome)
        XCTAssertTrue(plan.requiresLargeApproval)
        do { try await actor.approveSync(plan, largeApproved: false, deletesApproved: false); XCTFail("Expected extra approval") } catch {}
        let noApprovedRuns = try await actor.applyState().1.isEmpty
        XCTAssertTrue(noApprovedRuns)
        try await actor.approveSync(plan, largeApproved: true, deletesApproved: false)
        let mismatched = try await poll(actor, safari, chrome, installationID: UUID())
        XCTAssertNil(mismatched.0)
        XCTAssertEqual(mismatched.1.phase, .waitingForApproval)
        let pending = try await actor.applyState().1.first
        XCTAssertEqual(pending?.status, "prepared")
        XCTAssertNil(pending?.sync?.chromePending)
        let approvedPhase = try await poll(actor, safari, chrome).0?.phase
        XCTAssertEqual(approvedPhase, "create")
    }

    @MainActor
    func testAppApprovalAndPullTransportRequireFreshInputsAndKeepReadButtonReadOnly() async throws {
        let file = directory.appendingPathComponent("safari.plist")
        let plist: [String: Any] = ["WebBookmarkFileVersion": 1, "WebBookmarkType": "WebBookmarkTypeList",
            "WebBookmarkUUID": "source-root", "Title": "Safari", "Children": [
                ["WebBookmarkType": "WebBookmarkTypeList", "WebBookmarkUUID": "source-bar", "Title": "BookmarksBar", "Children": [[
                    "WebBookmarkType": "WebBookmarkTypeList", "WebBookmarkUUID": "source-managed", "Title": "Managed", "Children": [[
                        "WebBookmarkType": "WebBookmarkTypeLeaf", "WebBookmarkUUID": "source-leaf",
                        "URIDictionary": ["title": "New"], "URLString": "https://new.test/",
                    ]],
                ]]],
                ["WebBookmarkType": "WebBookmarkTypeList", "WebBookmarkUUID": "source-menu", "Title": "BookmarksMenu", "Children": [[String: Any]]()],
            ]]
        try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0).write(to: file)
        let suite = "BookmarkBridgeApply-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = PreviewModel(directory: directory, defaults: defaults, safariURL: file, chrome: fakeChrome)
        await model.refreshSafari()
        let initial = Data("""
            [{"id":"0","title":"","children":[{"id":"1","title":"Bar","parentId":"0","index":0,"folderType":"bookmarks-bar","children":[{"id":"5","title":"Managed","parentId":"1","index":0,"children":[]}]},{"id":"2","title":"Other","parentId":"0","index":1,"folderType":"other","children":[]},{"id":"3","title":"Mobile","parentId":"0","index":2,"folderType":"mobile","children":[{"id":"9","title":"Outside","url":"https://outside.test/","parentId":"3","index":0}]}]}]
            """.utf8)
        func request(_ type: MessageEnvelope.Kind, tree: Data, receipt: ApplyReceipt? = nil) async throws -> MessageResponse {
            let nodes = try JSONDecoder().decode([ChromeBookmark].self, from: tree)
            let message = MessageEnvelope(protocolVersion: 1, requestId: UUID(), type: type,
                                          payload: .init(nodes: nodes), installationID: installation, receipt: receipt, executionProtocol: 3)
            return try JSONDecoder().decode(MessageResponse.self, from: await model.receive(JSONEncoder().encode(message)))
        }
        try await model.pair(installationID: installation, through: fakeChrome)
        let observed = try await request(.snapshot, tree: initial)
        XCTAssertTrue(observed.accepted)
        XCTAssertNil(observed.command)
        await model.syncContentsSettled()
        XCTAssertNotNil(model.scope)
        await model.syncContentsSettled()
        XCTAssertEqual(model.applyPlan?.sync?.chromeEdits.count, 1)
        await model.approveSync()
        XCTAssertEqual(model.applyHistory.first?.sync?.chromeIndex, 0)
        let readOnly = try await request(.snapshot, tree: initial)
        XCTAssertNil(readOnly.command)
        let polled = try await request(.applyPoll, tree: initial)
        let create = try XCTUnwrap(polled.command)
        XCTAssertEqual(create.phase, "create")
        let staged = Data(String(decoding: initial, as: UTF8.self).replacingOccurrences(of: #""title":"Managed","parentId":"1","index":0,"children":[]"#, with:
            #""title":"Managed","parentId":"1","index":0,"children":[{"id":"new-id","title":"\#(create.title)","url":"https://new.test/","parentId":"5","index":0}]"#).utf8)
        let createReceipt = ApplyReceipt(operationID: create.operationID, phase: "create", nodeID: "new-id", error: nil, actualURL: "https://new.test/")
        let resume = try await request(.applyPoll, tree: staged, receipt: createReceipt)
        XCTAssertEqual(resume.command?.phase, "finalize")
        XCTAssertEqual(resume.command?.nodeID, "new-id")
        let finalized = Data(String(decoding: staged, as: UTF8.self).replacingOccurrences(of: create.title, with: "New").utf8)
        let verified = try await request(.applyPoll, tree: finalized)
        XCTAssertNil(verified.command)
        XCTAssertEqual(verified.syncPhase, .synced)
        let lastSyncedAt = try XCTUnwrap(verified.lastSyncedAt)
        XCTAssertEqual(try XCTUnwrap(model.lastSyncedAt).timeIntervalSince1970, Double(lastSyncedAt) / 1000, accuracy: 0.001)
        XCTAssertEqual(model.applyHistory.first?.status, "complete")
        XCTAssertNotNil(model.lastSyncedAt)
        await model.syncContentsSettled()
        XCTAssertTrue(model.applyPlan?.sync?.chromeEdits.isEmpty == true)
        let original = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        XCTAssertEqual(try Data(contentsOf: file), original)

        let edited = Data(String(decoding: finalized, as: UTF8.self).replacingOccurrences(of: "\"title\":\"New\"", with: "\"title\":\"Edited in Chrome\"").utf8)
        _ = try await request(.snapshot, tree: edited)
        await model.syncContentsSettled()
        XCTAssertEqual(model.applyPlan?.sync?.safariEdits.map(\.kind), [.updated])
        await model.approveSync()
        XCTAssertEqual(model.applyHistory.first?.status, "prepared")
        XCTAssertEqual(try Data(contentsOf: file), original)
        let write = try await request(.applyPoll, tree: edited)
        XCTAssertTrue(write.accepted)
        XCTAssertNil(write.command)
        XCTAssertEqual(write.syncPhase, .waitingForChrome)
        XCTAssertEqual(write.lastSyncedAt, lastSyncedAt)
        XCTAssertEqual(model.statusLine, String(localized: "Syncing…"))
        XCTAssertFalse(model.needsAttention)
        XCTAssertEqual(try SafariReader.read(file).nodes.first { $0.externalID == "source-leaf" }?.title, "Edited in Chrome")
        let backups = try FileManager.default.contentsOfDirectory(at: directory.appendingPathComponent("Safari Backups"), includingPropertiesForKeys: nil)
        XCTAssertEqual(backups.count, 1)
        XCTAssertEqual(try Data(contentsOf: XCTUnwrap(backups.first).appendingPathComponent("Bookmarks.plist")), original)
        _ = try await request(.applyPoll, tree: edited)
        XCTAssertEqual(model.applyHistory.first?.status, "complete")

        let trustedSafari = model.safari.observation?.current
        try FileManager.default.removeItem(at: file)
        let failedRead = try await request(.applyPoll, tree: edited)
        XCTAssertFalse(failedRead.accepted)
        XCTAssertNil(failedRead.command)
        XCTAssertEqual(failedRead.syncPhase, .safariUnavailable)
        XCTAssertTrue(model.safari.phase == .failed)
        XCTAssertFalse(model.safari.canPreview)
        XCTAssertNotNil(model.safari.error)
        XCTAssertEqual(model.safari.observation?.current, trustedSafari)
        XCTAssertTrue(model.chrome.canPreview)
    }

    func testChromeParserCarriesManagedProtectionFromAncestors() throws {
        let data = Data("""
            [{"id":"0","title":"","children":[{"id":"1","title":"Managed","parentId":"0","unmodifiable":"managed","children":[{"id":"2","title":"Folder","parentId":"1","children":[{"id":"3","title":"Leaf","url":"https://managed.test/","parentId":"2"}]}]}]}]
            """.utf8)
        let parsed = try ChromeReader.parse(data)
        XCTAssertTrue(parsed.nodes.first { $0.externalID == "2" }?.unmodifiable == true)
        XCTAssertTrue(parsed.nodes.first { $0.externalID == "3" }?.unmodifiable == true)
    }

    func testUnmodifiableChromeRootCannotBeEnabledOrPlanned() async throws {
        let (actor, safari, _) = try await setup([node("one", "One", url: "https://one.test")])
        var lockedBar = node("bar", "Bar", parent: "root", protected: true)
        lockedBar.unmodifiable = true
        let locked = try await actor.ingest(tree([], bar: lockedBar), for: chromeKey).current
        do {
            _ = try await actor.enableSync(safari: safari, chrome: locked, installationID: installation)
            XCTFail("A locked bookmarks bar cannot be enabled")
        } catch let error as ApplyError {
            XCTAssertEqual(error.logReason, .folderUnavailable)
        }
        do {
            _ = try await preview(actor, safari, locked)
            XCTFail("A locked bookmarks bar cannot be planned")
        } catch let error as ApplyError {
            XCTAssertEqual(error.logReason, .folderUnavailable)
        }
        let held = try await poll(actor, safari, locked)
        XCTAssertNil(held.0)
        XCTAssertEqual(held.1.logEvent, .held(.folderUnavailable))
    }
}
