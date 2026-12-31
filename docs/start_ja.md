# インストールと初期設定

[English](start.md)

BookmarkBridgeを使うには、macOS 14以降とGoogle Chrome 134以降が必要です。
アプリを入れたあと、Safariの読み取り許可とChrome拡張機能の接続まで済ませると最初の同期へ進めます。
アプリをすでに入れている場合は、[Safariの読み取りを許可する](#safariの読み取りを許可する)、[Chrome拡張機能を読み込む](#chrome拡張機能を読み込む)、[更新とアンインストール](guide/update_ja.md)のうち必要な手順へ進みます。

## Homebrewでインストールする

ターミナルで次のコマンドを実行します。

```sh
brew install --cask mjun0812/tap/bookmarkbridge
```

Finderで「アプリケーション」を開き、`BookmarkBridge.app`を起動します。

## インストールスクリプトでインストールする

Homebrewを使わない場合は、ターミナルで次のコマンドを実行します。

```sh
curl -fsSL https://raw.githubusercontent.com/mjun0812/BookmarkBridge/main/scripts/install.sh | sh
```

スクリプトが`~/Applications/BookmarkBridge/`にアプリとChrome拡張機能を入れ、アプリを開きます。
スクリプトの内容を確認してから実行する方法や、バージョンを指定する方法は[インストールスクリプトのオプション](#インストールスクリプトのオプション)にあります。

## Safariの読み取りを許可する

Safariのブックマークを読み取るには、BookmarkBridgeにフルディスクアクセスを許可します。
すでにSafariの項目数が表示されている場合は、[Chrome拡張機能を読み込む](#chrome拡張機能を読み込む)へ進みます。

システム設定の「フルディスクアクセス」でBookmarkBridgeをオンにする流れは次のとおりです。

![システム設定のフルディスクアクセスでBookmarkBridgeを許可する手順](assets/full-disk-access.svg#ja)

1. BookmarkBridgeの案内で「フルディスクアクセスの設定を開く」を押します。
2. 一覧で「BookmarkBridge」をオンにします。
   一覧にない場合は「＋」から起動した`BookmarkBridge.app`を追加します。アプリの場所が分からないときは、案内の「アプリのパスをコピー」を押してから「＋」を開き、Command-Shift-Gでパスを貼り付けます。「Finderで表示」でも場所を確認できます。
3. BookmarkBridgeに戻ります。許可が確認されると案内が閉じて「同期」画面が自動で開くので、Safariの読み取りを確認します。

許可しても案内が閉じない場合は「BookmarkBridgeを再起動」を押します。
アプリを更新した後にSafariを読めなくなった場合は、[フルディスクアクセスを許可し直します](guide/update_ja.md#権限を許可し直し拡張機能を更新する)。

## Chrome拡張機能を読み込む

BookmarkBridgeが同期できるChromeプロファイルは一度に1つです。
Chromeの`chrome://extensions`でデベロッパーモードをオンにし、拡張機能フォルダを読み込みます。

![Chromeの拡張機能画面でデベロッパーモードをオンにしてChromeExtensionを読み込む手順](assets/chrome-extensions.svg#ja)

1. 同期したいプロファイルでChromeを開き、アドレスバーに`chrome://extensions`を貼り付けて開きます。
2. 「デベロッパーモード」をオンにします。
3. 「パッケージ化されていない拡張機能を読み込む」を押し、インストール方法に応じた次のフォルダを選びます。

| インストール方法 | 読み込むフォルダ |
| --- | --- |
| Homebrew | ターミナルで`brew --prefix`を実行して表示された場所から`share` → `bookmarkbridge` → `ChromeExtension` |
| インストールスクリプト | ホームフォルダから`Applications` → `BookmarkBridge` → `ChromeExtension` |
| ソースからビルド | リポジトリ内の`chrome/extension/` |

BookmarkBridgeの案内に`ChromeExtension`フォルダが表示されている場合は、そのフォルダをChromeの拡張機能画面へドラッグしても読み込めます。「Chromeを開いて案内」を押すと`chrome://extensions`をコピーしてChromeを前面に表示し、操作箇所の近くに吹き出しの案内を表示します。拡張機能の読み込みを検知すると案内は自動で閉じます。

## Chromeとの接続を確認する

「同期」画面を開いていない場合は、メニューバーから「BookmarkBridgeを開く」を選びます。
拡張機能を入れたプロファイルが1つだけなら自動で接続します。接続時にChromeのタブが一度開き、自動で閉じます。

拡張機能を入れたプロファイルが複数ある場合は、「確認が必要なこと」で同期したいプロファイルの「このプロファイルと同期」を押します。
「同期」にSafariとChromeの両方のチェックマークと項目数が表示されたら、[最初の同期](guide/first-sync_ja.md)へ進みます。

Chromeに接続できない場合は、[拡張機能とプロファイルを確認します](guide/troubleshooting_ja.md#chromeに接続できない)。プロファイルの変更や再接続・通信の仕組みは[Chrome接続とデータ保存](guide/connection_ja.md)を参照してください。

## インストールスクリプトのオプション

バージョンを指定してインストールするときは、リリースのタグを`BOOKMARKBRIDGE_VERSION`に設定します。

```sh
curl -fsSL https://raw.githubusercontent.com/mjun0812/BookmarkBridge/main/scripts/install.sh | BOOKMARKBRIDGE_VERSION=v0.9.0 sh
```

スクリプトの中身を読んでから実行するときは、ファイルに保存して内容を確認したうえで`sh`を実行します。

```sh
curl -fsSL -o install.sh https://raw.githubusercontent.com/mjun0812/BookmarkBridge/main/scripts/install.sh
sh install.sh
```
