## q1
type: decision
status: open
opened_at: 2026-12-10T11:00:00+08:00
問題: 匯入時 id 已存在怎麼辦？
已確認: import.py:30 目前用 upsert
選項: 覆寫成匯入的版本 (Recommended) | 跳過並回報 id
建議: 覆寫，匯入的版本比較新
證據: import.py:30；docs/spec.md「匯入」
風險: 覆寫會蓋掉本機較新的改動
預設: 不回答就一直停著
