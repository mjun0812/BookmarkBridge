# BookmarkBridge

[English](README.md)

BookmarkBridgeはSafariとChromeのブックマーク全体を双方向に同期するmacOSのメニューバーアプリ。
片方のブラウザでフォルダやブックマークを追加、更新、移動、並び替え、削除すると、その変更をもう一方のブラウザへ運ぶ。
Chromeとは同梱の拡張とNative Messagingでつながり、比較、バックアップ、同期はすべてMacの中で行う。

## 主な特徴

- Safariのお気に入りとChromeのブックマークバー、Safariのブックマークメニューとその他のブックマークを、配下のフォルダごと同期する
- 最初の同期、競合、削除、大量の変更は、内容を確かめて承認するまで書き込まない
- 書き込む前に両ブラウザの全件を保存し、HTMLに書き出してブラウザの標準インポートで戻せる
- フォルダ、URL、ドメインの除外ルールで、同期しない項目を決められる
- 両ブラウザの階層を並べて表示し、食い違う項目だけに絞ったり、削除や移動をしたりできる
- 同期が途中で止まっても、両ブラウザを読み直し、保存した同期の記録と比べてから続ける
- 日本語と英語で表示する。アプリはmacOSのアプリ言語設定に、拡張はChromeの表示言語設定に従う

## 動作環境

- macOS 14以降。動作はApple SiliconのmacOS 27.2.1で確かめている
- ビルドにXcode(27.2で確認)。初回ビルドではSwift Package ManagerがGRDB 6.29.3を取得するため、インターネット接続が要る
- Google Chrome 134以降の通常版。Beta、Canary、Chromiumなどほかのチャンネルやブラウザには対応しない

## インストール

配布用のビルドは無いので、ソースからビルドする。
Chromeはこのリポジトリの `ChromeExtension/` から拡張を読み込むため、リポジトリは動かさない場所に置く。

```sh
git clone https://github.com/mjun0812/BookmarkBridge.git
cd BookmarkBridge
xcodebuild -project BookmarkBridge.xcodeproj -scheme BookmarkBridge \
  -configuration Debug -destination 'platform=macOS' \
  -derivedDataPath .build/DerivedData -onlyUsePackageVersionsFromResolvedFile build
```

ビルドしたアプリは `~/Applications` か `/Applications` の下へコピーしてから開く。
アプリはこの場所から開いたときだけ、中に入っているNative HostをChromeに登録する。
起動中のBookmarkBridgeがあれば終了し、リポジトリのルートで次のコマンドを実行すると、`~/Applications/BookmarkBridge/` に置ける。

```sh
products="$PWD/.build/DerivedData/Build/Products/Debug"
install_dir="$HOME/Applications/BookmarkBridge"
mkdir -p "$install_dir"
ditto "$products/BookmarkBridge.app" "$install_dir/BookmarkBridge.app"
```

アプリはApp Sandboxを使わず、ローカル開発用のアドホック署名でビルドする。
Xcodeで `BookmarkBridge.xcodeproj` を開き、共有スキーム `BookmarkBridge` を実行してもビルドできる。ただし、上のコマンドは `xcodebuild` の出力先を前提にしている。

## 最初の設定

最初の設定ではSafariを読む権限を与え、Chromeの拡張とつなぎ、最初の同期の内容を確かめる。

1. **フルディスクアクセスを許可する。** 置いた `BookmarkBridge.app` を引数なしで開く。Safariを読めないと、フルディスクアクセスの案内ウィンドウが開く。「フルディスクアクセスの設定を開く」を押し、一覧の `BookmarkBridge` をオンにする。一覧に無ければ、追加ボタン(+)から、「Finderで表示」で示された `BookmarkBridge.app` を加える。許可を確かめると、案内ウィンドウは自動で閉じる。表示が変わらなければ「BookmarkBridgeを再起動」を押す。
2. **Chrome拡張を読み込む。** 同期に使うChromeプロファイルで `chrome://extensions` を開き、デベロッパーモードを有効にする。「パッケージ化されていない拡張機能を読み込む」でリポジトリの `ChromeExtension/` を選ぶ。Chrome Web Storeへの登録は要らない。
3. **プロファイルとつなぐ。** メニューバーの本のアイコンから「BookmarkBridgeを開く」を選ぶ。アプリは拡張が入っているプロファイルを数秒で見つける。1つだけなら、そのプロファイルにタブを開いて自動でつなぎ、タブを閉じる。2つ以上なら、「同期」のページの「確認が必要なこと」に並ぶ一覧から、同期するプロファイルの「このプロファイルと同期」を押す。「同期」のページの上部で、両ブラウザに ✓ と項目の数が出れば、つながっている。
4. **最初の同期を始める。** 両ブラウザを読み取ると、「確認が必要なこと」に「最初の同期の内容を確認してください」が出る。「内容を見る…」で、Safariへの変更とChromeへの変更を確かめてから「同期を開始」を押す。押すまではどちらのブラウザにも書き込まない。同期しないフォルダがあれば、先に「ブックマーク」のページで右クリックして「同期しないようにする」を選ぶ。

Chromeの同期を使わずにGoogleアカウントへサインインしている場合は、最初の同期の前に[Googleアカウントへ保存したブックマーク](docs/guide_ja.md#googleアカウントへ保存したブックマーク)を読む。
つながらないときは、[つながらないとき](docs/guide_ja.md#つながらないとき)の手順で確かめる。

## 基本の使い方

アプリはメニューバーに常駐し、普段は同期の状態を1行で示す。
メニューは状態の1行と、「BookmarkBridgeを開く」「今すぐ同期」「同期を一時停止」「終了」からなる。
一時停止中は「同期を一時停止」が「同期を再開」になる。
対応の要る事柄があると、メニューバーのアイコンが本から注意の印に変わり、状態の1行を押すと「同期」のページが開く。

ウィンドウはサイドバーで次の5つのページを切り替える。

| ページ       | 役割                                                                                         |
| ------------ | -------------------------------------------------------------------------------------------- |
| 同期         | 今の状態、両ブラウザの読み取りの状態、「確認が必要なこと」の一覧、同期の開始と承認、一時停止 |
| 同期の範囲   | 同期するフォルダの組と件数、除外ルールの一覧と追加                                           |
| ブックマーク | 両ブラウザの階層。「差分だけ表示」で食い違う項目に絞る。右クリックで削除や除外、ドラッグで移動 |
| 履歴         | 「同期ログ」で同期と出来事の記録を、「ブラウザの変化」で読み取りごとの変化を見る             |
| 設定         | Chromeとの接続(プロファイルの選び直し)、「ログイン時に起動」                               |

画面と同期の規則の詳しい説明は、[利用者ガイド](docs/guide_ja.md)にまとめている。

## 知っておくこと

**Safariへの書き込みはSafariの終了を待つ。** Safariが起動している間は、Safariのファイルを書き換えない。状態の1行が「Safariを終了したら書き込みます」のときは、Safariを終了するとすぐに書き込み、続けてChromeへの変更を進める。

**承認の要る変更がある。** 最初の同期の後は削除と競合を含まない少数の変更を自動で反映する。競合、削除、大量の変更は、「確認が必要なこと」で内容を確かめて「承認して同期」を押すまで書き込まない。

**書き込む前にバックアップを取る。** 両ブラウザの全件を、直近30世代、合計100 MiBまで残す。「履歴」のページの同期の行からHTMLに書き出し、ブラウザの標準インポートで戻せる。手順は[バックアップからの手動復旧](docs/guide_ja.md#バックアップからの手動復旧)にある。

## データの保存先とアンインストール

アプリのデータは `~/Library/Application Support/BookmarkBridge/` に置く。
同期の記録とバックアップを入れたSQLiteの `observations.sqlite`、読み取り前のバックアップの `Acquisition Backups/`、書き換える前のSafariのplistの `Safari Backups/` があり、どれにもブックマークのタイトルとURLが含まれる。
アプリは `Applications` の下から起動するたびに、Chromeの登録 `~/Library/Application Support/Google/Chrome/NativeMessagingHosts/com.mjun0812.bookmarkbridge.json` を置く。

アンインストールは次の順で行う。

1. 「設定」のページで「ログイン時に起動」をオフにし、BookmarkBridgeを終了する。
2. Chromeの `chrome://extensions` からBookmarkBridge拡張を削除する。
3. Chromeの登録 `~/Library/Application Support/Google/Chrome/NativeMessagingHosts/com.mjun0812.bookmarkbridge.json` を削除する。
4. `Applications` の下に置いたアプリを削除する。フルディスクアクセスを許可した場合は、システム設定からBookmarkBridgeの許可を取り消す。

同期の記録とバックアップも消す場合は、要るバックアップを書き出してから `~/Library/Application Support/BookmarkBridge/` を削除する。
アプリで反映したブックマークはそのままブラウザに残る。

## 開発

テストと署名の検証は、リポジトリのルートで次のコマンドを実行する。
Chrome拡張のテストにはNode.jsが要る。

```sh
xcodebuild -project BookmarkBridge.xcodeproj -scheme BookmarkBridge \
  -configuration Debug -destination 'platform=macOS' \
  -derivedDataPath .build/DerivedData -onlyUsePackageVersionsFromResolvedFile test
codesign --verify --strict .build/DerivedData/Build/Products/Debug/BookmarkBridge.app
scripts/check-safari.sh
node Tests/ChromeApplyTests.js
```

検証用の環境変数、CIで実行する確認、実際のブックマークを使わずに画面を確かめる手順、不具合の報告の仕方は、[開発と検証](docs/development_ja.md)にまとめている。

## ライセンス

BookmarkBridgeは [MIT License](LICENSE) で配布する。
依存ライブラリのライセンスは [THIRD_PARTY_NOTICES](THIRD_PARTY_NOTICES) を参照。
アプリの `Contents/Resources/` には両方を同梱する。
