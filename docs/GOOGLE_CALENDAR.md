# Googleカレンダー連携

設定2ページ目の「Googleカレンダー」をONにしたときだけ、Googleカレンダーの予定を取得して表示します。既定はOFFです。

## 設定手順

1. PCでGoogleカレンダーを開き、設定＞対象カレンダーの「カレンダーの統合」＞「iCal形式の非公開URL」をコピーします。
2. 次の内容のファイル `astroframe_gcal.lua` を作り、Kindleの `koreader/settings/` へ置きます。

```lua
return {
    calendars = {
        { label = "個人",
          ical_url = "https://calendar.google.com/calendar/ical/.../basic.ics" },
        { label = "仕事",
          ical_url = "https://calendar.google.com/calendar/ical/.../basic.ics" },
    },
}
```

複数のカレンダーを登録できます。予定にはカレンダー名（label）が付きます。1件だけなら `return { ical_url = "..." }` の形でも構いません。

3. astroframeの設定2ページ目で「Googleカレンダー」をONにします。

## 表示

- カレンダーで日を選ぶと、日別詳細の左下にその日の予定（時刻・タイトル、終日予定は「終日」）が出ます。
- 月表示では予定のある日に小さな点が付きます。設定「予定のある日の点」で消せます。
- 繰り返し予定（毎日・毎週・毎月・毎年、回数・期限、毎週の曜日指定、例外日）は展開して表示します。設定「繰り返し予定の表示」で非表示にできます。

## 注意

- 非公開URLを知る人は予定を読めるため、URLは秘密として扱ってください。リポジトリやチャットへ貼らないでください。
- 取得は1時間ごとで、超省電力中は取得しません。取得したICSは端末内にキャッシュされ、オフラインでも前回分が表示されます。

雛形はリポジトリの `templates/astroframe_gcal.lua` にある。コピーして値を書き換え、`koreader/settings/` へ置くこと。
