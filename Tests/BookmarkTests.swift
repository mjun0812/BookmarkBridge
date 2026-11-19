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
        XCTAssertEqual(chrome.filter { $0.url == "https://bookmarkbridge.example/guide?lang=ja" }.count, 2)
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
        XCTAssertTrue(try store.accept(changed, for: key).changes.isEmpty)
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
        XCTAssertThrowsError(try store.accept(duplicate, for: key))
        let missingRoot = ParsedTree(nodes: try tree().nodes.filter { $0.externalID != "2" }, warnings: [])
        XCTAssertThrowsError(try store.accept(missingRoot, for: key))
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

    func testCrossBrowserComparisonPreservesMultiplicityWithoutMatchingIDs() throws {
        let first = try store().accept(tree(), for: key).current
        let second = try store().accept(tree(), for: SourceKey(source: .safari, profile: "other")).current
        XCTAssertTrue(CrossBrowserComparison.differences(safari: second, chrome: first).isEmpty)
        var nodes = try tree().nodes
        nodes.append(ExternalNode(externalID: "copy", title: "資料 A", url: "https://bookmarkbridge.example/guide?lang=ja", parentID: "5", position: 3, protectedRoot: false))
        let extra = try store().accept(ParsedTree(nodes: nodes, warnings: []), for: key).current
        let diff = CrossBrowserComparison.differences(safari: second, chrome: extra)
        XCTAssertEqual(diff.count, 1)
        XCTAssertEqual(diff.first?.safariCount, 1)
        XCTAssertEqual(diff.first?.chromeCount, 2)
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

    func testCrossBrowserComparisonKeepsFolderNamesSeparateFromPathSeparators() throws {
        let folders = [
            ExternalNode(externalID: "root", title: "", url: nil, parentID: nil, position: 0, protectedRoot: true),
            ExternalNode(externalID: "a", title: "A", url: nil, parentID: "root", position: 0, protectedRoot: false),
            ExternalNode(externalID: "b", title: "B", url: nil, parentID: "a", position: 0, protectedRoot: false),
            ExternalNode(externalID: "joined", title: "A / B", url: nil, parentID: "root", position: 1, protectedRoot: false),
        ]
        let safari = try store().accept(ParsedTree(nodes: folders + [
            ExternalNode(externalID: "leaf", title: "Leaf", url: "https://same.test", parentID: "b", position: 0, protectedRoot: false),
        ], warnings: []), for: SourceKey(source: .safari, profile: "paths")).current
        let chrome = try store().accept(ParsedTree(nodes: folders + [
            ExternalNode(externalID: "leaf", title: "Leaf", url: "https://same.test", parentID: "joined", position: 0, protectedRoot: false),
        ], warnings: []), for: key).current
        let differences = CrossBrowserComparison.differences(safari: safari, chrome: chrome)
        XCTAssertEqual(differences.count, 2)
        XCTAssertEqual(Set(differences.map(\.id)).count, 2)
        XCTAssertEqual(Set(differences.map(\.path)).count, 2)
        XCTAssertTrue(differences.contains { $0.safariCount == 1 && $0.chromeCount == 0 })
        XCTAssertTrue(differences.contains { $0.safariCount == 0 && $0.chromeCount == 1 })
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
    private let coordinator: PreviewCoordinator
    private var holds: [Hold] = []

    init(url: URL) { coordinator = try! PreviewCoordinator(url: url) }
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
