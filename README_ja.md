# BookmarkBridge

[English](README.md) · [ドキュメント](https://mjunya.com/BookmarkBridge/ja/) · [llms.txt](https://mjunya.com/BookmarkBridge/ja/llms.txt)

BookmarkBridgeはSafariとChromeのブックマーク全体を双方向に同期するmacOSのメニューバーアプリです。
片方のブラウザでフォルダやブックマークを追加、更新、移動、並び替え、削除すると、その変更をもう一方のブラウザへ運びます。
比較、バックアップ、同期はすべてMacの中で行います。

## 主な特徴

- Safariのお気に入りとChromeのブックマークバー、Safariのブックマークメニューとその他のブックマークを、配下のフォルダごと同期します
- 最初の同期、競合、削除、大量の変更は、内容を確かめて承認するまで書き込みません
- 書き込む前に両ブラウザの全件を保存し、HTMLに書き出してブラウザの標準インポートで戻せます
- フォルダ、URL、ドメインの除外ルールで、同期しない項目を決められます
- 両ブラウザの階層を並べて表示し、食い違う項目だけに絞ったり、削除や移動をしたりできます
- 日本語と英語で表示します。アプリはmacOSのアプリ言語設定に、拡張はChromeの表示言語設定に従います

## 動作環境

- macOS 14以降。動作はApple SiliconのmacOS 27.2.1で確かめています
- Google Chrome 134以降の通常版。Beta、Canary、Chromiumなどほかのチャンネルやブラウザには対応しません

## インストール

ターミナルで次のコマンドを実行すると、Homebrewで最新のバージョンを入れられます。

```sh
brew install --cask mjun0812/tap/bookmarkbridge
```

アプリはAppleの公証を受けていないので、ブラウザでリリースのzipをダウンロードして開くのではなく、Homebrewか下のinstall.shで入れてください。
ソースからビルドする手順は[開発と検証](docs/development_ja.md#ソースからビルドする)にあります。

### Homebrewを使わない場合

Homebrewを使わないときは、ターミナルで次のコマンドを実行すると、最新のバージョンを入れられます。

```sh
curl -fsSL https://raw.githubusercontent.com/mjun0812/BookmarkBridge/main/scripts/install.sh | sh
```

バージョンを指定するときは、リリースのタグを `BOOKMARKBRIDGE_VERSION` に付けます。

```sh
curl -fsSL https://raw.githubusercontent.com/mjun0812/BookmarkBridge/main/scripts/install.sh | BOOKMARKBRIDGE_VERSION=v0.8.0 sh
```

スクリプトの中身を読んでから実行するときは、ファイルにダウンロードして読み、`sh` で実行します。

```sh
curl -fsSL -o install.sh https://raw.githubusercontent.com/mjun0812/BookmarkBridge/main/scripts/install.sh
sh install.sh
```

## 最初の設定

最初の設定ではSafariを読む権限を与え、Chromeの拡張とつなぎ、最初の同期の内容を確かめます。

1. **フルディスクアクセスを許可します。** Homebrewで入れたときは、`/Applications/BookmarkBridge.app`を開きます。install.shで入れたときは、install.shがアプリを開きます。Safariを読めないと、フルディスクアクセスの案内ウィンドウが開きます。「フルディスクアクセスの設定を開く」を押し、一覧の`BookmarkBridge`をオンにします。一覧にない場合は、案内の「アプリのパスをコピー」を押します。設定の追加ボタン(+)を押し、Command-Shift-Gでパスを貼り付けてアプリを追加します。許可を確かめると、案内ウィンドウは自動で閉じます。表示が変わらなければ「BookmarkBridgeを再起動」を押します。
2. **Chrome拡張を読み込みます。** BookmarkBridgeの「同期」か「設定」で`chrome://extensions`をコピーします。同期するChromeプロファイルのアドレスバーに貼り付けて開き、デベロッパーモードをオンにします。BookmarkBridgeに表示された`ChromeExtension`フォルダを拡張機能の画面にドラッグします。フォルダが表示されない場合は「パッケージ化されていない拡張機能を読み込む」を押します。Homebrewなら`brew --prefix`が示す場所の下の`share/bookmarkbridge/ChromeExtension`を、install.shなら`~/Applications/BookmarkBridge/ChromeExtension/`を選びます。
3. **プロファイルとつなぎます。** メニューバーの本か注意の印から「BookmarkBridgeを開く」を選びます。アプリは拡張が入っているプロファイルを数秒で見つけます。1つだけなら、そのプロファイルにタブを開いて自動でつなぎ、タブを閉じます。2つ以上なら、「同期」のページの「確認が必要なこと」に並ぶ一覧から、同期するプロファイルの「このプロファイルと同期」を押します。「同期」のページの下部で、両ブラウザに ✓ と項目の数が出れば、つながっています。
4. **最初の同期を始めます。** 両ブラウザを読み取ると、「同期」のページに「今回の変更」が出ます。同期前の両ブラウザのブックマークを手元に残したい場合は「コピーを保存…」を押します。「内容を見る…」で、Safariへの変更とChromeへの変更を確かめてから「同期を開始」を押します。押すまではどちらのブラウザにも書き込みません。同期しないフォルダがあれば、先に「ブックマーク」のページで右クリックして「同期しないようにする」を選びます。

Chromeの同期を使わずにGoogleアカウントへサインインしている場合は、最初の同期の前に[Googleアカウントへ保存したブックマーク](docs/guide_ja.md#googleアカウントへ保存したブックマーク)を読んでください。
つながらないときは、[つながらないとき](docs/guide_ja.md#つながらないとき)の手順で確かめてください。

## 更新

Homebrewで入れたときは `brew upgrade` で、install.shで入れたときはインストールと同じコマンドで更新します。
アプリのデータと設定はそのまま残ります。
更新のたびに、次の2つを行います。

1. **フルディスクアクセスを許可し直します。** 案内の「フルディスクアクセスの設定を開く」を押し、一覧の`BookmarkBridge`をオフにしてからオンにします。まだ読めなければ、削除ボタン(−)で一覧から外し、初回と同じ手順で「アプリのパスをコピー」を使って追加し直します。BookmarkBridgeに戻るとすぐに許可を確認します。
2. **Chrome拡張を再読み込みします。** 同期するプロファイルの `chrome://extensions` で、BookmarkBridge拡張の再読み込みボタンを押します。

## 基本の使い方

アプリはメニューバーに常駐し、普段は同期の状態を1行で示します。
メニューには状態の1行と、「BookmarkBridgeを開く」「今すぐ同期」「同期を一時停止」「終了」があります。Safariへの書き込みが終了待ちのときは「Safariを終了…」も表示します。
一時停止中は「同期を一時停止」が「同期を再開」になります。
対応の要る事柄があると、メニューバーのアイコンが本から注意の印に変わり、状態の1行を押すと「同期」のページが開きます。

ウィンドウはサイドバーで次の5つのページを切り替えます。

| ページ       | 役割                                                                                                         |
| ------------ | ------------------------------------------------------------------------------------------------------------ |
| 同期         | 今の状態、両ブラウザの読み取りの状態、今回の変更と同期の範囲、同期の開始と承認、一時停止                 |
| 同期の範囲   | 同期するフォルダの組と件数、除外ルールの一覧と追加                                                           |
| ブックマーク | 両ブラウザの階層。「差分だけ表示」で食い違う項目に絞ります。右クリックで削除や除外、ドラッグで移動ができます |
| 履歴         | 同期ログ、ブラウザの変化、バックアップの保存と復旧手順                                                       |
| 設定         | Chromeとの接続(プロファイルの選び直し)、「ログイン時に起動」                                                 |

画面と同期の規則の詳しい説明は、[利用者ガイド](docs/guide_ja.md)にまとめています。

## 同期の決まり

**Safariへの書き込みはSafariの終了を待ちます。** 今すぐ反映したいときは、Safariでの作業を保存し、メニューか「同期」のページで「Safariを終了…」を押して確認します。次に自分でSafariを終了するまで待つこともできます。

**承認の要る変更があります。** 最初の同期の後は削除と競合を含まない少数の変更を自動で反映します。競合、削除、大量の変更は、「同期」のページで内容を確かめて「承認して同期」を押すまで書き込みません。

**同期前にバックアップを取ります。** 「履歴」の「バックアップ」では、同期前の自動バックアップを日時で選んで書き出せます。最新の読み取り結果も「コピーを保存…」で保存できます。復旧にはブラウザの標準インポートを使います。[バックアップからの手動復旧](docs/guide_ja.md#バックアップからの手動復旧)に手順があります。

## アンインストール

1. 「設定」のページで「ログイン時に起動」をオフにし、BookmarkBridgeを終了します。
2. Chromeの `chrome://extensions` からBookmarkBridge拡張を削除します。
3. Homebrewで入れたときは、`brew uninstall --cask --zap mjun0812/tap/bookmarkbridge` を実行します。アプリと拡張に加えて、同期の記録とバックアップも消えるので、要るバックアップは先に書き出します。install.shで入れたときは、`~/Applications/BookmarkBridge/` を削除し、[データの保存先](docs/guide_ja.md#データの保存先)にあるファイルを消します。
4. システム設定で、BookmarkBridgeのフルディスクアクセスを取り消します。

アプリで反映したブックマークはそのままブラウザに残ります。

## 開発

テストと署名の検証は、リポジトリのルートで次のコマンドを実行します。
Chrome拡張のテストにはNode.jsが要ります。

```sh
xcodebuild -project BookmarkBridge.xcodeproj -scheme BookmarkBridge \
  -configuration Debug -destination 'platform=macOS' \
  -derivedDataPath .build/DerivedData -onlyUsePackageVersionsFromResolvedFile test
codesign --verify --strict .build/DerivedData/Build/Products/Debug/BookmarkBridge.app
scripts/check-safari.sh
node Tests/ChromeApplyTests.js
```

ソースからのビルド、検証用の環境変数、CIで実行する確認、リリースの手順、実際のブックマークを使わずに画面を確かめる手順、不具合の報告の仕方は、[開発と検証](docs/development_ja.md)にまとめています。

## ライセンス

BookmarkBridgeは [MIT License](LICENSE) で配布します。
依存ライブラリのライセンスは [THIRD_PARTY_NOTICES](THIRD_PARTY_NOTICES) を参照してください。
