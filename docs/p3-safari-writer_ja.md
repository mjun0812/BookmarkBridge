# P3 Safari Writerの事前検証

[English](p3-safari-writer.md)

この文書は2026-11-19時点の候補比較を記録したもの。採用方式、検証手順、翌日の判断はそれぞれの記録を参照。 [ADR-006](adr/006-safari-plist-writer_ja.md) · [plist書き戻しの検証手順](p3-safari-plist-verification_ja.md) · [P3の実データ検証とGo判定](p3-safari-plist-verification_ja.md#p3の実データ検証とgo判定)

当時は、専用環境でSafariの標準UIをAccessibility APIで操作する方式を先に試す方針だった。合成データを入れたAppKitの入力欄では、別プロセスから値を書き換えて再取得できた。手動反映の候補にはSafariのHTMLインポートがあり、BookmarkBridgeの既存のバックアップ機能で同形式のHTMLを書き出せる。事前検証の時点ではSafari実機での操作とiCloud伝播が未検証だったため、Go/No-Goは保留した。

2026-11-19に、Apple Silicon、macOS 27.2.1 (26B131)、Safari 27.2 (22625.2.8.11.9)、Xcode 27.2 (27B52)で調査した。Safari本体に対してはアプリのバージョンとスクリプト用語辞書を調べた。実行した検証は合成データに限定し、普段使いのSafariのブックマークとiCloudは操作していない。対象はP3の事前検証までとする。[Issue #15](https://github.com/mjun0812/note/issues/15) · [技術設計書 §7.3・§15.3](https://github.com/mjun0812/note/blob/main/sources/dev/2026-11-16_bookmarkbridge-technical-design.md)

## 書き戻し方式

| 方式                                        | 調査結果                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                               | 専用環境での扱い                                                                                                           |
| ------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ | -------------------------------------------------------------------------------------------------------------------------- |
| 標準UIをSwiftからAccessibility APIで操作    | Safariの標準UIにはブックマークの追加、タイトル・URLの編集、移動、削除、フォルダ操作がある。Accessibility APIは、対象プロセスのUI要素の取得、値の設定、アクションの実行を提供する。Safariが個々の操作に必要な要素やアクションを公開するかは未確認。[Safariユーザガイド](https://support.apple.com/en-euro/guide/safari/ibrw1039/27.0/mac/27) · [AXUIElement](https://developer.apple.com/documentation/applicationservices/axuielement_h)                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                               | 第一候補。編集画面の役割、選択状態、設定可能な属性を調べ、管理対象フォルダに限定できる操作を試す。                         |
| AppleScript + System Eventsで標準UIを操作   | System Events経由でもAccessibilityの要素を操作できる。アクセシビリティと、送信元からSystem Eventsへのオートメーションの許可が関わる。メニュー名やフォーカスに依存する操作はOSや言語を変えて検証する必要がある。[AppleのGUIスクリプトガイド](https://developer.apple.com/library/archive/documentation/LanguagesUtilities/Conceptual/MacAutomationScriptingGuide/AutomatetheUserInterface.html) · [オートメーションの許可](https://support.apple.com/en-hk/guide/mac-help/mchl108e1718/mac)                                                                                                                                                                                                                                                                                                                                                                                                                                                             | 必要な操作を1つずつ短いスクリプトで試せる。Safariを直接対象にするAppleScriptとは区別する。                                 |
| SafariのAppleScript辞書を通じた直接操作     | Safari 27.2の辞書には `show bookmarks` と `add reading list item` がある。ブックマークのクラスや追加・編集・移動・削除のコマンドは確認できなかった。Scripting BridgeもSafariがApple Eventsに公開する対象に依存する。[Apple Eventsの仕組み](https://developer.apple.com/library/archive/documentation/LanguagesUtilities/Conceptual/MacAutomationScriptingGuide/HowMacScriptingWorks.html)                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                              | 辞書で公開されている範囲では書き戻しの手段が見つかっていない。                                                             |
| Safari Web Extension / Safari App Extension | WebKit公開ソースにはブックマークの実装がある。Web Extensionへの公開にはビルド条件・設定・権限が関わり、公開ソースの設定は `testable` で、初期値は無効。Safari 27.2の公開情報とSafariServicesの文書・SDKからも、Safariの個人ブックマークを書き換えるための公開手段は確認できなかった。[WebKitのAPI定義](https://github.com/WebKit/WebKit/blob/main/Source/WebKit/WebProcess/Extensions/Interfaces/WebExtensionAPIBookmarks.idl) · [公開条件](https://chromium.googlesource.com/external/github.com/WebKit/webkit/+/eff8dd166bf9270a24ccba02cdfb5d6881390108/Source/WebKit/WebProcess/Extensions/API/WebExtensionAPINamespace.cpp) · [既定値](https://github.com/WebKit/WebKit/blob/main/Source/WTF/Scripts/Preferences/UnifiedWebPreferences.yaml) · [Safari 27.2リリースノート](https://developer.apple.com/documentation/safari-release-notes/safari-27_2-release-notes) · [SafariServices](https://developer.apple.com/documentation/safariservices) | 公開サポートが確認できた版について再調査する。今回の実行環境は埋め込みWebKitであり、Safari本体での拡張の実行結果は未確認。 |
| Safariの標準HTMLインポート                  | Appleは他ブラウザのブックマークHTMLを読み込めると案内している。Safariの書き出しもNetscape Bookmarks形式。BookmarkBridgeは反映前のバックアップからこの形式のHTMLを出力する。既存項目は残るため、個別項目の更新・移動・削除にはSafari上での整理が必要になる。[Safariの読み込み案内](https://support.apple.com/en-lamr/guide/safari/ibrw1015/mac) · [Safari 27のメニュー手順](https://support.apple.com/en-tm/guide/safari/ibrw9ffa6d10/27.0/mac/27) · [Appleのファイル形式資料](https://developer.apple.com/documentation/safariservices/importing-data-exported-from-safari)                                                                                                                                                                                                                                                                                                                                                                            | 手動の一括追加・復旧候補。取込先、階層・順序、重複、空フォルダ、再取込時の挙動を観察して記録する。                         |
| WebDriver / Safari MCP                      | 公開インターフェースはテストウインドウのWebコンテンツ、タブ、開発者向け情報などを扱う。文書にある操作から、ブックマーク編集画面や個人ブックマークに対する書き込み手段は確認できなかった。[WebDriver](https://developer.apple.com/documentation/webkit/about-webdriver-for-safari) · [Safari MCPのツール一覧](https://webkit.org/blog/18136/introducing-the-safari-mcp-server-for-web-developers/)                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                      | ブックマーク操作の検証対象から外す。                                                                                       |
| デバイス管理 / BrowserKit                   | `com.apple.configuration.safari.bookmarks` は監視対象の端末に管理対象ブックマークを配布する宣言。BrowserKitのブラウザ間移行はiOS/iPadOSの対応ブラウザでユーザーがシートから開始する。[SafariBookmarks](https://developer.apple.com/documentation/devicemanagement/safaribookmarks) · [BrowserKitのデータ移行](https://developer.apple.com/documentation/browserkit/transferring-browsing-data-to-another-browser) · [対応OS](https://developer.apple.com/documentation/browserkit/bebrowserdataexportmanager.md)                                                                                                                                                                                                                                                                                                                                                                                                                                       | BookmarkBridgeがmacOSで個人ブックマークを差分反映する用途から外れる。                                                      |
| 非公開API・原本の直接編集                   | `Bookmarks.plist` は読み取り用の非公開形式。ファイルの編集・置換ではSafari内部の変更処理やiCloud伝播を確認できない。設計書のADR-006で本番での利用が禁止されている。[P0の検証記録](p0_ja.md) · [技術設計書 ADR-006](https://github.com/mjun0812/note/blob/main/sources/dev/2026-11-16_bookmarkbridge-technical-design.md#3-主要な技術判断)                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                 | 原本の編集・置換・復元には使わない。                                                                                       |

## 合成データによるローカル検証

[検証プログラム](../P3/SafariWriterProbe.swift)は、非永続のWebKitホストにローカルの合成拡張だけを読み込む。Accessibility側では同じ実行ファイルから合成ウインドウを起動し、その子プロセスの入力欄だけを操作する。アクセシビリティ権限が既にあれば書き込みを試し、権限が無ければプロンプトを出さずにスキップする。実行にはGUIログイン中のmacOSと、`WKWebExtension` を含むSDKとmacOS 15.4以降が必要。[非永続のWebKit拡張構成](https://developer.apple.com/documentation/webkit/wkwebextensioncontroller/configuration-swift.class/nonpersistent%28%29) · [Accessibilityの権限確認](https://developer.apple.com/documentation/applicationservices/1459186-axisprocesstrustedwithoptions)

```sh
mkdir -p .build/p3
swiftc -swift-version 6 -warnings-as-errors -parse-as-library \
  P3/SafariWriterProbe.swift -o .build/p3/SafariWriterProbe
.build/p3/SafariWriterProbe
sdef /Applications/Safari.app | rg -i 'bookmark|reading list'
scripts/check-safari.sh
xcodebuild -project BookmarkBridge.xcodeproj -scheme BookmarkBridge \
  -configuration Debug -destination 'platform=macOS' \
  -derivedDataPath .build/DerivedData -onlyUsePackageVersionsFromResolvedFile -quiet test
```

| 確認した内容                        | 結果                                                                                                                                                                                                                                                                                                 |
| ----------------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Web ExtensionのAPI公開              | 合成拡張のページで `browser.runtime.getManifest` は `function`、`browser.bookmarks` と `chrome.bookmarks` は `undefined` だった。WebKitが認識した要求権限には `storage` が含まれ、`bookmarks` は含まれなかった。                                                                                     |
| Accessibilityによる別プロセスの操作 | 既存の権限で子プロセスのPIDから合成入力欄を取得し、`AXValue` を `Sample title` から `Updated sample title` に変更した。再取得した値が変更後の文字列と一致した。この確認の対象はAppKitの入力欄であり、Safari上での編集確定、移動や削除の操作は未検証。                                                |
| 観測に使う合成plist                 | P0のスクリプトを引数なしで実行した。XMLとバイナリで取得したツリーが一致した。階層と順序、別IDで同じURLを持つ項目の保持、不正入力の拒否を確認した。                                                                                                                                                   |
| HTMLバックアップの生成              | Xcodeの共有スキームのテストは41件成功した。既存の書き出しテストは合成スナップショットを実際の書き出し処理に渡し、Netscape形式のヘッダー、フォルダ見出し、タイトルとURLのエスケープ、JSONとファイル権限を検証した。Safariでのファイル読み込みは未検証。[書き出しテスト](../Tests/BookmarkTests.swift) |

技術設計書はSafariの取得結果に原本plistのコピーも含める案を記載している。現行のバックアップは正規化スナップショットと操作記録をSQLiteに保存し、JSONとHTMLを書き出す。専用環境での比較にはSafari標準のエクスポートを使い、補助確認でSafariReaderを使う場合は専用環境の読み取り権限と取得時点を記録する。[技術設計書 §10](https://github.com/mjun0812/note/blob/main/sources/dev/2026-11-16_bookmarkbridge-technical-design.md#10-同期処理シーケンス) · [現行の書き出し処理](../Core/ChromeApply.swift)

## 専用環境での試験手順

### 環境と試験データ

1. 専用macOSユーザー、専用Apple Account、合成データだけのテスト用iPhone/iPadを用意する。普段のアカウントとブックマークを持つ機器は対象から外す。Safariプロファイル間ではブックマークを共有するため、同一macOSユーザー内の新規プロファイルは分離手段に使わない。[Safariのプロファイル間共有](https://support.apple.com/en-ie/105100)
2. macOS、Safari、iOS/iPadOSの版、表示言語、検証用実行ファイルのビルドと署名、許可した権限を記録する。最初は専用MacでSafariのiCloud同期をオフにし、手動で標準UIの操作順を確かめてから、同じ操作を検証用の自動操作で試す。権限は専用ユーザーの設定で確認する。
3. `BB-P3-<試行ID>/A` と `BB-P3-<試行ID>/B` を作る。AとBに同名・同一URLのブックマークを1件ずつ置く。範囲外の変更を検出できるように、管理対象外にもフォルダとブックマークを置く。追加操作のページには、Macのループバックで配信する合成HTMLを使う。編集後のテスト用URLには `https://p3.example/item?a=1&b=2#part` などを使い、別端末ではページを開かず、保存されたタイトルとURLを確認する。
4. 各バッチの前に、Safari標準の書き出しからブックマークHTMLを保存する。フォルダパス、名前、URL、兄弟順、重複数を記録し、前後の全ツリーを比較できるようにする。

### Safari上での操作と安全停止

Xcodeの「Open Developer Tool」からAccessibility Inspectorを開き、専用ユーザーで起動したSafariを選ぶ。「ブックマークを編集」またはサイドバーの要素の役割・識別子・アクションを調べ、値の設定可否は `AXUIElementIsAttributeSettable` で確認する。対象のウインドウ、選択中の項目、親フォルダが想定どおりかを各操作の直前に確認し、操作後にUIを再取得する。テスト用Safariから取得した `WebBookmarkUUID` が参照できる場合は、Mac上でタイトル変更・URL編集・移動・再起動をまたいだIDの変化も記録する。[Accessibility Inspectorの使い方](https://developer.apple.com/documentation/accessibility/inspecting-the-accessibility-of-screens) · [AXUIElement](https://developer.apple.com/documentation/applicationservices/axuielement_h)

| 操作                                    | Mac上の確認点                                                                                                                                                                                                                                                                                                            |
| --------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| ブックマーク追加、タイトル変更、URL変更 | 追加先が指定フォルダであることを確認する。Unicodeと記号入りタイトル、クエリとフラグメントを含むURLを別々に変更し、元の項目の位置と別フォルダの重複項目も確認する。                                                                                                                                                       |
| 移動と並び替え                          | AからBへの移動と、B内での並び替えを別々に実行する。移動元・移動先の件数、兄弟順、移動後の重複数を確認する。                                                                                                                                                                                                              |
| ブックマーク削除とフォルダ操作          | 対象のブックマークを1件だけ削除する。フォルダは作成・改名・移動・空フォルダの削除を試す。子項目を持つフォルダの削除を試す場合は、子孫を含む期待差分を事前に記録してから実行する。                                                                                                                                        |
| 失敗と中断                              | アクセシビリティ許可の拒否・取り消し、Safari終了、画面ロック、別ウインドウへの切替、同名で選択先が一意に決まらない場合、適用直前の手動変更を試す。誤った対象に書き込まず停止することを確認する。操作送信直後に検証プロセスを終了した場合は、再開前にSafariの状態を読み直し、反映済みの追加を繰り返さないことを確かめる。 |

想定外の差分、項目の取り違え、結果不明のタイムアウトのいずれかが発生したら、次の操作を止めて前後の記録を保存する。自動再送はせず、Safariの標準UIから状態を確認する。復旧が必要な場合も専用環境に限定し、標準インポートで読み込んだ項目を目視で整理する。iCloudの復元は同じアカウントでSafariを同期する全端末に及ぶ。[iCloudのブックマーク復元](https://support.apple.com/en-ie/guide/icloud/mmf039e1d085/icloud)

### iCloud伝播と24時間の観測

1. 専用Macとテスト用iPhone/iPadで同じ専用Apple Accountにサインインし、iCloudのSafariをオンにする。初期ツリーが揃ったことを確認し、手動の1変更を対照として伝播させる。[AppleのiCloud設定手順](https://support.apple.com/en-ie/guide/icloud/mm5400ef10c4/icloud)
2. 自動操作で追加・更新・移動・削除を合計100操作以上行う。たとえば試行IDを変えて10回、各回でリンクを2件追加し、タイトル変更、URL変更、別フォルダへの移動、並び替え、削除を各1回ずつ試す。さらに、空フォルダを作成・改名・移動・削除すると、全10回で110操作になる。各回の試験前にAとBを用意する。初期データの用意と手動の対照操作は集計から外す。
3. 各操作でMacの再取得結果を期待差分と比較する。iPhone/iPadでは内容と階層・順序を確認し、次の操作で上書きされる中間状態はその前に確認する。試験前に定めた観測時間を過ぎたら未観測として記録し、追加や削除を再送しない。別途、端末のオフライン復帰、Safari再起動、Macのスリープ復帰後にも各端末の内容と順序を確認する。
4. 最終操作から少なくとも24時間、MacとiPhone/iPadの最終状態に差が出ないかを観察する。消失・重複・削除項目の再出現・反復する変更が0件かを確認する。意図しない変更0件、両端末への伝播、安全停止、Safari原本への直接書き込みを伴わないことを操作種別ごとに記録し、設計書 §15.3の判定材料にする。

記録は1操作1行とし、試行ID、操作ID、権限状態、対象パス、期待差分、Macでの結果と時刻、iPhone/iPadそれぞれの確認時刻と差分、範囲外の変更数、再起動後・24時間後の結果を残す。未実施・未観測の欄には理由を記録する。

### HTMLによる手動反映

専用Macで既存の試験用ブックマークを置き、次の内容をUTF-8の `p3-import.html` に保存する。Safariの「ファイル」メニューからファイルまたはフォルダのブラウズデータ読み込みを選び、このHTMLだけを指定する。読み込み後のフォルダ名と位置、入れ子・空フォルダ・文字列・重複数・順序を確認し、同じファイルの再取込でどこに何件増えるかを記録する。Safariの書き出しを基に既存項目の状態も前後で比較する。BookmarkBridgeの書き出しとの互換性は、合成データだけのバックアップから出力した `chrome.html` を使って同じ手順で確認する。iCloudを有効にした専用環境では、この手動操作で追加された項目も別端末で確認する。[Safari 27の読み込み手順](https://support.apple.com/en-tm/guide/safari/ibrw9ffa6d10/27.0/mac/27)

```html
<!DOCTYPE NETSCAPE-Bookmark-file-1>
<META HTTP-EQUIV="Content-Type" CONTENT="text/html; charset=UTF-8">
<TITLE>BookmarkBridge P3</TITLE>
<H1>BookmarkBridge P3</H1>
<DL><p>
  <DT><H3>BB-P3-Import</H3>
  <DL><p>
    <DT><A HREF="https://p3.example/item?a=1&amp;b=2#part">試験 &lt;&amp;&gt; A</A>
    <DT><H3>子フォルダ</H3>
    <DL><p>
      <DT><A HREF="https://p3.example/item?a=1&amp;b=2#part">試験 A の複製</A>
    </DL><p>
    <DT><H3>空フォルダ</H3>
    <DL><p></DL><p>
    <DT><A HREF="https://p3.example/other">試験 B</A>
  </DL><p>
</DL><p>
```
