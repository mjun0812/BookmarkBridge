import Combine
import SwiftUI

enum AppAppearance: String {
    case system, light, dark
}

@main
struct BookmarkBridgeApp: App {
    @StateObject private var model: PreviewModel
    @AppStorage("appearance", store: BridgePaths.defaults) private var appearance = AppAppearance.system
    private let accessGuide: AccessGuideWindowController
    private let chromeExtensionGuide: ChromeExtensionGuideWindowController

    // The guide must open from model state alone: a menu bar app has no view on screen at launch to call openWindow.
    init() {
        let model = PreviewModel(chromeUserData: BridgePaths.chromeUserData, openChrome: ChromeLauncher.open)
        _model = StateObject(wrappedValue: model)
        accessGuide = AccessGuideWindowController(model: model)
        chromeExtensionGuide = ChromeExtensionGuideWindowController(model: model)
    }

    var body: some Scene {
        MenuBarExtra {
            MenuContent(model: model)
        } label: {
            // A menu bar extra draws a single symbol, so the warning symbol replaces the bookmarks while something needs the person.
            Label {
                Text("BookmarkBridge")
            } icon: {
                model.needsAttention ? Image(systemName: "exclamationmark.triangle") : Image(.menuBarIcon)
            }
        }
        Window("BookmarkBridge", id: "preview") {
            // Leaves room for the sidebar at its widest beside both bookmark trees at their minimum width.
            PreviewView(model: model, appearance: $appearance)
                .frame(minWidth: 1040, minHeight: 700)
        }
        .defaultSize(width: 1200, height: 850)
        .onChange(of: appearance, initial: true) {
            NSApp.appearance = switch appearance {
            case .system: nil
            case .light: NSAppearance(named: .aqua)
            case .dark: NSAppearance(named: .darkAqua)
            }
        }
    }
}

private struct MenuContent: View {
    @ObservedObject var model: PreviewModel
    @Environment(\.openWindow) private var openWindow
    var body: some View {
        if model.needsAttention {
            Button {
                model.performStatusLineAction()
                if !model.showsAccessGuide { openMainWindow() }
            } label: {
                Label(model.statusLine, systemImage: "exclamationmark.triangle")
            }
        } else {
            Text(model.statusLine)
        }
        Divider()
        Button("Open BookmarkBridge") { openSyncPage() }
        if model.canRequestSafariQuit {
            Button("Quit Safari…") { model.confirmSafariQuit() }
        }
        Button("Sync Now") { Task { await model.syncNow() } }
            .disabled(!model.canSyncNow)
        if model.paused {
            Button("Resume Sync") { Task { await model.setSyncOn(true) } }
                .disabled(!model.canToggleSync)
        } else if model.syncStarted {
            // Before the first sync starts there is nothing to pause, and Open BookmarkBridge already leads to its review.
            Button("Pause Sync") { Task { await model.setSyncOn(false) } }
                .disabled(!model.canToggleSync)
        }
        Divider()
        Button("Quit") { model.stop(); NSApp.terminate(nil) }
    }

    private func openSyncPage() {
        model.page = .sync
        openMainWindow()
    }

    private func openMainWindow() {
        openWindow(id: "preview")
        NSApp.activate(ignoringOtherApps: true)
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

@MainActor
private final class ChromeExtensionGuideWindowController: NSObject, NSWindowDelegate {
    private let model: PreviewModel
    private var panel: NSPanel?
    private var subscription: AnyCancellable?

    init(model: PreviewModel) {
        self.model = model
        super.init()
        subscription = model.$showsChromeExtensionGuide.receive(on: DispatchQueue.main).sink { [weak self] shows in
            MainActor.assumeIsolated { self?.update(shows) }
        }
    }

    private func update(_ shows: Bool) {
        guard shows else { panel?.close(); return }
        let panel = panel ?? makePanel()
        self.panel = panel
        panel.orderFrontRegardless()
        NSApp.activate(ignoringOtherApps: true)
    }

    private func makePanel() -> NSPanel {
        // Stays above Chrome while the person drags the ChromeExtension folder onto chrome://extensions.
        let panel = NSPanel(contentViewController: NSHostingController(rootView: ChromeExtensionGuideView(model: model)))
        panel.title = String(localized: "Add the extension to Chrome")
        panel.styleMask = [.titled, .closable]
        panel.level = .floating
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isReleasedWhenClosed = false
        panel.delegate = self
        panel.center()
        return panel
    }

    func windowWillClose(_ notification: Notification) {
        panel = nil
        if model.showsChromeExtensionGuide { model.showsChromeExtensionGuide = false }
    }
}

private struct ChromeExtensionGuideView: View {
    @ObservedObject var model: PreviewModel
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label("Add the extension to Chrome", systemImage: "puzzlepiece.extension")
                .font(.title2.weight(.semibold))
            ChromeExtensionSetup()
            Divider()
            if model.hasChromeExtensionInstalled {
                Label("Extension detected.", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
            } else {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Waiting for the extension in Chrome…")
                }
            }
        }
        .padding(24)
        .frame(width: 480, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .task {
            while !model.hasChromeExtensionInstalled {
                do { try await Task.sleep(for: .seconds(2)) } catch { return }
                await model.refreshChromeProfiles()
            }
            do { try await Task.sleep(for: .seconds(2)) } catch { return }
            model.showsChromeExtensionGuide = false
        }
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
                if model.restoringSafariAccess {
                    Text("2. Turn BookmarkBridge off and back on. You may need to do this after an update.")
                    Text("3. If needed, remove the old entry with − and add this app again with +.")
                } else {
                    Text("2. Turn on BookmarkBridge in the list.")
                    Text("3. If BookmarkBridge is missing, click + to add this app.")
                }
            }
            HStack {
                Button("Open Full Disk Access Settings") {
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_AllFiles")!)
                }
                .buttonStyle(.borderedProminent)
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL]) }
            }
            HStack {
                CopyButton(label: "Copy App Path", value: Bundle.main.bundleURL.path)
                Text("After clicking +, press ⇧⌘G and paste the path.").font(.callout).foregroundStyle(.secondary)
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
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await model.checkAccess() }
        }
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
