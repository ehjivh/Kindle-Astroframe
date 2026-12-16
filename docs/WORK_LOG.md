# 作業ログ

## 2026-12-15：仕様策定とPhase 1骨格実装

- 端末完結型KOReaderプラグインとして構築することを決定した。写真は端末内蔵、基本はUSB常時給電で電池駆動モードも実装、プラグイン名は `astroframe.koplugin` で非公開検証後に公開予定、星座線は日本式（藤井結び）とする。
- 仕様書v0.2（`SPEC.md`）を作成した。画面はホーム・写真・時計・天文情報・天気・星図の6画面、地点プロファイルは海南市／紀美野町、天文計算はAstro_Observing_MCPの `Astronomy.php` をLuaへ移植、天気は気象庁JSONを端末が直接取得する。
- Phase 1骨格を実装した。
  - `astroframe.koplugin/main.lua`：メニュー登録、横置き回転と復帰、ホーム・写真・時計画面、天文・天気・星図のプレースホルダー、ボタン帯、タップ／長押し／スワイプ、毎分タイマー、写真送りタイマー、地点切り替え、設定保存、常時給電モードのスリープ抑止と解除、描画例外の保護。
  - `astroframe.koplugin/logic.lua`：KOReader非依存の純粋ロジック（画面遷移、写真プレイリスト、ボタン判定、日時整形）。
  - `astroframe.koplugin/photos.lua`：写真フォルダ走査。既定は `documents/astroframe/photos/`。
  - `astroframe.koplugin/profiles.lua`：地点プロファイル。自宅座標は市町村水準の概略値。
  - `tests/run_tests.lua`：ホスト側Luaでの単体テスト。
- 実機未検証。Phase 0の実機情報固定（ファームウェア版、KOReader版、OTA遮断状態、時計のずれ）と、INSTALL.mdの実機確認項目が残っている。
- KOReader APIの確認は本家リポジトリの現行ソースで行った（hello／autosuspend／keepaliveプラグイン、InputContainer、ImageWidget）。端末のKOReader版が古い場合はAPI差異があり得るため、Phase 0で版を固定する。
- ホスト側検証：全Luaファイルの構文確認（luac5.1）、単体テスト1524件合格、KOReaderモジュールをスタブ化したモック起動テスト32件合格。構文確認で `pcall(ImageWidget:new, ...)` の誤りを1件検出して修正した。

## 2026-12-16：Tailscale導入パッケージの同梱

- PW3へのTailscale導入を検討した。カーネルにTUNがないためuserspace-networkingモードとなり、使えるのはinbound（Tailscale SSH、Taildrop）中心である。
- KOReaderプラグイン版（victoria-riley-barnett/koreader-tailscale、コミット `952f0ca`、無改変）を本命とし、KUAL拡張版（mitanshu7/tailscale_kual、コミット `b0dcfea`、hostname固定とTaildrop引数展開の修正入り）を代替として、`third_party/` へ同梱した。比較は `docs/TAILSCALE.md` にある。
- どちらも実機導入は未実施である。プラグイン版はPW3での動作報告が確認できていない。

## 2026-12-16：実機初回起動とTailscale導入失敗

- 実機（PW3、KOReader v2026.07.1、2026-12-14導入）のcrash.logを確認した。astroframeとtailscale.kopluginはどちらも読み込まれ、astroframeは起動した。
- astroframeの不具合1件：写真フォルダが `./documents/astroframe/photos` と相対パスで解決され読めなかった。`DataStorage:getDataDir()` が相対値を返すためであり、`getFullDataDir()` へ変更した（v0.1.1）。あわせて `_meta.lua` の非推奨 `name` フィールドを削除した。
- koreader-tailscaleのバイナリ導入（Install/Update Tailscale）は実機で失敗した。crash.logには導入スクリプトの出力が残らず、失敗箇所は未特定である。回避策として、プラグインがピン留めする1.106.4 arm版をPC側で取得し、SHA-256がピン値 `6ecc5b5f...` と一致することを確認したうえで、バイナリ2点をUSB配置する手動導入パッケージを用意した。

- 追記（同日15:49のセッション）：手動配置後も起動しなかった。crash.logに `start_tailscale.sh: \r: not found` が繰り返し記録されており、スクリプトがCRLF改行で端末へ入っていたことが原因である。こちらで用意したパッケージ内ファイルはLFであることを確認済みのため、Windows側のgit clone（core.autocrlf）等の経路で変換された可能性が高い。再発防止として `.gitattributes` で `*.sh` 等のLF固定を追加し、バイナリ同梱・LF検証済みの完全版zipを別途用意した。

## 2026-12-16：実機スクリーンショットを受けての改修とPhase 2

- 実機スクリーンショット（1448x1072）で、文字のはみ出しと写真の下にファイルマネージャが透ける問題を確認した。原因は、フォントサイズ（ポイント）がパネル上では約1.7倍のピクセルで描画されることと、写真ウィジェットが領域を満たさず背景も塗っていなかったことである。
- 改修（v0.2.0）：文字は実測して収まるまで縮小する `draw_text_fit` を導入し、写真はcover方式（原寸から倍率を計算して中央切り抜き）＋黒背景に変更した。ホームは黒パネル＋白文字、月相の描画、ボタン帯は黒地に白のアクセント線という意匠へ変更した。時計画面も黒地にした。
- Phase 2：天文計算をAstro_Observing_MCPの `src/Astronomy.php` から `astronomy.lua` へ移植し、天文情報画面（月齢・輝面比・月の出入り・南中・現在の高度方位、日の出入り・市民/天文薄明、惑星7天体の等級・高度・方位）を実装した。ホームにも月齢・月の出入り・日の出入り・天文薄明を表示する。
- 検証：単体テストとモック起動テストが合格した。天文値は2026-12-15・海南市概略座標でMCP出力と一致した（日の出06:57、日の入16:50、月の出10:58、月の入22:20、正午月齢5.84、輝面比0.298）。実機での見え方は未検証である。

- 実機写真（同日17:11）でv0.2.0の見え方を確認した。ホーム・時計・天文・天気・星図・ボタン帯・地点切り替えは意図どおり表示された。Tailscaleも起動し「未接続 — tap to sign in」まで到達した。
- 不具合2件をv0.2.1で修正した。(1) 月相描画：影の円をずらす方式では欠け方が実際の月と異なったため、明暗境界線を半楕円（半軸 r・cos位相角）とする正しい幾何に置き換えた。ホーム（黒地）と天文画面（白地）で配色を分けた。(2) 写真が4枚あるのに「写真がありません」と出たため、cover描画が失敗した場合はImageWidgetのcrop_to_fitへフォールバックするようにし、写真なし画面の文字重なりも実測配置で解消した。写真読み込み失敗の根本原因は未特定である。
