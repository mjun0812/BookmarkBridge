<div align="center">
  <h1><img src="website/docs/public/bookmark.svg" alt="アプリアイコン" width="40" height="40" align="top" hspace="6">BookmarkBridge</h1>

  <p>
    <a href="https://github.com/mjun0812/BookmarkBridge/releases/latest"><img src="https://shieldcn.dev/github/release/mjun0812/BookmarkBridge.svg?variant=secondary&size=xs" width="17%" height="32" alt="最新リリース"></a>
    <a href="https://github.com/mjun0812/BookmarkBridge/actions/workflows/ci.yml"><img src="https://shieldcn.dev/github/ci/mjun0812/BookmarkBridge.svg?workflow=ci.yml&branch=main&variant=secondary&size=xs" width="12%" height="32" alt="mainのCI"></a>
    <a href="LICENSE"><img src="https://shieldcn.dev/github/license/mjun0812/BookmarkBridge.svg?variant=secondary&size=xs&logo=false" width="12%" height="32" alt="MITライセンス"></a>
    <a href="#動作環境"><img src="https://shieldcn.dev/badge/macOS%2014%2B-000000.svg?size=xs&logo=apple&logoColor=white" width="14%" height="32" alt="macOS 14以降"></a>
    <a href="docs/start_ja.md#safariの読み取りを許可する"><img src="https://shieldcn.dev/badge/Safari-1a5fe0.svg?size=xs&logo=safari&logoColor=white&valueColor=white" width="10%" height="32" alt="Safariの読み取りを許可する"></a>
    <a href="docs/start_ja.md#chrome拡張機能を読み込む"><img src="https://shieldcn.dev/badge/Chrome%20134%2B-f2a11c.svg?size=xs&logo=googlechrome" width="16%" height="32" alt="Chrome 134以降と接続する"></a>
    <a href="https://github.com/sponsors/mjun0812"><img src="https://shieldcn.dev/badge/Sponsor-ea4aaa.svg?size=xs&logo=githubsponsors&logoColor=white" width="12%" height="32" alt="GitHub Sponsors"></a>
  </p>

  <p>
    <a href="#インストール"><strong>インストール</strong></a> ·
    <a href="https://mjunya.com/BookmarkBridge/ja/">ガイド</a> ·
    <a href="README.md">English</a> ·
    <a href="https://mjunya.com/BookmarkBridge/ja/llms.txt">llms.txt</a> ·
    <a href="https://github.com/sponsors/mjun0812">スポンサー</a>
  </p>

  <img src="docs/assets/sync.svg#ja" alt="Safariのお気に入りとChromeのブックマークバーに同じブックマークが並ぶ様子">
</div>

BookmarkBridgeはSafariとChromeのブックマークを双方向に同期するmacOSのメニューバーアプリです。
ブックマークの比較、同期、バックアップはすべてMac上で行います。

## 主な特徴

- Safariのお気に入りとChromeのブックマークバー、Safariのブックマークメニューとその他のブックマークを、配下のフォルダごと同期します
- どちらのブラウザでブックマークやフォルダを追加、編集、移動、並べ替え、削除しても、もう一方に反映します
- 最初の同期、競合、削除、大量の変更は、内容を確かめて承認するまで書き込みません
- 書き込む前に両ブラウザの全件を保存し、HTMLに書き出してブラウザの標準インポートで戻せます
- フォルダ、URL、ドメインの除外ルールで、同期しない項目を決められます
- 両ブラウザの階層を並べて表示し、食い違う項目だけに絞ったり、削除や移動をしたりできます
- 日本語と英語で表示します。アプリはmacOSのアプリ言語設定に、拡張はChromeの表示言語設定に従います

## 動作環境

- macOS 14以降
- Google Chrome 134以降

## インストール

ターミナルで次のコマンドを実行すると、Homebrewで最新のバージョンを入れられます。

```sh
brew install --cask mjun0812/tap/bookmarkbridge
```

ソースからビルドする手順は[開発と検証](docs/development_ja.md#ソースからビルドする)にあります。

### Homebrewを使わない場合

Homebrewを使わないときは、ターミナルで次のコマンドを実行すると、最新のバージョンを入れられます。

```sh
curl -fsSL https://raw.githubusercontent.com/mjun0812/BookmarkBridge/main/scripts/install.sh | sh
```

[スクリプトの確認方法とバージョンの指定](docs/start_ja.md#インストールスクリプトのオプション)

## 最初の設定

1. [Safariの読み取りを許可します](docs/start_ja.md#safariの読み取りを許可する)。アプリを開き、フルディスクアクセスでBookmarkBridgeをオンにします。
2. [Chromeと接続します](docs/start_ja.md#chrome拡張機能を読み込む)。同期するプロファイルの`chrome://extensions`から`ChromeExtension`フォルダを読み込みます。
3. [最初の同期](docs/guide/first-sync_ja.md)で両方のブラウザへの変更を確認します。最初の同期を承認するまで、同期による書き込みはありません。

## 基本の使い方

メニューバーのしおりのアイコンで同期の状態を確認します。注意の印が出たら、メニューの先頭の行を押して対応が必要な項目を開きます。

ウィンドウはサイドバーで次の5つのページを切り替えます。

| ページ       | 役割                                                                                                               |
| ------------ | ------------------------------------------------------------------------------------------------------------------ |
| 同期         | 今の状態、両ブラウザの読み取りの状態、今回の変更と承認、同期の範囲と同期するフォルダの組、除外ルールの一覧と追加 |
| ブックマーク | 両ブラウザの階層。「差分のみ」で食い違う項目に絞ります。右クリックで削除や除外、ドラッグで移動ができます           |
| 履歴         | 同期ログ、ブラウザの変化                                                                                           |
| バックアップ | 今の内容の保存、保存したバックアップの確認・反映・書き出し                                                         |
| 設定         | 外観の切り替え、Chromeとの接続(プロファイルの選び直し)、「ログイン時に起動」                                 |

[日常の同期と承認](docs/guide/sync_ja.md) · [同期が進まないとき](docs/guide/troubleshooting_ja.md) · [バックアップと復旧](docs/guide/backups_ja.md)

## 更新

[更新とアンインストール](docs/guide/update_ja.md)でインストール方法ごとの手順を確認します。更新後はフルディスクアクセスの再許可とChrome拡張の再読み込みが必要です。

## 開発

テストと署名の検証は、リポジトリのルートで次のコマンドを実行します。
Chrome拡張のテストにはNode.jsが要ります。

```sh
xcodebuild -project macos/BookmarkBridge.xcodeproj -scheme BookmarkBridge \
  -configuration Debug -destination 'platform=macOS' \
  -derivedDataPath .build/DerivedData -onlyUsePackageVersionsFromResolvedFile test
codesign --verify --strict .build/DerivedData/Build/Products/Debug/BookmarkBridge.app
node chrome/tests/ChromeApplyTests.js
```

ソースからのビルド、検証用の環境変数、CIで実行する確認、リリースの手順、実際のブックマークを使わずに画面を確かめる手順、不具合の報告の仕方は、[開発と検証](docs/development_ja.md)にまとめています。

## ライセンス

BookmarkBridgeは [MIT License](LICENSE) で配布します。
依存ライブラリのライセンスは [THIRD_PARTY_NOTICES](THIRD_PARTY_NOTICES) を参照してください。
