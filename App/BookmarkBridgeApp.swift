import SwiftUI

@main
struct BookmarkBridgeApp: App {
    @StateObject private var model = PreviewModel()
    var body: some Scene {
        MenuBarExtra("BookmarkBridge", systemImage: "book.closed") {
            MenuContent(model: model)
        }
        Window("ブックマーク比較と同期", id: "preview") {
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
            Button {
                openWindow(id: "preview")
                NSApp.activate(ignoringOtherApps: true)
            } label: {
                Label("比較と差分を開く", systemImage: "rectangle.split.2x1")
            }
            Button { Task { await model.refreshSafari() } } label: {
                Label("Safariを再取得", systemImage: "arrow.clockwise")
            }
            Button { Task { await model.setPaused(!model.paused) } } label: {
                Label(model.paused ? "再開して再取得" : "同期を一時停止",
                      systemImage: model.paused ? "play.circle" : "pause.circle")
            }
            .disabled(!model.canPause)
            Divider()
            Text(model.syncStatus)
            Text("Safari  \(model.safari.status)  •  Chrome  \(model.chrome.status)")
            if let lastSyncedAt = model.lastSyncedAt {
                Text("最終同期  \(lastSyncedAt.formatted(date: .abbreviated, time: .shortened))")
            }
            if let error = model.startupError { Text(error) }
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
