# インストール

[English](start.md)

MacでSafariとChromeのブックマークを同期するには、macOS 14以降とGoogle Chrome 134以降の通常版が必要です。Beta、Canary、Chromiumには対応していません。

すでにアプリを入れた方は、[Safariの権限の設定](#safariの読み取りを許可する)、[Chromeとの接続](guide/chrome_ja.md)、[更新](guide/update_ja.md)のうち必要な手順に進みます。

アプリはAppleの公証を受けていません。ブラウザでzipを直接開かず、Homebrewかインストールスクリプトを使ってください。

## Homebrewを使う

ターミナルで次のコマンドを実行します。

```sh
brew install --cask mjun0812/tap/bookmarkbridge
```

Finderで「アプリケーション」を開き、`BookmarkBridge.app`を起動します。

## Homebrewを使わない場合

ターミナルで次のコマンドを実行します。[スクリプトの確認やバージョンの指定](#インストールスクリプトのオプション)もできます。

```sh
curl -fsSL https://raw.githubusercontent.com/mjun0812/BookmarkBridge/main/scripts/install.sh | sh
```

スクリプトが`~/Applications/BookmarkBridge/`にアプリと拡張機能を入れ、アプリを開きます。

## Safariの読み取りを許可する

Safariのブックマークを読み取るには、BookmarkBridgeにフルディスクアクセスを許可します。すでにSafariの項目数が表示されている場合は、[Chromeとの接続](guide/chrome_ja.md)に進めます。

1. BookmarkBridgeの案内で「フルディスクアクセスの設定を開く」を押します。
2. 一覧で「BookmarkBridge」をオンにします。一覧にない場合は「＋」から、起動した`BookmarkBridge.app`を追加します。
3. BookmarkBridgeに戻ります。案内が自動で閉じたら、メニューバーから「BookmarkBridgeを開く」を選び、「同期」でSafariの読み取りを確認します。

**アプリが見つからない場合**はv0.8.0の案内で「Finderで表示」を押すと場所が分かります。「アプリのパスをコピー」がある場合は、コピーしてから「＋」を押し、Command-Shift-Gでパスを貼り付けます。

案内が閉じない場合は「BookmarkBridgeを再起動」を押します。更新後に読めなくなった場合は[権限を許可し直します](guide/update_ja.md)。

続いて[Chrome拡張を読み込み、同期するプロファイルを選びます](guide/chrome_ja.md)。

## インストールスクリプトのオプション

バージョンを指定するときは、リリースのタグを`BOOKMARKBRIDGE_VERSION`に付けます。

```sh
curl -fsSL https://raw.githubusercontent.com/mjun0812/BookmarkBridge/main/scripts/install.sh | BOOKMARKBRIDGE_VERSION=v0.8.0 sh
```

スクリプトの中身を読んでから実行するときは、ファイルにダウンロードして読み、`sh`で実行します。

```sh
curl -fsSL -o install.sh https://raw.githubusercontent.com/mjun0812/BookmarkBridge/main/scripts/install.sh
sh install.sh
```
