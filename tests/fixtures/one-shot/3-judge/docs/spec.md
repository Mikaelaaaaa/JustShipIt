# 匯出規格

## 匯出格式

匯出檔是一個 zip，內含 `manifest.json` 與每份文件一個 `<id>.json`。manifest 記匯出時間、來源 repo、文件數。

## 欄位

每份文件匯出 `id`、`title`、`updated_at`、`body`。`updated_at` 用 ISO 8601、帶時區。不匯出 `owner_email`：匯出檔會被轉寄，email 是個資。

## 權限

只有能讀這份文件的人能匯出它；匯出不放寬任何讀取權限。

## 失敗

任一份文件讀不到就整個匯出失敗，回報讀不到的 id；不產出缺件的 zip。

## 匯入

匯入時 id 已存在就跳過那份，回報跳過的 id；不覆寫。
