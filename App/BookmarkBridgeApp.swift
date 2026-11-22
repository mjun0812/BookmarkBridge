import SwiftUI

@main
struct BookmarkBridgeApp: App {
    @StateObject private var model = PreviewModel()
    var body: some Scene {
        MenuBarExtra("BookmarkBridge", systemImage: "book.closed") {
            MenuContent(model: model)
        }
        Window("Compare and Sync Bookmarks", id: "preview") {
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
                Label("Open Comparison", systemImage: "rectangle.split.2x1")
            }
            Button { Task { await model.refreshSafari() } } label: {
                Label("Refresh Safari", systemImage: "arrow.clockwise")
            }
            Button { Task { await model.setPaused(!model.paused) } } label: {
                Label(model.paused ? String(localized: "Resume and Refresh") : String(localized: "Pause Sync"),
                      systemImage: model.paused ? "play.circle" : "pause.circle")
            }
            .disabled(!model.canPause)
            Divider()
            Text(model.syncStatus)
            Text("Safari  \(model.safari.status)  •  Chrome  \(model.chrome.status)")
            if let lastSyncedAt = model.lastSyncedAt {
                Text("Last sync  \(lastSyncedAt.formatted(date: .abbreviated, time: .shortened))")
            }
            if let error = model.startupError { Text(error) }
            Divider()
            Toggle("Open at Login", isOn: Binding(get: { model.loginEnabled }, set: { value in Task { await model.setLoginEnabled(value) } }))
                .disabled(!model.canSetLogin)
            Text(model.loginDescription)
            if let error = model.loginError { Text(error) }
            Button("Open Login Items Settings") { model.openLoginSettings() }
                .disabled(!model.canSetLogin)
            Divider()
            Button("Quit") { model.stop(); NSApp.terminate(nil) }
        }.onAppear { model.refreshLoginStatus() }
    }
}
