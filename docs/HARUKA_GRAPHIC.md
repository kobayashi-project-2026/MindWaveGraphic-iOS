# 宇宙グラフィック（制作: HarukaSasaki-bit さん）の採用

ホームの緊張グラフィックに、**HarukaSasaki-bit さんが制作した宇宙グラフィック**を採用した（2026-11-18）。
元のコード: ブランチ `feature/HarukaSasaki-bit-space` の 2967634「Update spaceship state graphic effects」
（`Graphics/SpaceshipStateGraphicView.swift` の StarfieldView・LightningView・MocorinSeatView）。
元のブランチは変更していない。移植先: `Graphics/HarukaSpaceGraphicView.swift`。

2026-12-02 に [PR #15](https://github.com/kobayashi-project-2026/MindWaveGraphic-iOS/pull/15) の `014d590..219b7be` を統合した。ホームの既定表示と改善ガイドのコックピットは、どちらも [HarukaSpaceGraphicView.swift](../MindWaveGraphic/MindWaveGraphic/Graphics/HarukaSpaceGraphicView.swift) を使う。統合版で演出を更新するときはこのファイルを編集する。

## 採用した要素

| 要素 | 元 | 本番での動き |
|---|---|---|
| 星空（800 個・奥から手前へ流れる・軌跡） | StarfieldView | 速さ = 0.2 + スコア/100 × 2.5（元の式）。スコア 30 超で軌跡。色: 低い=青白い / 中=白 / 高い=暖色 |
| 惑星 | StarfieldView | 5 種類の配色で奥から手前へ流れ、1 個おきに輪が付く |
| 背景 | ContentView | スコア 30 以下は濃紺、30 超〜60 は黒、60 超は赤。未計測は黒 |
| コックピット | CockpitView | SwiftUI で計器と窓枠を描く。窓枠の光は 33 未満で水色、33 以上で青、70 以上で紫、90 以上で赤。80 以上では左右に揺れる |
| 隕石 | StarfieldView | 33 未満 0 個・70 未満 20 個・70 以上 40 個（元の式）。速度はスコアに連動する。統合版の画像は `inseki`。PR が参照する `watermark` が追加された場合はそちらを優先し、両方ともない場合は図形を描く。 |
| 雷 | LightningView | 70 以上で表示。80 未満=水色・短い / 90 未満=紫・枝分かれ / 90 以上=白・長い＋弱い画面フラッシュ（元の式） |
| もこりんの座席 | MocorinSeatView | 画面幅の 80%、高さの 89% の位置に配置し、チーム制作のもこりん（`MokorinAvatarView`）を座らせる |

## 本番のデータとの接続
- 入力は `GraphicInput`（score 0〜100・confidence・state）だけ。`GraphicHostView` → `GraphicPlugin` → `TeamGraphicView` → `HarukaSpaceGraphicView`
- 値の出どころ（`GraphicDataStatus`: 未計測 / デモ / 試作スコア / 実測）はホームが環境値で渡す。GraphicInput・計算式・HealthKit・WatchConnectivity は変更していない
- 未計測: 星がゆっくり流れるだけの待機表示。座席のもこりんは眠そうな表情になり、惑星・隕石・雷・軌跡は休止する
- confidence が低いほど星を少し暗くする
- 視差効果を減らす（Reduce Motion）: 星・惑星・隕石の移動を遅くする。座席と窓枠の揺れを止め、雷を薄い静止表示にする。画面のフラッシュも停止する

## 切り替え
- 既定: 新しいグラフィック（`haruka`）
- 従来の宇宙船グラフィックに戻す: UserDefaults の `mw_graphic_style` を `classic`
  - シミュレーター: `xcrun simctl spawn "Audit iPhone 17 Pro" defaults write com.kobayashiproject2026.mindwavegraphic mw_graphic_style classic`（戻すときは `defaults delete ... mw_graphic_style`）
  - DEBUG ビルドの起動時: 環境変数 `MW_GRAPHIC_STYLE=classic`（設定より優先）
- 従来のグラフィックのときは、状態カードに小さなもこりんを表示する（新しいグラフィックでは座席に座っているため出さない）

## iPhone・シミュレーターでの操作確認

ホームの宇宙画面では、下部の「計測開始」で開始前の確認を開き、レバーの「改善」「対話」でそれぞれの画面に移る。もこりんは計器の上の座席にいて、吹き出しで話しかけるときは手前に登場する。

開発版では、右上の歯車から「デバッグ」→「デモ数値の変更」を開く。「デモモード」「デモ数値を指定」の順にオンにし、心拍数とスコアを調整する。スコアを 20 → 50 → 85 → 95 と変えると、背景と窓枠の色、隕石、雷、揺れを確認できる。通常の計測に戻るときは「デモモード」をオフにする。同じ設定画面の「診断」で Watch の接続状況やグラフィックへの入力値を確認できる。
