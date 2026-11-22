import Foundation

enum AcquisitionError: String, LocalizedError, Codable, Sendable {
    case malformed, empty, incomplete, changedDuringRead, invalidProfile, permissionDenied, transport
    var errorDescription: String? {
        switch self {
        case .malformed: return "入力の形式または階層が不正です。元データを確認して再取得してください。"
        case .empty: return "空の入力を拒否しました。直前の観測を保持し、削除差分を停止しています。"
        case .incomplete: return "未対応項目または保護ルートの欠落を検出しました。差分を停止しています。"
        case .changedDuringRead: return "読み取り中にSafariのデータが変化しました。再取得してください。"
        case .invalidProfile: return "Chromeのプロファイルキーが一致しません。アプリと拡張の設定を確認してください。"
        case .permissionDenied: return "Safariを読み取れません。システム設定 > プライバシーとセキュリティ > フルディスクアクセスでBookmarkBridgeの許可を確認し、アプリを再起動してください。"
        case .transport: return "Chromeの通信に失敗しました。アプリの起動とNative Hostの登録を確認してください。"
        }
    }
}
