#!/usr/bin/env bash
# skills/apply/SKILL.md 的子 change 一節：分配規則與 subagent 的 brief。只證明規則寫在對的段落；agent 守不守由 eval 驗。
# 驗收：openspec/changes/apply-fanout/specs/subchange-apply/spec.md「apply skill 寫明分配規則」
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
SK="$OPSX_ROOT/skills/apply/SKILL.md"
assert_file "$SK"
has() { grep -qF -- "$1" "$2" || fail "'$1' not in $(basename "$2")"; }
section() { awk -v h="## $1" '/^```/{fence=!fence} index($0,h)==1{on=1;print;next} !fence && /^## /{on=0} on' "$SK"; }
SUBS="$FX/subs"
section "When the main change has subs/" > "$SUBS"
[ -s "$SUBS" ] || fail "section missing: When the main change has subs/"

# --- Scenario：apply skill 寫明分配規則 ---
for k in '先 propose 沒有 tasks.md 的子殼' 'depends-on' 'subagent' '<主>--<子>' 'DONE <子> <sha>' 'NEEDS-USER <子>' '子殼的 gates.md' '不 push'; do
  has "$k" "$SUBS"
done

# --- Scenario：apply skill 寫明疊回規則（openspec/changes/apply-fanout/specs/subchange-stack/spec.md）---
for k in 'opsx stack' 'workplan 順序' '退出 3' 'session 自己重做' '/opsx-workflow:review' '/opsx-workflow:pr' '不在衝突標記上手解'; do
  has "$k" "$SUBS"
done

# --- stop-gate-waits-on-subagents：收到 DONE 要把子殼 status 寫成 n/n，Stop hook 才不把等疊當成 subagent 在跑 ---
has 'opsx status apply <total>/<total>' "$SUBS"
has '--sub <子> --worker session' "$SUBS"
has 'anything that is not `NEEDS-USER`' "$SUBS"

# --- me-20261111-1326：subagent 不勾子殼 tasks.md（commit 閘門只要求檔案存在），session 疊上 PR branch 時勾 ---
has 'does not check off the sub-shell' "$SUBS"
has 'only requires' "$SUBS"
has 'the session checks off' "$SUBS"
! grep -qF 'the commit gate reads the sub-shell' "$SUBS" || fail "apply 子 change 一節不能再說 commit 閘門讀子殼的勾"

# --- grant-action：授權 gate 要寫 action:，值取自 hook 的 deny 訊息 ---
has 'action: <value>' "$SK"
has "grant hook's deny message" "$SK"

# --- grant-outbound-speech：Two modes 寫明對外發話是第三級、hook 不擋、發話前寫 gate；第二級列有 test-path ---
MODES="$FX/modes"
section "Two modes" > "$MODES"
for k in 'customer or anyone outside the team' 'level three' 'write a `type: approval` gate' 'test file in a directory with no tracked tests'; do
  has "$k" "$MODES"
done

# --- issue-backlink：/pr 5b 回原 issue 留 MR 連結是第二級 mr 的例外，閘門會判；其餘對外發話仍是第三級 ---
has '`/opsx-workflow:pr` step 5b' "$MODES"
has 'level two under `mr`' "$MODES"
GR="$OPSX_ROOT/references/grants.md"
grep -F '**要授權**' "$GR" | grep -qF '回原 issue 留 MR 連結' || fail "grants.md 第二級列要含回原 issue 留 MR 連結"
grep -qF 'hook 看不到 issue 留言' "$GR" && fail "grants.md 不能再說 hook 看不到 issue 留言"
grep -qF '其他 issue 留言' "$GR" || fail "grants.md 要寫明其他 issue 留言仍是第三級"
# 被擋的動作開 gate 是通則；skill 步驟明定記成失敗的 deny 是唯一例外
has 'unless a skill step names that deny as a failure to record' "$SK"

# --- review-fix-in-scope：apply 接 review 退回的 task；pr 在有待修時拒絕 ---
has '## R<N>. review 退回' "$SK"
has '測試先紅再修' "$SK"
has '待修（範圍內）' "$OPSX_ROOT/skills/pr/SKILL.md"
has '/opsx-workflow:apply <slug>' "$OPSX_ROOT/skills/pr/SKILL.md"

# --- 範圍外開卡一律走 opsx new，帶 --type 與 path:line，slug 可能是既有的卡（specs/card-auto-merge「apply 的範圍外開卡」）---
grep -F "A problem outside this card's scope" "$SK" > "$FX/row6"
[ "$(wc -l < "$FX/row6" | tr -d ' ')" = 1 ] || fail "skeleton 第 6 列要剛好一行"
for k in 'opsx new' '--kind-of-work' '--type' '--standalone' 'path:line' '## 候選' 'never dispatch'; do has "$k" "$FX/row6"; done
# 沒帶 --name 的 opsx new 會被拒絕：教的指令要帶卡名（board-actions「卡名由 --name 指定」）
has 'opsx new --name <描述性卡名>' "$FX/row6"
for k in 'openspec new change' '--area' 'areas.txt'; do ! grep -qF -- "$k" "$FX/row6" || fail "第 6 列不能再提 $k"; done
# opsx new 一律開新卡，長的證據寫進新卡自己的 ## 證據
has 'Put longer evidence under `## 證據` in the new card' "$FX/row6"

# --- 修完回到哪一站看使用者審過了沒；opsx stack 認得已經在分支上的 commit（map-once-at-mr specs/skill-chain、subchange-stack）---
has 'before the user approves it' "$SK"
has 'after the user approved it' "$SK"
has 'already on the PR branch' "$SK"

# --- me-20261111-1326：開卡步驟不教 agent 帶 --source（第 6 列）---
has '不要帶 `--source`' "$FX/row6"

# --- me-20261111-1326：worktree 沒有 openspec/，openspec 指令走主 checkout；測試一律 bash tests/run.sh，不帶前綴環境變數 ---
has '主 checkout' "$SK"
has 'bash tests/run.sh' "$SK"
# guard-target-repo-gaps/subs/skill-review-apply-docs specs/skill-text-fixes「openspec 指令用子殼」「不再教 cd 過去再 cd 回來」
grep -F 'A dispatch worktree has no `openspec/`' "$SK" > "$FX/apply-step2"; [ -s "$FX/apply-step2" ] || fail "step 2 dispatch worktree 那句不見了"
has '(cd <主 checkout> && openspec' "$FX/apply-step2"
has 'run `pwd` first' "$FX/apply-step2"
! grep -qF 'cd <worktree root>' "$FX/apply-step2" || fail "step 2 不該再教 cd 回 worktree"
! grep -qF 'back in the next command' "$FX/apply-step2" || fail "step 2 不該再教下一個指令 cd 回來"
! grep -qE '^[[:space:]]*(`)?OPSX_ROOT=' "$SK" || fail "apply SKILL.md 不能有 OPSX_ROOT= 開頭的測試指令範例"
# agent-20261116-1405 Scenario：skill 的測試步驟依 repo
has 'When the repo has `tests/run.sh` (only the file name counts, not its content), the command is `bash tests/run.sh' "$SK"
! grep -qF 'In this repo the command is `bash tests/run.sh' "$SK" || fail "apply SKILL.md 不能無條件寫 bash tests/run.sh"
! grep -qF '(`bash tests/run.sh <name>` filters by file name)' "$SK" || fail "apply SKILL.md 的檔名過濾說明要限於有 tests/run.sh 的 repo"
! grep -qF 'and read its output file: `tests/run.sh` prints' "$SK" || fail "apply SKILL.md 的 START 進度說明要限於有 tests/run.sh 的 repo"
# 開 gate 那一步寫明每個 repo 有建議的 decision 交協調者 session 判斷（specs/opsx-autonomy「agent 規則寫明誰答 gate」）
grep -E '^\| 5 \|' "$SK" > "$FX/apply5"
grep -qF 'in every repo' "$FX/apply5" || fail "apply 第 5 步要寫 in every repo"
grep -qF 'not one that needs your hands, a merge, has no recommendation, is a stuck gate or carries `needs: run`' "$FX/apply5" || fail "apply 第 5 步要寫哪些 decision 仍留給人"
grep -qF 'deploys, changes CI, touches secrets, spends money or speaks outside the team' "$FX/apply5" || fail "apply 第 5 步要寫第三級、花錢、對外的題仍留給人（D2）"
grep -qF 'the coordinator session judges it against the card'"'"'s spec and the principles and answers within its next round, and the answer starts with 「協調者判斷：」' "$FX/apply5" || fail "apply 第 5 步要寫交協調者判斷、答案以協調者判斷開頭"
! grep -qF '協調者代決，照建議' "$FX/apply5" || fail "apply 第 5 步不該再寫照建議代答"
# 代答範圍跟卡的派工模式走：互動模式的 decision 交人，單主 change 的 split 除外（board-column-owners D7）
grep -qF 'on an interactive card (dispatch mode `interactive`) every decision gate waits for the user, except a split gate with one main change' "$FX/apply5" || fail "apply 第 5 步要寫互動模式的 decision 交人"
! grep -qF 'every gate in other repos' "$FX/apply5" || fail "apply 第 5 步不該再把其他 repo 的 gate 都交人"
! grep -qF 'In the opsx-workflow repo the coordinator answers' "$FX/apply5" || fail "apply 第 5 步不該再把代答限定在 opsx-workflow"
! grep -qF '協調者判定' "$FX/apply5" || fail "apply 第 5 步不該再有範圍判斷的答案文字（D5）"
! grep -qF 'The coordinator never answers any gate' "$SK" || fail "apply SKILL.md 不該再寫協調者不答任何 gate"

# agent-20261126-1119-2：第 4 步不手改產生檔（specs/apply-generated-files）
grep -E '^\| 4 \|' "$SK" > "$FX/apply4"
# 每句連條件一起比：刪掉條件、對調分支或把 or 改成 and 都要紅
# 改檔之前就找守門測試，找法只指到 Test agent 段落
has 'Before you edit a file, decide whether a generator owns it, and look for its guard test as the Test agent section says before the edit, not after it.' "$FX/apply4"
! grep -qF 'git grep -l -F' "$FX/apply4" || fail "第 4 步不該自己列守門測試的找法"
# 認定產生檔的訊號（Examples 每一列）
has 'A generator owns the file when the repo CLAUDE.md says so, when a guard test asserts it equals the generator output, or when its header says generated or do not edit.' "$FX/apply4"
has 'A file with none of these signals is edited directly.' "$FX/apply4"
has 'A file the repo CLAUDE.md tells you to hand-edit after generating follows CLAUDE.md, for example drizzle migration SQL.' "$FX/apply4"
# 兩類產生器；從其他輸入產生的檔只在產生器跑不了時才改
has 'When the generator builds the file from another input, edit that input and run the generator again, and do not edit the generated file unless the generator cannot run, as below.' "$FX/apply4"
! grep -qF 'never edit the generated file' "$FX/apply4" || fail "第 4 步不能同時寫 never edit 與被擋時照格式改"
has 'When the generator reads the file back and rewrites it in canonical form, such as `pnpm i18n:split` or a formatter, edit the file directly and run the generator, its `--check` mode or the guard test before the commit.' "$FX/apply4"
# 產生器跑不了，有守門測試：輸入與產生檔都改
has 'When a hook, dontAsk or the sandbox stops the generator from running, and a guard test asserts the file equals the generator output, edit the input if there is one, edit the generated file in the exact generator output format, run that test before the commit and commit only when it is green.' "$FX/apply4"
# 產生器、--check 或守門測試紅，兩類都一樣處理
has 'When the generator, its `--check` mode or the guard test stays red, do not commit, and after two failed rounds of fixes follow the Test agent On FAIL rule.' "$FX/apply4"
# 產生器跑不了，沒有守門測試：兩類各自怎麼改
has 'When the generator cannot run and no such guard test exists, write the step 5 gate with `type: decision`, `needs: run` and `by: coordinator` and the full generator command as its recommendation.' "$FX/apply4"
has 'A file built from another input stays unedited until that run, and you edit only the input.' "$FX/apply4"
has 'A file the generator reads back you edit directly, and you commit only after the run leaves it unchanged or you have taken in its rewrite.' "$FX/apply4"
# 怎麼認出沙盒擋下；其他非 0 結束是產生器自己的錯
has 'The sandbox stopped the generator when its output shows EPERM, `Operation not permitted` or a sandbox violations block.' "$FX/apply4"
has 'Any other non-zero exit is the generator reporting its own error, which is a failure to fix, not a generator that cannot run.' "$FX/apply4"
# 有守門測試時手改是第 5 步的例外（D9）
has 'This edit is the one exception to the step 5 rule never to get around a block, because the guard test proves the file equals the generator output.' "$FX/apply4"
# 守門測試自己被沙盒擋，當成沒有守門測試（D10）
has 'A guard test whose own output shows these signs counts as no such guard test.' "$FX/apply4"
# 產生器管的檔找不到產生器指令（D11、D12）
has 'A file a generator owns but whose generator command you cannot find is not edited, and you write the step 5 gate with `type: decision` that asks how to change it.' "$FX/apply4"
! grep -qF 'A file whose header says do not edit but whose generator command' "$FX/apply4" || fail "找不到產生器指令的規則不能只管 do not edit 檔頭（D12）"
# 驗收：openspec/changes/apply-static-guards/specs/apply-static-guards/spec.md
TA="$FX/test-agent"
section "Test agent" > "$TA"
[ -s "$TA" ] || fail "section missing: Test agent"
# Scenario：Test agent 段落寫明靜態守門算相關測試
has 'a static guard whose scan covers a file you changed' "$TA"
has 'needs no database, network or other service' "$TA"
# R1.1、D15：brief 帶被改檔案，清單用本地的 main，不 fetch
has 'the files this change touches (`git diff --name-only <primary remote>/main...HEAD` against the local ref, no fetch, plus the uncommitted ones, untracked new files included, from `git status --porcelain`;' "$TA"
# Scenario：不跑全套的原句保留
has 'Do not run the whole suite; CI does that.' "$TA"
! grep -qiE 'exception to|except for static' "$TA" || fail "靜態守門不能寫成不跑全套的例外（D2）"
# Scenario：Test agent 段落寫明找守門的兩種方法（D12、D20：宣告的目標只用來列守門檔）
has 'pnpm test:ring0' "$TA"
has 'use it only to list the guard files, and run only the ones whose scan covers a file you changed' "$TA"
has 'skip the search below; a script name alone (`test:unit`) does not count. Otherwise, first check' "$TA"
# D13：不管改了哪類檔都讀索引
has 'check whether the repo'"'"'s CLAUDE.md lists a document to read before changing files, whatever kind of file you changed' "$TA"
has 'read the guard index it points to in full, never through `grep | head`' "$TA"
has 'run every guard the index lists whose scan covers a file you changed, whether or not the grep below finds it' "$TA"
has 'the helpers they import' "$TA"
# D14：清單不含 find
has '(`readdirSync`, `readdir`, `glob`, `os.walk`, `os.listdir`, `os.scandir`, `iterdir`, `WalkDir`, `ReadDir`, `git ls-files`)' "$TA"
# D39：宣告的指令帶環境變數時用它本身跑
has 'when that command sets environment variables in front, run the guards through the command itself with the guard paths appended, `pnpm test:ring0 <guard paths>`, not through vitest directly' "$TA"
# D41：「失敗」只指 git 步驟
has 'A failure here means a git step (checkout, apply); the guard exiting non-zero on the base is what you compare, not a failure.' "$TA"
! grep -qF '`find`' "$TA" || fail "grep 清單不能有 find（D14）"
# Scenario：只 grep 被改路徑不夠
has 'A grep for the changed path alone misses a guard that builds its root from segments' "$TA"
! grep -qF 'grep the test files for the changed path' "$TA" || fail "不能叫 agent 只 grep 被改路徑（D3）"
# Scenario：守門在 base 也紅時不擋卡（Examples 三列）
has 'compare it with the base before fixing anything' "$TA"
has 'run the same guard on the base commit' "$TA"
has 'git merge-base HEAD <primary remote>/main' "$TA"
has 'when the fetch fails, the red is this change'"'"'s failure' "$TA"
# D19、D25：只在這張卡自己的 worktree 比 base
has 'anywhere else other sessions'"'"' edits may share the tree, so the base is not run' "$TA"
# D16、R3.1：stash 安全步驟，順序一整串
has 'git branch --show-current' "$TA"
has 'set the work aside with `git stash push -u -m <unique tag>` and note the entry'"'"'s SHA by matching that tag in `git stash list --format='"'"'%H %gs'"'"'`, never from the top of the list' "$TA"
has 'no matching entry means nothing was stashed, so do not run the base' "$TA"
has 'When the tree is clean, skip the stash.' "$TA"
has 'Check out the base, run the guard in the foreground until it exits, then check the branch out again and, when you stashed, `git stash apply <sha>`, whether the guard passed or failed.' "$TA"
has 'Drop the entry found by its tag only after the apply exits 0 and `git status --porcelain` shows the changes back' "$TA"
has 'keep the entry, leave the tree as it is, and write a gate that names the SHA' "$TA"
has 'never a bare `git stash`' "$TA"
has 'When any of that cannot be done, do not run the base' "$TA"
# D11、R3.3：逐筆比，去掉行號欄號
has 'Compare failure by failure (file and message, with line and column numbers and any other standalone numbers in the message removed), not red against green, and count them' "$TA"
# D35：識別字裡的數字保留
has 'A number inside an identifier (`msg_404`) is part of the message and stays.' "$TA"
# D36：base 列不出失敗時不用 base 結果
has 'When the guard on the base times out, or is red but lists no failure, do not use the base result: the red is this change'"'"'s failure, and the reply says the base comparison was not run.' "$TA"
# D22：比筆數
has 'count them: more failures with the same file and message on this change than on the base is this change'"'"'s failure' "$TA"
# D23：base 跑完切不回或 apply 失敗
has 'When the branch cannot be checked out again, or the apply fails or does not bring the changes back after the base ran, do not use the base result: the red is this change'"'"'s failure; stop and write a gate that names the commit you are on and the stash SHA' "$TA"
# D21：被改檔案含 untracked
has 'plus the uncommitted ones, untracked new files included' "$TA"
has 'Every failure on this change also on the base: not this change'"'"'s failure; say so in the reply, open a card by skeleton row 6, and count that guard as green' "$TA"
has 'the run'"'"'s other tests keep their own result' "$TA"
has 'Any failure the base does not have: it is this change'"'"'s failure, and the two fix cycles below apply' "$TA"
has 'still red after two cycles is recorded `--tests red` like any other test' "$TA"
# R1.2、R3.2、D17：只有往下掉或刪檔才改基線，往上是這張卡的紅
has 'A ratchet guard red because this change lowered a count or removed a file is fixed in this task: the baseline file the guard names is in scope.' "$TA"
has 'A count that went up is this change'"'"'s failure; never raise a baseline number.' "$TA"
# D18：needs: run gate 之後記紅、往下做
has 'write a `needs: run` gate for that command instead of aborting the change, record that guard `--tests red`, and go on to the next change' "$TA"
# D24：宣告的目標要 CLAUDE.md 寫明只跑不需服務的測試，script 名字不算
has 'When the repo'"'"'s CLAUDE.md says a command runs only tests that need no service (such as `pnpm test:ring0`)' "$TA"
has 'a script name alone (`test:unit`) does not count' "$TA"
# D25：只在目錄名等於卡名的 worktree 跑 base
has 'Run the base only in the worktree whose directory name is this card'"'"'s name' "$TA"
! grep -qF 'one under `.claude/worktrees/` that no other session uses' "$TA"
# D26：改到守門檔本身不做 base 比對
has 'When this change edits the guard file itself, do not run the base: the red is this change'"'"'s failure.' "$TA"
# D27：免服務指令那條路也讀組掃描根的那幾行
has 'read the lines in each guard that build the root it scans, as for the grep below, to decide whether it covers a file you changed' "$TA"
# D28：必讀表多份文件時都讀
has 'When it lists several documents, read every one that has a table of test files or guards; each counts as an index.' "$TA"
# D29：數字也去掉，數字比 base 大才算紅
has 'with line and column numbers and any other standalone numbers in the message removed' "$TA"
has 'a matched failure whose number is higher on this change than on the base is this change'"'"'s failure' "$TA"
# D30：import 被改檔也算蓋到
has 'A guard that imports a file you changed directly also covers it; an indirect import is left to CI.' "$TA"
# D37：本地沒有 main ref 時先 fetch
has 'when the local `<primary remote>/main` ref does not exist, `git fetch <primary remote> main` first' "$TA"
# D38：detached HEAD 不跑 base
has 'When it prints nothing (a detached HEAD), do not run the base: the red is this change'"'"'s failure.' "$TA"
# D42：base 通過就是比過了
has 'A guard that passes on the base was compared: the red is this change'"'"'s failure, and the reply does not say the comparison was skipped.' "$TA"
# D43：修正後仍紅，拿第一次的 base 清單再比
has 'When the guard is still red after a fix cycle, compare again against the base failures from the first run; do not run the base again.' "$TA"
# D44：apply 成功但改動沒回來也要寫 gate
has 'when the apply fails, or exits 0 but `git status --porcelain` does not show the changes back, keep the entry' "$TA"
# D34：列不出可比失敗時不比 base
has 'When a red guard lists no failure to compare (it timed out, or only exited non-zero), do not run the base: the red is this change'"'"'s failure.' "$TA"
# D31：比同一位置的數字，對不上照筆數
has 'The number compared is the one in the same place in the message once line and column numbers are removed; when the places do not line up, compare by count.' "$TA"
# D32：stash 之後任何一步失敗都先切回並 apply
has 'When any step after the stash fails, check the branch out again and apply the stash first' "$TA"

# --- propose-done-to-queue specs/apply-merge-main-after-deps：依賴都合了先 merge 最新 main ---
MM="$FX/merge-main"
awk '/^### 2b\. /{on=1;print;next} on && /^#{2,3} /{on=0} on' "$SK" > "$MM"
[ -s "$MM" ] || fail "section missing: ### 2b."
# 正例：那一步含 depends-on、opsx target-branch、git fetch、git merge，寫在寫測試的步驟（Per task: the skeleton）之前
# map-range-weekly-branch specs/apply-merge-main-after-deps：merge 的是 opsx target-branch 印的目標分支，不寫死 main
TFETCH='git fetch <primary remote> +refs/heads/<target>:refs/remotes/<primary remote>/<target>'
for k in 'depends-on' 'opsx deps <name> --repo' 'opsx target-branch <name> --repo <主 checkout absolute path>' "$TFETCH" 'git merge <primary remote>/<target>' 'before writing any test or code'; do has "$k" "$MM"; done
for k in 'git fetch <primary remote> main' 'git merge <primary remote>/main' 'git fetch <primary remote> <target>'; do assert_not_grep "$k" "$MM"; done
# 先問目標分支再 fetch：在「every line is merged or archived」那一條裡，opsx target-branch 排在 fetch 目標分支前面
MA="$(grep -F 'every line is `merged` or `archived`' "$MM")"
tb="$(printf '%s\n' "$MA" | grep -boF 'opsx target-branch <name>' | head -1 | cut -d: -f1)"
tf="$(printf '%s\n' "$MA" | grep -boF "$TFETCH" | head -1 | cut -d: -f1)"
[ -n "$tb" ] && [ -n "$tf" ] && [ "$tb" -lt "$tf" ] || fail "merged／archived 那一條要先跑 opsx target-branch 再 fetch 目標分支：$MA"
# 2a 的 merge 把分出點移到最新的目標分支，不寫死 main
has 'its merge moves the branch point to the newest commit of the target branch' "$SK"
assert_not_grep 'moves the branch point to the newest main' "$SK"
[ "$(grep -n '^### 2b\. ' "$SK" | cut -d: -f1)" -lt "$(grep -n '^## Per task: the skeleton' "$SK" | cut -d: -f1)" ] || fail "merge main 那一步要在 Per task 之前"
# 反例：合不乾淨 abort、開 decision gate 停下，不叫 agent 自己改衝突接著做
for k in 'git merge --abort' 'type: decision' 'conflicting file' 'then stop'; do has "$k" "$MM"; done
grep -qiE 'resolve|fix the conflict|衝突標記上手解' "$MM" && fail "merge main 那一步不能叫 agent 自己解衝突：$(cat "$MM")"
# 反例：不 rebase、不 force
grep -qE 'git rebase|--force' "$MM" && fail "merge main 那一步不能有 git rebase 或 --force：$(cat "$MM")"
# 反例：沒有依賴（opsx deps 印不出東西）跳過
has 'exits 0 and prints nothing (the card has no depends-on): skip this step' "$MM"
# 有 open 的依賴不 merge
has 'Any line is `open`' "$MM"
# 退出非 0（例如依賴成環）不當成沒有依賴：開 decision gate 停下（me-20261120-1138-2，specs/workplan-deps「apply 遇到 opsx deps 失敗就開 gate」）
has 'It exits non-zero (a dependency cycle, for one): stdout is empty then too, so this is not "no dependencies". Write a `type: decision` gate with its stderr pasted in, then stop; do not start the card.' "$MM"
# 非 0 那條排在「沒印東西」前面，agent 由上往下比對才不會先跳過（design D16）
nz="$(grep -nF 'It exits non-zero (a dependency cycle' "$MM" | head -1 | cut -d: -f1)"
e0="$(grep -nF 'exits 0 and prints nothing' "$MM" | head -1 | cut -d: -f1)"
[ -n "$nz" ] && [ -n "$e0" ] && [ "$nz" -lt "$e0" ] || fail "step 2b 的非 0 規則要排在 exits 0 and prints nothing 前面"
# deps-met-by-open-mr：有 mr-open 時先 merge main（D14：已合的依賴也要進來），再疊依賴分支（opsx deps --branches 的清單）；
# 已經 merge 過的依賴分支不再 merge（D4：review 退回再 apply 也一樣）；fetch 失敗開 decision gate 停
MO="$(grep -F 'Any line is `mr-open`' "$MM")"
[ -n "$MO" ] || fail "2b 要有 mr-open 那一條：$(cat "$MM")"
for k in 'opsx deps <name> --branches --repo' 'opsx target-branch <name>' "$TFETCH" 'git merge <primary remote>/<target>' 'git fetch <primary remote> +refs/heads/<branch>' 'git merge <primary remote>/<branch>' "git log --merges -E --grep=\"<primary remote>/<branch>('|\$)\""; do
  printf '%s\n' "$MO" | grep -qF -- "$k" || fail "mr-open 那一條要有「${k}」：$MO"
done
# 比對完整分支名（D16）：子字串比對會把 feat/x 當成 feat/x-2 合過
printf '%s\n' "$MO" | grep -qF -- '--fixed-strings' && fail "mr-open 那一條不能用 --fixed-strings 子字串比對（D16）：$MO"
printf '%s\n' "$MO" | grep -qF 'do not merge main' && fail "mr-open 那一條不能再寫 do not merge main（D14）：$MO"
mmain="$(printf '%s\n' "$MO" | grep -boF 'git merge <primary remote>/<target>' | head -1 | cut -d: -f1)"
mbr="$(printf '%s\n' "$MO" | grep -boF 'git merge <primary remote>/<branch>' | head -1 | cut -d: -f1)"
[ -n "$mmain" ] && [ -n "$mbr" ] && [ "$mmain" -lt "$mbr" ] || fail "mr-open 那一條要先 merge 目標分支再疊依賴分支：$MO"
FF="$(grep -F 'A fetch of a dependency branch fails' "$MM")"
[ -n "$FF" ] || fail "2b 要寫 fetch 依賴分支失敗的處理：$(cat "$MM")"
for k in 'type: decision' 'stderr' 'then stop' 'do not fall back to merging the target branch'; do
  printf '%s\n' "$FF" | grep -qF -- "$k" || fail "fetch 失敗那一條要有「${k}」：$FF"
done
# D12：opsx target-branch 非零退出、目標分支 fetch 失敗也照同一條處理，不照本機的 ref 繼續 merge
for k in '`opsx target-branch` exits non-zero' 'the fetch of the target branch fails' 'never merge the local'; do
  printf '%s\n' "$FF" | grep -qF -- "$k" || fail "fetch 失敗那一條要有「${k}」（D12）：$FF"
done
# 有一行 open 照舊不開工；mr-open 的規則排在 open 之後、merge main 那條之前
op="$(grep -nF 'Any line is `open`' "$MM" | head -1 | cut -d: -f1)"
mo="$(grep -nF 'Any line is `mr-open`' "$MM" | head -1 | cut -d: -f1)"
mm="$(grep -nF 'every line is `merged` or `archived`' "$MM" | head -1 | cut -d: -f1)"
[ -n "$op" ] && [ -n "$mo" ] && [ -n "$mm" ] && [ "$op" -lt "$mo" ] && [ "$mo" -lt "$mm" ] || fail "2b 的順序要是 open → mr-open → 全部合了：$(cat "$MM")"

# --- Scenario（propose-done-to-queue/subs/dedup-merged-scope specs/merged-overlap-check）：apply 開工第一步跑 opsx overlap ---
OV="$FX/overlap"
awk '/^### 2a\. /{on=1;print;next} on && /^#{2,3} /{on=0} on' "$SK" > "$OV"
[ -s "$OV" ] || fail "section missing: ### 2a."
for k in 'opsx overlap <name> --repo' 'type: decision' 'before writing any test or code'; do has "$k" "$OV"; done
# D30：overlap 非 0 退出不是「沒輸出」，要開 gate、貼 stderr
has 'exits non-zero' "$OV"; has 'stderr' "$OV"
# 依賴卡自己合進 main 的 commit 不算重疊，不然有依賴的卡每張都開 gate
has 'leaves out the commits that merged the card'"'"'s own workplan dependencies' "$OV"
# 要在 2b 的 merge main 之前：merge 會把分支點移到 main 最新，之後就比不出來
[ "$(grep -n '^### 2a\. ' "$SK" | cut -d: -f1)" -lt "$(grep -n '^### 2b\. ' "$SK" | cut -d: -f1)" ] || fail "overlap 那一步要在 2b 之前"
# 反例：沒有輸出照常往下，不開 gate
has 'prints nothing: carry on, no gate' "$OV"

# --- agent-20261126-1119 specs/apply-related-checks：Test agent 的型別檢查與守門測試 ---
# 觸發條件與指令找法（D3、D5、D8）
for k in 'exported symbol' 'imported by a file outside the diff' '`.tsx`' '`.py`' 'mypy' 'Otherwise run no typecheck' 'no typecheck command' 'say so in the reply'; do
  has "$k" "$TA"
done
has '`git diff --name-only <pre-merge sha> HEAD`' "$TA"
has 'the pre-merge sha (`ORIG_HEAD` read right after the merge)' "$TA"
has 'with no pre-merge sha given, no merge happened' "$TA"
! grep -qF 'HEAD^1' "$TA" || fail "Test agent 不該再用 HEAD^1 判斷 merge 帶進的檔（D8）"
# 被拒開 gate，不交 CI（D5）；回報帶型別檢查結果，由 session 開 gate（R1.2）
for k in 'When a hook or dontAsk denies the typecheck, never hand it to CI' '`type: decision`' '`needs: run`' '`by: coordinator`' 'does not continue to review' '`TYPECHECK: PASS|FAIL|DENIED <command and deny message>|SKIPPED <reason>|NOT-TRIGGERED`' 'the session that spawned the Test agent (apply, or babysit after its merge) writes the gate, not the Test agent' 'whose recommendation is the full command' 'apply does not continue to review and babysit does not push' 'A `TYPECHECK: FAIL` from an error this change or this merge brought makes `STATUS` FAIL'; do
  has "$k" "$TA"
done
! grep -qF 'the apply session writes the gate' "$TA" || fail "寫 gate 的不只 apply session（R3.2）"
# 紅時先在 main 跑（D6）
has 'An error that main also has is listed in the reply and not fixed here' "$TA"
has 'only the errors this change or this merge brought are fixed' "$TA"
has '`git worktree add --detach <scratch dir> <remote>/main`, never by switching or stashing this tree' "$TA"
has 'remove it with `git worktree remove` afterwards' "$TA"
has 'when that is denied or cannot run' "$TA"
has 'same file and the same message, whatever the line' "$TA"
# 守門測試三個來源，逐檔判斷（D4、D10、D11）
for k in "the guard tests the repo's CLAUDE.md names" '`git grep -l -F' "the changed file's directory and the directory above it" 'do not guess' '`.yml`' 'whether or not the change also touches source'; do
  has "$k" "$TA"
done

# --- board-driven-automation/subs/apply-gate-text specs/apply-gates ---
grep -E '^\| 5 \|' "$SK" > "$FX/apply5"
grep -E '^\| 8 \|' "$SK" > "$FX/apply8"
grep -E '^\| 4 \|' "$SK" > "$FX/apply4"
# Scenario：跑測試的 needs: run gate 欄位齊全；只寫分支名不算寫了 ref
has 'A `needs: run` gate names the ref as the branch name plus the full 40-character commit sha, and a branch name alone is not a ref' "$FX/apply5"
has 'the full command' "$FX/apply5"
has 'the expected number of files, the expected number of cases and the `-t` pattern of the new cases' "$FX/apply5"
# Scenario：連線字串用變數名指涉；整串連線字串寫進 gates.md
has '`$TEST_DATABASE_URL` or the env file path' "$FX/apply5"
has 'never a literal password, token or connection string with credentials, such as a `TEST_DATABASE_URL` with its password in it' "$FX/apply5"
# Scenario：答覆對得上；答覆少跑一支檔
has 'check its ref and sha against the gate and the files and cases it ran against the expected ones, and check the task off only when they all match' "$FX/apply5"
has 'do not check the task off and open the next gate that states the difference' "$FX/apply5"
has 'compare the files the run actually reached with the files named' "$FX/apply8"
# Scenario：needs: run gate 要不要加 by: coordinator（Examples 每一列）
has 'add `by: coordinator` when the command is one the sandbox blocked and one run clears, such as a `git push` or a generator' "$FX/apply5"
# ring3 也加 by: coordinator，建議只寫卡自己的測試檔、不帶連線字串，由 coordinate 自動跑（db-tests-auto-run）
has 'also for a ring3 test, whose 建議 is only `pnpm vitest run --project ring3 <the card'"'"'s own test files>` with no connection string: coordinate creates and migrates the card'"'"'s test database and runs it' "$FX/apply5"
has 'not for a step that needs a person to look at a screen or confirm, or dependencies the user installs' "$FX/apply5"
grep -qF 'ring3 test that needs the pane relaunched' "$FX/apply5" && fail "第 5 列不能再叫 ring3 重開 pane"
# Scenario：第 5 列跟 lead 職責 2 一致（D80）：coordinate 不代答 needs: run；by: coordinator 是代跑，白名單形狀 coordinate 跑、其他 lead 跑（coordinate-runs-mechanical-gates）
has 'is a stuck gate or carries `needs: run` (a `by: coordinator` gate is a command run for you with its output passed back, not a judgment: coordinate runs it when it has one of the whitelisted test or typecheck shapes in `../lead/SKILL.md` duty 2, and the lead runs any other)' "$FX/apply5"
grep -qF 'without `by: coordinator`' "$FX/apply5" && fail "第 5 列不能再寫 coordinate 代答帶 by: coordinator 的 needs: run"
# 守門測試的 vitest 指令走 allow 清單有的 pnpm vitest（D88）
has "pnpm vitest run --project '<target project>' <guard paths>" "$TA"
grep -qF 'npx vitest run --project' "$TA" && fail "守門測試指令不用 npx vitest"
# Scenario：找不到產生器指令；產生器跑不了的 gate 不受影響
has 'That gate has no `建議:` line, so the coordinator does not answer it and it waits for the user.' "$FX/apply4"
# Scenario：沒有 tests/run.sh 的 repo；被拒後換寫法重試
has 'Without `tests/run.sh`, write the command in a shape the dontAsk allow list has (`pnpm test`, `pnpm vitest`, `pytest`, `uv run`, `go test`), with no `VAR=…` or `export` in front, except `TEST_DATABASE_URL=` before `pnpm test` or `pnpm vitest`.' "$TA"
has 'A test command outside that list that dontAsk denies gets a `needs: run` gate; do not retry it in another spelling.' "$TA"

# --- board-driven-automation/subs/apply-flow-text specs/apply-skeleton ---
# Scenario：每份 skill 的 opsx status 範例都帶 --change；範例不帶 --change 時印檔名與行號
for f in apply review propose explore; do
  grep -nE 'opsx status (apply|review|propose|explore|grill|pr|archive|<phase>|--show)' "$OPSX_ROOT/skills/$f/SKILL.md" | grep -v -- '--change' > "$FX/nochange"
  [ -s "$FX/nochange" ] && fail "skills/$f/SKILL.md 的 opsx status 範例要帶 --change：$(cut -c1-80 "$FX/nochange")"
done
# Scenario：router 點名的卡跟被叫的不同
has 'when the router line names a different card from the slug you were called with, work on the slug you were called with, run `git branch --show-current` first, and switch back to this card'"'"'s branch before you commit or write a gate' "$SK"
# Scenario：回應多一個欄位；找不到前端型別
grep -E '^\| 1 \|' "$SK" > "$FX/apply1"
has 'When a server row or response gains a field, grep the frontend type definitions for it and add the field in the same task; when you find none, say so in the reply and do not guess.' "$FX/apply1"
# Scenario：task 新增一支測試檔；刪除的 export 在 main 上有新呼叫點
grep -E '^\| 10 \|' "$SK" > "$FX/apply10"
has 'Add a new untracked file with `git add <that file>` first, then commit by pathspec' "$FX/apply10"
has 'When the task deletes or renames an export, run `git fetch <remote> main` and `git grep <name> <remote>/main` to find the callers main gained since the branch point, and change them too, not only the ones on this branch.' "$FX/apply10"
# --- specs/subchange-apply ---
# Scenario：新 worktree 跑得起測試；新 worktree 沒裝依賴
has 'Before spawning, check that a new worktree opened from the PR branch HEAD can run the test file of the sub-change'"'"'s first task; only then spawn' "$SUBS"
has 'When it cannot (a missing command or dependency, or `git worktree add` denied by the sandbox), spawn nothing, apply those sub-changes one after another in this pane, and record why with `opsx log`' "$SUBS"
# Scenario：子 change 改名一支測試檔；只看測試綠就勾
has 'the 去處 check of skeleton step 10 is not skipped: the subagent runs it and lists the 去處 lines it checked in its `DONE` report' "$SUBS"
has 'Before checking off a sub-shell task whose sub-change deleted, renamed or replaced a test file, confirm every case of that file has a 去處 line; a task missing one stays unchecked.' "$SUBS"
# --- specs/apply-static-guards：產生的 .ts ---
has 'a `.ts` file a generator owns by the signals of skeleton step 4' "$TA"
has 'the extension alone never makes a `.ts` file generated' "$TA"

# --- apply-review-fix-evidence（specs/skill-text-fixes「apply skill 寫了四條」Examples 每一列）---
BACK="$FX/review-back"; section "When review sent tasks back" > "$BACK"; [ -s "$BACK" ] || fail "section missing: When review sent tasks back"
has 'A fix that only adds a test, because the code already looked right, still has to show the test can fail: 暫時改壞被守的那行, run the test, put the first lines of its red output in the commit body, then restore the line.' "$BACK"
has 'A red that a delegate reports counts only after you run it again yourself.' "$BACK"
has 'do not rewrite its text: 原文劃掉 with `~~…~~`, add a new task under the same group for what is right, and record the reversal and its evidence with `opsx log <slug> <your agent name> 已決定 "<what changed and why>" "<evidence>"`.' "$BACK"
grep -E '^\| 12 \|' "$SK" > "$FX/apply12"
has 'Then list 改到的每個既有斷言或 fixture, each with the rule it guarded before this change, so a loosened rule is not reported as routine upkeep.' "$FX/apply12"
has 'A subagent that stopped at a usage limit before it reported is the one exception: SendMessage 接著做 with that same subagent, and do not call `/opsx-workflow:apply` again or spawn another one, unless its worktree has been removed.' "$SUBS"
# 反例：沒被用量上限停住的 subagent，後續仍交新的 subagent
has 'A follow-up for a finished sub-change goes to a new subagent on that branch, not a resumed one.' "$SUBS"

# --- data-migration-ring3-gate ①（specs/skill-text-fixes「pr skill 與 dev playbook 寫了」，design D15）---
DEV="$OPSX_ROOT/skills/apply/references/playbooks/dev.md"
assert_file "$DEV"
has 'A migration with a RAISE guard check, or one that deletes or updates existing rows, needs dev／prod 唯讀計數 before the MR opens' "$DEV"
has 'without both counts the MR does not open: write a `type: decision` gate with `needs: run`' "$DEV"
has 'A migration that only adds a column or a table and touches no existing data needs no count.' "$DEV"

# --- open-tasks-hidden-by-mr D10、D19：apply 的五句（Scenario Outline）與前景跑測試那句（反例：照舊在）---
TA="$FX/test-agent"; section "Test agent" > "$TA"; [ -s "$TA" ] || fail "section missing: Test agent"
has 'Do not check a task off or commit before the Test agent reports `STATUS`.' "$TA"
# 兩句只對有 tests/run.sh 的 repo 成立（review r1 R1.8）
has 'With `tests/run.sh`, write each filter as the full file name ending in `.test.sh`, so it matches that one file.' "$TA"
has 'With `tests/run.sh`, for every file the change touches, `git grep -l -F <file name> tests/` finds more related tests' "$TA"
has 'run the test files tasks.md names in the foreground, with no pipe or redirect after the command' "$TA"
SETUP="$FX/setup"; section "Setup (both modes)" > "$SETUP"
has 'compare the loaded copy of `skills/` and `bin/` with the branch copy' "$SETUP"
has 'follow the branch copy and log it with `opsx log`' "$SETUP"
has 'also change the router, drive or the Stop hook that enforces it; when you cannot, open a card' "$SK"

# --- logic-map-own-diff-rebuild 2.1：實跑的 task 在 tasks.md 那個 task 底下記一行，不寫 report.md（specs/review-once「apply 不寫 report.md」）---
grep -E '^\| 9 \|' "$SK" > "$FX/apply9"
has 'When the task is a real run (a pane dispatched to actually run changed skill or reference text), write one sub-line under that task in tasks.md:' "$FX/apply9"
has '`- 實跑：<sha 前 7 碼> · <涵蓋的檔，逗號分隔> · <結果>`' "$FX/apply9"
has 'The sha is the commit the pane ran.' "$FX/apply9"
has 'The covered files are every skill or reference file the run proves was read and changed behavior' "$FX/apply9"
has 'The result is what the pane did, in one phrase.' "$FX/apply9"
# 反例：apply 不建也不改 report.md，review 才不會被跳過
has 'Never create or edit report.md for it: review copies the line into `## 實跑`' "$FX/apply9"
! grep -qF 'under `## 實跑` in report.md, adding the section' "$FX/apply9" || fail "apply 不能再寫 report.md 的 ## 實跑"

# --- guard-target-repo-gaps/subs/skill-review-apply-docs specs/skill-text-fixes ---
# Scenario：規格卡逐子句附出處（apply-spec-only-clause-check：規則在「spec-only 卡」一節，kind 表下、step 3b、step 10 指向它）
section "spec-only 卡" > "$FX/speconly"
[ -s "$FX/speconly" ] || fail "section missing: spec-only 卡"
has '逐子句附 file:line' "$FX/speconly"
has '已知缺口 → 卡' "$FX/speconly"
has '衝突比對' "$FX/speconly"
has 'every GIVEN, WHEN, THEN and AND step' "$FX/speconly"
# R1.2–R1.5：規則句是需求內文每一行、同文字出現幾次寫幾行、repo 外路徑不算、刪掉或改名的需求不用列、舊卡與 review 後不查
has 'every non-empty line of the requirement'"'"'s text' "$FX/speconly"
! grep -qF 'the first line under `### Requirement:`' "$FX/speconly" || fail "規則句不再只是需求底下第一行"
has 'gets one line for each time' "$FX/speconly"
has 'is outside the repo and does not count' "$FX/speconly"
has 'removes, or renames away from, is left out' "$FX/speconly"
has 'created on or after 2026-12-30' "$FX/speconly"
has 'only until review writes report.md' "$FX/speconly"
has '`- 子句：<the clause as the delta spec writes it' "$FX/speconly"
has 'replace the red-then-green of step 3b' "$FX/speconly"
has 'delete it, or rewrite it as 已知缺口 → 卡' "$FX/speconly"
has '`- 衝突比對：<requirement name>：' "$FX/speconly"
has "skeleton row 1's first grep of the main spec" "$FX/speconly"
has 'tracing the control flow' "$FX/speconly"
has 'tell that row apart' "$FX/speconly"
has 'never as SHALL or MAY' "$FX/speconly"
grep -E '^\| \*\*3b\*\* \|' "$SK" > "$FX/apply3b"; has 'tell that row apart' "$FX/apply3b"
has '`## spec-only 卡`' "$FX/apply3b"
has '`## spec-only 卡`' "$FX/apply10"
! grep -qF '逐子句附 file:line' "$FX/apply10" || fail "step 10 要指向 spec-only 卡一節，不再自己寫一份"
# kind 表下的說明：表格之後第一個非空行對每種 kind 指向這一節
awk '/^\| chore \|/{t=1; next} t && /^\|/{next} t && NF{print; exit}' "$SK" > "$FX/belowkind"
has 'spec-only 卡' "$FX/belowkind"
has 'whatever its kind' "$FX/belowkind"
# Scenario：spec-only 規則不再只掛在 chore 列（反例）
grep -E '^\| chore \|' "$SK" > "$FX/chore"
! grep -qF '逐子句附 file:line' "$FX/chore" || fail "chore 列不能再單獨寫逐子句附 file:line"
! grep -qF 'mr: none' "$FX/chore" || fail "chore 列不能再單獨講 mr: none 卡"
# Scenario：安全發現排在範圍外規則開頭（skeleton row 6 的第一句）
grep -F "A problem outside this card's scope" "$SK" > "$FX/row6"
R6_FIRST="$(sed -E 's/^\| 6 \| //; s/\. .*//' "$FX/row6")"
grep -qF '閘門繞過' <<< "$R6_FIRST" || fail "第 6 列第一句要提閘門繞過: $R6_FIRST"
# design D17（review R2.2）：資料遺失也照 incident 開，跟 review Step 4 一致
grep -qF 'data-loss' <<< "$R6_FIRST" || fail "第 6 列第一句要提資料遺失: $R6_FIRST"

# --- apply-spec-delta-rules 1.1：寫 delta 需求前比對主規格，改名用 RENAMED 加 MODIFIED（specs/apply-spec-delta）---
grep -E '^\| 1 \|' "$SK" > "$FX/apply1"
has 'first grep the main spec of the same capability (`openspec/specs/<capability>/spec.md`)' "$FX/apply1"
has 'becomes a MODIFIED under the old name, not a new ADDED' "$FX/apply1"
has 'rename it with RENAMED and write the MODIFIED under the new name' "$FX/apply1"
# 反例：改名後不再 ADDED 同名，也不教 REMOVED 加 ADDED
has 'the same delta never ADDs a requirement with that new name' "$FX/apply1"
has 'a rename is never written as REMOVED plus ADDED' "$FX/apply1"
has 'writes the same MODIFIED in the sub-shell and the main shell' "$FX/apply1"

# --- apply-spec-delta-rules 1.2：MODIFIED 的舊 scenario 標題照原字保留，標記另加新 scenario ---
has 'A MODIFIED keeps every scenario title of the main spec'"'"'s requirement word for word' "$FX/apply1"
has 'never appends a mark to an old title' "$FX/apply1"
# R1.3：opsx check 以需求為單位要正例與反例（check.sh flushreq），補標記照需求補，不照標題補
has 'at least one （正例） and one （反例） scenario' "$FX/apply1"
has 'add one new scenario for each missing mark' "$FX/apply1"
! grep -qF 'when an old title lacks' "$FX/apply1" || fail "第 1 列不能再以單一舊標題為單位補標記"

# --- apply-spec-delta-rules 2.2：mr: none 的子 change 直接寫主 checkout（specs/subchange-apply）---
awk '/^`mr: none`/{print "MRNONE"} /^1\. /{print "STEP1"; exit}' "$SUBS" > "$FX/mrnone-order"
[ "$(head -1 "$FX/mrnone-order")" = MRNONE ] || fail "子 change 一節步驟 1 之前要有以 \`mr: none\` 開頭的分支"
grep -E '^`mr: none`' "$SUBS" > "$FX/mrnone"
has 'opens no worktree, makes no commit and runs no `opsx stack`' "$FX/mrnone"
has 'straight in the 主 checkout' "$FX/mrnone"
# 反例：capability 重疊的不並行
has 'whose capabilities overlap are done one after another in this pane' "$FX/mrnone"
has 'no `isolation`' "$FX/mrnone"
# R1.1：只排除 worktree、commit、stack，其餘步驟照用
! grep -qF 'steps 2 to 8 below do not apply' "$FX/mrnone" || fail "mr: none 分支不能整段排除步驟 2 到 8"
has 'only once every sub-change in its workplan `depends-on` is checked' "$FX/mrnone"
has 'Steps 4, 5 and 8 apply as written' "$FX/mrnone"
has 'run no git command that writes' "$FX/mrnone"
has 'checks off the sub-change'"'"'s `<子>` item in the main shell'"'"'s tasks.md' "$FX/mrnone"
# 反例：副本一致不夠勾；R1.2：只看指向這個子殼的行
has 'prints a line pointing at that sub-shell' "$FX/mrnone"
! grep -qF 'both print nothing' "$FX/mrnone" || fail "勾子殼 task 不能要求整卡驗證器完全沒輸出"
has 'against the main spec' "$FX/mrnone"
has 'is only a copy check' "$FX/mrnone"

# --- apply-spec-delta-rules R2：使用者裁示 D12–D14 ---
grep -E '^   - Spec deltas:' "$SUBS" > "$FX/step3delta"
[ -s "$FX/step3delta" ] || fail "子 change 一節步驟 3 沒有 Spec deltas 那一條"
# D12：session 不收 DONE 時，subagent 照貼的三種行除外
has 'a 依據 line, a gate line, or a line about a dropped scenario whose reason design.md already states does not count' "$FX/step3delta"
# D13：誰接手修，修完再跑兩個檢查
has 'a new subagent on that sub-change'"'"'s branch fixes those lines' "$FX/step3delta"
has 'runs `opsx scenario-check <主>` and `opsx check <主>` again' "$FX/step3delta"
has 'the session fixes those lines itself' "$FX/mrnone"
has 'runs `opsx scenario-check <主>` and `opsx check <主>` again' "$FX/mrnone"
# D14：mr: none 的 subagent 不勾子殼 tasks.md
has 'does not check off the sub-shell'"'"'s tasks.md' "$FX/mrnone"

# --- apply-spec-delta-rules 3.1：沙盒擋下的刪除，gate 建議 mv 到 moved-out（specs/apply-gates）---
# 第 5 列別處已有 needs: run、by: coordinator，所以把刪除那一句單獨抽出來再斷言
grep -E '^\| 5 \|' "$SK" | grep -oE 'For a delete the sandbox or dontAsk blocks.*the full moved-out path exists' > "$FX/apply5del"
[ -s "$FX/apply5del" ] || fail "第 5 列沒有刪除被擋改 mv 的那一句"
has '~/.local/state/opsx/moved-out/<卡名>-<YYYYMMDD>/<repo 相對的父目錄>/' "$FX/apply5del"
has 'may be deleted once the card is archived (卡歸檔後可刪)' "$FX/apply5del"
has 'do not run the mv yourself' "$FX/apply5del"
# R1.4：刪檔要使用者授權（gate delete-gate-runner，協調者判斷 A）
has '`type: approval` gate with `action: delete` and `needs: run`' "$FX/apply5del"
has 'never with `by: coordinator`' "$FX/apply5del"
! grep -qF 'and `by: coordinator`' "$FX/apply5del" || fail "刪除改 mv 的 gate 不能交協調者代跑"
# R1.5：絕對路徑、保留 repo 相對父目錄，同名不互蓋
has 'the worktree'"'"'s absolute path' "$FX/apply5del"
has 'do not overwrite each other' "$FX/apply5del"
# 反例：只確認一邊不勾
has 'the original path is gone and the full moved-out path exists' "$FX/apply5del"
echo ok
