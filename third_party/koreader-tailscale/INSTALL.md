# Kindle PW3 へ Tailscale（KOReaderプラグイン版）を導入する手順

対象：Kindle Paperwhite マンガモデル（第7世代／PW3、32GB）、WinterBreak2でJailbreak・Hotfix適用済み、KUAL・MRPI・KOReader導入済み。

使用するプラグインは [victoria-riley-barnett/koreader-tailscale](https://github.com/victoria-riley-barnett/koreader-tailscale)（MIT License）である。本パッケージは2026-12-11時点のコミット `952f0ca` を無改変で取得した。上流のREADME・reference・LICENSEは `upstream/` に同梱した。

監査結果：通信先は `pkgs.tailscale.com` のみ（Headscale用URLは入力例のプレースホルダー）。バイナリのダウンロードはTLS検証を行うダウンローダに限り、公開されている `.sha256` と照合する。シェルスクリプトの構文確認は合格した。

## 動作形態と制約

- PW3のカーネル（3.0.35系）にはTUNがないため、プラグインは能力判定で自動的に**userspace-networkingモード**を選ぶ。念のため設定で Force userspace mode を有効にしておく。
- userspaceでも、Tailscale SSH、Taildrop送受信、端末内サービスへの inbound（KOReader SSHの2222番など、localhostへ再接続）が使える。
- Kindleからtailnet側へ出る方向はプロキシ経由のみ（SOCKS5 `127.0.0.1:1055`、HTTP `127.0.0.1:1056`）。KOReaderのプロキシ経由HTTPSには上流の不具合があり、userspaceではHTTP outboundのみという制限がある。vncoxideのVNC接続には使えない。
- KOReader起動時の自動接続がある。再起動後はKOReaderを起動すれば再接続する。
- ノード状態はroot専用の `/var/local/koreader-tailscale/` に置かれ、USBから読めるプラグインフォルダには置かれない。
- スリープでWi-Fiが寝るため、画面消灯中は到達できない。astroframe表示中（常時給電・スリープ抑止中）は到達可能である。
- 実機テストはPW5／PW6、Kobo、PocketBookであり、**PW3での動作報告は確認できていない**。armv7＋userspaceという条件は一致するが、未検証として扱う。

## 手順

### 1. プラグインを配置する

1. KindleをUSB接続する。
2. `tailscale.koplugin` フォルダを、Kindleの `koreader/plugins/` へコピーする。
3. 安全に取り外し、KOReaderを再起動する。

### 2. バイナリを導入する

KindleをWi-Fiに接続し、画面を点けたまま行う。

1. KOReaderの Network → **Tailscale VPN** → Plugin config → **Install/Update Tailscale** を実行する。
2. 公式arm版バイナリがダウンロードされ、SHA-256照合のうえでプラグインの `bin/` へ入る。低速なWi-Fiでは5〜10分かかることがあるため、途中でKOReaderを閉じない。

### 3. 設定する

Network → Tailscale VPN の設定で次を有効にする。

- **Force userspace mode**：有効（PW3ではTUNが使えないため）
- **Enable Tailscale SSH**：有効（既定は無効）

### 4. サインインする

QRコード方式を推奨する。認証キーを平文ファイルに置かずに済む。

1. Network → Tailscale VPN から接続を有効にし、表示されるQRコードをスマートフォンで読み取ってサインインする。
2. Tailscale管理画面の Machines にKindleが現れることを確認する。名前は端末のホスト名由来になるため、管理画面で `kindle-pw3` へリネームしておくと判別しやすい。
3. Machines で当該ノードの **Disable key expiry** を実行する。

認証キー方式を使う場合は、キーを `koreader/plugins/tailscale.koplugin/bin/auth.key` へ1行で置き、**Use an auth key** → **Check again** を実行する。登録後は `auth.key` の中身を空にすること。

### 5. 接続確認

tailnet内のPCから次を確認する。

```
tailscale ping kindle-pw3
tailscale ssh root@kindle-pw3
```

Tailscale SSHはtailnetポリシーの `ssh` ルールで許可されている必要がある。既定ポリシーでは自分のデバイス同士は許可される構成が多いが、ポリシーをカスタマイズしている場合は確認すること。

Taildropはプラグインのメニューから送受信する。受信は **Receive files** を実行したときに取り込まれ、保存先は既定でKOReaderのホームフォルダである。

### 6. 自動接続の確認

KOReaderを終了して再起動し、手動操作なしで再接続すること（管理画面でオンラインに戻ること）を確認する。

## 日常運用

- 接続・切断は Network → Tailscale VPN のトグルで行う。切断は `tailscale down` であり、ノードキーは保持される。Sign out はキーを失効させるため、通常は使わない。
- astroframeの表示経路は端末完結型のままであり、Tailscaleに依存しない。Tailscaleは写真やプラグイン更新の無線投入など、保守経路として使う。
- 診断はプラグインの Ping peer／Netcheck／Bugreport が使える。

## トラブルシュート

- バイナリ導入に失敗する：Wi-Fi接続と画面点灯を確認して再実行する。手動導入の手順は `upstream/reference.md` の Manual installation にある（arm版tarballと `.sha256` の照合を含む）。
- 接続できない：Force userspace mode が有効か、画面が点いているか、USBケーブルが抜けているかを確認する。
- SSHできない：Enable Tailscale SSH が有効か、tailnetポリシーの `ssh` ルールを確認する。KOReader SSH（2222番）とは別物である。
- 最初からやり直す：Sign out してから再サインインする。ノード自体を消す場合は管理画面で削除する。
