# Kindle PW3 へ Tailscale を導入する手順

対象：Kindle Paperwhite マンガモデル（第7世代／PW3、32GB）、WinterBreak2でJailbreak・Hotfix適用済み、KUAL・MRPI・KOReader導入済み。

使用する拡張は [mitanshu7/tailscale_kual](https://github.com/mitanshu7/tailscale_kual)（MIT License）である。本パッケージは2026-12-10時点のコミット `b0dcfea` を取得し、次の2点だけ変更した。

1. `extensions/tailscale/bin/up.args` を `--ssh --hostname=kindle-pw3` とし、tailnet上での名前を固定した。
2. `receive_taildrop_files.sh` の引数展開を修正した。上流は `tailscale file get "$TAILDROP_ARGS"` と引用しており、`--conflict=rename /mnt/us/documents` が1引数として渡って失敗する形だったため、引用を外した。

上流のREADMEとLICENSEは `upstream/` に同梱した。スクリプト全文は監査済みで、通信先はGitHub APIと `pkgs.tailscale.com` のみ、書き込み先は `/mnt/us/extensions/tailscale/` 配下とソケットのみである。

## 動作形態と制約

- PW3のカーネル（3.0.35系）にはTUNがないため、**Standard (Userspace) モード**で使う。Kernel TUNモードは選ばない。
- 使えるのは、外部からKindleへ入る方向である。Tailscale SSHとTaildropが主な用途になる。
- Kindleからtailnet側へ出る方向は制限される。Proxy Mode（localhost:1055）はKOReaderのHTTPプロキシ経由通信用であり、vncoxideのVNC接続には使えない。
- 画面が消えるとWi-Fiも寝るため、スリープ中は到達できない。USBケーブル接続中もSSHできない。
- 再起動後の自動起動はない。再起動のたびにKUALから手動で起動する。
- 認証キーとノード状態（`tailscaled.state`）は `/mnt/us/extensions/tailscale/bin/` に平文で置かれる。KindleをUSB接続した相手には読めるため、初回登録とキー期限無効化が済んだら `auth.key` の中身を空にすること。

## 手順

### 1. 認証キーを発行する

Tailscale管理画面の Settings ＞ Keys で認証キーを1つ発行する。

- Reusable：有効（再登録時の手間を避けるため）
- Ephemeral：無効（ノードを残すため）
- Pre-approved：有効（デバイス承認を有効化している場合）
- 有効期限：短め（初回登録だけに使う）

発行したキーを、本パッケージの `extensions/tailscale/bin/auth.key` へ1行で書き込む。引用符や改行以外の文字は入れない。

### 2. Kindleへコピーする

1. KindleをUSB接続する。
2. `extensions/tailscale` フォルダを、Kindleの `extensions/` フォルダへコピーする。
3. 安全に取り外す。

### 3. バイナリを導入する

KindleをWi-Fiに接続し、画面を点けたままKUALを開く。

1. KUAL ＞ Tailscale ＞ **Install / Update Binaries** を実行する。公式のarm版バイナリ（約31MB）が `pkgs.tailscale.com` からダウンロードされる。数分かかることがある。
2. 画面下部に完了表示が出ることを確認する。失敗した場合は `extensions/tailscale/bin/update_log.txt` を見る。

このダウンロードはチェックサム検証を行わない。検証したい場合は、PCで `https://pkgs.tailscale.com/stable/` のarm版tarballを取得して展開し、`tailscale` と `tailscaled` をUSB経由で `extensions/tailscale/bin/` へ直接置く方法でもよい。その場合はこの手順を飛ばす。

### 4. 起動して登録する

1. KUAL ＞ Tailscale ＞ Start Tailscaled ＞ **Standard (Userspace)** を実行する。
2. 数秒待ってから KUAL ＞ Tailscale ＞ **Start Tailscale** を実行する。初回は認証キーで登録される。
3. Tailscale管理画面の Machines に `kindle-pw3` が現れることを確認する。
4. Machines で `kindle-pw3` のメニューから **Disable key expiry** を実行する。これをしないと、キー期限切れのたびに再認証が必要になる。

### 5. 接続確認

tailnet内のPCから次を確認する。

```
tailscale ping kindle-pw3
tailscale ssh root@kindle-pw3
```

Tailscale SSHはtailnetポリシーの `ssh` ルールで許可されている必要がある。既定ポリシーでは自分のデバイス同士は許可される構成が多いが、ポリシーをカスタマイズしている場合は確認すること。

Taildropは、PCから `kindle-pw3` へファイルを送り、Kindle側で KUAL ＞ Tailscale ＞ **Receive Taildrop files** を実行すると `documents/` へ入る（同名ファイルはリネームされる）。

### 6. 後片付け

1. 登録と接続確認が済んだら、KindleをUSB接続して `extensions/tailscale/bin/auth.key` の中身を空にする。
2. Kindle側で Stop Tailscale ＞ Stop Tailscaled ＞ Start Tailscaled (Standard) ＞ Start Tailscale の順に再起動し、認証キーなしで再接続できることを確認する。

## 日常運用

- 起動：KUAL ＞ Tailscale ＞ Start Tailscaled ＞ Standard (Userspace)、次に Start Tailscale。
- 停止：KUAL ＞ Tailscale ＞ Stop Tailscale、次に Stop Tailscaled。
- 状態確認：KUAL ＞ Tailscale ＞ Check Tailscale status。`Running` と出れば稼働中である。
- ログは `extensions/tailscale/bin/` 配下の `*_log.txt` に残る。
- astroframe表示中（常時給電・スリープ抑止中）は到達可能であり、写真やプラグインの無線投入に使える。ただしastroframeの表示経路そのものは端末完結型のままであり、Tailscaleに依存しない。

## トラブルシュート

- Start Tailscaleで失敗する：`tailscale_start_log.txt` を見る。認証キーの期限切れ、Wi-Fi未接続、画面消灯が主な原因である。
- 管理画面に現れない：`tailscaled_start_log.txt` でデーモン起動を確認する。バイナリ未導入のまま起動していないかを見る。
- SSHできない：画面が点いているか、USBケーブルが抜けているか、tailnetポリシーの `ssh` ルールを確認する。
- 最初からやり直す：管理画面で `kindle-pw3` を削除し、Kindle側で停止してから `extensions/tailscale/bin/` の `tailscaled.state` と `*_log.txt` を削除し、新しい認証キーで手順4からやり直す。
