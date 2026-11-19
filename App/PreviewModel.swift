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
    private let coordinator: (any ObservationRepository)?
    private let defaults: UserDefaults
    private var chromeGeneration = UUID()
    private var server: IPCServer?
    private let sample = CommandLine.arguments.contains("--sample")
    private var safariKey: SourceKey { SourceKey(source: .safari, profile: sample ? "sample" : "default") }
    private var chromeKey: SourceKey { SourceKey(source: .chrome, profile: sample ? "sample" : profile) }

    init(directory: URL = BridgePaths.directory, repository: (any ObservationRepository)? = nil, defaults: UserDefaults = .standard) {
        umask(0o077)
        self.defaults = defaults
        let selectedProfile = defaults.string(forKey: "chromeProfile") ?? "chrome-default"
        profile = selectedProfile
        profileInput = selectedProfile
        if let repository { coordinator = repository }
        else {
            do { coordinator = try PreviewCoordinator(url: directory.appendingPathComponent("observations.sqlite")) }
            catch { coordinator = nil; startupError = "保存先を開けません: \(error.localizedDescription)" }
        }
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil { Task { await start() } }
    }

    private func start() async {
        guard let coordinator else { return }
        do {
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
                : FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Safari/Bookmarks.plist")
            let tree = try await Task.detached { try SafariReader.read(url) }.value
            safari.observation = try await coordinator.ingest(tree, for: safariKey)
            safari.phase = .fresh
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
            case .snapshot:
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

    func stop() { server?.stop(); server = nil }
}
