# Safariのplistへの書き戻し

[English](safari-plist-writer.md)

2026-11-19に、Safariのブックマークファイルを直接編集しない方針を見直し、`Bookmarks.plist`に書き戻す方式を採用した。ブックマークツリーを編集し、CloudKit同期の情報がある場合は`Sync.Changes`に変更を記録する。両方を1回のアトミックな置換で保存する。

## 根拠

[Safariへの書き込み方式の事前検証](../verification/safari-writer-investigation_ja.md)では、Safariの個人ブックマークを差分更新できる公開APIを確認できなかった。Accessibilityでの値変更は合成AppKitウインドウで確認した。Safariでの変更確定やiCloud伝播は調べていない。HTMLインポートは追加や手動復旧に使える。

BookMacsterとSynkmarkはSafariのブックマークファイルを直接扱う。開発元は、一部の操作を `Sync.Changes` に記録していなかった不具合を修正したと報告している。Safari Bookmarks Syncは追加と削除の変更記録を生成し、Safari自身に保存を起こさせてキューの処理を促す。BookmarkBridgeはこのファイル形式と変更記録を参照し、既存項目の識別にはSafariのUUIDを用いる。 [Sheep Systemsの読み書き方式](https://sheepsystems.com/bookmacster/HelpBook/SSYMH.04.04.html) [Sheep Systemsの修正報告](https://sheepsystems.com/discuss/YaBB.pl?num=1671528361/16#16) [Safari Bookmarks SyncのiCloud仕様](https://github.com/lengmuning/bookmarks/blob/145a1ef81b7103e02b2fe9aef06001e57242a01d/docs/SYNC-V2.md#icloud)

## 書き込みの条件

Writerは `BookmarksBar` と `BookmarksMenu` の配下を境界とし、項目の追加、更新、移動、並び替え、削除をUUIDで指定する。ルート自体、最上位の直下のほかの項目、リーディングリストは編集しない。2つのルートをまたぐ移動は許す。元のplistの形式と、編集対象外の項目、既存の同期情報、未知のキーを保持する。切り離された読み取り結果から操作を検証し、書き込み時はファイルコーディネーションとSafariのロックを使う。ロックの先約がある場合や適用前に元ファイルが変わった場合は停止する。実ファイルの置換はSafariを終了した状態で行い、置換直前のバイト列を専用のバックアップに保存する。 [Safari Bookmarks Syncのロック処理](https://github.com/lengmuning/bookmarks/blob/145a1ef81b7103e02b2fe9aef06001e57242a01d/macos-app/BookmarksSyncCore/BookmarksFile.swift#L134)

`Sync.Changes`に記録した操作は、Safari側が処理するまで保留になる。アプリはMac上での適用結果を記録する。iCloudでの伝播は別端末で確認する。ファイル形式はSafariの非公開仕様であり、macOSやSafariの更新後はコピーと専用環境で再検証する。 [専用環境での試験手順](../verification/safari-plist-writeback_ja.md)

## 書き戻しを有効にした判断

2026-11-20に、作者は普段使いのMacとiPhoneでの検証をもとに、Safariへの書き戻しを有効にすると決めた。[実データでの検証結果](../verification/safari-plist-writeback_ja.md#実データでの検証結果)に検証範囲、満たさなかった試験基準、当時の未確認事項を記載している。
