import AppKit
import ApplicationServices
import WebKit

private enum ProbeError: Error {
    case timedOut(String)
    case unexpected(String)
}

@main
@MainActor
struct SafariWriterProbe {
    static func main() async throws {
        NSApplication.shared.setActivationPolicy(.accessory)
        switch CommandLine.arguments.dropFirst() {
        case []:
            try await checkExtension()
            try await checkAccessibility()
        case ["--fixture"]:
            runFixture()
        default:
            throw ProbeError.unexpected("Usage: SafariWriterProbe")
        }
    }

    private static func checkExtension() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }

        try """
        {"manifest_version":3,"name":"Safari Writer probe","description":"Local probe","version":"1.0","permissions":["storage","bookmarks"]}
        """.write(to: directory.appendingPathComponent("manifest.json"), atomically: true, encoding: .utf8)
        try "<!doctype html><title>Safari Writer probe</title>".write(
            to: directory.appendingPathComponent("probe.html"), atomically: true, encoding: .utf8
        )
        let configuration = WKWebExtensionController.Configuration.nonPersistent()
        configuration.defaultWebsiteDataStore = .nonPersistent()
        let controller = WKWebExtensionController(configuration: configuration)
        let webExtension = try await WKWebExtension(resourceBaseURL: directory)
        let context = WKWebExtensionContext(for: webExtension)
        context.setPermissionStatus(.grantedExplicitly, for: .init(rawValue: "bookmarks"), expirationDate: nil)
        try controller.load(context)
        guard let webConfiguration = context.webViewConfiguration, !webConfiguration.websiteDataStore.isPersistent else {
            throw ProbeError.unexpected("Extension web view is unavailable or persistent")
        }

        let view = WKWebView(frame: .zero, configuration: webConfiguration)
        view.load(URLRequest(url: context.baseURL.appendingPathComponent("probe.html")))
        for _ in 0..<100 {
            try await Task.sleep(for: .milliseconds(50))
            if view.isLoading { continue }
            let result = try await view.evaluateJavaScript("""
            [location.protocol, document.title, typeof globalThis.browser?.runtime?.getManifest,
             typeof globalThis.browser?.bookmarks, typeof globalThis.chrome?.bookmarks].join(" | ")
            """)
            guard let result = result as? String,
                  result.hasPrefix("webkit-extension: | Safari Writer probe | function | ") else {
                throw ProbeError.unexpected("Extension page or positive control: \(String(describing: result))")
            }
            print("WebKit protocol | title | browser.runtime.getManifest | browser.bookmarks | chrome.bookmarks")
            print(result)
            let permissions = webExtension.requestedPermissions
            guard permissions.contains(.init(rawValue: "storage")) else {
                throw ProbeError.unexpected("Recognized permission positive control")
            }
            print("WebKit recognized bookmarks permission: \(permissions.contains(.init(rawValue: "bookmarks")))")
            return
        }
        throw ProbeError.timedOut("Extension page")
    }

    private static func checkAccessibility() async throws {
        guard AXIsProcessTrustedWithOptions(nil) else {
            print("AX skipped: the client lacks existing Accessibility permission")
            return
        }

        guard let executableURL = Bundle.main.executableURL else {
            throw ProbeError.unexpected("Could not locate the fixture executable")
        }
        let child = Process()
        child.executableURL = executableURL
        child.arguments = ["--fixture"]
        try child.run()
        defer {
            if child.isRunning { child.terminate() }
            child.waitUntilExit()
        }

        let target = AXUIElementCreateApplication(child.processIdentifier)
        _ = AXUIElementSetMessagingTimeout(target, 1)
        for _ in 0..<50 {
            guard child.isRunning else { throw ProbeError.unexpected("Fixture exited") }
            if let field = elements(target, kAXWindowsAttribute).flatMap({ elements($0, kAXChildrenAttribute) })
                .first(where: { attribute($0, kAXIdentifierAttribute) as? String == "safari-writer-synthetic-title" }) {
                guard attribute(field, kAXValueAttribute) as? String == "Sample title",
                      AXUIElementSetAttributeValue(field, kAXValueAttribute as CFString, "Updated sample title" as CFString) == .success,
                      attribute(field, kAXValueAttribute) as? String == "Updated sample title" else {
                    throw ProbeError.unexpected("Fixture field read, write or readback")
                }
                print("AX synthetic field: Sample title -> Updated sample title (verified by readback)")
                return
            }
            try await Task.sleep(for: .milliseconds(100))
        }
        throw ProbeError.timedOut("Synthetic AX text field")
    }

    private static func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else { return nil }
        return value
    }

    private static func elements(_ element: AXUIElement, _ name: String) -> [AXUIElement] {
        attribute(element, name) as? [AXUIElement] ?? []
    }

    private static func runFixture() {
        let window = NSPanel(
            contentRect: NSRect(x: 80, y: 80, width: 300, height: 90),
            styleMask: [.titled, .nonactivatingPanel], backing: .buffered, defer: false
        )
        window.title = "BookmarkBridge Safari Writer fixture"
        let field = NSTextField(frame: NSRect(x: 20, y: 30, width: 260, height: 24))
        field.stringValue = "Sample title"
        field.setAccessibilityIdentifier("safari-writer-synthetic-title")
        window.contentView?.addSubview(field)
        window.orderBack(nil)
        withExtendedLifetime(window) { NSApplication.shared.run() }
    }
}
