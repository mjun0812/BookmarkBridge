import XCTest
import GRDB
@testable import BookmarkBridge

final class BookmarkTests: XCTestCase {
    private var directory: URL!
    private let key = SourceKey(source: .chrome, profile: "profile-a")

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try FileManager.default.removeItem(at: directory) }

    private func fixture(_ name: String, _ ext: String) throws -> Data {
        try Data(contentsOf: XCTUnwrap(Bundle(for: Self.self).url(forResource: name, withExtension: ext)))
    }
    private func store() throws -> SnapshotStore { try SnapshotStore(url: directory.appendingPathComponent("observations.sqlite")) }
    private func tree() throws -> ParsedTree { try ChromeReader.parse(fixture("chrome-get-tree", "json")) }

    func testParsersPreserveHierarchyOrderAndDuplicateURLs() throws {
        let chrome = try tree().nodes
        XCTAssertEqual(chrome.map(\.externalID), ["0", "1", "5", "6", "7", "8", "9", "2"])
        XCTAssertEqual(chrome.first { $0.externalID == "8" }?.parentID, "7")
        XCTAssertEqual(chrome.filter { $0.url == "https://bookmarkbridge.example/guide?lang=en" }.count, 2)
        let xml = try fixture("safari-bookmarks", "plist")
        let safari = try SafariReader.parse(xml)
        let plist = try PropertyListSerialization.propertyList(from: xml, format: nil)
        let binary = try PropertyListSerialization.data(fromPropertyList: plist, format: .binary, options: 0)
        XCTAssertEqual(safari.nodes, try SafariReader.parse(binary).nodes)
        XCTAssertEqual(safari.nodes.map(\.externalID), ["1", "3", "4", "5", "6", "7", "8", "9", "12"])
        XCTAssertEqual(safari.warnings.count, 1)
        XCTAssertEqual(safari.nodes.filter { $0.url != nil }.count, 4)
        XCTAssertEqual(safari.nodes.first { $0.externalID == "7" }?.parentID, "6")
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
        let missingRoot = ParsedTree(nodes: try tree().nodes.filter { $0.externalID != "2" }, warnings: [])
        XCTAssertThrowsError(try store.accept(missingRoot, for: key)) { error in
            guard case AcquisitionError.incomplete = error else { return XCTFail("Unexpected error: \(error)") }
        }
        let reduced = ParsedTree(nodes: try tree().nodes.filter { ["0", "1", "2", "6"].contains($0.externalID) }, warnings: [])
        XCTAssertThrowsError(try store.accept(reduced, for: key))
        XCTAssertEqual(try store.observation(for: key)?.current, trusted.current)
        XCTAssertTrue(try store.accept(tree(), for: key).changes.isEmpty)
        for data in [Data(), Data("not a plist".utf8)] { XCTAssertThrowsError(try SafariReader.parse(data)) }
        XCTAssertThrowsError(try SafariReader.read(directory.appendingPathComponent("missing.plist")))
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
        let model = PreviewModel(directory: directory)
        let server = try IPCServer(path: directory.appendingPathComponent("bridge.sock").path)
        server.run { data in await model.receive(data) }
        defer { server.stop() }
        let host = Bundle.main.bundleURL.deletingLastPathComponent().appendingPathComponent("BookmarkBridgeNativeHost")
        XCTAssertTrue(FileManager.default.isExecutableFile(atPath: host.path))
        let profile = model.profile
        let sample = try JSONSerialization.jsonObject(with: fixture("chrome-get-tree", "json"))
        func request(_ type: String, payload: Any? = nil, profileKey: String? = nil) throws -> Data {
            var body: [String: Any] = ["protocolVersion": 1, "requestId": UUID().uuidString,
                                       "type": type, "profileKey": profileKey ?? profile]
            body["payload"] = payload
            return try JSONSerialization.data(withJSONObject: body)
        }
        func run(_ body: Data, origin: String = BridgePaths.origin) async throws -> (Int32, Data) {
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
        func decode(_ bytes: Data) throws -> MessageResponse {
            XCTAssertGreaterThan(bytes.count, 4)
            let length = bytes.prefix(4).withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }
            XCTAssertEqual(Int(length), bytes.count - 4)
            return try JSONDecoder().decode(MessageResponse.self, from: bytes.dropFirst(4))
        }
        let ping = try await run(request("ping"))
        XCTAssertEqual(ping.0, 0)
        XCTAssertEqual(try decode(ping.1).type, "pong")
        let accepted = try await run(request("snapshot", payload: ["nodes": sample]))
        XCTAssertEqual(accepted.0, 0)
        XCTAssertTrue(try decode(accepted.1).accepted)
        XCTAssertEqual(model.chrome.observation?.current.nodes.count, 8)
        XCTAssertTrue(model.chrome.canPreview)
        let trusted = model.chrome.observation?.current
        let failed = try await run(request("snapshot", payload: ["nodes": []]))
        XCTAssertFalse(try decode(failed.1).accepted)
        XCTAssertFalse(model.chrome.canPreview)
        XCTAssertEqual(model.chrome.observation?.current, trusted)
        let wrong = try await run(request("snapshot", payload: ["nodes": sample], profileKey: "another-profile"))
        XCTAssertFalse(try decode(wrong.1).accepted)
        XCTAssertEqual(model.chrome.observation?.current, trusted)
        let blocked = try await run(request("ping"), origin: "chrome-extension://unauthorized/")
        XCTAssertNotEqual(blocked.0, 0)
        XCTAssertTrue(blocked.1.isEmpty)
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
    private func safariSnapshot(_ items: [ExternalNode]) throws -> BrowserSnapshot {
        try store().accept(ParsedTree(nodes: [
            ExternalNode(externalID: "safari-root", title: "", url: nil, parentID: nil, position: 0, protectedRoot: true),
            ExternalNode(externalID: "safari-bar", title: "BookmarksBar", url: nil, parentID: "safari-root", position: 0, protectedRoot: true),
            ExternalNode(externalID: "safari-menu", title: "BookmarksMenu", url: nil, parentID: "safari-root", position: 1, protectedRoot: true),
        ] + items, warnings: []), for: SourceKey(source: .safari, profile: "comparison")).current
    }
    private func chromeSnapshot(_ items: [ExternalNode]) throws -> BrowserSnapshot {
        try store().accept(ParsedTree(nodes: [
            ExternalNode(externalID: "0", title: "", url: nil, parentID: nil, position: 0, protectedRoot: true),
            ExternalNode(externalID: "1", title: "Bookmarks bar", url: nil, parentID: "0", position: 0, protectedRoot: true),
            ExternalNode(externalID: "2", title: "Other bookmarks", url: nil, parentID: "0", position: 1, protectedRoot: true),
        ] + items, warnings: []), for: SourceKey(source: .chrome, profile: "comparison")).current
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

    @MainActor
    func testModelConfirmsOnlyTheDisplayedChromeAcquisition() async throws {
        let suite = "BookmarkBridgeTests-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let plist = directory.appendingPathComponent("Bookmarks.plist")
        let original = try fixture("safari-sample", "plist")
        try original.write(to: plist)
        let model = PreviewModel(directory: directory, defaults: defaults, safariURL: plist, sample: false)
        await model.refreshSafari()

        let identity = UUID()
        func send(_ data: Data, type: MessageEnvelope.Kind = .snapshot) async throws -> MessageResponse {
            let nodes = try JSONDecoder().decode([ChromeBookmark].self, from: data)
            let message = MessageEnvelope(protocolVersion: 1, requestId: UUID(), type: type,
                                          profileKey: model.profile, payload: .init(nodes: nodes), installationID: identity)
            return try JSONDecoder().decode(MessageResponse.self, from: await model.receive(JSONEncoder().encode(message)))
        }
        let full = try await send(fixture("chrome-get-tree", "json"))
        XCTAssertTrue(full.accepted)
        model.safariFolder = "4"
        model.chromeFolder = "5"
        await model.approveFolders()
        let reduced = Data("""
            [{"id":"0","title":"","children":[
              {"id":"1","title":"Bar","parentId":"0","children":[
                {"id":"5","title":"Managed","parentId":"1","children":[
                  {"id":"6","title":"Kept","parentId":"5","url":"https://kept.test/"}
                ]}
              ]},
              {"id":"2","title":"Other","parentId":"0","children":[]}
            ]}]
            """.utf8)
        let first = try await send(reduced)
        XCTAssertFalse(first.accepted)
        XCTAssertFalse(model.canManage)
        XCTAssertEqual(model.syncStatus, String(localized: "Review the \(BrowserSource.chrome.label) acquisition in the Sync tab to see how many items disappeared."))
        let displayed = try XCTUnwrap(model.pendingDrop(for: .chrome))
        XCTAssertEqual(displayed.drop.removedIDs.count, 3)
        XCTAssertEqual(displayed.drop.managedRemovalCount(scope: model.scope, installationID: displayed.installationID), 3)

        let second = try await send(reduced, type: .applyPoll)
        XCTAssertFalse(second.accepted)
        XCTAssertEqual(second.syncPhase, .acquisitionReview)
        let latest = try XCTUnwrap(model.pendingDrop(for: .chrome))
        await model.confirmDrop(for: .chrome, id: displayed.drop.id)
        XCTAssertFalse(model.canManage)
        await model.confirmDrop(for: .chrome, id: latest.drop.id)
        XCTAssertTrue(model.canManage)
        XCTAssertNil(model.pendingDrop(for: .chrome))
        await model.previewSync()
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
        XCTAssertTrue(model.canPreviewSync)
        await model.previewSync()
        XCTAssertNotNil(model.applyPlan)
        XCTAssertFalse(model.canApproveSync)
        await model.approveSync()
        XCTAssertTrue(model.applyHistory.isEmpty)
        XCTAssertEqual(try Data(contentsOf: plist), original)
    }

    @MainActor
    func testAnotherProfilesMessageDoesNotInvalidateSelectedObservation() async throws {
        let model = PreviewModel(directory: directory)
        let sample = try JSONDecoder().decode([ChromeBookmark].self, from: fixture("chrome-get-tree", "json"))
        let accepted = MessageEnvelope(protocolVersion: 1, requestId: UUID(), type: .snapshot,
                                       profileKey: model.profile, payload: .init(nodes: sample))
        _ = await model.receive(try JSONEncoder().encode(accepted))
        XCTAssertTrue(model.chrome.canPreview)
        let trusted = model.chrome.observation?.current
        let other = MessageEnvelope(protocolVersion: 1, requestId: UUID(), type: .snapshot,
                                    profileKey: model.profile + "-other", payload: .init(nodes: sample))
        let response = try JSONDecoder().decode(MessageResponse.self, from: await model.receive(JSONEncoder().encode(other)))
        XCTAssertFalse(response.accepted)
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
            defaults.set("profile-b", forKey: "chromeProfile")
            let repository = DeferredObservationRepository(url: directory.appendingPathComponent(suite).appendingPathComponent("observations.sqlite"))
            _ = try await repository.ingest(tree(), for: key)
            _ = try await repository.ingest(tree(), for: SourceKey(source: .chrome, profile: "profile-b"))
            let model = PreviewModel(repository: repository, defaults: defaults)
            let gate = await repository.holdNext(.saved, failing: fails)
            model.profileInput = "profile-a"
            let older = Task { await model.selectProfile() }
            await gate.waitUntilPaused()
            var newerNodes = try tree().nodes
            newerNodes.append(ExternalNode(externalID: "new", title: "Newest", url: "https://new.test", parentID: "2", position: 0, protectedRoot: false))
            _ = try await repository.ingest(ParsedTree(nodes: newerNodes, warnings: []), for: key)
            model.profileInput = "profile-b"
            await model.selectProfile()
            XCTAssertEqual(model.chrome.observation?.current.key.profile, "profile-b")
            model.profileInput = "profile-a"
            await model.selectProfile()
            let newest = model.chrome.observation?.current
            XCTAssertEqual(newest?.nodes.count, 9)
            await gate.release()
            await older.value
            XCTAssertEqual(model.profile, "profile-a")
            XCTAssertTrue(model.chrome.phase == .saved)
            XCTAssertNil(model.chrome.error)
            XCTAssertEqual(model.chrome.observation?.current, newest)
        }
    }

    @MainActor
    func testOlderIngestCannotOverwriteReselectedProfilesSuccess() async throws {
        for fails in [false, true] {
            let suite = "BookmarkBridgeTests-" + UUID().uuidString
            let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            defaults.set("profile-a", forKey: "chromeProfile")
            let repository = DeferredObservationRepository(url: directory.appendingPathComponent(suite).appendingPathComponent("observations.sqlite"))
            let model = PreviewModel(repository: repository, defaults: defaults)
            _ = await model.receive(try snapshotMessage(profile: "profile-a", title: "Initial"))
            let gate = await repository.holdNext(.ingest, failing: fails)
            let oldMessage = try snapshotMessage(profile: "profile-a", title: "Older")
            let older = Task { await model.receive(oldMessage) }
            await gate.waitUntilPaused()
            model.profileInput = "profile-b"
            await model.selectProfile()
            XCTAssertNil(model.chrome.observation)
            model.profileInput = "profile-a"
            await model.selectProfile()
            _ = await model.receive(try snapshotMessage(profile: "profile-a", title: "Newest"))
            let newest = model.chrome.observation?.current
            await gate.release()
            _ = await older.value
            XCTAssertEqual(model.profile, "profile-a")
            XCTAssertTrue(model.chrome.canPreview)
            XCTAssertNil(model.chrome.error)
            XCTAssertEqual(model.chrome.observation?.current, newest)
        }
    }

    @MainActor
    func testUnapprovedFolderSelectionClearsAndBlocksThePreview() async throws {
        let input = directory.appendingPathComponent("safari.plist")
        try fixture("safari-sample", "plist").write(to: input)
        let suite = "BookmarkBridgeTests-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = PreviewModel(directory: directory, defaults: defaults, safariURL: input, sample: false)
        await model.refreshSafari()
        var message = MessageEnvelope(protocolVersion: 1, requestId: UUID(), type: .snapshot, profileKey: model.profile,
                                      payload: .init(nodes: try JSONDecoder().decode([ChromeBookmark].self, from: fixture("chrome-get-tree", "json"))))
        message.installationID = UUID()
        _ = await model.receive(try JSONEncoder().encode(message))
        let safariRoot = try XCTUnwrap(model.safari.observation?.current.nodes.first { $0.url == nil && !$0.protectedRoot }).externalID
        model.safariFolder = safariRoot
        model.chromeFolder = "5"
        await model.approveFolders()
        await model.previewSync()
        XCTAssertNotNil(model.applyPlan)
        model.deletesApproved = true
        model.largeApproved = true

        model.chromeFolder = "7"
        XCTAssertNil(model.applyPlan)
        XCTAssertFalse(model.deletesApproved)
        XCTAssertFalse(model.largeApproved)
        await model.previewSync()
        XCTAssertNil(model.applyPlan)
        await model.approveSync()
        XCTAssertTrue(model.applyHistory.isEmpty)
        await model.restoreApplyState()
        XCTAssertEqual(model.chromeFolder, "7")

        let reopened = PreviewModel(directory: directory, defaults: defaults, safariURL: input, sample: false)
        await reopened.restoreApplyState()
        XCTAssertEqual(reopened.safariFolder, safariRoot)
        XCTAssertEqual(reopened.chromeFolder, "5")
        await model.approveFolders()
        await model.previewSync()
        XCTAssertEqual(model.applyPlan?.scope.chromeRoot, "7")
        XCTAssertEqual(model.applyPlan?.scope.chromeKey.profile, model.profile)
    }

    @MainActor
    func testEditingIgnoreRulesRefreshesThePreviewAndPersistsAcrossAppRestarts() async throws {
        let input = directory.appendingPathComponent("safari.plist")
        let source = try fixture("safari-sample", "plist")
        try source.write(to: input)
        let suite = "BookmarkBridgeTests-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = PreviewModel(directory: directory, defaults: defaults, safariURL: input, sample: false)
        await model.refreshSafari()
        var message = MessageEnvelope(protocolVersion: 1, requestId: UUID(), type: .snapshot, profileKey: model.profile,
                                      payload: .init(nodes: try JSONDecoder().decode([ChromeBookmark].self, from: fixture("chrome-get-tree", "json"))))
        message.installationID = UUID()
        _ = await model.receive(try JSONEncoder().encode(message))
        model.safariFolder = try XCTUnwrap(model.safari.observation?.current.nodes.first { $0.url == nil && !$0.protectedRoot }).externalID
        model.chromeFolder = "5"
        await model.approveFolders()
        await model.previewSync()
        XCTAssertNotNil(model.applyPlan)

        let folder = SyncIgnoreRule.folder(["Subfolder"])
        XCTAssertTrue(model.ignoreFolderPaths.contains(["Subfolder"]))
        XCTAssertTrue(model.canEditIgnoreRules)
        let folderAdded = await model.editIgnoreRule(folder, adding: true)
        XCTAssertTrue(folderAdded)
        XCTAssertNil(model.applyPlan)
        let patternAdded = await model.addIgnorePattern("bookmarkbridge.example")
        XCTAssertTrue(patternAdded)
        await model.previewSync()
        let excluded = try XCTUnwrap(model.applyPlan?.sync?.preview?.excluded)
        XCTAssertEqual(Set(excluded.filter { $0.browser == .chrome }.map(\.node.externalID)), ["6", "7", "8", "9"])

        let reopened = PreviewModel(directory: directory, defaults: defaults, safariURL: input, sample: false)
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
        let model = PreviewModel(directory: directory, defaults: defaults, safariURL: input, sample: false)
        await model.refreshSafari()
        var message = MessageEnvelope(protocolVersion: 1, requestId: UUID(), type: .snapshot, profileKey: model.profile,
                                      payload: .init(nodes: try JSONDecoder().decode([ChromeBookmark].self, from: fixture("chrome-get-tree", "json"))))
        message.installationID = UUID()
        _ = await model.receive(try JSONEncoder().encode(message))
        model.safariFolder = try XCTUnwrap(model.safari.observation?.current.nodes.first { $0.url == nil && !$0.protectedRoot }).externalID
        model.chromeFolder = "5"
        await model.approveFolders()
        await model.previewSync()
        let planID = try XCTUnwrap(model.applyPlan?.id)
        await model.refreshSafari()
        _ = await model.receive(try JSONEncoder().encode(message))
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
        XCTAssertTrue(model.canManage)
        await model.setPaused(true)
        await model.refreshSafari()
        _ = await model.receive(try JSONEncoder().encode(message))
        model.chromeFolder = "7"
        await model.approveFolders()
        XCTAssertEqual(model.scope?.chromeRoot, "7")
        await model.previewSync()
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
        let model = PreviewModel(directory: directory, defaults: defaults, safariURL: input, sample: false)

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
        return (PreviewModel(directory: directory, defaults: defaults, safariURL: input, sample: false), input)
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

    @MainActor
    func testSampleModeNeverRequestsTheAccessGuide() async throws {
        let suite = "BookmarkBridgeTests-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = PreviewModel(directory: directory, defaults: defaults, sample: true)
        await model.refreshSafari()
        model.safari.fail(AcquisitionError.permissionDenied)
        XCTAssertFalse(model.canShowAccessGuide)
        model.requestAccessGuide()
        XCTAssertFalse(model.showsAccessGuide)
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
    func testAccessCheckRefreshesSafariOnceReadable() async throws {
        let (model, input) = try modelReadingSafari(fixture("safari-sample", "plist"), permissions: 0o000)
        await model.refreshSafari()
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: input.path)
        await model.checkAccess()
        XCTAssertTrue(model.safari.canPreview)
        XCTAssertFalse(model.safari.needsFullDiskAccess)
        XCTAssertTrue(model.accessGranted)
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
        let model = PreviewModel(directory: directory, defaults: defaults, safariURL: input, sample: false)
        _ = await model.receive(try snapshotMessage(profile: model.profile, title: "Fresh"))
        await model.setPaused(true)
        let reopened = PreviewModel(directory: directory, defaults: defaults, safariURL: input, sample: false)
        XCTAssertTrue(reopened.paused)
        XCTAssertFalse(reopened.canManage)
        await model.setPaused(false)
        XCTAssertTrue(model.safari.canPreview)
        XCTAssertFalse(model.chrome.canPreview)
        _ = await model.receive(try snapshotMessage(profile: model.profile, title: "Fresh"))
        XCTAssertTrue(model.chrome.canPreview)
        await model.wake()
        XCTAssertFalse(model.chrome.canPreview)
        XCTAssertTrue(model.safari.canPreview)
        let sample = PreviewModel(directory: directory, defaults: defaults, sample: true)
        XCTAssertFalse(sample.canSetLogin)
        XCTAssertFalse(sample.safariWritebackEnabled)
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
            let model = PreviewModel(repository: repository, defaults: defaults, safariURL: input, sample: false)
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

    private func snapshotMessage(profile: String, title: String) throws -> Data {
        var nodes = try JSONSerialization.jsonObject(with: fixture("chrome-get-tree", "json")) as! [[String: Any]]
        nodes[0]["title"] = title
        return try JSONSerialization.data(withJSONObject: [
            "protocolVersion": 1, "requestId": UUID().uuidString, "type": "snapshot", "profileKey": profile,
            "payload": ["nodes": nodes],
        ])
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
    private let safariKey = SourceKey(source: .safari, profile: "test-safari")
    private let chromeKey = SourceKey(source: .chrome, profile: "test-chrome")
    private let installation = UUID()
    private var url: URL { directory.appendingPathComponent("observations.sqlite") }

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try FileManager.default.removeItem(at: directory) }

    private func node(_ id: String, _ title: String, url: String? = nil, parent: String? = "managed", position: Int = 0, protected: Bool = false) -> ExternalNode {
        ExternalNode(externalID: id, title: title, url: url, parentID: parent, position: position, protectedRoot: protected)
    }
    private func tree(_ children: [ExternalNode]) -> ParsedTree {
        ParsedTree(nodes: [node("root", "Root", parent: nil, protected: true), node("managed", "Managed", parent: "root")] + children, warnings: [])
    }
    private func setup(_ sources: [ExternalNode], _ targets: [ExternalNode] = []) async throws -> (SyncCoordinator, BrowserSnapshot, BrowserSnapshot) {
        let actor = try SyncCoordinator(url: url)
        let safari = try await actor.ingest(tree(sources), for: safariKey).current
        let chrome = try await actor.ingest(tree(targets), for: chromeKey).current
        _ = try await actor.approveScope(safari: safari, chrome: chrome, safariRoot: "managed", chromeRoot: "managed", installationID: installation)
        return (actor, safari, chrome)
    }
    private func preview(_ actor: SyncCoordinator, _ safari: BrowserSnapshot, _ chrome: BrowserSnapshot) async throws -> ApplyPlan {
        try await actor.previewApply(safari: safari, chrome: chrome, installationID: installation)
    }
    private func poll(_ actor: SyncCoordinator, _ safari: BrowserSnapshot, _ chrome: BrowserSnapshot, receipt: ApplyReceipt? = nil) async throws -> ChromeCommand? {
        try await actor.pollApply(safari: safari, chrome: chrome, installationID: installation, receipt: receipt, start: true, executionProtocol: 1).0
    }

    func testAutomaticPollingRequiresManualStartAndPauseKeepsIssuedOperationRecoverable() async throws {
        let (actor, safari, chrome) = try await setup([node("one", "One", url: "https://one.test/")])
        let plan = try await preview(actor, safari, chrome)
        try await actor.approveApply(plan, largeApproved: false)
        let automatic = try await actor.pollApply(safari: safari, chrome: chrome, installationID: installation, receipt: nil, executionProtocol: 1)
        XCTAssertNil(automatic.0)
        var history = try await actor.applyState().1
        XCTAssertNil(history.first?.startedAt)
        await actor.setPaused(true)
        let pausedStart = try await actor.pollApply(safari: safari, chrome: chrome, installationID: installation, receipt: nil, start: true, executionProtocol: 1)
        XCTAssertNil(pausedStart.0)
        await actor.setPaused(false)
        let started = try await actor.pollApply(safari: safari, chrome: chrome, installationID: installation, receipt: nil, start: true, executionProtocol: 1)
        let create = try XCTUnwrap(started.0)
        history = try await actor.applyState().1
        XCTAssertNotNil(history.first?.startedAt)
        let staged = try await actor.ingest(tree([node("created", create.title, url: "https://one.test/")]), for: chromeKey).current
        let receipt = ApplyReceipt(operationID: create.operationID, phase: "create", nodeID: "created", error: nil, actualURL: "https://one.test/")
        await actor.setPaused(true)
        let held = try await actor.pollApply(safari: safari, chrome: staged, installationID: installation, receipt: receipt, executionProtocol: 1)
        XCTAssertNil(held.0)
        history = try await actor.applyState().1
        XCTAssertEqual(history.first?.operations.first?.status, "dispatched")
        let restarted = try SyncCoordinator(url: url)
        let resumed = try await restarted.pollApply(safari: safari, chrome: staged, installationID: installation, receipt: receipt, executionProtocol: 1)
        XCTAssertEqual(resumed.0?.phase, "finalize")
        XCTAssertEqual(resumed.0?.operationID, create.operationID)
        let final = try await restarted.ingest(tree([node("created", "One", url: "https://one.test/")]), for: chromeKey).current
        let completion = try await restarted.pollApply(safari: safari, chrome: final, installationID: installation, receipt: nil, executionProtocol: 1)
        XCTAssertNil(completion.0)
        history = try await restarted.applyState().1
        XCTAssertEqual(history.first?.status, "complete")
        // A later approval is a separate plan, even after the previous plan was started.
        let next = try await preview(restarted, safari, final)
        XCTAssertTrue(next.operations.isEmpty)
        try await restarted.approveApply(next, largeApproved: false)
        let unopened = try await restarted.pollApply(safari: safari, chrome: final, installationID: installation, receipt: nil, executionProtocol: 1)
        XCTAssertNil(unopened.0)
        history = try await restarted.applyState().1
        XCTAssertEqual(history.first?.status, "prepared")
        XCTAssertNil(history.first?.startedAt)
        let accepted = try await restarted.pollApply(safari: safari, chrome: final, installationID: installation, receipt: nil, start: true, executionProtocol: 1)
        XCTAssertNil(accepted.0)
        history = try await restarted.applyState().1
        XCTAssertEqual(history.first?.status, "complete")
    }

    func testBackupExportProvidesImportableHierarchyAndPrivateFiles() async throws {
        let (actor, safari, chrome) = try await setup([node("one", "One <&> \"quoted\"", url: "https://one.test/?a=1&b=2")])
        let plan = try await preview(actor, safari, chrome)
        try await actor.approveApply(plan, largeApproved: false)
        let exported = try await actor.exportBackup(plan.id, to: directory)
        XCTAssertEqual(try JSONDecoder().decode(BrowserSnapshot.self, from: Data(contentsOf: exported.appendingPathComponent("safari.json"))), safari)
        XCTAssertEqual(try JSONDecoder().decode(BrowserSnapshot.self, from: Data(contentsOf: exported.appendingPathComponent("chrome.json"))), chrome)
        let html = try String(contentsOf: exported.appendingPathComponent("safari.html"), encoding: .utf8)
        XCTAssertTrue(html.contains("<!DOCTYPE NETSCAPE-Bookmark-file-1>"))
        XCTAssertTrue(html.contains("One &lt;&amp;&gt; &quot;quoted&quot;"))
        XCTAssertTrue(html.contains("HREF=\"https://one.test/?a=1&amp;b=2\""))
        XCTAssertTrue(html.contains("<H3>Managed</H3>"))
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
        let repeated = try await actor.exportBackup(plan.id, to: directory)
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
        try await actor.approveApply(active, largeApproved: false)
        let store = try SnapshotStore(url: url)
        var uncertain = try ChromePlanner.plan(scope: active.scope, safari: safari, chrome: chrome, links: [])
        uncertain.status = "held"
        uncertain.operations[0].status = "held"
        try store.saveRun(uncertain, backup: true)
        var oldCompleteID: UUID?
        for index in 0..<35 {
            var completed = try ChromePlanner.plan(scope: active.scope, safari: safari, chrome: chrome, links: [])
            completed.status = "complete"
            completed.operations[0].status = "done"
            if index == 0 { oldCompleteID = completed.id }
            try store.saveRun(completed, backup: true)
        }
        let history = try store.applyHistory()
        XCTAssertEqual(history.count, 30)
        XCTAssertTrue(history.contains { $0.id == active.id })
        XCTAssertTrue(history.contains { $0.id == uncertain.id })
        XCTAssertFalse(history.contains { $0.id == oldCompleteID })
        let activeBackup = try store.exportBackup(active.id, to: directory)
        let uncertainBackup = try store.exportBackup(uncertain.id, to: directory)
        XCTAssertTrue(FileManager.default.fileExists(atPath: activeBackup.appendingPathComponent("chrome.html").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: uncertainBackup.appendingPathComponent("journal.json").path))
    }

    func testSourceDuplicatesStaySeparateAndSnapshotsCommitBeforeDispatch() async throws {
        let (actor, safari, chrome) = try await setup([
            node("one", "One", url: "https://same.test"), node("two", "Two", url: "https://same.test", position: 1),
        ], [node("outside-existing", "Existing", url: "https://elsewhere.test")])
        let plan = try await preview(actor, safari, chrome)
        XCTAssertEqual(plan.operations.count, 2)
        XCTAssertFalse(plan.requiresLargeApproval)
        try await actor.approveApply(plan, largeApproved: false)
        let db = try DatabaseQueue(path: url.path)
        let backups = try await db.read { try Row.fetchAll($0, sql: "SELECT safari, chrome FROM apply_backups") }
        XCTAssertEqual(backups.count, 1)
        XCTAssertEqual(try JSONDecoder().decode(BrowserSnapshot.self, from: backups[0]["safari"] as Data), safari)
        XCTAssertEqual(try JSONDecoder().decode(BrowserSnapshot.self, from: backups[0]["chrome"] as Data), chrome)
        let firstPhase = try await poll(actor, safari, chrome)?.phase
        XCTAssertEqual(firstPhase, "create")
        let history = try await actor.applyState().1
        XCTAssertEqual(history.first?.operations.first?.status, "dispatched")
        XCTAssertEqual(history.first?.operations.map(\.id), plan.operations.map(\.id))
    }

    func testCreateRecoveryUsesMarkerThenPersistedIDAndKeepsBrowserURL() async throws {
        let (actor, safari, chrome) = try await setup([node("one", "One", url: "https://example.test")])
        let plan = try await preview(actor, safari, chrome)
        try await actor.approveApply(plan, largeApproved: false)
        let createResponse = try await poll(actor, safari, chrome)
        let create = try XCTUnwrap(createResponse)
        XCTAssertEqual(create.phase, "create")
        let staged = try await actor.ingest(tree([node("created", create.title, url: "https://example.test/")]), for: chromeKey).current
        let restarted = try SyncCoordinator(url: url)
        let createReceipt = ApplyReceipt(operationID: create.operationID, phase: "create", nodeID: "created", error: nil, actualURL: "https://example.test/")
        let finalizeResponse = try await poll(restarted, safari, staged, receipt: createReceipt)
        let finalize = try XCTUnwrap(finalizeResponse)
        XCTAssertEqual(finalize.phase, "finalize")
        XCTAssertEqual(finalize.nodeID, "created")
        XCTAssertNil(finalize.url)
        let interrupted = try SyncCoordinator(url: url)
        let repeatedFinalizeResponse = try await poll(interrupted, safari, staged)
        let repeatedFinalize = try XCTUnwrap(repeatedFinalizeResponse)
        XCTAssertEqual(repeatedFinalize.phase, "finalize")
        XCTAssertEqual(repeatedFinalize.operationID, finalize.operationID)
        XCTAssertEqual(repeatedFinalize.nodeID, finalize.nodeID)
        let finished = try await restarted.ingest(tree([node("created", "One", url: "https://example.test/")]), for: chromeKey).current
        let again = try SyncCoordinator(url: url)
        let completionCommand = try await poll(again, safari, finished)
        XCTAssertNil(completionCommand)
        let completedStatus = try await again.applyState().1.first?.status
        XCTAssertEqual(completedStatus, "complete")
        let next = try await preview(again, safari, finished)
        XCTAssertTrue(next.operations.isEmpty)
        XCTAssertTrue(next.held.isEmpty)
    }

    func testUnprovenCreateIsHeldWithoutResendingEvenWhenTreeIsUnchanged() async throws {
        let (actor, safari, chrome) = try await setup([node("one", "One", url: "https://same.test")])
        try await actor.approveApply(preview(actor, safari, chrome), largeApproved: false)
        let response = try await poll(actor, safari, chrome)
        let first = try XCTUnwrap(response)
        let restarted = try SyncCoordinator(url: url)
        let repeated = try await restarted.pollApply(safari: safari, chrome: chrome, installationID: installation, receipt: nil,
            executionProtocol: 1, attempt: ApplyAttempt(operationID: first.operationID, phase: "create"))
        XCTAssertNil(repeated.0)
        let history = try await restarted.applyState().1
        XCTAssertEqual(history.first?.status, "held")
        XCTAssertEqual(history.first?.operations.first?.status, "held")
        XCTAssertEqual(history.first?.operations.first?.id, first.operationID)
    }

    func testUnreceivedTrackedCommandCanResumeWithTheSameOperationID() async throws {
        let (actor, safari, chrome) = try await setup([node("one", "One", url: "https://same.test")])
        try await actor.approveApply(preview(actor, safari, chrome), largeApproved: false)
        let first = try await poll(actor, safari, chrome)
        let restarted = try SyncCoordinator(url: url)
        let retried = try await restarted.pollApply(safari: safari, chrome: chrome, installationID: installation,
            receipt: nil, executionProtocol: 1)
        XCTAssertEqual(retried.0?.operationID, first?.operationID)
        XCTAssertEqual(retried.0?.phase, "create")
        XCTAssertEqual(retried.0?.title, first?.title)
    }

    func testLegacyUnprovenCreateCannotUseMissingAttemptAsProofOfNonExecution() async throws {
        let (actor, safari, chrome) = try await setup([node("one", "One", url: "https://same.test")])
        var plan = try await preview(actor, safari, chrome)
        plan.operations[0].status = "dispatched"
        plan.operations[0].attemptTracked = nil
        let store = try SnapshotStore(url: url)
        try store.saveRun(plan, backup: true)
        let response = try await actor.pollApply(safari: safari, chrome: chrome, installationID: installation,
            receipt: nil, executionProtocol: 1)
        XCTAssertNil(response.0)
        XCTAssertEqual(try store.applyHistory().first?.operations.first?.status, "held")
    }

    func testMissingCreateMarkerWithAnotherTreeChangeStaysHeld() async throws {
        let (actor, safari, chrome) = try await setup([node("one", "One", url: "https://same.test")])
        try await actor.approveApply(preview(actor, safari, chrome), largeApproved: false)
        _ = try await poll(actor, safari, chrome)
        let changed = try await actor.ingest(tree([node("other", "Other", url: "https://other.test")]), for: chromeKey).current
        let restarted = try SyncCoordinator(url: url)
        let repeated = try await poll(restarted, safari, changed)
        XCTAssertNil(repeated)
        let history = try await restarted.applyState().1
        XCTAssertEqual(history.first?.status, "held")
        do { _ = try await preview(restarted, safari, changed); XCTFail("Uncertain create must prevent a replacement plan") } catch {}
    }

    func testCreateURLChangedAfterAPIResultIsHeldInsteadOfFinalized() async throws {
        let (actor, safari, chrome) = try await setup([node("one", "One", url: "https://approved.test/")])
        try await actor.approveApply(preview(actor, safari, chrome), largeApproved: false)
        let response = try await poll(actor, safari, chrome)
        let command = try XCTUnwrap(response)
        let changed = try await actor.ingest(tree([node("created", command.title, url: "https://changed.test/")]), for: chromeKey).current
        let receipt = ApplyReceipt(operationID: command.operationID, phase: "create", nodeID: "created", error: nil, actualURL: "https://approved.test/")
        let finalize = try await poll(actor, safari, changed, receipt: receipt)
        XCTAssertNil(finalize)
        let history = try await actor.applyState().1
        XCTAssertEqual(history.first?.status, "held")
        XCTAssertEqual(history.first?.operations.first?.status, "held")
    }

    func testCreateWithoutReceiptRequiresTheApprovedURLExactly() async throws {
        let (actor, safari, chrome) = try await setup([node("one", "One", url: "https://approved.test")])
        try await actor.approveApply(preview(actor, safari, chrome), largeApproved: false)
        let response = try await poll(actor, safari, chrome)
        let command = try XCTUnwrap(response)
        let normalized = try await actor.ingest(tree([node("created", command.title, url: "https://approved.test/")]), for: chromeKey).current
        let finalize = try await poll(try SyncCoordinator(url: url), safari, normalized)
        XCTAssertNil(finalize)
        let history = try await actor.applyState().1
        XCTAssertEqual(history.first?.status, "held")
    }

    func testCreateReceiptFromAnotherPhaseCannotConfirmCreation() async throws {
        let (actor, safari, chrome) = try await setup([node("one", "One", url: "https://approved.test/")])
        try await actor.approveApply(preview(actor, safari, chrome), largeApproved: false)
        let response = try await poll(actor, safari, chrome)
        let command = try XCTUnwrap(response)
        let staged = try await actor.ingest(tree([node("created", command.title, url: "https://approved.test/")]), for: chromeKey).current
        let receipt = ApplyReceipt(operationID: command.operationID, phase: "update", nodeID: "created", error: nil, actualURL: "https://approved.test/")
        let finalize = try await poll(actor, safari, staged, receipt: receipt)
        XCTAssertNil(finalize)
    }

    func testSampleModeCannotShowOrCancelRealApprovedRuns() async throws {
        let (actor, safari, chrome) = try await setup([node("one", "One", url: "https://same.test")])
        try await actor.approveApply(preview(actor, safari, chrome), largeApproved: false)
        let storageDirectory = directory!
        let model = await MainActor.run { PreviewModel(directory: storageDirectory, sample: true) }
        await model.restoreApplyState()
        let (scope, emptyHistory) = await MainActor.run { (model.scope, model.applyHistory.isEmpty) }
        XCTAssertNil(scope)
        XCTAssertTrue(emptyHistory)
        await model.cancelSync()
        let history = try await actor.applyState().1
        XCTAssertEqual(history.first?.status, "prepared")
        XCTAssertEqual(history.first?.operations.first?.status, "pending")
    }

    func testSuccessfulCreateReceiptWithMissingNodeIsNotRetried() async throws {
        let (actor, safari, chrome) = try await setup([node("one", "One", url: "https://same.test")])
        try await actor.approveApply(preview(actor, safari, chrome), largeApproved: false)
        let response = try await poll(actor, safari, chrome)
        let command = try XCTUnwrap(response)
        let receipt = ApplyReceipt(operationID: command.operationID, phase: "create", nodeID: "created-and-removed", error: nil, actualURL: "https://same.test/")
        let repeated = try await poll(actor, safari, chrome, receipt: receipt)
        XCTAssertNil(repeated)
        let history = try await actor.applyState().1
        XCTAssertEqual(history.first?.status, "held")
        XCTAssertEqual(history.first?.operations.first?.status, "held")
    }

    func testKnownCreateFailureWithUnchangedTreeAllowsANewPlanWithoutResending() async throws {
        let (actor, safari, chrome) = try await setup([node("one", "One", url: "https://same.test")])
        try await actor.approveApply(preview(actor, safari, chrome), largeApproved: false)
        let response = try await poll(actor, safari, chrome)
        let command = try XCTUnwrap(response)
        let receipt = ApplyReceipt(operationID: command.operationID, phase: "create", nodeID: nil, error: "Chrome API rejected the URL")
        let repeated = try await poll(actor, safari, chrome, receipt: receipt)
        XCTAssertNil(repeated)
        let history = try await actor.applyState().1
        XCTAssertEqual(history.first?.status, "held")
        XCTAssertEqual(history.first?.operations.first?.status, "cancelled")
        let replacement = try await preview(actor, safari, chrome)
        XCTAssertEqual(replacement.operations.count, 1)
        XCTAssertNotEqual(replacement.operations.first?.id, command.operationID)
    }

    func testExistingAmbiguousItemsArePreservedAndUniqueExactItemsCanBeUpdated() async throws {
        let sources = [node("one", "Exact", url: "https://exact.test"), node("two", "Different", url: "https://ambiguous.test", position: 1)]
        let (actor, safari, chrome) = try await setup(sources, [node("existing", "Exact", url: "https://exact.test"), node("ambiguous", "Old", url: "https://ambiguous.test", position: 1)])
        let first = try await preview(actor, safari, chrome)
        XCTAssertTrue(first.operations.isEmpty)
        XCTAssertEqual(first.held.count, 1)
        try await actor.approveApply(first, largeApproved: false)
        let firstCompletion = try await poll(actor, safari, chrome)
        XCTAssertNil(firstCompletion)
        let changed = try await actor.ingest(tree([node("one", "Edited", url: "https://updated.test"), sources[1]]), for: safariKey).current
        let next = try await preview(actor, changed, chrome)
        XCTAssertEqual(next.operations.count, 1)
        XCTAssertEqual(next.operations.first?.before?.externalID, "existing")
        try await actor.approveApply(next, largeApproved: false)
        let updateResponse = try await poll(actor, changed, chrome)
        let command = try XCTUnwrap(updateResponse)
        XCTAssertEqual(command.phase, "update")
        XCTAssertEqual(command.nodeID, "existing")
        let interrupted = try SyncCoordinator(url: url)
        let repeatedUpdateResponse = try await poll(interrupted, changed, chrome)
        let repeatedUpdate = try XCTUnwrap(repeatedUpdateResponse)
        XCTAssertEqual(repeatedUpdate.phase, "update")
        XCTAssertEqual(repeatedUpdate.operationID, command.operationID)
        XCTAssertEqual(repeatedUpdate.nodeID, command.nodeID)
        let updated = try await actor.ingest(tree([node("existing", "Edited", url: "https://updated.test/"), node("ambiguous", "Old", url: "https://ambiguous.test", position: 1)]), for: chromeKey).current
        let receipt = ApplyReceipt(operationID: command.operationID, phase: "update", nodeID: "existing", error: nil, actualURL: "https://updated.test/")
        let updateCompletion = try await poll(actor, changed, updated, receipt: receipt)
        XCTAssertNil(updateCompletion)
        let noFurtherUpdates = try await preview(actor, changed, updated).operations.isEmpty
        XCTAssertTrue(noFurtherUpdates)
    }

    func testConflictingLinkSurvivesAnUnrelatedSuccessfulRunAndScopeReapproval() async throws {
        let (actor, safari, chrome) = try await setup([node("one", "One", url: "https://one.test")], [node("existing", "One", url: "https://one.test")])
        try await actor.approveApply(preview(actor, safari, chrome), largeApproved: false)
        _ = try await poll(actor, safari, chrome)
        let conflictingNode = node("existing", "Chrome Edit", url: "https://chrome-edit.test")
        let conflicting = try await actor.ingest(tree([conflictingNode]), for: chromeKey).current
        let extraSource = try await actor.ingest(tree([node("one", "One", url: "https://one.test"), node("two", "Two", url: "https://two.test", position: 1)]), for: safariKey).current
        let next = try await preview(actor, extraSource, conflicting)
        XCTAssertEqual(next.operations.count, 1)
        XCTAssertEqual(next.operations.first?.source.externalID, "two")
        XCTAssertEqual(next.held.count, 1)
        try await actor.approveApply(next, largeApproved: false)
        let response = try await poll(actor, extraSource, conflicting)
        let create = try XCTUnwrap(response)
        let staged = try await actor.ingest(tree([conflictingNode, node("new-two", create.title, url: create.url, position: 1)]), for: chromeKey).current
        _ = try await poll(actor, extraSource, staged)
        let finalized = try await actor.ingest(tree([conflictingNode, node("new-two", "Two", url: create.url, position: 1)]), for: chromeKey).current
        _ = try await poll(actor, extraSource, finalized)
        _ = try await actor.approveScope(safari: extraSource, chrome: finalized, safariRoot: "managed", chromeRoot: "managed", installationID: installation)
        let later = try await preview(try SyncCoordinator(url: url), extraSource, finalized)
        XCTAssertTrue(later.operations.isEmpty)
        XCTAssertEqual(later.held.count, 1)
    }

    func testSourceChangeAfterFolderCreateKeepsUncertainJournal() async throws {
        let (actor, safari, chrome) = try await setup([node("folder", "New Folder"), node("leaf", "Leaf", url: "https://leaf.test", parent: "folder")])
        try await actor.approveApply(preview(actor, safari, chrome), largeApproved: false)
        let folderResponse = try await poll(actor, safari, chrome)
        let command = try XCTUnwrap(folderResponse)
        let staged = try await actor.ingest(tree([node("created-folder", command.title)]), for: chromeKey).current
        let changed = try await actor.ingest(tree([node("folder", "Edited Folder"), node("leaf", "Leaf", url: "https://leaf.test", parent: "folder")]), for: safariKey).current
        let stoppedCommand = try await poll(actor, changed, staged)
        XCTAssertNil(stoppedCommand)
        do { _ = try await preview(actor, changed, staged); XCTFail("A staged folder must not be duplicated") } catch {}
    }

    func testInputChangeBeforeFirstWriteCanBeReviewedAgain() async throws {
        let (actor, safari, chrome) = try await setup([node("one", "One", url: "https://one.test")])
        try await actor.approveApply(preview(actor, safari, chrome), largeApproved: false)
        let changed = try await actor.ingest(tree([node("one", "Changed", url: "https://one.test")]), for: safariKey).current
        let stoppedCommand = try await poll(actor, changed, chrome)
        XCTAssertNil(stoppedCommand)
        let revisedCount = try await preview(actor, changed, chrome).operations.count
        XCTAssertEqual(revisedCount, 1)
    }

    func testLargeBatchRequiresAdditionalApprovalAndProfileMismatchHasNoCommand() async throws {
        let (actor, safari, chrome) = try await setup((0..<25).map { node("s\($0)", "Item \($0)", url: "https://item.test/\($0)", position: $0) })
        let plan = try await preview(actor, safari, chrome)
        XCTAssertTrue(plan.requiresLargeApproval)
        do { try await actor.approveApply(plan, largeApproved: false); XCTFail("Expected extra approval") } catch {}
        let noApprovedRuns = try await actor.applyState().1.isEmpty
        XCTAssertTrue(noApprovedRuns)
        try await actor.approveApply(plan, largeApproved: true)
        do { _ = try await actor.pollApply(safari: safari, chrome: chrome, installationID: UUID(), receipt: nil, executionProtocol: 1); XCTFail("Wrong installation") } catch {}
        let pendingStatus = try await actor.applyState().1.first?.operations.first?.status
        XCTAssertEqual(pendingStatus, "pending")
        let approvedPhase = try await poll(actor, safari, chrome)?.phase
        XCTAssertEqual(approvedPhase, "create")
    }

    func testNestedCreatesKeepSeparateIDsAndRepeatWithoutChanges() async throws {
        let (actor, safari, initial) = try await setup([
            node("folder", "Nested"), node("one", "One", url: "https://same.test", parent: "folder"),
            node("two", "Two", url: "https://same.test", parent: "folder", position: 1),
        ])
        let plan = try await preview(actor, safari, initial)
        XCTAssertEqual(plan.operations.count, 3)
        try await actor.approveApply(plan, largeApproved: true)
        var chrome = initial
        var nodes = tree([]).nodes
        var createdIDs: [String] = []
        var phases: [String] = []
        while let command = try await poll(actor, safari, chrome) {
            phases.append(command.phase)
            XCTAssertLessThanOrEqual(phases.count, 6)
            if command.phase == "create" {
                let id = "created-\(createdIDs.count)"
                createdIDs.append(id)
                let position = nodes.filter { $0.parentID == command.parentID }.count
                nodes.append(node(id, command.title, url: command.url, parent: command.parentID, position: position))
            } else {
                let index = try XCTUnwrap(nodes.firstIndex { $0.externalID == command.nodeID })
                let before = nodes[index]
                nodes[index] = node(before.externalID, command.title, url: before.url, parent: before.parentID, position: before.position)
            }
            chrome = try await actor.ingest(ParsedTree(nodes: nodes, warnings: []), for: chromeKey).current
        }
        XCTAssertEqual(phases, ["create", "finalize", "create", "finalize", "create", "finalize"])
        XCTAssertEqual(Set(createdIDs).count, 3)
        XCTAssertEqual(chrome.nodes.filter { $0.url == "https://same.test" }.count, 2)
        let next = try await preview(actor, safari, chrome)
        XCTAssertTrue(next.operations.isEmpty)
        XCTAssertTrue(next.held.isEmpty)
    }

    func testCancellationAfterDispatchNeverGeneratesAnotherCreate() async throws {
        let (actor, safari, chrome) = try await setup([node("folder", "Folder")])
        try await actor.approveApply(preview(actor, safari, chrome), largeApproved: false)
        let first = try await poll(actor, safari, chrome)
        XCTAssertEqual(first?.phase, "create")
        try await actor.cancelApply()
        let restarted = try SyncCoordinator(url: url)
        do { _ = try await preview(restarted, safari, chrome); XCTFail("Uncertain dispatched create must stay held") } catch {}
        let repeatCommand = try await poll(restarted, safari, chrome)
        XCTAssertNil(repeatCommand)
    }

    @MainActor
    func testAppApprovalAndPullTransportRequireFreshInputsAndKeepReadButtonReadOnly() async throws {
        let file = directory.appendingPathComponent("safari.plist")
        let plist: [String: Any] = ["WebBookmarkFileVersion": 1, "WebBookmarkType": "WebBookmarkTypeList",
            "WebBookmarkUUID": "source-root", "Title": "Safari", "Children": [[
                "WebBookmarkType": "WebBookmarkTypeList", "WebBookmarkUUID": "source-managed", "Title": "Managed", "Children": [[
                    "WebBookmarkType": "WebBookmarkTypeLeaf", "WebBookmarkUUID": "source-leaf",
                    "URIDictionary": ["title": "New"], "URLString": "https://new.test/",
                ]],
            ]]]
        try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0).write(to: file)
        let suite = "BookmarkBridgeApply-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = PreviewModel(directory: directory, defaults: defaults, safariURL: file)
        await model.refreshSafari()
        let initial = Data("""
            [{"id":"0","title":"","children":[{"id":"1","title":"Bar","parentId":"0","index":0,"folderType":"bookmarks-bar","children":[{"id":"5","title":"Managed","parentId":"1","index":0,"children":[]},{"id":"9","title":"Outside","url":"https://outside.test/","parentId":"1","index":1}]}]}]
            """.utf8)
        func request(_ type: MessageEnvelope.Kind, tree: Data, receipt: ApplyReceipt? = nil, start: Bool = false) async throws -> MessageResponse {
            let nodes = try JSONDecoder().decode([ChromeBookmark].self, from: tree)
            let message = MessageEnvelope(protocolVersion: 1, requestId: UUID(), type: type, profileKey: model.profile,
                                          payload: .init(nodes: nodes), installationID: installation, receipt: receipt, startApply: start, executionProtocol: 2)
            return try JSONDecoder().decode(MessageResponse.self, from: await model.receive(JSONEncoder().encode(message)))
        }
        let observed = try await request(.snapshot, tree: initial)
        XCTAssertTrue(observed.accepted)
        XCTAssertNil(observed.command)
        model.safariFolder = "source-managed"
        model.chromeFolder = "5"
        await model.approveFolders()
        XCTAssertNotNil(model.scope)
        await model.previewSync()
        XCTAssertEqual(model.applyPlan?.sync?.chromeEdits.count, 1)
        model.largeApproved = true
        await model.approveSync()
        XCTAssertEqual(model.applyHistory.first?.sync?.chromeIndex, 0)
        let readOnly = try await request(.snapshot, tree: initial)
        XCTAssertNil(readOnly.command)
        let polled = try await request(.applyPoll, tree: initial)
        let create = try XCTUnwrap(polled.command)
        XCTAssertEqual(create.phase, "create")
        let staged = Data(String(decoding: initial, as: UTF8.self).replacingOccurrences(of: "\"children\":[]", with:
            "\"children\":[{\"id\":\"new-id\",\"title\":\"\(create.title)\",\"url\":\"https://new.test/\",\"parentId\":\"5\",\"index\":0}]").utf8)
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
        await model.approveFolders()
        XCTAssertNotNil(model.lastSyncedAt)
        await model.previewSync()
        XCTAssertTrue(model.applyPlan?.sync?.chromeEdits.isEmpty == true)
        let original = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        XCTAssertEqual(try Data(contentsOf: file), original)

        let edited = Data(String(decoding: finalized, as: UTF8.self).replacingOccurrences(of: "\"title\":\"New\"", with: "\"title\":\"Edited in Chrome\"").utf8)
        _ = try await request(.snapshot, tree: edited)
        await model.previewSync()
        XCTAssertEqual(model.applyPlan?.sync?.safariEdits.map(\.kind), [.updated])
        model.largeApproved = true
        await model.approveSync()
        XCTAssertEqual(model.applyHistory.first?.status, "prepared")
        XCTAssertEqual(try Data(contentsOf: file), original)
        let write = try await request(.applyPoll, tree: edited)
        XCTAssertTrue(write.accepted)
        XCTAssertNil(write.command)
        XCTAssertEqual(write.syncPhase, .waitingForChrome)
        XCTAssertEqual(write.lastSyncedAt, lastSyncedAt)
        XCTAssertEqual(model.syncStatus, ApplyRunNotice.safariVerified.label)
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

    func testProtectedTargetAndEmptySourceCannotProduceOperations() async throws {
        let (actor, safari, chrome) = try await setup([node("one", "One", url: "https://one.test")])
        do { _ = try await actor.approveScope(safari: safari, chrome: chrome, safariRoot: "managed", chromeRoot: "root", installationID: installation); XCTFail("Protected root") } catch {}
        var protected = node("managed", "Managed", parent: "root")
        protected.unmodifiable = true
        let locked = try await actor.ingest(ParsedTree(nodes: [node("root", "Root", parent: nil, protected: true), protected], warnings: []), for: chromeKey).current
        do { _ = try await preview(actor, safari, locked); XCTFail("Managed target") } catch {}
        let empty = try await actor.ingest(tree([]), for: safariKey).current
        do { _ = try await preview(actor, empty, chrome); XCTFail("Empty source") } catch {}
    }
}
