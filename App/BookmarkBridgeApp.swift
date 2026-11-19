import SwiftUI

@main
struct BookmarkBridgeApp: App {
    @StateObject private var model = PreviewModel()
    var body: some Scene {
        MenuBarExtra("BookmarkBridge", systemImage: "book.closed") {
            MenuContent(model: model)
        }
        Window("ブックマーク比較", id: "preview") {
            PreviewView(model: model)
                .frame(minWidth: 1040, minHeight: 700)
        }
        .defaultSize(width: 1200, height: 850)
    }
}

private struct MenuContent: View {
    @ObservedObject var model: PreviewModel
    @Environment(\.openWindow) private var openWindow
    var body: some View {
        Group {
            Text(model.paused ? "一時停止中" : "定期確認・承認済み反映の再開")
            Text("Safari: \(model.safari.status)")
            Text("Chrome: \(model.chrome.status)")
            if let error = model.startupError { Text(error) }
            Button("比較と差分を開く") { openWindow(id: "preview"); NSApp.activate(ignoringOtherApps: true) }
            Button("Safariを再取得") { Task { await model.refreshSafari() } }
            Text("Chromeは拡張が約2分ごとに再取得")
            Button(model.paused ? "再開して再取得" : "同期を一時停止") { Task { await model.setPaused(!model.paused) } }
                .disabled(!model.canPause)
            Divider()
            Toggle("ログイン時に起動", isOn: Binding(get: { model.loginEnabled }, set: { value in Task { await model.setLoginEnabled(value) } }))
                .disabled(!model.canSetLogin)
            Text(model.loginDescription)
            if let error = model.loginError { Text(error) }
            Button("ログイン項目のシステム設定") { model.openLoginSettings() }
                .disabled(!model.canSetLogin)
            Divider()
            Button("終了") { model.stop(); NSApp.terminate(nil) }
        }.onAppear { model.refreshLoginStatus() }
    }
}
