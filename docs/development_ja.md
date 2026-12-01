# 開発と検証

[English](development.md)

この文書はBookmarkBridgeを開発する人に向けて、テストの実行、検証用の環境の作り方、ドキュメントの更新の約束をまとめる。
アプリのビルドと配置の手順は[README](../README_ja.md#インストール)に、画面と同期の規則は[利用者ガイド](guide_ja.md)にある。

## 構成

リポジトリはMacアプリ、Native Host、Chrome拡張の3つでできている。
Xcodeプロジェクト `BookmarkBridge.xcodeproj` の共有スキーム `BookmarkBridge` が、アプリとNative Hostをまとめてビルドし、Native Hostをアプリの中の `BookmarkBridge.app/Contents/MacOS/BookmarkBridgeNativeHost` に入れる。
Chrome拡張は `ChromeExtension/` にあり、ビルドせずにそのまま読み込む。
依存ライブラリはGRDBだけで、Swift Package Managerが `-onlyUsePackageVersionsFromResolvedFile` で固定したバージョンを取得する。

## 開発用のビルドとChromeの登録

`~/Applications` と `/Applications` の外から起動した開発用のビルドは、Chromeに登録しない。Xcodeの実行や `xcodebuild` の出力先から起動したビルドが当たる。
このとき拡張は、すでにある登録が指す別のビルドのNative Hostを通してつながる。そのため、Native Hostが解読するメッセージの形を変えたビルドでは、つながらないことがある。
登録を新しいビルドへ向けるには、そのビルドを `~/Applications/BookmarkBridge/` などの `Applications` の下へ置いて起動する。

## 保存先を分ける

試験用に保存先を分けるときは、アプリとNative Hostの両方で、環境変数 `BOOKMARKBRIDGE_HOME` に同じ絶対パスを指定する。
UNIXソケットの制限があるので、保存先と `/bridge.sock` を合わせて103バイト以内のパスを使う。
通常のChromeの登録では環境変数を渡せないので、試験ではNative Hostを起動するラッパーが要る。

`BOOKMARKBRIDGE_HOME` を指定したアプリは普段の環境と次の点で分かれる。

- 置き場所にかかわらずChromeへ登録せず、「確認が必要なこと」にも登録の項目を出さない
- 設定(同期の一時停止の状態とChromeとの接続)を、普段とは別の領域 `com.mjun0812.BookmarkBridge.isolated.<識別子>` に保存する。識別子は `BOOKMARKBRIDGE_HOME` の値のSHA-256を16進で表した先頭16文字なので、保存先ごとに領域が分かれる
- Chromeのプロファイルを `$BOOKMARKBRIDGE_HOME/Chrome` から読む
- 結び付けではChromeを開かず、開くはずのプロファイルのディレクトリ名と結び付けのページのURLを `$BOOKMARKBRIDGE_HOME/chrome-launch.json` に書く

Safariのファイルも差し替えられる。
`BOOKMARKBRIDGE_SAFARI_BOOKMARKS` に絶対パスを指定すると、アプリは `~/Library/Safari/Bookmarks.plist` の代わりにそのファイルをSafariのブックマークとして読み書きする。
`BOOKMARKBRIDGE_HOME`、`BOOKMARKBRIDGE_SAFARI_BOOKMARKS`、`BOOKMARKBRIDGE_SAFARI_APP` の3つを指定したときだけ、`BOOKMARKBRIDGE_SAFARI_APP` に書いたバンドルIDのアプリをSafariの代わりとする。このときアプリは、`BOOKMARKBRIDGE_SAFARI_BOOKMARKS` のファイルへ、そのアプリの起動中は書き込まず、その終了を検知して書き込む。
`~/Library/Safari/Bookmarks.plist` への書き込みは環境変数にかかわらず、常にSafariの起動を確かめる。

## テスト

テストはリポジトリのルートで次のコマンドを実行する。
手元で実行するにはXcode、`jq`、Node.jsが要る。

```sh
xcodebuild -project BookmarkBridge.xcodeproj -scheme BookmarkBridge \
  -configuration Debug -destination 'platform=macOS' \
  -derivedDataPath .build/DerivedData -onlyUsePackageVersionsFromResolvedFile test
codesign --verify --strict .build/DerivedData/Build/Products/Debug/BookmarkBridge.app
codesign --verify --strict .build/DerivedData/Build/Products/Debug/BookmarkBridge.app/Contents/MacOS/BookmarkBridgeNativeHost
scripts/check-safari.sh
node --check ChromeExtension/service-worker.js
node --check ChromeExtension/popup.js
node Tests/ChromeApplyTests.js
```

共有スキームのテストは、階層、重複、差分、失敗の後の観測の保持、プロファイルの分離、WAL、Safariの権限の拒否を確かめる。
合成したツリーと一時的なplistを使い、同期が中断した後の再開、競合と削除の承認、両方向への反映も確かめる。
Chromeへの反映のテストは実際の処理で計画を作ってSQLiteに保存し、再起動した後に比べる。
統合テストはアプリの中のNative Hostを子プロセスとして起動し、長さ付きのメッセージがUNIXソケットを通ってアプリに届くまでを確かめる。
拡張の書き込みのテスト `Tests/ChromeApplyTests.js` は、Chrome APIを差し替えて、書き込む範囲と保護の条件を確かめる。
テストはChromeの場所とChromeを開く処理を差し替えて渡すので、普段のChromeを開かず、そのファイルも読まない。

## CIで確かめること

GitHub Actions(`.github/workflows/ci.yml`)は、mainへのpushとpull requestのたびに次のものを確かめる。

- 共有スキームのテスト
- アプリと、アプリの中のNative Hostの署名
- `LICENSE` と `THIRD_PARTY_NOTICES` がアプリの `Contents/Resources/` に同梱されていること(`cmp` で比べる)
- Safariのパーサーの検証(`scripts/check-safari.sh`)と、Chrome拡張のテスト
- 画面が `DisclosureGroup` などの開閉で情報を隠していないこと

最後の項目は画面の詳しい内容を常に表示するか、ボタンで開くシートか別のページに表示するという約束を守るためにある。
「ブックマーク」のページの階層のフォルダの開閉は対象外なので、`App` の中で `DisclosureGroup`、`OutlineGroup(`、`isExpanded:` を探し、`DisclosureGroup(isExpanded: $expanded)` を除いた数が0であることを確かめる。

```sh
test "$(grep -rnE 'DisclosureGroup|OutlineGroup\(|isExpanded:' App | grep -vc 'DisclosureGroup(isExpanded: \$expanded)')" = 0
```

## 実際のブラウザで確かめる

実際のChromeとの接続と画面の操作は、テスト用のChromeプロファイルと、隔離した環境のSafariを使って手で確かめる。
同期を始めると、そのブラウザのブックマーク全体が同期の対象になるので、普段使うプロファイルやSafariでは試さない。
アプリはログインしているmacOSユーザーのSafariのブックマークを読み書きするので、Safariは専用のmacOSユーザーで試す。

Safariの読み取りとChrome Native Messagingの初期の検証は、[P0の検証記録](p0_ja.md)にある。
開発用のSafari Writerと、専用の環境での試験の手順は、[plist書き戻しの検証手順](p3-safari-plist-verification_ja.md)にある。
Safariへの書き込みの設計の判断は[ADR 006](adr/006-safari-plist-writer_ja.md)にある。

## 検証用のインスタンスで画面を確かめる

`scripts/verify-app.sh` を使うと、実際のブックマークを使わずに、同期の内容と競合を画面で確かめられる。
このスクリプトは検証用の木(`Tests/Fixtures/verify-*`)を読む検証用のインスタンスを起動する。
実行にはPython 3が要り、各サブコマンドは結果を1行のJSONで出すので、`jq` で確かめられる。

検証用のインスタンスは普段のデータとChromeに触れない。

- 保存先を `/tmp/bookmarkbridge-verify` に、Safariのファイルをそこへコピーした基準の木に、必ず差し替える
- `BOOKMARKBRIDGE_HOME` を指定して起動するので、Chromeの登録に触れない
- 起動するときに、見本のChromeのプロファイル(`Chrome/Local State` と `Chrome/Default/Secure Preferences`)を置く。アプリが `chrome-launch.json` に書いた合図を、ビルドしたアプリの中のNative Hostを通して送り、結び付けを済ませるので、普段のChromeは開かない
- Chromeの木は同じNative Hostを通して拡張と同じ形のメッセージで送り、起動中は最後に送った木を60秒ごとに送り直す
- 計算機(`com.apple.calculator`)をSafariの代わりにする。計算機を起動するとSafariが起動中、終了するとSafariが終了したものとして、Safariの終了を待つ画面を確かめられる。普段のSafariを開いていても、検証用のインスタンスの書き込みは止まらない

検証用のインスタンスは普段のBookmarkBridgeと同時には動かせない。
`start` は、BookmarkBridgeのプロセスが動いているときと、前回の `stop` が済んでいないときは、何も変えずに止まる。
検証の前に普段のBookmarkBridgeをメニューの「終了」で終了し、検証の後に起動し直す。
ログイン時の起動の登録は検証用のインスタンスと分かれていないので、検証中は「ログイン時に起動」を切り替えない。

検証は次の順で行い、この順で進める間は、どちらのブラウザのブックマークにも書き込まない。

1. 検証用のインスタンスを起動する。出力の `observations` に、Safariの67件とChromeの66件がそろう。

   ```sh
   scripts/verify-app.sh start .build/DerivedData/Build/Products/Debug/BookmarkBridge.app
   ```

2. メニューバーの本のアイコンから「BookmarkBridgeを開く」を選ぶ。サイドバーに「同期」「同期の範囲」「ブックマーク」「履歴」「設定」の5つが並び、「同期」のページが開く。状態の見出しの横に「同期を開始」があり、「確認が必要なこと」に、最初の同期の内容と対応付けを決められない項目が1行ずつ出ている。「内容を見る…」と「項目を見る…」でシートを開いて確かめ、「範囲を見る」で「同期の範囲」のページを確かめる。「同期」のページに戻って「同期を開始」を押すと、スイッチが出る。
3. `scripts/verify-app.sh chrome Tests/Fixtures/verify-chrome-baseline.json --poll` を実行する。応答の `syncPhase` が `synced` になり、最初の同期が完了する。
4. `scripts/verify-app.sh safari Tests/Fixtures/verify-safari-changed.plist` と `scripts/verify-app.sh chrome Tests/Fixtures/verify-chrome-changed.json --poll` を実行する。「確認が必要なこと」に、6種類の競合をまとめた1行と、対応付けを決められない項目が出る。
5. 競合の「選ぶ…」でシートを開き、競合を順に選ぶ。最後の1件を選ぶとシートが閉じ、削除の項目が出る。「削除を見る…」でチェックを入れて「完了」を押し、「承認して同期」を押すと、「同期しています…」になる。承認した同期は拡張の確認(`--poll`)で進むので、この後は `--poll` を付けて送らない。
6. 「履歴」のページに、承認して待っている同期と、完了した最初の同期の2行が出る。
7. `scripts/verify-app.sh status` の `safariSHA256` が、手順4の `safari` の出力と同じことを確かめる。
8. `scripts/verify-app.sh stop` で終了する。一時的な場所と、その保存先の設定の領域を消す。

## 診断ログ

開発中にApple Loggerの診断ログを見るには、次のコマンドを使う。

```sh
log stream --info --predicate 'subsystem == "com.mjun0812.BookmarkBridge"'
```

## 不具合の報告

不具合は[GitHub Issues](https://github.com/mjun0812/BookmarkBridge/issues)に報告する。
macOS、Safari、Chromeのバージョンと、再現の手順、期待した動作、実際の動作を書く。
ブックマークのタイトルやURLが入ったデータベース、バックアップ、スクリーンショットを添えるときは、共有できる合成データで再現する。

## ドキュメントの更新

文書の内容は `README_ja.md` と `docs/` の `*_ja.md` を基準にする。
文書を変えるときは日本語版を先に編集し、同じ変更で対応する英語版の `README.md` か `docs/` の文書を更新する。
英語版は日本語版の翻訳として、見出し、段落、箇条書き、表を1対1で対応させる。
アプリとChrome拡張の表示の文言を変えるときは、英語と日本語の両方を更新する。
