import GRDB
import XCTest
@testable import BookmarkBridge

final class BidirectionalSyncTests: XCTestCase {
    private let safari = SourceKey(source: .safari, profile: "p4")
    private let installation = UUID()
    /// The app keeps Chrome reads per extension installation, under the name the connection gives them.
    private var connection: ChromeConnection { ChromeConnection(profileDirectory: "Default", installationID: installation) }
    private var chrome: SourceKey { connection.chromeKey }
    private var directory: URL!
    private var fakeChrome: FakeChrome!
    private var plist: URL { directory.appendingPathComponent("Bookmarks.plist") }
    private var database: URL { directory.appendingPathComponent("sync.sqlite") }
    private var backups: URL { directory.appendingPathComponent("raw") }

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        fakeChrome = try FakeChrome(in: directory)
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: directory) }

    @MainActor
    func testSyncLogShowsPreviewApprovalDispatchAndVerificationAfterRestart() async throws {
        let source = directory.appendingPathComponent("original.plist")
        let title = "Private Bookmark Title"
        let url = "https://private-sync-log.example/path?secret=token"
        let extra = withURL(url, id: "private-safari-id", title: title)
        let existing = defaultChildren()
        let original = try seedSafari(a: existing + [extra], at: source)
        try FileManager.default.copyItem(at: source, to: plist)
        let suite = "BookmarkBridgeTests-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = PreviewModel(directory: directory, defaults: defaults, safariURL: plist, chrome: fakeChrome)
        await model.refreshSafari()
        _ = try await receiveChrome(chromeTree(), in: model, type: .snapshot)
        await model.syncContentsSettled()
        let plan = try XCTUnwrap(model.applyPlan)
        XCTAssertEqual(plan.sync?.chromeEdits.count, 1)
        await model.approveSync()
        XCTAssertEqual(model.applyHistory.first?.id, plan.id)

        let dispatched = try await receiveChrome(chromeTree(), in: model, type: .applyPoll)
        let create = try XCTUnwrap(dispatched.command)
        XCTAssertEqual(create.phase, "create")
        let staged = chromeTree(a: existing + [withTitle(extra, create.title)])
        let stagingResult = try await receiveChrome(staged, in: model, type: .applyPoll)
        XCTAssertEqual(stagingResult.command?.phase, "finalize")
        let finished = try await receiveChrome(chromeTree(a: existing + [extra]), in: model, type: .applyPoll)
        XCTAssertEqual(finished.syncPhase, .synced)
        XCTAssertEqual(try Data(contentsOf: plist), original)

        let reopened = PreviewModel(directory: directory, defaults: defaults, safariURL: plist, chrome: fakeChrome)
        let entries = try XCTUnwrap(reopened.syncEvents).entries()
        XCTAssertFalse(entries.contains { entry in
            switch entry.event {
            case .acquiring, .acquired: true
            default: false
            }
        })
        XCTAssertTrue(entries.contains { $0.event == .syncEnabled })
        let planEvents = entries.filter { $0.planID == plan.id }.reversed().map(\.event)
        XCTAssertEqual(planEvents, [.approved, .chromeCommand(.create),
                                    .chromeVerified(.create), .chromeCommand(.finalize), .chromeVerified(.finalize), .completed])
        XCTAssertEqual(entries.map(\.id), entries.map(\.id).sorted(by: >))
        await reopened.restoreApplyState()
        XCTAssertEqual(reopened.applyHistory.first?.status, "complete")

        let storage = try SnapshotStore(url: directory.appendingPathComponent("observations.sqlite"))
        let contents = try await storage.database.read { db in
            try Data.fetchAll(db, sql: "SELECT event FROM sync_events").map { String(decoding: $0, as: UTF8.self) }.joined()
        }
        for value in [title, "private-sync-log.example", "secret=token", installation.uuidString, "private-safari-id", create.title] {
            XCTAssertFalse(contents.contains(value))
        }
    }

    /// Sends the tree as the extension installation would. A model not connected to Chrome yet pairs with that installation first.
    @MainActor
    private func receiveChrome(_ tree: ParsedTree, in model: PreviewModel, type: MessageEnvelope.Kind,
                               receipt: ApplyReceipt? = nil, attempt: ApplyAttempt? = nil) async throws -> MessageResponse {
        if model.chromeConnection == nil { try await model.pair(installationID: installation, through: fakeChrome) }
        let grouped = Dictionary(grouping: tree.nodes, by: \.parentID)
        func encode(_ node: ExternalNode) -> ChromeBookmark {
            ChromeBookmark(id: node.externalID, title: node.title, url: node.url, parentId: node.parentID,
                           index: node.position, folderType: tree.syncRoots[node.externalID].map { $0 == .bar ? "bookmarks-bar" : "other" },
                           children: node.url == nil ? (grouped[node.externalID] ?? []).map(encode) : nil)
        }
        let message = MessageEnvelope(protocolVersion: 1, requestId: UUID(), type: type,
                                      payload: .init(nodes: (grouped[nil] ?? []).map(encode)), installationID: installation,
                                      receipt: receipt, executionProtocol: 3, attempt: attempt)
        let response = await model.receive(try JSONEncoder().encode(message))
        return try JSONDecoder().decode(MessageResponse.self, from: response)
    }

    func testSyncLogRecordsChromeFailureReasonWithoutBrowserText() async throws {
        let actor = try coordinator()
        _ = try seedSafari()
        try await establishBaseline(actor)
        _ = try seedSafari(a: [withTitle(defaultChildren()[0], "Safari changed")] + Array(defaultChildren().dropFirst()))
        let incoming = chromeTree()
        let prepared = try await poll(actor, chrome: incoming)
        let command = try XCTUnwrap(prepared.0)
        let run = try XCTUnwrap(prepared.1.planID)
        XCTAssertEqual(command.phase, "update")
        let (s, c) = try await acquire(actor, chrome: incoming)
        let receipt = ApplyReceipt(operationID: command.operationID, phase: command.phase, nodeID: nil,
                                   error: "Private Title, https://private-browser.example/error")
        let failure = try await actor.poll(safari: s, chrome: c, installationID: installation,
            receipt: receipt, executionProtocol: 3, attempt: nil)
        XCTAssertEqual(failure.1.phase, .review)
        _ = try await poll(actor, chrome: incoming)
        let entries = try actor.events.entries().filter { $0.planID == run }.map(\.event)
        XCTAssertEqual(entries, [.applyFailed(.chromeRejected), .automaticPlan(safari: 0, chrome: 1)])
        let contents = try await SnapshotStore(url: database).database.read { db in
            try Data.fetchAll(db, sql: "SELECT event FROM sync_events").map { String(decoding: $0, as: UTF8.self) }.joined()
        }
        XCTAssertFalse(contents.contains("Private Title"))
        XCTAssertFalse(contents.contains("private-browser.example"))
    }

    func testFirstSyncPlansAdditionsToAChromeProfileWithOnlyFolders() async throws {
        let actor = try coordinator()
        let original = try seedSafari()
        let emptyChrome = chromeTree(nodes: chromeTree().nodes.filter { $0.url == nil })
        let (source, target) = try await acquire(actor, chrome: emptyChrome)
        _ = try await actor.enableSync(safari: source, chrome: target, installationID: installation)

        let restarted = try coordinator()
        let plan = try await preview(restarted, chrome: emptyChrome)
        XCTAssertTrue(plan.sync?.initial == true)
        XCTAssertEqual(plan.sync?.chromeEdits.map(\.kind), [.added, .added, .added])
        XCTAssertTrue(plan.sync?.safariEdits.isEmpty == true)
        XCTAssertEqual(try Data(contentsOf: plist), original)
    }

    func testIgnoreRulesKeepSubtreesAndMatchingURLsOutOfTheInitialUnion() async throws {
        let actor = try coordinator()
        let domain = try SyncIgnoreRule(pattern: "  *.Example.COM  ")
        let url = try SyncIgnoreRule(pattern: "https://match.example/private/*")
        let exact = try SyncIgnoreRule(pattern: "match.example")
        XCTAssertThrowsError(try SyncIgnoreRule(pattern: "example.*.com"))
        let chromeOnly = [
            withURL("https://deep.Sub.EXAMPLE.com:443/public", id: "subdomain"),
            withURL("https://example.com/safe", id: "apex"),
            withURL("https://fakeexample.com/safe", id: "lookalike"),
            withURL("https://elsewhere.test/?next=www.example.com", id: "query"),
            withURL("https://match.example/private/?q=x#frag", id: "exact-host"),
            withURL("https://sub.match.example/public", id: "sub-of-exact-host"),
        ]
        let initial = try seedSafari(a: defaultChildren() + [
            withURL("https://match.example/private/", id: "url-match"),
            withURL("https://match.example/Private/", id: "case-sensitive"),
        ], b: [leaf("private-safari", "Private Safari", "private")])
        let tree = chromeTree(a: defaultChildren() + chromeOnly, b: [leaf("private-chrome", "Private Chrome", "private")])
        let (s, c) = try await acquire(actor, chrome: tree)
        let scope = try await actor.enableSync(safari: s, chrome: c, installationID: installation)
        _ = try await actor.updateIgnoreRules([.folder(.bar, ["B"]), domain, url, exact], for: scope)

        let plan = try await preview(try coordinator(), chrome: tree)
        let batch = try XCTUnwrap(plan.sync)
        let excluded = try XCTUnwrap(batch.preview?.excluded)
        XCTAssertEqual(Set(excluded.filter { $0.browser == .safari }.map(\.node.externalID)), ["b", "private-safari", "url-match", "case-sensitive"])
        XCTAssertEqual(Set(excluded.filter { $0.browser == .chrome }.map(\.node.externalID)), ["b", "private-chrome", "subdomain", "exact-host"])
        XCTAssertTrue(plan.held.isEmpty)
        XCTAssertTrue(batch.chromeEdits.isEmpty)
        XCTAssertEqual(Set(batch.safariEdits.compactMap(\.after?.title)), ["apex", "lookalike", "query", "sub-of-exact-host"])
        XCTAssertEqual(try Data(contentsOf: plist), initial)

        // Remove the exact-host rule to exercise full-URL matching independently.
        let saved = try XCTUnwrap(plan.scope.ignore)
        XCTAssertEqual(saved.rules, [.folder(.bar, ["B"]), .domain("*.example.com"), url, exact])
        _ = try await actor.updateIgnoreRules([.folder(.bar, ["B"]), domain, url], for: plan.scope)
        let urlOnly = try await preview(actor, chrome: tree)
        let urls = try XCTUnwrap(urlOnly.sync?.preview?.excluded).map(\.node.externalID)
        XCTAssertTrue(urls.contains("url-match"))
        XCTAssertFalse(urls.contains("case-sensitive"))
        XCTAssertTrue(urls.contains("exact-host"))
    }

    func testIgnoreRulesPreserveBothBrowsersWhileApplyingAdjacentEdits() async throws {
        let actor = try coordinator(writeback: true)
        let original = directory.appendingPathComponent("source.plist")
        let sourceData = try seedSafari(at: original)
        try FileManager.default.copyItem(at: original, to: plist)
        try await establishBaseline(actor)
        let state = try await actor.applyState()
        let scope = try XCTUnwrap(state.scope)
        let stale = try await preview(actor, chrome: chromeTree())
        let rules: [SyncIgnoreRule] = [.folder(.bar, ["B"]), try .init(pattern: "https://sync.example/two")]
        let revised = try await actor.updateIgnoreRules(rules, for: scope)
        await assertApprovalRejected(actor, stale, large: true, deletes: true)

        let left = defaultChildren()
        _ = try seedSafari(a: [withTitle(left[0], "Safari edit"), left[1], left[2]], b: [leaf("only-safari", "Safari only", "private")])
        let right = [withTitle(left[2], "Chrome edit"), left[1], left[0]]
        let privateChrome = [leaf("only-chrome", "Chrome only", "private")]
        let chromeBefore = chromeTree(a: right, b: privateChrome)
        let awaitingReview = try await poll(actor, chrome: chromeBefore)
        XCTAssertEqual(awaitingReview.1.phase, .waitingForApproval)
        XCTAssertNil(awaitingReview.0)

        let reopened = try coordinator(writeback: true)
        let plan = try await preview(reopened, chrome: chromeBefore)
        let batch = try XCTUnwrap(plan.sync)
        XCTAssertEqual(plan.scope.ignore, revised.ignore)
        XCTAssertEqual(batch.safariEdits.map(\.kind), [.reordered, .updated])
        XCTAssertEqual(batch.chromeEdits.map(\.kind), [.updated])
        XCTAssertEqual(Set(try XCTUnwrap(batch.preview?.excluded).map(\.node.externalID)), ["b", "two", "only-chrome", "only-safari"])
        try await reopened.approveSync(plan, largeApproved: true, deletesApproved: false)
        do {
            _ = try await reopened.updateIgnoreRules([], for: plan.scope)
            XCTFail("Rules changed during an approved run")
        } catch is ApplyError {}

        let safariWrite = try await poll(reopened, chrome: chromeBefore)
        XCTAssertEqual(safariWrite.1.phase, .waitingForChrome)
        let written = try SafariReader.read(plist).nodes
        XCTAssertEqual(written.filter { $0.parentID == "a" }.map(\.externalID), ["three", "one", "two"])
        XCTAssertEqual(written.first { $0.externalID == "three" }?.title, "Chrome edit")
        let safariExcluded = Set(["b", "two", "only-safari"])
        for node in written where safariExcluded.contains(node.externalID) {
            let before = try XCTUnwrap(plan.safari.externalNodes.first { $0.externalID == node.externalID })
            XCTAssertEqual(node, place(before, in: try XCTUnwrap(before.parentID), at: node.position))
        }
        let raw = try XCTUnwrap(PropertyListSerialization.propertyList(from: Data(contentsOf: plist), format: nil) as? [String: Any])
        let changes = try XCTUnwrap((raw["Sync"] as? [String: Any])?["Changes"] as? [[String: Any]])
        XCTAssertTrue(safariExcluded.isDisjoint(with: changes.compactMap { $0["BookmarkUUID"] as? String }))
        XCTAssertEqual(try Data(contentsOf: original), sourceData)

        let restarted = try coordinator(writeback: true)
        let chromeWrite = try await poll(restarted, chrome: chromeBefore)
        let command = try XCTUnwrap(chromeWrite.0)
        XCTAssertEqual(command.phase, "update")
        XCTAssertEqual(command.nodeID, "one")
        XCTAssertEqual(command.expectedIndex, 2)
        let chromeAfter = chromeTree(a: [right[0], right[1], withTitle(right[2], "Safari edit")], b: privateChrome)
        let finished = try await poll(restarted, chrome: chromeAfter)
        XCTAssertEqual(finished.1.phase, .synced)
        let noChanges = try await poll(restarted, chrome: chromeAfter)
        XCTAssertEqual(noChanges.1.phase, .upToDate)
        XCTAssertNil(noChanges.0)
    }

    func testReturningBookmarkPairsWithCopyAddedDuringExclusion() async throws {
        let actor = try coordinator()
        _ = try seedSafari(b: [leaf("original", "Shared", "shared")])
        let (s, c) = try await acquire(actor, chrome: chromeTree())
        let scope = try await actor.enableSync(safari: s, chrome: c, installationID: installation)
        _ = try await actor.updateIgnoreRules([.url("https://sync.example/shared")], for: scope)
        let ignored = try await preview(actor, chrome: chromeTree())
        try await actor.approveSync(ignored, largeApproved: false, deletesApproved: false)
        let finished = try await poll(actor, chrome: chromeTree())
        XCTAssertEqual(finished.1.phase, .synced)

        let state = try await actor.applyState()
        _ = try await actor.updateIgnoreRules([], for: XCTUnwrap(state.scope))
        let plan = try await preview(actor, chrome: chromeTree(b: [leaf("copy", "Shared", "shared")]))
        let batch = try XCTUnwrap(plan.sync)
        XCTAssertTrue(plan.held.isEmpty)
        XCTAssertEqual(batch.preview?.conflicts.count, 0)
        XCTAssertTrue(batch.safariEdits.isEmpty)
        XCTAssertTrue(batch.chromeEdits.isEmpty)
        XCTAssertEqual(batch.desired.first { $0.safariID == "original" }?.chromeID, "copy")
    }

    func testRemovingARuleReintroducesAOneSidedBookmarkWithoutDeletion() async throws {
        let actor = try coordinator(writeback: true)
        _ = try seedSafari()
        try await establishBaseline(actor)
        let state = try await actor.applyState()
        let scope = try XCTUnwrap(state.scope)
        let rule = try SyncIgnoreRule(pattern: "https://sync.example/two")
        let ignored = try await actor.updateIgnoreRules([rule], for: scope)
        // The Safari counterpart has moved and changed, while Chrome still matches the rule.
        let changed = withURL("https://outside.example/renamed", id: "two", title: "Local edit")
        _ = try seedSafari(a: [defaultChildren()[0], defaultChildren()[2]], b: [changed])
        let initial = try await preview(actor, chrome: chromeTree())
        XCTAssertEqual(Set(try XCTUnwrap(initial.sync?.preview?.excluded).map(\.browser)), [.safari, .chrome])
        XCTAssertTrue(initial.sync?.safariEdits.isEmpty == true)
        XCTAssertTrue(initial.sync?.chromeEdits.isEmpty == true)

        // Remove the rule before any plan using it has been approved.
        _ = try await actor.updateIgnoreRules([], for: ignored)
        let missingOnChrome = chromeTree(a: [defaultChildren()[0], defaultChildren()[2]])
        let plan = try await preview(try coordinator(writeback: true), chrome: missingOnChrome)
        XCTAssertTrue(plan.held.isEmpty)
        XCTAssertTrue(plan.sync?.deletes == false)
        XCTAssertTrue(plan.sync?.safariEdits.isEmpty == true)
        XCTAssertEqual(plan.sync?.chromeEdits.map(\.kind), [.added])
        XCTAssertEqual(plan.sync?.chromeEdits.first?.after?.url, changed.url)
    }

    func testRemovingARuleKeepsSurvivorsEvenWhenTheMissingCopyWasNeverObservedMatching() async throws {
        let actor = try coordinator(writeback: true)
        _ = try seedSafari()
        try await establishBaseline(actor)
        let state = try await actor.applyState()
        let scope = try XCTUnwrap(state.scope)
        _ = try await actor.updateIgnoreRules([try .init(pattern: "*.private.example")], for: scope)
        let ignored = try await preview(actor, chrome: chromeTree())
        try await actor.approveSync(ignored, largeApproved: false, deletesApproved: false)
        let finished = try await poll(actor, chrome: chromeTree())
        XCTAssertEqual(finished.1.phase, .synced)

        // Chrome's copy may have matched the rule before it disappeared between observations.
        let stateWithRule = try await actor.applyState()
        _ = try await actor.updateIgnoreRules([], for: XCTUnwrap(stateWithRule.scope))
        let removed = chromeTree(a: [defaultChildren()[0], defaultChildren()[2]])
        let plan = try await preview(actor, chrome: removed)
        XCTAssertTrue(plan.held.isEmpty)
        XCTAssertTrue(plan.sync?.deletes == false)
        XCTAssertTrue(plan.sync?.safariEdits.isEmpty == true)
        XCTAssertEqual(plan.sync?.chromeEdits.map(\.kind), [.added, .reordered])
        XCTAssertEqual(plan.sync?.chromeEdits.first?.after?.url, defaultChildren()[1].url)
    }

    func testPreviouslyExcludedBookmarkRejoinsSafelyWhenNeitherSideStillMatches() async throws {
        let actor = try coordinator(writeback: true)
        _ = try seedSafari()
        try await establishBaseline(actor)
        let state = try await actor.applyState()
        let scope = try XCTUnwrap(state.scope)
        _ = try await actor.updateIgnoreRules([try .init(pattern: "*.private.example")], for: scope)
        let before = try await preview(actor, chrome: chromeTree())
        try await actor.approveSync(before, largeApproved: false, deletesApproved: false)
        _ = try await poll(actor, chrome: chromeTree())

        let remaining = [defaultChildren()[0], defaultChildren()[2]]
        let matching = chromeTree(a: remaining, b: [withURL("https://host.private.example/", id: "two", title: "Moved")])
        let ignored = try await poll(actor, chrome: matching)
        XCTAssertEqual(ignored.1.phase, .upToDate)
        XCTAssertNil(ignored.0)
        let reopened = try coordinator(writeback: true)
        let previewWithIgnoredCopy = try await preview(reopened, chrome: matching)
        XCTAssertEqual(Set(try XCTUnwrap(previewWithIgnoredCopy.sync?.preview?.excluded).map(\.browser)), [.safari, .chrome])

        let plan = try await preview(reopened, chrome: chromeTree(a: remaining))
        XCTAssertTrue(plan.held.isEmpty)
        XCTAssertTrue(plan.sync?.deletes == false)
        XCTAssertTrue(plan.sync?.safariEdits.isEmpty == true)
        XCTAssertEqual(plan.sync?.chromeEdits.first?.kind, .added)
        XCTAssertEqual(plan.sync?.chromeEdits.first?.after?.url, defaultChildren()[1].url)
    }

    func testExcludedDescendantPreventsTheDeletionOfItsParent() async throws {
        let actor = try coordinator(writeback: true)
        let privateLeaf = leaf("private", "Private", "private")
        let source = try seedSafari(b: [privateLeaf])
        try await establishBaseline(actor, chrome: chromeTree(b: [privateLeaf]))
        let state = try await actor.applyState()
        let scope = try XCTUnwrap(state.scope)
        _ = try await actor.updateIgnoreRules([try .init(pattern: "https://sync.example/private")], for: scope)
        let removed = chromeTree(nodes: chromeTree().nodes.filter { $0.externalID != "b" })
        let plan = try await preview(actor, chrome: removed)
        XCTAssertEqual(plan.sync?.preview?.excluded.map(\.node.externalID), ["private"])
        XCTAssertTrue(plan.held.contains {
            if case .excludedDescendant = $0.reason { return true }
            return false
        })
        XCTAssertTrue(plan.sync?.safariEdits.isEmpty == true)
        XCTAssertTrue(plan.sync?.chromeEdits.isEmpty == true)
        await assertApprovalRejected(actor, plan, large: true, deletes: true)
        XCTAssertEqual(try Data(contentsOf: plist), source)
    }

    func testBulkRemovalOffersConfirmationAndBacksUpBeforeDeletionPreview() async throws {
        let actor = try coordinator(writeback: true)
        let original = try seedSafari()
        let withOutside = chromeTree(outside: [leaf("extra-outside", "Extra outside", "extra-outside")])
        try await establishBaseline(actor, chrome: withOutside)
        let reduced = chromeTree(a: [defaultChildren()[0]])
        let trusted = try await actor.saved(chrome)?.current
        let restarted = try coordinator(writeback: true)
        let drop: AcquisitionDrop
        do {
            _ = try await restarted.ingestForSync(reduced, for: chrome, installationID: installation)
            return XCTFail("Bulk removal must wait for confirmation")
        } catch let candidate as AcquisitionDrop { drop = candidate }
        let saved = try await restarted.saved(chrome)?.current
        XCTAssertEqual(saved, trusted)
        let scope = try await restarted.applyState().scope
        XCTAssertEqual(drop.removedIDs, ["two", "three", "extra-outside"])
        XCTAssertEqual(drop.syncedRemovalCount(scope: scope, installationID: installation), 2)
        XCTAssertNil(drop.syncedRemovalCount(scope: scope, installationID: UUID()))

        let folder = directory.appendingPathComponent("Acquisition Backups", isDirectory: true)
        try Data().write(to: folder)
        do {
            _ = try await restarted.confirmDrop(drop)
            return XCTFail("A failed backup must block confirmation")
        } catch is CocoaError {}
        let savedAfterFailure = try await restarted.saved(chrome)?.current
        XCTAssertEqual(savedAfterFailure, trusted)
        try FileManager.default.removeItem(at: folder)

        let accepted = try await restarted.confirmDrop(drop)
        XCTAssertEqual(accepted.previous, trusted)
        XCTAssertEqual(accepted.current.externalNodes, reduced.nodes)
        let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        XCTAssertEqual(files.count, 1)
        let html = try String(contentsOf: XCTUnwrap(files.first), encoding: .utf8)
        for url in ["two", "three", "extra-outside"] { XCTAssertTrue(html.contains("https://sync.example/\(url)")) }

        let plan = try await preview(restarted, chrome: reduced)
        XCTAssertEqual(plan.sync?.safariEdits.map(\.kind), [.deleted, .deleted])
        await assertApprovalRejected(restarted, plan, large: true, deletes: false)
        let (command, status) = try await poll(restarted, chrome: reduced)
        XCTAssertNil(command)
        XCTAssertEqual(status.phase, .waitingForApproval)
        XCTAssertEqual(status.logEvent, .held(.deleteApproval))
        XCTAssertEqual(try Data(contentsOf: plist), original)
    }

    func testSafariBulkRemovalOffersAChromeDeletionPreviewAfterConfirmation() async throws {
        let actor = try coordinator()
        _ = try seedSafari()
        try await establishBaseline(actor)
        let changed = try seedSafari(a: [])
        let drop: AcquisitionDrop
        do {
            _ = try await currentSafari(actor)
            return XCTFail("Bulk removal must wait for confirmation")
        } catch let candidate as AcquisitionDrop { drop = candidate }
        let scope = try await actor.applyState().scope
        XCTAssertEqual(drop.previous.key, safari)
        XCTAssertEqual(drop.syncedRemovalCount(scope: scope, installationID: nil), 3)
        _ = try await actor.confirmDrop(drop)

        let plan = try await preview(actor, chrome: chromeTree())
        XCTAssertEqual(plan.sync?.chromeEdits.map(\.kind), [.deleted, .deleted, .deleted])
        await assertApprovalRejected(actor, plan, large: true, deletes: false)
        XCTAssertEqual(try Data(contentsOf: plist), changed)
    }

    func testChromeChangesUpdateOnlyThePlistCopyAndRecordCloudOperations() async throws {
        let runningTarget = SafariSyncTarget(url: plist, backupDirectory: backups, isSafariRunning: { _ in true })
        let actor = try SyncCoordinator(url: database, safariTarget: runningTarget)
        let original = try seedSafari()
        try await establishBaseline(actor)
        let currentChrome = chromeTree(a: [
            leaf("temporary", "New", "new"), leaf("three", "Three", "three"),
        ], b: [leaf("one", "Updated", "updated")])
        let preview = try await preview(actor, chrome: currentChrome)
        let edits = try XCTUnwrap(preview.sync?.safariEdits)
        XCTAssertEqual(Set(edits.map(\.kind)), [.added, .updated, .moved, .reordered, .deleted])
        XCTAssertTrue(preview.requiresLargeApproval)
        let move = try XCTUnwrap(edits.first { $0.kind == .moved })
        XCTAssertEqual(move.movePaths?.before, "BookmarksBar / A")
        XCTAssertEqual(move.movePaths?.after, "BookmarksBar / B")
        let impact = try XCTUnwrap(preview.sync?.preview?.safariImpact)
        XCTAssertEqual(impact.affected, 3)
        XCTAssertEqual(impact.existing, 5)
        XCTAssertEqual(impact.percentage, 0.6)
        XCTAssertTrue(impact.reachesPercentageLimit)
        XCTAssertFalse(impact.reachesCountLimit)
        let waiting = try await poll(actor, chrome: currentChrome)
        XCTAssertNil(waiting.0)
        XCTAssertEqual(waiting.1.phase, .waitingForApproval)
        XCTAssertEqual(try Data(contentsOf: plist), original)
        await assertApprovalRejected(actor, preview, large: true, deletes: false)
        await assertApprovalRejected(actor, preview, large: false, deletes: true)
        try await actor.approveSync(preview, largeApproved: true, deletesApproved: true)

        let runningPoll = try await poll(actor, chrome: currentChrome)
        XCTAssertNil(runningPoll.0)
        XCTAssertEqual(runningPoll.1.phase, .waitingForSafari)
        XCTAssertEqual(runningPoll.1.logEvent, .held(.safariWrite(.safariRunning)))
        XCTAssertEqual(try Data(contentsOf: plist), original)
        let waitingState = try await actor.applyState()
        let previousSync = try XCTUnwrap(waitingState.lastSyncedAt)
        XCTAssertNil(waitingState.history.first?.sync?.expectedSafari)

        let closed = try coordinator(writeback: true)
        let writePoll = try await poll(closed, chrome: currentChrome)
        XCTAssertNil(writePoll.0)
        XCTAssertEqual(writePoll.1.phase, .waitingForChrome)
        let writtenState = try await closed.applyState()
        XCTAssertEqual(writtenState.lastSyncedAt, previousSync)
        let tree = try SafariReader.read(plist).nodes
        XCTAssertEqual(tree.filter { $0.parentID == "a" }.map(\.title), ["New", "Three"])
        XCTAssertEqual(tree.first { $0.externalID == "one" }?.parentID, "b")
        XCTAssertEqual(tree.first { $0.externalID == "one" }?.url, "https://sync.example/updated")
        XCTAssertFalse(tree.contains { $0.externalID == "two" })
        XCTAssertEqual(tree.first { $0.externalID == "outside" }?.title, "Outside")
        let raw = try XCTUnwrap(PropertyListSerialization.propertyList(from: Data(contentsOf: plist), format: nil) as? [String: Any])
        let sync = try XCTUnwrap(raw["Sync"] as? [String: Any])
        let changes = try XCTUnwrap(sync["Changes"] as? [[String: Any]])
        XCTAssertEqual(changes.first?["Type"] as? String, "Existing")
        XCTAssertEqual(Set(changes.dropFirst().compactMap { $0["Type"] as? String }), ["Add", "Modify", "Delete"])
        XCTAssertTrue(changes.contains { $0["Type"] as? String == "Modify" && $0["IsMove"] as? Bool == true })
        let files = try FileManager.default.contentsOfDirectory(at: backups, includingPropertiesForKeys: nil)
        XCTAssertEqual(files.count, 1)
        XCTAssertEqual(try Data(contentsOf: files[0].appendingPathComponent("Bookmarks.plist")), original)

        let afterWrite = try Data(contentsOf: plist)
        let restarted = try coordinator(writeback: true)
        let finish = try await poll(restarted, chrome: currentChrome)
        XCTAssertEqual(finish.1.phase, .synced)
        let finishedState = try await restarted.applyState()
        let completedAt = try XCTUnwrap(finishedState.lastSyncedAt)
        XCTAssertGreaterThanOrEqual(completedAt, previousSync)
        let again = try await poll(restarted, chrome: currentChrome)
        XCTAssertNil(again.0)
        XCTAssertEqual(again.1.phase, .upToDate)
        XCTAssertEqual(try Data(contentsOf: plist), afterWrite)
        let finalState = try await coordinator(writeback: true).applyState()
        XCTAssertEqual(finalState.lastSyncedAt, completedAt)
        XCTAssertEqual(finalState.history.first?.status, "complete")
        XCTAssertEqual(finalState.history.count, 2)
        let entries = try restarted.events.entries().filter { $0.planID == preview.id }.reversed().map(\.event)
        let editCount = edits.count
        XCTAssertEqual(entries, [.approved, .applyingSafari(count: editCount), .held(.safariWrite(.safariRunning)),
                                 .applyingSafari(count: editCount), .safariVerified(count: editCount), .completed])
    }

    func testRestartVerifiesAnAtomicSafariWriteBeforeItCanRunAgain() async throws {
        let actor = try coordinator(writeback: true)
        let original = try seedSafari()
        try await establishBaseline(actor)
        let current = chromeTree(a: defaultChildren() + [leaf("new-chrome", "New", "new")])
        var plan = try await preview(actor, chrome: current)
        try await actor.approveSync(plan, largeApproved: true, deletesApproved: false)
        var batch = try XCTUnwrap(plan.sync)
        let writer = SafariWriter(url: plist)
        let pendingWrite = try SafariWriter.plan(batch.safariOperations(), in: Set(batch.rootIDs(in: .safari)), from: writer.read())
        batch.expectedSafari = pendingWrite.tree.nodes
        plan.sync = batch
        // Simulate process exit after the atomic replacement and before its observation is saved.
        try SnapshotStore(url: database).saveRun(plan)
        try FileManager.default.createDirectory(at: backups, withIntermediateDirectories: false)
        let backup = try XCTUnwrap(writer.apply(pendingWrite, backupIn: backups))
        XCTAssertEqual(try Data(contentsOf: backup), original)
        let written = try Data(contentsOf: plist)

        let restarted = try coordinator(writeback: true)
        let result = try await poll(restarted, chrome: current)
        XCTAssertNil(result.0)
        XCTAssertEqual(result.1.phase, .synced)
        XCTAssertEqual(try Data(contentsOf: plist), written)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: backups.path).count, 1)
    }

    func testSafariChangesSendScopedChromeOperationsAndResumeFromTheStagedCreate() async throws {
        let actor = try coordinator()
        _ = try seedSafari()
        try await establishBaseline(actor)
        _ = try seedSafari(a: [leaf("new-safari", "New", "new"), leaf("three", "Three", "three")],
                           b: [leaf("one", "Updated", "updated")])
        var incoming = chromeTree()
        let plan = try await preview(actor, chrome: incoming)
        XCTAssertEqual(Set(try XCTUnwrap(plan.sync?.chromeEdits).map(\.kind)), [.added, .updated, .moved, .reordered, .deleted])
        XCTAssertTrue(try XCTUnwrap(plan.sync?.safariEdits).isEmpty)
        try await actor.approveSync(plan, largeApproved: true, deletesApproved: true)

        var currentActor = actor
        var phases: [String] = []
        for _ in 0..<12 {
            let (command, status) = try await poll(currentActor, chrome: incoming)
            guard let command else {
                XCTAssertEqual(status.phase, .synced)
                break
            }
            phases.append(command.phase)
            XCTAssertEqual(command.rootIDs, ["1", "2"])
            let a = childNodes(incoming, of: "a")
            let b = childNodes(incoming, of: "b")
            switch command.phase {
            case "create":
                XCTAssertEqual(command.parentID, "a")
                XCTAssertEqual(command.index, 3)
                incoming = chromeTree(a: a + [withTitle(leaf("new-chrome", "", "new"), command.title)], b: b)
                // No receipt. Only the exact marker and resulting tree prove the create happened.
                currentActor = try coordinator()
            case "finalize":
                XCTAssertEqual(command.nodeID, "new-chrome")
                incoming = chromeTree(a: a.map { $0.externalID == "new-chrome" ? withTitle($0, "New") : $0 }, b: b)
            case "move" where command.nodeID == "one":
                XCTAssertEqual(command.parentID, "b")
                incoming = chromeTree(a: a.filter { $0.externalID != "one" }, b: b + [leaf("one", "One", "one")])
            case "move":
                XCTAssertEqual(command.index, 0)
                incoming = chromeTree(a: [leaf("new-chrome", "New", "new"), leaf("three", "Three", "three")], b: b)
            case "delete":
                XCTAssertEqual(command.nodeID, "two")
                incoming = chromeTree(a: a.filter { $0.externalID != "two" }, b: b)
            case "update":
                XCTAssertEqual(command.nodeID, "one")
                incoming = chromeTree(a: a, b: [leaf("one", "Updated", "updated")])
            default:
                return XCTFail("Unexpected Chrome command \(command.phase)")
            }
        }
        XCTAssertEqual(phases.filter { $0 == "create" }.count, 1)
        XCTAssertEqual(Set(phases), ["create", "finalize", "move", "delete", "update"])
        let repeatPoll = try await poll(currentActor, chrome: incoming)
        XCTAssertNil(repeatPoll.0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: backups.path))
    }

    func testMissingSafariTargetAndInvalidReadCannotProduceAWrite() async throws {
        let actor = try coordinator()
        let original = try seedSafari(extra: 12)
        try await establishBaseline(actor, chrome: chromeTree(extra: 12))
        let currentChrome = chromeTree(a: [leaf("one", "Chrome changed", "one"), leaf("two", "Two", "two"), leaf("three", "Three", "three")], extra: 12)
        let plan = try await preview(actor, chrome: currentChrome)
        XCTAssertEqual(plan.sync?.safariEdits.map(\.kind), [.updated])
        await assertApprovalRejected(actor, plan, large: true, deletes: true)
        let result = try await poll(actor, chrome: currentChrome)
        XCTAssertNil(result.0)
        XCTAssertEqual(result.1.logEvent, .held(.writebackDisabled))
        XCTAssertEqual(try Data(contentsOf: plist), original)
        XCTAssertFalse(FileManager.default.fileExists(atPath: backups.path))

        do {
            _ = try await actor.ingestForSync(ParsedTree(nodes: chromeTree(a: []).nodes.filter { $0.url == nil },
                                                        warnings: []), for: chrome, installationID: installation)
            XCTFail("A globally empty acquisition must not supply a deletion candidate")
        } catch AcquisitionError.empty {}
        let saved = try await actor.saved(chrome)
        XCTAssertTrue(saved?.current.nodes.contains { $0.title == "Chrome changed" } == true)
    }

    func testConflictResolutionRetainsIndependentFieldsAndProtectsACrossScopeMove() async throws {
        let actor = try coordinator(writeback: true)
        _ = try seedSafari()
        try await establishBaseline(actor)
        _ = try seedSafari(a: [leaf("one", "Safari title", "safari-url"), leaf("two", "Safari two", "two"), leaf("three", "Three", "three")])
        let current = chromeTree(a: [leaf("one", "Chrome title", "one"), leaf("two", "Chrome two", "two"), leaf("three", "Three", "three")])
        let conflict = try await preview(actor, chrome: current)
        let conflicts = try XCTUnwrap(conflict.sync?.preview?.conflicts)
        XCTAssertEqual(conflicts.count, 2)
        for _ in 0..<2 {
            let blocked = try await poll(actor, chrome: current)
            XCTAssertEqual(blocked.1.phase, .waitingForApproval)
        }
        XCTAssertEqual(try actor.events.entries().filter { $0.event == .conflict(unresolved: 2, held: 0) }.count, 1)
        let first = try XCTUnwrap(conflicts.first { $0.id.safari == "one" })
        let second = try XCTUnwrap(conflicts.first { $0.id.safari == "two" })
        XCTAssertEqual(first.id.kind, .title)
        XCTAssertEqual(first.safariPath, "BookmarksBar / A / Safari title")
        XCTAssertEqual(first.chromePath, "Bookmarks Bar / A / Chrome title")
        XCTAssertEqual(first.contents, .title(safari: "Safari title", chrome: "Chrome title"))
        XCTAssertTrue(conflict.sync?.chromeEdits.isEmpty == true)
        await assertApprovalRejected(actor, conflict, large: true, deletes: true)
        let partial = try await preview(actor, chrome: current, choices: [first.id: .chrome])
        XCTAssertTrue(partial.sync?.preview?.hasUnresolvedConflicts == true)
        await assertApprovalRejected(actor, partial, large: true, deletes: true)
        let resolved = try await preview(actor, chrome: current, choices: [first.id: .chrome, second.id: .safari])
        XCTAssertFalse(try XCTUnwrap(resolved.sync?.preview?.hasUnresolvedConflicts))
        let safariEdit = try XCTUnwrap(resolved.sync?.safariEdits.first?.after)
        let chromeEdits = try XCTUnwrap(resolved.sync?.chromeEdits.compactMap(\.after))
        XCTAssertEqual(safariEdit.title, "Chrome title")
        XCTAssertTrue(chromeEdits.contains { $0.title == "Chrome title" && $0.url == "https://sync.example/safari-url" })
        XCTAssertTrue(chromeEdits.contains { $0.title == "Safari two" })

        let moved = chromeTree(a: [leaf("two", "Two", "two"), leaf("three", "Three", "three")],
                               outside: [leaf("one", "Chrome title", "one")])
        do {
            _ = try await preview(actor, chrome: moved)
            XCTFail("A mapped item outside both roots must stop the plan")
        } catch let error as ApplyError {
            XCTAssertEqual(error.logReason, .outsideFolder)
        }
    }

    func testDeleteVersusDescendantEditIsAConflictAndCanKeepTheSubtree() async throws {
        let actor = try coordinator(writeback: true)
        _ = try seedSafari(extra: 40)
        let originalChrome = chromeTree(extra: 40)
        try await establishBaseline(actor, chrome: originalChrome)
        _ = try seedSafari(a: [leaf("one", "Edited child", "one"), leaf("two", "Two", "two"), leaf("three", "Three", "three")],
                           extra: 40)
        let withoutFolder = chromeTree(nodes: originalChrome.nodes.filter { $0.externalID != "a" && $0.parentID != "a" }
            .map { $0.parentID == "1" ? place($0, in: "1", at: $0.position - 1) : $0 })
        let conflict = try await preview(actor, chrome: withoutFolder)
        let conflicts = try XCTUnwrap(conflict.sync?.preview?.conflicts)
        XCTAssertEqual(conflicts.count, 1)
        let subtree = try XCTUnwrap(conflicts.first)
        XCTAssertEqual(subtree.id.kind, .subtree)
        XCTAssertEqual(subtree.safariPath, "BookmarksBar / A")
        XCTAssertEqual(subtree.chromePath, "Bookmarks Bar / A")
        let keep = try await preview(actor, chrome: withoutFolder, choices: [subtree.id: .safari])
        XCTAssertEqual(keep.sync?.chromeEdits.filter { $0.kind == .added }.count, 4)
        XCTAssertTrue(keep.sync?.safariEdits.isEmpty == true)
        let remove = try await preview(actor, chrome: withoutFolder, choices: [subtree.id: .chrome])
        XCTAssertEqual(remove.sync?.safariEdits.filter { $0.kind == .deleted }.count, 4)
        await assertApprovalRejected(actor, remove, large: true, deletes: false)

        _ = try seedSafari(a: [leaf("one", "Another edit", "one")] + defaultChildren().dropFirst(), extra: 40)
        let changed = try await preview(actor, chrome: withoutFolder, choices: [subtree.id: .chrome])
        XCTAssertEqual(changed.sync?.preview?.hasUnresolvedConflicts, true)
    }

    func testOrderConflictShowsBothPathsAndOrders() async throws {
        let actor = try coordinator()
        let children = defaultChildren()
        _ = try seedSafari()
        try await establishBaseline(actor)
        _ = try seedSafari(a: [children[1], children[0], children[2]])
        let reorderedChrome = chromeTree(a: [children[0], children[2], children[1]])
        let result = try await preview(actor, chrome: reorderedChrome)
        let conflict = try XCTUnwrap(result.sync?.preview?.conflicts.first)
        XCTAssertEqual(conflict.id.kind, .order)
        XCTAssertEqual(conflict.safariPath, "BookmarksBar / A")
        XCTAssertEqual(conflict.chromePath, "Bookmarks Bar / A")
        guard case let .order(safari, chrome) = conflict.contents else { return XCTFail("An order conflict carries both orders") }
        XCTAssertEqual(safari.map(\.title), ["Two", "One", "Three"])
        XCTAssertEqual(chrome.map(\.title), ["One", "Three", "Two"])
        let chosen = try await preview(actor, chrome: reorderedChrome, choices: [conflict.id: .chrome])
        let items = try XCTUnwrap(chosen.sync?.desired.filter { $0.value.url != nil }.sorted { $0.value.position < $1.value.position })
        XCTAssertEqual(items.map(\.value.title), ["One", "Three", "Two"])
    }

    func testOrderConflictCarriesBothSidesAsItems() async throws {
        let actor = try coordinator()
        let children = defaultChildren() + [folderNode("f", "Folder F")]
        _ = try seedSafari(a: children)
        try await establishBaseline(actor, chrome: chromeTree(a: children))
        _ = try seedSafari(a: [children[1], children[0], children[2], children[3]])
        let result = try await preview(actor, chrome: chromeTree(a: [children[0], children[3], children[2], children[1]]))
        let conflict = try XCTUnwrap(result.sync?.preview?.conflicts.first)
        guard case let .order(safari, chrome) = conflict.contents else { return XCTFail("An order conflict carries both orders") }
        XCTAssertEqual(safari.map(\.title), ["Two", "One", "Three", "Folder F"])
        XCTAssertEqual(safari.map(\.url), ["https://sync.example/two", "https://sync.example/one", "https://sync.example/three", nil])
        XCTAssertEqual(chrome.map(\.title), ["One", "Folder F", "Three", "Two"])
        XCTAssertEqual(chrome.map(\.url), ["https://sync.example/one", nil, "https://sync.example/three", "https://sync.example/two"])
        // Both browsers' copies of an item carry the same ID, so the two orders can be lined up.
        XCTAssertEqual(safari.map(\.id), [chrome[3].id, chrome[0].id, chrome[2].id, chrome[1].id])
        XCTAssertEqual(Set(safari.map(\.id)).count, 4)
    }

    func testDeletionConflictCarriesTheKeptItem() async throws {
        let actor = try coordinator()
        _ = try seedSafari()
        try await establishBaseline(actor)
        _ = try seedSafari(a: [leaf("one", "Edited in Safari", "one-edited"), leaf("two", "Two", "two"), leaf("three", "Three", "three")])
        let withoutOne = chromeTree(a: [leaf("two", "Two", "two"), leaf("three", "Three", "three")])
        let result = try await preview(actor, chrome: withoutOne)
        let conflict = try XCTUnwrap(result.sync?.preview?.conflicts.first)
        XCTAssertEqual(conflict.id.kind, .deletion)
        guard case let .deletion(deletedIn, kept) = conflict.contents else { return XCTFail("A deletion conflict carries the kept item") }
        XCTAssertEqual(deletedIn, .chrome)
        XCTAssertEqual(kept.title, "Edited in Safari")
        XCTAssertEqual(kept.url, "https://sync.example/one-edited")
        XCTAssertEqual(kept.id, result.sync?.items.first { $0.safariID == "one" }?.id)
    }

    func testDeletionConflictNamesSafariWhenSafariDeleted() async throws {
        let actor = try coordinator()
        _ = try seedSafari()
        try await establishBaseline(actor)
        _ = try seedSafari(a: [leaf("two", "Two", "two"), leaf("three", "Three", "three")])
        let editedInChrome = chromeTree(a: [leaf("one", "Edited in Chrome", "one-edited"), leaf("two", "Two", "two"), leaf("three", "Three", "three")])
        let result = try await preview(actor, chrome: editedInChrome)
        let conflict = try XCTUnwrap(result.sync?.preview?.conflicts.first)
        guard case let .deletion(deletedIn, kept) = conflict.contents else { return XCTFail("A deletion conflict carries the kept item") }
        XCTAssertEqual(deletedIn, .safari)
        XCTAssertEqual(kept.title, "Edited in Chrome")
        XCTAssertEqual(kept.url, "https://sync.example/one-edited")
        XCTAssertEqual(kept.id, result.sync?.items.first { $0.chromeID == "one" }?.id)
    }

    func testSubtreeConflictNamesTheBrowserThatDeletedTheFolder() async throws {
        let editedChild = [leaf("one", "Edited child", "one"), leaf("two", "Two", "two"), leaf("three", "Three", "three")]
        let originalChrome = chromeTree(extra: 40)
        let chromeWithoutFolder = chromeTree(nodes: originalChrome.nodes.filter { $0.externalID != "a" && $0.parentID != "a" }
            .map { $0.parentID == "1" ? place($0, in: "1", at: $0.position - 1) : $0 })

        let deletedInChrome = try coordinator()
        _ = try seedSafari(extra: 40)
        try await establishBaseline(deletedInChrome, chrome: originalChrome)
        _ = try seedSafari(a: editedChild, extra: 40)
        let chromeDeleted = try await preview(deletedInChrome, chrome: chromeWithoutFolder)
        XCTAssertEqual(chromeDeleted.sync?.preview?.conflicts.map(\.contents), [.subtree(deletedIn: .chrome)])

        // A second database starts the other direction from its own first sync.
        let deletedInSafari = try SyncCoordinator(url: directory.appendingPathComponent("safari-deleted.sqlite"), safariTarget: nil)
        _ = try seedSafari(extra: 40)
        try await establishBaseline(deletedInSafari, chrome: originalChrome)
        _ = try seedSafari(bar: [folderNode("b", "B")] + filler(40))
        let safariDeleted = try await preview(deletedInSafari, chrome: chromeTree(a: editedChild, extra: 40))
        XCTAssertEqual(safariDeleted.sync?.preview?.conflicts.map(\.contents), [.subtree(deletedIn: .safari)])
    }

    func testCancelledRunKeepsTheIDsOfAWriteAlreadyVerifiedInSafari() async throws {
        let actor = try coordinator(writeback: true)
        _ = try seedSafari(extra: 12)
        try await establishBaseline(actor, chrome: chromeTree(extra: 12))
        let current = chromeTree(a: [leaf("one", "One", "one"), leaf("two", "Two", "two"), leaf("three", "Three", "three"),
                                     leaf("new-chrome", "New", "new")], extra: 12)
        let safariWrite = try await poll(actor, chrome: current)
        XCTAssertEqual(safariWrite.1.phase, .waitingForChrome)
        let newSafariID = try XCTUnwrap(SafariReader.read(plist).nodes.first { $0.title == "New" }?.externalID)
        try await actor.cancelApply(connection: connection)
        let editedChrome = chromeTree(a: [leaf("one", "One", "one"), leaf("two", "Two", "two"), leaf("three", "Three", "three"),
                                          leaf("new-chrome", "Renamed after cancel", "new")], extra: 12)
        let preview = try await preview(actor, chrome: editedChrome)
        XCTAssertEqual(preview.sync?.items.first { $0.chromeID == "new-chrome" }?.safariID, newSafariID)
        XCTAssertEqual(preview.sync?.preview?.conflicts.count, 1)
        XCTAssertTrue(preview.sync?.safariEdits.isEmpty == true)
    }

    func testSmallChangesAutoApplyAndStaleOrPausedPlansNeverDispatch() async throws {
        let actor = try coordinator()
        _ = try seedSafari(extra: 12)
        try await establishBaseline(actor, chrome: chromeTree(extra: 12))
        _ = try seedSafari(a: [leaf("one", "Small edit", "one"), leaf("two", "Two", "two"), leaf("three", "Three", "three")],
                           extra: 12)
        let currentChrome = chromeTree(extra: 12)
        await actor.setPaused(true)
        let paused = try await poll(actor, chrome: currentChrome)
        XCTAssertNil(paused.0)
        XCTAssertEqual(paused.1.phase, .paused)
        let state = try await actor.applyState()
        XCTAssertEqual(state.1.count, 1)
        await actor.setPaused(false)
        let (command, _) = try await poll(actor, chrome: currentChrome)
        XCTAssertEqual(command?.phase, "update")
        XCTAssertEqual(command?.nodeID, "one")
        let edited = chromeTree(a: [leaf("one", "Small edit", "one"), leaf("two", "Two", "two"), leaf("three", "Three", "three")],
                                extra: 12)
        let unrelated = chromeTree(a: [leaf("one", "Small edit", "one"), leaf("two", "Unexpected", "two"), leaf("three", "Three", "three")],
                                   extra: 12)
        let stale = try await poll(actor, chrome: unrelated)
        XCTAssertNil(stale.0)
        XCTAssertEqual(stale.1.logEvent, .applyFailed(.resultMismatch(.chrome)))
        let done = try await poll(actor, chrome: edited)
        XCTAssertEqual(done.1.phase, .synced)
        let (repeatCommand, _) = try await poll(actor, chrome: edited)
        XCTAssertNil(repeatCommand)
    }

    func testSingleChangeInSmallScopeAutoAppliesButSingleDeletionRequiresApproval() async throws {
        let actor = try coordinator()
        _ = try seedSafari()
        try await establishBaseline(actor)
        _ = try seedSafari(a: Array(defaultChildren().dropLast()))
        let deletion = try await preview(actor, chrome: chromeTree())
        XCTAssertFalse(deletion.requiresLargeApproval)
        XCTAssertTrue(deletion.sync?.deletes == true)
        await assertApprovalRejected(actor, deletion, large: false, deletes: false)
        let waiting = try await poll(actor, chrome: chromeTree())
        XCTAssertNil(waiting.0)

        _ = try seedSafari(a: defaultChildren(), b: [leaf("new", "New", "new")])
        let addition = try await preview(actor, chrome: chromeTree())
        XCTAssertFalse(addition.requiresLargeApproval)
        let automatic = try await poll(actor, chrome: chromeTree())
        XCTAssertEqual(automatic.0?.phase, "create")
        XCTAssertEqual(automatic.0?.parentID, "b")
    }

    func testSyncRequiresTheCurrentExtensionProtocol() async throws {
        let actor = try coordinator()
        _ = try seedSafari()
        try await establishBaseline(actor)
        _ = try seedSafari(a: defaultChildren(), b: [leaf("new", "New", "new")])
        let (s, c) = try await acquire(actor, chrome: chromeTree())
        let outdated = try await actor.poll(safari: s, chrome: c, installationID: installation,
                                            receipt: nil, executionProtocol: 2, attempt: nil)
        XCTAssertNil(outdated.0)
        XCTAssertEqual(outdated.1.phase, .reloadExtension)
        XCTAssertEqual(outdated.1.logEvent, .held(.extensionVersion))
        let current = try await actor.poll(safari: s, chrome: c, installationID: installation,
                                           receipt: nil, executionProtocol: 3, attempt: nil)
        XCTAssertEqual(current.0?.phase, "create")
        XCTAssertEqual(current.0?.rootIDs, ["1", "2"])
    }

    func testImpactForAnEmptyDestinationAndTheAbsoluteCountLimit() async throws {
        let actor = try coordinator()
        _ = try seedSafari(bar: [defaultChildren()[0]])
        let empty = chromeTree(bar: [])
        let (safari, chrome) = try await acquire(actor, chrome: empty)
        _ = try await actor.enableSync(safari: safari, chrome: chrome, installationID: installation)
        let single = try await preview(actor, chrome: empty)
        let impact = try XCTUnwrap(single.sync?.preview?.chromeImpact)
        XCTAssertEqual(impact.affected, 1)
        XCTAssertEqual(impact.existing, 0)
        XCTAssertNil(impact.percentage)
        XCTAssertFalse(single.requiresLargeApproval)

        _ = try seedSafari()
        let multiple = try await preview(actor, chrome: empty)
        XCTAssertTrue(multiple.requiresLargeApproval)
        XCTAssertTrue(multiple.sync?.preview?.chromeImpact.addsMultipleToEmptyFolder == true)

        let largeTree = chromeTree(extra: 260)
        _ = try seedSafari(a: defaultChildren() + (0..<25).map {
            leaf("added-\($0)", "Added \($0)", "added-\($0)")
        }, extra: 260)
        let large = try await preview(actor, chrome: largeTree)
        XCTAssertTrue(large.requiresLargeApproval)
        let largeImpact = try XCTUnwrap(large.sync?.preview?.chromeImpact)
        XCTAssertEqual(largeImpact.affected, 25)
        XCTAssertEqual(largeImpact.existing, 265)
        XCTAssertTrue(largeImpact.reachesCountLimit)
        XCTAssertFalse(largeImpact.reachesPercentageLimit)
    }

    func testUncertainChromeCreateCanBeClosedWithoutReissuingItsCommand() async throws {
        let actor = try coordinator()
        _ = try seedSafari(extra: 12)
        let initial = chromeTree(extra: 12)
        try await establishBaseline(actor, chrome: initial)
        _ = try seedSafari(a: defaultChildren() + [leaf("new-safari", "New", "new")], extra: 12)
        let first = try await poll(actor, chrome: initial)
        let command = try XCTUnwrap(first.0)
        XCTAssertEqual(command.phase, "create")

        let pausedCoordinator = try coordinator()
        await pausedCoordinator.setPaused(true)
        let attempt = ApplyAttempt(operationID: command.operationID, phase: "create")
        _ = try await pausedCoordinator.ingestForSync(initial, for: chrome, installationID: installation, attempt: attempt)
        let duringPause = try await pausedCoordinator.applyState()
        XCTAssertEqual(duringPause.1.first?.sync?.uncertainCreateAttempt?.operationID, command.operationID)
        let restarted = try coordinator()
        let (s, c) = try await acquire(restarted, chrome: initial)
        let result = try await restarted.poll(safari: s, chrome: c, installationID: installation,
            receipt: nil, executionProtocol: 3, attempt: nil)
        XCTAssertNil(result.0)
        XCTAssertEqual(result.1.logEvent, .held(.uncertainCreate))
        let state = try await restarted.applyState()
        let pending = try XCTUnwrap(state.1.first)
        XCTAssertEqual(pending.sync?.chromePending?.operationID, command.operationID)
        do {
            try await restarted.cancelApply(connection: connection)
            XCTFail("Ordinary cancellation must keep the unresolved create active")
        } catch {}
        do {
            try await restarted.closeUncertainCreate(runID: pending.id, operationID: command.operationID, finding: " ")
            XCTFail("Closing a review requires a finding")
        } catch {}
        try await restarted.closeUncertainCreate(runID: pending.id, operationID: command.operationID, finding: " Marker and item absent. ")

        let reopened = try coordinator()
        let held = try await reopened.applyState()
        XCTAssertEqual(held.1.first?.status, "reviewed")
        XCTAssertEqual(held.1.first?.createReview?.finding, "Marker and item absent.")
        let waiting = try await poll(reopened, chrome: initial)
        XCTAssertNil(waiting.0)
        XCTAssertEqual(waiting.1.phase, .waitingForApproval)
        XCTAssertEqual(waiting.1.logEvent, .held(.reviewClosed))

        let exported = try await reopened.exportBackup(.beforeSync(pending.id), to: directory)
        let journal = try JSONDecoder().decode(ApplyPlan.self, from: Data(contentsOf: exported.appendingPathComponent("journal.json")))
        XCTAssertEqual(journal.sync?.chromePending?.title, command.title)
        XCTAssertEqual(journal.sync?.uncertainCreateAttempt?.phase, "create")
        XCTAssertEqual(journal.createReview?.finding, "Marker and item absent.")
        let backup = try JSONDecoder().decode(BrowserSnapshot.self, from: Data(contentsOf: exported.appendingPathComponent("chrome.json")))
        XCTAssertEqual(backup.externalNodes, c.externalNodes)
        XCTAssertEqual(pending.backupObservedAt, backup.observedAt)

        let lateMarker = chromeTree(a: defaultChildren() + [leaf("late", command.title, "new")], extra: 12)
        let markerPreview = try await preview(reopened, chrome: lateMarker)
        XCTAssertTrue(markerPreview.held.contains { $0.reason == .unresolvedCreate })
        await assertApprovalRejected(reopened, markerPreview, large: true, deletes: true)
        let cleaned = chromeTree(a: defaultChildren() + [leaf("late", "New", "new")], extra: 12)
        let plan = try await preview(reopened, chrome: cleaned)
        XCTAssertNotEqual(plan.id, pending.id)
        XCTAssertEqual(plan.sync?.chromeEdits.count, 0)
        try await reopened.approveSync(plan, largeApproved: false, deletesApproved: false)
        let completed = try await poll(reopened, chrome: cleaned)
        XCTAssertNil(completed.0)
        XCTAssertEqual(completed.1.phase, .synced)
        _ = try seedSafari(a: defaultChildren() + [leaf("new-safari", "Renamed", "new")], extra: 12)
        let automatic = try await poll(reopened, chrome: cleaned)
        XCTAssertEqual(automatic.0?.phase, "update")
        XCTAssertEqual(automatic.0?.nodeID, "late")
    }

    func testFullBackupAndPausedPreviewIdentifyRestoredIDs() async throws {
        let actor = try coordinator()
        let original = try seedSafari(extra: 12)
        try await establishBaseline(actor, chrome: chromeTree(extra: 12))
        let history = try await actor.applyState().1
        let run = try XCTUnwrap(history.first)
        let full = try await actor.exportBackup(.beforeSync(run.id), to: directory)
        XCTAssertEqual(Set(try FileManager.default.contentsOfDirectory(atPath: full.path)),
                       ["safari.html", "chrome.html", "safari.json", "chrome.json", "journal.json"])
        for name in ["safari.html", "chrome.html"] {
            let html = try String(contentsOf: full.appendingPathComponent(name), encoding: .utf8)
            XCTAssertTrue(html.contains(">One</A>"))
            XCTAssertTrue(html.contains(">Outside</A>"))
        }
        let safariBackup = try JSONDecoder().decode(BrowserSnapshot.self, from: Data(contentsOf: full.appendingPathComponent("safari.json")))
        let chromeBackup = try JSONDecoder().decode(BrowserSnapshot.self, from: Data(contentsOf: full.appendingPathComponent("chrome.json")))
        XCTAssertEqual(run.backupObservedAt, max(safariBackup.observedAt, chromeBackup.observedAt))
        var olderRecord = run
        olderRecord.backupObservedAt = nil
        try SnapshotStore(url: database).saveRun(olderRecord)
        let restoredHistory = try await actor.applyState().1
        XCTAssertEqual(restoredHistory.first?.backupObservedAt, run.backupObservedAt)

        await actor.setPaused(true)
        let restored = chromeTree(a: [leaf("imported-one", "One", "one")] + defaultChildren().dropFirst(), extra: 12)
        let paused = try await poll(actor, chrome: restored)
        XCTAssertNil(paused.0)
        let plan = try await preview(actor, chrome: restored)
        let result = try await actor.recoveryIDChanges(in: plan)
        let changes = try XCTUnwrap(result)
        XCTAssertEqual(changes.map(\.browser), [.chrome, .chrome])
        XCTAssertEqual(changes.map(\.externalID), ["one", "imported-one"])
        XCTAssertEqual(changes.map(\.observed), [false, true])
        XCTAssertTrue(plan.sync?.deletes == true)
        await assertApprovalRejected(actor, plan, large: true, deletes: true)
        XCTAssertEqual(try Data(contentsOf: plist), original)
    }

    func testEnablingSyncSavesTheScopeAndWaitsForFirstApproval() async throws {
        let actor = try coordinator()
        _ = try seedSafari()
        let beforeEnabling = try await poll(actor, chrome: chromeTree())
        XCTAssertNil(beforeEnabling.0)
        XCTAssertEqual(beforeEnabling.1.phase, .waitingForApproval)
        XCTAssertEqual(beforeEnabling.1.logEvent, .held(.scopeApproval))

        let (s, c) = try await acquire(actor, chrome: chromeTree())
        let scope = try await actor.enableSync(safari: s, chrome: c, installationID: installation)
        let reopened = try await coordinator().applyState()
        let saved = try XCTUnwrap(reopened.scope)
        XCTAssertEqual(saved.id, scope.id)
        XCTAssertEqual(saved.safariKey, safari)
        XCTAssertEqual(saved.chromeKey, chrome)
        XCTAssertEqual(saved.installationID, installation)
        XCTAssertEqual(try actor.events.entries().filter { $0.event == .syncEnabled }.count, 1)
        let afterEnabling = try await poll(actor, chrome: chromeTree())
        XCTAssertNil(afterEnabling.0)
        XCTAssertEqual(afterEnabling.1.phase, .waitingForApproval)
        XCTAssertEqual(afterEnabling.1.logEvent, .held(.firstApproval))
    }

    func testEnablingSyncAgainKeepsTheScopeOnlyForTheSameConnection() async throws {
        let actor = try coordinator()
        _ = try seedSafari()
        let (s, c) = try await acquire(actor, chrome: chromeTree())
        let first = try await actor.enableSync(safari: s, chrome: c, installationID: installation)
        let ruled = try await actor.updateIgnoreRules([try .init(pattern: "*.private.example")], for: first)
        let again = try await actor.enableSync(safari: s, chrome: c, installationID: installation)
        XCTAssertEqual(again.id, first.id)
        XCTAssertEqual(again.ignore, ruled.ignore)

        let reinstalled = UUID()
        let reconnected = try await actor.ingestForSync(chromeTree(), for: chrome, installationID: reinstalled).current
        let replaced = try await actor.enableSync(safari: s, chrome: reconnected, installationID: reinstalled)
        XCTAssertNotEqual(replaced.id, first.id)
        XCTAssertEqual(replaced.ignore?.rules ?? [], [])
        let saved = try await actor.applyState().scope
        XCTAssertEqual(saved?.id, replaced.id)
        XCTAssertEqual(saved?.installationID, reinstalled)
    }

    func testDuplicateChromeBarHoldsSyncButKeepsComparison() async throws {
        let actor = try coordinator()
        _ = try seedSafari()
        let normal = chromeTree()
        let duplicated = chromeTree(nodes: normal.nodes + [ExternalNode(externalID: "4", title: "Bookmarks Bar", url: nil, parentID: "0",
                                                                       position: 3, protectedRoot: true, unmodifiable: false)])
        var twoBars = duplicated
        twoBars.syncRoots["4"] = .bar
        let (s, c) = try await acquire(actor, chrome: twoBars)
        do {
            _ = try await actor.enableSync(safari: s, chrome: c, installationID: installation)
            XCTFail("Two bookmarks bars must keep sync from being enabled")
        } catch let error as ApplyError {
            XCTAssertEqual(error.logReason, .folderUnavailable)
        }
        let notEnabled = try await actor.applyState().scope
        XCTAssertNil(notEnabled)

        try await establishBaseline(actor, chrome: duplicated)
        _ = try seedSafari(a: [withTitle(defaultChildren()[0], "Safari edit")] + defaultChildren().dropFirst())
        let (safariSnapshot, chromeSnapshot) = try await acquire(actor, chrome: twoBars)
        let diff = CrossBrowserComparison.diff(safari: safariSnapshot, chrome: chromeSnapshot)
        let edited = try XCTUnwrap(safariSnapshot.nodes.first { $0.externalID == "one" })
        let unchanged = try XCTUnwrap(safariSnapshot.nodes.first { $0.externalID == "two" })
        XCTAssertNotNil(diff.safari[edited.id])
        XCTAssertNil(diff.safari[unchanged.id])
        let held = try await poll(actor, chrome: twoBars)
        XCTAssertNil(held.0)
        XCTAssertEqual(held.1.logEvent, .held(.folderUnavailable))
        let resumed = try await poll(actor, chrome: duplicated)
        XCTAssertEqual(resumed.0?.phase, "update")
    }

    func testSyncCannotBeEnabledWithoutBothRootKinds() async throws {
        let actor = try coordinator()
        _ = try seedSafari()
        let (s, c) = try await acquire(actor, chrome: chromeTree())
        let unrecorded = BrowserSnapshot(key: s.key, observedAt: s.observedAt, nodes: s.nodes)
        let withoutMenu = BrowserSnapshot(key: c.key, observedAt: c.observedAt, nodes: c.nodes, syncRoots: ["1": .bar])
        for (safariSnapshot, chromeSnapshot) in [(unrecorded, c), (s, withoutMenu)] {
            do {
                _ = try await actor.enableSync(safari: safariSnapshot, chrome: chromeSnapshot, installationID: installation)
                XCTFail("Sync roots must be known in both browsers")
            } catch let error as ApplyError {
                XCTAssertEqual(error.logReason, .folderUnavailable)
            }
        }
        let notEnabled = try await actor.applyState().scope
        XCTAssertNil(notEnabled)
        _ = try await actor.enableSync(safari: s, chrome: c, installationID: installation)
    }

    func testFirstSyncPairsBothRootPairsInOnePlan() async throws {
        let actor = try coordinator()
        let shared = leaf("shared", "Shared", "shared")
        _ = try seedSafari(bar: [leaf("safari-bar", "Safari bar", "safari-bar"), leaf("safari-cross", "Cross", "cross")],
                           menu: [shared, leaf("safari-menu", "Safari menu", "safari-menu")])
        let tree = chromeTree(bar: [leaf("chrome-bar", "Chrome bar", "chrome-bar")],
                              menu: [shared, leaf("chrome-menu", "Chrome menu", "chrome-menu"), leaf("chrome-cross", "Cross", "cross")])
        let (s, c) = try await acquire(actor, chrome: tree)
        _ = try await actor.enableSync(safari: s, chrome: c, installationID: installation)
        let plan = try await preview(actor, chrome: tree)
        let batch = try XCTUnwrap(plan.sync)
        XCTAssertTrue(batch.initial)
        XCTAssertTrue(plan.held.isEmpty)
        func addedParents(_ edits: [SyncEdit]) -> [String: UUID] {
            Dictionary(uniqueKeysWithValues: edits.filter { $0.kind == .added }.map { ($0.after!.title, $0.after!.parent) })
        }
        XCTAssertFalse((batch.safariEdits + batch.chromeEdits).contains { $0.kind == .moved })
        XCTAssertEqual(addedParents(batch.safariEdits), ["Chrome bar": SyncRoot.bar.id, "Chrome menu": SyncRoot.menu.id, "Cross": SyncRoot.menu.id])
        XCTAssertEqual(addedParents(batch.chromeEdits), ["Safari bar": SyncRoot.bar.id, "Safari menu": SyncRoot.menu.id, "Cross": SyncRoot.bar.id])
    }

    func testFirstSyncWritesUnderBothRootsAndCompletes() async throws {
        let actor = try coordinator(writeback: true)
        _ = try seedSafari(menu: [leaf("safari-menu", "Safari menu", "safari-menu")])
        let outsideBefore = try XCTUnwrap(SafariReader.read(plist).nodes.first { $0.externalID == "outside" })
        let chromeBar = [leaf("chrome-bar", "Chrome bar", "chrome-bar")]
        var chromeMenu = [leaf("chrome-menu", "Chrome menu", "chrome-menu")]
        let (s, c) = try await acquire(actor, chrome: chromeTree(b: chromeBar, menu: chromeMenu))
        _ = try await actor.enableSync(safari: s, chrome: c, installationID: installation)
        let plan = try await preview(actor, chrome: chromeTree(b: chromeBar, menu: chromeMenu))
        XCTAssertEqual(plan.sync?.safariEdits.count, 2)
        try await actor.approveSync(plan, largeApproved: true, deletesApproved: false)

        let safariWrite = try await poll(actor, chrome: chromeTree(b: chromeBar, menu: chromeMenu))
        XCTAssertNil(safariWrite.0)
        XCTAssertEqual(safariWrite.1.phase, .waitingForChrome)
        let written = try SafariReader.read(plist).nodes
        XCTAssertEqual(written.first { $0.title == "Chrome bar" }?.parentID, "b")
        XCTAssertEqual(written.first { $0.title == "Chrome menu" }?.parentID, "menu")
        XCTAssertEqual(written.first { $0.externalID == "outside" }, outsideBefore)

        var finished = false
        for _ in 0..<6 {
            let (command, status) = try await poll(actor, chrome: chromeTree(b: chromeBar, menu: chromeMenu))
            guard let command else {
                XCTAssertEqual(status.phase, .synced)
                finished = true
                break
            }
            XCTAssertEqual(command.rootIDs, ["1", "2"])
            XCTAssertEqual(command.parentID, "2")
            switch command.phase {
            case "create":
                chromeMenu.insert(withURL(try XCTUnwrap(command.url), id: "created", title: command.title), at: try XCTUnwrap(command.index))
            case "finalize":
                chromeMenu = chromeMenu.map { $0.externalID == command.nodeID ? withTitle($0, command.title) : $0 }
            case "move":
                let moved = try XCTUnwrap(chromeMenu.first { $0.externalID == command.nodeID })
                chromeMenu.removeAll { $0.externalID == command.nodeID }
                chromeMenu.insert(moved, at: try XCTUnwrap(command.index))
            default:
                return XCTFail("Unexpected Chrome command \(command.phase)")
            }
        }
        XCTAssertTrue(finished)
        XCTAssertEqual(chromeMenu.map(\.title), ["Safari menu", "Chrome menu"])
        let state = try await actor.applyState()
        XCTAssertEqual(state.history.first?.status, "complete")
    }

    func testRootsThemselvesNeverProduceEdits() async throws {
        let actor = try coordinator()
        _ = try seedSafari()
        func localized(_ tree: ParsedTree) -> ParsedTree {
            chromeTree(nodes: tree.nodes.map { node in
                switch node.externalID {
                case "1": place(withTitle(node, "ブックマーク バー"), in: "0", at: 1)
                case "2": place(withTitle(node, "その他のブックマーク"), in: "0", at: 0)
                default: node
                }
            })
        }
        let tree = localized(chromeTree())
        let (s, c) = try await acquire(actor, chrome: tree)
        _ = try await actor.enableSync(safari: s, chrome: c, installationID: installation)
        let first = try await preview(actor, chrome: tree)
        XCTAssertTrue(first.sync?.safariEdits.isEmpty == true)
        XCTAssertTrue(first.sync?.chromeEdits.isEmpty == true)
        try await actor.approveSync(first, largeApproved: false, deletesApproved: false)
        let finish = try await poll(actor, chrome: tree)
        XCTAssertEqual(finish.1.phase, .synced)

        _ = try seedSafari(a: [withTitle(defaultChildren()[0], "Safari edit")] + defaultChildren().dropFirst())
        let second = try await preview(actor, chrome: localized(chromeTree(menu: [leaf("new", "New", "new")])))
        XCTAssertEqual(second.sync?.safariEdits.map(\.kind), [.added])
        XCTAssertEqual(second.sync?.chromeEdits.map(\.kind), [.updated])
        let roots = Set(SyncRoot.allCases.map(\.id))
        for plan in [first, second] {
            let batch = try XCTUnwrap(plan.sync)
            XCTAssertTrue((batch.safariEdits + batch.chromeEdits).allSatisfy { !roots.contains($0.item) })
            XCTAssertEqual(batch.preview?.conflicts.count, 0)
            XCTAssertTrue(plan.held.isEmpty)
        }
    }

    func testMoveAcrossRootsIsOneMoveInTheOtherBrowser() async throws {
        let actor = try coordinator(writeback: true)
        _ = try seedSafari()
        try await establishBaseline(actor)
        let moved = chromeTree(a: Array(defaultChildren().dropFirst()), menu: [defaultChildren()[0]])
        let plan = try await preview(actor, chrome: moved)
        XCTAssertEqual(plan.sync?.safariEdits.map(\.kind), [.moved])
        XCTAssertEqual(plan.sync?.safariEdits.first?.after?.parent, SyncRoot.menu.id)
        XCTAssertTrue(plan.sync?.chromeEdits.isEmpty == true)

        let written = try await poll(actor, chrome: moved)
        XCTAssertNil(written.0)
        XCTAssertEqual(written.1.phase, .waitingForChrome)
        let safariNodes = try SafariReader.read(plist).nodes
        XCTAssertEqual(safariNodes.first { $0.externalID == "one" }?.parentID, "menu")
        XCTAssertEqual(safariNodes.filter { $0.parentID == "a" }.map(\.externalID), ["two", "three"])
        let finished = try await poll(actor, chrome: moved)
        XCTAssertEqual(finished.1.phase, .synced)
    }

    func testCancelledFirstSyncKeepsTheRootsPairedForTheNextPreview() async throws {
        let actor = try coordinator(writeback: true)
        _ = try seedSafari()
        let tree = chromeTree(menu: [leaf("new-chrome", "New", "new")])
        let (s, c) = try await acquire(actor, chrome: tree)
        _ = try await actor.enableSync(safari: s, chrome: c, installationID: installation)
        let first = try await preview(actor, chrome: tree)
        XCTAssertEqual(first.sync?.safariEdits.map(\.kind), [.added])
        try await actor.approveSync(first, largeApproved: false, deletesApproved: false)
        let safariWrite = try await poll(actor, chrome: tree)
        XCTAssertEqual(safariWrite.1.phase, .waitingForChrome)
        try await actor.cancelApply(connection: connection)

        let next = try await preview(actor, chrome: tree)
        XCTAssertTrue(next.sync?.initial == true)
        XCTAssertTrue(next.held.isEmpty)
        XCTAssertTrue(next.sync?.safariEdits.isEmpty == true)
        XCTAssertTrue(next.sync?.chromeEdits.isEmpty == true)
        let newSafariID = try XCTUnwrap(SafariReader.read(plist).nodes.first { $0.title == "New" }?.externalID)
        XCTAssertEqual(next.sync?.items.first { $0.chromeID == "new-chrome" }?.safariID, newSafariID)
    }

    func testChromeCommandCarriesBothRootIDs() async throws {
        let actor = try coordinator()
        _ = try seedSafari()
        try await establishBaseline(actor)
        _ = try seedSafari(menu: [leaf("new-safari", "New", "new")])
        let polled = try await poll(actor, chrome: chromeTree())
        let create = try XCTUnwrap(polled.0)
        XCTAssertEqual(create.phase, "create")
        XCTAssertEqual(create.rootIDs, ["1", "2"])
        XCTAssertEqual(create.parentID, "2")
    }

    func testItemMovedToMobileBookmarksStillStopsSync() async throws {
        let actor = try coordinator()
        _ = try seedSafari()
        try await establishBaseline(actor)
        let moved = chromeTree(a: Array(defaultChildren().dropFirst()), outside: [defaultChildren()[0]])
        do {
            _ = try await preview(actor, chrome: moved)
            XCTFail("A synced item moved to Mobile bookmarks must stop the plan")
        } catch let error as ApplyError {
            XCTAssertEqual(error.logReason, .outsideFolder)
        }
        do {
            _ = try await poll(actor, chrome: moved)
            XCTFail("A synced item moved to Mobile bookmarks must stop sync")
        } catch let error as ApplyError {
            XCTAssertEqual(error.logReason, .outsideFolder)
        }
    }

    func testUnmatchedDuplicatesAreSetAsideWhileTheRestSyncs() async throws {
        let actor = try coordinator()
        let plan = try await previewWithUnmatchedDuplicates(actor)
        let batch = try XCTUnwrap(plan.sync)
        XCTAssertTrue(plan.held.isEmpty)
        XCTAssertEqual(batch.chromeEdits.map(\.kind), [.added])
        XCTAssertEqual(batch.chromeEdits.first?.after?.title, "Safari menu")
        XCTAssertTrue(batch.safariEdits.isEmpty)
        XCTAssertFalse((batch.safariEdits + batch.chromeEdits).contains { $0.before?.title == "One" || $0.after?.title == "One" })
        XCTAssertEqual(Set(try XCTUnwrap(batch.preview?.unmatched).map(\.id)), ["safari:one", "safari:one-copy", "chrome:one"])
        try await actor.approveSync(plan, largeApproved: false, deletesApproved: false)
    }

    func testUnmatchedItemsStayOutOfBothBrowsersAndTheBaseline() async throws {
        let actor = try coordinator()
        let plan = try await previewWithUnmatchedDuplicates(actor)
        try await actor.approveSync(plan, largeApproved: false, deletesApproved: false)
        let (chromeMenu, status) = try await applyChromeCommands(actor, menu: [])
        XCTAssertEqual(status?.phase, .synced)
        XCTAssertEqual(chromeMenu.map(\.title), ["Safari menu"])
        XCTAssertEqual(try SafariReader.read(plist).nodes.filter { $0.title == "One" }.map(\.externalID), ["one", "one-copy"])
        let state = try await actor.applyState()
        XCTAssertEqual(state.history.first?.status, "complete")
        let baseline = try await savedBaseline(actor)
        XCTAssertTrue(baseline.contains { $0.safariID == "safari-menu" && $0.chromeID == "created" })
        XCTAssertFalse(baseline.contains { $0.value.title == "One" })
    }

    func testResolvingADuplicatePairsTheRemainingCopiesWithoutEdits() async throws {
        let actor = try coordinator()
        let plan = try await previewWithUnmatchedDuplicates(actor)
        try await actor.approveSync(plan, largeApproved: false, deletesApproved: false)
        let (chromeMenu, _) = try await applyChromeCommands(actor, menu: [])
        let synced = chromeTree(menu: chromeMenu)

        _ = try seedSafari(menu: [leaf("safari-menu", "Safari menu", "safari-menu")])
        let resolved = try await preview(actor, chrome: synced)
        XCTAssertTrue(resolved.held.isEmpty)
        XCTAssertEqual(resolved.sync?.preview?.conflicts.count, 0)
        XCTAssertTrue(resolved.sync?.safariEdits.isEmpty == true)
        XCTAssertTrue(resolved.sync?.chromeEdits.isEmpty == true)
        XCTAssertEqual(resolved.sync?.preview?.unmatched.count, 0)
        let polled = try await poll(actor, chrome: synced)
        XCTAssertEqual(polled.1.phase, .upToDate)
        let baseline = try await savedBaseline(actor)
        XCTAssertEqual(baseline.filter { $0.value.title == "One" }.map { [$0.safariID, $0.chromeID] }, [["one", "one"]])
    }

    func testUnmatchedFolderSetsAsideItsWholeSubtree() async throws {
        let actor = try coordinator()
        let privateChrome = leaf("private", "Private", "private")
        _ = try seedSafari(b: [leaf("private-safari", "Private", "private")],
                           menu: [folderNode("dup-1", "Dup"), folderNode("dup-2", "Dup"), leaf("safari-menu", "Safari menu", "safari-menu")],
                           nested: ["dup-1": [leaf("inside", "Inside", "inside")]])
        let nested = ["dup": [privateChrome]]
        let tree = chromeTree(menu: [folderNode("dup", "Dup")], nested: nested)
        let (s, c) = try await acquire(actor, chrome: tree)
        let scope = try await actor.enableSync(safari: s, chrome: c, installationID: installation)
        _ = try await actor.updateIgnoreRules([try .init(pattern: "https://sync.example/private")], for: scope)
        let plan = try await preview(actor, chrome: tree)
        let batch = try XCTUnwrap(plan.sync)
        let preview = try XCTUnwrap(batch.preview)
        XCTAssertTrue(plan.held.isEmpty)
        XCTAssertTrue(batch.safariEdits.isEmpty)
        XCTAssertEqual(batch.chromeEdits.map(\.after?.title), ["Safari menu"])
        XCTAssertEqual(Dictionary(uniqueKeysWithValues: preview.unmatched.map { ($0.id, $0.descendants) }),
                       ["safari:dup-1": 1, "safari:dup-2": 0, "chrome:dup": 1])
        XCTAssertEqual(preview.excluded.map(\.id), ["safari:private-safari"])

        try await actor.approveSync(plan, largeApproved: false, deletesApproved: false)
        let (chromeMenu, status) = try await applyChromeCommands(actor, menu: [folderNode("dup", "Dup")], nested: nested)
        XCTAssertEqual(status?.phase, .synced)
        XCTAssertEqual(chromeMenu.map(\.title), ["Dup", "Safari menu"])
        let synced = chromeTree(menu: chromeMenu, nested: nested)
        let first = try await poll(actor, chrome: synced)
        XCTAssertEqual(first.1.phase, .upToDate)
        let baseline = try await savedBaseline(actor)
        XCTAssertTrue(baseline.contains { $0.safariID == "private-safari" && $0.excluded == true })
        XCTAssertFalse(baseline.contains { $0.chromeID == "private" || $0.chromeID == "dup" })
        XCTAssertFalse(baseline.contains { ["dup-1", "dup-2", "inside"].contains($0.safariID) })
        let second = try await poll(actor, chrome: synced)
        XCTAssertEqual(second.1.phase, .upToDate)
        let unchanged = try await savedBaseline(actor)
        XCTAssertEqual(unchanged, baseline)
    }

    func testFirstSyncPairsSameTitleDifferentURLAsAURLConflict() async throws {
        let actor = try coordinator()
        _ = try seedSafari(a: defaultChildren() + [leaf("news-safari", "News", "news-a")])
        let tree = chromeTree(a: defaultChildren() + [leaf("news-chrome", "News", "news-b")])
        let (s, c) = try await acquire(actor, chrome: tree)
        _ = try await actor.enableSync(safari: s, chrome: c, installationID: installation)
        let plan = try await preview(actor, chrome: tree)
        let batch = try XCTUnwrap(plan.sync)
        let preview = try XCTUnwrap(batch.preview)
        XCTAssertTrue(preview.unmatched.isEmpty)
        XCTAssertEqual(preview.conflicts.count, 1)
        let conflict = try XCTUnwrap(preview.conflicts.first)
        XCTAssertEqual(conflict.id, SyncConflict.ID(kind: .url, safari: "news-safari", chrome: "news-chrome",
                                                    compared: .values("https://sync.example/news-a", "https://sync.example/news-b")))
        XCTAssertEqual(conflict.contents, .url(safari: "https://sync.example/news-a", chrome: "https://sync.example/news-b"))
        XCTAssertNil(conflict.choice)
        XCTAssertTrue(batch.safariEdits.isEmpty)
        XCTAssertTrue(batch.chromeEdits.isEmpty)
        await assertApprovalRejected(actor, plan, large: true, deletes: true)
    }

    func testChoosingTheURLConflictUpdatesOnlyTheOtherBrowser() async throws {
        let actor = try coordinator(writeback: true)
        _ = try seedSafari(a: defaultChildren() + [leaf("news-safari", "News", "news-a")])
        let tree = chromeTree(a: defaultChildren() + [leaf("news-chrome", "News", "news-b")])
        let (s, c) = try await acquire(actor, chrome: tree)
        _ = try await actor.enableSync(safari: s, chrome: c, installationID: installation)
        let conflicted = try await preview(actor, chrome: tree)
        let conflict = try XCTUnwrap(conflicted.sync?.preview?.conflicts.first)

        let chosen = try await preview(actor, chrome: tree, choices: [conflict.id: .chrome])
        let batch = try XCTUnwrap(chosen.sync)
        XCTAssertEqual(batch.safariEdits.map(\.kind), [.updated])
        XCTAssertEqual(batch.safariEdits.first?.after?.url, "https://sync.example/news-b")
        XCTAssertTrue(batch.chromeEdits.isEmpty)
        try await actor.approveSync(chosen, largeApproved: false, deletesApproved: false)
        let written = try await poll(actor, chrome: tree)
        XCTAssertNil(written.0)
        XCTAssertEqual(written.1.phase, .waitingForChrome)
        let finished = try await poll(actor, chrome: tree)
        XCTAssertNil(finished.0)
        XCTAssertEqual(finished.1.phase, .synced)
        let news = try XCTUnwrap(try SafariReader.read(plist).nodes.first { $0.externalID == "news-safari" })
        XCTAssertEqual(news.url, "https://sync.example/news-b")
        let baseline = try await savedBaseline(actor)
        XCTAssertEqual(baseline.filter { $0.value.title == "News" }.map { [$0.safariID, $0.chromeID, $0.value.url] },
                       [["news-safari", "news-chrome", "https://sync.example/news-b"]])
    }

    func testFirstSyncPairsSameURLDifferentTitleAsATitleConflict() async throws {
        let actor = try coordinator()
        _ = try seedSafari(a: defaultChildren() + [leaf("news-safari", "News", "news")])
        let tree = chromeTree(a: defaultChildren() + [leaf("news-chrome", "Headlines", "news")])
        let (s, c) = try await acquire(actor, chrome: tree)
        _ = try await actor.enableSync(safari: s, chrome: c, installationID: installation)
        let plan = try await preview(actor, chrome: tree)
        let batch = try XCTUnwrap(plan.sync)
        let preview = try XCTUnwrap(batch.preview)
        XCTAssertTrue(preview.unmatched.isEmpty)
        XCTAssertEqual(preview.conflicts.map(\.id), [SyncConflict.ID(kind: .title, safari: "news-safari", chrome: "news-chrome",
                                                                compared: .values("News", "Headlines"))])
        XCTAssertEqual(preview.conflicts.first?.contents, .title(safari: "News", chrome: "Headlines"))
        XCTAssertTrue(batch.safariEdits.isEmpty)
        XCTAssertTrue(batch.chromeEdits.isEmpty)
    }

    func testNewPairWithDifferentURLsAfterTheFirstSyncWaitsForAChoice() async throws {
        let actor = try coordinator()
        _ = try seedSafari()
        try await establishBaseline(actor)
        _ = try seedSafari(a: defaultChildren() + [leaf("news-safari", "News", "news-a")], b: [leaf("new", "New", "new")])
        let tree = chromeTree(a: defaultChildren() + [leaf("news-chrome", "News", "news-b")])
        let waiting = try await poll(actor, chrome: tree)
        XCTAssertNil(waiting.0)
        XCTAssertEqual(waiting.1.phase, .waitingForApproval)
        let plan = try await preview(actor, chrome: tree)
        let conflicts = try XCTUnwrap(plan.sync?.preview?.conflicts)
        XCTAssertEqual(conflicts.map(\.id), [SyncConflict.ID(kind: .url, safari: "news-safari", chrome: "news-chrome",
                                                        compared: .values("https://sync.example/news-a", "https://sync.example/news-b"))])
        XCTAssertTrue(plan.sync?.chromeEdits.isEmpty == true)

        let chosen = try await preview(actor, chrome: tree, choices: [conflicts[0].id: .safari])
        let chromeEdits = try XCTUnwrap(chosen.sync?.chromeEdits)
        XCTAssertEqual(chromeEdits.filter { $0.kind == .added }.map(\.after?.title), ["New"])
        XCTAssertEqual(chromeEdits.filter { $0.kind == .updated }.map { [$0.after?.title, $0.after?.url] },
                       [["News", "https://sync.example/news-a"]])
        XCTAssertEqual(chromeEdits.count, 2)
        try await actor.approveSync(chosen, largeApproved: true, deletesApproved: false)
        let applying = try await poll(actor, chrome: tree)
        XCTAssertEqual(applying.1.phase, .applying)
        XCTAssertEqual(applying.0?.phase, "create")
    }

    func testSimilarItemsWithMoreThanOneCandidateStayUnmatched() async throws {
        let actor = try coordinator()
        // Folder A: two of one title against one. Folder B: two against two. Other bookmarks: Safari's item resembles
        // one Chrome item by title and another by URL.
        _ = try seedSafari(a: defaultChildren() + [leaf("news-1", "News", "news-a"), leaf("news-2", "News", "news-b")],
                           b: [leaf("docs-1", "Docs", "docs-a"), leaf("docs-2", "Docs", "docs-b")],
                           menu: [leaf("tools", "Tools", "tools")])
        let tree = chromeTree(a: defaultChildren() + [leaf("news-c", "News", "news-c")],
                              b: [leaf("docs-c", "Docs", "docs-c"), leaf("docs-d", "Docs", "docs-d")],
                              menu: [leaf("tools-title", "Tools", "other"), leaf("tools-url", "Shop", "tools")])
        let (s, c) = try await acquire(actor, chrome: tree)
        _ = try await actor.enableSync(safari: s, chrome: c, installationID: installation)
        let plan = try await preview(actor, chrome: tree)
        let preview = try XCTUnwrap(plan.sync?.preview)
        XCTAssertEqual(Set(preview.unmatched.map(\.id)), [
            "safari:news-1", "safari:news-2", "chrome:news-c",
            "safari:docs-1", "safari:docs-2", "chrome:docs-c", "chrome:docs-d",
            "safari:tools", "chrome:tools-title", "chrome:tools-url",
        ])
        XCTAssertTrue(preview.conflicts.isEmpty)
    }

    func testSameTitleItemsWithExactCounterpartsArePaired() async throws {
        let actor = try coordinator()
        _ = try seedSafari(a: defaultChildren() + [leaf("news-1", "News", "news-a"), leaf("news-2", "News", "news-b")])
        let tree = chromeTree(a: defaultChildren() + [leaf("news-c1", "News", "news-a"), leaf("news-c2", "News", "news-b")])
        let (s, c) = try await acquire(actor, chrome: tree)
        _ = try await actor.enableSync(safari: s, chrome: c, installationID: installation)
        let plan = try await preview(actor, chrome: tree)
        let batch = try XCTUnwrap(plan.sync)
        let preview = try XCTUnwrap(batch.preview)
        XCTAssertTrue(preview.unmatched.isEmpty)
        XCTAssertTrue(preview.conflicts.isEmpty)
        XCTAssertTrue(batch.safariEdits.isEmpty)
        XCTAssertTrue(batch.chromeEdits.isEmpty)
    }

    func testExactPairsAreTakenFirstAndTheRestFollowTheSimilarRule() async throws {
        let actor = try coordinator()
        _ = try seedSafari(a: defaultChildren() + [leaf("news-1", "News", "news-a"), leaf("news-2", "News", "news-b")])
        let tree = chromeTree(a: defaultChildren() + [leaf("news-c1", "News", "news-a"), leaf("news-c2", "News", "news-c")])
        let (s, c) = try await acquire(actor, chrome: tree)
        _ = try await actor.enableSync(safari: s, chrome: c, installationID: installation)
        let plan = try await preview(actor, chrome: tree)
        let batch = try XCTUnwrap(plan.sync)
        let preview = try XCTUnwrap(batch.preview)
        XCTAssertTrue(preview.unmatched.isEmpty)
        XCTAssertEqual(preview.conflicts.map(\.id), [SyncConflict.ID(kind: .url, safari: "news-2", chrome: "news-c2",
                                                                compared: .values("https://sync.example/news-b", "https://sync.example/news-c"))])
        XCTAssertEqual(preview.conflicts.first?.contents, .url(safari: "https://sync.example/news-b", chrome: "https://sync.example/news-c"))
        XCTAssertTrue(batch.safariEdits.isEmpty)
        XCTAssertTrue(batch.chromeEdits.isEmpty)
    }

    func testExactDuplicatesStayUnmatched() async throws {
        let actor = try coordinator()
        // Folder A: one item against three identical ones. Folder B: two identical items in each browser.
        _ = try seedSafari(a: defaultChildren() + [leaf("news-1", "News", "news")],
                           b: [leaf("docs-1", "Docs", "docs"), leaf("docs-2", "Docs", "docs")])
        let tree = chromeTree(a: defaultChildren() + [leaf("news-c1", "News", "news"), leaf("news-c2", "News", "news"),
                                                      leaf("news-c3", "News", "news")],
                              b: [leaf("docs-c1", "Docs", "docs"), leaf("docs-c2", "Docs", "docs")])
        let (s, c) = try await acquire(actor, chrome: tree)
        _ = try await actor.enableSync(safari: s, chrome: c, installationID: installation)
        let plan = try await preview(actor, chrome: tree)
        let preview = try XCTUnwrap(plan.sync?.preview)
        XCTAssertEqual(Set(preview.unmatched.map(\.id)), [
            "safari:news-1", "chrome:news-c1", "chrome:news-c2", "chrome:news-c3",
            "safari:docs-1", "safari:docs-2", "chrome:docs-c1", "chrome:docs-c2",
        ])
        XCTAssertTrue(preview.conflicts.isEmpty)
    }

    func testRenamingOneOfAPairBeforeChoosingAddsBothToTheOtherBrowser() async throws {
        let actor = try coordinator()
        _ = try seedSafari(a: defaultChildren() + [leaf("news-safari", "News", "news-a")])
        let tree = chromeTree(a: defaultChildren() + [leaf("news-chrome", "News", "news-b")])
        let (s, c) = try await acquire(actor, chrome: tree)
        _ = try await actor.enableSync(safari: s, chrome: c, installationID: installation)
        let conflicted = try await preview(actor, chrome: tree)
        XCTAssertEqual(conflicted.sync?.preview?.conflicts.count, 1)

        let renamed = chromeTree(a: defaultChildren() + [leaf("news-chrome", "World news", "news-b")])
        let plan = try await preview(actor, chrome: renamed)
        let batch = try XCTUnwrap(plan.sync)
        let preview = try XCTUnwrap(batch.preview)
        XCTAssertTrue(preview.conflicts.isEmpty)
        XCTAssertTrue(preview.unmatched.isEmpty)
        XCTAssertEqual(batch.chromeEdits.filter { $0.kind == .added }.map { [$0.after?.title, $0.after?.url] },
                       [["News", "https://sync.example/news-a"]])
        XCTAssertEqual(batch.safariEdits.filter { $0.kind == .added }.map { [$0.after?.title, $0.after?.url] },
                       [["World news", "https://sync.example/news-b"]])
    }

    func testNewPairWithOneSideExcludedIsExcludedOnBothSidesWithoutAConflict() async throws {
        let actor = try coordinator()
        _ = try seedSafari(a: defaultChildren() + [leaf("news-safari", "News", "news-a")])
        let tree = chromeTree(a: defaultChildren() + [withURL("https://tracker.example/news", id: "news-chrome", title: "News")])
        let (s, c) = try await acquire(actor, chrome: tree)
        let scope = try await actor.enableSync(safari: s, chrome: c, installationID: installation)
        _ = try await actor.updateIgnoreRules([try .init(pattern: "tracker.example")], for: scope)
        let plan = try await preview(actor, chrome: tree)
        let batch = try XCTUnwrap(plan.sync)
        let preview = try XCTUnwrap(batch.preview)
        XCTAssertTrue(plan.held.isEmpty)
        XCTAssertTrue(preview.conflicts.isEmpty)
        XCTAssertTrue(preview.unmatched.isEmpty)
        XCTAssertEqual(preview.excluded.map(\.id), ["safari:news-safari", "chrome:news-chrome"])
        XCTAssertTrue(batch.safariEdits.isEmpty)
        XCTAssertTrue(batch.chromeEdits.isEmpty)
    }

    func testSyncedSiblingsReorderAroundUnmatchedItems() async throws {
        let actor = try coordinator(writeback: true)
        _ = try seedSafari()
        try await establishBaseline(actor)
        let (one, two, three) = (defaultChildren()[0], defaultChildren()[1], defaultChildren()[2])
        let newsSafari = leaf("news-safari", "News", "news-a")
        _ = try seedSafari(a: [one, newsSafari, leaf("news-copy", "News", "news-a"), two, three])
        let reordered = chromeTree(a: [three, one, leaf("news-chrome", "News", "news-b"), two])
        let plan = try await preview(actor, chrome: reordered)
        XCTAssertEqual(plan.sync?.preview?.unmatched.count, 3)
        XCTAssertEqual(plan.sync?.safariEdits.map(\.kind), [.reordered])
        XCTAssertTrue(plan.sync?.chromeEdits.isEmpty == true)

        let written = try await poll(actor, chrome: reordered)
        XCTAssertNil(written.0)
        XCTAssertEqual(written.1.phase, .waitingForChrome)
        let safariNodes = try SafariReader.read(plist).nodes
        XCTAssertEqual(safariNodes.filter { $0.parentID == "a" }.map(\.externalID), ["three", "one", "news-safari", "news-copy", "two"])
        let news = try XCTUnwrap(safariNodes.first { $0.externalID == "news-safari" })
        XCTAssertEqual([news.title, news.url], [newsSafari.title, newsSafari.url])
        let finished = try await poll(actor, chrome: reordered)
        XCTAssertEqual(finished.1.phase, .synced)
        let after = try await poll(actor, chrome: reordered)
        XCTAssertNil(after.0)
        XCTAssertEqual(after.1.phase, .upToDate)
    }

    func testNewUnmatchedItemsDoNotStopAutomaticSync() async throws {
        let actor = try coordinator()
        _ = try seedSafari()
        try await establishBaseline(actor)
        _ = try seedSafari(a: defaultChildren() + [leaf("news-safari", "News", "news-a"), leaf("news-copy", "News", "news-a")],
                           b: [leaf("new", "New", "new")])
        let polled = try await poll(actor, chrome: chromeTree(a: defaultChildren() + [leaf("news-chrome", "News", "news-b")]))
        XCTAssertEqual(polled.1.phase, .applying)
        XCTAssertEqual(polled.0?.phase, "create")
        XCTAssertEqual(polled.0?.parentID, "b")
        XCTAssertEqual(polled.0?.url, "https://sync.example/new")
    }

    func testDeletingAnUnmatchedItemDeletesNothingInTheOtherBrowser() async throws {
        let actor = try coordinator()
        _ = try seedSafari()
        try await establishBaseline(actor)
        let tree = chromeTree(a: defaultChildren() + [leaf("news-chrome", "News", "news-b")])
        _ = try seedSafari(a: defaultChildren() + [leaf("news-safari", "News", "news-a"), leaf("news-copy", "News", "news-a")])
        let unmatched = try await poll(actor, chrome: tree)
        XCTAssertEqual(unmatched.1.phase, .upToDate)

        _ = try seedSafari()
        let plan = try await preview(actor, chrome: tree)
        XCTAssertTrue(plan.held.isEmpty)
        XCTAssertTrue(plan.sync?.deletes == false)
        XCTAssertTrue(plan.sync?.chromeEdits.isEmpty == true)
        XCTAssertEqual(plan.sync?.safariEdits.map(\.kind), [.added])
    }

    func testSyncedItemMovedIntoAnUnmatchedFolderHoldsTheWholePlan() async throws {
        let actor = try coordinator()
        _ = try seedSafari()
        try await establishBaseline(actor)
        _ = try seedSafari(menu: [folderNode("dup-1", "Dup"), folderNode("dup-2", "Dup")])
        let moved = chromeTree(a: Array(defaultChildren().dropFirst()), menu: [folderNode("dup", "Dup")],
                               nested: ["dup": [defaultChildren()[0]]])
        let plan = try await preview(actor, chrome: moved)
        XCTAssertEqual(plan.held.map(\.reason), [.syncedItemInUnmatchedFolder(.chrome, "Other Bookmarks / Dup / One")])
        XCTAssertTrue(plan.sync?.safariEdits.isEmpty == true)
        XCTAssertTrue(plan.sync?.chromeEdits.isEmpty == true)
        await assertApprovalRejected(actor, plan, large: true, deletes: true)
    }

    func testUpToDateStatusCountsUnmatchedItems() async throws {
        let actor = try coordinator()
        _ = try seedSafari()
        try await establishBaseline(actor)
        let matching = try await poll(actor, chrome: chromeTree())
        XCTAssertEqual(matching.1.phase, .upToDate)
        XCTAssertEqual(matching.1.message, String(localized: "The bookmarks in both browsers match."))

        _ = try seedSafari(a: defaultChildren() + [leaf("news-safari", "News", "news-a"), leaf("news-copy", "News", "news-a")])
        let unmatched = try await poll(actor, chrome: chromeTree(a: defaultChildren() + [leaf("news-chrome", "News", "news-b")]))
        XCTAssertNil(unmatched.0)
        XCTAssertEqual(unmatched.1.phase, .upToDate)
        let count = 3
        XCTAssertEqual(unmatched.1.message, String(localized: "The synced bookmarks in both browsers match. Items that could not be matched: \(count). Check them on the Sync page."))
    }

    func testPlansAndBaselinesSavedBeforeUnmatchedItemsStillDecode() throws {
        let item = UUID(), excluded = UUID()
        let one = """
            {"id":"\(item.uuidString)","safariID":"one","chromeID":"one",
             "value":{"title":"One","url":"https://sync.example/one","parent":"\(SyncRoot.bar.id.uuidString)","position":0}}
            """
        let privateItem = """
            {"id":"\(excluded.uuidString)","safariID":"private","excluded":true,
             "value":{"title":"Private","url":"https://sync.example/private","parent":"\(SyncRoot.bar.id.uuidString)","position":1}}
            """
        let baseline = try JSONDecoder().decode([SyncItem].self, from: Data("[\(one),\(privateItem)]".utf8))
        XCTAssertEqual(baseline.map(\.id), [item, excluded])
        XCTAssertEqual(baseline.map(\.excluded), [nil, true])
        XCTAssertEqual(baseline.map(\.unmatched), [nil, nil])
        let batch = try JSONDecoder().decode(SyncBatch.self, from: Data("""
            {"initial":false,"items":[\(one),\(privateItem)],"desired":[\(one)],"safariEdits":[],"chromeEdits":[],
             "chromeIndex":0,"staged":false,"safariVerified":false}
            """.utf8))
        XCTAssertEqual(batch.items, baseline)
        XCTAssertEqual(batch.baseline, baseline)
    }

    func testFolderRuleMatchesOnlyWithinItsRoot() async throws {
        let actor = try coordinator()
        _ = try seedSafari(b: [leaf("bar-private", "Bar private", "bar-private")], menu: [folderNode("menu-b", "B")])
        let (s, c) = try await acquire(actor, chrome: chromeTree())
        let scope = try await actor.enableSync(safari: s, chrome: c, installationID: installation)
        _ = try await actor.updateIgnoreRules([.folder(.bar, ["B"])], for: scope)
        let plan = try await preview(actor, chrome: chromeTree())
        let batch = try XCTUnwrap(plan.sync)
        let excluded = try XCTUnwrap(batch.preview?.excluded)
        XCTAssertEqual(Set(excluded.map(\.id)), ["safari:b", "safari:bar-private", "chrome:b"])
        XCTAssertEqual(batch.chromeEdits.map(\.kind), [.added])
        XCTAssertEqual(batch.chromeEdits.first?.after?.title, "B")
        XCTAssertEqual(batch.chromeEdits.first?.after?.parent, SyncRoot.menu.id)
        XCTAssertTrue(batch.safariEdits.isEmpty)
    }

    func testRootPairRuleExcludesEverythingUnderThatRoot() async throws {
        let actor = try coordinator()
        _ = try seedSafari(b: [leaf("bar-only", "Bar only", "bar-only")], menu: [leaf("menu-only", "Menu only", "menu-only")])
        let tree = chromeTree(a: [leaf("one", "Chrome title", "one")] + defaultChildren().dropFirst())
        let (s, c) = try await acquire(actor, chrome: tree)
        let scope = try await actor.enableSync(safari: s, chrome: c, installationID: installation)
        let rule = SyncIgnoreRule.folder(.bar, [])
        XCTAssertEqual(rule.label, SyncRoot.bar.label)
        _ = try await actor.updateIgnoreRules([rule], for: scope)
        let plan = try await preview(actor, chrome: tree)
        let batch = try XCTUnwrap(plan.sync)
        XCTAssertTrue(plan.held.isEmpty)
        XCTAssertEqual(batch.preview?.conflicts.count, 0)
        XCTAssertTrue(batch.safariEdits.isEmpty)
        XCTAssertEqual(batch.chromeEdits.map(\.after?.title), ["Menu only"])
        XCTAssertEqual(batch.chromeEdits.first?.after?.parent, SyncRoot.menu.id)
        let excluded = Set(try XCTUnwrap(batch.preview?.excluded).map(\.id))
        XCTAssertTrue(excluded.isSuperset(of: ["safari:bar-only", "safari:one", "chrome:one", "chrome:a", "chrome:b"]))

        try await actor.approveSync(plan, largeApproved: false, deletesApproved: false)
        let polled = try await poll(actor, chrome: tree)
        let create = try XCTUnwrap(polled.0)
        XCTAssertEqual(create.rootIDs, ["2"])
        XCTAssertEqual(create.parentID, "2")
    }

    func testRemovingARootPairRuleBringsThatRootBackIntoSync() async throws {
        let actor = try coordinator(writeback: true)
        _ = try seedSafari(b: [leaf("bar-only", "Bar only", "bar-only")], menu: [leaf("menu-only", "Menu only", "menu-only")])
        var chromeB: [ExternalNode] = []
        var chromeMenu: [ExternalNode] = []
        func applyChromeCommands(into folder: String, roots: [String]) async throws -> SyncPollStatus? {
            for _ in 0..<6 {
                let (command, status) = try await poll(actor, chrome: chromeTree(b: chromeB, menu: chromeMenu))
                guard let command else { return status }
                XCTAssertEqual(command.rootIDs, roots)
                XCTAssertEqual(command.parentID, folder == "b" ? "b" : "2")
                var children = folder == "b" ? chromeB : chromeMenu
                switch command.phase {
                case "create":
                    children.insert(withURL(try XCTUnwrap(command.url), id: "created-\(folder)", title: command.title), at: try XCTUnwrap(command.index))
                case "finalize":
                    children = children.map { $0.externalID == command.nodeID ? withTitle($0, command.title) : $0 }
                default:
                    XCTFail("Unexpected Chrome command \(command.phase)")
                    return nil
                }
                if folder == "b" { chromeB = children } else { chromeMenu = children }
            }
            return nil
        }

        let (s, c) = try await acquire(actor, chrome: chromeTree())
        let scope = try await actor.enableSync(safari: s, chrome: c, installationID: installation)
        _ = try await actor.updateIgnoreRules([.folder(.bar, [])], for: scope)
        let first = try await preview(actor, chrome: chromeTree())
        XCTAssertEqual(first.sync?.chromeEdits.compactMap(\.after?.title), ["Menu only"])
        XCTAssertTrue(first.sync?.safariEdits.isEmpty == true)
        try await actor.approveSync(first, largeApproved: true, deletesApproved: false)
        let firstCommand = try await poll(actor, chrome: chromeTree())
        XCTAssertEqual(firstCommand.0?.rootIDs, ["2"])
        XCTAssertEqual(firstCommand.0?.phase, "create")
        chromeMenu = [withURL(try XCTUnwrap(firstCommand.0?.url), id: "created-menu", title: try XCTUnwrap(firstCommand.0?.title))]
        let firstSync = try await applyChromeCommands(into: "menu", roots: ["2"])
        XCTAssertEqual(firstSync?.phase, .synced)
        XCTAssertEqual(chromeMenu.map(\.title), ["Menu only"])

        let synced = try await actor.applyState()
        _ = try await actor.updateIgnoreRules([], for: XCTUnwrap(synced.scope))
        let plan = try await preview(actor, chrome: chromeTree(b: chromeB, menu: chromeMenu))
        let batch = try XCTUnwrap(plan.sync)
        XCTAssertTrue(plan.held.isEmpty)
        XCTAssertEqual(batch.preview?.conflicts.count, 0)
        XCTAssertTrue((batch.safariEdits + batch.chromeEdits).allSatisfy { !SyncRoot.itemIDs.contains($0.item) })
        XCTAssertEqual(Set(batch.items.map(\.id)).count, batch.items.count)
        XCTAssertNotEqual(batch.items.first { $0.id == SyncRoot.bar.id }?.excluded, true)
        XCTAssertEqual(batch.rootIDs(in: .safari), ["bar", "menu"])
        XCTAssertEqual(batch.rootIDs(in: .chrome), ["1", "2"])
        XCTAssertTrue(batch.safariEdits.isEmpty)
        XCTAssertEqual(batch.chromeEdits.compactMap(\.after?.title), ["Bar only"])

        try await actor.approveSync(plan, largeApproved: true, deletesApproved: false)
        let rejoined = try await applyChromeCommands(into: "b", roots: ["1", "2"])
        XCTAssertEqual(rejoined?.phase, .synced)
        XCTAssertEqual(chromeB.map(\.title), ["Bar only"])
        let state = try await actor.applyState()
        XCTAssertEqual(state.history.first?.status, "complete")
    }

    func testChromeAcceptsFolderChangesWhileEmptyButRejectsLosingTheLastURL() async throws {
        let actor = try coordinator()
        func tree(_ bar: [ExternalNode]) -> ParsedTree {
            chromeTree(nodes: chromeTree(bar: bar).nodes.filter { $0.externalID != "outside" })
        }
        _ = try await actor.ingestForSync(tree([]), for: chrome)
        let folder = folderNode("f", "Folder")
        let folders = tree([folder])
        let changed = try await actor.ingestForSync(folders, for: chrome)
        XCTAssertTrue(changed.current.nodes.contains { $0.externalID == "f" })
        _ = try await actor.ingestForSync(tree([folder, leaf("x", "X", "x")]), for: chrome)
        do {
            _ = try await actor.ingestForSync(folders, for: chrome)
            XCTFail("An unexpected loss of all URLs should stop sync")
        } catch AcquisitionError.empty {}
    }

    func testEmptyChromeProfileWithOnlyRootsIsAcceptedOnFirstRead() async throws {
        let actor = try coordinator()
        let roots = try ChromeReader.parse(Data("""
            [{"id":"0","title":"","children":[
              {"id":"1","title":"Bookmarks bar","parentId":"0","folderType":"bookmarks-bar","children":[]},
              {"id":"2","title":"Other bookmarks","parentId":"0","folderType":"other","children":[]}
            ]}]
            """.utf8), requireBookmarks: false)
        let accepted = try await actor.ingestForSync(roots, for: chrome, installationID: installation)
        XCTAssertEqual(accepted.current.syncRoots, ["1": .bar, "2": .menu])
        do {
            _ = try await actor.ingestForSync(ParsedTree(nodes: roots.nodes, warnings: []),
                                              for: SourceKey(source: .chrome, profile: "unrecorded"), installationID: installation)
            XCTFail("A first read without bookmarks or recorded roots must be rejected as empty")
        } catch AcquisitionError.empty {}
    }

    func testLegacyFolderPairingRowIsIgnoredAndLeftUntouched() async throws {
        let actor = try coordinator()
        _ = try seedSafari()
        let legacy = Data(#"""
            {"id":"\#(UUID().uuidString)","safariKey":{"source":"safari","profile":"p4"},"chromeKey":{"source":"chrome","profile":"p4"},
             "safariRoot":"bar","chromeRoot":"1","installationID":"\#(installation.uuidString)","safariPath":"BookmarksBar",
             "chromePath":"Bookmarks Bar","ignore":{"revision":"\#(UUID().uuidString)","rules":[{"folder":{"_0":["B"]}}],
             "removedRules":[],"needsApproval":false}}
            """#.utf8)
        let store = try SnapshotStore(url: database)
        try await store.database.write { db in
            try db.execute(sql: "CREATE TABLE managed_scope (id INTEGER PRIMARY KEY CHECK(id = 1), payload BLOB NOT NULL)")
            try db.execute(sql: "INSERT INTO managed_scope VALUES (1, ?)", arguments: [legacy])
        }
        let beforeEnabling = try await poll(actor, chrome: chromeTree())
        XCTAssertNil(beforeEnabling.0)
        XCTAssertEqual(beforeEnabling.1.logEvent, .held(.scopeApproval))
        let state = try await actor.applyState()
        XCTAssertNil(state.scope)

        let (s, c) = try await acquire(actor, chrome: chromeTree())
        let scope = try await actor.enableSync(safari: s, chrome: c, installationID: installation)
        XCTAssertNil(scope.ignore)
        let afterEnabling = try await poll(actor, chrome: chromeTree())
        XCTAssertEqual(afterEnabling.1.logEvent, .held(.firstApproval))
        let row = try await store.database.read { db in try Data.fetchOne(db, sql: "SELECT payload FROM managed_scope WHERE id = 1") }
        XCTAssertEqual(row, legacy)
    }

    func testSyncLogReadsEntriesRecordedBeforeWholeProfileSync() async throws {
        let store = try SnapshotStore(url: database)
        try await store.database.write { db in
            for event in [#"{"foldersApproved":{}}"#, #"{"held":{"_0":{"scopeApproval":{}}}}"#,
                          #"{"error":{"_0":"folderApproval","_1":{"other":{}}}}"#] {
                try db.execute(sql: "INSERT INTO sync_events (date, event, planID) VALUES (?, ?, NULL)", arguments: [Date(), Data(event.utf8)])
            }
        }
        let entries = try SyncEventLog(database: store.database).entries()
        XCTAssertEqual(entries.map(\.event), [.error(.folderApproval, .other), .held(.scopeApproval), .foldersApproved])
        XCTAssertTrue(entries.allSatisfy { !$0.event.text.title.isEmpty })
    }

    func testSyncedRemovalCountCoversOnlyBothRoots() async throws {
        let actor = try coordinator()
        let topLevel = [leaf("top-1", "Top 1", "top-1"), leaf("top-2", "Top 2", "top-2")]
        _ = try seedSafari(menu: [leaf("menu-one", "Menu one", "menu-one")], outside: topLevel)
        let mobile = [leaf("mobile-1", "Mobile 1", "mobile-1"), leaf("mobile-2", "Mobile 2", "mobile-2")]
        let full = chromeTree(menu: [leaf("menu-one", "Menu one", "menu-one")], outside: mobile)
        try await establishBaseline(actor, chrome: full)
        let scope = try await actor.applyState().scope

        let chromeDrop: AcquisitionDrop
        do {
            _ = try await actor.ingestForSync(chromeTree(a: [defaultChildren()[0]]), for: chrome, installationID: installation)
            return XCTFail("Bulk removal must wait for confirmation")
        } catch let drop as AcquisitionDrop { chromeDrop = drop }
        XCTAssertEqual(chromeDrop.removedIDs, ["two", "three", "menu-one", "mobile-1", "mobile-2"])
        XCTAssertEqual(chromeDrop.syncedRemovalCount(scope: scope, installationID: installation), 3)

        _ = try seedSafari(a: [])
        let safariDrop: AcquisitionDrop
        do {
            _ = try await currentSafari(actor)
            return XCTFail("Bulk removal must wait for confirmation")
        } catch let drop as AcquisitionDrop { safariDrop = drop }
        XCTAssertEqual(safariDrop.removedIDs, ["one", "two", "three", "menu-one", "top-1", "top-2"])
        XCTAssertEqual(safariDrop.syncedRemovalCount(scope: scope, installationID: nil), 4)
    }

    func testDuplicateChromeRootsSyncOnlyTheAccountCopy() async throws {
        let actor = try coordinator()
        _ = try seedSafari(menu: [leaf("safari-menu", "Safari menu", "safari-menu")])
        let tree = accountChromeTree(chromeTree(), device: chromeTree(menu: [leaf("device-only", "Device only", "device-only")]))
        let (s, c) = try await acquire(actor, chrome: tree)
        _ = try await actor.enableSync(safari: s, chrome: c, installationID: installation)
        let plan = try await actor.previewSync(safari: s, chrome: c, installationID: installation)
        let batch = try XCTUnwrap(plan.sync)
        XCTAssertTrue(batch.initial)
        XCTAssertEqual(batch.rootIDs(in: .chrome), ["30", "31"])
        XCTAssertTrue(batch.safariEdits.isEmpty)
        XCTAssertEqual(batch.chromeEdits.map(\.after?.title), ["Safari menu"])

        try await actor.approveSync(plan, largeApproved: false, deletesApproved: false)
        let polled = try await poll(actor, chrome: tree)
        let command = try XCTUnwrap(polled.0)
        XCTAssertEqual(command.phase, "create")
        XCTAssertEqual(command.rootIDs, ["30", "31"])
        XCTAssertEqual(command.parentID, "31")
    }

    func testSyncedRemovalCountIgnoresTheUnselectedChromeRoot() async throws {
        let actor = try coordinator()
        _ = try seedSafari()
        let device = chromeTree(menu: [leaf("device-only", "Device only", "device-only")])
        try await establishBaseline(actor, chrome: accountChromeTree(chromeTree(), device: device))
        let scope = try await actor.applyState().scope

        let drop: AcquisitionDrop
        do {
            _ = try await actor.ingestForSync(accountChromeTree(chromeTree(), device: nil), for: chrome, installationID: installation)
            return XCTFail("Chrome hiding the device roots must wait for confirmation")
        } catch let error as AcquisitionDrop { drop = error }
        XCTAssertTrue(drop.removedIDs.isSuperset(of: ["1", "2", "one", "device-only"]))
        XCTAssertEqual(drop.syncedRemovalCount(scope: scope, installationID: installation), 0)
    }

    func testChromeSignInStopsSyncUntilTurnedOnAgain() async throws {
        let actor = try coordinator()
        _ = try seedSafari()
        try await establishBaseline(actor)
        let first = try await actor.applyState().scope
        let signedIn = accountChromeTree(chromeTree(), device: chromeTree())

        let held = try await poll(actor, chrome: signedIn)
        XCTAssertNil(held.0)
        XCTAssertEqual(held.1.logEvent, .held(.chromeRootsChanged))
        XCTAssertEqual(held.1.logEvent?.text.title, SyncLogEvent.held(.firstApproval).text.title)
        do {
            _ = try await preview(actor, chrome: signedIn)
            XCTFail("Sync contents must not be made for other Chrome roots than the last sync used")
        } catch let error as ApplyError {
            XCTAssertEqual(error.logReason, .chromeRootsChanged)
        }

        let (s, c) = try await acquire(actor, chrome: signedIn)
        let restarted = try await actor.enableSync(safari: s, chrome: c, installationID: installation)
        XCTAssertNotEqual(restarted.id, first?.id)
        let next = try await poll(actor, chrome: signedIn)
        XCTAssertNil(next.0)
        XCTAssertEqual(next.1.logEvent, .held(.firstApproval))
    }

    func testChromeSignOutNeverPlansSafariDeletions() async throws {
        let actor = try coordinator()
        let safariMenu = leaf("safari-menu", "Safari menu", "safari-menu")
        _ = try seedSafari(menu: [safariMenu])
        try await establishBaseline(actor, chrome: accountChromeTree(chromeTree(menu: [safariMenu]), device: chromeTree()))
        let first = try await actor.applyState().scope
        let signedOut = chromeTree()

        let drop: AcquisitionDrop
        do {
            _ = try await acquire(actor, chrome: signedOut)
            return XCTFail("Chrome removing the account roots must wait for confirmation")
        } catch let error as AcquisitionDrop { drop = error }
        XCTAssertEqual(Set(drop.removedTopLevelFolders), ["Bookmarks Bar", "Other Bookmarks"])
        _ = try await actor.confirmDrop(drop)
        let held = try await poll(actor, chrome: signedOut)
        XCTAssertNil(held.0)
        XCTAssertEqual(held.1.logEvent, .held(.chromeRootsChanged))

        let (s, c) = try await acquire(actor, chrome: signedOut)
        let restarted = try await actor.enableSync(safari: s, chrome: c, installationID: installation)
        XCTAssertNotEqual(restarted.id, first?.id)
        let plan = try await actor.previewSync(safari: s, chrome: c, installationID: installation)
        let batch = try XCTUnwrap(plan.sync)
        XCTAssertTrue(batch.initial)
        XCTAssertFalse(batch.deletes)
        XCTAssertTrue(batch.safariEdits.isEmpty)
        XCTAssertEqual(batch.chromeEdits.map(\.after?.title), ["Safari menu"])
    }

    func testChromeSignOutWithEmptyDeviceSideTurnsSyncOff() async throws {
        let actor = try coordinator()
        let safariMenu = leaf("safari-menu", "Safari menu", "safari-menu")
        _ = try seedSafari(menu: [safariMenu])
        try await establishBaseline(actor, chrome: accountChromeTree(chromeTree(menu: [safariMenu]), device: nil))
        let first = try await actor.applyState().scope

        let saved = try await actor.saved(chrome)
        do {
            _ = try await actor.ingestForSync(accountChromeTree(chromeTree(a: []), device: nil), for: chrome, installationID: installation)
            XCTFail("A read that keeps the synced roots but lost every bookmark must be rejected as empty")
        } catch AcquisitionError.empty {}
        let unchanged = try await actor.saved(chrome)
        XCTAssertEqual(unchanged?.current, saved?.current)

        func root(_ id: String, _ title: String, at index: Int) -> ExternalNode {
            ExternalNode(externalID: id, title: title, url: nil, parentID: "0", position: index, protectedRoot: true, unmodifiable: false)
        }
        let signedOut = chromeTree(nodes: [
            ExternalNode(externalID: "0", title: "", url: nil, parentID: nil, position: 0, protectedRoot: true, unmodifiable: false),
            root("1", "Bookmarks Bar", at: 0), root("2", "Other Bookmarks", at: 1), root("3", "Mobile Bookmarks", at: 2),
        ])
        let drop: AcquisitionDrop
        do {
            _ = try await actor.ingestForSync(signedOut, for: chrome, installationID: installation)
            return XCTFail("Chrome removing the account roots must wait for confirmation")
        } catch let error as AcquisitionDrop { drop = error }
        _ = try await actor.confirmDrop(drop)
        let held = try await poll(actor, chrome: signedOut)
        XCTAssertNil(held.0)
        XCTAssertEqual(held.1.logEvent, .held(.chromeRootsChanged))

        let (s, c) = try await acquire(actor, chrome: signedOut)
        let restarted = try await actor.enableSync(safari: s, chrome: c, installationID: installation)
        XCTAssertNotEqual(restarted.id, first?.id)
        let plan = try await actor.previewSync(safari: s, chrome: c, installationID: installation)
        let batch = try XCTUnwrap(plan.sync)
        XCTAssertTrue(batch.initial)
        XCTAssertFalse(batch.deletes)
        XCTAssertTrue(batch.safariEdits.isEmpty)
        XCTAssertFalse(batch.chromeEdits.isEmpty)
    }

    private func assertApprovalRejected(_ actor: SyncCoordinator, _ plan: ApplyPlan, large: Bool, deletes: Bool,
                                        file: StaticString = #filePath, line: UInt = #line) async {
        do {
            try await actor.approveSync(plan, largeApproved: large, deletesApproved: deletes)
            XCTFail("Unexpected approval", file: file, line: line)
        } catch {}
    }

    func testSafariEditDeletesABookmarkAndKeepsABackup() async throws {
        let actor = try coordinator(writeback: true)
        _ = try seedSafari()
        let observation = try await actor.editSafari(.delete(id: "one"), observed: currentSafari(actor))
        XCTAssertFalse(try SafariReader.read(plist).nodes.contains { $0.externalID == "one" })
        XCTAssertFalse(observation.current.nodes.contains { $0.externalID == "one" })
        XCTAssertTrue(observation.current.nodes.contains { $0.externalID == "two" })
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: backups.path).count, 1)
        let edits = try actor.events.entries().map(\.event).filter { if case .edited = $0 { true } else { false } }
        XCTAssertEqual(edits, [.edited(.safari, .delete)])
    }

    func testSafariEditDeletesALargeFolderWithoutReview() async throws {
        let actor = try coordinator(writeback: true)
        _ = try seedSafari(b: (0..<30).map { leaf("big-\($0)", "Big \($0)", "big-\($0)") })
        let observation = try await actor.editSafari(.delete(id: "b"), observed: currentSafari(actor))
        let remaining = try SafariReader.read(plist).nodes.map(\.externalID)
        XCTAssertFalse(remaining.contains { $0 == "b" || $0.hasPrefix("big-") })
        XCTAssertEqual(observation.current.nodes.map(\.externalID), remaining)
    }

    func testSafariEditMovesWithinAFolderAndToAnotherRoot() async throws {
        let actor = try coordinator(writeback: true)
        _ = try seedSafari()
        var observed = try await actor.editSafari(.move(id: "one", parentID: "a", position: 2), observed: currentSafari(actor)).current
        XCTAssertEqual(childNodes(try SafariReader.read(plist), of: "a").map(\.externalID), ["two", "three", "one"])
        observed = try await actor.editSafari(.move(id: "two", parentID: "b", position: 0), observed: observed).current
        _ = try await actor.editSafari(.move(id: "three", parentID: "menu", position: 0), observed: observed)
        let tree = try SafariReader.read(plist)
        XCTAssertEqual(childNodes(tree, of: "a").map(\.externalID), ["one"])
        XCTAssertEqual(childNodes(tree, of: "b").map(\.externalID), ["two"])
        XCTAssertEqual(childNodes(tree, of: "menu").map(\.externalID), ["three"])
    }

    func testSafariEditCreatesATrimmedFolderAtTheEnd() async throws {
        let actor = try coordinator(writeback: true)
        _ = try seedSafari()
        let observed = try await actor.editSafari(.createFolder(parentID: "a", title: "  New  "), observed: currentSafari(actor)).current
        let children = childNodes(try SafariReader.read(plist), of: "a")
        XCTAssertEqual(children.map(\.title), ["One", "Two", "Three", "New"])
        XCTAssertNil(children.last?.url)
        let before = try Data(contentsOf: plist)
        do {
            _ = try await actor.editSafari(.createFolder(parentID: "a", title: "   "), observed: observed)
            XCTFail("a folder without a name is not created")
        } catch {}
        XCTAssertEqual(try Data(contentsOf: plist), before)
    }

    func testSafariEditIsRefusedWithoutChangingTheFile() async throws {
        _ = try seedSafari(a: defaultChildren() + [folderNode("inner", "Inner")])
        let running = try SyncCoordinator(url: database, safariTarget: SafariSyncTarget(url: plist, backupDirectory: backups,
                                                                                      isSafariRunning: { _ in true }))
        try await assertSafariEditRefused(running, .delete(id: "one"), observed: currentSafari(running), as: .safariWrite(.safariRunning))

        let actor = try coordinator(writeback: true)
        let observed = try await currentSafari(actor)
        try await assertSafariEditRefused(actor, .delete(id: "outside"), observed: observed, as: .safariWrite(.outsideScope))
        try await assertSafariEditRefused(actor, .delete(id: "bar"), observed: observed, as: .safariWrite(.outsideScope))
        try await assertSafariEditRefused(actor, .move(id: "a", parentID: "inner", position: 0), observed: observed,
                                          as: .safariWrite(.invalidOperation))
        _ = try seedSafari()
        try await assertSafariEditRefused(actor, .delete(id: "one"), observed: observed, as: .safariWrite(.staleSnapshot))

        let (s, c) = try await acquire(actor, chrome: chromeTree(a: defaultChildren() + [leaf("chrome-only", "Chrome only", "chrome-only")]))
        _ = try await actor.enableSync(safari: s, chrome: c, installationID: installation)
        try await actor.approveSync(actor.previewSync(safari: s, chrome: c, installationID: installation), largeApproved: true, deletesApproved: false)
        try await assertSafariEditRefused(actor, .delete(id: "one"), observed: s, as: .activePlan)
    }

    private func assertSafariEditRefused(_ actor: SyncCoordinator, _ edit: BookmarkEdit, observed: BrowserSnapshot, as reason: SyncLogReason,
                                         line: UInt = #line) async throws {
        let before = try Data(contentsOf: plist)
        do {
            _ = try await actor.editSafari(edit, observed: observed)
            XCTFail("the edit was written", line: line)
        } catch {
            XCTAssertEqual(SyncLogReason(error), reason, line: line)
        }
        XCTAssertEqual(try Data(contentsOf: plist), before, line: line)
    }

    func testSafariEditIsSyncedAsASafariChange() async throws {
        let actor = try coordinator(writeback: true)
        // More synced items keep a reorder of two items from counting as a large change.
        _ = try seedSafari(extra: 30)
        try await establishBaseline(actor, chrome: chromeTree(extra: 30))
        let baseline = try await savedBaseline(actor)
        _ = try await actor.editSafari(.delete(id: "one"), observed: currentSafari(actor))
        let afterDeletion = try await savedBaseline(actor)
        XCTAssertEqual(afterDeletion, baseline)
        let held = try await poll(actor, chrome: chromeTree(extra: 30))
        XCTAssertNil(held.0)
        XCTAssertEqual(held.1.logEvent, .held(.deleteApproval))

        let chrome = chromeTree(a: Array(defaultChildren().dropFirst()), extra: 30)
        let matched = try await poll(actor, chrome: chrome)
        XCTAssertEqual(matched.1.phase, .upToDate)
        _ = try await actor.editSafari(.move(id: "two", parentID: "a", position: 1), observed: currentSafari(actor))
        let reorder = try await poll(actor, chrome: chrome)
        XCTAssertEqual(reorder.0?.phase, "move")
        XCTAssertEqual(reorder.0?.parentID, "a")
    }

    func testEditableItemsAreThoseBelowTheSyncRoots() throws {
        let store = try SnapshotStore(url: database)
        _ = try seedSafari(outside: [folderNode("outside-folder", "Outside folder")])
        let safariRead = try store.accept(SafariReader.read(plist), for: safari).current
        func node(_ id: String, in snapshot: BrowserSnapshot) throws -> BookmarkNode {
            try XCTUnwrap(snapshot.nodes.first { $0.externalID == id })
        }
        for id in ["one", "a", "b"] { XCTAssertTrue(safariRead.canEdit(try node(id, in: safariRead)), id) }
        for id in ["a", "b", "bar", "menu"] { XCTAssertTrue(safariRead.canHold(try node(id, in: safariRead)), id) }
        for id in ["bar", "menu", "root", "outside", "outside-folder"] { XCTAssertFalse(safariRead.canEdit(try node(id, in: safariRead)), id) }
        for id in ["root", "outside-folder", "one"] { XCTAssertFalse(safariRead.canHold(try node(id, in: safariRead)), id) }

        let locked = ExternalNode(externalID: "locked", title: "Locked", url: nil, parentID: nil, position: 0, protectedRoot: false, unmodifiable: true)
        let chromeRead = try store.accept(chromeTree(menu: [locked]), for: chrome).current
        for id in ["locked", "outside", "1", "3"] { XCTAssertFalse(chromeRead.canEdit(try node(id, in: chromeRead)), id) }
        for id in ["locked", "3"] { XCTAssertFalse(chromeRead.canHold(try node(id, in: chromeRead)), id) }
        XCTAssertTrue(chromeRead.canEdit(try node("one", in: chromeRead)))
        XCTAssertTrue(chromeRead.canHold(try node("2", in: chromeRead)))

        let accountRead = try store.accept(accountChromeTree(chromeTree(), device: chromeTree()),
                                           for: SourceKey(source: .chrome, profile: "account")).current
        XCTAssertTrue(accountRead.canEdit(try node("account-one", in: accountRead)))
        XCTAssertTrue(accountRead.canHold(try node("30", in: accountRead)))
        XCTAssertFalse(accountRead.canEdit(try node("one", in: accountRead)))
        XCTAssertFalse(accountRead.canHold(try node("a", in: accountRead)))
        XCTAssertFalse(accountRead.canHold(try node("1", in: accountRead)))
    }

    func testTreeRowsAndDropTargets() throws {
        let tree = chromeTree(bar: [folderNode("f", "F"), leaf("b1", "B1", "b1"), folderNode("e", "E"), leaf("b2", "B2", "b2")],
                              nested: ["f": [leaf("f1", "F1", "f1"), leaf("f2", "F2", "f2")]])
        let snapshot = try SnapshotStore(url: database).accept(tree, for: chrome).current
        func id(_ externalID: String) -> UUID { snapshot.nodes.first { $0.externalID == externalID }!.id }
        func shown(_ rows: [BookmarkTreeRow]) -> [String] { rows.map { "\($0.node.externalID)@\($0.depth)" } }

        XCTAssertEqual(shown(BookmarkTreeRow.rows(snapshot, expanded: [])), ["0@0"])
        XCTAssertEqual(shown(BookmarkTreeRow.rows(snapshot, expanded: [id("f")])), ["0@0"], "a folder inside a closed one stays hidden")
        let closed = BookmarkTreeRow.rows(snapshot, expanded: [id("0"), id("1")])
        XCTAssertEqual(shown(closed), ["0@0", "1@1", "f@2", "b1@2", "e@2", "b2@2", "2@1", "3@1"])
        let open = BookmarkTreeRow.rows(snapshot, expanded: [id("0"), id("1"), id("f"), id("e")])
        XCTAssertEqual(shown(open), ["0@0", "1@1", "f@2", "f1@3", "f2@3", "b1@2", "e@2", "b2@2", "2@1", "3@1"])
        XCTAssertEqual(open.filter(\.expanded).map(\.node.externalID), ["0", "1", "f", "e"])

        func target(_ rows: [BookmarkTreeRow], _ source: Int, _ destination: Int) -> String? {
            BookmarkTreeRow.moveTarget(rows, from: source, to: destination).map { target in
                "\(snapshot.nodes.first { $0.id == target.parentID }!.externalID)#\(target.position)"
            }
        }
        // Rows of `open`: 0 top, 1 bar, 2 F, 3 F1, 4 F2, 5 B1, 6 E, 7 B2, 8 Other, 9 Mobile.
        XCTAssertEqual(target(open, 7, 2), "1#0", "below an open folder, the item goes first in it")
        XCTAssertEqual(target(open, 7, 3), "f#0")
        XCTAssertEqual(target(open, 7, 5), "f#2", "below an open folder's last child, the item goes last in that folder")
        XCTAssertEqual(target(open, 7, 7), "e#0", "below an open empty folder, the item goes into it")
        XCTAssertEqual(target(open, 5, 9), "0#2", "below a closed root, the item lands beside it")
        // Rows of `closed`: 0 top, 1 bar, 2 F, 3 B1, 4 E, 5 B2, 6 Other, 7 Mobile.
        XCTAssertEqual(target(closed, 5, 3), "1#1", "below a closed folder, the item goes right after it")
        XCTAssertEqual(target(closed, 2, 4), "1#1", "a later place in the same folder does not count the item itself")
        XCTAssertNil(target(closed, 3, 3), "dropped where it already is")
        XCTAssertNil(target(closed, 3, 4), "dropped right below itself")
        XCTAssertNil(target(open, 2, 3), "a folder does not go into itself")
        XCTAssertNil(target(open, 2, 5), "a folder does not go below its own contents")
        XCTAssertNil(target(open, 5, 0))
    }

    func testTreeStartsWithTheTopFolderOpen() throws {
        let tree = chromeTree(bar: [folderNode("f", "F"), leaf("b1", "B1", "b1")], nested: ["f": [leaf("f1", "F1", "f1")]])
        let snapshot = try SnapshotStore(url: database).accept(tree, for: chrome).current

        let rows = BookmarkTreeRow.rows(snapshot, expanded: BookmarkTreeRow.initiallyExpanded(snapshot))
        XCTAssertEqual(rows.map { "\($0.node.externalID)@\($0.depth)" }, ["0@0", "1@1", "2@1", "3@1"],
                       "the browser's folder lists its folders, whose contents stay hidden")
        XCTAssertEqual(rows.filter(\.expanded).map(\.node.externalID), ["0"])
    }

    @MainActor
    func testModelEditsSafariAndRebuildsTheContents() async throws {
        let input = try storagePlist()
        _ = try seedSafari(at: input)
        let model = try await readModel(input)
        XCTAssertNil(model.syncSummary?.safari[.added])
        await model.edit(.delete(id: "one"), in: .safari)
        await model.syncContentsSettled()
        XCTAssertNil(model.actionError)
        XCTAssertEqual(model.safari.observation?.current.nodes.contains { $0.externalID == "one" }, false)
        XCTAssertFalse(try SafariReader.read(input).nodes.contains { $0.externalID == "one" })
        XCTAssertEqual(model.syncSummary?.safari[.added], 1, "Chrome's copy of the deleted item is now added to Safari")
    }

    @MainActor
    func testModelReportsWhySafariCannotBeEdited() async throws {
        let running = try storagePlist()
        let runningBytes = try seedSafari(at: running)
        let runningModel = try await readModel(running, safariRunning: true)
        await runningModel.edit(.delete(id: "one"), in: .safari)
        XCTAssertEqual(try Data(contentsOf: running), runningBytes)
        XCTAssertNil(runningModel.actionError, "an edit made while Safari runs waits for Safari to quit instead of failing")
        XCTAssertEqual(runningModel.waitingSafariEdit?.edit, .delete(id: "one"))

        let changed = try storagePlist()
        _ = try seedSafari(at: changed)
        let changedModel = try await readModel(changed)
        let changedBytes = try seedSafari(a: Array(defaultChildren().prefix(2)), at: changed)
        await changedModel.edit(.delete(id: "one"), in: .safari)
        XCTAssertEqual(try Data(contentsOf: changed), changedBytes)
        XCTAssertEqual(changedModel.actionError, String(localized: "Safari changed since it was last read. It was read again, so try again."))
        XCTAssertEqual(changedModel.safari.observation?.current.nodes.map(\.externalID), try SafariReader.read(changed).nodes.map(\.externalID))

        let emptied = try storagePlist()
        _ = try seedSafari(extra: 30, at: emptied)
        let emptiedModel = try await readModel(emptied, chrome: chromeTree(extra: 30))
        let emptiedBytes = try seedSafari(at: emptied)
        await emptiedModel.edit(.delete(id: "one"), in: .safari)
        XCTAssertEqual(try Data(contentsOf: emptied), emptiedBytes)
        let review = try XCTUnwrap(emptiedModel.editBlocker(.safari), "a read waiting for confirmation blocks edits")
        XCTAssertNotNil(emptiedModel.pendingDrop(for: .safari))
        XCTAssertEqual(emptiedModel.actionError, review, "the person is not asked to try an edit that would be refused again")
        await emptiedModel.edit(.delete(id: "two"), in: .safari)
        XCTAssertEqual(try Data(contentsOf: emptied), emptiedBytes)

        let approved = try storagePlist()
        let approvedBytes = try seedSafari(at: approved)
        let approvedModel = try await readModel(approved, chrome: chromeTree(a: defaultChildren() + [leaf("chrome-only", "Chrome only", "chrome-only")]))
        XCTAssertNil(approvedModel.editBlocker(.safari))
        await approvedModel.approveSync()
        XCTAssertEqual(approvedModel.applyHistory.first?.status, "prepared")
        XCTAssertNotNil(approvedModel.editBlocker(.safari))
        await approvedModel.edit(.delete(id: "one"), in: .safari)
        XCTAssertEqual(try Data(contentsOf: approved), approvedBytes)

        let unreadable = try storagePlist()
        _ = try seedSafari(at: unreadable)
        let unreadableModel = try await readModel(unreadable)
        let broken = Data("not a property list".utf8)
        try broken.write(to: unreadable)
        await unreadableModel.refreshSafari()
        XCTAssertEqual(unreadableModel.safari.phase, .failed)
        XCTAssertNotNil(unreadableModel.editBlocker(.safari))
        await unreadableModel.edit(.delete(id: "one"), in: .safari)
        XCTAssertEqual(try Data(contentsOf: unreadable), broken)
    }

    @MainActor
    func testModelMovesADroppedRowOnlyInsideTheSyncRoots() async throws {
        let input = try storagePlist()
        _ = try seedSafari(at: input)
        let model = try await readModel(input)
        func rows() throws -> [BookmarkTreeRow] {
            let snapshot = try XCTUnwrap(model.safari.observation?.current)
            let open = Set(snapshot.nodes.filter { $0.parentID == nil || ["bar", "a"].contains($0.externalID) }.map(\.id))
            return BookmarkTreeRow.rows(snapshot, expanded: open)
        }
        func index(_ id: String, in rows: [BookmarkTreeRow]) throws -> Int { try XCTUnwrap(rows.firstIndex { $0.node.externalID == id }) }

        var shown = try rows()
        await model.move(shown, from: try index("one", in: shown), to: try index("three", in: shown) + 1, in: .safari)
        XCTAssertNil(model.actionError)
        XCTAssertEqual(childNodes(try SafariReader.read(input), of: "a").map(\.externalID), ["two", "three", "one"])

        shown = try rows()
        let before = try Data(contentsOf: input)
        await model.move(shown, from: try index("two", in: shown), to: try index("menu", in: shown) + 1, in: .safari)
        XCTAssertEqual(try Data(contentsOf: input), before)
        XCTAssertEqual(model.actionError, String(localized: "Bookmarks can be moved only within the folders that sync."))
    }

    @MainActor
    func testChromeEditDeletesABookmarkAtTheNextCheck() async throws {
        let input = try storagePlist()
        _ = try seedSafari(at: input)
        let model = try await readModel(input)
        await model.edit(.delete(id: "two"), in: .chrome)
        XCTAssertNotNil(model.chromeEdit)
        let commandResponse = try await receiveChrome(chromeTree(), in: model, type: .applyPoll)
        let command = try XCTUnwrap(commandResponse.command)
        XCTAssertEqual(command.phase, "delete")
        XCTAssertEqual(command.nodeID, "two")
        XCTAssertEqual(command.expectedTitle, "Two")
        XCTAssertEqual(command.expectedURL, "https://sync.example/two")
        XCTAssertEqual(command.expectedParentID, "a")
        XCTAssertEqual(command.expectedIndex, 1)
        XCTAssertEqual(command.index, 1)

        _ = try await receiveChrome(chromeTree(a: [leaf("one", "One", "one"), leaf("three", "Three", "three")]), in: model, type: .applyPoll,
                                    receipt: ApplyReceipt(operationID: command.operationID, phase: "delete", nodeID: "two", error: nil),
                                    attempt: ApplyAttempt(operationID: command.operationID, phase: "delete"))
        XCTAssertNil(model.chromeEdit)
        XCTAssertNil(model.actionError)
        XCTAssertEqual(try editEvents(model), [.edited(.chrome, .delete)])
    }

    @MainActor
    func testChromeEditDeletesAFolderOneItemAtATime() async throws {
        var menu = [folderNode("x", "X")]
        var nested = ["x": [leaf("x1", "X1", "x1"), leaf("x2", "X2", "x2"), folderNode("y", "Y")], "y": [leaf("y1", "Y1", "y1")]]
        let input = try storagePlist()
        _ = try seedSafari(at: input)
        let model = try await readModel(input, chrome: chromeTree(menu: menu, nested: nested))
        await model.edit(.delete(id: "x"), in: .chrome)

        var receipt: ApplyReceipt?, attempt: ApplyAttempt?
        var operations: [UUID] = []
        for (step, id) in ["x1", "x2", "y1", "y", "x"].enumerated() {
            let response = try await receiveChrome(chromeTree(menu: menu, nested: nested), in: model, type: .applyPoll, receipt: receipt, attempt: attempt)
            let command = try XCTUnwrap(response.command, "a command for \(id)")
            XCTAssertEqual(command.phase, "delete")
            XCTAssertEqual(command.nodeID, id)
            if step == 1 {
                // The extension sends its saved result again, without running anything new.
                let repeated = try await receiveChrome(chromeTree(menu: menu, nested: nested), in: model, type: .applyPoll,
                                                       receipt: receipt, attempt: attempt)
                XCTAssertEqual(repeated.command?.operationID, command.operationID)
                XCTAssertEqual(repeated.command?.nodeID, id)
            }
            operations.append(command.operationID)
            menu.removeAll { $0.externalID == id }
            nested = nested.mapValues { $0.filter { $0.externalID != id } }
            receipt = ApplyReceipt(operationID: command.operationID, phase: "delete", nodeID: id, error: nil)
            attempt = ApplyAttempt(operationID: command.operationID, phase: "delete")
        }
        XCTAssertEqual(Set(operations).count, 5)
        XCTAssertNotNil(model.chromeEdit, "the folder itself is not checked yet")
        _ = try await receiveChrome(chromeTree(menu: menu, nested: nested), in: model, type: .applyPoll, receipt: receipt, attempt: attempt)
        XCTAssertNil(model.chromeEdit)
        XCTAssertNil(model.actionError)
        XCTAssertEqual(try editEvents(model), [.edited(.chrome, .delete)])
    }

    func testChromeEditMovesAnItemWithThePositionAfterRemoval() throws {
        let snapshot = try SnapshotStore(url: database).accept(chromeTree(), for: chrome).current
        var reorder = try ChromeEdit(.move(id: "one", parentID: "a", position: 2), in: snapshot, installationID: installation)
        let within = try sentCommand(reorder.advance(snapshot.externalNodes, receipt: nil, attempt: nil))
        XCTAssertEqual(within.phase, "move")
        XCTAssertEqual(within.parentID, "a")
        XCTAssertEqual(within.index, 2)
        XCTAssertEqual(within.expectedIndex, 0)
        let reordered = chromeTree(a: [leaf("two", "Two", "two"), leaf("three", "Three", "three"), leaf("one", "One", "one")])
        XCTAssertTrue(isFinished(reorder.advance(reordered.nodes, receipt: nil, attempt: nil)))

        var move = try ChromeEdit(.move(id: "one", parentID: "b", position: 0), in: snapshot, installationID: installation)
        let across = try sentCommand(move.advance(snapshot.externalNodes, receipt: nil, attempt: nil))
        XCTAssertEqual(across.parentID, "b")
        XCTAssertEqual(across.expectedParentID, "a")
        let moved = chromeTree(a: [leaf("two", "Two", "two"), leaf("three", "Three", "three")], b: [leaf("one", "One", "one")])
        XCTAssertTrue(isFinished(move.advance(moved.nodes, receipt: nil, attempt: nil)))
    }

    func testChromeEditCreatesAFolderThenNamesIt() throws {
        let snapshot = try SnapshotStore(url: database).accept(chromeTree(), for: chrome).current
        var edit = try ChromeEdit(.createFolder(parentID: "a", title: "  New  "), in: snapshot, installationID: installation)
        let create = try sentCommand(edit.advance(snapshot.externalNodes, receipt: nil, attempt: nil))
        XCTAssertEqual(create.phase, "create")
        XCTAssertEqual(create.parentID, "a")
        XCTAssertEqual(create.index, 3)
        XCTAssertNil(create.nodeID)
        XCTAssertNil(create.url)
        XCTAssertEqual(create.title, "BookmarkBridge pending \(create.operationID.uuidString)")

        let staged = chromeTree(a: defaultChildren() + [folderNode("new", create.title)])
        let finalize = try sentCommand(edit.advance(staged.nodes, receipt: nil, attempt: nil))
        XCTAssertEqual(finalize.phase, "finalize")
        XCTAssertEqual(finalize.operationID, create.operationID)
        XCTAssertEqual(finalize.nodeID, "new")
        XCTAssertEqual(finalize.title, "New")
        XCTAssertEqual(finalize.expectedTitle, create.title)
        XCTAssertTrue(isFinished(edit.advance(chromeTree(a: defaultChildren() + [folderNode("new", "New")]).nodes, receipt: nil, attempt: nil)))
    }

    func testChromeEditStopsWhenChromeChangedBeforeSending() throws {
        let snapshot = try SnapshotStore(url: database).accept(chromeTree(), for: chrome).current
        var edit = try ChromeEdit(.delete(id: "two"), in: snapshot, installationID: installation)
        XCTAssertFalse(edit.sentCommand)
        let changed = chromeTree(a: Array(defaultChildren().prefix(2)))
        guard case .failed(let reason, let sent) = edit.advance(changed.nodes, receipt: nil, attempt: nil) else {
            return XCTFail("the edit went on against a changed Chrome")
        }
        XCTAssertEqual(reason, .chromeChanged)
        XCTAssertFalse(sent)
    }

    @MainActor
    func testChromeEditRejectedByTheExtensionIsNotRetried() async throws {
        let input = try storagePlist()
        _ = try seedSafari(at: input)
        let model = try await readModel(input)
        await model.edit(.delete(id: "two"), in: .chrome)
        let commandResponse = try await receiveChrome(chromeTree(), in: model, type: .applyPoll)
        let command = try XCTUnwrap(commandResponse.command)
        let secret = "Private Title https://private.example/"
        let rejected = try await receiveChrome(chromeTree(), in: model, type: .applyPoll,
                                               receipt: ApplyReceipt(operationID: command.operationID, phase: "delete", nodeID: nil, error: secret),
                                               attempt: ApplyAttempt(operationID: command.operationID, phase: "delete"))
        XCTAssertNil(rejected.command)
        XCTAssertNil(model.chromeEdit)
        XCTAssertEqual(model.actionError, String(localized: "Could not confirm the change in Chrome. Check the bookmarks in Chrome."))
        XCTAssertTrue(try XCTUnwrap(model.syncEvents).entries().contains { $0.event == .error(.edit, .chromeRejected) })
        let logged = try await SnapshotStore(url: input.deletingLastPathComponent().appendingPathComponent("observations.sqlite")).database.read { db in
            try Data.fetchAll(db, sql: "SELECT event FROM sync_events").map { String(decoding: $0, as: UTF8.self) }.joined()
        }
        XCTAssertFalse(logged.contains("Private Title"))
        XCTAssertFalse(logged.contains("private.example"))
        let next = try await receiveChrome(chromeTree(), in: model, type: .applyPoll)
        XCTAssertNil(next.command)
    }

    func testUnansweredChromeEditIsSentAgain() throws {
        let snapshot = try SnapshotStore(url: database).accept(chromeTree(), for: chrome).current
        var edit = try ChromeEdit(.delete(id: "two"), in: snapshot, installationID: installation)
        let first = try sentCommand(edit.advance(snapshot.externalNodes, receipt: nil, attempt: nil))
        let again = try sentCommand(edit.advance(snapshot.externalNodes, receipt: nil, attempt: nil))
        XCTAssertEqual(again.operationID, first.operationID)
        XCTAssertEqual(again.phase, "delete")
        XCTAssertEqual(again.nodeID, "two")
    }

    @MainActor
    func testUncertainChromeFolderCreationIsNotSentAgain() async throws {
        let input = try storagePlist()
        _ = try seedSafari(at: input)
        let model = try await readModel(input)
        await model.edit(.createFolder(parentID: "a", title: "New"), in: .chrome)
        let createResponse = try await receiveChrome(chromeTree(), in: model, type: .applyPoll)
        let create = try XCTUnwrap(createResponse.command)
        XCTAssertEqual(create.phase, "create")
        let unanswered = try await receiveChrome(chromeTree(), in: model, type: .applyPoll,
                                                 attempt: ApplyAttempt(operationID: create.operationID, phase: "create"))
        XCTAssertNil(unanswered.command)
        XCTAssertNil(model.chromeEdit)
        XCTAssertTrue(try XCTUnwrap(model.syncEvents).entries().contains { $0.event == .error(.edit, .uncertainCreate) })
        let afterwards = try await receiveChrome(chromeTree(), in: model, type: .applyPoll)
        XCTAssertNil(afterwards.command)
    }

    @MainActor
    func testChromeEditOfTheOnlyBookmarkIsAccepted() async throws {
        let unsynced: Set<String> = ["3", "outside"]
        let only = chromeTree(nodes: chromeTree(bar: [leaf("only", "Only", "only")]).nodes.filter { !unsynced.contains($0.externalID) })
        let input = try storagePlist()
        _ = try seedSafari(at: input)
        let model = try await readModel(input, chrome: only)
        await model.edit(.delete(id: "only"), in: .chrome)
        let commandResponse = try await receiveChrome(only, in: model, type: .applyPoll)
        let command = try XCTUnwrap(commandResponse.command)
        let empty = chromeTree(nodes: only.nodes.filter { $0.externalID != "only" })
        let response = try await receiveChrome(empty, in: model, type: .applyPoll,
                                               receipt: ApplyReceipt(operationID: command.operationID, phase: "delete", nodeID: "only", error: nil),
                                               attempt: ApplyAttempt(operationID: command.operationID, phase: "delete"))
        XCTAssertTrue(response.accepted)
        XCTAssertEqual(model.chrome.phase, .fresh)
        XCTAssertEqual(model.chrome.observation?.current.nodes.contains { $0.url != nil }, false)
        XCTAssertNil(model.chromeEdit)
        XCTAssertEqual(try editEvents(model), [.edited(.chrome, .delete)])
    }

    @MainActor
    func testModelWaitsForTheChromeEditBeforeSyncing() async throws {
        let input = try storagePlist()
        _ = try seedSafari(at: input)
        let model = try await readModel(input)
        await model.approveSync()
        let firstSync = try await receiveChrome(chromeTree(), in: model, type: .applyPoll)
        XCTAssertEqual(firstSync.syncPhase, .synced)
        await model.syncContentsSettled()
        // Safari drops Three and gains an item, so once Chrome drops Three too, only the new item is left to sync.
        _ = try seedSafari(a: Array(defaultChildren().prefix(2)) + [leaf("safari-only", "Safari only", "safari-only")], at: input)
        await model.refreshSafari()
        await model.syncContentsSettled()

        await model.edit(.delete(id: "three"), in: .chrome)
        XCTAssertNotNil(model.chromeEdit)
        await model.syncContentsSettled()
        XCTAssertNil(model.applyPlan)
        XCTAssertFalse(model.canApproveSync)
        XCTAssertEqual(model.editBlocker(.chrome), String(localized: "Writing the change to Chrome…"))
        XCTAssertEqual(model.editBlocker(.safari), String(localized: "Wait until the change is written to Chrome."))
        let editing = try await receiveChrome(chromeTree(), in: model, type: .applyPoll)
        XCTAssertEqual(editing.command?.phase, "delete")
        XCTAssertEqual(editing.command?.nodeID, "three")
        XCTAssertEqual(editing.syncPhase, .applying)
        await model.syncContentsSettled()
        XCTAssertNil(model.applyPlan)

        let command = try XCTUnwrap(editing.command)
        let synced = try await receiveChrome(chromeTree(a: Array(defaultChildren().prefix(2))), in: model, type: .applyPoll,
                                             receipt: ApplyReceipt(operationID: command.operationID, phase: "delete", nodeID: "three", error: nil),
                                             attempt: ApplyAttempt(operationID: command.operationID, phase: "delete"))
        XCTAssertNil(model.chromeEdit)
        XCTAssertEqual(synced.command?.phase, "create")
        XCTAssertEqual(synced.command?.parentID, "a")

        let pausedInput = try storagePlist()
        _ = try seedSafari(at: pausedInput)
        let paused = try await readModel(pausedInput)
        await paused.setPaused(true)
        _ = try await receiveChrome(chromeTree(), in: paused, type: .snapshot)
        await paused.edit(.delete(id: "two"), in: .chrome)
        let pausedEdit = try await receiveChrome(chromeTree(), in: paused, type: .applyPoll)
        XCTAssertEqual(pausedEdit.command?.phase, "delete")
        XCTAssertEqual(pausedEdit.command?.nodeID, "two")
    }

    @MainActor
    func testChromeEditEndsWhenChromeGoesSilentOrReconnects() async throws {
        let notSent = String(localized: "Chrome was not changed, because Chrome changed or the extension did not report. Try again.")
        let sent = String(localized: "Could not confirm the change in Chrome. Check the bookmarks in Chrome.")

        let silent = try await chromeEditingModel()
        let sending = try await receiveChrome(chromeTree(), in: silent, type: .applyPoll)
        XCTAssertNotNil(sending.command)
        let lastAdvanced = Date()
        // A read alone, without the edit's result, arrives a moment later and must not keep the edit waiting.
        try await Task.sleep(for: .milliseconds(1200))
        _ = try await receiveChrome(chromeTree(), in: silent, type: .snapshot)
        silent.expireChrome(now: lastAdvanced.addingTimeInterval(200))
        XCTAssertNotNil(silent.chromeEdit, "the edit waits five minutes")
        silent.expireChrome(now: lastAdvanced.addingTimeInterval(300.6))
        XCTAssertNil(silent.chromeEdit)
        XCTAssertEqual(silent.actionError, sent)
        XCTAssertTrue(try XCTUnwrap(silent.syncEvents).entries().contains { $0.event == .error(.edit, .waitingForChrome) })

        let woken = try await chromeEditingModel()
        await woken.wake()
        XCTAssertEqual(woken.chrome.phase, .saved)
        woken.expireChrome(now: Date().addingTimeInterval(301))
        XCTAssertNil(woken.chromeEdit)
        XCTAssertEqual(woken.actionError, notSent)

        let paused = try await chromeEditingModel()
        await paused.setPaused(true)
        paused.expireChrome(now: Date().addingTimeInterval(301))
        XCTAssertNil(paused.chromeEdit)
        XCTAssertEqual(paused.actionError, notSent)

        let reconnected = try await chromeEditingModel()
        try await reconnected.pair(installationID: UUID(), through: fakeChrome)
        XCTAssertNil(reconnected.chromeEdit)
        XCTAssertTrue(try XCTUnwrap(reconnected.syncEvents).entries().contains { $0.event == .error(.edit, .superseded) })
    }

    @MainActor
    func testCounterpartComesFromTheSyncContents() async throws {
        let input = try storagePlist()
        _ = try seedSafari(a: defaultChildren() + [leaf("one-copy", "One", "one")], menu: [leaf("safari-only", "Safari only", "safari-only")], at: input)
        let model = try await readModel(input)
        func node(_ id: String, in browser: BrowserSource) throws -> BookmarkNode {
            try XCTUnwrap((browser == .safari ? model.safari : model.chrome).observation?.current.nodes.first { $0.externalID == id })
        }
        XCTAssertEqual(model.counterpart(of: try node("two", in: .safari), in: .safari)?.externalID, "two")
        XCTAssertEqual(model.counterpart(of: try node("two", in: .chrome), in: .chrome)?.externalID, "two")
        XCTAssertEqual(model.counterpart(of: try node("a", in: .safari), in: .safari)?.externalID, "a")
        XCTAssertNil(model.counterpart(of: try node("safari-only", in: .safari), in: .safari), "only Safari has it")
        XCTAssertNil(model.counterpart(of: try node("one", in: .safari), in: .safari), "Safari has two copies to pair with Chrome's one")
        XCTAssertNil(model.counterpart(of: try node("one", in: .chrome), in: .chrome))
        XCTAssertNil(model.counterpart(of: try node("bar", in: .safari), in: .safari), "a root is not an item to delete")
        await model.setPaused(true)
        XCTAssertNil(model.applyPlan)
        XCTAssertNil(model.counterpart(of: try node("two", in: .safari), in: .safari), "no sync contents, no pairs")
    }

    @MainActor
    func testDontSyncTreatsStarsInStoredURLsLiterally() async throws {
        let input = try storagePlist()
        let url = "https://sync.example/?q=*"
        _ = try seedSafari(b: [withURL(url, id: "star", title: "Star"),
                              withURL("https://sync.example/?q=hello", id: "other", title: "Other")], at: input)
        let model = try await readModel(input, chrome: chromeTree())
        let rule = try XCTUnwrap(model.exclusionRule(for: readNode("star", in: .safari, of: model), in: .safari))
        let added = await model.editIgnoreRule(rule, adding: true)
        XCTAssertTrue(added)
        XCTAssertEqual(Set(model.excludingRules(in: .safari).keys), ["star"])
        let pattern = try SyncIgnoreRule(pattern: url)
        let addedPattern = await model.editIgnoreRule(pattern, adding: true)
        XCTAssertTrue(addedPattern)
        XCTAssertEqual(Set(model.excludingRules(in: .safari).keys), ["star", "other"])
    }

    @MainActor
    func testDontSyncOffersAFolderRuleForFoldersAndAURLRuleForBookmarks() async throws {
        let input = try storagePlist()
        _ = try seedSafari(at: input)
        let model = try await readModel(input, chrome: chromeTree(menu: [folderNode("x", "X")], nested: ["x": [folderNode("y", "Y")]]))
        func rule(_ id: String, in browser: BrowserSource) throws -> SyncIgnoreRule? {
            model.exclusionRule(for: try readNode(id, in: browser, of: model), in: browser)
        }
        XCTAssertEqual(try rule("a", in: .safari), .folder(.bar, ["A"]))
        XCTAssertEqual(try rule("y", in: .chrome), .folder(.menu, ["X", "Y"]))
        XCTAssertEqual(try rule("bar", in: .safari), .folder(.bar, []))
        XCTAssertEqual(try rule("2", in: .chrome), .folder(.menu, []))
        XCTAssertEqual(try rule("one", in: .safari), .url("https://sync.example/one"))
        XCTAssertEqual(try rule("two", in: .chrome), .url("https://sync.example/two"))
        for id in ["root", "outside"] { XCTAssertNil(try rule(id, in: .safari), id) }
        for id in ["0", "3", "outside"] { XCTAssertNil(try rule(id, in: .chrome), id) }
    }

    @MainActor
    func testExcludedItemsCarryTheRulesThatLeaveThemOut() async throws {
        let input = try storagePlist()
        let inB = [leaf("b-one", "One in B", "one"), leaf("b-other", "Other", "other")]
        _ = try seedSafari(b: inB, at: input)
        let model = try await readModel(input, chrome: chromeTree(b: inB))
        let folder = try XCTUnwrap(model.exclusionRule(for: try readNode("b", in: .safari, of: model), in: .safari))
        let url = try XCTUnwrap(model.exclusionRule(for: try readNode("one", in: .safari, of: model), in: .safari))
        for rule in [folder, url] {
            let added = await model.editIgnoreRule(rule, adding: true)
            XCTAssertTrue(added)
        }
        let top = { ItemExclusion(rule: $0, direct: true) }, inside = { ItemExclusion(rule: $0, direct: false) }
        let expected: [String: [ItemExclusion]] = ["b": [top(folder)], "b-other": [inside(folder)], "b-one": [inside(folder), top(url)], "one": [top(url)]]
        XCTAssertEqual(model.excludingRules(in: .safari), expected)
        XCTAssertEqual(model.excludingRules(in: .chrome), expected, "Chrome's B and its copies carry the same rules")

        let rootPair = try XCTUnwrap(model.exclusionRule(for: try readNode("bar", in: .safari, of: model), in: .safari))
        let added = await model.editIgnoreRule(rootPair, adding: true)
        XCTAssertTrue(added)
        let safariRules = model.excludingRules(in: .safari), chromeRules = model.excludingRules(in: .chrome)
        XCTAssertEqual(safariRules["bar"], [top(rootPair)])
        XCTAssertEqual(chromeRules["1"], [top(rootPair)])
        XCTAssertEqual(safariRules["b"], [top(folder), inside(rootPair)])
        for id in ["menu", "root", "outside"] { XCTAssertNil(safariRules[id], id) }
        for id in ["2", "0", "3", "outside"] { XCTAssertNil(chromeRules[id], id) }
    }

    @MainActor
    func testExclusionFromTheBookmarksPageRebuildsTheContentsAndNeedsApprovalAfterTheFirstSync() async throws {
        let input = try storagePlist()
        _ = try seedSafari(at: input)
        let model = try await readModel(input)
        let folder = try XCTUnwrap(model.exclusionRule(for: try readNode("a", in: .safari, of: model), in: .safari))
        let folderAdded = await model.editIgnoreRule(folder, adding: true)
        XCTAssertTrue(folderAdded)
        await model.syncContentsSettled()
        XCTAssertEqual(model.applyPlan?.scope.ignore?.rules, [folder])
        XCTAssertEqual(model.applyPlan?.sync?.preview?.excluded.contains { $0.node.externalID == "a" }, true)
        XCTAssertTrue(model.attention.contains(.firstSync))
        XCTAssertFalse(model.attention.contains(.reviewChanges))
        let folderRemoved = await model.editIgnoreRule(folder, adding: false)
        XCTAssertTrue(folderRemoved)
        XCTAssertNil(model.excludingRules(in: .safari)["a"])
        XCTAssertEqual(model.scope?.ignore?.rules, [])

        await model.syncContentsSettled()
        await model.approveSync()
        let firstSync = try await receiveChrome(chromeTree(), in: model, type: .applyPoll)
        XCTAssertEqual(firstSync.syncPhase, .synced)
        await model.syncContentsSettled()
        XCTAssertFalse(model.attention.contains(.reviewChanges))

        let url = try XCTUnwrap(model.exclusionRule(for: try readNode("two", in: .chrome, of: model), in: .chrome))
        let urlAdded = await model.editIgnoreRule(url, adding: true)
        XCTAssertTrue(urlAdded)
        await model.syncContentsSettled()
        XCTAssertEqual(model.applyPlan?.scope.ignore?.rules, [url])
        XCTAssertTrue(model.attention.contains(.reviewChanges), "a changed exclusion needs approval after the first sync")
        XCTAssertFalse(model.attention.contains(.firstSync))
        let urlRemoved = await model.editIgnoreRule(url, adding: false)
        XCTAssertTrue(urlRemoved)
        XCTAssertNil(model.excludingRules(in: .chrome)["two"])
        XCTAssertEqual(model.scope?.ignore?.rules, [])
    }

    @MainActor
    func testHeldChangesHideCountsButKeepPausedContentsAvailable() async throws {
        let input = try storagePlist()
        let privateLeaf = leaf("private", "Private", "private")
        _ = try seedSafari(b: [privateLeaf], at: input)
        let original = chromeTree(b: [privateLeaf])
        let model = try await readModel(input, chrome: original)
        let first = try XCTUnwrap(model.syncReviewSummary)
        XCTAssertTrue(first.hasChangeCounts)
        XCTAssertTrue(first.safari.isEmpty && first.chrome.isEmpty)
        await model.approveSync()
        _ = try await receiveChrome(original, in: model, type: .applyPoll)
        await model.syncContentsSettled()

        _ = await model.editIgnoreRule(try .init(pattern: "https://sync.example/private"), adding: true)
        let removed = chromeTree(nodes: chromeTree().nodes.filter { $0.externalID != "b" })
        _ = try await receiveChrome(removed, in: model, type: .snapshot)
        await model.syncContentsSettled()
        XCTAssertTrue(model.attention.contains(.heldChanges))
        XCTAssertEqual(model.syncSummary?.hasChangeCounts, false)
        XCTAssertNil(model.syncReviewSummary)
        XCTAssertFalse(model.canApproveSync)

        await model.setPaused(true)
        await model.checkContentsWhilePaused()
        _ = try await receiveChrome(removed, in: model, type: .snapshot)
        await model.syncContentsSettled()
        let paused = try XCTUnwrap(model.syncReviewSummary)
        XCTAssertGreaterThan(paused.held, 0)
        XCTAssertFalse(paused.hasChangeCounts)
        XCTAssertTrue(model.canOpenSheet(.contents))
        XCTAssertNotNil(model.recoveryIDChanges)
    }

    @MainActor
    func testHeldChangesKeepResolvedConflictChoicesAvailable() async throws {
        let input = try storagePlist()
        _ = try seedSafari(at: input)
        let model = try await readModel(input)
        await model.approveSync()
        _ = try await receiveChrome(chromeTree(), in: model, type: .applyPoll)
        await model.syncContentsSettled()

        var children = defaultChildren()
        children[0] = withTitle(children[0], "Safari title")
        _ = try seedSafari(a: children, at: input)
        await model.refreshSafari()
        children[0] = withTitle(children[0], "Chrome title")
        children[1] = withTitle(children[1], "BookmarkBridge pending creation")
        _ = try await receiveChrome(chromeTree(a: children), in: model, type: .snapshot)
        await model.syncContentsSettled()
        let conflict = try XCTUnwrap(model.applyPlan?.sync?.preview?.conflicts.first)
        XCTAssertNil(model.syncReviewSummary)
        model.chooseConflict(conflict.id, browser: .chrome)
        await model.syncContentsSettled()
        let summary = try XCTUnwrap(model.syncReviewSummary)
        XCTAssertFalse(summary.hasChangeCounts)
        XCTAssertTrue(model.canOpenSheet(.choices))
        XCTAssertFalse(model.canApproveSync)
    }

    @MainActor
    func testExclusionMarksFollowTheSavedRulesWithoutSyncContents() async throws {
        let input = try storagePlist()
        _ = try seedSafari(at: input)
        let suite = "BookmarkBridgeTests-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = PreviewModel(directory: input.deletingLastPathComponent(), defaults: defaults, safariURL: input,
                                 chrome: fakeChrome, isSafariRunning: { _ in false })
        await model.refreshSafari()
        XCTAssertFalse(model.canEditIgnoreRules, "the rules belong to the scope saved once Chrome is connected")
        XCTAssertEqual(model.excludingRules(in: .safari), [:])

        _ = try await receiveChrome(chromeTree(), in: model, type: .snapshot)
        await model.syncContentsSettled()
        XCTAssertTrue(model.canEditIgnoreRules)
        let rule = try XCTUnwrap(model.exclusionRule(for: try readNode("a", in: .safari, of: model), in: .safari))
        let added = await model.editIgnoreRule(rule, adding: true)
        XCTAssertTrue(added)
        await model.syncContentsSettled()
        let safariBefore = model.excludingRules(in: .safari), chromeBefore = model.excludingRules(in: .chrome)
        XCTAssertEqual(safariBefore["a"], [ItemExclusion(rule: rule, direct: true)])
        XCTAssertEqual(chromeBefore["one"], [ItemExclusion(rule: rule, direct: false)])

        await model.setPaused(true)
        XCTAssertNil(model.applyPlan)
        XCTAssertEqual(model.excludingRules(in: .safari), safariBefore)
        XCTAssertEqual(model.excludingRules(in: .chrome), chromeBefore)
        XCTAssertTrue(model.canEditIgnoreRules)

        _ = try await model.pair(installationID: UUID(), through: fakeChrome)
        XCTAssertFalse(model.canEditIgnoreRules, "the saved scope belongs to the previous connection until this one's first sync")
        let addedToThePreviousScope = await model.editIgnoreRule(.folder(.menu, []), adding: true)
        XCTAssertFalse(addedToThePreviousScope)
        XCTAssertEqual(model.scope?.ignore?.rules, [rule])
    }

    @MainActor
    func testSyncScopeCountsSyncedItemsPerRootPairAndExcludedItemsPerRule() async throws {
        let input = try storagePlist()
        let oneInB = leaf("b-one", "One in B", "one")
        _ = try seedSafari(b: [oneInB, leaf("b-safari", "Safari in B", "b-safari")],
                           menu: [leaf("m", "Menu", "m"), leaf("m-safari", "Safari menu", "m-safari")], at: input)
        let model = try await readModel(input, chrome: chromeTree(b: [oneInB], menu: [leaf("m", "Menu", "m"), leaf("m-chrome", "Chrome menu", "m-chrome")]))
        // Favorites: A with One, Two, Three, and B with One in B and Safari in B. The menu: Menu in both, one item in each browser only.
        XCTAssertEqual(model.syncScopeCounts, SyncScopeCounts(synced: [.bar: 7, .menu: 3], excluded: 0, unmatched: 0, byRule: [:]))

        let folder = SyncIgnoreRule.folder(.bar, ["B"]), url = SyncIgnoreRule.url("https://sync.example/one")
        for rule in [folder, url] {
            let added = await model.editIgnoreRule(rule, adding: true)
            XCTAssertTrue(added)
            await model.syncContentsSettled()
        }
        let counts = try XCTUnwrap(model.syncScopeCounts)
        XCTAssertEqual(counts.synced, [.bar: 3, .menu: 3], "A, Two, and Three still sync")
        XCTAssertEqual(counts.syncedTotal, 6)
        XCTAssertEqual(counts.excluded, 4, "One in B matches both rules and counts once")
        XCTAssertEqual(counts.byRule, [folder: 3, url: 2], "One in B counts under each rule")
    }

    @MainActor
    func testSyncScopeCountsLeaveOutTheRootPairAndUnmatchedItems() async throws {
        let input = try storagePlist()
        _ = try seedSafari(menu: [leaf("m", "Menu", "m"), leaf("dup-1", "Dup", "dup"), leaf("dup-2", "Dup", "dup")], at: input)
        let model = try await readModel(input, chrome: chromeTree(menu: [leaf("m", "Menu", "m"), leaf("dup", "Dup", "dup")]))
        XCTAssertEqual(model.syncScopeCounts?.unmatched, 3)
        XCTAssertEqual(model.syncScopeCounts?.excluded, 0)
        XCTAssertEqual(model.syncScopeCounts?.synced[.menu], 1, "only Menu syncs; the three copies of Dup can’t be matched")

        let rootPair = SyncIgnoreRule.folder(.bar, [])
        let added = await model.editIgnoreRule(rootPair, adding: true)
        XCTAssertTrue(added)
        await model.syncContentsSettled()
        // Favorites holds A with One, Two, and Three, and an empty B.
        XCTAssertEqual(model.syncScopeCounts, SyncScopeCounts(synced: [.bar: 0, .menu: 1], excluded: 5, unmatched: 3, byRule: [rootPair: 5]))
    }

    @MainActor
    func testSyncScopeCountsAreAbsentWithoutCurrentContents() async throws {
        let input = try storagePlist()
        _ = try seedSafari(at: input)
        let suite = "BookmarkBridgeTests-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = PreviewModel(directory: input.deletingLastPathComponent(), defaults: defaults, safariURL: input,
                                 chrome: fakeChrome, isSafariRunning: { _ in false })
        await model.refreshSafari()
        XCTAssertNil(model.syncScopeCounts, "Chrome is not connected")

        _ = try await receiveChrome(chromeTree(), in: model, type: .snapshot)
        await model.syncContentsSettled()
        let ready = SyncScopeCounts(synced: [.bar: 5, .menu: 0], excluded: 0, unmatched: 0, byRule: [:])
        XCTAssertEqual(model.syncScopeCounts, ready)

        await model.setPaused(true)
        XCTAssertNil(model.syncScopeCounts, "paused without checking the current contents")
        await model.checkContentsWhilePaused()
        _ = try await receiveChrome(chromeTree(), in: model, type: .snapshot)
        await model.syncContentsSettled()
        XCTAssertEqual(model.syncScopeCounts, ready)
        await model.setPaused(false)
        _ = try await receiveChrome(chromeTree(), in: model, type: .snapshot)
        await model.syncContentsSettled()
        XCTAssertEqual(model.syncScopeCounts, ready)

        await model.approveSync()
        XCTAssertEqual(model.applyHistory.first?.status, "prepared")
        XCTAssertNil(model.syncScopeCounts, "waiting for the approved sync")
        let firstSync = try await receiveChrome(chromeTree(), in: model, type: .applyPoll)
        XCTAssertEqual(firstSync.syncPhase, .synced)
        await model.syncContentsSettled()
        XCTAssertEqual(model.syncScopeCounts, ready)
    }

    @MainActor
    func testDontSyncIsUnavailableInsideItemsThatCantBeMatched() async throws {
        let input = try storagePlist()
        _ = try seedSafari(a: defaultChildren() + [leaf("one-copy", "One", "one")],
                           menu: [folderNode("dup-1", "Dup"), folderNode("dup-2", "Dup")],
                           nested: ["dup-1": [leaf("dup-1-child", "Inside", "inside")]], at: input)
        let model = try await readModel(input, chrome: chromeTree(menu: [folderNode("dup", "Dup")],
                                                                  nested: ["dup": [leaf("dup-child", "Inside", "inside")]]))
        func reason(_ id: String, in browser: BrowserSource) throws -> String? {
            model.exclusionBlocker(for: try readNode(id, in: browser, of: model), in: browser)
        }
        let unmatched = String(localized: "Items that can’t be matched, and the items inside them, can’t be left out of sync.")
        for id in ["one", "one-copy", "dup-1", "dup-2", "dup-1-child"] { XCTAssertEqual(try reason(id, in: .safari), unmatched, id) }
        for id in ["one", "dup", "dup-child"] { XCTAssertEqual(try reason(id, in: .chrome), unmatched, id) }
        for id in ["two", "a", "bar", "menu"] { XCTAssertNil(try reason(id, in: .safari), id) }
        for id in ["two", "a", "1", "2"] { XCTAssertNil(try reason(id, in: .chrome), id) }

        await model.setPaused(true)
        XCTAssertNil(model.applyPlan)
        for id in ["one", "dup-1-child", "two"] { XCTAssertNil(try reason(id, in: .safari), id) }
        for id in ["one", "dup-child"] { XCTAssertNil(try reason(id, in: .chrome), id) }
    }

    @MainActor
    private func readNode(_ id: String, in browser: BrowserSource, of model: PreviewModel) throws -> BookmarkNode {
        try XCTUnwrap((browser == .safari ? model.safari : model.chrome).observation?.current.nodes.first { $0.externalID == id }, id)
    }

    @MainActor
    func testDeletionReviewDistinguishesTheTwoVersions() async throws {
        let input = try storagePlist()
        _ = try seedSafari(at: input)
        let model = try await readModel(input, chrome: chromeTree(a: [leaf("one", "One", "different"),
                                                                      leaf("two", "Renamed", "two"), leaf("three", "Three", "three")]))
        let deletion = try deletionFromBoth("one", in: model)
        XCTAssertTrue(deletion.versionsDiffer)
        XCTAssertEqual(deletion.targets.map(\.path), ["BookmarksBar / A / One", "Bookmarks Bar / A / One"])
        XCTAssertEqual(deletion.targets.map(\.node.url), ["https://sync.example/one", "https://sync.example/different"])
        XCTAssertTrue(try deletionFromBoth("two", in: model).versionsDiffer)
        XCTAssertFalse(try deletionFromBoth("three", in: model).versionsDiffer)
    }

    @MainActor
    func testDeletionReviewRejectsChangedFolderContents() async throws {
        let input = try storagePlist()
        let original = try seedSafari(at: input)
        let model = try await readModel(input)
        let deletion = try deletionFromBoth("a", in: model)
        _ = try await receiveChrome(chromeTree(a: defaultChildren() + [leaf("added", "Added", "added")]), in: model, type: .snapshot)
        await model.syncContentsSettled()
        await model.delete(deletion)
        XCTAssertNotNil(model.actionError)
        XCTAssertNil(model.chromeEdit)
        XCTAssertEqual(try Data(contentsOf: input), original)
    }

    @MainActor
    func testDeletingFromBothBeforeTheFirstSyncLeavesTheItemOut() async throws {
        let input = try storagePlist()
        _ = try seedSafari(at: input)
        let model = try await readModel(input)
        let deletion = try deletionFromBoth("two", in: model)
        await model.refreshSafari()
        await model.syncContentsSettled()
        await model.delete(deletion)
        XCTAssertFalse(try SafariReader.read(input).nodes.contains { $0.externalID == "two" })
        XCTAssertNotNil(model.chromeEdit)

        let response = try await finishChromeDeletion(of: "two", in: model)
        XCTAssertNil(model.chromeEdit)
        XCTAssertNil(response.command)
        await model.syncContentsSettled()
        let batch = try XCTUnwrap(model.applyPlan?.sync)
        XCTAssertTrue(batch.initial)
        XCTAssertTrue(batch.safariEdits.isEmpty, "Chrome's copy does not come back to Safari")
        XCTAssertTrue(batch.chromeEdits.isEmpty)
        XCTAssertEqual(try editEvents(model), [.edited(.chrome, .delete), .edited(.safari, .delete)])
    }

    @MainActor
    func testDeletingFromBothAfterTheFirstSyncNeedsNoApproval() async throws {
        let input = try storagePlist()
        _ = try seedSafari(at: input)
        let model = try await readModel(input)
        await model.approveSync()
        let firstSync = try await receiveChrome(chromeTree(), in: model, type: .applyPoll)
        XCTAssertEqual(firstSync.syncPhase, .synced)
        await model.syncContentsSettled()

        try await deleteFromBoth("two", in: model)
        let response = try await finishChromeDeletion(of: "two", in: model)
        XCTAssertEqual(response.syncPhase, .upToDate)
        await model.syncContentsSettled()
        XCTAssertFalse(model.attention.contains { if case .deletions = $0 { true } else { false } })
        let scope = try XCTUnwrap(model.scope)
        let store = try SnapshotStore(url: input.deletingLastPathComponent().appendingPathComponent("observations.sqlite"))
        let baseline = try XCTUnwrap(store.syncBaseline(for: scope))
        XCTAssertFalse(baseline.contains { $0.safariID == "two" || $0.chromeID == "two" })
        XCTAssertTrue(baseline.contains { $0.safariID == "three" })
    }

    @MainActor
    func testDeletingFromBothChangesNothingWhenSafariFails() async throws {
        let input = try storagePlist()
        let original = try seedSafari(at: input)
        let model = try await readModel(input, safariRunning: true)
        try await deleteFromBoth("two", in: model)
        XCTAssertEqual(try Data(contentsOf: input), original)
        XCTAssertNil(model.chromeEdit)
        XCTAssertNil(model.waitingSafariEdit, "a deletion from both browsers does not wait for Safari to quit")
        XCTAssertEqual(model.actionError, String(localized: "Quit Safari, then try again."))
    }

    @MainActor
    func testDeletingFromBothReportsWhatToDoWhenChromeFails() async throws {
        let input = try storagePlist()
        _ = try seedSafari(at: input)
        let model = try await readModel(input)
        try await deleteFromBoth("two", in: model)
        let sent = try await receiveChrome(chromeTree(), in: model, type: .applyPoll)
        let command = try XCTUnwrap(sent.command)
        _ = try await receiveChrome(chromeTree(), in: model, type: .applyPoll,
                                    receipt: ApplyReceipt(operationID: command.operationID, phase: "delete", nodeID: nil, error: "Refused"),
                                    attempt: ApplyAttempt(operationID: command.operationID, phase: "delete"))
        XCTAssertNil(model.chromeEdit)
        let title = "Two"
        XCTAssertEqual(model.actionError,
                       String(localized: "“\(title)” was deleted from Safari but not from Chrome. In the Chrome pane, delete it with Delete from Chrome…."))
        XCTAssertTrue(model.actionError?.contains(title) == true)
        let failures = try XCTUnwrap(model.syncEvents).entries().filter { if case .error = $0.event { true } else { false } }.map(\.event)
        XCTAssertEqual(failures, [.error(.deleteFromBoth, .chromeRejected)])
        XCTAssertFalse(try SafariReader.read(input).nodes.contains { $0.externalID == "two" })
        XCTAssertEqual(model.chrome.observation?.current.nodes.contains { $0.externalID == "two" }, true)
    }

    /// Deletes the Safari item `id` and the Chrome copy the sync contents pair with it.
    @MainActor
    private func deleteFromBoth(_ id: String, in model: PreviewModel) async throws {
        let deletion = try deletionFromBoth(id, in: model)
        await model.delete(deletion)
    }

    @MainActor
    private func deletionFromBoth(_ id: String, in model: PreviewModel) throws -> BookmarkDeletion {
        let safari = try XCTUnwrap(model.safari.observation?.current)
        let chrome = try XCTUnwrap(model.chrome.observation?.current)
        let item = try XCTUnwrap(safari.nodes.first { $0.externalID == id })
        let copy = try XCTUnwrap(model.counterpart(of: item, in: .safari))
        return .both(safari: .init(node: item, snapshot: safari), chrome: .init(node: copy, snapshot: chrome))
    }

    /// Answers the Chrome deletion of the bookmark `id` in folder A the way the extension does, and returns the reply to its result.
    @MainActor
    private func finishChromeDeletion(of id: String, in model: PreviewModel) async throws -> MessageResponse {
        let sent = try await receiveChrome(chromeTree(), in: model, type: .applyPoll)
        let command = try XCTUnwrap(sent.command)
        XCTAssertEqual(command.phase, "delete")
        XCTAssertEqual(command.nodeID, id)
        return try await receiveChrome(chromeTree(a: defaultChildren().filter { $0.externalID != id }), in: model, type: .applyPoll,
                                       receipt: ApplyReceipt(operationID: command.operationID, phase: "delete", nodeID: id, error: nil),
                                       attempt: ApplyAttempt(operationID: command.operationID, phase: "delete"))
    }

    /// A model that has read both browsers and accepted a deletion in Chrome that the extension has not checked yet.
    @MainActor
    private func chromeEditingModel() async throws -> PreviewModel {
        let input = try storagePlist()
        _ = try seedSafari(at: input)
        let model = try await readModel(input)
        await model.edit(.delete(id: "two"), in: .chrome)
        XCTAssertNotNil(model.chromeEdit)
        return model
    }

    @MainActor
    func testChromeEditNeedsAFreshChromeRead() async throws {
        let stale = try await readModelOfItsOwn()
        stale.expireChrome(now: Date().addingTimeInterval(301))
        XCTAssertNotNil(stale.editBlocker(.chrome))
        await stale.edit(.delete(id: "two"), in: .chrome)
        XCTAssertNil(stale.chromeEdit)

        let input = try storagePlist()
        _ = try seedSafari(at: input)
        let emptied = try await readModel(input, chrome: chromeTree(extra: 30))
        _ = try await receiveChrome(chromeTree(), in: emptied, type: .snapshot)
        XCTAssertNotNil(emptied.pendingDrop(for: .chrome))
        XCTAssertNotNil(emptied.editBlocker(.chrome))
        await emptied.edit(.delete(id: "two"), in: .chrome)
        XCTAssertNil(emptied.chromeEdit)

        let failed = try await readModelOfItsOwn()
        _ = try await receiveChrome(chromeTree(), in: failed, type: .readError)
        XCTAssertEqual(failed.chrome.phase, .failed)
        XCTAssertNotNil(failed.editBlocker(.chrome))
        await failed.edit(.delete(id: "two"), in: .chrome)
        XCTAssertNil(failed.chromeEdit)

        let fresh = try await readModelOfItsOwn()
        XCTAssertNil(fresh.editBlocker(.chrome))
        await fresh.edit(.delete(id: "two"), in: .chrome)
        XCTAssertNotNil(fresh.chromeEdit)
    }

    @MainActor
    private func readModelOfItsOwn() async throws -> PreviewModel {
        let input = try storagePlist()
        _ = try seedSafari(at: input)
        return try await readModel(input)
    }

    private func sentCommand(_ step: ChromeEditStep, file: StaticString = #filePath, line: UInt = #line) throws -> ChromeCommand {
        guard case .send(let command) = step else {
            XCTFail("no command was sent: \(step)", file: file, line: line)
            throw AcquisitionError.transport
        }
        return command
    }

    private func isFinished(_ step: ChromeEditStep) -> Bool { if case .finished = step { true } else { false } }

    @MainActor
    private func editEvents(_ model: PreviewModel) throws -> [SyncLogEvent] {
        try XCTUnwrap(model.syncEvents).entries().map(\.event).filter { if case .edited = $0 { true } else { false } }
    }

    /// A Safari file in a storage folder of its own, so each model in a test keeps its own database.
    private func storagePlist() throws -> URL {
        let storage = directory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: storage, withIntermediateDirectories: false)
        return storage.appendingPathComponent("Bookmarks.plist")
    }

    /// A model that stores beside `safariFile` and has read it and `tree` from Chrome.
    @MainActor
    private func readModel(_ safariFile: URL, chrome tree: ParsedTree? = nil, safariRunning: Bool = false) async throws -> PreviewModel {
        let suite = "BookmarkBridgeTests-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        let model = PreviewModel(directory: safariFile.deletingLastPathComponent(), defaults: defaults, safariURL: safariFile,
                                 chrome: fakeChrome, isSafariRunning: { _ in safariRunning })
        await model.refreshSafari()
        _ = try await receiveChrome(tree ?? chromeTree(), in: model, type: .snapshot)
        await model.syncContentsSettled()
        return model
    }

    /// Safari's folder A holds two copies of One and Chrome's holds one, so none of the three can be paired. Only Safari has a bookmark in the menu.
    private func previewWithUnmatchedDuplicates(_ actor: SyncCoordinator) async throws -> ApplyPlan {
        _ = try seedSafari(a: defaultChildren() + [leaf("one-copy", "One", "one")], menu: [leaf("safari-menu", "Safari menu", "safari-menu")])
        let (s, c) = try await acquire(actor, chrome: chromeTree())
        _ = try await actor.enableSync(safari: s, chrome: c, installationID: installation)
        return try await preview(actor, chrome: chromeTree())
    }

    /// Carries out the Chrome commands for Other bookmarks until none is sent. Returns that folder's children and the last status.
    private func applyChromeCommands(_ actor: SyncCoordinator, menu: [ExternalNode], nested: [String: [ExternalNode]] = [:],
                                     file: StaticString = #filePath, line: UInt = #line) async throws -> ([ExternalNode], SyncPollStatus?) {
        var menu = menu
        for _ in 0..<6 {
            let (command, status) = try await poll(actor, chrome: chromeTree(menu: menu, nested: nested))
            guard let command else { return (menu, status) }
            XCTAssertEqual(command.parentID, "2", file: file, line: line)
            switch command.phase {
            case "create":
                menu.insert(withURL(try XCTUnwrap(command.url), id: "created", title: command.title), at: try XCTUnwrap(command.index))
            case "finalize":
                menu = menu.map { $0.externalID == command.nodeID ? withTitle($0, command.title) : $0 }
            default:
                XCTFail("Unexpected Chrome command \(command.phase)", file: file, line: line)
                return (menu, nil)
            }
        }
        return (menu, nil)
    }

    private func savedBaseline(_ actor: SyncCoordinator) async throws -> [SyncItem] {
        let state = try await actor.applyState()
        let scope = try XCTUnwrap(state.scope)
        return try XCTUnwrap(SnapshotStore(url: database).syncBaseline(for: scope))
    }

    private func coordinator(writeback: Bool = false) throws -> SyncCoordinator {
        let target = writeback ? SafariSyncTarget(url: plist, backupDirectory: backups) : nil
        return try SyncCoordinator(url: database, safariTarget: target)
    }

    private func establishBaseline(_ actor: SyncCoordinator, chrome tree: ParsedTree? = nil) async throws {
        let tree = tree ?? chromeTree()
        let (s, c) = try await acquire(actor, chrome: tree)
        _ = try await actor.enableSync(safari: s, chrome: c, installationID: installation)
        let waiting = try await poll(actor, chrome: tree)
        let beforeApproval = try await actor.applyState()
        XCTAssertNil(beforeApproval.lastSyncedAt)
        XCTAssertEqual(waiting.1.logEvent, .held(.firstApproval))
        let plan = try await actor.previewSync(safari: s, chrome: c, installationID: installation)
        XCTAssertTrue(plan.sync?.initial == true)
        XCTAssertTrue(plan.sync?.safariEdits.isEmpty == true)
        XCTAssertTrue(plan.sync?.chromeEdits.isEmpty == true)
        try await actor.approveSync(plan, largeApproved: false, deletesApproved: false)
        let finish = try await poll(actor, chrome: tree)
        XCTAssertEqual(finish.1.phase, .synced)
    }

    private func preview(_ actor: SyncCoordinator, chrome tree: ParsedTree, choices: [SyncConflict.ID: BrowserSource] = [:]) async throws -> ApplyPlan {
        let (s, c) = try await acquire(actor, chrome: tree)
        return try await actor.previewSync(safari: s, chrome: c, installationID: installation, choices: choices)
    }

    private func poll(_ actor: SyncCoordinator, chrome tree: ParsedTree) async throws -> (ChromeCommand?, SyncPollStatus) {
        let (s, c) = try await acquire(actor, chrome: tree)
        return try await actor.poll(safari: s, chrome: c, installationID: installation,
                                   receipt: nil, executionProtocol: 3, attempt: nil)
    }

    private func acquire(_ actor: SyncCoordinator, chrome tree: ParsedTree) async throws -> (BrowserSnapshot, BrowserSnapshot) {
        let s = try await currentSafari(actor)
        let c = try await actor.ingestForSync(tree, for: chrome, installationID: installation).current
        return (s, c)
    }

    private func currentSafari(_ actor: SyncCoordinator) async throws -> BrowserSnapshot {
        try await actor.ingestForSync(SafariReader.read(plist, requireBookmarks: false), for: safari).current
    }

    private func defaultChildren() -> [ExternalNode] {
        [leaf("one", "One", "one"), leaf("two", "Two", "two"), leaf("three", "Three", "three")]
    }

    private func filler(_ extra: Int) -> [ExternalNode] {
        (0..<extra).map { leaf("fill-\($0)", "Filler \($0)", "fill-\($0)") }
    }

    private let chromeRoots: [String: SyncRoot] = ["1": .bar, "2": .menu]

    /// Chrome's top level: the bookmarks bar holds folders A and B unless `bar` replaces its children, Other bookmarks holds `menu`,
    /// and Mobile bookmarks, which is not synced, holds the outside items. `nested` fills other folders by ID.
    private func chromeTree(a: [ExternalNode]? = nil, b: [ExternalNode] = [], bar: [ExternalNode]? = nil, menu: [ExternalNode] = [],
                            outside: [ExternalNode] = [], extra: Int = 0, nested: [String: [ExternalNode]] = [:]) -> ParsedTree {
        func folder(_ id: String, _ title: String, under parent: String?, at index: Int = 0, protected: Bool = false) -> ExternalNode {
            ExternalNode(externalID: id, title: title, url: nil, parentID: parent, position: index, protectedRoot: protected, unmodifiable: false)
        }
        let barChildren = bar.map { $0.enumerated().map { place($0.element, in: "1", at: $0.offset) } }
            ?? [folder("a", "A", under: "1")] + (a ?? defaultChildren()).enumerated().map { place($0.element, in: "a", at: $0.offset) } +
               [folder("b", "B", under: "1", at: 1)] + b.enumerated().map { place($0.element, in: "b", at: $0.offset) } +
               filler(extra).enumerated().map { place($0.element, in: "1", at: $0.offset + 2) }
        let nodes = [folder("0", "", under: nil, protected: true), folder("1", "Bookmarks Bar", under: "0", protected: true)]
            + barChildren
            + [folder("2", "Other Bookmarks", under: "0", at: 1, protected: true)]
            + menu.enumerated().map { place($0.element, in: "2", at: $0.offset) }
            + [folder("3", "Mobile Bookmarks", under: "0", at: 2, protected: true)]
            + ([leaf("outside", "Outside", "outside")] + outside).enumerated().map { place($0.element, in: "3", at: $0.offset) }
        // Nested children follow their folder, keeping the order of a depth-first read.
        func expanded(_ node: ExternalNode) -> [ExternalNode] {
            [node] + (nested[node.externalID] ?? []).enumerated().flatMap { expanded(place($0.element, in: node.externalID, at: $0.offset)) }
        }
        return chromeTree(nodes: nodes.flatMap(expanded))
    }

    private func chromeTree(nodes: [ExternalNode]) -> ParsedTree {
        ParsedTree(nodes: nodes, warnings: [], syncRoots: chromeRoots)
    }

    /// Chrome signed in to a Google Account without Chrome sync. The account copies of the bookmarks bar ("30") and Other bookmarks
    /// ("31") hold what the roots of `account` hold, under IDs prefixed "account-". `device` supplies the top level with the roots
    /// saved only on this device; without it, Chrome hides them.
    private func accountChromeTree(_ account: ParsedTree, device: ParsedTree?) -> ParsedTree {
        let accountRoots = ["1": "30", "2": "31"]
        let top = device?.nodes ?? [ExternalNode(externalID: "0", title: "", url: nil, parentID: nil, position: 0,
                                                  protectedRoot: true, unmodifiable: false)]
        let rootsBefore = top.count { $0.parentID == "0" }
        var copied: Set<String> = []
        let copies = account.nodes.compactMap { node -> ExternalNode? in
            if let id = accountRoots[node.externalID] {
                copied.insert(node.externalID)
                return ExternalNode(externalID: id, title: node.title, url: nil, parentID: "0", position: rootsBefore + node.position,
                                    protectedRoot: true, unmodifiable: false)
            }
            guard let parent = node.parentID, copied.contains(parent) else { return nil }
            copied.insert(node.externalID)
            return ExternalNode(externalID: "account-" + node.externalID, title: node.title, url: node.url,
                                parentID: accountRoots[parent] ?? "account-" + parent, position: node.position,
                                protectedRoot: node.protectedRoot, unmodifiable: node.unmodifiable)
        }
        return ParsedTree(nodes: top + copies, warnings: [],
                          syncRoots: (device?.syncRoots ?? [:]).merging(["30": .bar, "31": .menu]) { $1 }, accountRoots: ["30", "31"])
    }

    private func childNodes(_ tree: ParsedTree, of id: String) -> [ExternalNode] { tree.nodes.filter { $0.parentID == id } }

    private func leaf(_ id: String, _ title: String, _ url: String) -> ExternalNode {
        ExternalNode(externalID: id, title: title, url: "https://sync.example/\(url)", parentID: nil, position: 0,
                     protectedRoot: false, unmodifiable: false)
    }

    private func folderNode(_ id: String, _ title: String) -> ExternalNode {
        ExternalNode(externalID: id, title: title, url: nil, parentID: nil, position: 0, protectedRoot: false, unmodifiable: false)
    }

    private func withURL(_ url: String, id: String, title: String? = nil) -> ExternalNode {
        ExternalNode(externalID: id, title: title ?? id, url: url, parentID: nil, position: 0,
                     protectedRoot: false, unmodifiable: false)
    }

    private func place(_ node: ExternalNode, in parent: String, at index: Int) -> ExternalNode {
        ExternalNode(externalID: node.externalID, title: node.title, url: node.url, parentID: parent,
                     position: index, protectedRoot: node.protectedRoot, unmodifiable: node.unmodifiable)
    }

    private func withTitle(_ node: ExternalNode, _ title: String) -> ExternalNode {
        ExternalNode(externalID: node.externalID, title: title, url: node.url, parentID: node.parentID,
                     position: node.position, protectedRoot: node.protectedRoot, unmodifiable: node.unmodifiable)
    }

    /// Safari's top level: Favorites holds folders A and B unless `bar` replaces its children, the Bookmarks Menu holds `menu`,
    /// and the outside bookmarks sit directly under the top level, which is not synced. `nested` fills other folders by ID.
    private func seedSafari(a: [ExternalNode]? = nil, b: [ExternalNode] = [], bar: [ExternalNode]? = nil, menu: [ExternalNode] = [],
                            outside: [ExternalNode] = [], extra: Int = 0, nested: [String: [ExternalNode]] = [:],
                            at destination: URL? = nil) throws -> Data {
        func sync(_ id: String) -> [String: Any] { ["ServerID": "server-\(id)", "Data": Data([1])] }
        func folder(_ id: String, _ title: String, children: [[String: Any]]) -> [String: Any] {
            ["WebBookmarkUUID": id, "WebBookmarkType": "WebBookmarkTypeList", "Title": title, "Children": children, "Sync": sync(id)]
        }
        func entry(_ node: ExternalNode) -> [String: Any] {
            guard let url = node.url else { return folder(node.externalID, node.title, children: (nested[node.externalID] ?? []).map(entry)) }
            return ["WebBookmarkUUID": node.externalID, "WebBookmarkType": "WebBookmarkTypeLeaf", "URLString": url,
                    "URIDictionary": ["title": node.title], "Sync": sync(node.externalID)]
        }
        let barChildren = bar.map { $0.map(entry) } ?? [
            folder("a", "A", children: (a ?? defaultChildren()).map(entry)), folder("b", "B", children: b.map(entry)),
        ] + filler(extra).map(entry)
        var root = folder("root", "", children: [folder("bar", "BookmarksBar", children: barChildren),
                                                 folder("menu", "BookmarksMenu", children: menu.map(entry))]
                                                + ([leaf("outside", "Outside", "outside")] + outside).map(entry))
        root["WebBookmarkFileVersion"] = 1
        root["Sync"] = ["CloudKitMigrationState": 1, "Changes": [["Type": "Existing", "BookmarkUUID": "outside"]]]
        let data = try PropertyListSerialization.data(fromPropertyList: root, format: .binary, options: 0)
        try data.write(to: destination ?? plist, options: .atomic)
        return data
    }
}
