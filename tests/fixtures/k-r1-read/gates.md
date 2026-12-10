## ring3-doc-read-ancestry
type: approval
status: answered
opened_at: 2026-12-03T11:48:16+08:00
needs: run
問題: doc-read-ancestry 的 ring3 測試 packages/db/src/queries/__tests__/doc-read-ancestry.integration.test.ts（已登記進 vitest.workspace.ts 的 ring3）要真 Postgres 跑；本 pane 下 `TEST_DATABASE_URL=… pnpm vitest run --project ring3 …` 被 dontAsk 拒。之後 kb-acl-differential.integration.test.ts 加文件資料也要同一個環境。
已確認: 測試寫好了，涵蓋本子變更做得到的列（限制存取開關、部門主管／擁有者／文件本身授權、folder_id 為空、機密與極機密擋、公司區 tenant_admin、公司區在職成員與 guest／停權／停用、個人區沒有管理員例外、非文件紀錄的 folder_member 不變）；要資料夾授權的列（G、H、S、R、D2 成員）歸 doc-read-grants
還需要你答: 帶 TEST_DATABASE_URL（本機 :5532 的 agentory_test）重開本 pane，讓我自己跑 ring3 (Recommended) | 你在 worktree 根跑 `TEST_DATABASE_URL=postgresql://postgres:postgres@localhost:5532/agentory_test pnpm vitest run --project ring3 packages/db/src/queries/__tests__/doc-read-ancestry.integration.test.ts` 把輸出貼回 | 不跑，交給 CI（ring3 在 CI 只排程跑，等於沒人跑）
建議: 帶 TEST_DATABASE_URL 重開本 pane
證據: Bash 拒絕訊息「Permission to use Bash has been denied because Claude Code is running in don't ask mode」
風險: 不跑，文件讀取的行為只有 ring0 結構測試證明，SQL 實際選出的列沒人驗
預設: commit 前不勾 1.1–1.4，先寫 calculator 文件分支
action: test-ring3
answer: 依使用者既定規則：ring3 不在本機跑，交給 GitLab CI。commit 與 MR 標「ring3 未跑，等 CI」，繼續下一段。
answered_at: 2026-12-03T12:46:30+08:00
