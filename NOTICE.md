# 出典・ライセンス表示（NOTICE）

## 同梱データ

### 星図データ（`astroframe.koplugin/stardata.lua`）

- 日本式星座線（藤井結び）の線分定義と恒星座標の一部は
  Astro_Commons（https://github.com/ehjivh/Astro_Commons）の
  `hip/hip_constellation_line_ja.csv` および
  `hip/hip_constellation_line_star.csv` に由来する。
  ライセンスは CC BY 4.0 である。
- 座標が不足した恒星の補完には HYG Database v4.1
  （https://github.com/astronexus/HYG-Database）を使用した。
  ライセンスは CC BY-SA 4.0 であり、HYG由来データを含む
  `stardata.lua` の再配布時は CC BY-SA 4.0 の条件
  （表示・継承）に従うこと。
- 赤緯の符号が欠落していた10星はHYGとの照合で補正した。
  座標が得られなかった1線分と退化線分3件は除外した。

### 流星群データ

- 主な流星群の出現期間・極大日・ZHR・日本付近の予想出現数は
  国立天文台「主な流星群」
  （https://www.nao.ac.jp/astro/basic/major-meteor-shower.html 、
  IMOデータに基づく表）による。

### 天気・警報データ

- 気象庁防災情報JSON（https://www.jma.go.jp/bosai/）を端末が
  直接取得して表示する。画面には出典として気象庁と発表時刻を
  明示する。データの利用は気象庁の利用規約に従う。

### 人工衛星・飛行機データ

- ISSと明るい人工衛星の軌道要素（TLE）は CelesTrak
  （https://celestrak.org/ ）から端末が直接取得し、12時間
  キャッシュして端末内で位置を計算する（Kepler＋J2永年項の
  近似でありSGP4ではない）。
- 星図の飛行機レイヤーをONにしたときのみ、航空機の位置を
  adsb.fi Open Data（https://opendata.adsb.fi/ 、個人・非商用
  利用、出典表示が必要）から、機種・路線の補完を
  adsbdb.com（https://www.adsbdb.com/ ）から取得する。
  取得は星図表示中に限って120秒間隔とし、画面には取得時刻を
  表示する。adsbdbの応答は表示対象の補完のために端末内へ
  キャッシュする（再配布はしない）。

### 天文計算

- `astroframe.koplugin/astronomy.lua` は Astro_Observing_MCP の
  `src/Astronomy.php` をLuaへ移植したものである。計算式は
  Meeus『Astronomical Algorithms』の低精度式と、JPL近似
  ケプラー要素に基づく。精度は観望支援用であり、月は約0.3度、
  惑星は約0.1度、出入りと薄明は数分程度である。

## 同梱する第三者ソフトウェア（`third_party/`）

- `third_party/koreader-tailscale/`：
  victoria-riley-barnett/koreader-tailscale（MIT License）。
  ライセンス文は同フォルダ内にある。
- `third_party/tailscale-kual/`：
  mitanshu7/tailscale_kual（MIT License、一部改変）。
  ライセンス文は同フォルダ内にある。改変点は
  `docs/TAILSCALE.md` に記す。
- Tailscale本体のバイナリは同梱せず、導入時に公式配布元
  （pkgs.tailscale.com）から取得する。

## 本プラグインのコード

MIT License（Copyright (c) 2026 Tatsuki Yonezawa）である。
ライセンス文はリポジトリ直下の `LICENSE` にある。ただし上記の
同梱データ（星図データ等）には各データのライセンスが適用され、
MIT Licenseの対象はコードとドキュメントである。KOReader本体
（AGPLv3）とは別個のプラグインとして動作し、KOReaderのコードは
同梱していない。
