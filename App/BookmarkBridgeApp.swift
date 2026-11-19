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
        Text("比較・手動Chrome反映")
        Text("Safari: \(model.safari.status)")
        Text("Chrome: \(model.chrome.status)")
        if let error = model.startupError { Text(error) }
        Button("比較と差分を開く") { openWindow(id: "preview"); NSApp.activate(ignoringOtherApps: true) }
        Button("Safariを再取得") { Task { await model.refreshSafari() } }
        Text("Chromeは拡張から再取得")
        Divider()
        Button("終了") { model.stop(); NSApp.terminate(nil) }
    }
}
