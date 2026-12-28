# 開発と検証

[English](development.md)

この文書はBookmarkBridgeを開発する人に向けて、ソースからのビルド、テストの実行、検証用の環境の作り方、リリースの手順、ドキュメントの更新の約束をまとめます。
配布版を使う場合は[インストール](start_ja.md)、日常の操作は[利用者ガイド](guide_ja.md)を参照してください。

## 構成

`macos/`にはMacアプリ、同期処理、Native HostとSwiftのテストを置いています。`macos/BookmarkBridge.xcodeproj`の共有スキーム`BookmarkBridge`でアプリとNative Hostを一緒にビルドすると、Native Hostが`BookmarkBridge.app/Contents/MacOS/BookmarkBridgeNativeHost`に入ります。
依存ライブラリはGRDBだけで、Swift Package Managerが`-onlyUsePackageVersionsFromResolvedFile`で固定したバージョンを取得します。

Chromeは`chrome/extension/`をビルドせずに読み込みます。拡張のテストは`chrome/tests/`にあります。
リリース用のzipには`chrome/extension/`の中身を`ChromeExtension/`として同梱します。配布や検証用のスクリプトは`scripts/`に、そのテストは`scripts/tests/`にあります。

## ソースからビルドする

ビルドにはXcode(27.2で確認)が要ります。初回ビルドではSwift Package ManagerがGRDB 6.29.3を取得するため、インターネット接続が要ります。
Chromeはリポジトリの`chrome/extension/`から拡張を読み込むため、リポジトリは動かさない場所に置きます。

```sh
git clone https://github.com/mjun0812/BookmarkBridge.git
cd BookmarkBridge
xcodebuild -project macos/BookmarkBridge.xcodeproj -scheme BookmarkBridge \
  -configuration Debug -destination 'platform=macOS' \
  -derivedDataPath .build/DerivedData -onlyUsePackageVersionsFromResolvedFile build
```

ビルドしたアプリは `~/Applications` か `/Applications` の下へコピーしてから開きます。
アプリはこの場所から開いたときだけ、中に入っているNative HostをChromeに登録します。
Homebrewで入れたBookmarkBridgeがあれば、同じバンドルIDのアプリを1つにするため、確認用のビルドを置く前にcaskを外します。

```sh
brew uninstall --cask mjun0812/tap/bookmarkbridge
```

起動中のBookmarkBridgeがあれば終了し、リポジトリのルートで次のコマンドを実行すると、`~/Applications/BookmarkBridge/` に置けます。

```sh
products="$PWD/.build/DerivedData/Build/Products/Debug"
install_dir="$HOME/Applications/BookmarkBridge"
mkdir -p "$install_dir"
ditto "$products/BookmarkBridge.app" "$install_dir/BookmarkBridge.app"
```

確認が終わったら、BookmarkBridgeを終了し、確認用のビルドを消してから、caskを入れ直します。

```sh
rm -rf "$HOME/Applications/BookmarkBridge/BookmarkBridge.app"
brew install --cask mjun0812/tap/bookmarkbridge
```

Homebrewはアプリを開かないので、`/Applications/BookmarkBridge.app` を一度開きます。開くまで、Chromeの登録は消した確認用のビルドを指したままです。

ローカル開発用のアドホック署名でビルドし、アプリにバージョンは入りません。
Xcodeで`macos/BookmarkBridge.xcodeproj`を開き、共有スキーム`BookmarkBridge`を実行してもビルドできます。ただし、上のコマンドは`xcodebuild`の出力先を前提にしています。
初期設定は[Safariの読み取りを許可する](start_ja.md#safariの読み取りを許可する)から始めます。[Chromeとの接続](guide/chrome_ja.md)ではリポジトリの`chrome/extension/`を読み込みます。

## 開発用のビルドとChromeの登録

`~/Applications` と `/Applications` の外から起動した開発用のビルドは、Chromeに登録しません。Xcodeの実行や `xcodebuild` の出力先から起動したビルドが当たります。
このとき拡張は、すでにある登録が指す別のビルドのNative Hostを通してつながります。そのため、Native Hostが解読するメッセージの形を変えたビルドでは、つながらないことがあります。
登録を新しいビルドへ向けるには、そのビルドを `~/Applications/BookmarkBridge/` などの `Applications` の下へ置いて起動します。

## 保存先を分ける

試験用に保存先を分けるときは、アプリとNative Hostの両方で、環境変数 `BOOKMARKBRIDGE_HOME` に同じ絶対パスを指定します。
UNIXソケットの制限があるので、保存先と `/bridge.sock` を合わせて103バイト以内のパスを使います。
通常のChromeの登録では環境変数を渡せないので、試験ではNative Hostを起動するラッパーが要ります。

`BOOKMARKBRIDGE_HOME` を指定したアプリは普段の環境と次の点で分かれます。

- 置き場所にかかわらずChromeへ登録せず、「確認が必要なこと」にも登録の項目を出しません
- 設定(同期の一時停止の状態とChromeとの接続)を、普段とは別の領域 `com.mjun0812.BookmarkBridge.isolated.<識別子>` に保存します。識別子は `BOOKMARKBRIDGE_HOME` の値のSHA-256を16進で表した先頭16文字なので、保存先ごとに領域が分かれます
- Chromeのプロファイルを `$BOOKMARKBRIDGE_HOME/Chrome` から読みます
- 結び付けではChromeを開かず、開くはずのプロファイルのディレクトリ名と結び付けのページのURLを `$BOOKMARKBRIDGE_HOME/chrome-launch.json` に書きます

Safariのファイルも差し替えられます。
`BOOKMARKBRIDGE_SAFARI_BOOKMARKS` に絶対パスを指定すると、アプリは `~/Library/Safari/Bookmarks.plist` の代わりにそのファイルをSafariのブックマークとして読み書きします。
`BOOKMARKBRIDGE_HOME`、`BOOKMARKBRIDGE_SAFARI_BOOKMARKS`、`BOOKMARKBRIDGE_SAFARI_APP` の3つを指定したときだけ、`BOOKMARKBRIDGE_SAFARI_APP` に書いたバンドルIDのアプリをSafariの代わりとします。このときアプリは、`BOOKMARKBRIDGE_SAFARI_BOOKMARKS` のファイルへ、そのアプリの起動中は書き込まず、その終了を検知して書き込みます。
`~/Library/Safari/Bookmarks.plist` への書き込みは環境変数にかかわらず、常にSafariの起動を確かめます。

## テスト

テストはリポジトリのルートで次のコマンドを実行します。
手元で実行するにはXcodeとNode.jsが要ります。

```sh
xcodebuild -project macos/BookmarkBridge.xcodeproj -scheme BookmarkBridge \
  -configuration Debug -destination 'platform=macOS' \
  -derivedDataPath .build/DerivedData -onlyUsePackageVersionsFromResolvedFile test
codesign --verify --strict .build/DerivedData/Build/Products/Debug/BookmarkBridge.app
codesign --verify --strict .build/DerivedData/Build/Products/Debug/BookmarkBridge.app/Contents/MacOS/BookmarkBridgeNativeHost
node --check chrome/extension/service-worker.js
node --check chrome/extension/popup.js
node chrome/tests/ChromeApplyTests.js
```

共有スキームのテストは、階層、重複、差分、失敗の後の観測の保持、プロファイルの分離、WAL、Safariの権限の拒否を確かめます。
合成したツリーと一時的なplistを使い、同期が中断した後の再開、競合と削除の承認、両方向への反映も確かめます。
Chromeへの反映のテストは実際の処理で計画を作ってSQLiteに保存し、再起動した後に比べます。
統合テストはアプリの中のNative Hostを子プロセスとして起動し、長さ付きのメッセージがUNIXソケットを通ってアプリに届くまでを確かめます。
`chrome/tests/ChromeApplyTests.js`ではChrome APIを差し替え、拡張が書き込む範囲と保護の条件を確かめます。
テストはChromeの場所とChromeを開く処理を差し替えて渡すので、普段のChromeを開かず、そのファイルも読みません。

## CIで確かめること

GitHub Actions(`.github/workflows/ci.yml`)は、mainへのpushとpull requestのたびに次のものを確かめます。

- 共有スキームのテスト
- アプリと、アプリの中のNative Hostの署名
- `LICENSE` と `THIRD_PARTY_NOTICES` がアプリの `Contents/Resources/` に同梱されていること(`cmp` で比べる)
- Safari WriterのCLIを単独でビルドできること
- Chrome拡張の構文と書き込み処理
- 画面が `DisclosureGroup` などの開閉で情報を隠していないこと

最後の項目は画面の詳しい内容を常に表示するか、ボタンで開くシートか別のページに表示するという約束を守るためにあります。
「ブックマーク」のページの階層のフォルダの開閉は対象外なので、`macos/App`の中で`DisclosureGroup`、`OutlineGroup(`、`isExpanded:`を探し、`DisclosureGroup(isExpanded: $expanded)`を除いた数が0であることを確かめます。

```sh
test "$(grep -rnE 'DisclosureGroup|OutlineGroup\(|isExpanded:' macos/App | grep -vc 'DisclosureGroup(isExpanded: \$expanded)')" = 0
```

## リリース

リリースは、mainのCIが通ったコミットに `vX.Y.Z` の形のタグを付けてpushすると作られます。

```sh
git tag v0.8.0
git push origin v0.8.0
```

タグのpushで、GitHub Actions(`.github/workflows/release.yml`)が `macos-26` のランナーで次の順に進みます。

1. `scripts/package-release.sh` が、Releaseの構成でApple SiliconとIntelの両方のコードを持つアプリをビルドし、アプリとChrome拡張を `BookmarkBridge.zip` にまとめ、そのSHA-256を `BookmarkBridge.zip.sha256` に書きます。
2. `scripts/tests/InstallTests.sh`が、そのzipをinstall.shで一時のHOMEへ入れて確かめます。
3. 2つのファイルを添付したリリースを、自動生成のリリースノートで作ります。

タグの `v` の後が0から65535の整数3つを点でつないだ形でなければ、ビルドせずに失敗し、リリースは作られません。01のように0で始まる整数も受け付けません。これはChromeが拡張のバージョンとして受け付ける形です。
配るアプリはランナーの既定のXcodeでビルドします。Xcodeのバージョンは固定せず、使ったバージョンはビルドのステップの記録に出ます。

リリースを作った後に、別のジョブ `homebrew` が `ubuntu-latest` のランナーで、tap `mjun0812/homebrew-tap` のcask `Casks/bookmarkbridge.rb` を更新します。
ジョブは公開された `BookmarkBridge.zip.sha256` をダウンロードし、caskの `version` と `sha256` の行をタグのバージョンとそのSHA-256に書き換え、`chore: bump bookmarkbridge to <バージョン>` のコミットをtapのmainへpushします。
caskがすでにそのバージョンとSHA-256なら、何もpushせずに終わります。
tapへのpushでtapのCIが動き、新しいcaskを入れて確かめます。

tapへの書き込みには、このリポジトリのenvironment `homebrew-tap` のsecret `HOMEBREW_TAP_TOKEN` に、`mjun0812/homebrew-tap` の内容を書き込めるトークンを登録しておきます。
`homebrew` ジョブはこのトークンだけを持ち、このリポジトリを取り出しません。
SHA-256が16進の64文字でないとき、caskの `version` か `sha256` の行がちょうど1つでないとき、ダウンロードできないときは、tapへpushせずに失敗します。
ジョブが失敗しても、作ったリリースは残ります。
原因を直してから `gh run rerun <実行のID> --failed` でジョブを再実行するか、tapのcaskを手で直します。

アプリと拡張のバージョンはタグから決まります。`package-release.sh`はバージョンをビルドの引数とzipの中の拡張の`manifest.json`にだけ入れ、リポジトリの`chrome/extension/manifest.json`とXcodeプロジェクトは書き換えません。
そのため次のリリースからは、リポジトリのmanifestの `version` と配ったバージョンが合わなくなります。この違いは開発用に読み込んだ拡張のバージョンの表示にだけ出ます。

リリースノートでは、前のリリースからのPRをラベルごとに次の見出しへ分けます(`.github/release.yml`)。
このリポジトリのブランチからPRを開くと、タイトルの先頭の種類に応じて`.github/workflows/label-pr.yml`がラベルを付けます。PRを編集したときや開き直したとき、ブランチにプッシュしたときにも実行します。
フォークからのPRやDependabotがワークフローを起動した場合は、書き込み権限がないため、ラベルを手で付けてください。

| PRのタイトルの種類 | ラベル          | リリースノートの見出し |
| ------------------ | --------------- | ---------------------- |
| `feat`             | `enhancement`   | New Features           |
| `fix`              | `bug`           | Bug Fixes              |
| `docs`             | `documentation` | Documentation          |
| ほかの種類         | なし            | Other Changes          |

タイトルを変えても、前に付いたラベルは外れません。種類を変えたときは、ラベルを手で直します。

タグを付ける前に、手元で同じzipを作り、install.shの試験を通せます。
試験は一時のHOMEで、`curl`、`pgrep`、`osascript`、`open`、`sleep` を差し替えて動くので、手元のアプリとデータに触れません。

```sh
scripts/package-release.sh 0.8.0
sh scripts/tests/InstallTests.sh .build/release
```

caskの更新も手元で試せます。
試験は `homebrew` ジョブのスクリプトをworkflowから取り出し、`curl` と `git clone` を差し替えて、一時の場所に作ったtapに対して実行するので、ネットワーク、HOME、Gitの設定に触れません。

```sh
sh scripts/tests/HomebrewCaskTests.sh
```

リリースを作る前にworkflowが失敗したときは、原因を直したコミットをmainに入れ、`git push --delete origin v0.8.0` と `git tag -d v0.8.0` でタグを消してから、付け直します。

## 実際のブラウザで確かめる

実際のChromeとの接続と画面の操作は、テスト用のChromeプロファイルと、隔離した環境のSafariを使って手で確かめます。
同期を始めると、そのブラウザのブックマーク全体が同期の対象になるので、普段使うプロファイルやSafariでは試さないでください。
アプリはログインしているmacOSユーザーのSafariのブックマークを読み書きするので、Safariは専用のmacOSユーザーで試してください。

### 検証記録と設計判断

- [Safariの読み取りとChromeのNative Messagingの検証](verification/browser-integration_ja.md)
- [Safariへの書き込み方式の比較](verification/safari-writer-investigation_ja.md)
- [plistに書き戻す方式を選んだ理由](adr/safari-plist-writer_ja.md)
- [Safari Writerでplistへの書き戻しを検証する手順](verification/safari-plist-writeback_ja.md)

## 検証用のインスタンスで画面を確かめる

`scripts/verify-app.sh` を使うと、実際のブックマークを使わずに、同期の内容と競合を画面で確かめられます。
このスクリプトは検証用の木(`macos/Tests/Fixtures/verify-*`)を読む検証用のインスタンスを起動します。
実行にはPython 3が要り、各サブコマンドは結果を1行のJSONで出すので、`jq` で確かめられます。

検証用のインスタンスは普段のデータとChromeに触れません。

- 保存先を `/tmp/bookmarkbridge-verify` に、Safariのファイルをそこへコピーした基準の木に、必ず差し替えます
- `BOOKMARKBRIDGE_HOME` を指定して起動するので、Chromeの登録に触れません
- 起動するときに、見本のChromeのプロファイル(`Chrome/Local State` と `Chrome/Default/Secure Preferences`)を置きます。アプリが `chrome-launch.json` に書いた合図を、ビルドしたアプリの中のNative Hostを通して送り、結び付けを済ませるので、普段のChromeは開きません
- Chromeの木は同じNative Hostを通して拡張と同じ形のメッセージで送り、起動中は最後に送った木を60秒ごとに送り直します
- 計算機(`com.apple.calculator`)をSafariの代わりにします。計算機を起動するとSafariが起動中、終了するとSafariが終了したものとして、Safariの終了を待つ画面を確かめられます。普段のSafariを開いていても、検証用のインスタンスの書き込みは止まりません

検証用のインスタンスは普段のBookmarkBridgeと同時には動かせません。
`start` は、BookmarkBridgeのプロセスが動いているときと、前回の `stop` が済んでいないときは、何も変えずに止まります。
検証の前に普段のBookmarkBridgeをメニューの「終了」で終了し、検証の後に起動し直してください。
ログイン時の起動の登録は検証用のインスタンスと分かれていないので、検証中は「ログイン時に起動」を切り替えないでください。

検証は次の順で行い、この順で進める間は、どちらのブラウザのブックマークにも書き込みません。

1. 検証用のインスタンスを起動します。出力の `observations` に、Safariの67件とChromeの66件がそろいます。

   ```sh
   scripts/verify-app.sh start .build/DerivedData/Build/Products/Debug/BookmarkBridge.app
   ```

2. メニューバーの注意の印から「BookmarkBridgeを開く」を選びます。「同期」のページで「今回の変更」の「詳細…」を開きます。「同期の範囲」で同期対象62件、ルールで除外0件、対応付け待ち3件を確認し、「項目を見る…」で3件の内訳を確認します。「範囲を見る」でフォルダの組を確認し、「同期」のページに戻って「同期を開始」を押すと「自動同期」のスイッチが出ます。
3. `scripts/verify-app.sh chrome macos/Tests/Fixtures/verify-chrome-baseline.json --poll`を実行します。応答の`syncPhase`が`synced`になり、最初の同期が完了します。
4. `scripts/verify-app.sh safari macos/Tests/Fixtures/verify-safari-changed.plist`と`scripts/verify-app.sh chrome macos/Tests/Fixtures/verify-chrome-changed.json --poll`を実行します。「確認が必要なこと」に、6種類の競合が各1件と表示されます。
5. 競合の「選ぶ…」でシートを開き、すべて「Chromeを採用」を選びます。「今回の変更」でSafariから3件、Chromeから1件の削除を確認します。「削除する4件を確認…」でチェックを入れて「完了」を押し、「承認して同期」を押すと、「同期しています…」になります。承認した同期は拡張の確認(`--poll`)で進むので、この後は`--poll`を付けて送りません。
6. 「履歴」のページに、承認して待っている同期と、完了した最初の同期の2行が出ます。
7. `scripts/verify-app.sh status` の `safariSHA256` が、手順4の `safari` の出力と同じことを確かめます。
8. `scripts/verify-app.sh stop` で終了します。一時的な場所と、その保存先の設定の領域を消します。

## 診断ログ

開発中にApple Loggerの診断ログを見るには、次のコマンドを使います。

```sh
log stream --info --predicate 'subsystem == "com.mjun0812.BookmarkBridge"'
```

## 不具合の報告

不具合は[GitHub Issues](https://github.com/mjun0812/BookmarkBridge/issues)に報告してください。
macOS、Safari、Chromeのバージョンと、再現の手順、期待した動作、実際の動作を書いてください。
ブックマークのタイトルやURLが入ったデータベース、バックアップ、スクリーンショットを添えるときは、共有できる合成データで再現してください。

## ドキュメントの更新

文書の内容は `README_ja.md` と `docs/` の `*_ja.md` を基準にします。
文書を変えるときは日本語版を先に編集し、同じ変更で対応する英語版の `README.md` か `docs/` の文書を更新します。
英語版は日本語版の翻訳として、見出し、段落、箇条書き、表を1対1で対応させます。
アプリとChrome拡張の表示の文言を変えるときは、英語と日本語の両方を更新します。

### ドキュメントサイトを確認する

Rspressは`docs/`のMarkdownから日英のサイトを生成します。`docs/verification/`の検証記録と`docs/adr/`の設計判断はGitHubで管理し、サイトからは原稿に直接リンクします。

利用者向けの記事は1ページずつ、同じ名前の`*_ja.md`と`*.md`に書き、先頭の見出しをページ名にします。ページを追加したら`website/rspress.config.ts`で表示するグループと順序を指定します。別のページへはGitHubでも開ける相対リンクを使います。

Node.js 24とnpmを使い、リポジトリ直下から次のコマンドを実行します。

```sh
cd website
npm ci
npm run build
npm run preview
```

表示されたURLの`/BookmarkBridge/`で英語版、`/BookmarkBridge/ja/`で日本語版を確認できます。各言語の`llms.txt`はページ別のMarkdownへの索引で、`llms-full.txt`には全文が入ります。原稿やサイトの設定を変えたら再ビルドします。PRではビルドと生成物を検証し、mainへの反映後にGitHub Actionsが公開します。
