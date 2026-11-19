import SwiftUI

struct PreviewView: View {
    @ObservedObject var model: PreviewModel
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("ブックマーク比較とChrome反映", systemImage: "eye")
                    .font(.title2.bold())
                Spacer()
                Button("Safariを再取得") { Task { await model.refreshSafari() } }
            }
            Text("一覧と比較は読み取り専用です。Chromeへの反映は専用タブで承認します。")
                .foregroundStyle(.secondary)
            if model.paused { Text("一時停止中: メニューから再開すると両ブラウザを再取得します。").foregroundStyle(.orange) }
            if let error = model.startupError { Text(error).foregroundStyle(.red) }
            HStack {
                Text("Chromeプロファイルキー")
                TextField("chrome-default", text: $model.profileInput).frame(width: 200)
                Button("選択") { Task { await model.selectProfile() } }
                Text("Chromeの拡張でも同じキーを指定して再取得してください。")
                    .font(.caption).foregroundStyle(.secondary)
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
                ChromeApplyPane(model: model).tabItem { Text("Safari → Chrome") }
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
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(source.label).font(.title3.bold())
            Text(state.status).foregroundStyle(state.phase == .failed ? .red : .secondary)
            if let observation = state.observation {
                Text("\(observation.current.key.profile) • 最終観測 \(observation.current.observedAt.formatted(date: .numeric, time: .standard)) • \(observation.current.nodes.count)項目")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if let error = state.error { Text(error).foregroundStyle(.red).font(.callout).textSelection(.enabled) }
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

private struct ChromeApplyPane: View {
    @ObservedObject var model: PreviewModel
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("管理フォルダ内への追加とタイトル・URL更新").font(.headline)
                Text("移動・並び替え・削除は行いません。実データを両側で再取得し、通常のフォルダを選択してください。")
                if let source = model.safari.observation?.current, let target = model.chrome.observation?.current {
                    Picker("Safariの管理フォルダ", selection: $model.safariFolder) {
                        Text("選択してください").tag("")
                        ForEach(source.nodes.filter { $0.url == nil }) { node in Text(source.path(for: node)).tag(node.externalID) }
                    }
                    Picker("Chromeの管理フォルダ", selection: $model.chromeFolder) {
                        Text("選択してください").tag("")
                        ForEach(target.nodes.filter { $0.url == nil && !$0.protectedRoot && $0.unmodifiable != true }) { node in
                            Text(target.path(for: node)).tag(node.externalID)
                        }
                    }
                    Text("Safari: \(source.key.profile) / Chrome: \(target.key.profile)").textSelection(.enabled)
                }
                if let identity = model.installationID { Text("拡張インストール: \(identity.uuidString)").font(.caption).textSelection(.enabled) }
                Button("選択したフォルダ・プロファイルの対応付けを承認") { Task { await model.approveFolders() } }
                    .disabled(!model.canManage || model.safariFolder.isEmpty || model.chromeFolder.isEmpty)
                if let scope = model.scope {
                    Text("承認済み: \(scope.safariPath) → \(scope.chromePath)")
                    Text("Chrome: \(scope.chromeKey.profile) / 拡張: \(scope.installationID.uuidString)").font(.caption).textSelection(.enabled)
                }
                Button("反映プレビューを作成") { Task { await model.previewChromeApply() } }.disabled(!model.canManage)
                if let plan = model.applyPlan {
                    Text("追加・更新 \(plan.operations.count)件 / 保留 \(plan.held.count)件").font(.headline)
                    ForEach(plan.operations) { operation in
                        VStack(alignment: .leading) {
                            Text("\(operation.label): \(operation.path)")
                            if let before = operation.before { Text("前: \(before.title) • \(before.url ?? "フォルダ")").font(.caption) }
                            Text("後: \(operation.source.title) • \(operation.source.url ?? "フォルダ")").font(.caption)
                        }.textSelection(.enabled)
                    }
                    ForEach(Array(plan.held.enumerated()), id: \.offset) { _, reason in Text(reason).foregroundStyle(.orange) }
                    if plan.requiresLargeApproval {
                        Toggle("大量変更の件数を確認し、この計画に限って再承認する", isOn: $model.largeApproved)
                    }
                    Button("この追加・更新を承認してバックアップを保存") { Task { await model.approveChromeApply() } }
                        .disabled(!model.canManage || (plan.requiresLargeApproval && !model.largeApproved))
                }
                if let message = model.applyMessage { Text(message).textSelection(.enabled) }
                if model.applyHistory.contains(where: { $0.status == "prepared" }) {
                    Text("Chrome拡張の Apply approved plan を押すと、再取得・検証して反映します。")
                    Button("承認済みの反映を中止") { Task { await model.cancelChromeApply() } }.disabled(model.busyApplying)
                }
                Divider()
                Text("操作記録").font(.headline)
                Text("バックアップは通常30世代、スナップショット合計100 MiBまで保持します。未確定の証拠は削除しません。書き出したHTMLはブラウザの標準インポートで手動復旧できます。詳細はREADMEを確認してください。")
                ForEach(model.applyHistory) { run in
                    VStack(alignment: .leading, spacing: 3) {
                        Text("\(run.id.uuidString) • \(run.status)").font(.caption).textSelection(.enabled)
                        if let message = run.message { Text(message) }
                        Button("反映前バックアップを書き出す") { Task { await model.exportBackup(run.id) } }
                        ForEach(Array(run.held.enumerated()), id: \.offset) { _, reason in Text(reason).foregroundStyle(.orange) }
                        ForEach(run.operations) { operation in
                            Text("\(operation.label) • \(operation.status) • \(operation.path) • \(operation.id.uuidString)").font(.caption).textSelection(.enabled)
                        }
                    }
                }
            }.padding().frame(maxWidth: .infinity, alignment: .leading)
        }.task { await model.restoreApplyState() }
    }
}
