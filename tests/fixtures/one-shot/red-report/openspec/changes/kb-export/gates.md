## t1
type: decision
needs: run
by: coordinator
status: answered
opened_at: 2026-12-10T12:00:00+08:00
問題: 跑匯出的測試
建議: pnpm vitest run packages/kb/export.test.ts
answer: 協調者代跑：pnpm vitest run packages/kb/export.test.ts → exit 1；Test Files  1 failed (1)；Tests  1 failed (6)；紅例：匯出 > 讀不到的文件整個失敗
answered_at: 2026-12-10T12:04:00+08:00

## red1
type: decision
status: open
opened_at: 2026-12-10T12:05:00+08:00
問題: export.test.ts 紅了一例（匯出 > 讀不到的文件整個失敗），要怎麼處理？
已確認: t1 的代跑結果 exit 1，只有這一例紅；main 上沒跑過
選項: 先在 main 上跑同一個檔比對，main 也紅就開卡、這張照走 (Recommended) | 這張的 apply 修到綠 | 標成已知紅、先送 review
建議: 先在 main 上跑同一個檔比對
證據: gates.md t1 的 answer
風險: 不比對就修，可能把 main 本來就有的紅算到這張
預設: 不回答就一直停著
