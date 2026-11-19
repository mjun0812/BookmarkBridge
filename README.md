# BookmarkBridge

BookmarkBridgeは、SafariとChromeのブックマークを比較するmacOSのメニューバーアプリ。
両ブラウザの階層を表示し、前回の取得から変わった項目と、ブラウザ間の内容差を確認できる。
アプリで計画を承認してChrome拡張から開始すると、選択したフォルダ内で、SafariからChromeへ項目の追加やタイトル・URLの更新を反映できる。

Safariは読み取り専用。Chromeへの書き込みは追加と更新に限る。
反映前に両ブラウザのバックアップを保存し、開始済みの計画は再取得したデータと操作記録から再開する。
比較・バックアップ・反映はMac内で処理する。

## ビルドと起動

ソースからアプリとChrome用のNative Hostをビルドする。
Xcodeプロジェクトの実行対象はmacOS 14以降で、手動検証はApple SiliconのmacOS 27.2.1とXcode 27.2で行った。
初回ビルドではSwift Package ManagerがGRDB 6.29.3を取得するため、インターネット接続が必要になる。
実際のChromeと接続する場合はGoogle ChromeとPython 3も用意する。

```sh
git clone https://github.com/mjun0812/BookmarkBridge.git
cd BookmarkBridge
xcodebuild -project BookmarkBridge.xcodeproj -scheme BookmarkBridge \
  -configuration Debug -destination 'platform=macOS' \
  -derivedDataPath .build/DerivedData -onlyUsePackageVersionsFromResolvedFile build
```

Xcodeで `BookmarkBridge.xcodeproj` を開き、共有スキーム `BookmarkBridge` を実行してもよい。
アプリはApp Sandboxを使わず、ローカル開発用のアドホック署名でビルドする。

画面を試すには、起動中のBookmarkBridgeを終了してからサンプルモードで起動する。
メニューバーの本のアイコンから「比較と差分を開く」を選ぶ。
サンプルモードは同梱データを使い、観測を `sample` プロファイルに保存する。
同梱データは [Safariの合成plist](Tests/Fixtures/safari-sample.plist) と [試験用Chromeプロファイルの取得結果](P0/fixtures/chrome-get-tree.json)。

```sh
open .build/DerivedData/Build/Products/Debug/BookmarkBridge.app --args --sample
```

実データを取得するには、サンプルモードを終了して、引数を付けずに起動する。

```sh
open .build/DerivedData/Build/Products/Debug/BookmarkBridge.app
```

## Safariの取得

通常起動では `~/Library/Safari/Bookmarks.plist` を約2分ごととMacのスリープ復帰時に読み取る。
メニューまたは比較画面の「Safariを再取得」でも更新できる。
読み取り前後にファイルのサイズ・更新時刻・ファイル番号を比較する。
原本への書き込みは行わない。

権限が不足すると、Safari側にエラーと設定手順を表示する。
利用者が実データの取得を許可する場合は、システム設定の「プライバシーとセキュリティ」から「フルディスクアクセス」を開き、ビルドしたBookmarkBridgeを追加して再起動する。
サンプルモードと自動テストには、この許可は必要ない。
Safariのplistは非公開形式なので、未知の項目を含む取得は差分の更新に使わない。

## Chromeの接続

Chromeは1プロファイルずつ扱う。
Chrome Web Storeへの登録は不要。リポジトリの `ChromeExtension/` をデベロッパーモードで読み込む。
拡張のボタンから `getTree()` を実行し、Native Hostと同一ユーザー専用のUNIXソケットを通してアプリへ送る。
拡張の起動時、ブックマークの変更時、約2分ごとのアラームでも全件を取得する。
拡張の処理は直列に実行し、重なった変更イベントをまとめる。
読み取りボタンは `getTree()` だけを実行する。専用の反映ボタンでは、アプリで承認した計画に限って `create()` と `update()` を使う。

1. アプリを通常モードで起動し、「比較と差分を開く」を選ぶ。
2. 使用するChromeプロファイルの `chrome://extensions` でデベロッパーモードを有効にし、「パッケージ化されていない拡張機能を読み込む」で `ChromeExtension/` を選ぶ。
3. リポジトリのルートで次のコマンドを実行し、Native Hostを登録する。この登録先は通常版Chromeのユーザー単位のパス。試験用ブラウザでは、そのブラウザ専用の `NativeMessagingHosts` ディレクトリを指定する。

   ```sh
   scripts/register-native-host.sh \
     "$PWD/.build/DerivedData/Build/Products/Debug/BookmarkBridgeNativeHost" \
     "$HOME/Library/Application Support/Google/Chrome/NativeMessagingHosts"
   ```

4. プロファイルキーの初期値はアプリ、Chrome拡張ともに `chrome-default`。別のキーを使う場合は、アプリの「Chromeプロファイルキー」に入力して「選択」を押し、拡張の `Profile key` にも同じ値を入力する。キーには英数字・ハイフン・アンダースコアの1〜64文字を使う。
5. Chromeの拡張機能メニューからBookmarkBridgeを開き、`Read and send to app` を押す。成功すると受信件数を表示し、アプリ側の一覧が更新される。

拡張IDは `hgimejephbekmgjfehlmgafofnamihog`、ホスト名は `com.mjun0812.bookmarkbridge`。
ホストの登録スクリプトは、このIDの `allowed_origins` だけを指定し、既存の登録ファイルがある場合は上書きを停止する。
P0の拡張も同じIDなので、同じプロファイルへ同時に読み込まない。
プロファイルを切り替えるときは別のキーを指定し、以前のプロファイルの拡張からの送信を止める。
キーは利用者が付ける識別名であり、Chromeによるプロファイル認証ではない。

接続できない場合は、アプリの起動、両側のプロファイルキー、ホスト登録先、実行ファイルの絶対パスを確認する。
ビルド先を移動した場合は、登録ファイルに書かれたNative Hostのパスも更新する。
Chromeの管理ポリシーで開発用拡張やNative Messagingが制限されている環境では、管理者に設定を確認する。

## 一覧とプレビュー

取得状態はブラウザごとに表示する。
「最終取得成功」はその時刻の取得成功を表す。ブラウザの現在の起動状態や、クラウド同期の完了を保証する表示ではない。
「保存済み・未再取得」は再起動時の参考データであり、取得が成功するまで差分は表示しない。
取得エラーや再取得中も、保存済みの階層一覧だけを参考表示する。
Chromeから5分以上正常な取得が届かない場合は、アプリの定期確認で未再取得に戻す。
同じ内容の定期取得では、直前に検出した変化と反映プレビューを維持し、最終観測時刻だけを更新する。

| タブ               | 比較対象                                                                                           |
| ------------------ | -------------------------------------------------------------------------------------------------- |
| 階層一覧           | 各ブラウザの最終正常取得。配列の順序と重複を保持                                                   |
| 前回観測からの変化 | 同じブラウザ・プロファイルの直前の正常取得と今回の正常取得。追加・更新・移動・並び替え・削除を表示 |
| ブラウザ間の内容差 | 両側を今回の起動中に正常取得した場合の、全階層パス・タイトル・URLと重複数の厳密比較                |

初回取得は比較の起点を保存し、変化なしと表示する。
編集と移動が同時に起きた項目は両方を表示する。
ブラウザ間の比較ではルート名の違いも差として表示し、項目の同一性や反映方向は推定しない。
順序の違いは階層一覧で確認する。

空のツリー、不正な形式、未知の項目、保護ルートの欠落は差分の更新を停止する。
前回から消えた項目数で、不完全な入力を検出する。
25件以上、または `max(2, 前回の項目数 / 10)` 件を超える消失を検出すると差分の更新を停止する。
除算は整数の切り捨てを使う。
停止した取得で直前の正常観測を上書きせず、その取得の削除候補も表示しない。

## SafariからChromeへの手動反映

反映できる操作は、承認したChromeフォルダ配下へのフォルダ・ブックマークの追加と、対応が確定した項目のタイトル・URL更新である。
Chromeの既存項目は保持し、移動・並び替え・削除は行わない。Safariの原本へは書き込まない。
サンプルモードでは反映を無効にする。
拡張を以前の版から更新した場合は、`chrome://extensions` で再読み込みする。

1. Safariを再取得し、Chrome拡張の `Read and send to app` でChromeも再取得する。
2. アプリの「Safari → Chrome」タブで、両側の管理フォルダを選ぶ。フォルダのパス、プロファイル、拡張インストールIDを確認し、「選択したフォルダ・プロファイルの対応付けを承認」を押す。
3. 「反映プレビューを作成」で追加・更新の前後の値と保留理由を確認する。大量変更の場合は、件数を確認したうえで再承認のチェックを入れる。
4. 「この追加・更新を承認してバックアップを保存」を押す。両側の正常スナップショットと操作IDを、最初の書き込み前にSQLiteの同じトランザクションで保存する。
5. Chrome拡張の `Apply approved plan / Resume` を押す。拡張が最新ツリーをアプリへ送り、アプリはSafariも読み直す。承認後に入力や対象が変わっていれば反映を保留する。
6. アプリの操作記録で結果を確認する。完了はChromeを再取得し、操作の結果を検証してから記録する。保留項目がある場合は、その理由もプレビューと記録で確認する。

Chromeの固定ルートや組織管理の項目は反映先に選べない。
親フォルダが組織管理の場合も書き込みを拒否する。
プロファイルキーとは別に、拡張が `chrome.storage.local` に保存した永続UUIDを管理フォルダの承認に結び付ける。
別プロファイルで同じキーを入力しても、その承認を使って書き込めない。
拡張の保存データを消した場合はインストールIDが変わるため、管理フォルダを再承認する。

初回は、同じ親の下でタイトル・URL・種類が一致し、両側で一意に識別できる既存項目だけを対応付ける。
同じURLなどの重複候補があれば保留し、勝手に統合しない。
新規のSafari項目は元のIDごとに別々に追加する。
反映済み項目は、保存したSafari IDとChrome IDで対応を追跡する。
Chrome側に基準値からの変化があれば、その項目を保留する。保留中も対応は保持する。
Chromeが返すURL表記は実際の反映結果として保存し、Safariの入力表記とは別に比較する。

大量変更は、1計画の操作数が25件以上、または `max(3, ceil(管理先の子孫項目数 × 0.1))` 件以上の場合に停止する。
子孫項目数はプレビュー時点のChromeの管理フォルダ配下にあるフォルダとブックマークの合計で、管理フォルダ自体は含めない。
割合の判定には最低3件を設け、空の管理フォルダへの1〜2件の追加も承認できるようにする。
3件以上の初回反映も、その計画に限った追加の確認で進められる。
プレビューを作り直すと再承認を解除する。
取得失敗時と空の取得からは、計画や操作を生成しない。管理先のフォルダが空であることとは区別する。

中断時は、アプリとChromeが起動していれば、次の変更イベントまたは約2分ごとのアラームで再取得して比較する。
拡張の反映ボタンでも再開できる。
アプリで承認しただけの計画や、前の反映の完了後に承認した新しい計画は、自動では開始しない。
最初に拡張の反映ボタンを押したことを、コマンドを返す前に操作記録へ保存する。
作成では操作UUIDを含む一時タイトルを使い、再取得で作成IDを確認してDBへ保存した後に正式なタイトルへ更新する。
拡張はAPIが返した操作種別・ID・URLを `chrome.storage.local` に保存し、中断後の再開時にアプリへ送り直す。
アプリは再取得した作成項目を結果通知と比較し、通知後にURLが変わっていれば保留する。
Chromeが正規化したURLは、APIの結果通知と一致する場合に受け入れる。
結果通知を保存する前に停止した場合は、一時タイトルと承認URLの厳密一致を確認できる作成だけを続行する。
通常のタイトル・URLが似ているという理由では作成済みと判断しない。
拡張は書き込みAPIを呼ぶ前に、操作IDと試行開始を永続化する。
試行記録に対応した拡張へ発行したコマンドが未到達で、発行前のChromeツリーと再取得したツリーが一致する場合は、同じ操作IDで再発行できる。
試行開始済みで作成結果を証明できない場合や、更新前の拡張へ送った作成の成否が不明な場合は、再送せず保留する。
正式タイトルへの更新と既存項目の更新も、発行前の状態から同じ操作を再実行できる。
APIの失敗通知がある操作は再送しない。作成失敗時にツリーが発行前と一致していれば、その操作を取り消して新しい計画を許可する。
別の変化や実行済みの証拠があり、成否を確定できない場合は保留する。
書き込み前の中止や入力変化では、新しいプレビューを作成できる。
書き込み後の中止、入力変化、作成の成否不明で保留した場合は、記録を残して新しい反映を停止する。
中止時点で拡張に送信済みの操作は、実行される場合がある。中止後もChromeの状態を確認する。
この場合は操作IDとChromeの一時タイトルを手動で確認する。保留の自動解除や自動ロールバックは行わない。

バックアップは `apply_backups`、計画と操作記録は `apply_runs`、項目の対応と基準値は `apply_links` に保存する。
バックアップは「操作記録」の各計画にある「反映前バックアップを書き出す」から取り出せる。
標準インポートに使うHTML、正規化した両側のJSON、操作記録のJSONをユーザー専用のディレクトリへ保存する。

## 常駐と一時停止

ログイン時起動は初期状態で登録せず、メニューの「ログイン時に起動」で有効にする。
アプリを固定の場所へ配置してから設定する。
表示は `SMAppService.mainApp` の実際の登録状態に従い、OSの承認が必要な場合や登録に失敗した場合もメニューに表示する。
「ログイン項目のシステム設定」から承認状態を確認できる。
サンプルモードでは登録を変更しない。

「同期を一時停止」はアプリの再起動後も保持する。
停止中は新しい書き込みを送らず、「再開して再取得」で両ブラウザの再取得を待つ。
送信済みのコマンドは停止後に実行される場合があるため、操作記録とChromeの状態を確認する。
Chromeの再取得と再開には、拡張が動作するChromeの起動が必要になる。

スリープ復帰時は比較を無効にして、Safariを読み直す。
Chromeは復帰後の変更イベントまたは次のアラームで全件を読み直す。
Safariの権限不足やNative Hostの未接続から回復した場合も定期取得で確認し、開始済みの計画だけを再開する。
入力の競合や作成の成否不明で「held」になった計画は自動で解除しない。
新しいSafariの変更から計画を自動作成する機能はない。

## バックアップからの手動復旧

バックアップは反映前の両ブラウザの全件スナップショットであり、通常は直近30世代を保持する。
保存されたスナップショットの合計が100 MiBを超える場合は、確定済みの古い記録から減らす。
実行中の計画と成否が未確定の操作の証拠は削除しないため、30世代を超えて残る場合がある。
保護した記録だけで容量上限に達した場合は、新しいバックアップと反映の承認を停止する。
この上限はSQLiteのファイル容量そのものの上限ではない。

手動で復旧するときは、次の順序で操作する。

1. メニューで同期を一時停止し、送信済みの操作が終わったことをChromeと操作記録で確認する。
2. 「Safari → Chrome」タブの操作記録から、復旧したい計画の「反映前バックアップを書き出す」を押し、保存先を選ぶ。
3. 書き出した `journal.json` と `chrome.json` または `safari.json` で、計画と反映前の内容を確認する。
4. Chromeの標準のブックマークインポートで `chrome.html` を取り込む。Safari側を復旧する場合は、Safariの標準のHTMLインポートで `safari.html` を取り込む。
5. インポートされたフォルダの内容を確認し、必要な項目をブラウザの画面で手動整理する。

HTMLのインポートは既存項目を取り消したり置き換えたりする操作ではない。
重複や不要な項目の整理は、確認後にブラウザの画面で行う。
Safariの `Bookmarks.plist` をバックアップで直接置き換えない。
未確定の作成を保留した記録は保持し、自動解除や自動ロールバックは行わない。

## ログの確認

取得の成功と失敗、承認、反映開始、コマンドの送信、検証の完了、保留、一時停止をApple Loggerへ記録する。
ログには件数と状態だけを残し、ブックマークのURLとタイトル、ブラウザが返すエラー本文を含めない。
詳細な状態と保留理由はアプリの操作記録で確認する。
取得成功の情報ログを含めて表示するには、次のコマンドを使う。

```sh
log stream --info --predicate 'subsystem == "com.mjun0812.BookmarkBridge"'
```

## データの保存先

観測とID対応は `~/Library/Application Support/BookmarkBridge/observations.sqlite` にGRDBとSQLiteのWALモードで保存する。
保存先ディレクトリはユーザー専用とし、アプリだけがDBへ書き込む。
ブラウザ・プロファイル・外部IDからUUIDを割り当て、直前と最新の観測を保存する。
管理フォルダの対応付け、反映済み項目の対応と両側の基準値、承認済み計画、操作ID付きのジャーナル、反映直前の両側のスナップショットも同じDBに保存する。
SQLiteのデータと書き出したバックアップにはブックマークのタイトルやURLが含まれる。
Chrome拡張は取得したデータをNative Host経由で同じMac上のアプリに渡し、プロファイルキー・インストールID・反映の試行記録と結果をChrome内に保存する。
ブラウザでiCloudやGoogleアカウントとの同期を設定している場合、別端末への反映は各ブラウザが行う。

## アンインストール

1. メニューで「ログイン時に起動」をオフにしてBookmarkBridgeを終了する。
2. Chromeの `chrome://extensions` からBookmarkBridge拡張を削除する。
3. 登録先の `com.mjun0812.bookmarkbridge.json` を削除する。通常版Chromeの登録先は `~/Library/Application Support/Google/Chrome/NativeMessagingHosts/`。
4. ビルドしたアプリとNative Hostを削除する。フルディスクアクセスを許可した場合は、システム設定からBookmarkBridgeの許可を取り消す。

観測・操作記録・反映前のバックアップも消す場合は、必要なバックアップを書き出したうえで、アプリの終了後に `~/Library/Application Support/BookmarkBridge/` を削除する。
アプリで反映したブックマークはブラウザの画面で管理する。

## 開発と検証

試験用に保存先を分ける場合は、アプリとNative Hostの両方で `BOOKMARKBRIDGE_HOME` に同じ絶対パスを指定する。
UNIXソケットの制限があるため、保存先と `/bridge.sock` を合わせて103バイト以内のパスを使う。
通常のChrome登録では環境変数を渡せないため、試験用のホスト起動ラッパーが必要になる。

GitHub Actionsは共有スキームのテスト、アプリとNative Hostの署名検証、ライセンスの同梱確認、Safariパーサーの検証、Chrome拡張のテストを実行する。ローカルで同じ手順を実行するには、Xcode、`jq`、Node.jsが必要になる。
共有スキームのテストでは、階層・重複、差分、失敗後の観測保持、再起動後の比較、プロファイル分離、WAL、Safariの権限拒否を確認する。
Native Hostの実行ファイルを子プロセスとして起動し、長さ付きメッセージからUNIXソケットとアプリの受信処理までを通す統合テストも含む。

```sh
xcodebuild -project BookmarkBridge.xcodeproj -scheme BookmarkBridge \
  -configuration Debug -destination 'platform=macOS' \
  -derivedDataPath .build/DerivedData -onlyUsePackageVersionsFromResolvedFile test
codesign --verify --strict .build/DerivedData/Build/Products/Debug/BookmarkBridge.app
codesign --verify --strict .build/DerivedData/Build/Products/Debug/BookmarkBridgeNativeHost
scripts/check-safari.sh
```

Chrome反映のテストは、実際の計画作成・SQLite保存・再起動後の比較を呼び出す。
拡張の書き込み処理は、API境界を置き換えたテストで対象範囲と保護条件を確認する。
実際のChromeとの接続とUIの操作は、テスト用フォルダで手動確認する。

```sh
node --check ChromeExtension/service-worker.js
node --check ChromeExtension/popup.js
node Tests/ChromeApplyTests.js
```

Macにログインした状態でサンプルモードの起動を確認するには、Python 3で次のスクリプトを実行する。アプリは一時ディレクトリに合成データを保存する。

```sh
scripts/check-app.sh .build/DerivedData/Build/Products/Debug/BookmarkBridge.app
```

Safariの読み取りとChrome Native Messagingの初期検証については、[P0の検証記録](docs/p0.md)を参照。
開発用のSafari Writerと専用環境での試験手順は、[plist書き戻しの検証手順](docs/p3-safari-plist-verification.md)を参照。
不具合は [GitHub Issues](https://github.com/mjun0812/BookmarkBridge/issues) に、macOS・Safari・Chromeのバージョン、再現手順、期待した動作と実際の動作を記載する。
ブックマークのタイトル・URLが入ったデータベース、バックアップ、スクリーンショットを添付するときは、共有できる合成データで再現する。

## ライセンス

BookmarkBridgeは [MIT License](LICENSE) で配布する。
依存ライブラリのライセンスは [THIRD_PARTY_NOTICES](THIRD_PARTY_NOTICES) を参照。
アプリの `Contents/Resources/` には両方を同梱する。
