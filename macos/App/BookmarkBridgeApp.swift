import Combine
import SwiftUI

enum AppAppearance: String {
    case system, light, dark
}

@main
struct BookmarkBridgeApp: App {
    @StateObject private var model: PreviewModel
    private let mainWindow: MainWindowController
    private let accessGuide: AccessGuideWindowController
    private let chromeExtensionGuide: ChromeExtensionGuideWindowController

    // Windows must open from model state alone: a menu bar app has no view on screen at launch to call openWindow.
    init() {
        let model = PreviewModel(chromeUserData: BridgePaths.chromeUserData, openChrome: ChromeLauncher.open)
        _model = StateObject(wrappedValue: model)
        mainWindow = MainWindowController(model: model)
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
    }
}

private struct PreviewRootView: View {
    @ObservedObject var model: PreviewModel
    @AppStorage("appearance", store: BridgePaths.defaults) private var appearance = AppAppearance.system

    var body: some View {
        // Leaves room for the sidebar at its widest beside both bookmark trees at their minimum width.
        PreviewView(model: model, appearance: $appearance)
            .frame(minWidth: 1040, minHeight: 700)
            .onChange(of: appearance, initial: true) {
                NSApp.appearance = switch appearance {
                case .system: nil
                case .light: NSAppearance(named: .aqua)
                case .dark: NSAppearance(named: .darkAqua)
                }
            }
    }
}

@MainActor
private final class MainWindowController: NSObject {
    private let model: PreviewModel
    private var window: NSWindow?
    private var subscription: AnyCancellable?

    init(model: PreviewModel) {
        self.model = model
        super.init()
        applySavedAppearance()
        subscription = model.$mainWindowRequestCount
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                MainActor.assumeIsolated { self?.show() }
            }
    }

    private func applySavedAppearance() {
        let saved = BridgePaths.defaults.string(forKey: "appearance").flatMap(AppAppearance.init(rawValue:)) ?? .system
        NSApp?.appearance = switch saved {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
    }

    private func show() {
        let window = window ?? makeWindow()
        self.window = window
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func makeWindow() -> NSWindow {
        let window = NSWindow(contentViewController: NSHostingController(rootView: PreviewRootView(model: model)))
        window.title = "BookmarkBridge"
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        window.toolbarStyle = .unified
        window.minSize = NSSize(width: 1040, height: 700)
        window.setContentSize(NSSize(width: 1200, height: 850))
        window.isReleasedWhenClosed = false
        window.center()
        window.setFrameAutosaveName("BookmarkBridgePreviewWindow")
        return window
    }
}

private struct MenuContent: View {
    @ObservedObject var model: PreviewModel
    var body: some View {
        if model.needsAttention {
            Button {
                model.performStatusLineAction()
                if !model.showsAccessGuide { model.requestMainWindow(page: model.page) }
            } label: {
                Label(model.statusLine, systemImage: "exclamationmark.triangle")
            }
        } else {
            Text(model.statusLine)
        }
        Divider()
        Button("Open BookmarkBridge") { model.requestMainWindow(page: .sync) }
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
    private var stepSubscription: AnyCancellable?
    private var showTask: Task<Void, Never>?
    private var trackingTask: Task<Void, Never>?
    private let state = ChromeGuideStepState()

    init(model: PreviewModel) {
        self.model = model
        super.init()
        subscription = model.$showsChromeExtensionGuide.receive(on: DispatchQueue.main).sink { [weak self] shows in
            MainActor.assumeIsolated { self?.update(shows) }
        }
        stepSubscription = state.$step.receive(on: DispatchQueue.main).sink { [weak self] _ in
            MainActor.assumeIsolated { self?.reposition(animated: true) }
        }
    }

    private func update(_ shows: Bool) {
        showTask?.cancel()
        showTask = nil
        guard shows else {
            trackingTask?.cancel()
            trackingTask = nil
            panel?.close()
            return
        }
        state.step = .openExtensions
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString("chrome://extensions", forType: .string)
        let panel = panel ?? makePanel()
        self.panel = panel
        showTask = Task { [weak self, weak panel] in
            await ChromeLauncher.activateChrome()
            do { try await Task.sleep(for: .milliseconds(300)) } catch { return }
            guard let self, let panel, !Task.isCancelled,
                  self.model.showsChromeExtensionGuide, self.panel === panel else { return }
            self.reposition(animated: false)
            panel.orderFrontRegardless()
        }
        startTracking()
    }

    private func makePanel() -> NSPanel {
        // Borderless floating callout that stays above Chrome without stealing focus while dragging.
        let view = ChromeExtensionGuideView(model: model, state: state) { [weak self] in
            self?.model.showsChromeExtensionGuide = false
        }
        let hosting = NSHostingController(rootView: view)
        let panel = NSPanel(contentViewController: hosting)
        panel.styleMask = [.borderless, .nonactivatingPanel]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .floating
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.isMovableByWindowBackground = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isReleasedWhenClosed = false
        panel.delegate = self
        return panel
    }

    private func startTracking() {
        trackingTask?.cancel()
        trackingTask = Task { [weak self] in
            var lastChromeFrame: CGRect?
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(400))
                guard let self, self.panel != nil else { return }
                let chromeFrame = ChromeWindowLocator.frontWindowFrame()
                if chromeFrame != lastChromeFrame {
                    lastChromeFrame = chromeFrame
                    self.reposition(animated: true)
                }
            }
        }
    }

    private func reposition(animated: Bool) {
        guard let panel else { return }
        panel.layoutIfNeeded()
        let size = panel.contentView?.fittingSize ?? CGSize(width: 340, height: 220)
        let target: CGRect
        if let chrome = ChromeWindowLocator.frontWindowFrame() {
            let origin: CGPoint
            switch state.step {
            case .openExtensions:
                // Directly below Chrome's address bar.
                origin = CGPoint(x: chrome.minX + min(260, max(40, chrome.width * 0.25)), y: chrome.maxY - 58 - size.height)
            case .developerMode:
                // Below Chrome's top-right Developer mode switch (accounting for optional bookmarks bar).
                origin = CGPoint(x: chrome.maxX - size.width - 12, y: chrome.maxY - 152 - size.height)
            case .loadFolder:
                // Near Chrome's top-left Load unpacked button and drop zone.
                origin = CGPoint(x: chrome.minX + 36, y: chrome.maxY - 188 - size.height)
            }
            target = clamped(CGRect(origin: origin, size: size), near: chrome)
        } else {
            let screen = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1280, height: 800)
            let origin = CGPoint(x: screen.midX - size.width / 2, y: screen.maxY - size.height - 80)
            target = CGRect(origin: origin, size: size)
        }
        panel.setFrame(target, display: true, animate: animated)
    }

    private func clamped(_ frame: CGRect, near anchor: CGRect) -> CGRect {
        let screen = NSScreen.screens.first(where: { $0.frame.intersects(anchor) })?.visibleFrame
            ?? NSScreen.main?.visibleFrame
            ?? frame
        let x = min(max(frame.origin.x, screen.minX + 12), screen.maxX - frame.width - 12)
        let y = min(max(frame.origin.y, screen.minY + 12), screen.maxY - frame.height - 12)
        return CGRect(origin: CGPoint(x: x, y: y), size: frame.size)
    }

    func windowWillClose(_ notification: Notification) {
        showTask?.cancel()
        showTask = nil
        trackingTask?.cancel()
        trackingTask = nil
        panel = nil
        if model.showsChromeExtensionGuide { model.showsChromeExtensionGuide = false }
    }
}

private enum ChromeGuideStep {
    case openExtensions
    case developerMode
    case loadFolder

    var label: LocalizedStringKey {
        switch self {
        case .openExtensions: "Step 1 of 3"
        case .developerMode: "Step 2 of 3"
        case .loadFolder: "Step 3 of 3"
        }
    }
}

@MainActor
private final class ChromeGuideStepState: ObservableObject {
    @Published var step: ChromeGuideStep = .openExtensions
}

private enum ChromeWindowLocator {
    static func frontWindowFrame() -> CGRect? {
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        guard let list = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else { return nil }
        let primaryHeight = NSScreen.screens.first?.frame.maxY ?? 0
        for info in list {
            guard (info[kCGWindowOwnerName as String] as? String) == "Google Chrome",
                  (info[kCGWindowLayer as String] as? Int) == 0,
                  let dict = info[kCGWindowBounds as String] as? NSDictionary,
                  let cgRect = CGRect(dictionaryRepresentation: dict),
                  cgRect.width >= 300, cgRect.height >= 200 else { continue }
            // Convert CG top-left coordinates to AppKit bottom-left coordinates.
            let nsY = primaryHeight - cgRect.origin.y - cgRect.height
            return CGRect(x: cgRect.origin.x, y: nsY, width: cgRect.width, height: cgRect.height)
        }
        return nil
    }
}

private struct CalloutPointer: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.midX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}

private struct ChromeExtensionGuideView: View {
    @ObservedObject var model: PreviewModel
    @ObservedObject var state: ChromeGuideStepState
    let onClose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                if state.step == .developerMode { Spacer() }
                CalloutPointer()
                    .fill(Color(nsColor: .windowBackgroundColor))
                    .frame(width: 18, height: 10)
                    .padding(.horizontal, 36)
                if state.step != .developerMode { Spacer() }
            }
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text(state.step.label)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button(action: onClose) {
                        Image(systemName: "xmark")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Close")
                }

                if model.hasChromeExtensionInstalled {
                    Label("Extension detected.", systemImage: "checkmark.circle.fill")
                        .font(.headline)
                        .foregroundStyle(.green)
                } else if state.step == .openExtensions {
                    Text("Open chrome://extensions")
                        .font(.headline)
                    Text("chrome://extensions has been copied. Press ⌘L, ⌘V, then Return in Chrome.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    HStack {
                        Button("Next") { state.step = .developerMode }
                            .buttonStyle(.borderedProminent)
                        CopyButton(label: "Copy URL", value: "chrome://extensions")
                    }
                } else if state.step == .developerMode {
                    Text("Turn on Developer mode")
                        .font(.headline)
                    Text("Turn on the Developer mode switch at the top right of the Chrome Extensions page.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    HStack {
                        Button("Next") { state.step = .loadFolder }
                            .buttonStyle(.borderedProminent)
                        Button("Back") { state.step = .openExtensions }
                            .buttonStyle(.borderless)
                    }
                } else {
                    Text("Drag the folder onto Chrome")
                        .font(.headline)
                    if let folder = BridgePaths.chromeExtensionFolder() {
                        HStack(spacing: 10) {
                            Image(systemName: "folder.fill").font(.title2).foregroundStyle(.blue)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(verbatim: folder.lastPathComponent).fontWeight(.medium)
                                Text("Drag onto the Extensions page").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
                        .contentShape(Rectangle())
                        .onDrag { NSItemProvider(object: folder as NSURL) }
                        HStack {
                            CopyButton(label: "Copy Path", value: folder.path)
                            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([folder]) }
                            Spacer()
                            Button("Back") { state.step = .developerMode }
                                .buttonStyle(.borderless)
                        }
                    } else {
                        Text("The extension folder was not found. For Homebrew, look for share/bookmarkbridge/ChromeExtension under your Homebrew prefix. For install.sh, look for ChromeExtension beside the app. For a source build, choose chrome/extension in the repository.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("Waiting for the extension in Chrome…")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .padding(16)
            .background(
                RoundedRectangle(cornerRadius: 12)
                    .fill(Color(nsColor: .windowBackgroundColor))
                    .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.separator, lineWidth: 1))
            )
        }
        .frame(width: 340, alignment: .leading)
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
        }
    }
}
