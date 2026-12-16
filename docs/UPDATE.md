# アップデート手順（公開後）

端末側：設定画面の「アップデート確認」をタップすると、GitHub
`ehjivh/Kindle-astroframe` の最新リリースを確認する。新しい版が
あれば確認ダイアログの後にダウンロード・展開・入れ替えを行い、
旧版を `astroframe.koplugin.bak` として残す。反映にはKOReaderの
再起動が必要である。失敗した場合は現在の版がそのまま残る。

公開側の手順：

1. `astroframe.koplugin/_meta.lua` と `main.lua` のVERSIONを上げる。
2. タグ `vX.Y.Z` でGitHub Releaseを作成する。
3. リリースアセットとして `astroframe.koplugin.zip`
   （ルートに `astroframe.koplugin/` フォルダを含むzip、改行はLF）
   を添付する。アセットが無い場合はソースzip（zipball）から
   `astroframe.koplugin/` を取り出す経路にフォールバックする。

前提：リポジトリが公開されていること（非公開ではAPIが404になる）、
端末がWi-Fiに接続していること、端末で `unzip` が使えること。
unzip可否とリダイレクト追従は実機未検証である。
