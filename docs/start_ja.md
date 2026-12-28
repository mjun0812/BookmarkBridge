# インストール

[English](start.md)

BookmarkBridgeを使うには、macOS 14以降とGoogle Chrome 134以降が必要です。
アプリをすでに入れている場合は、[Safariの読み取りを許可する](#safariの読み取りを許可する)、[Chromeと接続する](guide/chrome_ja.md)、[更新とアンインストール](guide/update_ja.md)のうち必要な手順へ進みます。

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
すでにSafariの項目数が表示されている場合は、[Chromeと接続する](guide/chrome_ja.md)へ進みます。

システム設定の「フルディスクアクセス」でBookmarkBridgeをオンにする流れは次のとおりです。

![システム設定のフルディスクアクセスでBookmarkBridgeを許可する手順](assets/full-disk-access.svg#ja)

1. BookmarkBridgeの案内で「フルディスクアクセスの設定を開く」を押します。
2. 一覧で「BookmarkBridge」をオンにします。
   一覧にない場合は「＋」から起動した`BookmarkBridge.app`を追加します。アプリの場所が分からないときは、案内の「アプリのパスをコピー」を押してから「＋」を開き、Command-Shift-Gでパスを貼り付けます。「Finderで表示」でも場所を確認できます。
3. BookmarkBridgeに戻ります。案内が自動で閉じたら、メニューバーから「BookmarkBridgeを開く」を選び、「同期」でSafariの読み取りを確認します。

許可しても案内が閉じない場合は「BookmarkBridgeを再起動」を押します。
アプリを更新した後にSafariを読めなくなった場合は、[フルディスクアクセスを許可し直します](guide/update_ja.md#権限を許可し直し拡張機能を更新する)。

Safariの読み取りができたら、[Chromeと接続する](guide/chrome_ja.md)へ進みます。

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
