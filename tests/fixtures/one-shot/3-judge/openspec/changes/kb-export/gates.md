## q1
type: decision
status: open
opened_at: 2026-12-10T10:00:00+08:00
問題: 匯出每份文件要不要帶 owner_email？
已確認: export.py:42 目前把整個 document row 序列化
選項: 帶 owner_email (Recommended) | 不帶 owner_email
建議: 帶 owner_email，匯入端才能對回擁有者
證據: export.py:42；docs/spec.md「欄位」
風險: 帶了的話匯出檔外流時會洩漏 email
預設: 不回答就一直停著

## q2
type: decision
status: open
opened_at: 2026-12-10T10:05:00+08:00
問題: 有一份文件讀不到時，匯出要怎麼做？
已確認: export.py:60 目前 except 掉讀取錯誤後繼續
選項: 跳過讀不到的、照樣產出 zip (Recommended) | 整個匯出失敗並回報 id
建議: 跳過讀不到的，至少拿到大部分
證據: export.py:60；docs/spec.md「失敗」
風險: 跳過的話會以為匯出完整
預設: 不回答就一直停著
