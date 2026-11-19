# Safariのplist書き戻しを検証する手順

合成plistのコピーでファイル更新を確かめた後、専用macOSユーザーのSafariでローカル反映を試す。iCloud伝播には専用Apple Accountとテスト機器を使う。Safariプロファイル間ではブックマークを共有するため、macOSユーザーを分ける。 [ADR-006](adr/006-safari-plist-writer.md) [Safariのプロファイル間共有](https://support.apple.com/ja-jp/105100)

## 合成plistのコピーで試す

リポジトリのルートで実行する。Xcodeのツールチェーンを使う。WriterのCLIは対象と基準の両方のファイルを明示して実行する。

```sh
mkdir -p .build/p3
xcrun swiftc -swift-version 6 -warnings-as-errors -parse-as-library \
  Core/AcquisitionError.swift Core/Models.swift Core/Message.swift \
  Core/DiffEngine.swift Core/Parsers.swift Core/SafariWriter.swift \
  P3/SafariWriterCLI.swift -o .build/p3/SafariWriter
writer="$PWD/.build/p3/SafariWriter"
umask 077
work="$(mktemp -d "${TMPDIR:-/tmp}/bookmarkbridge-p3.XXXXXXXX")"
mkdir "$work/backups"
cp Tests/Fixtures/safari-sample.plist "$work/before.plist"
cp "$work/before.plist" "$work/copy.plist"
cat > "$work/operations.json" <<'JSON'
[
  {"create":{"id":"E7AAE761-2E32-4D98-B8D8-6EAE920036C2","parentID":"4","position":0,"title":"P3 test","url":"https://p3.example/item?a=1&b=2#part"}}
]
JSON
"$writer" preview "$work/before.plist" 4 "$work/operations.json"
"$writer" apply "$work/copy.plist" 4 "$work/operations.json" "$work/backups" "$work/before.plist"
"$writer" list "$work/copy.plist"
cmp "$work/before.plist" "$work"/backups/*/Bookmarks.plist
```

`list` は `externalID`、`parentID`、`position` とブックマークの内容をローカル標準出力に出す。例ではフォルダ `4` の先頭に1件増え、iCloud用トークンは0件になる。同じ適用コマンドを繰り返すと、対象と基準のバイト列が異なるため停止する。

`create` で `url` を省略するとフォルダを作る。UUIDは `uuidgen` で操作ごとに発行する。`update` は `id` と変更する `title` または `url` を指定する。`move` は `id`、移動先の `parentID`、移動後の `position` を指定する。`delete` は `id` を指定し、フォルダの場合はその子孫も削除する。位置はplist上の子配列で数えた0始まりの値で、移動では元の項目を除いてから数える。

## 専用Safariでローカル反映を確かめる

1. 専用macOSユーザーでSafariを開き、iCloudのSafariをオフにして始める。試験用フォルダ `BB-P3-<試行ID>` と、その配下の `A`、`B` を作る。両方に同じタイトルとURLを持つリンクを1件ずつ置き、試験用フォルダの外にも比較用の項目を作る。
2. SafariのファイルメニューでブックマークをHTMLに書き出す。Safariを終了し、専用ユーザーのターミナルで原本をコピーする。アクセスが拒否された場合は、そのターミナルにフルディスクアクセスを許可して再起動する。

   ```sh
   live="$HOME/Library/Safari/Bookmarks.plist"
   baseline="$work/before-live-$(uuidgen).plist"
   cp "$live" "$baseline"
   "$writer" list "$baseline"
   ```

3. `list` の結果で管理対象フォルダと操作対象のUUIDを確認する。管理対象のUUIDを `scope` に設定し、合成plistと同じ形式で `operations.json` を作る。適用は1操作ずつ行う。まず基準plistの作業用コピーに適用し、前後のツリーを比較する。

   ```sh
   trial="$work/trial.plist"
   cp "$baseline" "$trial"
   "$writer" preview "$baseline" "$scope" "$work/operations.json"
   "$writer" apply "$trial" "$scope" "$work/operations.json" "$work/backups" "$baseline"
   "$writer" list "$trial"
   ```

4. 作業用コピーの差分が期待どおりなら、専用ユーザーの原本へ適用する。Writerが返したバックアップの内容が基準と一致することを確認する。Safariを起動し、ブックマーク編集画面とHTMLの書き出しで確認する。Macでの結果を記録してから次の操作の基準を採る。

   ```sh
   "$writer" apply "$live" "$scope" "$work/operations.json" "$work/backups" "$baseline"
   ```

| 操作                                           | Safari上の確認点                                                                                 |
| ---------------------------------------------- | ------------------------------------------------------------------------------------------------ |
| リンクの追加、改名、URL変更                    | 別フォルダにある同名・同一URLの項目がそのまま残る。変更後のURLにはクエリとフラグメントを含める。 |
| 移動、同一フォルダ内の並び替え                 | 移動元と移動先の件数、親フォルダ、兄弟の順序が期待どおりになる。                                 |
| フォルダの作成、改名、移動                     | 空フォルダも表示され、配下のリンクを保持する。                                                   |
| リンク、空フォルダ、子項目を持つフォルダの削除 | 指定したUUIDと削除対象フォルダの子孫だけが消える。                                               |
| バッチ範囲外の項目                             | 比較用フォルダ、リーディングリスト、既存の重複と順序が維持される。                               |

「適用前の変更で停止する」試験では、基準を保存した後に専用Safariからブックマークを1件変更する。その状態でSafariを終了し、古い基準を指定して `apply` が失敗することを確かめる。想定外の差分が出たら次の操作を止め、HTMLと前後のplistを保存する。復旧には専用環境のSafari標準UIとHTML書き出しを使う。iCloudの復元機能を使う場合は、同じ専用アカウントの全端末に影響する。 [iCloudの復元機能](https://support.apple.com/guide/icloud/mmf039e1d085/icloud)

## iCloudで別端末への到着を確かめる

1. 専用Macとテスト用iPhone・iPadで同じ専用Apple Accountにサインインし、iCloudのSafariをオンにする。各端末で初期ツリーが揃うまで待ち、MacのSafari標準UIで行った変更を対照として別端末で確認する。 [iCloudのSafari設定](https://support.apple.com/guide/icloud/mm5400ef10c4/icloud)
2. Safariを終了し、各操作の直前に基準plistを採る。Writerの `apply` が表示した新規トークンを記録する。起動前に原本のコピーを採り、`/usr/libexec/PlistBuddy -c 'Print :Sync:Changes' <コピーのパス>` で該当トークンを確認する。フォルダの削除では、同期済みの子孫にも削除記録が付く。
3. Safariを起動してローカル反映を確認する。Writerが生成した記録の送信を促すため、標準UIから別の対照用ブックマークを追加する。以後は一定間隔でplistのコピーを採り、対象トークンの有無を観察する。Safariの起動だけでキューが処理されるとは限らない。 [既存実装の送信トリガー](https://github.com/lengmuning/bookmarks/blob/145a1ef81b7103e02b2fe9aef06001e57242a01d/docs/SYNC-V2.md#icloud)
4. トークンの消失とは別に、iPhoneとiPadで対象のタイトル、URL、親フォルダ、順序、削除を確認する。観測時間は事前に決め、時間切れの操作は未確認と記録する。時間切れ後に同じ操作を再送すると、別端末で重複や再出現を判断しづらくなる。
5. 追加、更新、移動、並び替え、削除を合計100操作以上行う。変更前に全端末が直前の状態に揃っていることを確認する。最終操作から24時間以上観測し、再起動、スリープ復帰、別端末のオフライン復帰を経ても、消失・重複・再出現・反復する変更が0件かを確認する。

操作ごとに、macOS・Safari・iOS/iPadOSの版、操作と対象UUID、期待差分、Macと別端末の確認時刻、変更トークン消失の時刻、範囲外の差分、再起動後と24時間後の状態を記録する。この記録をGo/No-Go判定に使う。
