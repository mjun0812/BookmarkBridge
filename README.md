# BookmarkBridge

SafariとChromeのブックマークを読み取り、階層一覧と差分を表示するmacOSのメニューバーアプリ。
現在は読み取り専用のP1で、ブラウザへの反映機能はない。
同じURLの項目も、ブラウザのIDとプロファイルを使って別々に保持する。

## ビルドと起動

macOS 14以降とXcodeが必要。
検証環境はXcode 27.2。GRDB 6.29.3を固定し、解決結果を共有ワークスペースに保存している。
GRDBの初回取得にはネットワーク接続が必要になる。

```sh
xcodebuild -project BookmarkBridge.xcodeproj -scheme BookmarkBridge \
  -configuration Debug -destination 'platform=macOS' \
  -derivedDataPath .build/DerivedData test
open .build/DerivedData/Build/Products/Debug/BookmarkBridge.app
```

Xcodeで `BookmarkBridge.xcodeproj` を開き、共有スキーム `BookmarkBridge` を実行してもよい。
メニューバーの本のアイコンから「比較と差分を開く」を選ぶ。
アプリはApp Sandboxを使わず、ローカル開発用のアドホック署名でビルドする。

実データの取得をせずに画面を確認するには、起動中のBookmarkBridgeを終了してからサンプルモードで起動する。
サンプルの観測は `sample` プロファイルへ保存するため、通常の観測と区別して保存する。

```sh
open .build/DerivedData/Build/Products/Debug/BookmarkBridge.app --args --sample
```

サンプルは [Safariの合成plist](Tests/Fixtures/safari-sample.plist) と [Chromeの取得ツリー](P0/fixtures/chrome-get-tree.json) を使う。
SafariのサンプルはP0の合成データから未知の項目だけを除いたものである。
元のP0検証は [docs/p0.md](docs/p0.md) に残している。

## Safariの取得

通常起動では `~/Library/Safari/Bookmarks.plist` を読み取り、メニューまたは比較画面の「Safariを再取得」で更新する。
読み取り前後にファイルのサイズ・更新時刻・ファイル番号を比較する。
原本への書き込みは行わない。

権限が不足すると、Safari側にエラーと設定手順を表示する。
利用者が実データの取得を許可する場合は、システム設定の「プライバシーとセキュリティ」から「フルディスクアクセス」を開き、ビルドしたBookmarkBridgeを追加して再起動する。
サンプルモードと自動テストには、この許可は必要ない。
Safariのplistは非公開形式なので、未知の項目を含む取得は差分の更新に使わない。

## Chromeの接続

Chromeは1プロファイルずつ扱う。
拡張のボタンから `getTree()` を実行し、Native Hostと同一ユーザー専用のUNIXソケットを通してアプリへ送る。
常駐接続や定期取得は行わない。
拡張が使うブックマークAPIは `getTree()` だけである。

1. アプリを通常モードで起動する。
2. 使用するChromeプロファイルの `chrome://extensions` でデベロッパーモードを有効にし、`ChromeExtension/` を「パッケージ化されていない拡張機能を読み込む」で選ぶ。
3. Native Hostを登録する。次のコマンドは通常版Chromeのユーザー単位の登録先を使う。試験用ブラウザでは、そのブラウザ専用の `NativeMessagingHosts` ディレクトリを指定する。

```sh
scripts/register-native-host.sh \
  "$PWD/.build/DerivedData/Build/Products/Debug/BookmarkBridgeNativeHost" \
  "$HOME/Library/Application Support/Google/Chrome/NativeMessagingHosts"
```

4. アプリの「Chromeプロファイルキー」を指定して「選択」を押す。拡張の `Profile key` にも同じ値を指定する。初期値は `chrome-default`。英数字・ハイフン・アンダースコアの1〜64文字を使う。
5. 拡張の `Read and send to app` を押す。成功すると受信件数を表示し、アプリ側の一覧が更新される。

拡張IDは `hgimejephbekmgjfehlmgafofnamihog`、ホスト名は `com.mjun0812.bookmarkbridge`。
ホストの登録スクリプトは、このIDの `allowed_origins` だけを指定し、既存の登録ファイルがある場合は上書きを停止する。
P0の拡張も同じIDなので、同じプロファイルへ同時に読み込まない。
プロファイルを切り替えるときは別のキーを指定し、以前のプロファイルの拡張からの送信を止める。
キーは利用者が付ける識別名であり、Chromeによるプロファイル認証ではない。

接続できない場合は、アプリの起動、両側のプロファイルキー、ホスト登録先、実行ファイルの絶対パスを確認する。
ビルド先を移動した場合は、登録ファイルのパスも更新する。
登録を解除するには、指定した登録先の `com.mjun0812.bookmarkbridge.json` を削除する。

## 一覧とプレビュー

取得状態はブラウザごとに表示する。
「最終取得成功・常時接続なし」はその時刻の取得成功を表す。ブラウザの現在の起動状態や、クラウド同期の完了を保証する表示ではない。
「保存済み・未再取得」は再起動時の参考データであり、取得が成功するまで差分は表示しない。
取得エラーや再取得中も、保存済みの階層一覧だけを参考表示する。

| タブ | 比較対象 |
| --- | --- |
| 階層一覧 | 各ブラウザの最終正常取得。配列の順序と重複を保持 |
| 前回観測からの変化 | 同じブラウザ・プロファイルの直前の正常取得と今回の正常取得。追加・更新・移動・並び替え・削除を表示 |
| ブラウザ間の内容差 | 両側を今回の起動中に正常取得した場合の、全階層パス・タイトル・URLと重複数の厳密比較 |

初回取得は比較の起点を保存し、変化なしと表示する。
編集と移動が同時に起きた項目は両方を表示する。
ブラウザ間の比較ではルート名の違いも差として表示し、項目の同一性や反映方向は推定しない。
順序の違いは階層一覧で確認する。

空のツリー、不正な形式、未知の項目、保護ルートの欠落は差分の更新を停止する。
前回から消えた項目数で、不完全な入力を検出する。
25件以上、または `max(2, 前回の項目数 / 10)` 件を超える消失を検出すると差分の更新を停止する。
除算は整数の切り捨てを使う。
停止した取得で直前の正常観測を上書きせず、その取得の削除候補も表示しない。

## 保存先と検証

観測とID対応は `~/Library/Application Support/BookmarkBridge/observations.sqlite` にGRDBとSQLiteのWALモードで保存する。
保存先ディレクトリはユーザー専用とし、アプリだけがDBへ書き込む。
ブラウザ・プロファイル・外部IDからUUIDを割り当て、直前と最新の観測を保存する。
同期の確定状態や操作キューは作成しない。
アプリ終了後に保存先ディレクトリを削除すると、観測とID対応をリセットできる。

試験用に保存先を分ける場合は、アプリとNative Hostの両方で `BOOKMARKBRIDGE_HOME` に同じ絶対パスを指定する。
UNIXソケットの制限があるため、保存先と `/bridge.sock` を合わせて103バイト以内のパスを使う。
通常のChrome登録では環境変数を渡せないため、試験用のホスト起動ラッパーが必要になる。

共有スキームのテストは、階層・重複、差分、失敗後の観測保持、再起動後の比較、プロファイル分離、WAL、Safariの権限拒否を確認する。
Native Hostの実行ファイルを子プロセスとして起動し、長さ付きメッセージからUNIXソケットとアプリの受信処理までを通す統合テストも含む。
既存のSafariパーサー検証は次のコマンドで実行できる。

```sh
scripts/check-safari.sh
scripts/check-app.sh .build/DerivedData/Build/Products/Debug/BookmarkBridge.app
codesign --verify --strict .build/DerivedData/Build/Products/Debug/BookmarkBridge.app
```
