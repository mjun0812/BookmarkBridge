# 開発と検証

[English](development.md)

BookmarkBridgeを開発する方向けに、ソースからのビルド、テスト、検証用環境の作り方、リリース手順、ドキュメントの更新ルールをまとめます。
配布版を使う場合は[インストール](start_ja.md)を、日常の操作は[日常の同期と承認](guide/sync_ja.md)を参照してください。

## リポジトリ構成

`macos/`にMacアプリ、同期処理、Native Host、Swiftのテストを置いています。`macos/BookmarkBridge.xcodeproj`の共有スキーム`BookmarkBridge`でアプリとNative Hostを一緒にビルドすると、Native Hostが`BookmarkBridge.app/Contents/MacOS/BookmarkBridgeNativeHost`に入ります。依存ライブラリはGRDBだけで、Swift Package Managerが`-onlyUsePackageVersionsFromResolvedFile`で固定したバージョンを取得します。

Chromeは`chrome/extension/`をビルドせずに読み込みます。拡張機能のテストは`chrome/tests/`にあります。リリース用のzipには`chrome/extension/`の中身を`ChromeExtension/`として同梱します。配布や検証用のスクリプトは`scripts/`に、そのテストは`scripts/tests/`にあります。

## ソースからビルドする

ビルドにはXcode(27.2で確認)が必要です。初回ビルドではSwift Package ManagerがGRDB 6.29.3を取得するため、インターネット接続が必要です。Chromeはリポジトリの`chrome/extension/`から拡張機能を読み込むため、リポジトリは移動しない場所へ置きます。

```sh
git clone https://github.com/mjun0812/BookmarkBridge.git
cd BookmarkBridge
xcodebuild -project macos/BookmarkBridge.xcodeproj -scheme BookmarkBridge \
  -configuration Debug -destination 'platform=macOS' \
  -derivedDataPath .build/DerivedData -onlyUsePackageVersionsFromResolvedFile build
```

ビルドしたアプリは`~/Applications`か`/Applications`の下へコピーしてから開きます。アプリはこの場所から起動したときだけ、内蔵のNative HostをChromeへ登録します。

Homebrewで入れたBookmarkBridgeがある場合は、同じバンドルIDのアプリを1つにするため、確認用ビルドを置く前にcaskを外します。

```sh
brew uninstall --cask mjun0812/tap/bookmarkbridge
```

起動中のBookmarkBridgeがあれば終了し、リポジトリのルートで次のコマンドを実行して`~/Applications/BookmarkBridge/`へ置きます。

```sh
products="$PWD/.build/DerivedData/Build/Products/Debug"
install_dir="$HOME/Applications/BookmarkBridge"
mkdir -p "$install_dir"
ditto "$products/BookmarkBridge.app" "$install_dir/BookmarkBridge.app"
```

確認が終わったらBookmarkBridgeを終了し、確認用ビルドを削除してからcaskを入れ直します。

```sh
rm -rf "$HOME/Applications/BookmarkBridge/BookmarkBridge.app"
brew install --cask mjun0812/tap/bookmarkbridge
```

Homebrewはアプリを自動で開かないため、`/Applications/BookmarkBridge.app`を一度起動します。起動するまでChromeの登録は削除した確認用ビルドを指したままです。

ローカル開発用のアドホック署名でビルドされ、アプリにバージョン番号は入りません。Xcodeで`macos/BookmarkBridge.xcodeproj`を開いて共有スキーム`BookmarkBridge`を実行してもビルドできます。初期設定は[Safariの読み取りを許可する](start_ja.md#safariの読み取りを許可する)から始め、[Chrome拡張機能を読み込む](start_ja.md#chrome拡張機能を読み込む)ではリポジトリの`chrome/extension/`を読み込みます。

## 開発用ビルドとChromeの登録

`~/Applications`と`/Applications`の外から起動した開発用ビルド(Xcodeからの実行や`xcodebuild`出力先からの起動)はChromeへ登録しません。このとき拡張機能は既存の登録が指す別ビルドのNative Hostを通して接続します。Native Hostのメッセージ形式を変えたビルドでは接続できない場合があるため、新しいビルドを`~/Applications/BookmarkBridge/`など`Applications`の下へ置いて起動し、登録を更新します。

## 試験用に保存先を分ける

試験用に保存先を分けるときは、アプリとNative Hostの両方で環境変数`BOOKMARKBRIDGE_HOME`に同じ絶対パスを指定します。UNIXソケットの制限により、保存先と`/bridge.sock`を合わせて103バイト以内のパスを使います。通常のChrome登録では環境変数を渡せないため、試験ではNative Hostを起動するラッパーが必要です。

`BOOKMARKBRIDGE_HOME`を指定したアプリは普段の環境と次の点で分離されます。

- 置き場所にかかわらずChromeへ登録せず、「確認が必要なこと」にも登録の項目を出しません。
- 設定(一時停止の状態とChromeとの接続)を普段とは別の領域`com.mjun0812.BookmarkBridge.isolated.<識別子>`に保存します。識別子は`BOOKMARKBRIDGE_HOME`のSHA-256を16進で表した先頭16文字です。
- Chromeのプロファイルを`$BOOKMARKBRIDGE_HOME/Chrome`から読みます。
- 関連付けではChromeを開かず、開くはずのプロファイルのディレクトリ名とURLを`$BOOKMARKBRIDGE_HOME/chrome-launch.json`へ書き出します。

Safariのファイルも環境変数で差し替えられます。`BOOKMARKBRIDGE_SAFARI_BOOKMARKS`に絶対パスを指定すると、`~/Library/Safari/Bookmarks.plist`の代わりにそのファイルを読み書きします。`BOOKMARKBRIDGE_HOME`、`BOOKMARKBRIDGE_SAFARI_BOOKMARKS`、`BOOKMARKBRIDGE_SAFARI_APP`の3つを指定した場合に限り、`BOOKMARKBRIDGE_SAFARI_APP`のバンドルIDのアプリをSafariの代わりとして扱い、そのアプリの起動中は書き込まず終了を検知して書き込みます。`~/Library/Safari/Bookmarks.plist`への書き込みは環境変数にかかわらず常にSafariの起動を確認します。

## テスト

テストはリポジトリのルートで次のコマンドを実行します。手元で実行するにはXcodeとNode.jsが必要です。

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

共有スキームのテストは、階層、重複、差分、失敗後の観測保持、プロファイル分離、WAL、Safari権限拒否を検証します。合成ツリーと一時plistを使い、中断後の再開、競合と削除の承認、双方向反映も検証します。Chrome反映のテストは実処理で計画を作ってSQLiteに保存し、再起動後に検証します。統合テストはアプリ内蔵のNative Hostを子プロセス起動し、長さ付きメッセージがUNIXソケット経由でアプリに届くまでを検証します。`chrome/tests/ChromeApplyTests.js`はChrome APIを差し替え、拡張機能の書き込み範囲と保護条件を検証します。

テストはChromeのパスと起動処理を差し替えるため、普段のChromeを開かずそのファイルも読みません。

## CIで確認する項目

GitHub Actions(`.github/workflows/ci.yml`)はmainへのpushとPRごとに次の項目を検証します。

- 共有スキームのテスト
- アプリと内蔵Native Hostの署名
- `LICENSE`と`THIRD_PARTY_NOTICES`がアプリの`Contents/Resources/`に同梱されていること(`cmp`で比較)
- Safari WriterのCLIを単独でビルドできること
- Chrome拡張機能の構文と書き込み処理
- 画面が`DisclosureGroup`などの開閉で情報を隠していないこと

最後の項目は、詳細内容を常時表示するかシートまたは別ページで表示する方針を守るためのチェックです。「ブックマーク」のフォルダ開閉は対象外とし、`macos/App`内で`DisclosureGroup`、`OutlineGroup(`、`isExpanded:`を探して`DisclosureGroup(isExpanded: $expanded)`を除いた件数が0であることを確認します。

```sh
test "$(grep -rnE 'DisclosureGroup|OutlineGroup\(|isExpanded:' macos/App | grep -vc 'DisclosureGroup(isExpanded: \$expanded)')" = 0
```

## リリース

リリースはmainのCIが通ったコミットに`vX.Y.Z`形式のタグを付けてpushすると作成されます。

```sh
git tag v0.9.0
git push origin v0.9.0
```

タグをpushするとGitHub Actions(`.github/workflows/release.yml`)が`macos-26`ランナーで次の手順を実行します。

1. `scripts/package-release.sh`がRelease構成でApple SiliconとIntelの両対応アプリをビルドし、アプリとChrome拡張機能を`BookmarkBridge.zip`へまとめ、SHA-256を`BookmarkBridge.zip.sha256`へ出力します。
2. `scripts/tests/InstallTests.sh`がそのzipを`install.sh`で一時HOMEへインストールして検証します。
3. 2つのファイルを添付したリリースを、自動生成リリースノート付きで作成します。

タグの`v`の後ろが0〜65535の整数3つをドットでつないだ形(先頭ゼロ不可)でない場合はビルドせず失敗します。これはChrome拡張機能のバージョン仕様に合わせた制約です。ランナー既定のXcodeでビルドし、使ったバージョンはビルドログに出力されます。

リリース作成後、`homebrew`ジョブが`ubuntu-latest`ランナーでtap `mjun0812/homebrew-tap`の`Casks/bookmarkbridge.rb`を更新します。`BookmarkBridge.zip.sha256`を取得して`version`と`sha256`を書き換え、`chore: bump bookmarkbridge to <バージョン>`のコミットをtapのmainへpushします。すでに同じ値なら何もpushしません。

tapの更新にはリポジトリのenvironment `homebrew-tap`のsecret `HOMEBREW_TAP_TOKEN`を使います。ジョブが失敗しても作成したリリースは残るため、原因を直してから`gh run rerun <実行のID> --failed`で再実行するかtapのcaskを手動更新します。

アプリと拡張機能のバージョンはタグから決まります。`package-release.sh`はビルド引数とzip内の`manifest.json`にだけバージョンを入れ、リポジトリ内の`chrome/extension/manifest.json`とXcodeプロジェクトは書き換えません。

### リリースノートの自動分類

リリースノートではPRのラベルごとに見出しを分けます(`.github/release.yml`)。リポジトリ内のブランチからPRを開くと、タイトル先頭の種類に応じて`.github/workflows/label-pr.yml`が自動でラベルを付けます。フォークからのPRやDependabotのPRは手動でラベルを付けてください。

| PRタイトルの種類 | ラベル | リリースノートの見出し |
| --- | --- | --- |
| `feat` | `enhancement` | New Features |
| `fix` | `bug` | Bug Fixes |
| `docs` | `documentation` | Documentation |
| そのほか | なし | Other Changes |

タイトルを変えても既存のラベルは外れないため、種類を変えたときは手動で直します。

### リリース前のローカル検証

タグを付ける前に手元で同じzipの作成と`install.sh`・cask更新のテストを実行できます。テストは外部コマンドを差し替えて一時環境で動くため、手元のアプリや設定に触れません。

```sh
scripts/package-release.sh 0.9.0
sh scripts/tests/InstallTests.sh .build/release
sh scripts/tests/HomebrewCaskTests.sh
```

リリース作成前にワークフローが失敗した場合は、修正コミットをmainへ入れた後に`git push --delete origin v0.9.0`と`git tag -d v0.9.0`でタグを削除してから付け直します。

## 実ブラウザでの検証と設計記録

実際のChrome接続と画面操作は、テスト用Chromeプロファイルと専用のmacOSユーザー(Safari用)で手動確認します。同期を始めるとブラウザのブックマーク全体が対象になるため、普段使うプロファイルやSafariでは試さないでください。

過去の検証記録と設計判断は次の資料にあります。

- [Safariの読み取りとChromeのNative Messagingの検証](verification/browser-integration_ja.md)
- [Safariへの書き込み方式の比較](verification/safari-writer-investigation_ja.md)
- [plistに書き戻す方式を選んだ理由](adr/safari-plist-writer_ja.md)
- [Safari Writerでplistへの書き戻しを検証する手順](verification/safari-plist-writeback_ja.md)

## 検証用インスタンスで画面を確認する

`scripts/verify-app.sh`を使うと、実際のブックマークを操作せず同期計画や競合の画面を確認できます。このスクリプトは検証用ツリー(`macos/Tests/Fixtures/verify-*`)を使う隔離インスタンスを起動します。実行にはPython 3が必要で、各サブコマンドの結果は1行のJSONで出力されます。

検証用インスタンスの動作は次のとおりです。

- 保存先を`/tmp/bookmarkbridge-verify`、Safariファイルをコピーした基準ツリーに差し替えます。
- `BOOKMARKBRIDGE_HOME`を指定するためChrome登録に触れません。
- 見本のChromeプロファイルを配置し、`chrome-launch.json`のトークンをビルド済みアプリのNative Host経由で返して関連付けを済ませます。
- ChromeツリーもNative Host経由で送信し、起動中は最後に送ったツリーを60秒ごとに再送します。
- 計算機(`com.apple.calculator`)をSafariの代わりとして扱い、起動・終了でSafari終了待ち画面を確認できます。

検証用インスタンスは普段のBookmarkBridgeと同時起動できません。検証前に普段のBookmarkBridgeをメニューの「終了」で終了し、検証後に起動し直してください。ログイン時起動の登録は分離されないため、検証中は「ログイン時に起動」を切り替えないでください。

検証手順は次のとおりです。

1. 検証用インスタンスを起動します。出力の`observations`にSafariの67件とChromeの66件がそろいます。

   ```sh
   scripts/verify-app.sh start .build/DerivedData/Build/Products/Debug/BookmarkBridge.app
   ```

2. メニューバーから「BookmarkBridgeを開く」を選び、「同期」の「今回の変更」で「詳細…」を開いて内容を確認し、「完了」で閉じてください。「同期の範囲」で同期対象62件、ルールで除外0件、対応付け不可3件を確認します。「3件を確認」で一覧を開き、「完了」で閉じてから「62件を同期」を押します。
3. `scripts/verify-app.sh chrome macos/Tests/Fixtures/verify-chrome-baseline.json --poll`を実行します。応答の`syncPhase`が`synced`になり最初の同期が完了します。
4. `scripts/verify-app.sh safari macos/Tests/Fixtures/verify-safari-changed.plist`と`scripts/verify-app.sh chrome macos/Tests/Fixtures/verify-chrome-changed.json --poll`を実行します。「確認が必要なこと」に6種類の競合が各1件表示されます。
5. 「すべて解決」を押し、すべての競合で「Chromeを採用」を選びます。「今回の変更」の「削除する4件を確認…」で承認して「完了」を押し、「承認して同期」を押します(承認後は`--poll`を付けて送りません)。
6. 「履歴」に承認待ちの同期と完了した最初の同期の2行が表示されることを確認します。
7. `scripts/verify-app.sh status`の`safariSHA256`が手順4の`safari`出力と一致することを確認します。
8. `scripts/verify-app.sh stop`で終了し、一時ディレクトリと設定領域を削除します。

## 診断ログ

開発中にApple Loggerの診断ログを確認するには次のコマンドを実行します。

```sh
log stream --info --predicate 'subsystem == "com.mjun0812.BookmarkBridge"'
```

## 不具合の報告

不具合は[GitHub Issues](https://github.com/mjun0812/BookmarkBridge/issues)へ報告してください。
macOS、Safari、Chromeのバージョン、再現手順、期待した動作、実際の動作を記載します。データベースやバックアップ、スクリーンショットを添付する場合は、ブックマークのタイトルやURLを含まない共有可能な合成データで再現してください。

## ドキュメントの更新

ドキュメントは`README_ja.md`と`docs/`の`*_ja.md`を基準とします。変更時は日本語版を先に編集し、同じ変更で対応する英語版(`README.md`や`docs/*.md`)を見出し・段落・箇条書き・表まで1対1で更新します。アプリとChrome拡張機能のUI文言を変える場合も日英両方を更新します。

### ドキュメントサイトのビルドと確認

Rspressは`docs/`のMarkdownから日英のサイトを生成します。`docs/verification/`と`docs/adr/`はGitHub上で管理し、サイトからは原稿へ直接リンクします。

ページを追加・変更した場合は`website/rspress.config.ts`のグループと順序を更新します。ページ間のリンクにはGitHub上でも開ける相対リンクを使います。Node.js 24とnpmで次のコマンドを実行してサイトを確認します。

```sh
cd website
npm ci
npm run build
npm run preview
```

表示されたURLの`/BookmarkBridge/`で英語版、`/BookmarkBridge/ja/`で日本語版を確認できます。ビルド時に`check-build.mjs`が日英の`llms.txt`、`llms-full.txt`、および全内部リンクとアンカーを検証します。PRでビルドと検証が通り、mainへマージされるとGitHub Actionsが公開します。
