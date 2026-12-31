#!/usr/bin/env bash
# skills/review/SKILL.md 的結構：修一輪的範圍、未實作 task、D 對照、hook 引用。
# 只證明規則寫在對的段落且沒被反向改寫；agent 守不守由 eval 驗。對應 openspec/changes/review-fix-scope/specs/opsx-review-fix。
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
SK="$OPSX_ROOT/skills/review/SKILL.md"
assert_file "$SK"

assert_fixed() { grep -qF -- "$1" "$2" || fail "'$1' not in $(basename "$2")"; }
assert_not_fixed() { ! grep -qF -- "$1" "$2" || fail "'$1' should not be in $(basename "$2")"; }
line_of() { grep -nF -- "$1" "$2" | head -1 | cut -d: -f1; }

section() { awk -v h="## $1" 'index($0,h)==1{on=1;print;next} /^## (Step|Guardrails)/{on=0} on' "$SK"; }
STEP2="$FX/step2"; STEP3="$FX/step3"; STEP4="$FX/step4"; STEP5="$FX/step5"; GUARD="$FX/guard"
section "Step 2" > "$STEP2"; section "Step 3" > "$STEP3"; section "Step 4" > "$STEP4"; section "Step 5" > "$STEP5"; section "Guardrails" > "$GUARD"
for f in "$STEP2" "$STEP3" "$STEP4" "$STEP5" "$GUARD"; do [ -s "$f" ] || fail "section missing: $f"; done

# --- 1.1 Agent A 被要求回傳 D_TABLE（含照做的），每個 finding 註明 D-id ---
assert_fixed 'Also return `D_TABLE`' "$STEP2"
assert_fixed 'followed as well as violated' "$STEP2"
assert_fixed 'status: <followed|violated|superseded>' "$STEP2"
# grill-honor-inbox-rulings R2.2：帶 `已被 D<n> 取代` 的 D 不檢查
assert_fixed 'A D with an `已被 D<n> 取代` line is not checked: its D_TABLE row says superseded and points at the D that replaced it.' "$STEP2"
assert_fixed '(followed → 照做, violated → 偏離, superseded → 已取代)' "$STEP3"
# D17：跳過前確認取代它的 D 存在
assert_fixed 'Before it skips one, it checks that the D named in that line exists in design.md and is not the same D; when it does not, that is a MUST_FIX finding against the skipped D.' "$STEP2"
assert_fixed 'd_id: <related D-id, or none>' "$STEP2"
assert_fixed 'Agents B and C write `d_id: none`' "$STEP3"
assert_fixed 'keep every row, followed ones included' "$STEP3"

# --- pr-confirm-routing-and-map-reuse D6：Agent C 盤點信任邊界上的輸入，沒人處理的列成 finding ---
AGC="$FX/agentc"; grep -F '**Agent C, adversarial**' "$STEP2" > "$AGC"; [ -s "$AGC" ] || fail "Step 2 沒有 Agent C brief"
assert_fixed 'When the change crosses a trust boundary, list every input the lower-trust side can write, and for each one the card or gate that handles it' "$AGC"
assert_fixed 'an input that no card or gate handles is a finding' "$AGC"
# R1.5：Agent C 的 brief 附卡的 gates.md 絕對路徑
assert_fixed 'Agent C also gets the absolute path of the card'"'"'s `gates.md` in the main checkout' "$SK"

# --- 1.2 report 的 D 對照表；四個桶都有 D-id 欄位；有修前清單 ---
assert_grep '^## D 對照' "$STEP5"
assert_fixed '照做 / 偏離' "$STEP5"
assert_fixed '修前清單' "$STEP5"
n=$(grep -cF 'D-id <Dn|none>' "$STEP5"); [ "$n" -ge 4 ] || fail "D-id slot in all four buckets: found $n of 4"

# --- 2.1 範圍：因果判準，退回看 diff 行；task 已勾但沒實作屬範圍內 ---
assert_fixed 'cannot happen on main' "$STEP3"
assert_fixed 'a caller this change broke' "$STEP3"
assert_fixed 'git diff -U0 <range>' "$STEP3"
assert_fixed 'happens on main too' "$STEP3"
assert_not_fixed 'always Consider, never Act on' "$STEP3"
assert_fixed 'BUG = task checked and the diff has no code for it' "$STEP2"
assert_fixed 'Review never implements a task' "$GUARD"

# --- review-examples-rows：Agent A 逐列對照 Examples 表，缺列是 MUST_FIX ---
assert_fixed 'Scenario with an Examples table' "$STEP2"
assert_fixed 'every row needs a matching case in the `測試：` file' "$STEP2"
assert_fixed 'a missing row is MUST_FIX' "$STEP2"
assert_fixed 'the finding names the missing row' "$STEP2"

# --- logic-map-rebuild-converge D3、D5：Agent C 不論有沒有跨信任邊界都查決定在使用者電腦上跑什麼的值；Agent B 的安全類不動 ---
# 跨信任邊界那句（main #420）由上面 pr-confirm-routing-and-map-reuse 段的 $AGC 斷言釘住
grep -F '**Agent B, code quality**' "$STEP2" > "$FX/agent-b"; [ -s "$FX/agent-b" ] || fail "Step 2 找不到 Agent B 段"
assert_fixed 'Whether or not the change crosses a trust boundary, check every value that decides what runs on the user'"'"'s machine, such as a command, a file list, a path, a setting or an environment variable, in a gate'"'"'s recommendation or in what the code builds from it.' "$AGC"
assert_fixed 'For each, find where it is validated, with file:line.' "$AGC"
assert_fixed 'When nothing validates it, write what runs when it is `.`, a directory, `..` or a string with shell characters such as `;` or `$(…)`.' "$AGC"
# 依附在跨信任邊界句後面時，agent 寫的 gate 建議被判為沒跨邊界就不查（review R1.3）
assert_not_fixed 'Among those inputs' "$AGC"
assert_fixed '安全 (trust boundary crossed without validation)' "$FX/agent-b"
assert_not_fixed 'machine' "$FX/agent-b"
assert_not_fixed 'runs on the user' "$(dirname "$SK")/../interrogate/references/reviewer-prompt.md"

# --- review-scope-fallback（specs/skill-text-fixes）：刪 fallback 前先查規格與測試；範圍內含 diff 加了規格或讓它更常發生的情境 ---
grep -F -- '- **Act on**' "$STEP3" > "$FX/acton"; [ -s "$FX/acton" ] || fail "Step 3 找不到 Act on 段"
grep -F '範圍內 = the failure scenario' "$STEP3" > "$FX/scope"; [ -s "$FX/scope" ] || fail "Step 3 找不到範圍內／範圍外定義段"
assert_fixed 'Before acting on a finding that removes a fallback, a default value or an error tolerance, 先 grep 規格與測試 for the situation it handles' "$FX/acton"
assert_fixed 'when the spec states that situation, the finding is Dismissed 並引那一行' "$FX/acton"
assert_not_fixed '先 grep 規格與測試' "$FX/scope"
assert_fixed 'A scenario that happens on main too is still 範圍內 when the diff 加了規格列或測試 for it, or when this change makes it 更常發生.' "$FX/scope"
assert_fixed '範圍外 = the scenario happens on main too, and the diff neither adds a spec line or test for it nor makes it happen more often.' "$FX/scope"
assert_not_fixed '範圍外 = the scenario happens on main too. ' "$FX/scope"

# --- 2.2 step 4：範圍內寫成 task 回 apply，範圍外開卡，驗不了的降 Consider ---
assert_fixed '## R<N>. review 退回' "$STEP4"
assert_fixed '待修（範圍內）' "$STEP4"
assert_fixed '/opsx-workflow:apply <slug>' "$STEP4"
assert_fixed 'opsx new' "$STEP4"
assert_fixed '優先度 P2' "$STEP4"
assert_fixed 'review changes no code' "$STEP4"
assert_not_fixed 'at most 一個 回歸測試 in total' "$STEP4"
assert_fixed '確認: <sha>' "$STEP4"
assert_fixed '待修（範圍內）' "$STEP5"
assert_fixed '確認: <sha>' "$STEP5"

# --- 範圍外開卡帶 --type 與 path:line，slug 可能是既有的卡（specs/card-auto-merge「review 的範圍外開卡」）---
grep -F -- '- **範圍外.**' "$STEP4" > "$FX/oos"; [ -s "$FX/oos" ] || fail "Step 4 找不到範圍外段"
for k in 'opsx new' '--type' '--standalone' 'path:line'; do assert_fixed "$k" "$FX/oos"; done
assert_not_fixed 'openspec new change' "$FX/oos"; assert_not_fixed '--area' "$FX/oos"; assert_not_fixed 'areas.txt' "$FX/oos"
# me-20261111-1326：開卡步驟不教 agent 帶 --source
assert_fixed '不要帶 `--source`' "$FX/oos"
assert_fixed '--evidence' "$FX/oos"

# --- 2.3 hook 擋下：引用的共用文件要解析得到，不在本文重寫 ---
assert_fixed '../../references/harness-claude-code.md' "$STEP4"
[ -f "$(dirname "$SK")/../../references/harness-claude-code.md" ] || fail "harness-claude-code.md does not resolve from skills/review/"
assert_fixed 'do not reword the command' "$STEP4"

# --- node-steps-gates：opsx check 的 Must-fix 候選由 review 讀並判斷 ---
assert_fixed 'Must-fix 候選' "$STEP3"
assert_fixed 'sends it back to explore' "$STEP3"
assert_fixed 'A `Must-fix 候選` line is not an incomplete shell: leave it for Step 3.' "$SK"
assert_fixed 'A line starting `explore.md 步驟` goes back to `/opsx-workflow:explore <slug>`, not to `/opsx-workflow:apply`.' "$SK"

# --- gherkin-check / check-wiring：前置對每張卡跑 opsx check，spec 的行退回 apply（specs/spec-gherkin-check）---
STEP0="$FX/step0"; section "Step 0" > "$STEP0"; [ -s "$STEP0" ] || fail "section missing: Step 0"
assert_fixed 'Every card: also run `opsx check <slug>`.' "$STEP0"
assert_not_fixed 'A main change with `subs/`: also run `opsx check' "$STEP0"
assert_fixed 'A line pointing at a `spec.md` is a spec that breaks the Gherkin rules: stop the same way, list those lines, and send it back to `/opsx-workflow:apply <slug>`.' "$STEP0"

# --- 判斷有沒有 CI 留在 No CI 段（babysit、lead 照這段判斷），但 review 開審前不跑全套（specs/review-full-suite-gate「review 開審前不跑全套」）---
grep -F 'No CI:' "$STEP0" > "$FX/noci"; [ -s "$FX/noci" ] || fail "Step 0 找不到 No CI 段"
# 有沒有 CI 照主要 remote 判斷：Examples 表每一列對到一句條件
for k in 'the primary remote (`gitlab` when the repo has that remote, otherwise `origin`)' \
  'the forge is the host in `git remote get-url <primary>`: a host with `gitlab` in its name is GitLab, `github.com` is GitHub.' \
  'or a primary on any other host, is no CI.' \
  '(a README or `.gitkeep` alone is no CI)' \
  'Any other CI file (a Jenkinsfile, `.circleci/`) does not count'; do
  assert_fixed "$k" "$FX/noci"
done
for k in 'an empty workflows directory is no CI' 'has no CI when the repo has a `.gitlab-ci.yml`' \
  'With no CI present, the full run is not required' 'Skip this if status.json is green' \
  'With CI present, the full run is not required' 'static guard'; do
  assert_not_fixed "$k" "$FX/noci"
done
# 沒 CI 開審前不跑測試；全套交給 MR 開了之後的 babysit，結果擋合併、不擋 review
for k in 'Without CI, review runs no test before it starts and does not run the whole suite.' \
  'The whole suite runs once after the user approves the MR, in step 6b of `../babysit/SKILL.md`, and its result is a merge condition, not a review condition.'; do
  assert_fixed "$k" "$FX/noci"
done
# 舊的「review 前跑全套、有紅退回」不能回來
for k in 'Without CI, nothing else runs the whole suite before merge' '背景跑 the whole suite' \
  'Any red file means do not review' 'Review starts only after the whole suite finishes with no red file' \
  '找不到測試指令，沒跑全套'; do
  assert_not_fixed "$k" "$FX/noci"
done
assert_not_fixed 'When you have to run the whole suite yourself' "$STEP0"
[ "$(line_of 'No CI:' "$SK")" -gt "$(line_of 'A review of untested code is a review of a guess.' "$SK")" ] || fail "No CI 段要接在 status.json 段之後"
[ "$(line_of 'No CI:' "$SK")" -lt "$(line_of 'Every card: also run `opsx check <slug>`.' "$SK")" ] || fail "No CI 段要在 opsx check 段之前"

# --- review-step0-static-guards：有 CI 時不跑全套、只跑找得到的守門（specs/review-full-suite-gate）---
grep -F 'With CI:' "$STEP0" > "$FX/ci"; [ -s "$FX/ci" ] || fail "Step 0 找不到 With CI 段"
[ "$(line_of 'With CI:' "$SK")" -gt "$(line_of 'No CI:' "$SK")" ] || fail "With CI 段要接在 No CI 段之後"
[ "$(line_of 'With CI:' "$SK")" -lt "$(line_of 'Every card: also run `opsx check <slug>`.' "$SK")" ] || fail "With CI 段要在 opsx check 段之前"
# 1.1 不跑全套；找法指向 apply 的 Test agent 段，不另寫一份；全綠開審
for k in 'do not run the whole suite here' \
  'the rules for finding static guards in the Test agent section of `../apply/SKILL.md`' \
  'run only the static guards whose scan covers a file this change touched' \
  'untracked new files included' \
  'when the local `<primary remote>/main` ref does not exist, `git fetch <primary remote> main` first' \
  'All guards green: start review.'; do
  assert_fixed "$k" "$FX/ci"
done
for k in 'run the whole suite as well' 'references/static-guards.md' 'the full run is not required'; do
  assert_not_fixed "$k" "$FX/ci"
done
AP="$(dirname "$SK")/../apply/SKILL.md"
[ -f "$AP" ] || fail "../apply/SKILL.md does not resolve from skills/review/"
grep -qF '## Test agent' "$AP" || fail "apply SKILL 沒有 Test agent 段"
# 1.2／R1.1 紅的照 apply 的 base 比對（D6–D10），不自寫一套；這張卡造成的退回 apply、只列這幾支；base 也有的不擋、記 report 並開卡
BASE='When a static guard is red, compare it with the base'
grep -qF -- "$BASE" "$AP" || fail "apply SKILL 沒有 base 比對段：$BASE"
for k in "A red guard is compared with the base exactly as the Test agent section of \`../apply/SKILL.md\` says from \`$BASE\`: the merge-base, failure by failure, and every case that section counts as this change's failure; review runs no fix cycle." \
  'A guard with a failure the base does not have is this change'"'"'s failure: do not review, list only those guards, each with its first error line, and send it back to `/opsx-workflow:apply <slug>`.' \
  'A guard whose every failure is also on the base does not block review: keep it for `## 測試` in Step 5 as already red on main, and open a card to fix main with `opsx new`' \
  'one guard that is this change'"'"'s failure still blocks review. The ones red on main too are still carded and named in the reply that sends the card back, but not written to report.md: review writes report.md only when it starts.'; do
  assert_fixed "$k" "$FX/ci"
done
for k in 'git worktree add' 'git worktree remove' 'harness-claude-code.md' 'run the same guard on `<primary remote>/main`' 'green on main' 'red against green' 'still written down and carded'; do
  assert_not_fixed "$k" "$FX/ci"
done
# 1.3 找不到守門照常開審並留紀錄行；這行在 Step 0 只出現一次（找得到守門時不寫）
assert_fixed 'When none is found, start review and keep the line `找不到靜態守門，沒跑` for `## 測試` in Step 5.' "$FX/ci"
[ "$(grep -o '找不到靜態守門，沒跑' "$STEP0" | wc -l | tr -d ' ')" = 1 ] || fail "找不到靜態守門，沒跑 在 Step 0 要只出現一次"
# 1.4／R1.2 環境跑不起來：整句釘住；先於紅守門的處理
ENV='A guard that cannot run for an environment reason (command not found, a dependency not installed) is neither red nor green: do not review, do not reinstall anything, and do not send it back to `/opsx-workflow:apply <slug>`; quote the first line of its stderr and write a `type: decision` gate with `needs: run` whose evidence holds that line and the results of the other guards, then stop.'
FIRST='This comes first: it holds even when another guard is red only here.'
assert_fixed "$ENV" "$FX/ci"; assert_fixed "$FIRST" "$FX/ci"
# R3.1／R3.2 環境原因只指 repo 外；gate 回答後重跑整個 Step 0（design D11、D13）
assert_fixed 'A file or module that cannot be found is red only when it is one of the touched files, such as `Cannot find module` for a file this change deleted; any other command, file, package or module that cannot be found, the repo'"'"'s own package included, is an environment reason.' "$FX/ci"
assert_not_fixed 'points outside the repo' "$FX/ci"
# R8.1 守門照 apply 背景跑，不被 Bash 逾時砍掉而誤算成本卡的失敗（design D19）
assert_fixed 'Run the guards in the background as that section says and read the output file, so the Bash tool'"'"'s timeout never cuts a guard short.' "$FX/ci"
# R7.1 改名前的舊路徑也算被改檔，否則守門 import 舊路徑會被誤判成環境原因（design D15）
assert_fixed '`git diff --name-only --no-renames <primary remote>/main...HEAD`, so a renamed file'"'"'s old path counts as touched,' "$FX/ci"
# R6.1 借用 apply 的 base 比對到哪為止；main 也紅的守門先找已開的卡再 opsx new（design D16）
assert_fixed 'The borrowing ends at `count that guard as green`: the fix cycles and ratchet baselines after it are apply'"'"'s alone.' "$FX/ci"
assert_fixed 'Before opening a card for a guard red on main, look for a card whose `openspec/changes/*/inbox.md` already names that guard'"'"'s file (apply'"'"'s Test agent may have opened one); when one does, reuse it and run no `opsx new`.' "$FX/ci"
assert_fixed 'When that gate is answered, run the whole of Step 0 again, not only the guards that could not run.' "$FX/ci"
awk -v a="$FIRST" -v b='A red guard is compared with the base' '{ i=index($0,a); j=index($0,b); exit !(i>0 && j>0 && i<j) }' "$FX/ci" || fail "環境跑不起來的優先句要寫在紅守門比對之前"

# 依據行不擋 review，列進 report.md 的 ## 依據提示；照建議代答的題由協調者重新判斷（coordinate-no-auto-answer design D9、D11）
assert_fixed 'A 依據 line (`缺依據`, `依據沒點名原則檔或規格`, `照建議代答，沒有判斷`, `找不到「- D<數字>」或「### D<數字>」寫法的決定`) does not stop review: copy it under `## 依據提示` in report.md.' "$SK"
assert_fixed 'A `照建議代答，沒有判斷` gate is cleared only by the coordinator judging it again (`../lead/SKILL.md` duty 2)' "$SK"
assert_fixed '## 依據提示' "$STEP5"

# --- 整支 PR 只 review 一次、之後只確認（map-once-at-mr specs/review-once）---
for k in 'A card is reviewed once.' '| has the title, and every `R` task is checked | the confirm pass in Step 4. Spawn no reviewer |' \
  '| has the title, and an item under `### 待修（範圍內）` has an unchecked `R` task | nothing to confirm yet: continue to `/opsx-workflow:apply <slug>` |'; do
  assert_fixed "$k" "$STEP0"
done
grep -F -A6 -- '- **Confirm pass**' "$STEP4" > "$FX/confirm"; [ -s "$FX/confirm" ] || fail "Step 4 找不到 Confirm pass 段"
# 沒修好：第 1 次回 apply、第 2 次開 gate；這次修改弄壞的算同一項
for k in 'the first time, uncheck the item'"'"'s task in tasks.md' 'append ` · 第 1 次確認沒過` to the item'"'"'s line' \
  'An item that already carries that mark gets a `type: decision` gate instead' 'What the fix broke counts as the same item.' \
  '`### 確認時看到的其他 bug`' 'Add no task and do not hold the MR for it.' \
  'write one line `確認: <sha>` (the current HEAD) in report.md' 'Write it also when the review sent nothing back but HEAD has moved since' \
  'While an item is still open, write no such line.'; do
  assert_fixed "$k" "$FX/confirm"
done
# review-confirm-openspec-only：確認 pass 逐項決定讀法。只看 Confirm pass 那一行，句子搬進子項就紅
grep -F -- '- **Confirm pass**' "$STEP4" | head -1 > "$FX/confirm1"
assert_in_order() {
  awk -v a="$1" -v b="$2" '{i=index($0,a); j=index($0,b)} END{exit !(i>0 && j>i)}' "$3" \
    || fail "'$1' 要出現在 '$2' 前面，同一行：$(basename "$3")"
}
CP_OS='An item whose cited file is under `openspec/`, which is not in git, has no diff on any card, `mr: none` or not'
CP_TOP='re-read the current full text of that file from the main checkout, the repo top that holds `openspec/`'
CP_REL='resolving a path relative to the card directory under `openspec/changes/<slug>/`'
CP_DIFF='Every other item: re-read only the diff since the report'"'"'s commit or its last `確認:` line.'
CP_NONE='On a card whose PR in `openspec/workplan.yaml` has `mr: none`, also re-read the full text of the `openspec/` files tasks.md names.'
# 一般卡的待修項目點名 openspec 檔（正例）、mr: none 卡有 commit（正例）：openspec 項目讀全文，不看卡有沒有 mr: none
assert_in_order "$CP_OS" "$CP_TOP" "$FX/confirm1"
assert_in_order "$CP_TOP" "$CP_REL" "$FX/confirm1"
# 修在 git 追蹤的檔的項目只讀 diff（反例）
assert_in_order "$CP_REL" "$CP_DIFF" "$FX/confirm1"
# 沒有 MR 的卡確認時讀點名檔的全文（正例）
assert_in_order "$CP_DIFF" "$CP_NONE" "$FX/confirm1"
assert_fixed '  - Fixed: move it to Act on with the fixing commit, or `commit 無（openspec/ 不進 git）` for an item fixed under `openspec/`.' "$FX/confirm"
# 以有沒有 commit 分卡、把兩組檔說成同一組、每張卡都讀全文，都是被取代的寫法
for k in 'A card with commits reads that diff only' 'the same files the Step 1 `mr: none` rule hands the reviewers' 'every card re-reads the full text'; do
  assert_not_fixed "$k" "$STEP4"
done
# R7.1（D24）：說明列的不算進雜湊的檔要跟 st_content_hash 一樣，workplan.yaml 照算
assert_fixed 'and this card'"'"'s report.md, status.json, decisions.tsv and gates.md are left out, since review writes them' "$SK"
assert_not_fixed 'gates.md and `openspec/workplan.yaml` are left out' "$SK"
# R9.1（D26）：說明的路徑規則要跟 st_content_hash 一樣，中文字結束路徑、反引號裡整條算
assert_fixed 'A path inside backticks counts whole' "$SK"
assert_not_fixed 'so a file name in Chinese counts whole' "$SK"
# 驗收 openspec/changes/content-hash-card-relative/specs/stop-gate/spec.md：說明的涵蓋範圍跟 st_content_hash 同一套，
# 卡內相對路徑照卡目錄解析、本卡 specs/ 每個檔都算、proposal.md 與 design.md 不算、有 delta 就要寫確認行
assert_fixed 'every path tasks.md writes relative to the card directory (`specs/…`), resolved to `openspec/changes/<slug>/specs/…`' "$SK"
assert_fixed 'so the `specs/…` inside `openspec/specs/…` is not counted again' "$SK"
assert_fixed 'every file under this card'"'"'s `specs/` directory, named in tasks.md or not, sorted with `LC_ALL=C` after the named ones' "$SK"
assert_fixed 'This card'"'"'s proposal.md and design.md are not counted, even when tasks.md names them' "$SK"
assert_fixed 'a file whose name starts with `.` (a `.DS_Store` Finder leaves, an editor'"'"'s swap file) is not counted' "$SK"
assert_fixed 'A card with any file under its `specs/` therefore always needs the `確認: content:` line, even when tasks.md names no file.' "$SK"
assert_fixed 'when report.md has no `確認: content:` line while the hash covers a file' "$SK"
for k in 'The hash covers every `openspec/…` file path that appears in tasks.md' 'That is the same set of files this review read as the diff.' 'while tasks.md names a file;'; do
  assert_not_fixed "$k" "$SK"
done
assert_fixed '### 確認時看到的其他 bug' "$STEP5"
assert_fixed '# Review · <slug> · 第 1 輪 · <date> · <commit>' "$STEP5"
# review 不產邏輯表，brief 也不帶；舊的多輪寫法不能回來
for k in 'Step 1b' 'logic-map-undecided' 'logic-map bug item' 'Spawn one fresh subagent' 'In round 2' 'Two rounds at most'; do assert_not_fixed "$k" "$SK"; done
assert_fixed 'The review writes no `## 邏輯表` section' "$STEP5"
assert_fixed 'The lead writes the paths `opsx spec-paths <slug> --repo <main checkout>` prints into the brief' "$STEP2"
# 卡有 spec: 時，非使用者的 Dn 跟規格相反、程式照規格做，Agent A 不算違反
assert_fixed 'When the card has `spec:`, code that follows a spec entry does not violate a Dn that says otherwise unless that Dn is a user'"'"'s Dn, as `../logic-map/SKILL.md` defines it; only a user'"'"'s Dn overrides the spec.' "$STEP2"

# --- Consider 的行尾標記（me-20261117-1421 D10）：使用者自己加「· 接受」，重寫時保留，不為 Consider 開 gate ---
assert_fixed 'keeps the `· 接受` or `· 開卡 <slug>` mark at the end of every Consider item that is still listed' "$STEP5"
assert_fixed 'The user accepts a Consider item by adding `· 接受` at the end of its line' "$STEP5"
assert_fixed 'Consider never opens a gate' "$STEP5"
# 開卡標記寫在行尾，後面不接字：mergeready 只認行尾標記
assert_fixed 'Append ` · 開卡 <slug>` at the end of the finding'"'"'s line in Consider; nothing follows it.' "$STEP4"
assert_not_fixed 'Write `開卡 <slug>` on the finding'"'"'s line in Consider.' "$STEP4"


# --- board-driven-automation/subs/review-diff-base specs/opsx-review-fix ---
CONT="$OPSX_ROOT/references/continue.md"
STEP1="$FX/step1"; section "Step 1:" > "$STEP1"; [ -s "$STEP1" ] || fail "section missing: Step 1"
# Scenario：本地 main 舊了；寫死 main 的舊指令
assert_fixed 'git fetch <remote> main' "$STEP1"
# deps-met-by-open-mr：reviewer 的 diff、檔案、commit 清單與範圍內判定用 opsx map-range 的範圍，跟邏輯表同一個；不再寫死 main...HEAD
# review-base-side-range：範圍起點只由 `opsx map-range <slug> --base` 決定，diff、檔案清單、commit 清單與 base 側都用同一個 <base>
assert_fixed 'opsx map-range <slug> --base --repo <main checkout>' "$STEP1"
assert_not_fixed 'opsx map-range <slug> --repo <main checkout>' "$STEP1"
for k in 'git diff --output=<scratch>/review-<slug>-diff.txt <base>..HEAD' 'git diff --name-only --output=<scratch>/review-<slug>-files.txt <base>..HEAD' 'git log --oneline --output=<scratch>/review-<slug>-commits.txt <base>..HEAD'; do assert_fixed "$k" "$STEP1"; done
assert_fixed '`<range>` below and in Step 3 is `<base>..HEAD`' "$STEP1"
assert_not_fixed 'the range `opsx map-range` prints without `--base`' "$STEP1"
assert_fixed '產表失敗' "$STEP1"
# map-range-weekly-branch：範圍的基準是卡的目標分支，失敗時也不自己退回只跟目標分支比的範圍
assert_fixed 'opsx target-branch <slug>' "$STEP1"
assert_fixed 'do not fall back to a range against the target branch alone' "$STEP1"
assert_not_fixed 'a range against main alone' "$STEP1"
# R1.1：目標分支由 map-range 自己 fetch
assert_fixed '`opsx map-range` fetches the target branch itself' "$STEP1"
for f in "$STEP1" "$STEP3"; do grep -qF 'main...HEAD' "$f" && fail "reviewer diff 與範圍判定段不能寫死 main...HEAD：$(grep -F 'main...HEAD' "$f")"; done
assert_fixed 'git diff --name-only <remote>/main...HEAD' "$CONT"
for f in "$SK" "$CONT"; do
  for k in 'git diff main...HEAD' 'git diff --name-only main...HEAD' 'git log --oneline main...HEAD' 'git diff -U0 main...HEAD'; do assert_not_fixed "$k" "$f"; done
done
# Scenario：改到既有檔；reviewer 自己跑 git show
assert_fixed 'Before spawning, the lead writes the base side of every changed file with `git diff -U999999 --output=<scratch>/base-<n>.diff <base> -- <path>`, with the `<base>` Step 1 printed' "$STEP2"
assert_fixed 'and puts those paths in every brief; a file the base does not have is listed as new.' "$STEP2"
# review-base-side-range：base 側不從 main 讀，否則依賴改過的部分、main 在分支點之後的新改動都會被當成本卡改的
assert_not_fixed '<remote>/main -- <path>' "$STEP2"
assert_not_fixed 'git show <remote>/main:' "$STEP2"
assert_fixed 'A reviewer does not fetch the base side itself: the sandbox does not allow it.' "$STEP2"
# Scenario：只動 openspec/ 的卡；finding 落在別的檔
assert_fixed 'When the card'"'"'s PR in `openspec/workplan.yaml` has `mr: none`, the diff is the `openspec/` files tasks.md names: hand their full text to every reviewer in place of the three files above.' "$STEP1"
assert_fixed 'For a card whose PR has `mr: none`, 範圍內 = the finding falls in the `openspec/` files tasks.md names; a finding in any other file is 範圍外.' "$STEP3"
# Scenario：找不到靜態守門；沒有輪次標題的 report.md
assert_fixed 'Step 0 never creates or writes report.md.' "$STEP0"
assert_not_fixed 'under `## 測試` in report.md' "$STEP0"
assert_fixed '| missing, or its first line is not `# Review · <slug> · 第 <N> 輪` | the review: Steps 1 to 5. It rewrites such a report from the template and keeps its `## MR` section, its `## 邏輯表` line and its unfinished `### 待修（範圍內）` items, as Step 5 says |' "$STEP0"
# 從模板重寫時保留清單含 ## MR、## 邏輯表、### 待修（範圍內）（D87）
assert_fixed 'above all an existing `## MR` section and `## 邏輯表` line' "$STEP5"
assert_fixed 'it carries those two over, and every item under `### 待修（範圍內）` whose `R` task in tasks.md is still unchecked' "$STEP5"
# --- logic-map-own-diff-rebuild specs/review-once「review 重寫報告時保留實跑段」---
assert_grep '^## 實跑$' "$STEP5"
assert_fixed '- <sha 前 7 碼> · <涵蓋的檔，逗號分隔> · <結果>' "$STEP5"
assert_fixed 'Both the review and the confirm pass keep the `## 實跑` section as it is, the same way as `## MR` and `## 邏輯表`: a rewrite from the template carries it over line for line, and only the stale check of Step 4 and step 6 of `../pr/SKILL.md` change a line of it.' "$STEP5"
# Scenario：review 把 tasks.md 記的實跑搬進報告；已經在的行不重複加；第一次 review 與確認那一步都搬
assert_fixed 'Whenever review writes report.md, in this step and in the confirm pass, copy every `- 實跑：<sha> · <files> · <result>` sub-line in tasks.md that is not already under `## 實跑` into that section as `- <sha> · <files> · <result>`.' "$STEP5"
# R1.2：去重看 sha 加涵蓋檔，同一個 sha 涵蓋不同檔的兩次實跑都搬；過期標記裡的 sha 不算已經在
assert_fixed 'A sub-line is already there when a line under `## 實跑` starts with the same sha and the same covered files; the result and a trailing ` · 過期（…）` or ` · 不重跑` mark are not compared.' "$STEP5"
assert_fixed 'A sha that appears only inside a ` · 過期（…）` mark does not count, and two runs on the same sha with different covered files are two lines.' "$STEP5"
assert_not_fixed 'A sha already listed is never added a second time.' "$STEP5"

# --- logic-map-own-diff-rebuild specs/review-once「改到實跑涵蓋的檔就標過期」（Examples 每一列）、「已經過期的再被改到只換 sha」---
grep -F -- '- **Real runs gone stale**' "$STEP4" > "$FX/stale"; [ -s "$FX/stale" ] || fail "Step 4 找不到 Real runs gone stale 段"
# 先把 tasks.md 的實跑搬進報告再比對，R task 記的實跑也會被檢查
assert_fixed 'Before the stale check, copy every `實跑：` sub-line of tasks.md into `## 實跑` as Step 5 says, so a run recorded under an `R` task is checked too.' "$FX/stale"
# 第一次 review 與兩種確認都做；段落在兩種確認之後（R1.1：實跑之後、第一次 review 之前改的也標得到）
assert_fixed 'Run this check whenever review writes report.md: in the review itself and in both confirm passes above, the ordinary one and the base-merge one.' "$FX/stale"
[ "$(line_of '- **Base-merge confirm pass**' "$SK")" -lt "$(line_of '- **Real runs gone stale**' "$SK")" ] || fail "過期段要在兩種確認之後"
# R1.1：只算實跑 sha 之後的 commit，不看確認那一步讀到的 diff；排除 main 帶進來的
assert_fixed 'list the commits after the run that changed one of its covered files (the second field, comma-separated) with `git log --no-merges --format=%h <run sha>..HEAD ^<remote>/main -- <covered files>`.' "$FX/stale"
assert_fixed 'The commit the run was made on and every commit before it mark nothing, so a run made on the fix it verifies stays valid.' "$FX/stale"
assert_not_fixed 'When that diff changes a covered file of a line' "$FX/stale"
# 改了涵蓋檔 skills/grill/SKILL.md：行尾標過期，sha 是最新那個 commit
assert_fixed 'When that command lists a commit, append ` · 過期（<sha> 後未重跑）` to the end of the line, where `<sha>` is the first 7 characters of the newest commit it lists.' "$FX/stale"
# 改了 skills/review/SKILL.md（不是涵蓋檔）：不變
assert_fixed 'A line for which it lists nothing stays as it is.' "$FX/stale"
# 只改測試檔：不變
assert_fixed 'A test file is not rule text a real run covers, so a commit that changes only tests marks nothing.' "$FX/stale"
# 只是合進 main：不變；衝突解法改到涵蓋檔要標
assert_fixed 'What a merge brought in from main is not this card'"'"'s fix and marks nothing; a conflict resolution that changes a covered file does, so check each merge commit in `<run sha>..HEAD` with `git show --remerge-diff --format= <merge> -- <covered files>`, which prints nothing when the resolution left those files alone.' "$FX/stale"
# 實跑 sha 找不到時不猜：不動、在回覆說
assert_fixed 'When the command exits non-zero (the run'"'"'s sha is not in this history), leave the line as it is and name it in the reply.' "$FX/stale"
# 使用者回過「不用」的行不再動，之後再改到也不動
assert_fixed 'A line that ends with ` · 不重跑` stays as it is, even when a later commit changes its covered files again: the user already chose not to rerun it.' "$FX/stale"
# 已經過期的再被改到只換 sha，不疊第二個過期（
assert_fixed 'A line that already ends with ` · 過期（<old sha> 後未重跑）` gets only its sha replaced, so a line never has two `過期（`.' "$FX/stale"
# 不重派實跑
assert_fixed 'Never dispatch the real run again' "$FX/stale"

# Scenario：CI 偵測的邊界（Examples 每一列）
assert_fixed 'A GitLab primary has CI when the repo has a committed `.gitlab-ci.yml`, one `git ls-files` lists; a file only in the working tree is no CI;' "$FX/noci"
assert_fixed 'a GitHub primary has CI when `.github/workflows/` itself holds a `.yml` or `.yaml` file; one in a subdirectory of it does not count' "$FX/noci"
assert_fixed 'a primary remote that does not exist (neither `gitlab` nor `origin`, only `upstream`, say)' "$FX/noci"
# Scenario：小卡判斷（Examples 每一列，主殼 D32）
awk '/^## Light flow/{on=1;print;next} on && /^## /{on=0} on' "$CONT" > "$FX/light"
assert_fixed 'A card whose spec has a Requirement describing stored data or the behavior of a migration is not small, whatever its kind or size.' "$FX/light"
assert_fixed 'no Requirement about stored data or a migration' "$SK"

# --- board-driven-automation/subs/review-report-rules specs/opsx-review-fix、specs/pr-logic-map ---
# Scenario：讀過證據後駁回；引不出證據
assert_fixed '**Dismissed**: evidence does not hold; say why, citing a file:line you read in this session.' "$STEP3"
assert_fixed 'When you cannot cite one, hand the finding'"'"'s text to that reviewer for one more run; when it still gives none, the finding goes to Consider. Never dismiss from memory.' "$STEP3"
# Scenario：census 從 78 改成 79；守門數字被當例行修正
assert_fixed 'Such a change is not folded into Act on as a routine fix: list each one under `## 守門數字` in report.md.' "$STEP3"
assert_fixed '## 守門數字' "$STEP5"
assert_fixed '<file:line> <改前> → <改後> · <原因>' "$STEP5"
assert_fixed 'With no such change, report.md has no `## 守門數字` section.' "$STEP5"
# --- 沒查完要列出（me-20261120-1138-2 D3）---
assert_fixed 'Every reviewer ends its report with `UNCHECKED:`, the files and parts it did not finish reading or verifying, or `none`; an unchecked part is not clean.' "$STEP2"
assert_fixed 'UNCHECKED: <file or part not finished, one per line, or none>' "$STEP2"
assert_fixed "A reviewer's \`UNCHECKED:\` lines go into no bucket: copy them under \`### 沒查完\` in report.md, and never write those parts up as checked and clean." "$STEP3"
assert_fixed '### 沒查完' "$STEP5"
assert_fixed '- <file 或段落> · 來源 <A|B|C>（沒有就寫「無」）' "$STEP5"
[ "$(line_of 'UNCHECKED: <file' "$SK")" -lt "$(line_of 'SUMMARY: <one paragraph>' "$SK")" ] || fail "UNCHECKED 要在回報格式的 SUMMARY 之前"

# --- 重現守衛繞過：整條指令單引號包成一個參數；session 守衛擋下 probe 不是判決，發現維持沒證實（spec-card-archive-mechanisms D14、D15）---
assert_fixed "-- '<the command>'" "$STEP3"
assert_fixed "When this session's own guard blocks the \`opsx probe-hook\` call itself, the finding stays unverified, as for an exit 2" "$STEP3"
assert_fixed 'Write in the evidence which hook blocked it.' "$STEP3"
! grep -qF -- 'the block is the verdict' "$SK" || fail "session 守衛擋下 probe 不能再寫成判決"
assert_fixed '`allow：hook 沒有輸出`' "$STEP3"
# hook 非零退出照 Claude Code 規則：2 是 deny，其他非零指令照樣執行，是已證實的繞過（D31）
assert_fixed '`allow：hook 退出 <n>，指令照樣會執行`' "$STEP3"
assert_fixed 'Claude Code blocks a command only when the hook exits 2' "$STEP3"

# --- No CI 的探查指令要過得了 grant hook：授權閘門只擋寫入 CI 檔，唯讀探查直接點名 CI 路徑（untested-tests-cannot-pass D7）---
PROBE='Look with `git ls-files .gitlab-ci.yml .github/workflows` at the repo root.'
grep -qF -- "$PROBE" "$FX/noci" || fail "No CI 段要寫明探查指令"
! grep -qF -- 'even a read' "$FX/noci" || fail "No CI 段不該再寫 hook 連讀都擋的繞路說明"

# --- open-tasks-hidden-by-mr D8：Agent A 查 light flow 的假設有沒有違反使用者裁示，違反算 MUST_FIX（文字契約）---
grep -F '**Agent A, spec conformance**' "$SK" > "$FX/agent-a"
[ -s "$FX/agent-a" ] || fail "review 少 Agent A 段"
assert_fixed 'When proposal.md'"'"'s What Changes ends in 假設 sentences (the light flow of a chore or bug-fix card), check each 假設 against the user'"'"'s rulings' "$FX/agent-a"
assert_fixed 'A 假設 that contradicts a ruling is MUST_FIX, and the finding quotes the ruling.' "$FX/agent-a"
# D20：哪些列算裁示照 rulings.py，不只看 who 與 tag
assert_fixed 'the decisions.tsv rows the plugin'"'"'s `bin/lib/rulings.py` counts as user rulings' "$FX/agent-a"
assert_fixed 'not a row with 代跑結果, 依使用者裁示： or 使用者既定規則 in it, not a 併進： row, and not the answer to a gate with `needs: run` or `by: coordinator`' "$FX/agent-a"
grep -qF 'whose who is 你 and whose tag is 已決定' "$FX/agent-a" && fail "review Agent A 不能只看 who 與 tag"
assert_fixed 'The lead writes the main checkout paths of inbox.md and decisions.tsv into the brief.' "$FX/agent-a"

# --- guard-target-repo-gaps/subs/skill-review-apply-docs specs/skill-text-fixes ---
grep -F '**Agent A, spec conformance**' "$STEP2" > "$FX/agentA"; [ -s "$FX/agentA" ] || fail "Agent A 段不見了"
# Scenario：規格卡逐子句附出處
assert_fixed '逐子句附 file:line' "$FX/agentA"
assert_fixed '已知缺口 → 卡' "$FX/agentA"
assert_fixed 'can tell that row apart from the others' "$FX/agentA"
# Scenario：已知缺口不寫成規範句（反例：寫成 SHALL 或 MAY 的已知安全缺口是發現）
assert_fixed 'A known security gap written as SHALL or MAY is a MUST_FIX finding' "$FX/agentA"
grep -F 'has `mr: none`, 範圍內' "$STEP3" > "$FX/mrnone"; [ -s "$FX/mrnone" ] || fail "Step 3 的 mr: none 段不見了"
assert_fixed '逐子句附 file:line' "$FX/mrnone"
# Scenario：安全發現排在範圍外規則開頭；共用 brief 寫未重現
assert_fixed '未重現' "$STEP2"
assert_fixed 'Bash may be denied' "$STEP2"
grep -F -- '- **範圍外.**' "$STEP4" > "$FX/outscope"; [ -s "$FX/outscope" ] || fail "Step 4 範圍外 bullet 不見了"
OUT_FIRST="$(sed -E 's/^- \*\*範圍外\.\*\* //; s/\. .*//' "$FX/outscope")"
grep -qF '閘門繞過' <<< "$OUT_FIRST" || fail "範圍外第一句要提閘門繞過: $OUT_FIRST"
# 反例：安全規則不藏在括號裡
! grep -qE '\([^)]*閘門繞過[^)]*\)' <<< "$OUT_FIRST" || fail "閘門繞過不能寫在括號裡: $OUT_FIRST"
! grep -qF '(a security or data-loss incident' "$FX/outscope" || fail "範圍外不該再用括號帶安全規則"
# review R1.11：opsx new 不再併進別張卡；沒帶 --standalone 時寫回本卡，範圍外要說清楚
grep -qF 'Without `--standalone`, the content is written back into this card' "$FX/outscope" || fail "範圍外要說沒帶 --standalone 時寫回本卡"
! grep -qF '併進 <target>' "$FX/outscope" || fail "範圍外不該再教 opsx new 的併進輸出"

# grant-gate-fixture 會再 source lib.sh 開新的 $FX，先清掉這支用完的；這段要留在檔尾
rm -rf "$FX"
source "$(dirname "${BASH_SOURCE[0]}")/grant-gate-fixture.sh"
for c in 'git ls-files .gitlab-ci.yml .github/workflows' 'ls .github/workflows'; do
  out="$(gg "$c")"; [ "$(decision "$out")" != deny ] || fail "探查指令要放行（${c}）: $(reason "$out")"
done
