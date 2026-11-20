import SwiftUI

struct PreviewView: View {
    @ObservedObject var model: PreviewModel
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("ブックマークの比較と同期", systemImage: "eye")
                    .font(.title2.bold())
                Spacer()
                Button("Safariを再取得") { Task { await model.refreshSafari() } }
            }
            Text("一覧と比較は読み取り専用です。管理フォルダの同期は「同期」タブで設定します。")
                .foregroundStyle(.secondary)
            if model.paused { Text("一時停止中。再取得と同期プレビューで、書き込まずに変更を確認できます。").foregroundStyle(.orange) }
            if let error = model.startupError { Text(error).foregroundStyle(.red) }
            if model.sample {
                Text("サンプルモードで同梱のSafariとChromeのデータを表示しています。")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                HStack {
                    Text("Chromeプロファイルキー")
                    TextField("chrome-default", text: $model.profileInput).frame(width: 200)
                    Button("選択") { Task { await model.selectProfile() } }
                    Text("同期に使うChromeプロファイルの拡張でキーを「\(model.profile)」に設定し、「Read and send to app」を押してください。")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            TabView {
                HSplitView {
                    BrowserPane(source: .safari, state: model.safari)
                    BrowserPane(source: .chrome, state: model.chrome)
                }.tabItem { Text("階層一覧") }
                HSplitView {
                    ChangesPane(source: .safari, state: model.safari)
                    ChangesPane(source: .chrome, state: model.chrome)
                }.tabItem { Text("前回観測からの変化") }
                crossBrowser.tabItem { Text("ブラウザ間の内容差") }
                SyncPane(model: model).tabItem { Text("同期") }
            }
        }.padding(20)
    }

    @ViewBuilder private var crossBrowser: some View {
        if model.safari.canPreview, model.chrome.canPreview,
           let safari = model.safari.observation?.current, let chrome = model.chrome.observation?.current {
            let differences = CrossBrowserComparison.differences(safari: safari, chrome: chrome)
            VStack(alignment: .leading) {
                Text("全階層のパス・タイトル・URL・重複数を厳密比較します。ルート名の違いも差になります。")
                Text("項目の同一性や反映方向は推定しません。順序は階層一覧で確認できます。")
                    .foregroundStyle(.secondary)
                if differences.isEmpty { Text("内容の差はありません。") }
                List(differences) { item in
                    VStack(alignment: .leading) {
                        Text(item.path).font(.headline)
                        if let url = item.url { Text(url).font(.caption).textSelection(.enabled) }
                        Text("Safari: \(item.safariCount)件 / Chrome: \(item.chromeCount)件")
                    }
                }
            }.padding()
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
            Text(source.label).font(.title3.bold())
            Text(state.status).foregroundStyle(state.phase == .failed ? .red : .secondary)
            if let observation = state.observation {
                Text("\(observation.current.key.profile) • 最終観測 \(observation.current.observedAt.formatted(date: .numeric, time: .standard)) • \(observation.current.nodes.count)項目")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if let error = state.error { Text(error).foregroundStyle(.red).font(.callout).textSelection(.enabled) }
            if state.phase == .failed && state.needsFullDiskAccess {
                Button("フルディスクアクセスの設定を開く") {
                    openURL(URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_AllFiles")!)
                }
            }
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
                            Label(item.node.title.isEmpty ? source.label : item.node.title,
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
}

private struct ChangesPane: View {
    let source: BrowserSource
    let state: SourceViewState
    var body: some View {
        VStack(alignment: .leading) {
            SourceHeader(source: source, state: state)
            if state.canPreview, let observation = state.observation {
                Text("直前の正常取得 → 今回の正常取得").foregroundStyle(.secondary)
                if observation.changes.isEmpty { Text("変化なし (初回取得は比較の起点を保存)") }
                List(observation.changes) { change in
                    VStack(alignment: .leading, spacing: 5) {
                        Text(change.kind.label).font(.headline)
                        if let before = change.before {
                            Text("前: \(observation.previous.path(for: before)) [\(before.position + 1)]")
                            if let url = before.url { Text(url).font(.caption).textSelection(.enabled) }
                        }
                        if let after = change.after {
                            Text("後: \(observation.current.path(for: after)) [\(after.position + 1)]")
                            if let url = after.url { Text(url).font(.caption).textSelection(.enabled) }
                        }
                    }.padding(.vertical, 4)
                }
            } else {
                Text("取得が完了するまで変化のプレビューを停止します。")
                Spacer()
            }
        }.padding().frame(minWidth: 380, maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

private struct SyncPane: View {
    @ObservedObject var model: PreviewModel
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if model.safariWritebackEnabled {
                    Text("Safariへの反映時はSafariを終了してください。")
                }
                ForEach(BrowserSource.allCases, id: \.self) { browser in
                    if let pending = model.pendingDrop(for: browser) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("\(browser.label)で前回の取得から\(pending.drop.removedIDs.count)件減少しました。").foregroundStyle(.orange)
                            if let count = pending.drop.managedRemovalCount(scope: model.scope, installationID: pending.installationID) {
                                Text("管理フォルダに影響する消失は\(count)件です。")
                            } else {
                                Text("この取得に対応する管理フォルダは未承認です。")
                            }
                            Button("意図した削除として確認し、取得前バックアップを保存") {
                                Task { await model.confirmDrop(for: browser, id: pending.drop.id) }
                            }.disabled(model.busyApplying)
                        }
                    }
                }
                if let source = model.safari.observation?.current, let target = model.chrome.observation?.current {
                    Group {
                        Picker("Safariの管理フォルダ", selection: $model.safariFolder) {
                            Text("選択してください").tag("")
                            ForEach(source.nodes.filter { $0.url == nil && !$0.protectedRoot }) { node in Text(source.path(for: node)).tag(node.externalID) }
                        }
                        Picker("Chromeの管理フォルダ", selection: $model.chromeFolder) {
                            Text("選択してください").tag("")
                            ForEach(target.nodes.filter { $0.url == nil && !$0.protectedRoot && $0.unmodifiable != true }) { node in
                                Text(target.path(for: node)).tag(node.externalID)
                            }
                        }
                    }.disabled(model.sample || model.busyApplying || model.previewingSync)
                    Text("Safari: \(source.key.profile) / Chrome: \(target.key.profile)").textSelection(.enabled)
                }
                if let identity = model.installationID { Text("拡張インストール: \(identity.uuidString)").font(.caption).textSelection(.enabled) }
                if model.sample {
                    Text("サンプルモードでは同梱データの一覧と比較を確認できます。管理フォルダの承認、同期プレビュー、競合の解決、操作記録の確認には通常モードでの接続が必要です。")
                        .foregroundStyle(.secondary)
                }
                Button("選択したフォルダ・プロファイルの対応付けを承認") { Task { await model.approveFolders() } }
                    .disabled(!model.canReviewSync || model.previewingSync || model.safariFolder.isEmpty || model.chromeFolder.isEmpty)
                if let scope = model.scope {
                    scopeSummary("承認済みの管理フォルダ", scope: scope, safari: model.safari.observation?.current,
                                 chrome: model.installationID == scope.installationID ? model.chrome.observation?.current : nil)
                    Text("承認済みの拡張: \(scope.installationID.uuidString)").font(.caption).textSelection(.enabled)
                }
                if model.canReviewSync && !model.selectionMatchesScope {
                    Text("同期プレビューを作るには、選択した管理フォルダとChromeプロファイルの対応付けを承認してください。")
                        .foregroundStyle(.secondary)
                }
                Button("同期プレビューを作成") { Task { await model.previewSync() } }.disabled(!model.canPreviewSync)
                if let plan = model.applyPlan, let batch = plan.sync, let preview = batch.preview {
                    syncPreview(plan, batch: batch, preview: preview)
                }
                if let message = model.applyMessage { Text(message).textSelection(.enabled) }
                if let active = model.applyHistory.first(where: { $0.status == "prepared" }) {
                    if let batch = active.sync, batch.uncertainCreateAttempt != nil, let command = batch.chromePending {
                        UncertainCreateReview(model: model, run: active, edit: batch.chromeEdits[batch.chromeIndex], command: command)
                            .id(command.operationID)
                    } else {
                        if active.sync == nil { Text("Chrome拡張の Check and apply sync を押すと、承認済みの計画を再開します。") }
                        else { Text("承認済みの同期計画は次回のChrome取得時に処理されます。") }
                        Button("承認済みの反映を中止") { Task { await model.cancelSync() } }.disabled(model.busyApplying)
                    }
                }
                Divider()
                Text("操作記録").font(.headline)
                Text("バックアップは通常30世代、スナップショット合計100 MiBまで保持します。未確定の証拠は保持します。")
                ForEach(model.applyHistory) { run in
                    VStack(alignment: .leading, spacing: 5) {
                        Text(run.backupObservedAt.map { "反映前 \($0.formatted(date: .numeric, time: .standard))" } ?? "反映前バックアップ")
                            .font(.headline)
                        Text("Safari  \(run.scope.safariPath)").textSelection(.enabled)
                        Text("Chrome  \(run.scope.chromePath) (\(run.scope.chromeKey.profile))").textSelection(.enabled)
                        if let batch = run.sync {
                            changeCounts(batch.safariEdits, destination: .safari)
                            changeCounts(batch.chromeEdits, destination: .chrome)
                        } else {
                            let adds = run.operations.filter { $0.before == nil }.count
                            Text("Chrome • 追加 \(adds)件、更新 \(run.operations.count - adds)件").font(.caption)
                        }
                        if let message = run.message { Text(message) }
                        HStack {
                            Button("管理フォルダのHTMLを書き出す") { Task { await model.exportBackup(run.id, managedOnly: true) } }
                            Button("全階層と操作記録を書き出す") { Task { await model.exportBackup(run.id) } }
                        }
                        DisclosureGroup("操作の詳細") {
                            ForEach(Array(run.held.enumerated()), id: \.offset) { _, reason in Text(reason).foregroundStyle(.orange) }
                            if let batch = run.sync {
                                if let review = run.createReview, let command = batch.chromePending {
                                    UncertainCreateEvidence(path: batch.chromeEdits[batch.chromeIndex].path, command: command)
                                    Text("確認日時 \(review.recordedAt.formatted(date: .numeric, time: .standard))").font(.caption)
                                    Text(review.finding).textSelection(.enabled)
                                }
                                let safariStatus = batch.safariEdits.isEmpty || batch.safariVerified ? "確認済み" : "確認待ち"
                                Text("Safari \(batch.safariEdits.count)件 \(safariStatus) / Chrome \(batch.chromeIndex)/\(batch.chromeEdits.count)件").font(.caption)
                                edits(batch.safariEdits, destination: .safari)
                                edits(batch.chromeEdits, destination: .chrome)
                            }
                            ForEach(run.operations) { operation in
                                Text("\(operation.label) • \(operation.status) • \(operation.path) • \(operation.id.uuidString)").font(.caption).textSelection(.enabled)
                            }
                            Text("計画ID \(run.id.uuidString)").font(.caption).textSelection(.enabled)
                        }
                    }
                }
            }.padding().frame(maxWidth: .infinity, alignment: .leading)
        }.task { await model.restoreApplyState() }
    }

    @ViewBuilder private var recoveryIDs: some View {
        if let changes = model.recoveryIDChanges {
            if changes.isEmpty {
                Text("管理フォルダ内のIDは同期基準と一致しています。")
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
            Text("初回同期の確定後に、管理フォルダ内のIDを同期基準と照合できます。")
        }
    }

    private func changeCounts(_ changes: [SyncEdit], destination: BrowserSource) -> some View {
        let counts = Dictionary(grouping: changes, by: \.kind)
        let summary = ChangeKind.allCases.compactMap { kind in counts[kind].map { "\(kind.label) \($0.count)件" } }
        return Text("\(destination.label) • \(summary.isEmpty ? "変更なし" : summary.joined(separator: "、"))").font(.caption)
    }

    private func scopeSummary(_ title: String, scope: ManagedScope, safari: BrowserSnapshot?, chrome: BrowserSnapshot?) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.headline)
            Text("Safari: \(scopePath(safari, key: scope.safariKey, root: scope.safariRoot, saved: scope.safariPath))")
            Text("Chrome (\(scope.chromeKey.profile)): \(scopePath(chrome, key: scope.chromeKey, root: scope.chromeRoot, saved: scope.chromePath))")
        }.textSelection(.enabled)
    }

    private func scopePath(_ snapshot: BrowserSnapshot?, key: SourceKey, root: String, saved: String) -> String {
        guard let snapshot, snapshot.key == key, let folder = snapshot.nodes.first(where: { $0.externalID == root }) else { return saved }
        return snapshot.path(for: folder)
    }

    @ViewBuilder
    private func syncPreview(_ plan: ApplyPlan, batch: SyncBatch, preview: SyncPreview) -> some View {
        if model.paused {
            recoveryIDs
            Text("承認するには、メニューの「再開して再取得」を実行し、最新のプレビューを作成してください。").font(.caption)
        }
        if batch.initial {
            let paired = batch.items.filter { $0.safariID != nil && $0.chromeID != nil }.count
            Text("初回同期 • 対応付け済み \(paired)件").font(.headline)
        }
        ForEach(Array(plan.held.enumerated()), id: \.offset) { _, reason in Text(reason).foregroundStyle(.orange) }
        ForEach(preview.conflicts) { conflict in
            VStack(alignment: .leading, spacing: 4) {
                Text(conflict.id.kind.rawValue).font(.headline)
                Text("Safari: \(conflict.safariPath)").bold()
                Text(conflict.safariValue)
                Text("Chrome: \(conflict.chromePath)").bold()
                Text(conflict.chromeValue)
                HStack {
                    Button("Safariを採用") { Task { await model.chooseConflict(conflict.id, browser: .safari) } }
                    Button("Chromeを採用") { Task { await model.chooseConflict(conflict.id, browser: .chrome) } }
                    Text(conflict.choice.map { "選択: \($0.label)" } ?? "未選択").foregroundStyle(.secondary)
                }.disabled(!model.canPreviewSync)
            }.textSelection(.enabled)
        }
        if plan.held.isEmpty && !preview.hasUnresolvedConflicts {
            impact(preview.safariImpact, operations: batch.safariEdits.count, destination: .safari)
            edits(batch.safariEdits, destination: .safari, showHeading: false)
            impact(preview.chromeImpact, operations: batch.chromeEdits.count, destination: .chrome)
            edits(batch.chromeEdits, destination: .chrome, showHeading: false)
        }
        scopeSummary("この計画の反映範囲", scope: plan.scope, safari: plan.safari, chrome: plan.chrome)
        if !model.paused {
            if plan.held.isEmpty && !preview.hasUnresolvedConflicts {
                if batch.deletes { Toggle("この計画に含まれる削除を承認する", isOn: $model.deletesApproved) }
                if plan.requiresLargeApproval {
                    Toggle("大量変更の内訳を確認し、この計画に限って再承認する", isOn: $model.largeApproved)
                }
            }
            if batch.initial {
                Text("初回同期が完了すると、削除や競合を含まない少数の変更は定期取得時に自動で反映されます。Chromeを開いたままにし、Safariに反映する変更があるときはSafariを終了してください。次の定期取得を待つか、Chrome拡張の Check and apply sync を押してください。")
            }
            Button("この計画を承認してバックアップを保存") { Task { await model.approveSync() } }
                .disabled(!model.canApproveSync)
        }
    }

    private func impact(_ impact: SyncImpact, operations: Int, destination: BrowserSource) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("\(destination.label)への反映 \(operations)操作").font(.headline)
            let percentage = impact.percentage?.formatted(.percent.precision(.fractionLength(0...2))) ?? "割合なし"
            Text("影響 \(impact.affected)項目 / 反映前 \(impact.existing)項目 (\(percentage))")
            if impact.reachesCountLimit { Text("再承認が必要: 影響が25項目以上").foregroundStyle(.orange) }
            if impact.reachesPercentageLimit { Text("再承認が必要: 影響が2項目以上かつ反映前の10%以上").foregroundStyle(.orange) }
            if impact.addsMultipleToEmptyFolder { Text("再承認が必要: 空の管理フォルダへの複数項目の追加").foregroundStyle(.orange) }
        }
    }

    @ViewBuilder
    private func edits(_ changes: [SyncEdit], destination: BrowserSource, showHeading: Bool = true) -> some View {
        if !changes.isEmpty {
            if showHeading { Text("\(destination.label)への反映 \(changes.count)件").font(.headline) }
            ForEach(changes) { change in
                VStack(alignment: .leading) {
                    Text("\(change.kind.label) • \(change.path)")
                    if let move = change.movePaths {
                        Text("移動前の親フォルダ: \(move.before)").font(.caption)
                        Text("移動後の親フォルダ: \(move.after)").font(.caption)
                    }
                    if let before = change.before {
                        Text("前  \(before.title) • \(before.url ?? "フォルダ") • 位置 \(before.position + 1)").font(.caption)
                    }
                    if let after = change.after {
                        Text("後  \(after.title) • \(after.url ?? "フォルダ") • 位置 \(after.position + 1)").font(.caption)
                    }
                }.textSelection(.enabled)
            }
        }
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
            Text("Chrome  \(run.scope.chromePath) (\(run.scope.chromeKey.profile))")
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
