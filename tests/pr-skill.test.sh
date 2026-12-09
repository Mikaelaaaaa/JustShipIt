#!/usr/bin/env bash
# skills/pr/SKILL.md 步 5c：head 跟 report.md 記的 sha 不同才照 review 的產表步重產，只寫檔，不發留言。
# skill 是文字，只能檢查 skill 寫了什麼；agent 守不守由 eval 驗。對應 openspec/changes/pr-logic-map/specs/pr-logic-map。
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
SK="$OPSX_ROOT/skills/pr/SKILL.md"
assert_file "$SK"

assert_fixed() { grep -qF -- "$1" "$2" || fail "'$1' not in $(basename "$2")"; }
assert_not_fixed() { ! grep -qF -- "$1" "$2" || fail "'$1' should not be in $(basename "$2")"; }

# 步 5c 一段：從 `5c.` 那行到 `6.` 那行之前
STEP="$FX/step5c"
awk '/^5c\. /{on=1} /^6\. /{on=0} on' "$SK" > "$STEP"
[ -s "$STEP" ] || fail "skills/pr/SKILL.md 沒有步 5c"

# --- 位置：5b 之後、6 之前；新開與更新都跑 ---
python3 -I - "$SK" <<'PY' || fail "Logic map 不在 Back-link 與 Reply 之間"
import sys
text = open(sys.argv[1], encoding="utf-8").read()
backlink = text.index("**Back-link.**")
logic = text.index("**Logic map.**")
reply = text.index("**Reply.**")
if not backlink < logic < reply:
    sys.exit("順序：backlink=%d logic=%d reply=%d" % (backlink, logic, reply))
PY
assert_fixed 'on a new MR and on an update' "$STEP"
assert_fixed 'step 5c runs on both' "$SK"

# --- 產表搬到 review 的產表步：5c 只在 head 變了時照它重產，不自帶 prompt（specs/pr-logic-map）---
assert_fixed 'run sub-steps 1–4 of `../review/SKILL.md` step 1b' "$STEP"
[ -f "$(dirname "$SK")/../review/SKILL.md" ] || fail "../review/SKILL.md does not resolve from skills/pr/"
assert_not_fixed 'repo: <' "$STEP"
assert_not_fixed 'Spawn one fresh subagent' "$STEP"
# head 沒變不重產；sha 不同、產表失敗行、沒有這段三種情況才重產（Examples 表每列）
assert_fixed 'equals the first 7 characters of `git rev-parse HEAD`' "$STEP"
assert_fixed 'without spawning anything' "$STEP"
for k in 'a different sha' 'a `產表失敗：` line' 'no `## 邏輯表` section'; do
  grep -F 'Otherwise' "$STEP" | grep -qF -- "$k" || fail "重產條件缺 $k"
done
assert_fixed '<remote>` from step 1' "$STEP"

# --- 只產檔：不發留言、不改留言、不查字數上限 ---
for k in 'comment' '留言' 'gh pr' 'glab api' '--edit-last' 'viewerDidAuthor' '65,536' '1,000,000'; do
  assert_not_fixed "$k" "$STEP"
done

# --- report.md 的 ## 邏輯表 一行：重產時整行覆寫 ---
assert_fixed '## 邏輯表' "$STEP"
assert_fixed 'openspec/changes/<slug>/logic-map.md · <sha>' "$STEP"
assert_fixed 'overwrites the whole line' "$STEP"
assert_not_fixed 'go on to step 6' "$STEP"

# --- skip： 行不重產（「head 沒變不重產」邊界列）---
grep -F 'without spawning anything' "$STEP" | grep -qF 'a line that starts with `skip：`' || fail "5c 沒把 skip： 行當成不重產"

# --- 產表停在 gate 時不接 babysit（specs/pr-logic-map「產表停在 gate 不接 babysit」）---
# 只看 5c 段：5b 的 "A failed back-link does not stop /pr" 還在，整檔比對會誤過
assert_not_fixed 'does not stop /pr' "$STEP"
assert_fixed 'When step 1b stops at a gate, stop here: do not reply and do not continue to step 6' "$STEP"
assert_fixed 'continue with step 6 only once the line under `## 邏輯表` names this head or starts with `skip：`' "$STEP"
# D11 答完那行仍不對就重述並停
# R3.2 答案進來先重跑 1b，跑完仍不對才停
assert_fixed 'After the gate is answered, run step 1b again first: its opening paragraph continues by the answer.' "$STEP"
assert_fixed 'when that run ends and the line still does neither, say so and stop again' "$STEP"
assert_not_fixed 'When the gate is answered and the line still does neither' "$STEP"
# R3.3 skip： 不重產釘整句，不只片語同行
assert_fixed 'so does a line that starts with `skip：` (the user waived the map, or the card is `mr: none`): continue with step 6 without spawning anything' "$STEP"
# D10 skip：mr: none 只在 workplan 還標 mr: none 時算已處理
assert_fixed '`skip：mr: none` counts only while the card'"'"'s PR in `openspec/workplan.yaml` still has `mr: none`' "$STEP"

# --- logic-map-undecided-gate D1：重產後跑 review Step 4 的 Logic map, undecided 全段；開了 gate 就停，不接 babysit ---
assert_not_fixed 'in-scope items are not gated here' "$STEP"
assert_fixed 'run the whole **Logic map, undecided** rule of `../review/SKILL.md` Step 4' "$STEP"
assert_fixed 'When that rule opens a gate, stop and repeat its question: do not continue to step 6.' "$STEP"
python3 -I - "$STEP" <<'PY' || fail "5c 的 undecided 規則要在重產之後"
import sys
text = open(sys.argv[1], encoding="utf-8").read()
if not text.index("run sub-steps 1–4") < text.index("**Logic map, undecided**"):
    sys.exit("順序")
PY

# --- R1.3 router 在 gate 答完後送到 pr：pr 先認 logic-map-undecided，open 就停，答了沒寫回就先照 review 寫回 ---
awk 'index($0,"## Where you are")==1{on=1;next} /^## /{on=0} on' "$SK" > "$FX/where"
assert_fixed 'Look at the newest `logic-map-undecided-r*` gate in gates.md. If it is open, stop and repeat its question.' "$FX/where"
assert_fixed 'If it is answered and has no `寫回:` line, run the **Logic map gate answered** step of `../review/SKILL.md` Step 4 first' "$FX/where"

# --- push 之前表要對上要推的 head（specs/pr-logic-map「push 之前表要對上要推的 head」）---
STEP4="$FX/step4"
awk '/^4\. /{on=1} /^5\. /{on=0} on' "$SK" > "$STEP4"
[ -s "$STEP4" ] || fail "skills/pr/SKILL.md 沒有步 4"
python3 -I - "$STEP4" <<'PY' || fail "步 4 的比對不在 git push 之前"
import sys
text = open(sys.argv[1], encoding="utf-8").read()
check = text.index("Before the push")
push = text.index("git push -u")
if not check < push:
    sys.exit("順序：check=%d push=%d" % (check, push))
PY
# 「push 前表對不上就先重產再 push」：sha、產表失敗行、沒有這段都算對不上
assert_fixed 'run the check of step 5c against `git rev-parse HEAD`' "$STEP4"
assert_fixed 'run sub-steps 1–4 of `../review/SKILL.md` step 1b' "$STEP4"
# 「push 前已對上不重產」：照 5c 的檢查，skip： 行與對到 HEAD 的表不重產
assert_fixed 'when it would continue without spawning anything, still look for unhandled 「待決定」 rows' "$STEP4"
# Review Findings 的列與決定欄（logic-map-findings-format/subs/findings-merge-check specs/review-logic-map「處理過的項留行尾標記」）
assert_fixed '範圍外 rows open cards, the other 「待決定」 and 「待決定（沒有 design.md）」 rows go into a `logic-map-undecided-r<N>` gate' "$STEP4"
assert_fixed '範圍外 rows open cards, the other 「待決定」 and 「待決定（沒有 design.md）」 rows go into a `logic-map-undecided-r<N>` gate' "$STEP"
for k in '沒經過決定' '未分類' 'unclassified' '要看的地方'; do assert_not_fixed "$k" "$SK"; done
# 舊格式表（沒有 Review Findings）就算對到 head 也重產（主 change design D7）
assert_fixed 'A map whose `### Review Findings` section is missing, or holds neither the one line 沒有待改的項目 nor a table whose every line starts with `|` and whose second line is a separator row (the rule `bin/lib/mergeready.py` applies), is not in the current format: rebuild it as below, even when the line names this head.' "$STEP"
assert_not_fixed 'a table with a header row and a separator row' "$SK"
# D16：重產出的要改列照 review 的 must fix 規則送回 apply（specs/review-logic-map「重產出的要改列送回 apply」）
assert_fixed 'then run the **Logic map, must fix** rule of `../review/SKILL.md` Step 4 on it' "$STEP4"
assert_fixed 'then run the **Logic map, must fix** rule of `../review/SKILL.md` Step 4 on it' "$STEP"
# D20：表已是最新 head、不重產時，沒開卡的要改列也跑 must fix
assert_fixed 'On that same map, a 「要改：違反 design Dn」 or 「要改：違反規格 <source>」 row without ` · 開卡 <slug>` runs the **Logic map, must fix** rule of `../review/SKILL.md` Step 4 on the existing map; when it sends the card to `/opsx-workflow:apply`, do not push' "$STEP4"
# 「不看 auto-merge」
assert_fixed 'whether or not the MR has auto-merge' "$STEP4"
assert_fixed 'before any request that turns auto-merge back on' "$STEP4"
# 「產表停在 gate 不 push」
assert_fixed 'When step 1b stops at a gate, stop: do not push and do not open or update the MR' "$STEP4"
# R3.1 D10：step 4 重產後跑整條 Logic map, undecided 規則，開 gate 就不 push
assert_fixed 'run the whole **Logic map, undecided** rule of `../review/SKILL.md` Step 4 on it' "$STEP4"
assert_fixed 'When that rule opens a gate, stop: do not push and do not open or update the MR' "$STEP4"
# R5.2 D14：停在 1b gate 後，答完先重跑 step 1b
assert_fixed 'After the gate is answered, run step 1b again first' "$STEP4"
# R5.3 D16：兩個停止句與重跑句都在 git push 之前；「不看 auto-merge」沒有只在 auto-merge 開著時才做的寫法
python3 -I - "$STEP4" <<'PY' || fail "步 4 的停止句要在 git push 之前"
import sys
text = open(sys.argv[1], encoding="utf-8").read()
push = text.index("git push -u")
for k in ("When step 1b stops at a gate, stop: do not push", "When that rule opens a gate, stop: do not push", "After the gate is answered, run step 1b again first"):
    if not text.index(k) < push:
        sys.exit("順序：%s" % k)
PY
! grep -qiE '(only|just) (when|if) (the MR has )?auto-merge' "$STEP4" || fail "步 4 不能只在 auto-merge 開著時產表"

# --- pr 與 babysit 用同一個段名與輸出路徑（Scenario「段名與路徑一致」）---
BS="$OPSX_ROOT/skills/babysit/SKILL.md"
for f in "$SK" "$BS"; do
  assert_fixed '## 邏輯表' "$f"
  assert_fixed 'openspec/changes/<slug>/logic-map.md' "$f"
done

# 開 MR 時附代決清單（board-column-owners D7）：步 3 的 Reviewer notes 列協調者代答的 gate，來源跟可以合併通知的代決行同一份
S3="$FX/step3"
awk '/^3\. /{on=1} /^4\. /{on=0} on' "$SK" > "$S3"
[ -s "$S3" ] || fail "skills/pr/SKILL.md 沒有步 3"
assert_fixed '代決 list' "$S3"
assert_fixed '`<gate id> <題目> → <答案>`' "$S3"
assert_fixed 'whose who column is 協調者 and whose text starts with `自動採用：`' "$S3"
assert_fixed 'an answer that starts with 「協調者判斷：」 is kept whole, 依據 included' "$S3"
assert_fixed 'drop the old 「協調者代決，照建議：」 or 「照建議：」 prefix and the 「（套用 ponytail 原則：最小改動、不加沒人要的東西）」 tail' "$S3"
assert_fixed '`subs/<子>/decisions.tsv`' "$S3"
# 協調者在 pane 回 AskUserQuestion 後 opsx log 的列也列（coordinate-no-auto-answer design D12）
assert_fixed 'the rows whose who column is `coordinator` and whose text contains 「 → 協調者判斷：」, each written `pane <text>`' "$S3"
assert_fixed 'except a row that starts 「補依據 <gate id> 」, which replaces that gate'"'"'s answer with the text after 「 → 」' "$S3"
assert_fixed '`代決：無`' "$S3"
# lead 依 rules.md 答掉的 gate 也列（D21）
assert_fixed 'whose text starts with `依使用者既定規則：`' "$S3"
# 同一個殼同一個 gate id 只列一筆、答案取最後一列；gates.md 對不到題目的不列（proxy-list-dedup D3）
assert_fixed 'one line per gate id within a shell' "$S3"
assert_fixed 'the last row wins' "$S3"
assert_fixed 'no `問題:` line' "$S3"

# 推之前先合 main（drive-hand-back-ci-conflict）：步 1c 合主 remote 的 main、跑相關測試，紅就不推；不用 rebase、不 force push
S1B="$FX/step1c"
awk '/^1c\. /{on=1} /^2\. /{on=0} on' "$SK" > "$S1B"
[ -s "$S1B" ] || fail "skills/pr/SKILL.md 沒有步 1c"
assert_fixed 'git merge <primary remote>/main' "$S1B"
assert_fixed 'git fetch <primary remote> main' "$S1B"
assert_fixed "related tests" "$S1B"
assert_fixed 'do not push' "$S1B"
assert_fixed 'never rebase, never force push' "$S1B"
! grep -qE 'git rebase|push --force|push -f' "$S1B" || fail "步 1c 不能有 rebase 或 force push 指令"

# 步 5：沒 CI 的 repo，## MR 底下還沒有全套行時寫 全套：running（新開與更新 MR 都一樣），看板在 babysit 跑完全套前擋合併（specs/babysit-full-suite「看板與 opsx merge 照全套行擋合併」，design D4、D7）
S5="$FX/step5"
awk '/^5\. /{on=1} /^5b\. /{on=0} on' "$SK" > "$S5"
[ -s "$S5" ] || fail "skills/pr/SKILL.md 沒有步 5"
assert_fixed 'When the repo has no CI (the `No CI:` paragraph of `../review/SKILL.md` Step 0) and `## MR` has no `全套：` line yet, on a new MR and on an update alike, also write the line `全套：running · <first 7 characters of git rev-parse HEAD>` under it' "$S5"
assert_not_fixed 'and this run opened a new MR, also write' "$S5"
assert_fixed 'With CI, write no `全套：` line.' "$S5"
assert_fixed '`../babysit/SKILL.md` step 6b replaces it' "$S5"

# --- board-driven-automation/subs/review-report-rules specs/pr-logic-map「放行行算不算已處理」：步 5c 定規則，步 4 照 5c 檢查 ---
awk '/^5c\. /{on=1} /^6\. /{on=0} on' "$SK" > "$STEP"
assert_fixed '`skip：使用者放行（…）` counts only while the ` · <sha>` at its end equals the first 7 characters of `git rev-parse HEAD`; a waiver without a sha, or with another one, is rebuilt' "$STEP"
assert_fixed 'So run the check of step 5c against `git rev-parse HEAD`' "$SK"

# --- board-driven-automation/subs/pr-text specs/opsx-pr、specs/pr-logic-map ---
grep -E '^4\. ' "$SK" > "$FX/s4"; grep -E '^5\. ' "$SK" > "$FX/s5"; grep -E '^1b\. ' "$SK" > "$FX/s1b"
awk '/^5\. /{on=1} /^5b\. /{on=0} on' "$SK" > "$FX/s5all"
# Scenario：協調者代跑後 MR 已開；查不到 MR
assert_fixed 'When a gate for opening the MR is answered, look the MR up yourself with `glab mr list --source-branch <branch> --output json` or `gh pr list --head <branch>`' "$FX/s5all"
assert_fixed 'when none is open, write another gate with the query'"'"'s output and do not write report.md. Never wait for someone to paste the URL.' "$FX/s5all"
# Scenario：sandbox 寫不了 .git/config；遠端拒收
assert_fixed 'When it fails because it cannot write `.git/config` (`could not lock config file` or `Operation not permitted`), run `git push <remote> <branch>` once without `-u` and go on by its exit code; any other error is a failed push.' "$FX/s4"
# Scenario：讀 MR 狀態；短寫法殘留
assert_fixed 'glab mr view <iid> --output json' "$SK"
assert_not_fixed '-F json' "$SK"
assert_not_fixed '-F json' "$OPSX_ROOT/skills/babysit/SKILL.md"
# Scenario：要開 MR 的 mr: none 卡；push 後才刪
assert_fixed '刪掉 workplan 這個 PR 的 `mr: none` line before the step 4 push' "$FX/s1b"
assert_not_fixed 'in the same run, 刪掉' "$FX/s1b"
# Scenario：MR 狀態決定更新或開新（Examples 每一列）；closed／locked 是人關的，開 gate 問，不自動開新 MR（D85）
assert_fixed 'When report.md already has an MR URL, read the MR'"'"'s state again right before the push, as Where you are says: `opened` pushes and updates the description by step 4b; `merged` opens a new MR by step 4 with `--title`; `closed` or `locked` writes the gate Where you are names and stops without pushing; a state that cannot be read stops without pushing.' "$FX/s4"
assert_fixed 'If it is closed or locked (`CLOSED`, `closed` or `locked`), someone closed it on purpose: push nothing and open no MR; write a `type: decision` gate that names the MR and its state and asks whether to reopen it or open a new MR, and stop.' "$SK"
assert_not_fixed '`merged`, `closed` or `locked` opens a new MR' "$SK"
# Scenario：表對上 HEAD、沒有未標記項；表對上 HEAD、有一條沒標記
assert_fixed 'the way `../babysit/SKILL.md` step 1 does: with none, push; with one, run the **Logic map, undecided** rule of `../review/SKILL.md` Step 4 and, when it opens a gate, stop without pushing.' "$FX/s4"
assert_fixed 'the same unhandled-row check as step 4 before it' "$STEP"
