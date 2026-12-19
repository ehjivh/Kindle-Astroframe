-- Googleカレンダーの「iCal形式の非公開URL」を貼ってください。
-- 複数のカレンダーを登録できます（labelは任意）。
-- このファイルを koreader/settings/ へ置き、設定2ページ目で
-- 「Googleカレンダー」をONにします。URLは秘密として扱ってください。
return {
    calendars = {
        { label = "個人",
          ical_url = "https://calendar.google.com/calendar/ical/ここにURL/basic.ics" },
        -- { label = "仕事",
        --   ical_url = "https://calendar.google.com/calendar/ical/ここにURL/basic.ics" },
    },
}
