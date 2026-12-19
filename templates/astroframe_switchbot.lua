-- SwitchBot認証情報。引用符の中を自分の値に書き換えて、
-- Kindleの koreader/settings/ へ置くこと。
-- トークンとシークレットはSwitchBotアプリの
-- プロフィール > 設定 > 開発者向けオプション で確認できる。
-- デバイスIDは温湿度計のID（APIの GET /v1.1/devices でも確認できる）。
return {
    token = "ここにトークン",
    secret = "ここにシークレット",
    devices = {
        { id = "ここにデバイスID", label = "外" },
        -- 2台目がある場合は次の行の先頭の -- を外して書き換える
        -- { id = "ここにデバイスID2", label = "室内" },
    },
}
