import Foundation

enum AcquisitionError: String, LocalizedError, Codable, Sendable {
    case malformed, empty, incomplete, changedDuringRead, invalidProfile, permissionDenied, transport
    var errorDescription: String? {
        switch self {
        case .malformed: return String(localized: "The bookmark data or hierarchy is invalid. Check the source and try again.")
        case .empty: return String(localized: "The input was empty. The previous read was kept and deletion checks were paused.")
        case .incomplete: return String(localized: "Unsupported items or missing protected roots were detected. Sync waits for a complete read.")
        case .changedDuringRead: return String(localized: "Safari data changed during the read. Read Safari again.")
        case .invalidProfile: return String(localized: "The Chrome profile key does not match. Check the app and extension settings.")
        case .permissionDenied: return String(localized: "Could not read Safari bookmarks. In System Settings, open Privacy & Security, then Full Disk Access. Check BookmarkBridge’s access and restart the app.")
        case .transport: return String(localized: "Could not communicate with Chrome. Check that the app is open and the Native Host is registered.")
        }
    }
}
