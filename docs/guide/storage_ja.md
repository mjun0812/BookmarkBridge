# データの保存先

[English](storage.md)

アプリのデータはユーザー専用のディレクトリ`~/Library/Application Support/BookmarkBridge/`に置き、データベースにはアプリだけが書き込みます。

- `observations.sqlite`: GRDBとSQLiteのWALモードで保存するデータベース。ブラウザ、プロファイル、外部IDの組み合わせに割り当てたUUIDと、直前と最新の観測を保存します。同期するブラウザの組み合わせ、除外ルール、反映済みの項目の対応、両側で確定した同期基準、承認済みの計画、操作ID付きのジャーナル、反映直前の両ブラウザのスナップショット、出来事の記録も入ります
- `Acquisition Backups/`: ブックマークが大きく減った読み取りを確認したときに保存する、直前の観測のHTML
- `Safari Backups/`: Safariへ書き込む前にコピーした元のplist

SQLiteのデータと書き出したバックアップには、ブックマークのタイトルやURLが含まれます。
外観の選択、Chromeとの接続(プロファイルのディレクトリ名と拡張のインストールID)、同期の一時停止の状態は、アプリの設定に保存します。Chromeの読み取りは接続した拡張のインストールごとに分けて保存します。
Chrome拡張はインストールID、反映の試行の記録と結果をChromeの中に保存します。
アプリは`Applications`の下から起動するたびに、Chromeの登録`~/Library/Application Support/Google/Chrome/NativeMessagingHosts/com.mjun0812.bookmarkbridge.json`を置きます。
