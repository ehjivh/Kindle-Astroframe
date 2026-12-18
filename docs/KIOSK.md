# 専用機化（キオスク化）の手順メモ

Kindle Paperwhite（PW3等）の脱獄＋KOReader環境で、電源投入時に標準UI（`cvm`）を止め、`astroframe.koplugin` を自動起動する専用機化は、「①SSH/シェルで現行の起動経路を確認」→「②Upstartジョブまたは起動ラッパーで `cvm` 停止＋KOReader起動を実装」→「③`astroframe.koplugin` の自動オープン／復帰策を設定」の順で進める。

注意：本手順は実機未検証である。実施前にバックアップと退避ルート（第4節）を必ず用意すること。

## 1. 事前確認（SSH経由）

まず、KindleファームウェアがUpstart系か、KOReaderの起動スクリプトがどこにあるかを確認する。

1. SSHでKindleに接続し、ジョブ定義とKOReaderの起動エントリを確認する。

```sh
ls -la /etc/upstart/ | grep -iE 'framework|lab126|cvm|kual'
ls -la /mnt/us/extensions/ /mnt/us/koreader/ 2>/dev/null
```

検証：`framework` 系ジョブと `koreader.sh`（またはKUAL側の起動スクリプト）のパスが確認できれば成功である。

## 2. `cvm` を抑止して KOReader を起動する仕組みを作る

Kindleの標準UIは `framework`（または関連ジョブ）経由で `cvm` を立ち上げる。**ジョブファイルを直接削除せず、退避＋専用ジョブ追加**とするのが安全である。

1. **現行ジョブのバックアップ**（SSH、2分）：既存の起動ジョブを `/mnt/us/` 側に退避する（万が一の際、USBマスストレージ経由で戻せるようにする）。

```sh
mkdir -p /mnt/us/backup_upstart
cp -a /etc/upstart/framework* /mnt/us/backup_upstart/ 2>/dev/null || true
```

検証：`/mnt/us/backup_upstart/` に元ファイルがコピーされていること。

2. **KOReader専用起動ラッパーの作成**（5分）：`astroframe` 用の起動ラッパーを作成し、環境変数と `koreader.sh` を呼び出す（実際の配置パスはリポジトリ構成に合わせて調整すること）。

```sh
cat <<'EOF' > /mnt/us/astroframe-kiosk.sh
#!/bin/sh
export LC_ALL=C.UTF-8
cd /mnt/us/koreader || exit 1
while true; do
  ./koreader.sh /mnt/us/astroframe_autostart 2>&1 | tee -a /mnt/us/astroframe-kiosk.log
  sleep 3
done
EOF
chmod +x /mnt/us/astroframe-kiosk.sh
```

検証：手動で `/mnt/us/astroframe-kiosk.sh` を実行し、ログが書かれ画面が描画されること（確認後は停止）。

3. **Upstartジョブの差し替え（またはoverride）**（5分）：`cvm` を起動する既存ジョブを停止・無効化する `.override` を置くか、`start on` 条件を書き換えた専用ジョブを配置する。

```sh
# 例: 既存ジョブを manual 化して自動起動を止める場合（環境に合わせてジョブ名を置換）
printf "manual\n" > /etc/upstart/framework.override

cat <<'EOF' > /etc/upstart/astroframe_kiosk.conf
description "AstroFrame KOReader Kiosk"
start on started filesystems
stop on stopping filesystems
respawn
exec /mnt/us/astroframe-kiosk.sh
EOF
```

検証：`initctl list | grep astroframe` でジョブが認識されていること。

4. **再起動と cvm 非起動の確認**（3分）：`reboot` 後にSSHで再接続し、標準UIプロセスが立っていないこととKOReaderが動いていることを確認する。

```sh
ps aux | grep -E 'cvm|koreader|astroframe'
```

検証：`cvm` が不在で、`koreader` と `astroframe-kiosk.sh` が稼働していること。

## 3. `astroframe.koplugin` を直接立ち上げる側の調整

KOReaderは起動時に「前回開いていたパス/ファイル」やプラグイン初期化を走らせる。専用機化では次の2点を押さえる。

- **起動ターゲットの固定**：`koreader.sh` に渡す引数（ダミーのトリガーファイルや専用フォルダ）を決め、`astroframe.koplugin` 側の自動起動フック／イベント（`onReaderReady` や起動時タイマー）でダッシュボード画面へ遷移させる。astroframeには設定「KOReader起動時自動表示」があり、これをONにすると起動時にダッシュボードが開く。
- **クラッシュ・スリープ復帰の担保**：`astroframe-kiosk.sh` 側の `while true` ループに加えて、Wi-Fi／TailscaleやAPI取得失敗時にKOReader自体が落ちないよう例外処理を残す。

## 4. 運用上の退避ルート（必須）

完全キオスク化すると画面上からKUALを開けなくなるため、「USB接続時にKioskを止めるフラグファイル（例: `/mnt/us/DISABLE_KIOSK`）」をラッパー冒頭でチェックする分岐を入れておくと、分解・再組立て後のメンテが格段に楽になる。

## 5. 復旧手順

キオスク化で画面が戻らなくなった場合の復旧経路は複数ある。いずれもPW3（ファームウェア5.16.2.1.1）での実地確認はしていない。

- **SSHが生きている場合**：`/etc/upstart/framework.override` を消して再起動すれば標準UIが戻る。これが第一の退避である。
- **USBマスストレージが使える場合**：ラッパーに `/mnt/us/DISABLE_KIOSK` フラグの分岐を入れておけば、USBでフラグファイルを置いて再起動するだけでキオスクを止められる。第4節を必須としたのはこのためである。
- **ファクトリーリセット**：Kindleには、USBルートに `DO_FACTORY_RESTORE` という空ファイルを置いて再起動すると工場出荷状態へ戻る仕組みが知られている。ただし、リセットでJailbreakやKOReaderも消え、再構築が必要になる。ファームウェア自体は戻らないため、5.16.2.1.1のままでWinterBreakからやり直す形になるはずである。
- **最悪の場合**：シリアルコンソール経由の復旧という手段もあるが、分解と配線が必要で現実的ではない。

実質的には、SSHとDISABLE_KIOSKフラグの2経路を確保しておけば、ファクトリーリセットまで行く事態は避けられる。キオスク化を実施する場合は、overrideを入れる前にこの2経路が実際に働くことを確認するのが前提条件である。
