#!/usr/bin/env bash
# babysit、apply、review 三個流程文件的守門句。skill 是文字，只能檢查 skill 寫了什麼。
# 驗收：openspec/changes/agent-20261111-2326/specs/skill-step-guards/spec.md
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
assert_fixed() { grep -qF -- "$1" "$2" || fail "'$1' not in $(basename "$2")"; }

# --- babysit：push 前後各查一次 PR state；green 只在已啟動的 run 完成後寫，並寫明跑了什麼 ---
BS="$OPSX_ROOT/skills/babysit/SKILL.md"
assert_fixed 'Before each push and again right after it, query the PR state once' "$BS"
assert_fixed 'already merged' "$BS"
assert_fixed 'do not push' "$BS"
assert_fixed 'Write a green verdict only after every background run you started has finished' "$BS"
assert_fixed 'name the tests that ran' "$BS"

# --- apply 第 10 步：勾 task 前核對 task 點名的檔案有出現在 diff ---
AP="$OPSX_ROOT/skills/apply/SKILL.md"
STEP10="$FX/step10"; awk '/^\| 10 \|/' "$AP" > "$STEP10"
[ -s "$STEP10" ] || fail "skills/apply/SKILL.md 沒有第 10 步"
assert_fixed 'git diff --stat' "$STEP10"
assert_fixed 'every file the task names' "$STEP10"
assert_fixed 'do not check the task off' "$STEP10"

# --- apply 第 1、10 步：刪除或取代測試檔時，每個舊 case 在 tasks.md 寫 去處：，勾 task 前核對 ---
STEP1="$FX/step1"; awk '/^\| 1 \|/' "$AP" > "$STEP1"
[ -s "$STEP1" ] || fail "skills/apply/SKILL.md 沒有第 1 步"
assert_fixed 'list every case in the old file' "$STEP1"
assert_fixed '`去處：<old file>::<case> → <new file>::<case>`' "$STEP1"
assert_fixed '`去處：<old file>::<case> → 刻意移除：<reason>`' "$STEP1"
assert_fixed '刻意移除 without a reason is not a destination' "$STEP1"
assert_fixed 'A case removed from a test file that stays needs no 去處 line' "$STEP1"
assert_fixed 'or the task says it replaces one' "$STEP10"
assert_fixed 'every case of that file has a 去處 line' "$STEP10"
assert_fixed 'every case it moved is in the new file' "$STEP10"
assert_fixed 'when either fails, do not check the task off' "$STEP10"
assert_fixed 'deletes, renames or replaces a test file' "$STEP1"
assert_fixed 'A test file here is one that holds test cases; helpers and fixtures are not' "$STEP1"
assert_fixed 'git diff --name-status -M <base>' "$STEP10"
assert_fixed '`<base>` is `git merge-base HEAD <remote>/main`' "$STEP10"
assert_fixed 'committed, staged and unstaged deletions and renames included' "$STEP10"
assert_fixed '`<remote>` is the primary remote `/opsx-workflow:pr` step 1 picks' "$STEP10"
assert_fixed 'run `git fetch <remote> main` first' "$STEP10"
assert_fixed 'a `D` or `R` line for a test file' "$STEP10"
assert_fixed 'under the task that deleted, renamed or replaced it' "$STEP10"
if grep -qF 'git diff --name-status -M HEAD' "$STEP10"; then fail "第 10 步還在跟 HEAD 比，已 commit 的刪除看不到"; fi

# --- review：合併 base 分支後的確認 pass，寫 確認: <sha>、不算一輪 ---
RV="$OPSX_ROOT/skills/review/SKILL.md"
assert_fixed 'Base-merge confirm pass' "$RV"
assert_fixed 'merged the base branch' "$RV"
assert_fixed 'does not count as a round' "$RV"
assert_fixed 'first-parent' "$RV"

# --- board-driven-automation/subs/plan-skill-text specs/skill-step-guards：tdd 紅燈時點 ---
grep -E '^4\. \*\*Run the new test before fixing' "$OPSX_ROOT/skills/tdd/SKILL.md" > "$FX/tdd4"
for k in 'before the edit that turns that case green' 'WIP commit or save a patch' 'never revert the working files' '沒看到紅'; do assert_fixed "$k" "$FX/tdd4"; done

# --- grill-honor-inbox-rulings specs/skill-step-guards：tdd 的過濾條件要有它必須排除的案例 ---
awk '/^## Guardrails/{on=1;next} on && /^## /{on=0} on' "$OPSX_ROOT/skills/tdd/SKILL.md" > "$FX/tdd-guard"
for k in 'filter, allowlist or skip condition' 'at least one test input it must exclude' 'delete the condition for a moment' 'that case turns red, then restore it' 'only inputs the condition lets through proves nothing'; do assert_fixed "$k" "$FX/tdd-guard"; done
assert_fixed 'Before you delete it, make a WIP commit or save a patch of your work, as step 4 does; when you can do neither, do not delete the condition: report 沒看到紅 and why.' "$FX/tdd-guard"
assert_fixed 'When the case stays green, change the test until it turns red; when you cannot, report that the condition is not tested.' "$FX/tdd-guard"
assert_fixed 'Every filter, allowlist or skip condition the task adds or changes needs at least one test input it must exclude.' "$FX/tdd-guard"
assert_fixed 'then restore it and run the test again to see it green.' "$FX/tdd-guard"

# --- open-tasks-hidden-by-mr D11：文字契約測試的紅只證明句子有釘住，行為證據另外報（步驟 4 與 Final Response 兩處）---
TC='A test that greps a sentence out of a skill or doc is a text contract: its red run proves only that the sentence is pinned, not that any agent behaves that way.'
assert_fixed "$TC" "$FX/tdd4"
assert_fixed 'The red run counts only when it happens before the first implementation edit.' "$FX/tdd4"
awk '/^## Final Response/{on=1;next} on && /^## /{on=0} on' "$OPSX_ROOT/skills/tdd/SKILL.md" > "$FX/tdd-final"
assert_fixed 'Report a text contract test apart from behavior evidence (a real run or an eval); when there is no behavior evidence, say so.' "$FX/tdd-final"

# --- specs/slug-archive-unique：四處建殼都先查歸檔；只含 slug 的歸檔不算占用 ---
awk '/^2\. Otherwise/{on=1} on && /^3\. /{on=0} on' "$OPSX_ROOT/skills/audit/SKILL.md" > "$FX/arch-audit"
awk '/^### 4\. Open the change/{on=1;next} on && /^#/{on=0} on' "$OPSX_ROOT/skills/deepen/SKILL.md" > "$FX/arch-deepen"
grep -E '^2\. Each new main change' "$OPSX_ROOT/skills/explore/SKILL.md" > "$FX/arch-explore"
awk '/^### 2\. Create the change directory/{on=1;next} on && /^### /{on=0} on' "$OPSX_ROOT/skills/propose/SKILL.md" > "$FX/arch-propose"
for f in audit deepen explore propose; do
  python3 -I - "$FX/arch-$f" <<'PY' || fail "skills/$f 建殼前要先查 changes/archive/<YYYY-MM-DD>-<slug>，且只含 slug 的歸檔不算占用"
import sys
t = open(sys.argv[1], encoding="utf-8").read()
a, n = t.find("changes/archive/<YYYY-MM-DD>-<slug>"), t.find("openspec new change")
if a < 0 or n < 0 or a > n or "a name that only contains `<slug>` does not count" not in t:
    sys.exit(1)
PY
done
echo "skill-step-guards ok"
