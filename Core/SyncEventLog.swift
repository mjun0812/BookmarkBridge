import Foundation
import GRDB
import OSLog

enum SyncLogReason: Codable, Equatable, Sendable {
    case acquisition(AcquisitionError), safariWrite(SafariWriteError)
    case activePlan, scopeApproval, scopeChanged, browserRead, chromeRejected
    case resultMismatch(BrowserSource?)
    case safariChanged, chromeChanged, uncertainCreate, writebackDisabled, folderUnavailable, outsideFolder
    case deleteApproval, largeApproval, firstApproval, rulesChanged, reviewClosed, extensionVersion
    case missingInstallation, applying, backupLimit, resultPending, bookmarkMismatch, waitingForChrome, startInExtension
    case superseded, missingFile, fileAccess, diskFull, database, service, other

    init(_ error: Error) {
        switch error {
        case let error as AcquisitionError: self = .acquisition(error)
        case let error as SafariWriteError: self = .safariWrite(error)
        case let error as ApplyError: self = error.logReason
        case is DecodingError: self = .acquisition(.malformed)
        case is DatabaseError: self = .database
        default:
            let failure = error as NSError
            switch (failure.domain, failure.code) {
            case (NSCocoaErrorDomain, NSFileNoSuchFileError),
                 (NSCocoaErrorDomain, NSFileReadNoSuchFileError): self = .missingFile
            case (NSCocoaErrorDomain, NSPropertyListReadCorruptError): self = .acquisition(.malformed)
            case (NSCocoaErrorDomain, NSFileReadNoPermissionError),
                 (NSCocoaErrorDomain, NSFileWriteNoPermissionError),
                 (NSPOSIXErrorDomain, Int(EACCES)), (NSPOSIXErrorDomain, Int(EPERM)): self = .fileAccess
            case (NSCocoaErrorDomain, NSFileWriteOutOfSpaceError): self = .diskFull
            case (NSCocoaErrorDomain, NSFileReadUnknownError), (NSCocoaErrorDomain, NSFileWriteUnknownError),
                 (NSPOSIXErrorDomain, _): self = .fileAccess
            default: self = .other
            }
        }
    }

    var label: String {
        switch self {
        case .acquisition(let error): return error.localizedDescription
        case .safariWrite(let error): return error.localizedDescription
        case .activePlan: return "承認済みの計画が残っています。"
        case .scopeApproval: return "管理フォルダの対応付けを承認してください。"
        case .scopeChanged: return "管理フォルダ、除外ルール、または計画が変わりました。"
        case .browserRead: return "Chrome拡張がブックマークを取得できませんでした。"
        case .chromeRejected: return "Chrome拡張が反映エラーを報告しました。"
        case .resultMismatch(let browser):
            return "\(browser.map { $0.label + "を" } ?? "")再取得した結果が計画と一致しません。"
        case .safariChanged: return "Safariの内容が計画作成後に変わりました。"
        case .chromeChanged: return "Chromeの内容が計画作成後に変わりました。"
        case .uncertainCreate: return "Chromeで作成の成否を確認できません。重複を防ぐため再送を停止しました。"
        case .writebackDisabled: return "Safariへの書き戻しが無効です。"
        case .folderUnavailable: return "管理フォルダまたは配下の項目が見つからないか、同期の対象にできません。"
        case .outsideFolder: return "同期項目が管理フォルダの外へ移動しました。"
        case .deleteApproval: return "プレビューで削除を承認してください。"
        case .largeApproval: return "プレビューで大量変更を承認してください。"
        case .firstApproval: return "初回同期のプレビューを承認してください。"
        case .rulesChanged: return "除外ルールが変わりました。新しいプレビューを承認してください。"
        case .reviewClosed: return "保留終了後のプレビューを承認してください。"
        case .extensionVersion: return "Chrome拡張を更新または再読み込みしてください。"
        case .missingInstallation: return "Chrome拡張のインストールIDがありません。"
        case .applying: return "反映処理の完了を待っています。"
        case .backupLimit: return "バックアップが容量の上限に達しました。"
        case .resultPending: return "書き込み結果の確認を待っています。"
        case .bookmarkMismatch: return "項目の対応付けをプレビューで確認してください。"
        case .waitingForChrome: return "Chromeの定期取得が途切れました。起動状態と拡張の接続を確認してください。"
        case .startInExtension: return "Chrome拡張の反映ボタンで開始してください。"
        case .superseded: return "取得や設定が更新されたため、処理結果を破棄しました。"
        case .missingFile: return "必要なファイルが見つかりません。"
        case .fileAccess: return "ファイルの読み書きに失敗しました。"
        case .diskFull: return "ディスクの空き容量が足りません。"
        case .database: return "ローカルデータベースの読み書きに失敗しました。"
        case .service: return "Chromeとの接続を受け付けるサービスを開始できませんでした。"
        case .other: return "処理に失敗しました。比較画面や操作記録で状態を確認してください。"
        }
    }
}

enum SyncLogPhase: String, Codable, Sendable {
    case create, finalize, update, move, delete

    var label: String {
        switch self {
        case .create: return "追加"
        case .finalize: return "正式タイトルへの更新"
        case .update: return "更新"
        case .move: return "移動・並び替え"
        case .delete: return "削除"
        }
    }
}

enum SyncLogEvent: Codable, Equatable, Sendable {
    case acquiring(BrowserSource)
    case acquired(BrowserSource, count: Int)
    case acquisitionReview(BrowserSource, removed: Int)
    case acquisitionConfirmed(BrowserSource)
    case foldersApproved
    case preview(safari: Int, chrome: Int)
    case conflict(unresolved: Int, held: Int)
    case approved
    case automaticPlan(safari: Int, chrome: Int)
    case applyingSafari(count: Int)
    case safariVerified(count: Int)
    case chromeCommand(SyncLogPhase?)
    case chromeVerified(SyncLogPhase?)
    case completed
    case legacyCompleted(held: Int)
    case held(SyncLogReason), applyFailed(SyncLogReason)
    case paused, resumed, cancelled, reviewClosed
    case error(Activity, SyncLogReason)

    enum Activity: String, Codable, Sendable {
        case safariAcquisition, chromeAcquisition
        case startup, preview, folderApproval, approval, sync, acquisitionConfirmation, cancel, closeReview, history

        var label: String {
            switch self {
            case .safariAcquisition: return "Safariの取得エラー"
            case .chromeAcquisition: return "Chromeの取得エラー"
            case .startup: return "サービスの開始エラー"
            case .preview: return "プレビューの作成エラー"
            case .folderApproval: return "管理フォルダの承認エラー"
            case .approval: return "同期計画の承認エラー"
            case .sync: return "同期エラー"
            case .acquisitionConfirmation: return "取得の確認エラー"
            case .cancel: return "計画の中止エラー"
            case .closeReview: return "計画の保留終了エラー"
            case .history: return "操作記録の読み込みエラー"
            }
        }
    }

    var text: (title: String, detail: String?) {
        switch self {
        case .acquiring(let browser): return ("\(browser.label)の取得を開始", nil)
        case .acquired(let browser, let count): return ("\(browser.label)の取得が完了", "取得した項目 \(count)件")
        case .acquisitionReview(let browser, let removed): return ("\(browser.label)の取得を保留", "前回から\(removed)件の消失を検出しました。")
        case .acquisitionConfirmed(let browser): return ("\(browser.label)の消失を確認", "取得前バックアップを保存しました。")
        case .foldersApproved: return ("管理フォルダの対応付けを承認", nil)
        case .preview(let safari, let chrome): return ("同期プレビューを作成", editCounts(safari, chrome))
        case .conflict(let unresolved, let held): return ("同期を保留", "未解決の競合 \(unresolved)件・対応付けの保留 \(held)件")
        case .approved: return ("同期計画を承認", "反映前バックアップを保存しました。")
        case .automaticPlan(let safari, let chrome): return ("自動反映の計画を作成", editCounts(safari, chrome))
        case .applyingSafari(let count): return ("Safariへの反映を開始", "変更 \(count)件")
        case .safariVerified(let count): return ("Safariへの反映を確認", "変更 \(count)件")
        case .chromeCommand(let phase): return ("Chromeへの反映指示を準備", phase?.label)
        case .chromeVerified(let phase): return ("Chromeへの反映を確認", phase?.label)
        case .completed: return ("両ブラウザでローカルの同期結果を確認", nil)
        case .legacyCompleted(let held): return ("Chromeで計画の結果を確認", "保留 \(held)件")
        case .held(let reason): return ("同期を保留", reason.label)
        case .applyFailed(let reason): return ("反映エラーで同期を保留", reason.label)
        case .paused: return ("同期を一時停止", nil)
        case .resumed: return ("同期を再開", nil)
        case .cancelled: return ("同期計画を中止", nil)
        case .reviewClosed: return ("同期計画を保留終了", "Chromeでの確認結果を操作記録に保存しました。")
        case .error(let activity, let reason): return (activity.label, reason.label)
        }
    }

    private func editCounts(_ safari: Int, _ chrome: Int) -> String {
        "変更 Safari \(safari)件・Chrome \(chrome)件"
    }
}

struct SyncLogEntry: Identifiable, Sendable {
    let id: Int64
    let date: Date
    let event: SyncLogEvent
    let planID: UUID?
}

struct SyncEventLog: Sendable {
    static let limit = 5_000
    let database: DatabaseQueue
    private let logger = Logger(subsystem: "com.mjun0812.BookmarkBridge", category: "sync-log")

    // Only typed events enter the log. Keep browser payloads and error messages in their existing paths.
    func record(_ event: SyncLogEvent, planID: UUID? = nil) {
        do {
            let payload = try JSONEncoder().encode(event)
            try database.write { db in
                try db.execute(sql: "INSERT INTO sync_events (date, event, planID) VALUES (?, ?, ?)",
                               arguments: [Date(), payload, planID?.uuidString])
                try db.execute(sql: "DELETE FROM sync_events WHERE id <= ?", arguments: [db.lastInsertedRowID - Int64(Self.limit)])
            }
        } catch {
            logger.error("Could not save sync event")
        }
    }

    func entries() throws -> [SyncLogEntry] {
        try database.read(Self.fetchEntries)
    }

    func updates() -> AsyncValueObservation<[SyncLogEntry]> {
        ValueObservation.tracking(Self.fetchEntries)
            .values(in: database, bufferingPolicy: .bufferingNewest(1))
    }

    private static func fetchEntries(_ db: Database) throws -> [SyncLogEntry] {
        let decoder = JSONDecoder()
        return try Row.fetchAll(db, sql: "SELECT id, date, event, planID FROM sync_events ORDER BY id DESC").map { row in
            SyncLogEntry(id: row["id"], date: row["date"], event: try decoder.decode(SyncLogEvent.self, from: row["event"]),
                         planID: (row["planID"] as String?).flatMap(UUID.init(uuidString:)))
        }
    }
}
