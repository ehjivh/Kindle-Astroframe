# Tailscaleによる保守経路

astroframeの表示経路は端末完結型であり、Tailscaleには依存しない。Tailscaleは、写真やプラグイン更新の無線投入、SSHによる保守のための経路として使う。

PW3のカーネル（3.0.35系）にはTUNがないため、どちらの方式でもuserspace-networkingモードで動く。使えるのは外部からKindleへ入る方向（Tailscale SSH、Taildrop、端末内サービスへのinbound）であり、Kindleからtailnet側へ出る方向はプロキシ経由のみである。スリープでWi-Fiが寝るため画面消灯中は到達できず、astroframe表示中（常時給電・スリープ抑止中）は到達可能である。

## 方式の選択

本命はKOReaderプラグイン版である。KOReader起動時の自動接続、QRコードサインイン、SHA-256照合つきバイナリ導入、ノード状態のroot専用ディレクトリ保管があるためである。ただし実機テストはPW5／PW6等であり、PW3での動作報告は確認できていない。

KUAL拡張版はPW3での動作実例がある一方、再起動のたびに手動起動が必要で、認証キーとノード状態がUSBから読める場所に平文で置かれる。プラグイン版がPW3で動かなかった場合の代替として保持する。

| 項目 | KOReaderプラグイン版（本命） | KUAL拡張版（代替） |
|---|---|---|
| 上流 | victoria-riley-barnett/koreader-tailscale | mitanshu7/tailscale_kual |
| 取得時点 | 2026-12-11、コミット `952f0ca`、無改変 | 2026-12-10、コミット `b0dcfea`、2点変更（下記） |
| ライセンス | MIT | MIT |
| PW3実例 | 未確認 | あり |
| 自動接続 | KOReader起動時 | なし（手動起動） |
| サインイン | QRコード／認証キー | 認証キーのみ |
| バイナリ導入 | TLS検証＋SHA-256照合 | チェックサム検証なし |
| ノード状態 | `/var/local/koreader-tailscale/`（root専用） | `extensions/tailscale/bin/`（USB可読） |

KUAL拡張版への変更2点：`up.args` に `--hostname=kindle-pw3` を追加したことと、`receive_taildrop_files.sh` の引数展開（引用により1引数化していた不具合）を修正したことである。

## 配置

- プラグイン版：`third_party/koreader-tailscale/`（導入手順は同 `INSTALL.md`）
- KUAL拡張版：`third_party/tailscale-kual/`（導入手順は同 `INSTALL.md`）

どちらも実機導入は未実施である。導入したら結果を `docs/WORK_LOG.md` へ記録し、PW3で動いた方式を確定させること。
