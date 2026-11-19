import SwiftUI

struct PreviewView: View {
    @ObservedObject var model: PreviewModel
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("読み取り専用ブックマーク比較", systemImage: "eye")
                    .font(.title2.bold())
                Spacer()
                Button("Safariを再取得") { Task { await model.refreshSafari() } }
            }
            Text("ブラウザへは反映しません。各ブラウザの前回観測との変化と、両ブラウザ間の内容差を確認できます。")
                .foregroundStyle(.secondary)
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
