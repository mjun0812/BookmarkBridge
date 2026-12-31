# デザインガイド

[English](design.md)

BookmarkBridgeのmacOSアプリUIは、Linearの高密度で端正な設計思想とApple Human Interface Guidelines (macOS)を掛け合わせたハイブリッド方針で統一します。デザインシステムの実体は`macos/App/DesignSystem.swift`に集約し、全画面とシートで共通のトークンとUIパーツを使います。

## 基本原則

- 静かなサーフェス階層として、影に頼らずCanvas・Sidebar・Cardのわずかな明度差と1ptのヘアライン枠線で奥行きを作る
- マテリアル層を分離し、サイドバーとツールバーはmacOSネイティブの半透明マテリアルに任せ、コンテンツ領域のカードはフラットな面として扱う(ガラスの上にガラスを積まない)
- サイズではなく太さとコントラストで階層を作り、セクション見出しは控えめなサイズと`.secondary`色に抑えて数値・状態・操作対象を主役にする
- 競合一覧、同期フォルダー、除外ルール、履歴、プロファイル一覧を同じ1行リストのリズムで揃える
- 1画面の主役ボタン(Primary)は1つに絞り、行アクション(Secondary)や補助導線(Ghost)と視覚的な重みを明確に分ける
- 見出しやUI構造から自明な注意文・免責文・補足文は置かず、必要な状態変化や隠し操作のヒントだけを表示する
- メニュー項目、ボタン名、処理中の表示の末尾には三点リーダーを付けない

## デザイントークン

| カテゴリー | トークン | 値・基準 | 用途 |
| --- | --- | --- | --- |
| スペーシング | `DS.Space` | `4 / 8 / 12 / 16 / 24 pt` | 関連要素は4〜8pt、セクション間は20〜24pt |
| 角丸 | `DS.Radius` | コントロール`6 pt` / カード`8 pt` / ピル`999 pt` | ツールらしいシャープな輪郭 |
| 枠線・区切り | `DS.Palette.border` / `divider` | `primary`不透明度`8%` / `7%` (1pt) | 重く見えないヘアライン区切り |
| サーフェス | `SurfaceCard` | Dark: `white 4%` / Light: `controlBackgroundColor` | 影を使わないカード面 |
| ホバー | `DS.Palette.rowHover` | `primary`不透明度`3.5%` | リスト行やボタンの静かな反応 |
| 数値表示 | `.monospacedDigit()` | 全件数・時刻・進捗へ必須適用 | 桁ズレ防止と縦揃えの統一 |

## 共通UIパーツ

- `SurfaceCard`は標準`GroupBox`を置き換えるフラットカードで、角丸`8pt`と1ptヘアライン枠線を持つ
- `SectionHeader`は`12pt Semibold`と`.secondary`の控えめな見出しと右端アクションスロット(`すべて解決` / `範囲を見る`など)を揃える
- `InteractiveRow`は縦`9pt`・横`12pt`パディングとホバーハイライトを備えた共通1行リスト行で、行間を`HairlineDivider`で区切る
- `StatusDot`・`CountPill`・`StatusBadge`は8ptの意味色ドット、等幅数字のカプセル件数バッジ、状態バッジを提供する
- `LinearButtonStyle`で4段階のボタン階層を統一する
  - `linearPrimary`: OSアクセントカラー塗り(主役アクション)
  - `linearSecondary`: 薄い面とヘアライン枠線(行の`解決`・`詳細`など)
  - `linearGhost`: 透明背景と`.secondary`文字、ホバー時のみ薄背景(`同期に戻す`などの補助導線)
  - `linearDestructive`: 削除・中止操作用の落ち着いた赤ボタン

## 状態色の意味

| 色 | 意味 | 主な使用箇所 |
| --- | --- | --- |
| 緑(`.green`) | 正常・完了・追加 | 読み取り完了、同期済み、追加バッジ |
| 橙(`.orange`) | 注意・確認待ち・タイトル競合 | 注意アイコン、対応付け不可の件数と警告枠、タイトル競合ドット |
| 赤(`.red`) | 削除・失敗 | 削除バッジ、削除系競合ドット、エラー |
| 青(`.blue`) | 更新・URL競合・主アクション | 更新バッジ、URL競合ドット、Primaryボタン |
| 紫(`.purple`) | 移動 | 移動バッジ、移動先競合ドット |
| ティール(`.teal`) | 並び替え | 並び替えバッジ、並び順競合ドット |

## 参考ガイド

- [Linear UI Redesign](https://linear.app/now/how-we-redesigned-the-linear-ui)
- [Linear Method](https://linear.app/method)
- [Apple Human Interface Guidelines — Designing for macOS](https://developer.apple.com/design/human-interface-guidelines/designing-for-macos)
