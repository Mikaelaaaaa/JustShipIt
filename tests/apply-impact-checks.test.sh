#!/usr/bin/env bash
# apply skill：動手前後多查的影響範圍、守衛退步與交接檢查。
# 驗收：openspec/changes/reflect-skill-rules/subs/apply-rules/specs/apply-impact-checks/spec.md
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
SK="$OPSX_ROOT/skills/apply/SKILL.md"
assert_file "$SK"
assert_fixed() { grep -qF -- "$1" "$2" || fail "'$1' not in $(basename "$2")"; }
ROW1="$FX/row1"; ROW9="$FX/row9"; ROW11="$FX/row11"; BACK="$FX/back"; LAST="$FX/last"
grep -E '^\| 1 \|' "$SK" > "$ROW1"; grep -E '^\| 9 \|' "$SK" > "$ROW9"; grep -E '^\| 11 \|' "$SK" > "$ROW11"
awk 'index($0,"## When review sent tasks back")==1{on=1;print;next} on && /^## /{on=0} on' "$SK" > "$BACK"
awk 'index($0,"## After the last change")==1{on=1;print;next} on && /^## /{on=0} on' "$SK" > "$LAST"
for f in "$ROW1" "$ROW9" "$ROW11" "$BACK" "$LAST"; do [ -s "$f" ] || fail "section missing: $f"; done

# 守衛改動要跟 main 比對放行結果（正例與反例）
assert_fixed 'When the task changes a guard, a parser or a permission check, run one list of inputs (this card'"'"'s test cases plus the new spellings next to the fix) through the main version and the branch version; every input main blocks and the branch lets through is this change'"'"'s regression, and the task is not checked off.' "$ROW9"
assert_fixed 'An input with the same result on both, or one only the branch blocks, is not a regression.' "$ROW9"
# 在 main 版守衛上跑分支的測試檔：只借 stash 與還原，不套「改了守衛檔不跑 base」（gate logic-map-undecided-r2）
assert_fixed 'Run the branch'"'"'s test files against the main version of the guard, not the base checkout of the Test agent section, and do not apply its rule that a change to the guard file runs no base: here the guard file is what changed.' "$ROW9"
assert_fixed 'Borrow only its idea of setting the work aside and restoring it: record the branch state with `git stash create` (it prints a commit and touches neither the tree nor the stash list; when it prints nothing, the branch version is `HEAD`), put the main version over each guard file with `git restore --source=<remote>/main --worktree -- <guard file>`, run the branch'"'"'s test files, then put the branch version back with `git restore --source=<that commit or HEAD> --worktree -- <guard file>` and check that `git diff --stat` shows what it showed before.' "$ROW9"
assert_fixed 'When any of that cannot run, or the restore does not bring the branch version back, say in the reply that the two versions were not compared, and write a `type: decision` gate with `needs: run` and `by: coordinator` for the steps that could not run.' "$ROW9"
! grep -qF 'Run the main version the way the Test agent section runs a guard on the base' "$ROW9" || fail "第 9 列不能再指向 Test agent 的 base 做法"
# task 本來就要放行的輸入不算退步（正例與反例）
assert_fixed 'An input the task'"'"'s `驗收：` says it now lets through, which main blocks by mistake, is not a regression; list those inputs in the reply.' "$ROW9"
# opsx check：Must-fix 候選留給 review，mr: 行開 gate 停下
assert_fixed 'A `Must-fix 候選` line is left for review Step 3. A line starting `workplan.yaml: mr:` gets the `type: decision` gate review Step 0 writes for it, and you stop until it is answered.' "$LAST"

# 同一條規則的另一份實作一起改
assert_fixed 'List any second implementation of the same rule or grammar (a Python parser and a shell regex for the same prefix, say) and change it in the same task, or say in the reply why it needs no change; when a grep finds none, say that you looked and found none.' "$ROW1"

# 欄位改了集合定義時找出舊欄位每個使用處
assert_fixed 'When a new field changes which things count as members of a set (which cards wait on you, say), grep every place that still reads the old field and switch them in the same task; a field that only adds data changes no set and needs no such grep.' "$ROW1"

# 交給 review 前先跑 opsx check
assert_fixed 'Before handing to review, run `opsx check <slug>` and fix every line it prints, then run it again until none of those is left.' "$LAST"
assert_fixed 'Sort the lines the way review Step 0 does: a 依據 line or a gate line is not apply'"'"'s to fix, and a line that step sends elsewhere (`explore.md 步驟`, `workplan.yaml: mr:`) goes where it sends it; neither stops the hand-over.' "$LAST"
# 這一步要在交給 review 之前
a="$(grep -nF 'Before handing to review, run `opsx check' "$LAST" | head -1 | cut -d: -f1)"
b="$(grep -nF 'continue to `/opsx-workflow:review <slug>`' "$LAST" | head -1 | cut -d: -f1)"
[ -n "$a" ] && [ -n "$b" ] && [ "$a" -lt "$b" ] || fail "opsx check 要寫在交給 review 之前"

# 使用者核准的新 task 先寫成 D
assert_fixed 'A task the user approved that goes beyond the card'"'"'s Ds is written into design.md as a new D before review, numbered after its largest D, with the 理由 line `使用者 <日期> 核准` and a 依據 line naming where the approval was given; a rule you chose yourself is not written as a D and is left for the logic map to ask' "$ROW11"
assert_fixed 'A task the user approved here follows skeleton row 11'"'"'s rule for approved tasks.' "$BACK"
