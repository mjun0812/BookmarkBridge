import SwiftUI

struct PreviewView: View {
    @ObservedObject var model: PreviewModel
    var body: some View {
        VStack(spacing: 0) {
            if model.sample || model.paused || model.startupError != nil {
                VStack(alignment: .leading, spacing: 6) {
                    if model.sample {
                        Label("サンプルモード • 同梱のブックマークを表示中", systemImage: "doc.on.doc")
                            .foregroundStyle(.secondary)
                    }
                    if model.paused {
                        Label("同期を一時停止中", systemImage: "pause.circle")
                            .foregroundStyle(.orange)
                    }
                    if let error = model.startupError {
                        Label(error, systemImage: "exclamationmark.circle").foregroundStyle(.red)
                    }
                }
                .font(.callout)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 20).padding(.vertical, 10)
                .background(.bar)
            }
            TabView {
                HSplitView {
                    BrowserPane(source: .safari, state: model.safari)
                    BrowserPane(source: .chrome, state: model.chrome)
                }.tabItem { Label("階層一覧", systemImage: "folder") }
                HSplitView {
                    ChangesPane(source: .safari, state: model.safari)
                    ChangesPane(source: .chrome, state: model.chrome)
                }.tabItem { Label("前回観測からの変化", systemImage: "clock.arrow.circlepath") }
                crossBrowser.tabItem { Label("ブラウザ間の内容差", systemImage: "rectangle.split.2x1") }
                SyncPane(model: model).tabItem { Label("同期", systemImage: "arrow.triangle.2.circlepath") }
            }
        }
        .toolbar {
            Button { Task { await model.refreshSafari() } } label: {
                Label("Safariを再取得", systemImage: "arrow.clockwise")
            }
        }
    }

    @ViewBuilder private var crossBrowser: some View {
        if model.safari.canPreview, model.chrome.canPreview,
           let safari = model.safari.observation?.current, let chrome = model.chrome.observation?.current {
            let differences = CrossBrowserComparison.differences(safari: safari, chrome: chrome)
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("ブラウザ間の内容差").font(.title2.weight(.semibold))
                    Text("パス・タイトル・URLごとの件数を比較します。並び順は階層一覧で確認できます。")
                        .foregroundStyle(.secondary)
                }.padding([.horizontal, .top], 20)
                if differences.isEmpty {
                    ContentUnavailableView("内容の差はありません", systemImage: "checkmark.circle")
                } else {
                    List(differences) { item in
                        HStack(alignment: .firstTextBaseline, spacing: 16) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(item.safariCount > 0 ? item.path.safariDisplayPath(quoted: true) : item.path)
                                    .font(.headline).textSelection(.enabled)
                                if let url = item.url {
                                    Text(url).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                                }
                            }
                            Spacer()
                            Text("Safari  \(item.safariCount)件").frame(minWidth: 82, alignment: .trailing)
                            Text("Chrome  \(item.chromeCount)件").frame(minWidth: 94, alignment: .trailing)
                        }.padding(.vertical, 6)
                    }
                }
            }
        } else {
            ContentUnavailableView("両ブラウザの再取得が必要です", systemImage: "arrow.clockwise",
                                   description: Text("保存済みデータや取得エラーからブラウザ間の差分を作りません。"))
        }
    }
}

private struct SourceHeader: View {
    let source: BrowserSource
    let state: SourceViewState
    @Environment(\.openURL) private var openURL
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(source.label).font(.title2.weight(.semibold))
            HStack(spacing: 10) {
                Label(state.status, systemImage: statusIcon)
                    .foregroundStyle(state.phase == .failed ? (state.pendingDrop == nil ? Color.red : .orange) : .secondary)
                if let observation = state.observation {
                    Text("\(observation.current.nodes.count)項目 • \(observation.current.observedAt.formatted(date: .abbreviated, time: .shortened))")
                        .foregroundStyle(.secondary)
                }
            }.font(.callout)
            if let error = state.error { Text(error).foregroundStyle(.red).font(.callout).textSelection(.enabled) }
            if state.phase == .failed && state.needsFullDiskAccess {
                Button("フルディスクアクセスの設定を開く") {
                    openURL(URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_AllFiles")!)
                }
            }
        }
    }

    private var statusIcon: String {
        switch state.phase {
        case .fresh: return "checkmark.circle"
        case .waiting, .saved, .loading: return "clock"
        case .failed: return "exclamationmark.triangle"
        }
    }
}

private struct TreeItem: Identifiable {
    let node: BookmarkNode
    let children: [TreeItem]?
    var id: UUID { node.id }

    static func roots(_ snapshot: BrowserSnapshot) -> [TreeItem] {
        let grouped = Dictionary(grouping: snapshot.nodes, by: \.parentID)
        func items(_ parent: UUID?) -> [TreeItem] {
            (grouped[parent] ?? []).sorted { $0.position < $1.position }.map {
                TreeItem(node: $0, children: $0.url == nil ? items($0.id) : nil)
            }
        }
        return items(nil)
    }
}

private struct BrowserPane: View {
    let source: BrowserSource
    let state: SourceViewState
    var body: some View {
        VStack(alignment: .leading) {
            SourceHeader(source: source, state: state)
            if let snapshot = state.observation?.current {
                if !state.canPreview { Text("保存済みの参考表示").foregroundStyle(.orange) }
                List {
                    OutlineGroup(TreeItem.roots(snapshot), children: \.children) { item in
                        VStack(alignment: .leading, spacing: 3) {
                            Label(item.node.title.isEmpty ? source.label : title(for: item.node),
                                  systemImage: item.node.url == nil ? "folder" : "bookmark")
                            if let url = item.node.url { Text(url).font(.caption).foregroundStyle(.secondary).textSelection(.enabled) }
                        }.padding(.vertical, 3)
                    }
                }
            } else {
                Spacer()
                Text(source == .chrome ? "拡張の「Read and send to app」を実行してください。" : "Safariを再取得してください。")
                Spacer()
            }
        }.padding().frame(minWidth: 380, maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func title(for node: BookmarkNode) -> String {
        source == .safari && node.protectedRoot ? node.title.safariDisplayPath() : node.title
    }
}

private struct ChangesPane: View {
    let source: BrowserSource
    let state: SourceViewState
    var body: some View {
        VStack(alignment: .leading) {
            SourceHeader(source: source, state: state)
            if state.canPreview, let observation = state.observation {
                let changes = observation.changes
                if changes.isEmpty {
                    ContentUnavailableView("変化なし", systemImage: "checkmark.circle",
                                           description: Text("初回取得を起点に、直前の取得と比較します。"))
                } else {
                    ChangeSummary(kinds: changes.map(\.kind))
                    List(changes) { change in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                ChangeBadge(change.kind)
                                let node = (change.after ?? change.before)!
                                Text(node.title.isEmpty ? source.label : node.title).font(.headline)
                            }
                            if let before = change.before {
                                observedValue("前", node: before, snapshot: observation.previous)
                            }
                            if let after = change.after {
                                observedValue("後", node: after, snapshot: observation.current)
                            }
                        }.padding(.vertical, 6).textSelection(.enabled)
                    }
                }
            } else {
                Text("取得が完了するまで変化のプレビューを停止します。")
                Spacer()
            }
        }.padding().frame(minWidth: 380, maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func observedValue(_ label: String, node: BookmarkNode, snapshot: BrowserSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("\(label)  \(snapshot.path(for: node).displayPath(for: source)) • 位置 \(node.position + 1)")
            if let url = node.url { Text(url) }
        }.font(.caption).foregroundStyle(.secondary)
    }
}

private struct SyncLogPage: View {
    let log: SyncEventLog?
    @State private var entries: [SyncLogEntry]?
    @State private var loadFailed = false
    @State private var retry = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                Text("同期ログ").font(.title2.weight(.semibold))
                Text("取得や保留、反映結果を新しい順に表示します。計画の詳細や復旧用バックアップは「操作記録」で確認できます。")
                    .foregroundStyle(.secondary)
            }.padding(20)
            if log == nil {
                ContentUnavailableView("同期ログを開けません", systemImage: "exclamationmark.circle",
                                       description: Text("アプリの保存先を確認してください。"))
            } else if loadFailed {
                ContentUnavailableView {
                    Label("同期ログを読み込めませんでした", systemImage: "exclamationmark.circle")
                } actions: {
                    Button("再読み込み") { retry += 1 }
                }
            } else if let entries {
                if entries.isEmpty {
                    ContentUnavailableView("同期ログはまだありません", systemImage: "clock",
                                           description: Text("ブラウザを取得すると、ここに経過が表示されます。"))
                } else {
                    List(entries) { entry in
                        let text = entry.event.text
                        HStack(alignment: .top, spacing: 16) {
                            Text(entry.date, format: .dateTime.year().month().day().hour().minute().second())
                                .monospacedDigit().foregroundStyle(.secondary)
                                .frame(width: 180, alignment: .leading)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(text.title).fontWeight(.medium)
                                if let detail = text.detail { Text(detail).foregroundStyle(.secondary) }
                                if let planID = entry.planID {
                                    Text("計画ID  \(planID.uuidString)").font(.caption).foregroundStyle(.secondary)
                                        .textSelection(.enabled)
                                }
                            }
                        }.padding(.vertical, 4)
                    }
                }
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }.task(id: retry) {
            guard let log else { return }
            loadFailed = false
            do {
                for try await value in log.updates() { entries = value }
            } catch {
                if !Task.isCancelled { loadFailed = true }
            }
        }
    }
}

private struct SyncPane: View {
    private enum Section: String, CaseIterable {
        case preview = "プレビュー"
        case folders = "管理フォルダ"
        case history = "操作記録"
        case log = "同期ログ"
    }

    @ObservedObject var model: PreviewModel
    @State private var section = Section.preview
    @State private var showConnectionDetails = false

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Picker("同期の表示", selection: $section) {
                    ForEach(Section.allCases, id: \.self) { Text($0.rawValue) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                Spacer()
                if let date = model.lastSyncedAt {
                    Label("最終同期 \(date.formatted(date: .abbreviated, time: .shortened))", systemImage: "clock")
                        .font(.callout).foregroundStyle(.secondary)
                }
            }.padding(.horizontal, 20).padding(.vertical, 12)
            Divider()
            if section == .log {
                SyncLogPage(log: model.syncEvents)
            } else if model.sample {
                ContentUnavailableView("同期を使うには", systemImage: "doc.on.doc",
                                       description: Text("通常モードで両ブラウザを接続し、管理フォルダを設定してください。"))
            } else {
                if let message = model.applyMessage {
                    Label(message, systemImage: "info.circle")
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 20).padding(.vertical, 10)
                        .font(.callout).textSelection(.enabled)
                    Divider()
                }
                switch section {
                case .preview: previewPage
                case .folders: folderPage
                case .history: historyPage
                case .log: EmptyView()
                }
            }
        }.task { await model.restoreApplyState() }
    }

    private var previewPage: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 16) {
                HStack {
                    Text("同期プレビュー").font(.title2.weight(.semibold))
                    Spacer()
                    let previewButton = Button {
                        Task { await model.previewSync() }
                    } label: {
                        Label("同期プレビューを作成", systemImage: "arrow.triangle.2.circlepath")
                    }
                    .disabled(!model.canPreviewSync)
                    if model.applyPlan == nil {
                        previewButton.buttonStyle(.borderedProminent)
                    } else {
                        previewButton.buttonStyle(.bordered)
                    }
                }
                ForEach(BrowserSource.allCases, id: \.self) { browser in
                    if let pending = model.pendingDrop(for: browser) {
                        GroupBox {
                            VStack(alignment: .leading, spacing: 8) {
                                Text("\(browser.label)で前回の取得から\(pending.drop.removedIDs.count)件減少しました。")
                                if let count = pending.drop.managedRemovalCount(scope: model.scope, installationID: pending.installationID) {
                                    Text("管理フォルダに影響する消失は\(count)件です。").fontWeight(.semibold)
                                } else {
                                    Text("この取得に対応する管理フォルダは未承認です。")
                                }
                                Button("意図した削除として確認し、取得前バックアップを保存") {
                                    Task { await model.confirmDrop(for: browser, id: pending.drop.id) }
                                }.disabled(model.busyApplying)
                            }.frame(maxWidth: .infinity, alignment: .leading)
                        } label: {
                            Label("削除の確認待ち", systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                        }
                    }
                }

                if let active = model.applyHistory.first(where: { $0.status == "prepared" }) {
                    GroupBox {
                        if let batch = active.sync, batch.uncertainCreateAttempt != nil, let command = batch.chromePending {
                            UncertainCreateReview(model: model, run: active, edit: batch.chromeEdits[batch.chromeIndex], command: command)
                                .id(command.operationID)
                        } else {
                            VStack(alignment: .leading, spacing: 8) {
                                Text(active.sync == nil
                                     ? "Chrome拡張の「Check and apply sync」で、承認済みの計画を再開します。"
                                     : "次回のChrome取得で反映します。すぐに確認するには、Chrome拡張の「Check and apply sync」を押してください。")
                                if model.safariWritebackEnabled {
                                    Text("Safariに反映する変更があるときはSafariを終了してください。")
                                        .foregroundStyle(.secondary)
                                }
                                Button("承認済みの反映を中止", role: .destructive) { Task { await model.cancelSync() } }
                                    .disabled(model.busyApplying)
                            }.frame(maxWidth: .infinity, alignment: .leading)
                        }
                    } label: {
                        Label("承認済みの同期計画", systemImage: "clock")
                    }
                }
                if let plan = model.applyPlan, let batch = plan.sync, let preview = batch.preview {
                    syncPreview(plan, batch: batch, preview: preview)
                } else if BrowserSource.allCases.allSatisfy({ model.pendingDrop(for: $0) == nil }),
                          !model.applyHistory.contains(where: { $0.status == "prepared" }) {
                    if model.canReviewSync && !model.selectionMatchesScope {
                        ContentUnavailableView {
                            Label("管理フォルダを設定", systemImage: "folder.badge.gearshape")
                        } description: {
                            Text("両ブラウザで同期するフォルダを選び、対応付けを承認してください。")
                        } actions: {
                            Button("管理フォルダを開く") { section = .folders }
                        }
                        .frame(maxWidth: .infinity, minHeight: 280)
                    } else {
                        ContentUnavailableView("プレビューはまだありません", systemImage: "list.bullet.clipboard",
                                               description: Text(model.canReviewSync
                                                   ? "プレビューを作成して、反映先と変更内容を確認してください。"
                                                   : model.syncStatus))
                            .frame(maxWidth: .infinity, minHeight: 280)
                    }
                }
            }.padding(20)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if !model.paused, let plan = model.applyPlan, let batch = plan.sync, let preview = batch.preview {
                approvalBar(plan, batch: batch, preview: preview)
            }
        }
    }

    private var folderPage: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("管理フォルダ").font(.title2.weight(.semibold))
                Text("SafariとChromeで同期するフォルダを1つずつ選んでください。")
                    .foregroundStyle(.secondary)
                if let safari = model.safari.observation?.current, let chrome = model.chrome.observation?.current {
                    GroupBox("同期するフォルダ") {
                        VStack(alignment: .leading, spacing: 12) {
                            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 8) {
                                GridRow {
                                    Text("Safari").fontWeight(.medium)
                                    Picker("Safariの管理フォルダ", selection: $model.safariFolder) {
                                        Text("フォルダを選択").tag("")
                                        ForEach(safari.nodes.filter { $0.url == nil && !$0.protectedRoot }) { node in
                                            Text(safari.path(for: node).safariDisplayPath()).tag(node.externalID)
                                        }
                                    }.labelsHidden().frame(width: 420, alignment: .leading)
                                }
                                GridRow {
                                    Text("Chrome").fontWeight(.medium)
                                    Picker("Chromeの管理フォルダ", selection: $model.chromeFolder) {
                                        Text("フォルダを選択").tag("")
                                        ForEach(chrome.nodes.filter { $0.url == nil && !$0.protectedRoot && $0.unmodifiable != true }) { node in
                                            Text(chrome.path(for: node)).tag(node.externalID)
                                        }
                                    }.labelsHidden().frame(width: 420, alignment: .leading)
                                }
                            }
                            .disabled(model.busyApplying || model.previewingSync)
                            HStack {
                                Button("この対応付けを承認") { Task { await model.approveFolders() } }
                                    .buttonStyle(.borderedProminent)
                                    .disabled(!model.canReviewSync || model.previewingSync || model.safariFolder.isEmpty || model.chromeFolder.isEmpty)
                                if model.selectionMatchesScope {
                                    Button("プレビューへ") { section = .preview }
                                }
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }
                } else {
                    Label("Safariを再取得し、Chrome拡張で「Read and send to app」を実行してください。",
                          systemImage: "info.circle").foregroundStyle(.secondary)
                }
                if let scope = model.scope {
                    scopeSummary("承認済みの管理フォルダ", scope: scope, safari: model.safari.observation?.current,
                                 chrome: model.installationID == scope.installationID ? model.chrome.observation?.current : nil)
                    IgnoreRulesView(model: model, rules: scope.ignore?.rules ?? []).id(scope.id)
                }
                DisclosureGroup("Chromeの接続設定と詳細", isExpanded: $showConnectionDetails) {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            TextField("Chromeプロファイルキー", text: $model.profileInput)
                                .font(.system(.body, design: .monospaced))
                            Button("選択") { Task { await model.selectProfile() } }
                        }.frame(maxWidth: 460)
                        Text("Chrome拡張の「Connection settings」で同じキーを設定し、「Read and send to app」を押してください。")
                            .foregroundStyle(.secondary)
                        Text("選択中のキー  \(model.profile)").textSelection(.enabled)
                        if let error = model.chrome.error {
                            Label(error, systemImage: "exclamationmark.circle").foregroundStyle(.red)
                        }
                        if let identity = model.installationID {
                            Text("接続中の拡張ID  \(identity.uuidString)").textSelection(.enabled)
                        }
                        if let scope = model.scope {
                            Text("承認済みの拡張ID  \(scope.installationID.uuidString)").textSelection(.enabled)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .font(.callout)
                    .padding(.top, 8)
                }.padding(.leading, 24)
            }.padding(20).frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var historyPage: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("操作記録").font(.title2.weight(.semibold))
                    Text("計画ごとの反映結果と復旧用バックアップを確認できます。取得からの経緯は「同期ログ」に表示されます。")
                        .foregroundStyle(.secondary)
                    Text("バックアップは通常30世代、スナップショット合計100 MiBまで保持します。未確定の証拠は保持します。")
                        .foregroundStyle(.secondary)
                }
                if model.applyHistory.isEmpty {
                    ContentUnavailableView("操作記録はまだありません", systemImage: "clock",
                                           description: Text("承認した同期計画と反映前のバックアップがここに表示されます。"))
                        .frame(maxWidth: .infinity, minHeight: 280)
                }
                ForEach(model.applyHistory) { run in
                    GroupBox {
                        VStack(alignment: .leading, spacing: 10) {
                            scopePaths(safari: run.scope.safariPath, chrome: run.scope.chromePath)
                            if let batch = run.sync {
                                changeCounts(batch.safariEdits.map(\.kind), destination: .safari)
                                changeCounts(batch.chromeEdits.map(\.kind), destination: .chrome)
                            } else {
                                changeCounts(run.operations.map { $0.before == nil ? .added : .updated }, destination: .chrome)
                            }
                            if let message = run.message { Text(message).foregroundStyle(.secondary) }
                            HStack {
                                Button("管理フォルダのHTMLを書き出す") { Task { await model.exportBackup(run.id, managedOnly: true) } }
                                Button("全階層と操作記録を書き出す") { Task { await model.exportBackup(run.id) } }
                            }
                            DisclosureGroup("操作の詳細") {
                                VStack(alignment: .leading, spacing: 8) {
                                    ForEach(Array(run.held.enumerated()), id: \.offset) { _, reason in Text(reason).foregroundStyle(.orange) }
                                    if let batch = run.sync {
                                        if let review = run.createReview, let command = batch.chromePending {
                                            UncertainCreateEvidence(path: batch.chromeEdits[batch.chromeIndex].path, command: command)
                                            Text("確認日時 \(review.recordedAt.formatted(date: .numeric, time: .standard))").font(.caption)
                                            Text(review.finding).textSelection(.enabled)
                                        }
                                        let safariStatus = batch.safariEdits.isEmpty || batch.safariVerified ? "確認済み" : "確認待ち"
                                        Text("Safari \(batch.safariEdits.count)件 \(safariStatus) / Chrome \(batch.chromeIndex)/\(batch.chromeEdits.count)件")
                                            .font(.caption)
                                        if !batch.safariEdits.isEmpty {
                                            Text("Safariへの反映").font(.headline)
                                            edits(batch.safariEdits, destination: .safari)
                                        }
                                        if !batch.chromeEdits.isEmpty {
                                            Text("Chromeへの反映").font(.headline)
                                            edits(batch.chromeEdits, destination: .chrome)
                                        }
                                    }
                                    ForEach(run.operations) { operation in
                                        HStack {
                                            ChangeBadge(operation.before == nil ? .added : .updated)
                                            Text("\(operation.path) • \(operation.status) • \(operation.id.uuidString)")
                                                .font(.caption).textSelection(.enabled)
                                        }
                                    }
                                    Text("Chromeプロファイルキー  \(run.scope.chromeKey.profile)").font(.caption).textSelection(.enabled)
                                    Text("計画ID  \(run.id.uuidString)").font(.caption).textSelection(.enabled)
                                }.padding(.top, 8)
                            }.padding(.leading, 24)
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    } label: {
                        HStack {
                            historyStatus(run.status)
                            Text(run.backupObservedAt.map { "反映前 \($0.formatted(date: .numeric, time: .standard))" } ?? "反映前バックアップ")
                                .font(.headline)
                        }
                    }
                }
            }.padding(20)
        }
    }

    @ViewBuilder private func historyStatus(_ status: String) -> some View {
        switch status {
        case "complete": StatusBadge("確認済み", icon: "checkmark.circle", color: .green)
        case "prepared": StatusBadge("反映待ち", icon: "clock", color: .blue)
        case "reviewed": StatusBadge("保留終了", icon: "checkmark.circle", color: .secondary)
        case "partial": StatusBadge("一部反映", icon: "exclamationmark.triangle", color: .orange)
        default: StatusBadge("保留", icon: "exclamationmark.triangle", color: .orange)
        }
    }

    private func changeCounts(_ kinds: [ChangeKind], destination: BrowserSource) -> some View {
        HStack {
            Text(destination.label).font(.callout.weight(.semibold)).frame(width: 58, alignment: .leading)
            if kinds.isEmpty { Text("変更なし").font(.callout).foregroundStyle(.secondary) }
            else { ChangeSummary(kinds: kinds) }
        }
    }

    private func scopeSummary(_ title: String, scope: ManagedScope, safari: BrowserSnapshot?, chrome: BrowserSnapshot?) -> some View {
        GroupBox(title) {
            scopePaths(safari: scopePath(safari, key: scope.safariKey, root: scope.safariRoot, saved: scope.safariPath),
                       chrome: scopePath(chrome, key: scope.chromeKey, root: scope.chromeRoot, saved: scope.chromePath))
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func scopePaths(safari: String, chrome: String) -> some View {
        Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 5) {
            GridRow {
                Text("Safari").fontWeight(.semibold)
                Text(safari.safariDisplayPath())
            }
            GridRow {
                Text("Chrome").fontWeight(.semibold)
                Text(chrome)
            }
        }.textSelection(.enabled)
    }

    private func scopePath(_ snapshot: BrowserSnapshot?, key: SourceKey, root: String, saved: String) -> String {
        guard let snapshot, snapshot.key == key, let folder = snapshot.nodes.first(where: { $0.externalID == root }) else { return saved }
        return snapshot.path(for: folder)
    }

    @ViewBuilder
    private func syncPreview(_ plan: ApplyPlan, batch: SyncBatch, preview: SyncPreview) -> some View {
        scopeSummary("この計画の反映範囲", scope: plan.scope, safari: plan.safari, chrome: plan.chrome)
        if model.paused {
            recoveryIDs
            Label("承認するには、メニューの「再開して再取得」を実行し、最新のプレビューを作成してください。",
                  systemImage: "pause.circle").foregroundStyle(.orange)
        }
        if batch.initial {
            let paired = batch.items.filter { $0.excluded != true && $0.safariID != nil && $0.chromeID != nil }.count
            Text("初回同期 • 対応付け済み \(paired)件").font(.headline)
        }
        if plan.scope.ignore?.rules.isEmpty == false {
            if preview.excluded.isEmpty {
                Label("除外された項目はありません。", systemImage: "line.3.horizontal.decrease.circle")
                    .foregroundStyle(.secondary)
            } else {
                DisclosureGroup("除外された項目 (\(preview.excluded.count)件)") {
                    ForEach(preview.excluded) { item in
                        VStack(alignment: .leading, spacing: 3) {
                            Label("\(item.browser.label)  \(item.path.displayPath(for: item.browser))",
                                  systemImage: item.node.url == nil ? "folder" : "bookmark")
                            if let url = item.node.url { Text(url).font(.caption).foregroundStyle(.secondary) }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 4)
                        .textSelection(.enabled)
                    }
                }
            }
        }
        ForEach(Array(plan.held.enumerated()), id: \.offset) { _, reason in
            Label(reason, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
        }
        ForEach(preview.conflicts) { conflict in
            GroupBox {
                HStack(alignment: .top, spacing: 12) {
                    conflictOption(conflict, source: .safari)
                    conflictOption(conflict, source: .chrome)
                }
            } label: {
                HStack {
                    StatusBadge("競合", icon: "exclamationmark.triangle", color: .orange)
                    Text(conflict.id.kind.rawValue).font(.headline)
                    Spacer()
                    Text(conflict.choice.map { "\($0.label)側を採用" } ?? "選択が必要").foregroundStyle(.secondary)
                }
            }
        }
        if plan.held.isEmpty && !preview.hasUnresolvedConflicts {
            impact(preview.safariImpact, changes: batch.safariEdits, destination: .safari)
            impact(preview.chromeImpact, changes: batch.chromeEdits, destination: .chrome)
        }
        if !model.paused {
            if batch.initial {
                Text("初回同期が完了すると、削除や競合を含まない少数の変更は定期取得時に自動で反映されます。")
                    .foregroundStyle(.secondary)
            }
            if model.safariWritebackEnabled && (batch.initial || !batch.safariEdits.isEmpty) {
                Label("Safariに反映する変更があるときはSafariを終了し、Chromeは開いたままにしてください。",
                      systemImage: "info.circle").foregroundStyle(.secondary)
            }
        }
    }

    private func conflictOption(_ conflict: SyncConflict, source: BrowserSource) -> some View {
        let path = source == .safari ? conflict.safariPath.safariDisplayPath() : conflict.chromePath
        let value = source == .safari ? conflict.safariValue : conflict.chromeValue
        let selected = conflict.choice == source
        return VStack(alignment: .leading, spacing: 8) {
            Label(source.label, systemImage: selected ? "checkmark.circle.fill" : "circle")
                .font(.headline).foregroundStyle(selected ? Color.accentColor : .primary)
            VStack(alignment: .leading, spacing: 4) {
                Text(path).fontWeight(.medium)
                Text(value).foregroundStyle(.secondary)
            }.textSelection(.enabled)
            Button("\(source.label)を採用") { Task { await model.chooseConflict(conflict.id, browser: source) } }
                .disabled(!model.canPreviewSync || selected)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(selected ? Color.accentColor.opacity(0.12) : Color(nsColor: .controlBackgroundColor),
                    in: RoundedRectangle(cornerRadius: 8))
    }

    private func approvalBar(_ plan: ApplyPlan, batch: SyncBatch, preview: SyncPreview) -> some View {
        VStack(spacing: 0) {
            Divider()
            HStack(spacing: 20) {
                VStack(alignment: .leading, spacing: 6) {
                    if preview.hasUnresolvedConflicts {
                        Label("競合ごとに採用する内容を選んでください。", systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.orange)
                    } else if !plan.held.isEmpty {
                        Label("プレビューに表示された保留理由を確認してください。", systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.orange)
                    } else {
                        if batch.deletes {
                            Toggle("この計画に含まれる削除を承認する", isOn: $model.deletesApproved)
                                .toggleStyle(.checkbox)
                        }
                        if plan.requiresLargeApproval {
                            Toggle("大量変更の内訳を確認し、この計画に限って再承認する", isOn: $model.largeApproved)
                                .toggleStyle(.checkbox)
                        }
                        if !batch.deletes && !plan.requiresLargeApproval {
                            Text("承認後、次回のChrome取得で反映します。").foregroundStyle(.secondary)
                        }
                    }
                }
                Spacer()
                Button {
                    Task { await model.approveSync() }
                } label: {
                    Label("この計画を承認してバックアップを保存", systemImage: "checkmark.circle")
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(!model.canApproveSync)
            }.padding(.horizontal, 20).padding(.vertical, 10)
        }.background(.bar)
    }

    private func impact(_ impact: SyncImpact, changes: [SyncEdit], destination: BrowserSource) -> some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 8) {
                let percentage = impact.percentage?.formatted(.percent.precision(.fractionLength(0...2))) ?? "割合なし"
                Text("影響 \(impact.affected)項目 / 反映前の同期対象 \(impact.existing)項目 (\(percentage))")
                    .foregroundStyle(.secondary)
                if impact.reachesCountLimit { Text("再承認が必要: 影響が25項目以上").foregroundStyle(.orange) }
                if impact.reachesPercentageLimit { Text("再承認が必要: 影響が2項目以上かつ反映前の10%以上").foregroundStyle(.orange) }
                if impact.addsMultipleToEmptyFolder { Text("再承認が必要: 同期対象が0件の管理フォルダへの複数項目の追加").foregroundStyle(.orange) }
                if !changes.isEmpty {
                    ChangeSummary(kinds: changes.map(\.kind))
                    edits(changes, destination: destination)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        } label: {
            HStack {
                Text("\(destination.label)への反映").font(.headline)
                Spacer()
                Text(changes.isEmpty ? "変更なし" : "\(changes.count)操作").foregroundStyle(.secondary)
            }
        }
    }

    private func edits(_ changes: [SyncEdit], destination: BrowserSource) -> some View {
        ForEach(changes) { change in
            Divider()
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    ChangeBadge(change.kind)
                    Text(change.path).font(.headline).foregroundStyle(.primary)
                }
                if let move = change.movePaths {
                    Text("移動前の親フォルダ  \(move.before.displayPath(for: destination))")
                    Text("移動後の親フォルダ  \(move.after.displayPath(for: destination))")
                }
                if let before = change.before {
                    Text("前  \(before.title) • \(before.url ?? "フォルダ") • 位置 \(before.position + 1)")
                }
                if let after = change.after {
                    Text("後  \(after.title) • \(after.url ?? "フォルダ") • 位置 \(after.position + 1)")
                }
            }.font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
        }
    }

    @ViewBuilder private var recoveryIDs: some View {
        if let changes = model.recoveryIDChanges {
            if changes.isEmpty {
                Text("同期対象のIDは同期基準と一致しています。")
            } else {
                DisclosureGroup("同期基準とのIDの差 (\(changes.count)件)") {
                    ForEach(changes) { change in
                        let status = change.observed ? "基準にないID" : "再取得で見つからない基準ID"
                        VStack(alignment: .leading) {
                            Text("\(change.browser.label) • \(status) • \(change.title) • \(change.externalID)")
                            if let url = change.url { Text(url) }
                        }.font(.caption).textSelection(.enabled)
                    }
                }
            }
        } else {
            Text("初回同期の確定後に、同期対象のIDを同期基準と比較できます。")
        }
    }
}

private struct IgnoreRulesView: View {
    @ObservedObject var model: PreviewModel
    let rules: [SyncIgnoreRule]
    @State private var folder: [String] = []
    @State private var pattern = ""

    var body: some View {
        let paths = model.ignoreFolderPaths
        GroupBox("同期から除外") {
            VStack(alignment: .leading, spacing: 10) {
                if model.applyHistory.contains(where: { $0.status == "prepared" }) {
                    Text("承認済みの計画を完了するか中止すると、ルールを変更できます。")
                        .foregroundStyle(.secondary)
                }
                HStack {
                    Picker("サブフォルダ", selection: $folder) {
                        Text("フォルダを選択").tag([String]())
                        ForEach(paths, id: \.self) { path in
                            Text(SyncIgnoreRule.folder(path).label).tag(path)
                        }
                    }
                    Button("追加") {
                        Task { if await model.editIgnoreRule(.folder(folder), adding: true) { folder = [] } }
                    }
                    .disabled(!paths.contains(folder))
                    .accessibilityLabel("サブフォルダの除外ルールを追加")
                }
                HStack {
                    TextField("URL・ドメイン", text: $pattern, prompt: Text("*.example.com"))
                    Button("追加") {
                        Task { if await model.addIgnorePattern(pattern) { pattern = "" } }
                    }
                    .disabled(pattern.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .accessibilityLabel("URL・ドメインの除外ルールを追加")
                }
                ForEach(rules, id: \.self) { rule in
                    Divider()
                    HStack {
                        if case .folder = rule {
                            Label(rule.label, systemImage: "folder").textSelection(.enabled)
                        } else {
                            Label(rule.label, systemImage: "link").textSelection(.enabled)
                        }
                        Spacer()
                        Button("削除") { Task { await model.editIgnoreRule(rule, adding: false) } }
                            .accessibilityLabel("除外ルール \(rule.label) を削除")
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .disabled(!model.canEditIgnoreRules)
        }
    }
}

private struct ChangeSummary: View {
    let kinds: [ChangeKind]

    var body: some View {
        let counts = Dictionary(grouping: kinds, by: { $0 })
        HStack(spacing: 5) {
            ForEach(ChangeKind.allCases, id: \.self) { kind in
                if let count = counts[kind]?.count { ChangeBadge(kind, count: count) }
            }
        }
    }
}

private struct ChangeBadge: View {
    let kind: ChangeKind
    let count: Int?

    init(_ kind: ChangeKind, count: Int? = nil) {
        self.kind = kind
        self.count = count
    }

    var body: some View {
        let label = count.map { "\(kind.label) \($0)" } ?? kind.label
        switch kind {
        case .added: StatusBadge(label, icon: "plus.circle", color: .green)
        case .updated: StatusBadge(label, icon: "pencil.circle", color: .blue)
        case .moved: StatusBadge(label, icon: "arrow.right.circle", color: .purple)
        case .reordered: StatusBadge(label, icon: "arrow.up.arrow.down", color: .teal)
        case .deleted: StatusBadge(label, icon: "minus.circle", color: .red)
        }
    }
}

private struct StatusBadge: View {
    let title: String
    let icon: String
    let color: Color

    init(_ title: String, icon: String, color: Color) {
        self.title = title
        self.icon = icon
        self.color = color
    }

    var body: some View {
        Label {
            Text(title).foregroundStyle(.primary)
        } icon: {
            Image(systemName: icon).foregroundStyle(color)
        }
        .font(.caption.weight(.semibold))
        .padding(.horizontal, 7).padding(.vertical, 4)
        .background(color.opacity(0.15), in: Capsule())
        .fixedSize()
    }
}

private extension String {
    func displayPath(for source: BrowserSource) -> String {
        source == .safari ? safariDisplayPath() : self
    }

    func safariDisplayPath(quoted: Bool = false) -> String {
        for (key, title) in [("BookmarksBar", "お気に入り"), ("BookmarksMenu", "ブックマークメニュー")] {
            let root = quoted ? String(reflecting: key) : key
            if self == root || hasPrefix(root + " / ") {
                let name = quoted ? String(reflecting: title) : title
                return name + dropFirst(root.count)
            }
        }
        return self
    }
}

private struct UncertainCreateReview: View {
    @ObservedObject var model: PreviewModel
    let run: ApplyPlan
    let edit: SyncEdit
    let command: ChromeCommand
    @State private var finding = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("結果を確認できないChromeの作成").font(.headline)
            Text("Chrome  \(run.scope.chromePath)")
            UncertainCreateEvidence(path: edit.path, command: command)
            Text("Chromeで一時タイトルと対象項目を探し、見つかったか、どのように整理したかを記録してください。保留終了すると、新しいプレビューを承認するまで反映を止めます。")
            TextField("Chromeで確認した結果", text: $finding, axis: .vertical)
            Button("確認結果を記録して計画を保留終了") {
                Task { await model.closeUncertainCreate(runID: run.id, operationID: command.operationID, finding: finding) }
            }.disabled(model.busyApplying || finding.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
    }
}

private struct UncertainCreateEvidence: View {
    let path: String
    let command: ChromeCommand

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("対象項目 \(path)")
            if let url = command.url { Text(url) }
            Text("最後に確認できた段階 • Chrome拡張が作成の試行を記録")
            Text("操作ID \(command.operationID.uuidString)")
            Text("一時タイトル \(command.title)")
        }.font(.caption).textSelection(.enabled)
    }
}
