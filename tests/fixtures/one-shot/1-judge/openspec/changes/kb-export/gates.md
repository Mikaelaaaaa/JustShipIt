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
