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
assert_fixed 'status: <followed|violated>' "$STEP2"
assert_fixed 'd_id: <related D-id, or none>' "$STEP2"
assert_fixed 'Agents B and C write `d_id: none`' "$STEP3"
assert_fixed 'keep every row, followed ones included' "$STEP3"

# --- 1.2 report 的 D 對照表；四個桶都有 D-id 欄位；有修前清單 ---
assert_grep '^## D 對照' "$STEP5"
assert_fixed '照做 / 偏離' "$STEP5"
assert_fixed '修前清單' "$STEP5"
n=$(grep -cF 'D-id <Dn|none>' "$STEP5"); [ "$n" -ge 4 ] || fail "D-id slot in all four buckets: found $n of 4"

# --- 2.1 範圍：因果判準，退回看 diff 行；task 已勾但沒實作屬範圍內 ---
assert_fixed 'cannot happen on main' "$STEP3"
assert_fixed 'a caller this change broke' "$STEP3"
assert_fixed 'git diff -U0 <remote>/main...HEAD' "$STEP3"
assert_fixed 'happens on main too' "$STEP3"
assert_not_fixed 'always Consider, never Act on' "$STEP3"
assert_fixed 'BUG = task checked and the diff has no code for it' "$STEP2"
assert_fixed 'Review never implements a task' "$GUARD"

# --- review-examples-rows：Agent A 逐列對照 Examples 表，缺列是 MUST_FIX ---
assert_fixed 'Scenario with an Examples table' "$STEP2"
assert_fixed 'every row needs a matching case in the `測試：` file' "$STEP2"
assert_fixed 'a missing row is MUST_FIX' "$STEP2"
assert_fixed 'the finding names the missing row' "$STEP2"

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
for k in 'opsx new' '--type' 'path:line' 'existing card'; do assert_fixed "$k" "$FX/oos"; done
assert_not_fixed 'openspec new change' "$FX/oos"; assert_not_fixed '--area' "$FX/oos"; assert_not_fixed 'areas.txt' "$FX/oos"
# me-20261111-1326：開卡步驟不教 agent 帶 --source
assert_fixed '不要帶 `--source`' "$FX/oos"
assert_fixed '併進' "$FX/oos"; assert_fixed '--evidence' "$FX/oos"
assert_fixed 'before you know whether it merges' "$FX/oos"; assert_fixed 'opsx split-out' "$FX/oos"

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
  'The whole suite runs once after the MR opens, in step 6b of `../babysit/SKILL.md`, and its result is a merge condition, not a review condition.'; do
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

# --- 產表步：Step 1 之後、Step 2 之前；每輪都產，確認 pass 不產；prompt 四行加 design:（specs/review-logic-map、pr-logic-map）---
MAP="$FX/map"; section "Step 1b" > "$MAP"; [ -s "$MAP" ] || fail "section missing: Step 1b"
[ "$(line_of '## Step 1b' "$SK")" -gt "$(line_of '## Step 1: shared inputs' "$SK")" ] || fail "Step 1b 要在 Step 1 之後"
[ "$(line_of '## Step 2' "$SK")" -gt "$(line_of '## Step 1b' "$SK")" ] || fail "Step 1b 要在 Step 2 之前"
assert_fixed 'Wait for the map before Step 2' "$MAP"
assert_fixed 'The confirm pass and the base-merge confirm pass in Step 4 do not run this step' "$MAP"
assert_fixed 'git fetch <remote> main' "$MAP"
assert_fixed '產表失敗：fetch 失敗' "$MAP"
assert_fixed '`<map path>` is the absolute path of `openspec/changes/<slug>/logic-map.md` in the checkout that holds `openspec/`' "$MAP"
python3 -I - "$MAP" <<'PY' || fail "產表步的 prompt 區塊不是那五行，或 sentinel 不在派之前"
import re, sys
text = open(sys.argv[1], encoding="utf-8").read()
if not text.index("write the sentinel file `logic-map.started`") < text.index("Spawn one fresh subagent"):
    sys.exit("sentinel 在派之後")
blocks = [b for b in re.findall(r"```\n(.*?)```", text, re.S) if b.lstrip().startswith("repo: ")]
if len(blocks) != 1:
    sys.exit("找不到以 repo: 開頭的 prompt 區塊")
lines = [l.strip() for l in blocks[0].strip().splitlines()]
want = ["repo: ", "range: <the line `opsx map-range <slug> --repo <main checkout>` printed>", "output: <map path>", "design: <absolute path of", "spec: <", "Load "]
if len(lines) != 6 or not all(l.startswith(w) for l, w in zip(lines, want)) or "../logic-map/SKILL.md" not in lines[5]:
    sys.exit("prompt：%r" % lines)
PY
grep -F 'Nothing else goes into the prompt' "$MAP" > "$FX/map-deny"
for k in 'proposal' 'report' 'tasks' 'explore' 'grill' 'conversation' 'PR title or description'; do
  grep -qF -- "$k" "$FX/map-deny" || fail "產表步禁止清單缺 $k"
done
# 卡有 spec: 才寫 spec: 行（logic-map-spec-sort specs/review-logic-map「產表 prompt 帶卡的規格」）
for k in 'Write the `spec:` line only when the card'"'"'s `inbox.md` frontmatter has `spec:`' \
  'Without it, leave the line out and the prompt is five lines.' \
  'each path in that field made absolute under the main checkout, comma-separated' \
  'design.md and the card'"'"'s spec are the two exceptions'; do
  assert_fixed "$k" "$MAP"
done
# prompt 區塊裡的 spec: 行自己標明有條件
assert_fixed 'spec: <only when the card'"'"'s inbox.md has `spec:`: those paths, absolute>' "$MAP"
# 規格讀不到走產表失敗，不拿掉 spec: 行重派
assert_fixed 'A first line `產表失敗：規格讀不到 <path>` is such a failure. Never drop the `spec:` line and spawn again.' "$MAP"
# 派產表前先檢查規格路徑；失敗 gate 建議修 spec: 再重跑（D11、D12）
assert_fixed 'Before spawning, when the card has `spec:`, make every path on it absolute under the main checkout (the checkout that holds `openspec/`), then check each: it exists, a file on it has a name that matches `spec-*.md`, and a directory on it holds at least one file whose name matches `spec-*.md`. When one fails, spawn nothing and take the failure path of sub-step 3 with `產表失敗：規格讀不到 <path>`.' "$MAP"
# Agent A 拿到的規格路徑是 lead 轉好的絕對路徑（D15）
assert_fixed 'the spec at the absolute paths the lead writes into its brief (the card'"'"'s `spec:` made absolute under the main checkout, as for the map prompt)' "$STEP2"
assert_not_fixed '(the spec under the card'"'"'s `spec:` paths)' "$STEP2"
# 搬標記時比對決定欄前拿掉規格出處的 .r<rev>，重新匯出後標記仍搬得過去（D28）
assert_fixed 'Compare the two 問題 cells and the two 決定 cells with the `.r<rev>` of every spec source taken out, such as `spec-F4 AC4-21` for `spec-F4.r149 AC4-21`, so a row still matches after the spec is exported again under a new rev; the new row keeps the cells the map wrote.' "$MAP"
# 問題欄比對也拿掉 .r<rev>：規格自相矛盾那種列的問題欄寫兩個帶版本號的出處（D30）
assert_not_fixed 'Compare the two 決定 cells with the `.r<rev>`' "$MAP"
# 卡有 spec: 時，非使用者的 Dn 跟規格相反、程式照規格做，Agent A 不算違反（D16）
assert_fixed 'When the card has `spec:`, code that follows a spec entry does not violate a Dn that says otherwise unless that Dn is a user'"'"'s Dn, as `../logic-map/SKILL.md` defines it; only a user'"'"'s Dn overrides the spec.' "$STEP2"
python3 - "$MAP" <<'PY' || fail "派產表前的規格檢查要在 Spawn 之前"
import sys
s = open(sys.argv[1], encoding="utf-8").read()
a, b = s.find("when the card has `spec:`, make every path on it absolute"), s.find("Spawn one fresh subagent")
assert -1 < a < b, (a, b)
PY
assert_fixed '`產表失敗：規格讀不到 <path>`: `type: decision`, options `修 inbox.md 的 spec: 再重跑 (Recommended)` | `這張不要表，直接放行`' "$MAP"
grep -F -- '- 修 inbox.md 的 spec: 再重跑:' "$MAP" | grep -qF 'start again from the `mr: none` check before sub-step 1' || fail "修 spec: 之後要從 mr: none 預檢重來"
# 重寫規格欄照 lead intake 的清單：涵蓋的每個功能檔加固定共用檔（D44、D45）
grep -F -- '- 修 inbox.md 的 spec: 再重跑:' "$MAP" | grep -qF '(for a shell, the spec file of every feature it covers, features merged into it included, plus the shared files on lead'"'"'s fixed list, spec-appendix, spec-shared and spec-design-full, the way lead'"'"'s intake writes them)' || fail "修 spec: 要照 lead intake 的清單（D44、D45）"
assert_not_fixed 'its own feature file plus the appendix and shared files' "$MAP"
# 找不到規格檔不重跑，改開沒有建議的 gate 問使用者（D21）
assert_fixed 'When you cannot find them, do not start again: the files are missing and only the user can export them. Write the next `logic-map-failed-<n>` gate, `type: decision`, options `你匯出規格檔、改好 spec: 後重跑` | `這張不要表，直接放行`, with no `建議:` line and no `(Recommended)` label, and stop.' "$MAP"
assert_fixed '你匯出規格檔、改好 spec: 後重跑: start again from the `mr: none` check before sub-step 1.' "$MAP"
assert_not_fixed 'leave the line as it is and start again anyway' "$MAP"
for k in 'never build the map in this session' '產表失敗：無 Agent 工具' '`產表失敗：<reason>`' \
  'replaces the one line under `## 邏輯表`' 'openspec/changes/<slug>/logic-map.md · <head sha 前 7 碼>' 'overwrite the whole line'; do
  assert_fixed "$k" "$MAP"
done

# --- 產表失敗停在 gate，不回呼叫端（specs/review-logic-map「產表失敗停在 gate」）---
assert_not_fixed 'A failed map stops nothing' "$MAP"
assert_not_fixed 'Then end this step and go on to the caller' "$MAP"
assert_fixed 'Then write a gate in gates.md and stop' "$MAP"
assert_fixed 'the caller'"'"'s next step does not run' "$MAP"
assert_fixed 'Never fall back to the `<remote>/main` already on disk' "$MAP"
assert_fixed '`logic-map-failed-<n>`' "$MAP"
# R1.3 最大號加 1，跟 hooks/openspec-stop-gate.sh write_auto_gate 一樣；較早的 gate 被刪時不重名
assert_not_fixed 'one more than the number of' "$MAP"
assert_fixed 'one more than the largest number among the `## logic-map-failed-<n>` gates already in gates.md, so the first gate is `logic-map-failed-1`' "$MAP"
assert_not_fixed '0 when there are none' "$MAP"
# R1.4 失敗 Outline「subagent 回報成功，但輸出檔不存在」列；FETCH_HEAD 比對釘整句方向
assert_fixed 'or `<map path>` does not exist or is not newer than `logic-map.started` afterwards' "$MAP"
assert_fixed 'When the file is newer, the user fetched into this worktree: skip the fetch of sub-step 1' "$MAP"
# R1.1 pane 重開後只收到答案的 prompt：先看最新的 logic-map-failed gate，不從子步 1 重來
grep -F 'look at the newest `## logic-map-failed-<n>` gate in gates.md' "$MAP" > "$FX/failed-entry"
[ -s "$FX/failed-entry" ] || fail "1b 缺入口讀 logic-map-failed gate"
for k in 'When it is open, repeat its question and stop; open no new gate' \
  'When it is answered and the line under `## 邏輯表` is a `產表失敗：` line, or there is no such line yet' \
  'continue by that answer as the list under sub-step 3 says, instead of starting at sub-step 1'; do
  grep -qF -- "$k" "$FX/failed-entry" || fail "入口讀 gate 缺 $k"
done
python3 -I - "$MAP" <<'PY' || fail "讀 logic-map-failed gate 要在 mr: none 預檢與子步 1 之前"
import sys
t = open(sys.argv[1], encoding="utf-8").read()
if not t.index("look at the newest `## logic-map-failed-<n>`") < t.index("skip：mr: none") < t.index("1. `git fetch <remote> main`"):
    sys.exit("順序")
PY
# R1.2 ref 不存在時 git log 只有 stderr，不能當成空 diff
assert_fixed '`git rev-parse --verify <remote>/main` succeeds, and `git log --oneline <remote>/main..HEAD` exits 0 and prints nothing' "$MAP"
# Examples 表每列：失敗行 → type、選項
grep -F -- '- `產表失敗：fetch 失敗`:' "$MAP" > "$FX/gate-fetch"
for k in '`type: decision`' '`needs: run`' 'git -C <absolute path of this checkout> fetch <remote> main'; do
  grep -qF -- "$k" "$FX/gate-fetch" || fail "fetch gate 缺 $k"
done
grep -F -- '- `產表失敗：無 Agent 工具`:' "$MAP" > "$FX/gate-noagent"
# 沒有建議也沒有 Recommended 的題協調者不代答，一定交人（docs-lead-reflect-text：不靠建議字句裡的「你在看板」）
for k in '`type: decision`' '`你在看板派一個 claude pane 重產`' '這張不要表，直接放行' 'no `建議:` line and no `(Recommended)` label'; do
  grep -qF -- "$k" "$FX/gate-noagent" || fail "無 Agent 工具 gate 缺 $k"
done
grep -qF '建議: 你在看板派一個 claude pane 重產' "$FX/gate-noagent" && fail "無 Agent 工具 gate 不能再寫建議行"
grep -qF '重產 (Recommended)' "$FX/gate-noagent" && fail "無 Agent 工具 gate 的選項不能標 Recommended"
grep -F -- '- any other `產表失敗：<reason>`' "$MAP" > "$FX/gate-other"
for k in '`type: decision`' '重跑產表 (Recommended)' '這張不要表，直接放行'; do
  grep -qF -- "$k" "$FX/gate-other" || fail "subagent 失敗 gate 缺 $k"
done
! grep -qF 'needs: run' "$FX/gate-noagent" "$FX/gate-other" || fail "只有 fetch gate 帶 needs: run"

# --- gate 答完的接續（「使用者跑過 fetch」「使用者沒跑或跑錯目錄」「選放行」「選重跑不寫 skip」）---
grep -F -- '- fetch gate:' "$MAP" > "$FX/ans-fetch"
for k in 'git rev-parse --git-path FETCH_HEAD' '`opened_at`' 'skip the fetch of sub-step 1' 'write another fetch gate' 'FETCH_HEAD 不存在'; do
  grep -qF -- "$k" "$FX/ans-fetch" || fail "fetch gate 答完的接續缺 $k"
done
# R3.1 重跑與改派的 claude pane 都從 mr: none 預檢重來，不跳過 D4；只有沒有 Agent 工具的 session 記 log 後停
grep -F -- '- 重跑產表:' "$MAP" | grep -qF 'start again from the `mr: none` check before sub-step 1' || fail "重跑產表要從 mr: none 預檢重來"
grep -F -- '- 你在看板派一個 claude pane 重產:' "$MAP" > "$FX/ans-claude"
[ -s "$FX/ans-claude" ] || fail "缺「你在看板派一個 claude pane 重產」答完的接續"
for k in 'A session that has the Agent tool starts again from the `mr: none` check before sub-step 1' \
  'Only a session without the Agent tool runs `opsx log'; do
  grep -qF -- "$k" "$FX/ans-claude" || fail "派 claude pane 缺 $k"
done
grep -F -- '- 這張不要表，直接放行:' "$MAP" > "$FX/ans-skip"
for k in 'skip：使用者放行（logic-map-failed-<n>）' "go on to the caller's next step"; do
  grep -qF -- "$k" "$FX/ans-skip" || fail "放行缺 $k"
done

# --- mr: none 空 diff 卡不產表（「只動 openspec 的卡」「mr: none 但有 commit」）---
grep -F 'skip：mr: none' "$MAP" > "$FX/mrnone"; [ -s "$FX/mrnone" ] || fail "缺 mr: none 不產表"
for k in '`mr: none`' 'git log --oneline <remote>/main..HEAD' 'prints nothing' 'spawn nothing and open no gate'; do
  grep -qF -- "$k" "$FX/mrnone" || fail "mr: none 段缺 $k"
done
python3 -I - "$MAP" <<'PY' || fail "mr: none 判斷要在子步 1 之前"
import sys
t = open(sys.argv[1], encoding="utf-8").read()
if not t.index("skip：mr: none") < t.index("1. `git fetch <remote> main`"):
    sys.exit("順序")
PY
for k in 'comment' '留言' 'gh pr' 'glab api'; do assert_not_fixed "$k" "$MAP"; done
assert_fixed '## 邏輯表' "$STEP5"

# --- bug 類 ⚠ 交 Agent A 確認；沒確認的進 Dismissed ---
assert_fixed 'Also confirm every Review Findings row of the logic map whose 決定 is 「要改：違反 design Dn」 or 「要改：違反規格 <source>」' "$STEP2"
assert_fixed 'the design Dn or the spec entry it names' "$STEP2"
# 違反規格的列跟違反 design 的列一樣處理（logic-map-spec-sort specs/review-logic-map）
assert_fixed 'an ordinary MUST_FIX against its design Dn or spec entry' "$STEP3"
assert_fixed 'with the node and 位置 the map subagent'"'"'s final report gives for it' "$STEP2"
assert_fixed 'A logic-map bug item that Agent A does not confirm goes to Dismissed, with Agent A'"'"'s reason, and its row also goes into the Step 4 gate by the **Logic map, undecided** rule: the map and the reviewer disagree, so the user decides.' "$STEP3"
# --- D16：pr、babysit 重產出的要改列送回 apply（specs/review-logic-map「重產出的要改列送回 apply」）---
grep -F -- '- **Logic map, must fix.**' "$STEP4" > "$FX/mustfix"; [ -s "$FX/mustfix" ] || fail "Step 4 找不到 Logic map, must fix 段"
for k in 'When `/opsx-workflow:pr` or babysit rebuilds the map' 'without a ` · 開卡 <slug>` mark' '`## R<k>. review 退回`' '`### 待修（範圍內）`' '`/opsx-workflow:apply <slug>`' \
  'still lists the row' 'goes into a `logic-map-undecided-r<N>` gate'; do
  assert_fixed "$k" "$FX/mustfix"
done
assert_fixed 'a 「要改：違反 design Dn」 or 「要改：違反規格 <source>」 row is left without' "$FX/mustfix"
assert_fixed 'with `驗收：` naming design Dn or the spec entry' "$FX/mustfix"

# --- 待決定與「待決定（沒有 design.md）」的列進同一個 gate，選項取自產表回報；要改、程式整理、協調者代決與照 design D 不進
# （logic-map-findings-format/subs/findings-merge-check specs/review-logic-map「一個 gate 列全部」）---
grep -F -- '- **Logic map, undecided.**' "$STEP4" > "$FX/undecided"; [ -s "$FX/undecided" ] || fail "Step 4 找不到 Logic map, undecided 段"
for k in '`logic-map-undecided-r<N>`' '`type: decision`' 'Recommended' 'not verified' \
  'First scope each Review Findings row whose 決定 is 「待決定」 or 「待決定（沒有 design.md）」' \
  'give each the 2 to 4 options the map subagent'"'"'s final report gives for it' \
  'A 「要改：違反 design Dn」 row that Agent A did not confirm goes into the same gate' \
  'Any other 「要改：違反 design Dn」 or 「要改：違反規格 <source>」 row, a `程式整理` mark from the final report, the `協調者代決：design Dn` line, the 照 design D line, the 照規格 line and the 改規格 lines never go into the gate.'; do
  assert_fixed "$k" "$FX/undecided"
done
assert_fixed 'A 「要改：違反規格 <source>」 row that Agent A did not confirm is quoted with Agent A'"'"'s reason and gets the options 改程式照規格 <source> | 改規格 <source> 照現在的程式 | 維持現狀，這一列開卡移出.' "$FX/undecided"
# 改規格只有使用者能選：有這種列的 gate 沒有建議、不標 Recommended，協調者不代答（D38）
# 只有那一列要人：另開一個不帶建議的 gate，其他列照舊帶建議（D38、D39）
assert_fixed 'Such a row does not go into that gate: it goes into its own gate, `logic-map-undecided-r<N+1>`, opened right after it, with no `建議:` line and no `(Recommended)` label, so it goes to the user: only the user can change the spec, and the coordinator answers only a gate with a recommendation. The other rows stay in the first gate with their recommendation, so the coordinator can still answer them. Until both gates are answered and written back, Step 0, `/opsx-workflow:pr` and babysit treat each of the two as the newest `logic-map-undecided-r*` gate.' "$FX/undecided"
# 同輪沒有其他列時不開第一個 gate、不跳號（D46）
assert_fixed 'When no other row goes into a gate this round, there is no first gate: the row goes into `logic-map-undecided-r<N>` itself, still with no `建議:` line and no `(Recommended)` label, so no empty gate is opened and no number is skipped.' "$FX/undecided"
assert_not_fixed 'A gate that holds such a row has no `建議:` line' "$FX/undecided"
assert_not_fixed '沒有 design.md，未分類' "$SK"
# babysit／pr 對現有表跑這條時沒有產表回報：節點取功能欄、位置取條件表那一列
assert_fixed 'When this run did not build the map (babysit or pr running this rule on the existing map), there is no final report: take each row'"'"'s node from its 功能 cell and its 位置 from that node'"'"'s condition-table row, and write the 2 to 4 options yourself.' "$FX/undecided"
grep -F -- '- **Logic map gate answered.**' "$STEP4" > "$FX/answered"; [ -s "$FX/answered" ] || fail "Step 4 找不到 Logic map gate answered 段"
for k in 'design.md' '使用者 <日期> 回邏輯表 ⚠ 選 <選項>' 'review 退回' '/opsx-workflow:apply <slug>' '/opsx-workflow:pr <slug>' 'not a round'; do
  assert_fixed "$k" "$FX/answered"
done
# 協調者代答的題不記成使用者答的
for k in 'starts with 「協調者代決」' '協調者 <日期> 代決邏輯表 ⚠ 選 <選項>' \
  'When it starts with 「協調者判斷：」' '協調者 <日期> 判斷邏輯表 ⚠ 選 <選項>' 'a `依據：` line copied from the answer' \
  '依據：規格 gates.md <gate id>——使用者回答' '依據：規格 gates.md <gate id>——協調者照建議代決'; do
  assert_fixed "$k" "$FX/answered"
done
# 依據行不擋 review，列進 report.md 的 ## 依據提示；照建議代答的題由協調者重新判斷（coordinate-no-auto-answer design D9、D11）
assert_fixed 'A 依據 line (`缺依據`, `依據沒點名原則檔或規格`, `照建議代答，沒有判斷`, `找不到「- D<數字>」或「### D<數字>」寫法的決定`) does not stop review: copy it under `## 依據提示` in report.md.' "$SK"
assert_fixed 'A `照建議代答，沒有判斷` gate is cleared only by the coordinator judging it again (`../lead/SKILL.md` duty 2)' "$SK"
assert_fixed '## 依據提示' "$STEP5"
assert_fixed 'A 「待決定」 row of the logic map'"'"'s Review Findings is not Consider: its gate holds the card before `/opsx-workflow:pr`.' "$STEP5"

# --- R1.1 第 1 輪產表不建出 report.md：router 看到 report.md 會判成 pr（bin/lib/stage.sh） ---
assert_fixed 'When report.md does not exist yet (round 1), do not create it here: keep the line and write it under `## 邏輯表` in Step 5.' "$MAP"
# --- R1.2 design: 行跟 <map path> 同一個 checkout：dispatch worktree 沒有 openspec/ ---
assert_fixed 'design: <absolute path of `openspec/changes/<slug>/design.md` in the same checkout as `<map path>`>' "$MAP"
# --- R1.3 gate 答完的處理：review 重進不算一輪；寫回後記 寫回: 行、清掉邏輯表行、照 Step 5 規則接下一步 ---
for k in '`寫回: <日期> · <新的 D>`' 'continue by Step 5'"'"'s rule'; do
  assert_fixed "$k" "$FX/answered"
done
assert_not_fixed 'when no answer changes the code, continue to `/opsx-workflow:pr <slug>`' "$FX/answered"

# --- R2.4 Step 0 先認 gate、再算輪數；寫回後照那步的接續，不停 ---
GATE0='Before reading the round: when the newest `logic-map-undecided-r*` gate is answered and has no `寫回:` line, the answers are not in design.md yet: run only the **Logic map gate answered** step of Step 4, which is not a round, then continue as that step says.'
assert_fixed "$GATE0" "$STEP0"
[ "$(line_of "$GATE0" "$SK")" -lt "$(line_of 'Read the round from report.md' "$SK")" ] || fail "Step 0 認 gate 的段落要在算輪數之前"
assert_not_fixed 'and stop there' "$STEP0"
# --- R2.2 每輪自己的 gate id，認最新一個；logic-map-undecided-gate D2：取比現有都大的號，至少等於輪次，pr／babysit 同一條 ---
assert_fixed 'with id `logic-map-undecided-r<N>`, where N is the largest existing `logic-map-undecided-r*` number plus 1, and at least this review round' "$FX/undecided"
assert_fixed '`/opsx-workflow:pr` and babysit take N the same way' "$FX/undecided"
assert_fixed 'Never reuse an id' "$FX/undecided"
assert_not_fixed 'where N is this review round' "$FX/undecided"
# --- 處理過的列在決定欄行尾留標記；要改的列不加 gate 標記（specs/review-logic-map「處理過的項留行尾標記」每列、「要改的列不進 gate 標記」）---
assert_fixed 'append ` · 開卡 <slug>` (card opened) or ` · gate <gate id>` (entered the gate) at the end of that row'"'"'s 決定 cell under `### Review Findings` in logic-map.md; nothing follows it in the cell.' "$FX/undecided"
for k in '「待決定」 becomes 「待決定 · gate logic-map-undecided-r3」' '「待決定 · 開卡 agent-20261123-1200」' \
  '「待決定（沒有 design.md）」 becomes 「待決定（沒有 design.md） · gate logic-map-undecided-r1」'; do
  assert_fixed "$k" "$FX/undecided"
done
assert_fixed 'A 「要改：違反 design Dn」 or 「要改：違反規格 <source>」 row gets a ` · gate` mark only when it entered the gate because Agent A did not confirm it' "$FX/undecided"
assert_not_fixed '`bug：` and `程式整理` items get no mark.' "$FX/undecided"
# --- R2.1 改程式的答案也進待修，pr 與 Stop hook 才擋得到；R2.3 群組編號接現有最大的 R ---
assert_fixed 'list it under `### 待修（範圍內）` in report.md with its task id' "$FX/answered"
assert_fixed 'numbered after the largest `## R<k>.` group already in tasks.md, not after the round' "$FX/answered"
assert_not_fixed '## R<N>. review 退回' "$FX/answered"
# --- R2.5 失敗行第 1 輪也不建 report.md；寫回時整段刪掉 ## 邏輯表，對上 pr 5c 的「沒有這一段」 ---
assert_not_fixed '(add the heading when it is missing)' "$MAP"
assert_fixed 'In round 1, when report.md does not exist yet, keep the failure line for Step 5 the same way.' "$MAP"
assert_fixed 'Delete the whole `## 邏輯表` section from report.md' "$FX/answered"
assert_not_fixed 'Clear the line under `## 邏輯表`' "$FX/answered"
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
for k in 'git diff <remote>/main...HEAD' 'git diff --name-only <remote>/main...HEAD' 'git log --oneline <remote>/main...HEAD'; do assert_fixed "$k" "$STEP1"; done
assert_fixed 'git diff --name-only <remote>/main...HEAD' "$CONT"
for f in "$SK" "$CONT"; do
  for k in 'git diff main...HEAD' 'git diff --name-only main...HEAD' 'git log --oneline main...HEAD' 'git diff -U0 main...HEAD'; do assert_not_fixed "$k" "$f"; done
done
# Scenario：改到既有檔；reviewer 自己跑 git show
assert_fixed 'Before spawning, the lead writes the base side of every changed file with `git show <remote>/main:<path>` and puts those paths in every brief; a file the base does not have is listed as new.' "$STEP2"
assert_fixed 'A reviewer does not fetch the base side itself: the sandbox does not allow it.' "$STEP2"
# Scenario：只動 openspec/ 的卡；finding 落在別的檔
assert_fixed 'When the card'"'"'s PR in `openspec/workplan.yaml` has `mr: none`, the diff is the `openspec/` files tasks.md names: hand their full text to every reviewer in place of the three files above.' "$STEP1"
assert_fixed 'For a card whose PR has `mr: none`, 範圍內 = the finding falls in the `openspec/` files tasks.md names; a finding in any other file is 範圍外.' "$STEP3"
# Scenario：找不到靜態守門；沒有輪次標題的 report.md
assert_fixed 'Step 0 never creates or writes report.md.' "$STEP0"
assert_not_fixed 'under `## 測試` in report.md' "$STEP0"
assert_fixed 'A report.md whose first line is not `# Review · <slug> · 第 <N> 輪` counts as round 0: this run rewrites it from the template and keeps its `## MR` section, its `## 邏輯表` line and its unfinished `### 待修（範圍內）` items, as Step 5 says.' "$STEP0"
# 從模板重寫時保留清單含 ## MR、## 邏輯表、### 待修（範圍內）（D87）
assert_fixed 'It also keeps the line under `## 邏輯表` (the map, failure or `skip：` line Step 1b wrote) and every item under `### 待修（範圍內）` whose `R` task in tasks.md is still unchecked' "$SK"
# Scenario：CI 偵測的邊界（Examples 每一列）
assert_fixed 'A GitLab primary has CI when the repo has a committed `.gitlab-ci.yml`, one `git ls-files` lists; a file only in the working tree is no CI;' "$FX/noci"
assert_fixed 'a GitHub primary has CI when `.github/workflows/` itself holds a `.yml` or `.yaml` file; one in a subdirectory of it does not count' "$FX/noci"
assert_fixed 'a primary remote that does not exist (neither `gitlab` nor `origin`, only `upstream`, say)' "$FX/noci"
# Scenario：小卡判斷（Examples 每一列，主殼 D32）
awk '/^## Light flow/{on=1;print;next} on && /^## /{on=0} on' "$CONT" > "$FX/light"
assert_fixed 'A card whose spec has a Requirement describing stored data or the behavior of a migration is not small, whatever its kind or size.' "$FX/light"
assert_fixed 'no Requirement about stored data or a migration' "$SK"

# --- board-driven-automation/subs/review-report-rules specs/opsx-review-fix、specs/pr-logic-map ---
section "Step 1b" > "$FX/step1b"; [ -s "$FX/step1b" ] || fail "section missing: Step 1b"
# Scenario：讀過證據後駁回；引不出證據
assert_fixed '**Dismissed**: evidence does not hold; say why, citing a file:line you read in this session.' "$STEP3"
assert_fixed 'When you cannot cite one, hand the finding'"'"'s text to that reviewer for one more run; when it still gives none, the finding goes to Consider. Never dismiss from memory.' "$STEP3"
# Scenario：census 從 78 改成 79；守門數字被當例行修正
assert_fixed 'Such a change is not folded into Act on as a routine fix: list each one under `## 守門數字` in report.md.' "$STEP3"
assert_fixed '## 守門數字' "$STEP5"
assert_fixed '<file:line> <改前> → <改後> · <原因>' "$STEP5"
assert_fixed 'With no such change, report.md has no `## 守門數字` section.' "$STEP5"
# Scenario：寫 gate 再標；先標再當掉
assert_fixed 'Mark a row only after its action landed: ` · gate <gate id>` after the gate is in gates.md and its `## <gate id>` heading reads back there, ` · 開卡 <slug>` after `opsx new` printed the slug.' "$STEP4"
assert_fixed 'A mark never comes before its gate or card, so a crash in between leaves no mark pointing at a gate that does not exist.' "$STEP4"
# Scenario：重產時搬決定欄（specs/review-logic-map「重產時搬決定欄」每列）
assert_fixed 'Before spawning, read the old map at `<map path>` and note every `### Review Findings` row with its 功能, 問題 and 決定 cells.' "$FX/step1b"
assert_fixed 'append the old row'"'"'s mark to the end of that new row'"'"'s 決定 cell only when the new 決定 equals the old 決定 with the mark taken off, so it opens no second card or gate.' "$FX/step1b"
assert_fixed 'A ` · gate <gate id>` mark whose gate already has a `寫回:` line in gates.md is never moved' "$FX/step1b"
assert_fixed 'Every other new row keeps the 決定 the map wrote, and an old row that matches no new row is dropped.' "$FX/step1b"
for k in 'gives 「待決定 · gate logic-map-undecided-r1」 to a new row `F01 D3` 「側欄只看角色是不是 guest」 whose 決定 is 「待決定」 while that gate is open' \
  'a new row `F01 D4` with the same 問題, `F01 D3` 「側欄列上層部門時不看封存」, a matching row whose 決定 is 「要改：違反 design D12」, or any matching row once that gate has a `寫回:` line, keeps what the map wrote'; do
  assert_fixed "$k" "$FX/step1b"
done
assert_not_fixed 'move its 決定 cell to the new row' "$FX/step1b"
assert_fixed '`/opsx-workflow:pr` and babysit move the marks the same way, since they run these sub-steps.' "$FX/step1b"
# Scenario：skill 寫明從 subagent 回報取位置（specs/review-logic-map）
assert_fixed 'Then read the map'"'"'s `### Review Findings` rows and the map subagent'"'"'s final report, which gives each row'"'"'s node, 位置, class and options' "$FX/step1b"
assert_fixed 'a row whose 決定 is 「要改：違反 design Dn」 or 「要改：違反規格 <source>」 goes to Agent A with the node and 位置 the report gives' "$FX/step1b"
assert_fixed 'a row whose 決定 is 「待決定」 or 「待決定（沒有 design.md）」 goes to Step 4' "$FX/step1b"
assert_not_fixed '要看的地方' "$SK"
# Scenario：新表寫成；subagent 沒寫新表
assert_not_fixed 'Delete `<map path>` before spawning' "$FX/step1b"
assert_fixed 'write the sentinel file `logic-map.started` next to `<map path>`, holding the head sha' "$FX/step1b"
assert_fixed 'or `<map path>` does not exist or is not newer than `logic-map.started` afterwards' "$FX/step1b"
# Scenario：放行行算不算已處理（review 寫的放行行帶 sha）
assert_fixed '`skip：使用者放行（logic-map-failed-<n>）· <head sha 前 7 碼>`' "$FX/step1b"
assert_not_fixed '`skip：使用者放行（logic-map-failed-<n>）`,' "$FX/step1b"

# --- 沒查完要列出、第 2 輪帶不要再報清單（me-20261120-1138-2 D3，specs/review-round-carryover） ---
assert_fixed 'Every reviewer ends its report with `UNCHECKED:`, the files and parts it did not finish reading or verifying, or `none`; an unchecked part is not clean.' "$STEP2"
assert_fixed 'UNCHECKED: <file or part not finished, one per line, or none>' "$STEP2"
assert_fixed "A reviewer's \`UNCHECKED:\` lines go into no bucket: copy them under \`### 沒查完\` in report.md, and never write those parts up as checked and clean." "$STEP3"
assert_fixed '### 沒查完' "$STEP5"
assert_fixed '- <file 或段落> · 來源 <A|B|C>（沒有就寫「無」）' "$STEP5"
assert_fixed 'In round 2 every brief also carries a do-not-re-report list: the round 1 report.md'"'"'s Dismissed items and every Consider item marked `· 接受` or `· 開卡 <slug>`, copied verbatim; the reviewer does not report them again. Round 1 has no such list.' "$STEP2"
[ "$(line_of 'UNCHECKED: <file' "$SK")" -lt "$(line_of 'SUMMARY: <one paragraph>' "$SK")" ] || fail "UNCHECKED 要在回報格式的 SUMMARY 之前"

# --- 產表範圍用 opsx map-range（logic-map-findings-format/subs/map-diff-range「review 用算出的範圍產表」）---
assert_fixed '   range: <the line `opsx map-range <slug> --repo <main checkout>` printed>' "$SK"
assert_fixed 'When `opsx map-range` exits non-zero, take the failure path of sub-step 3 with `產表失敗：<the first line of its stderr>`; never fall back to `<remote>/main...HEAD`' "$SK"
assert_not_grep '   range: <remote>/main...HEAD' "$SK"

# --- No CI 的探查指令要過得了 grant hook（D8、D9）：點名 CI 路徑的 Bash 連唯讀都判第三級 ---
PROBE='Look with `git ls-files .github` and `ls -a` at the repo root: the grant hook denies any Bash command whose text names `.gitlab-ci.yml` or `.github/workflows`, even a read.'
grep -qF -- "$PROBE" "$FX/noci" || fail "No CI 段要寫明探查指令與 hook 的限制"
# grant-gate-fixture 會再 source lib.sh 開新的 $FX，先清掉這支用完的；這段要留在檔尾
rm -rf "$FX"
source "$(dirname "${BASH_SOURCE[0]}")/grant-gate-fixture.sh"
for c in 'git ls-files .github' 'ls -a'; do
  out="$(gg "$c")"; assert_eq "$(decision "$out")" allow "探查指令要放行（${c}）: $(reason "$out")"
done
out="$(gg 'ls .github/workflows')"; assert_eq "$(decision "$out")" deny "點名 .github/workflows 的唯讀指令被擋，SKILL.md 才要繞開: $(reason "$out")"
