import AppKit
import Foundation
import SwiftUI

struct SourceViewState {
    enum Phase { case waiting, saved, loading, fresh, failed }
    var phase: Phase = .waiting
    var observation: Observation?
    var error: String?
    var canPreview: Bool { phase == .fresh }
    var status: String {
        switch phase {
        case .waiting: return "未取得"
        case .saved: return "保存済み・未再取得"
        case .loading: return "取得中"
        case .fresh: return "最終取得成功・常時接続なし"
        case .failed: return "取得エラー・差分停止"
        }
    }
}

@MainActor
final class PreviewModel: ObservableObject {
    @Published var safari = SourceViewState()
    @Published var chrome = SourceViewState()
    @Published var profileInput: String
    @Published private(set) var profile: String
    @Published var startupError: String?
    @Published var safariFolder = ""
    @Published var chromeFolder = ""
    @Published var scope: ManagedScope?
    @Published var applyPlan: ApplyPlan?
    @Published var applyHistory: [ApplyPlan] = []
    @Published var applyMessage: String?
    @Published var largeApproved = false
    @Published var busyApplying = false
    @Published private(set) var installationID: UUID?
    private let applyCoordinator: SyncCoordinator?
    private let coordinator: (any ObservationRepository)?
    private let defaults: UserDefaults
    private let safariURL: URL
    private var chromeGeneration = UUID()
    private var server: IPCServer?
    private let sample: Bool
    private var safariKey: SourceKey { SourceKey(source: .safari, profile: sample ? "sample" : "default") }
    private var chromeKey: SourceKey { SourceKey(source: .chrome, profile: sample ? "sample" : profile) }

    init(directory: URL = BridgePaths.directory, repository: (any ObservationRepository)? = nil, defaults: UserDefaults = .standard, safariURL: URL? = nil, sample: Bool = CommandLine.arguments.contains("--sample")) {
        umask(0o077)
        self.sample = sample
        self.defaults = defaults
        self.safariURL = safariURL ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Safari/Bookmarks.plist")
        let selectedProfile = defaults.string(forKey: "chromeProfile") ?? "chrome-default"
        profile = selectedProfile
        profileInput = selectedProfile
        if let repository { coordinator = repository; applyCoordinator = nil }
        else {
            do {
                let actor = try SyncCoordinator(url: directory.appendingPathComponent("observations.sqlite"))
                coordinator = actor
                applyCoordinator = actor
            }
            catch { coordinator = nil; applyCoordinator = nil; startupError = "保存先を開けません: \(error.localizedDescription)" }
        }
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil { Task { await start() } }
    }

    private func start() async {
        guard let coordinator else { return }
        do {
            await restoreApplyState()
            safari.observation = try await coordinator.saved(safariKey)
            safari.phase = safari.observation == nil ? .waiting : .saved
            await restoreChromeObservation(generation: chromeGeneration)
            if !sample {
                let server = try IPCServer(path: BridgePaths.socket)
                server.run { [weak self] data in
                    guard let self else { return Data() }
                    return await self.receive(data)
                }
                self.server = server
            }
        } catch { startupError = "取得サービスを開始できません。別のBookmarkBridgeが起動していないか確認してください。" }
        await refreshSafari()
        if sample { await loadChromeSample() }
    }

    func refreshSafari() async {
        guard let coordinator, safari.phase != .loading else { return }
        safari.phase = .loading
        safari.error = nil
        do {
            let url = sample ? Bundle.main.url(forResource: "safari-sample", withExtension: "plist")!
                : safariURL
            let tree = try await Task.detached { try SafariReader.read(url) }.value
            safari.observation = try await coordinator.ingest(tree, for: safariKey)
            safari.phase = .fresh
            applyPlan = nil
        } catch { safari.phase = .failed; safari.error = error.localizedDescription }
    }

    private func loadChromeSample() async {
        guard let coordinator else { return }
        do {
            let data = try Data(contentsOf: Bundle.main.url(forResource: "chrome-get-tree", withExtension: "json")!)
            chrome.observation = try await coordinator.ingest(ChromeReader.parse(data), for: chromeKey)
            chrome.phase = .fresh
        } catch { chrome.phase = .failed; chrome.error = error.localizedDescription }
    }

    func selectProfile() async {
        guard !sample else { return }
        guard profileInput.range(of: "^[A-Za-z0-9_-]{1,64}$", options: .regularExpression) != nil else {
            chrome.phase = .failed
            chrome.error = "プロファイルキーは英数字・ハイフン・アンダースコアの1〜64文字にしてください。"
            return
        }
        guard !busyApplying else { return }
        installationID = nil
        applyPlan = nil
        profile = profileInput
        defaults.set(profile, forKey: "chromeProfile")
        chromeGeneration = UUID()
        chrome = SourceViewState()
        await restoreChromeObservation(generation: chromeGeneration)
    }

    private func restoreChromeObservation(generation: UUID) async {
        let key = chromeKey
        do {
            let observation = try await coordinator?.saved(key)
            guard chromeGeneration == generation else { return }
            chrome.observation = observation
            chrome.phase = observation == nil ? .waiting : .saved
        } catch {
            guard chromeGeneration == generation else { return }
            chrome.phase = .failed
            chrome.error = error.localizedDescription
        }
    }

    func receive(_ data: Data) async -> Data {
        let message: MessageEnvelope
        do { message = try JSONDecoder().decode(MessageEnvelope.self, from: data) }
        catch {
            chromeGeneration = UUID()
            chrome.phase = .failed
            chrome.error = error.localizedDescription
            return encodeResponse(UUID(), type: "rejected", accepted: false, error: error.localizedDescription)
        }
        guard message.profileKey == profile else {
            return encodeResponse(message.requestId, type: "rejected", accepted: false,
                                  error: AcquisitionError.invalidProfile.localizedDescription)
        }
        // A selection or a newer acquisition also invalidates continuations for the same profile.
        let generation = UUID()
        chromeGeneration = generation
        let key = chromeKey
        do {
            try message.validate()
            guard let coordinator else { throw AcquisitionError.transport }
            switch message.type {
            case .ping:
                chrome.phase = .loading
                chrome.error = nil
                return encodeResponse(message.requestId, type: "pong", accepted: true)
            case .readError:
                chrome.phase = .failed
                chrome.error = "Chromeの取得に失敗しました。拡張の再取得ボタンで試してください。"
                return encodeResponse(message.requestId, type: "readErrorReceived", accepted: true)
            case .applyPoll:
                guard !sample, !busyApplying, let applyCoordinator, let identity = message.installationID else {
                    throw ApplyError.stopped("実データの拡張インストールIDが必要です。")
                }
                busyApplying = true
                defer { busyApplying = false }
                let tree = try ChromeReader.parse(JSONEncoder().encode(message.payload!.nodes))
                let observation = try await coordinator.ingest(tree, for: key)
                chrome.observation = observation
                chrome.phase = .fresh
                chrome.error = nil
                installationID = identity
                safari.phase = .loading
                safari.error = nil
                let source: Observation
                do {
                    let sourceURL = safariURL
                    let safariTree = try await Task.detached { try SafariReader.read(sourceURL) }.value
                    source = try await coordinator.ingest(safariTree, for: safariKey)
                    safari.observation = source
                    safari.phase = .fresh
                } catch {
                    safari.phase = .failed
                    safari.error = error.localizedDescription
                    applyPlan = nil
                    applyMessage = error.localizedDescription
                    return encodeResponse(message.requestId, type: "rejected", accepted: false, error: error.localizedDescription)
                }
                let (command, status) = try await applyCoordinator.pollApply(safari: source.current, chrome: observation.current,
                                                                          installationID: identity, receipt: message.receipt)
                applyMessage = status
                await restoreApplyState()
                return try JSONEncoder().encode(MessageResponse(protocolVersion: 1, requestId: message.requestId,
                                                                type: "applyCommand", accepted: true, nodeCount: tree.nodes.count,
                                                                error: nil, command: command, applyStatus: status))
            case .snapshot:
                installationID = message.installationID
                applyPlan = nil
                chrome.phase = .loading
                let tree = try ChromeReader.parse(JSONEncoder().encode(message.payload!.nodes))
                let observation = try await coordinator.ingest(tree, for: key)
                if chromeGeneration == generation {
                    chrome.observation = observation
                    chrome.phase = .fresh
                    chrome.error = nil
                }
                return encodeResponse(message.requestId, type: "snapshotReceived", accepted: true, count: tree.nodes.count)
            }
        } catch {
            if chromeGeneration == generation {
                chrome.phase = .failed
                chrome.error = error.localizedDescription
            }
            return encodeResponse(message.requestId, type: "rejected", accepted: false, error: error.localizedDescription)
        }
    }

    private func encodeResponse(_ id: UUID, type: String, accepted: Bool, count: Int? = nil, error: String? = nil) -> Data {
        // Responses contain only fixed metadata and a bounded diagnostic, never the bookmark tree.
        try! JSONEncoder().encode(MessageResponse(protocolVersion: 1, requestId: id, type: type,
                                                  accepted: accepted, nodeCount: count, error: error))
    }

    var canManage: Bool { !sample && safari.canPreview && chrome.canPreview && installationID != nil && !busyApplying }

    func restoreApplyState() async {
        guard !sample else { return }
        do {
            if let state = try await applyCoordinator?.applyState() { scope = state.0; applyHistory = state.1 }
        } catch { applyMessage = error.localizedDescription }
    }

    func approveFolders() async {
        guard canManage, let actor = applyCoordinator, let source = safari.observation?.current,
              let target = chrome.observation?.current, let identity = installationID else { return }
        do {
            scope = try await actor.approveScope(safari: source, chrome: target, safariRoot: safariFolder,
                                                 chromeRoot: chromeFolder, installationID: identity)
            applyPlan = nil
            applyMessage = "管理フォルダの対応付けを承認しました。"
        } catch { applyMessage = error.localizedDescription }
    }

    func previewChromeApply() async {
        guard canManage, let actor = applyCoordinator, let source = safari.observation?.current,
              let target = chrome.observation?.current, let identity = installationID else { return }
        do {
            applyPlan = try await actor.previewApply(safari: source, chrome: target, installationID: identity)
            largeApproved = false
            applyMessage = nil
        } catch { applyPlan = nil; applyMessage = error.localizedDescription }
    }

    func approveChromeApply() async {
        guard !sample, !busyApplying, let actor = applyCoordinator, let plan = applyPlan else { return }
        do {
            try await actor.approveApply(plan, largeApproved: largeApproved)
            applyPlan = nil
            applyMessage = "バックアップと操作記録を保存しました。Chrome拡張の反映ボタンで開始してください。"
            await restoreApplyState()
        } catch { applyMessage = error.localizedDescription }
    }

    func cancelChromeApply() async {
        guard !sample else { return }
        do { try await applyCoordinator?.cancelApply(); await restoreApplyState() }
        catch { applyMessage = error.localizedDescription }
    }

    func stop() { server?.stop(); server = nil }
}
