import Combine
import SwiftUI

@main
struct BookmarkBridgeApp: App {
    @StateObject private var model: PreviewModel
    private let accessGuide: AccessGuideWindowController

    // The guide must open from model state alone: a menu bar app has no view on screen at launch to call openWindow.
    init() {
        let model = PreviewModel()
        _model = StateObject(wrappedValue: model)
        accessGuide = AccessGuideWindowController(model: model)
    }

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
            if model.canShowAccessGuide {
                Button { model.requestAccessGuide() } label: {
                    Label("Allow Access to Safari Bookmarks", systemImage: "lock.shield")
                }
            }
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

@MainActor
private final class AccessGuideWindowController: NSObject, NSWindowDelegate {
    private let model: PreviewModel
    private var window: NSWindow?
    private var subscription: AnyCancellable?

    init(model: PreviewModel) {
        self.model = model
        super.init()
        // @Published emits before the value is stored, so react on the next turn when the model reads consistently.
        subscription = model.$showsAccessGuide.receive(on: DispatchQueue.main).sink { [weak self] shows in
            MainActor.assumeIsolated { self?.update(shows) }
        }
    }

    private func update(_ shows: Bool) {
        guard shows else { window?.close(); return }
        let window = window ?? makeWindow()
        self.window = window
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func makeWindow() -> NSWindow {
        let window = NSWindow(contentViewController: NSHostingController(rootView: AccessGuideView(model: model)))
        window.title = String(localized: "Allow Access to Safari Bookmarks")
        window.styleMask = [.titled, .closable]
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.center()
        return window
    }

    func windowWillClose(_ notification: Notification) {
        window = nil
        if model.showsAccessGuide { model.showsAccessGuide = false }
    }
}

private struct AccessGuideView: View {
    @ObservedObject var model: PreviewModel
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label("Allow Access to Safari Bookmarks", systemImage: "lock.shield")
                .font(.title2.weight(.semibold))
            Text("BookmarkBridge needs Full Disk Access to read Safari bookmarks.")
            VStack(alignment: .leading, spacing: 8) {
                Text("1. Open Full Disk Access in System Settings.")
                Text("2. Turn on BookmarkBridge in the list.")
                Text("3. If BookmarkBridge is not in the list, click the add button (+) and choose the app shown with Show in Finder.")
            }
            HStack {
                Button("Open Full Disk Access Settings") {
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_AllFiles")!)
                }
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL]) }
            }
            Divider()
            if model.accessGranted {
                Label("Access confirmed.", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
            } else {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Checking access…")
                }
            }
            VStack(alignment: .leading, spacing: 8) {
                Text("If access is not confirmed after you turn it on, restart BookmarkBridge.")
                    .foregroundStyle(.secondary)
                Button("Restart BookmarkBridge") { Task { await model.relaunch() } }
                    .disabled(model.relaunching)
                if let error = model.relaunchError { Text(error).foregroundStyle(.red) }
            }
        }
        .padding(24)
        .frame(width: 480, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .task {
            while !model.accessGranted {
                do { try await Task.sleep(for: .seconds(3)) } catch { return }
                await model.checkAccess()
            }
            // Leave the confirmation visible long enough to be read before the window closes itself.
            do { try await Task.sleep(for: .seconds(2)) } catch { return }
            model.showsAccessGuide = false
        }
    }
}
