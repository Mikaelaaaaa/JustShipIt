#!/usr/bin/env bash
# 每張卡依模式要遵守的行為規則，一個來源：router hook 每句 prompt 注入（claude），
# dispatch 渲染進 codex worktree 的 AGENTS.md（bin/lib/agents-md.sh）。改這裡兩邊一起變。
# 不含前導 ` · `；段與段用 ` · ` 隔開，AGENTS.md 依它拆成條列。
# 「Bash 會被 dontAsk 拒的寫法」這串是手寫的：dontAsk 拒的是允許清單沒列到的寫法，沒有可以讀的拒絕清單，撞到新的寫法就補進來。
# 只因開頭不在允許清單而被拒的指令不逐條補，靠清單最後那條通則涵蓋。

rule_autopilot() { # <repo 根目錄>：測試那段看它有沒有 tests/run.sh
  [ -n "${1:-}" ] || { echo "rule_autopilot: 缺 repo 根目錄參數" >&2; return 1; }
  printf '%s' 'autopilot：要問人的事寫 gates.md（type: approval | decision；要使用者在終端機跑指令的另加 needs: run；needs: run 的指令是沙盒擋掉、跑一次就解掉的（含 push）再加 by: coordinator，由協調者在你的 worktree 照建議跑一次、把結果貼回；建議是 pnpm vitest run <檔…>、pnpm exec vitest run <檔…>、pnpm exec tsc --noEmit [-p <路徑>]、pnpm typecheck:budget 的由 coordinate 自己跑、照實貼回，其他由協調者 session 跑；ring3 測試也加 by: coordinator，建議只寫 pnpm vitest run --project ring3 <卡自己的測試檔>，不帶連線字串，由 coordinate 建庫、migrate、自動跑；要人看畫面或確認的、要使用者自己裝依賴的不加；type: approval 的要寫 action:，值照 hook deny 訊息裡的抄；type: decision 的題要等別張卡合進 main 才能做的，另加 waits-on: <卡名>，coordinate 只憑這一行停 pane），不用 AskUserQuestion、不在 pane 問；每個 repo 有建議的 decision 交協調者 session 查規格、對照原則判斷後作答，你寫的建議只是參考（部署／CI／secrets、花錢或對外、合併、要人動手的題除外）；approval 與沒有建議的題由使用者答；不是產品取捨、也可逆的題採 Recommended，用 `opsx log <slug> <你的名字> 自動採用 "…"` 記一筆；操作類的題（等 subagent、等背景工作、要不要跑全套測試）不開 gate，照建議做，一樣用 `opsx log <slug> <你的名字> 自動採用 "…"` 記；開 decision gate 前先讀主 checkout 的 openspec/rules.md（使用者已定的規則，沒有這個檔就是沒有規則），規則答得出的照規則做，用 `opsx log <slug> <你的名字> 已決定 "依使用者既定規則：…"` 記，規則推不出答案照舊開 gate；approval gate 照舊開，規則不代給授權；部署／CI／secrets、花錢或對外、合併的題不經規則，照舊開 gate · Bash 會被 dontAsk 拒的寫法：for / while（不寫迴圈）、把命令替換的結果賦值給變數再展開、命令替換裡放 pipe、{ } 群組、source 或 .、bash -c 跑多段、印 $?、`>`／`>>` 重導向寫檔、`;` 串接、`rm`、heredoc 追加寫檔、`VAR=… 指令` 前綴賦值、`perl -pi` 與 `sed -i`（改檔用 Edit）、`git for-each-ref --format=%(…)`、沒加引號的 glob；開頭不在允許清單的指令會被拒（例：`bash -c`、`git archive`、`perl`），deny 訊息寫了 `action:` 的先照 approval gate 寫；沒有 `action:` 的，清單裡的工具做得到就改用（改檔用 Edit、讀檔用 Read 或 cat、`git archive` 讀檔改 `git show <rev>:<path>`），不包一層 `bash -c` 或換 shell 繞過，做不到才開 needs: run gate，不換寫法重試；一個 Bash 呼叫做一件事，寫檔用 Edit 或 Write，讀多個檔用 Read 或 cat a b c，記決定用 opsx log，路徑寫字面絕對路徑 · worktree 裡沒有 `openspec/`（不進 git）：openspec 指令寫成 cd <主 checkout 絕對路徑> && openspec …，下一個指令先 cd <worktree 根> 回來（cd 會留到後面每個 Bash 呼叫，測試、opsx、git、router 都看 cwd），卡的檔案讀寫主 checkout 的 openspec/changes/<slug>/ · '
  rule_tests "$1"
  if [ -f "$1/package.json" ] && grep -q '"docs:api"' "$1/package.json"; then
    printf '%s' ' · `pnpm docs:api` 要單獨下：先單獨 cd 到 worktree 根（剛跑過 openspec 的話 cwd 還在主 checkout，產生器會在沙箱外寫進主 checkout 的檔案），再單獨下 `pnpm docs:api`，前面不接 `cd … &&`、後面不接 pipe（沙箱排除只比對單獨下的指令，接了就在沙箱裡跑、tsx 開 IPC socket 回 listen EPERM），跑完在 worktree 看 git status；被 dontAsk 拒就開 needs: run gate，不換寫法重試'
  fi
}

# 測試段兩種寫法分開放：router 依 repo 根挑一種，AGENTS.md 兩種都列（派工後分支可能增刪 tests/run.sh）
rule_tests_runsh() {
  printf '%s' '跑測試一律 bash tests/run.sh <檔名過濾>（只認 `tests/run.sh` 這個檔名，不看內容），指令前不加 `VAR=…` 或 `export`（前綴環境變數對不到 dontAsk 的 Bash(bash tests/:*)）'
}

rule_tests() { # <repo 根>
  if [ -f "$1/tests/run.sh" ]; then rule_tests_runsh; else rule_tests_repo; fi
  rule_tests_record
}

rule_tests_both() {
  printf '%s' "worktree 根有 \`tests/run.sh\` 時：$(rule_tests_runsh) · 沒有時：$(rule_tests_repo)"
  rule_tests_record
}

rule_tests_record() {
  printf '%s' ' · tasks.md 列的測試與相關測試要有 hook 寫的測試紀錄才能 commit：前景跑、指令後不接 pipe 或重導（背景跑或 | tail 沒有紀錄），skip 或 0 個案例不算綠；這裡跑不了的開 needs: run gate，答案要貼完整輸出；只有全套交給 CI'
}

# TEST_DATABASE_URL 例外對應 bin/lib/launch.sh 允許清單裡帶前綴的兩個形狀，清單改了這句跟著改
rule_tests_repo() {
  printf '%s' '跑測試用這個 repo 的指令（先看 CLAUDE.md，再看 package.json / pyproject），寫成 dontAsk 允許清單有的形狀：pnpm test、pnpm vitest、pytest、uv run、go test；指令前不加 `VAR=…` 或 `export`，`TEST_DATABASE_URL=` 接 pnpm test / pnpm vitest 除外；清單外的測試指令被 dontAsk 拒就開 needs: run gate，不換寫法重試'
}

rule_interactive() {
  printf '%s' 'interactive：要授權就直接問，不寫 gate'
}
