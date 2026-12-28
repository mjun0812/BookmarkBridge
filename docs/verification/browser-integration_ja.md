# SafariとChromeの連携を検証する

[English](browser-integration.md)

検証日は2026年11月19日(JST)。

最初の技術検証では、Safariの読み取りと権限、およびChromeのMV3拡張からSwift製Native Messagingホストまでの通信を確認した。
このページの手順は`Probes/BrowserIntegration/`の検証用コードを使う。現行アプリの導入と使い方は[インストール](../start_ja.md)を参照。

| 項目   | 検証環境                                                               |
| ------ | ---------------------------------------------------------------------- |
| Mac    | Apple Silicon、macOS 27.2.1 (26B131)                                   |
| Safari | 27.2                                                                   |
| Chrome | Chrome for Testing 157.0.8103.79、サインインしていない一時プロファイル |
| Swift  | Swift 6.4.2、Xcode 27.2 (27B52)                                        |

## Safariの読み取りと権限

`~/Library/Safari/Bookmarks.plist` のブックマークは、この環境では形式バージョン1のバイナリplistとして取得できた。
ルートを深さ0として、11フォルダと166ブックマーク、最大深さ4を観測した。
`Children` の配列順をReaderの出力に保存した。各項目には `WebBookmarkUUID` があった。
葉のタイトルは `URIDictionary.title`、URLは `URLString` に入っていた。
空フォルダでは `Children` が省略される場合があり、ルート直下にもブックマークがあった。

取得件数には `WebBookmarkTypeProxy` の履歴参照と、`com.apple.ReadingList` の配下を含めていない。
未知の種類は件数を返し、既知の種類で必須項目が欠けたときやplistとして解析できないときはエラーを返す。
実ファイルを3回連続で読み、集計が一致することと前後のファイルのSHA-256が一致することを確かめた。

| Readerの起動方法                                       | 同梱のサンプル | 実ファイル                                                    |
| ------------------------------------------------------ | -------------- | ------------------------------------------------------------- |
| フルディスクアクセスが許可済みのWezTermからCLIを実行   | 読取成功       | 読取成功                                                      |
| 新規のアドホック署名アプリとしてLaunchServicesから起動 | 読取成功       | `NSCocoaErrorDomain 257` (基底エラー: `NSPOSIXErrorDomain 1`) |
| App Sandboxを有効にしたアドホック署名アプリとして起動  | 読取成功       | 同じエラーで拒否                                              |

実機のフルディスクアクセス設定では、WezTermに許可があり、App Sandboxなしの検証アプリには許可がなかった。
この時点ではプライバシー設定を変更せず、検証アプリに許可を追加した場合の動作は未確認だった。
Safariのplistは内部形式のため、対応するmacOSとSafariの組み合わせごとに確認が要る。 [Appleのプライバシーとセキュリティ設定](https://support.apple.com/guide/mac-help/mchl211c911f/mac)、[AppleのApp Sandbox](https://developer.apple.com/documentation/security/app-sandbox)

## Chromeの拡張とNative Messaging

MV3サービスワーカーが `chrome.runtime.sendNativeMessage()` でSwiftホストへpingを送り、pongを得た。
続いて、`chrome.bookmarks.getTree()` のツリーをホストへ送り、同じリクエストIDと発信元、ノード数、JSON本文のSHA-256を含む応答を得た。
成功時の3回の読み取りで、並び順を含むツリーが一致した。
サンプルの8ノードには3件のブックマークがあり、別フォルダにある同一URLを異なるIDで保持していた。
このプロファイルのブックマークの `syncing` はすべて `false` だった。 [Chrome Bookmarks API](https://developer.chrome.com/docs/extensions/reference/api/bookmarks)

ホストマニフェストを置かない場合、Chromeはホストが見つからないと応答した。
`allowed_origins` に別の拡張IDだけを指定すると接続は拒否され、実際の拡張IDを指定すると疎通した。
開発用の拡張IDは `manifest.json` の公開鍵で固定し、`hgimejephbekmgjfehlmgafofnamihog` になることを確認した。
ホストはネイティブバイト順の4バイト長とUTF-8 JSONを受け取り、標準出力に同じ形式で応答する。
応答は計数とハッシュに絞った。 [Chrome Native Messaging](https://developer.chrome.com/docs/extensions/develop/concepts/native-messaging)、[拡張IDを維持するmanifestのkey](https://developer.chrome.com/docs/extensions/reference/manifest/key)

試験用のデータ追加は一時プロファイルでだけ実行した。
拡張自体は読み取り専用で、永続するホスト登録は行っていない。
この時点の検証対象はChrome for Testingの一時プロファイルだった。

## 再現手順

XcodeまたはCommand Line Toolsと `jq` を使う。
Safariのサンプルを検証するには、次を実行する。
XMLとバイナリplistの読取結果が一致すること、階層と並び順、同一URLの保持、特殊項目の除外、不正な入力で失敗することを確認する。

```sh
scripts/check-safari.sh
```

同じMacで権限を比較するには、GUIにログインしている状態で次を実行する。
CLIと2種類の検証アプリの結果を出力する。
実ファイルについては集計だけを出力し、フルディスクアクセスの有無に応じて成功または読取エラーを表示する。

```sh
scripts/check-safari.sh --permissions
```

Chromeの検証には `agent-browser` と [Chrome for Testing](https://developer.chrome.com/docs/automation-and-testing/download-test-binaries) を使う。
引数にはChrome for Testingの実行ファイルの絶対パスを指定する。
標準出力にサンプルツリー、標準エラーに検証の進捗が出る。
実行のたびに一時プロファイルを作るため、ツリー内の日時は変わる。

```sh
scripts/check-chrome.sh "/path/to/Google Chrome for Testing.app/Contents/MacOS/Google Chrome for Testing"
```

## サンプルデータ

- [Safariの合成plist](../../Probes/BrowserIntegration/fixtures/safari-bookmarks.plist)。実ファイルで観測した階層とフィールドを、架空のタイトル、URL、IDで再現した。空フォルダ、ルート直下のリンク、同一URL、除外対象に加え、未知の項目も含めた。
- [Chromeの試験用ツリー](../../Probes/BrowserIntegration/fixtures/chrome-get-tree.json)。一時プロファイルからMV3拡張で取得したツリーをもとに、英語のタイトルと試験用URLを入れた。Chromeが付与したID、順序、保存先のフラグも含む。
