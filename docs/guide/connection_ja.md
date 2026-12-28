# Chrome接続とデータ保存

[English](connection.md)

BookmarkBridgeとChrome拡張機能の通信方式、プロファイルの検出、およびデータの保存先をまとめます。
拡張機能の導入手順は[Chromeと接続する](chrome_ja.md)を、接続できない場合は[同期が進まないとき](troubleshooting_ja.md)を参照してください。

Mac内での各コンポーネントとデータ保存先の構成は次のとおりです。

![Chrome拡張機能、Native Host、BookmarkBridge、Safari、ローカル保存の構成](../assets/architecture.svg#ja)

## Chromeへの登録

BookmarkBridgeは一度に1つのChromeプロファイルを扱います。拡張機能はChrome 134以降が必要で、拡張IDは`hgimejephbekmgjfehlmgafofnamihog`、Native Messagingのホスト名は`com.mjun0812.bookmarkbridge`です。

アプリは`~/Applications`か`/Applications`の下から起動するたびに、通常版Google Chromeのユーザー単位の場所`~/Library/Application Support/Google/Chrome/NativeMessagingHosts/com.mjun0812.bookmarkbridge.json`へ自分を登録します。このファイルは起動したアプリ内のNative Host(`BookmarkBridge.app/Contents/MacOS/BookmarkBridgeNativeHost`)を指し、`allowed_origins`にはこのIDの拡張機能だけを入れます。

同じ内容がすでにあれば書き直さず、異なる場合だけ置き換えます。Chromeは拡張機能が連絡するたびに登録を読むため、Chromeを再起動しなくても次の連絡でつながります。

## 読み取りと通信

Chrome拡張機能は`getTree()`でブックマークを取得し、Native Hostと同一ユーザー専用のUNIXソケット経由でアプリへ送信します。全件を取得するタイミングは、拡張機能の起動時、ブックマークの変更時、約2分ごとのアラーム、ポップアップのボタンを押したときです。

ポップアップの「ブックマークを取得してアプリに送信」は取得だけを行い、「同期を確認して反映」は取得後に同期の確認まで行います。承認済みの同期があるか自動反映の条件を満たしていれば、拡張機能はブックマークAPIで変更を書き込みます。拡張機能は処理を1つずつ実行し、重なった変更イベントをまとめます。

拡張機能は起動すると`connectNative`でアプリとの接続を開いたまま保ちます。この接続はアプリが拡張機能へChromeの確認を求める用途だけに使い、取得と同期確認は1回ごとの通信で送ります。アプリが確認を求めるタイミングは次のとおりです。

- 接続を受け付けた直後
- 同期を承認したとき、およびメニューの「今すぐ同期」を押したとき
- Safariの読み取りで中身が変わったとき、およびSafariが終了したとき
- 拡張機能の確認でSafariへ書き込んだとき
- 一時停止から再開したとき、およびMacがスリープから復帰したとき
- 一時停止中に「今の内容を確認」を押したとき

アプリの終了などで接続が切れると、拡張機能は約30秒後に再接続を試みます。接続していない間は、拡張機能の次の確認(約2分以内)で同期します。同期相手に選ばれていないプロファイルの拡張機能は接続を保たず、Chromeを終了するまで再接続しません。

## プロファイルの検出と関連付け

アプリは`~/Library/Application Support/Google/Chrome/Local State`からプロファイル名を読み、各プロファイルの`Secure Preferences`と`Preferences`から拡張機能の有無を読み取ります。Chromeと未接続の間は10秒ごと、接続後は約2分ごとと「設定」を開いたときに読み直します。ファイルが見つからない場合や読めない場合は「確認が必要なこと」に理由を表示します。

選んだプロファイルの拡張機能とは、一度きりのトークンを使ったページを開いて関連付けます。そのプロファイルの拡張機能だけがページからトークンを受け取り、自分のインストールIDと一緒にアプリへ返します。アプリはプロファイルとインストールIDの組を接続設定として保存し、再起動後も維持します。

接続済みのインストール以外の拡張機能からの連絡は受け付けず、「履歴」にも記録しません。対象外のプロファイルのポップアップには、同期相手に選ばれていない旨を表示します。

## データの保存先

BookmarkBridgeのデータはユーザー専用ディレクトリ`~/Library/Application Support/BookmarkBridge/`に保存し、データベースにはアプリだけが書き込みます。

| パス | 保存する内容 |
| --- | --- |
| `observations.sqlite` | GRDBとSQLiteのWALモードで管理するデータベース。ブラウザ・プロファイル・外部IDの組に割り当てたUUID、直前と最新の観測、除外ルール、項目の対応、同期基準、承認済みの計画、操作ID付きジャーナル、反映直前のスナップショット、出来事の記録 |
| `Acquisition Backups/` | ブックマークが大きく減った読み取りを確認したときに保存する、直前の観測のHTML |
| `Safari Backups/` | Safariへ書き込む前にコピーした元のplist |

SQLiteのデータと書き出したバックアップにはブックマークのタイトルとURLが含まれます。外観の選択、Chromeとの接続(プロファイルのディレクトリ名と拡張機能のインストールID)、一時停止の状態はアプリの設定に保存します。Chrome拡張機能はインストールIDと反映の試行記録・結果をChrome内に保存します。
