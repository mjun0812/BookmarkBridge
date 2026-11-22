# BookmarkBridge

BookmarkBridgeは、SafariとChromeのブックマークを比較し、選んだ管理フォルダ内で同期するmacOSのメニューバーアプリ。
フォルダとブックマークの追加、更新、移動、並び替え、削除に対応する。
初回同期、競合、削除、大量変更の内容は、同期プレビューで確認できる。

比較、バックアップ、同期はMac内で処理する。
処理の途中で停止した場合は、再取得した状態を操作記録と比べてから続行する。

## ビルドと起動

ソースからアプリとChrome用のNative Hostをビルドする。
Xcodeプロジェクトの実行対象はmacOS 14以降で、手動検証はApple SiliconのmacOS 27.2.1とXcode 27.2で行った。
初回ビルドではSwift Package ManagerがGRDB 6.29.3を取得するため、インターネット接続が必要になる。
Chromeに接続する場合はGoogle ChromeとPython 3も用意する。

ビルド前にリポジトリを置く場所を決める。Chromeはそのリポジトリの `ChromeExtension/` から拡張を読み込む。
アプリとNative Hostはビルド後に固定の場所へコピーする。以下の手順では `~/Applications/BookmarkBridge/` を使う。

```sh
git clone https://github.com/mjun0812/BookmarkBridge.git
cd BookmarkBridge
xcodebuild -project BookmarkBridge.xcodeproj -scheme BookmarkBridge \
  -configuration Debug -destination 'platform=macOS' \
  -derivedDataPath .build/DerivedData -onlyUsePackageVersionsFromResolvedFile build
```

Xcodeで `BookmarkBridge.xcodeproj` を開き、共有スキーム `BookmarkBridge` を実行してもよい。以降のコマンドは上の `xcodebuild` の出力先を使う。
アプリはApp Sandboxを使わず、ローカル開発用のアドホック署名でビルドする。

## サンプルモード

画面を試すには、起動中のBookmarkBridgeを終了してからサンプルモードで起動する。
メニューバーの本のアイコンから「比較と差分を開く」を選ぶ。
サンプルモードは同梱データを使い、観測を `sample` プロファイルに保存する。
同梱データは [Safariの合成plist](Tests/Fixtures/safari-sample.plist) と [試験用Chromeプロファイルの取得結果](P0/fixtures/chrome-get-tree.json)。

```sh
open .build/DerivedData/Build/Products/Debug/BookmarkBridge.app --args --sample
```

「階層一覧」と「ブラウザ間の内容差」で同梱データを確認できる。固定データを使うため、「前回観測からの変化」は変化なしになる。
Safariの許可やChrome拡張の導入は不要。管理フォルダの承認、同期プレビュー、競合の解決、承認後の操作記録の確認には通常モードでの接続が必要になる。

## 初回の接続

1. 起動中のBookmarkBridgeを終了する。リポジトリのルートで次のコマンドを実行し、アプリとNative Hostを配置する。

   ```sh
   products="$PWD/.build/DerivedData/Build/Products/Debug"
   install_dir="$HOME/Applications/BookmarkBridge"
   mkdir -p "$install_dir"
   ditto "$products/BookmarkBridge.app" "$install_dir/BookmarkBridge.app"
   install -m 755 "$products/BookmarkBridgeNativeHost" "$install_dir/BookmarkBridgeNativeHost"
   ```

2. 配置した `BookmarkBridge.app` を引数なしで起動する。メニューの「比較と差分を開く」から「階層一覧」を開き、Safariの取得状態を確認する。

   Safariの権限エラーが出たら「フルディスクアクセスの設定を開く」を押す。手動で開く場合は、システム設定の「プライバシーとセキュリティ」から「フルディスクアクセス」を選ぶ。配置した `BookmarkBridge.app` を追加して許可し、アプリを再起動する。

3. 同期に使うChromeプロファイルで `chrome://extensions` を開く。デベロッパーモードを有効にし、「パッケージ化されていない拡張機能を読み込む」でリポジトリの `ChromeExtension/` を選ぶ。
4. リポジトリのルートで、配置したNative Hostの絶対パスを登録する。以下は通常版Chromeのユーザー単位の登録先。試験用ブラウザでは、そのブラウザ専用の `NativeMessagingHosts` ディレクトリを指定する。

   ```sh
   scripts/register-native-host.sh \
     "$HOME/Applications/BookmarkBridge/BookmarkBridgeNativeHost" \
     "$HOME/Library/Application Support/Google/Chrome/NativeMessagingHosts"
   ```

5. アプリと拡張のプロファイルキーをそろえる。初期値は両方とも `chrome-default`。変更する場合は、アプリの「同期」タブで「管理フォルダ」の「Chromeの接続設定と詳細」を開く。キーを入力して「選択」を押し、拡張の `Connection settings` にある `Profile key` にも同じ値を入力する。英数字・ハイフン・アンダースコアの1〜64文字を使う。
6. アプリの「比較と差分を開く」から「階層一覧」を開き、「Safariを再取得」を押す。Chromeでは手順3のプロファイルで拡張を開き、「Read and send to app」を押す。拡張に受信件数が表示され、アプリで両側が「最終取得成功」になれば接続できている。

接続できない場合は、「階層一覧」の取得状態を確認する。Chrome側が更新されないときは、アプリの起動、拡張を読み込んだプロファイルと両側のキー、登録先、Native Hostの絶対パスを確認する。

### 更新・移設後の再接続

更新時はアプリを終了し、固定の場所にあるアプリとNative Hostを新しいビルドで置き換える。同じ絶対パスにNative Hostを置く場合、登録はそのまま使える。
拡張を更新した場合は対象プロファイルの `chrome://extensions` で再読み込みする。`ChromeExtension/` の場所を移した場合は、新しいディレクトリを読み込む。
アプリの更新や移設後にSafariの権限エラーが出たら、現在のアプリの許可を確認して再起動する。

Native Hostを移設した場合は、登録先の `com.mjun0812.bookmarkbridge.json` を確認し、別の場所へ退避する。登録スクリプトは既存ファイルがあると停止する。
手順4のコマンドを新しいNative Hostの絶対パスで実行する。

更新や移設が終わったら、アプリを通常モードで起動し、手順6で再接続を確認する。

## Safariの取得

通常起動では `~/Library/Safari/Bookmarks.plist` を約2分ごととMacのスリープ復帰時に読み取る。
メニューまたは比較画面の「Safariを再取得」でも更新できる。
読み取り前後にファイルのサイズ・更新時刻・ファイル番号を比較する。

権限が不足すると、Safari側にエラーと設定手順を表示する。
Safariのplistは非公開形式なので、未知の項目を含む取得は差分の更新に使わない。

## Chromeの接続

Chromeは1プロファイルずつ扱う。
Chrome Web Storeへの登録は不要。リポジトリの `ChromeExtension/` をデベロッパーモードで読み込む。
拡張のボタンから `getTree()` を実行し、Native Hostと同一ユーザー専用のUNIXソケットを通してアプリへ送る。
拡張の起動時、ブックマークの変更時、約2分ごとのアラームでも全件を取得する。
拡張の処理は直列に実行し、重なった変更イベントをまとめる。
「Read and send to app」は取得だけを実行する。「Check and apply sync」は取得に続いて同期を確認する。
アプリが計画を承認済みか、自動反映の条件を満たしていれば、拡張はブックマークAPIで変更を適用する。

拡張IDは `hgimejephbekmgjfehlmgafofnamihog`、ホスト名は `com.mjun0812.bookmarkbridge`。
ホストの登録スクリプトは、このIDの `allowed_origins` だけを指定し、既存の登録ファイルがある場合は上書きを停止する。
P0の拡張も同じIDなので、同じプロファイルへ同時に読み込まない。
プロファイルを切り替えるときは別のキーを指定し、以前のプロファイルの拡張からの送信を止める。
キーは利用者が付ける識別名であり、Chromeによるプロファイル認証ではない。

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
| 同期               | プレビューと承認、管理フォルダの設定、操作記録                                                     |

初回取得は比較の起点を保存し、変化なしと表示する。
編集と移動が同時に起きた項目は両方を表示する。
ブラウザ間の比較ではルート名の違いも差として表示し、項目の同一性や反映方向は推定しない。
順序の違いは階層一覧で確認する。

URLがあったブラウザからURLが全消失した場合や、不正な形式、未知の項目、保護ルートの欠落を検出した場合は差分の更新を停止する。
ツリーを正常に読み取れても、25件以上、または `max(2, 前回の項目数 / 10)` 件を超える消失を検出すると取得を確認待ちにする。
除算は整数の切り捨てを使う。
確認待ちの間は直前の正常観測を保持する。「同期」タブの「プレビュー」でブラウザ全体と管理フォルダ内の消失件数を確認し、意図した削除なら「意図した削除として確認し、取得前バックアップを保存」を押す。
アプリは直前の観測を `Acquisition Backups/` にHTMLで保存する。保存後は新しい観測で同期プレビューを作成できる。保存先は `~/Library/Application Support/BookmarkBridge/` の下にあり、HTMLはブラウザの標準インポートで手動復旧に使える。

## 管理フォルダの同期

1. 新規Chromeプロファイルを使う場合は、ブックマークバーなどの下に通常のフォルダを作る。このフォルダがあれば、Chrome全体にURLがなくても初回取得できる。Safariを再取得し、Chrome拡張の「Read and send to app」でChromeも再取得する。
2. 「同期」タブの「管理フォルダ」で両側のフォルダを選び、「この対応付けを承認」を押す。
3. 「プレビューへ」を押して「同期プレビューを作成」を選び、管理フォルダのフルパス、反映先ごとの変更、保留理由を確認する。フォルダを選び直した場合は、手順2で新しい対応付けを承認する。
4. 反映範囲を確認し、「この計画を承認してバックアップを保存」を押す。承認済みの計画は次回のChrome取得から進む。「Check and apply sync」を押すと取得を待たずに確認できる。
5. アプリの操作記録で両ブラウザの結果を確認する。

拡張を以前の版から更新した場合は、`chrome://extensions` で再読み込みする。
管理フォルダには通常のフォルダを選ぶ。固定ルートや組織管理の項目は同期の対象外。
アプリはChromeのプロファイルキーと拡張のインストールIDを管理フォルダの承認に結び付ける。
拡張の保存データを消した場合はインストールIDが変わるため、管理フォルダを再承認する。

初回同期では、対応する親フォルダ内でタイトル・URL・種類が一致し、双方で一意に識別できる項目を対応付ける。
一方だけにある項目は追加候補になる。同名項目や同じURLで対応が曖昧な場合は、ブラウザで整理してから再取得する。
初回確定後は、アプリが保存した両ブラウザのIDで項目を追跡する。

前回両側で確定した状態を基準に、タイトル、URL、親フォルダ、並び順を比較する。
競合があれば同期を保留する。プレビューで両ブラウザのフルパスと値を確認し、競合ごとに採用する側を選ぶ。
片側でフォルダを削除し、もう片側でその子孫を編集した場合は、サブツリー単位で採用する側を選ぶ。
管理フォルダ外への移動や、移動を組み合わせて循環が生じる場合は、ブラウザで階層を確認してから再取得する。

初回確定後は、削除と競合を含まない少数の変更を定期取得時に反映する。
削除は計画ごとに承認する。各反映先で影響が25項目以上の場合、または影響が2項目以上で反映前の管理フォルダ配下の10%以上に及ぶ場合は、大量変更として再承認を求める。
空の管理フォルダでは、2項目以上を追加する場合に再承認を求める。
プレビューには、反映先ごとの操作件数、影響項目数、反映前の項目数、割合、再承認の理由を表示する。
取得が失敗した場合や、急減が確認待ちの間は同期を止める。急減の確認後も、同期で行う削除はプレビューで承認する。

書き込み前に、両ブラウザのスナップショットと操作IDをSQLiteに保存する。
Chromeへの作成は一時タイトルで発行し、再取得で作成IDを確定してから正式タイトルに更新する。
通信が中断した場合は、拡張に保存された試行記録を再取得したツリーと比べてから再開する。
作成の結果が確認できない場合は、重複を防ぐため再送を止める。
同期に使うChromeプロファイルを開き、「プレビュー」に表示された対象項目と一時タイトルを確認する。プロファイルキーは「管理フォルダ」の「Chromeの接続設定と詳細」で確認できる。
一時タイトルの項目が残っていたら、対象と同じ項目かを確かめる。Chromeで正式タイトルに直すか、不要な項目を整理する。
見つかった項目や整理した内容を入力し、「確認結果を記録して計画を保留終了」を押す。
計画の操作ID、試行記録、確認結果、反映前バックアップは操作記録に残る。
「Safariを再取得」とChrome拡張の「Read and send to app」で両側を読み直し、変更を確認して新しいプレビューを承認する。
ブラウザのURL表記が計画と一致しない場合も保留する。

### Safariへの書き戻し

通常起動では、承認した管理フォルダへのSafari書き戻しが有効になる。サンプルモードでは同梱データだけを読み取る。 [P3の検証結果とGo判定](docs/p3-safari-plist-verification.md#p3の実データ検証とgo判定)

書き戻しにはSafariの終了が必要。アプリは書き込み前のplistを「Safari Backups」ディレクトリへコピーし、ブックマークと `Sync.Changes` を同じ置換で保存する。
アプリの操作記録は、両ブラウザを再取得して確認したMac上の結果を示す。iPhoneとiPadへの反映は、それぞれの端末で確認する。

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
Safariの権限不足やNative Hostの未接続から回復した場合も、定期取得で両側を読み直す。
開始済みの計画は、再取得で直前の操作結果を確認できた場合に続行する。競合と書き込み結果の未確認が残る間は保留する。

## バックアップからの手動復旧

バックアップは反映前の両ブラウザの全件スナップショットであり、通常は直近30世代を保持する。
保存されたスナップショットの合計が100 MiBを超える場合は、確定済みの古い記録から減らす。
実行中の計画と成否が未確定の操作の証拠は削除しないため、30世代を超えて残る場合がある。
保護した記録だけで容量上限に達した場合は、新しいバックアップと反映の承認を停止する。
この上限はSQLiteのスナップショットに適用する。Safari Writerが置換前に保存する原本のコピーは「Safari Backups」にある。

復旧する世代は「同期」タブの「操作記録」で特定する。反映前の取得日時、両ブラウザの管理フォルダ、変更の種類別の件数を確認できる。Chromeプロファイルキーは「操作の詳細」に表示される。

1. メニューで「同期を一時停止」を押す。インポート前に送信済みの操作の結果を確認し、実行中の計画を終了させる。作成結果が不明な場合は、確認結果を記録して計画を保留終了する。
2. 復旧する世代の「管理フォルダのHTMLを書き出す」を押し、保存先を選ぶ。全階層や項目ID、計画の詳細が必要な場合は「全階層と操作記録を書き出す」で `journal.json`、`safari.json`、`chrome.json` も保存できる。
3. 復旧するブラウザの標準インポートで `safari-managed.html` または `chrome-managed.html` を取り込む。インポートした項目は別途追加されるので、残す項目と重複をブラウザの画面で整理する。

Safariの `Bookmarks.plist` をバックアップで直接置き換えない。

### 復旧後に同期を再開する

ブラウザはインポート時に項目へ新しいIDを割り当てることがある。同じ名前とURLでも、以前のIDを失った項目は同期プレビューに削除と追加として現れる場合がある。

1. 一時停止のまま、アプリの「Safariを再取得」とChrome拡張の「Read and send to app」を実行する。取得が確認待ちになった場合は、消失件数を確認し、意図した整理であれば「意図した削除として確認し、取得前バックアップを保存」を押す。
2. 「同期プレビューを作成」を押し、「同期基準とのIDの差」と両ブラウザへの変更を確認する。復旧した項目に新しいIDが付き、意図しない反映が出る場合は、一時停止を続ける。
3. 新しいIDで対応付け直す場合は、両ブラウザに復旧後の内容をそろえた新しい管理フォルダを用意する。再取得してその組み合わせを承認し、一時停止中のプレビューで初回の対応付けと反映内容を確認する。
4. 反映内容に問題がなければ「再開して再取得」を押す。再開すると通常の自動反映が有効になる。新しい管理フォルダを承認した場合や計画を保留終了した場合は、新しいプレビューを作成して承認する。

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
管理フォルダの対応付け、反映済み項目の対応と両側で確定した同期基準、承認済み計画、操作ID付きのジャーナル、反映直前の両側のスナップショットも同じDBに保存する。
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
共有スキームのテストでは、階層・重複、差分、失敗後の観測保持、プロファイル分離、WAL、Safariの権限拒否を確認する。合成ツリーと一時plistを使い、同期中断からの再開、競合と削除の承認、両方向への反映も確認する。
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
