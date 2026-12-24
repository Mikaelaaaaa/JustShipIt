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
# main 的測試放到分支版守衛上跑（D28），只用允許清單裡的指令；換回失敗就停下不 commit（D26）
assert_fixed 'Run main'"'"'s test files for the guard against the branch'"'"'s guard, not the branch'"'"'s tests against main'"'"'s guard: a case main'"'"'s tests expect blocked that fails on the branch is a regression, and the branch'"'"'s own tests never hold such a case. Do not apply the Test agent section'"'"'s rule that a change to the guard file runs no base: here the guard file is what changed.' "$ROW9"
assert_fixed 'First stage the branch'"'"'s versions of those test files with `git add <test file>`, so the index keeps them. Then write main'"'"'s version over each working file with the Write tool, using what `git show <remote>/main:<test file>` prints (not `git checkout <remote>/main --`, which also overwrites the index), run them, and put the branch'"'"'s versions back with `git checkout -- <test file>`, which copies them from the index. Check that `git diff --stat` and `git diff --cached --stat` show what they showed right after that `git add`.' "$ROW9"
assert_fixed 'Feed each new spelling next to the fix to both versions one by one and compare the two results; a spelling in no test file has no other way to be compared.' "$ROW9"
# 寫明怎麼取 main 版守門、跑不了要說（D60）
assert_fixed 'Get main'"'"'s version of the guard with `git show <remote>/main:<guard file>`, write it into the scratch directory with the Write tool and feed the spellings to it there; when it cannot run there, say in the reply that those spellings were not compared.' "$ROW9"
assert_fixed 'When the branch'"'"'s versions do not come back, run `git checkout -- <test file>` once more; when they still do not, stop: do not commit, say in the reply that the two versions were not compared, and write a `type: decision` gate that names each file and what `git diff --stat` shows.' "$ROW9"
! grep -qF 'git stash create' "$ROW9" || fail "git stash create 不在 autopilot 允許清單，第 9 列不能用"
! grep -qF 'git restore' "$ROW9" || fail "git restore 不在 autopilot 允許清單，第 9 列不能用"
! grep -qF 'Run the main version the way the Test agent section runs a guard on the base' "$ROW9" || fail "第 9 列不能再指向 Test agent 的 base 做法"
# task 本來就要放行的輸入不算退步（正例與反例）
assert_fixed 'An input the task'"'"'s `驗收：` says it now lets through, which main blocks by mistake, is not a regression; list those inputs in the reply.' "$ROW9"
# opsx check：Must-fix 候選留給 review，mr: 行開 gate 停下
assert_fixed 'A `Must-fix 候選` line is left for review Step 3.' "$LAST"
assert_fixed 'A line starting `workplan.yaml: mr:` gets the `type: decision` gate review Step 0 writes for it, and you stop until it is answered.' "$LAST"

# 同一條規則的另一份實作一起改
assert_fixed 'List any second implementation of the same rule or grammar (a Python parser and a shell regex for the same prefix, say) and change it in the same task, or say in the reply why it needs no change; when a grep finds none, say that you looked and found none.' "$ROW1"

# 欄位改了集合定義時找出舊欄位每個使用處
assert_fixed 'When a new field changes which things count as members of a set (which cards wait on you, say), grep every place that still reads the old field and switch them in the same task; a field that only adds data changes no set and needs no such grep.' "$ROW1"

# 交給 review 前先跑 opsx check
assert_fixed 'Before handing to review, run `opsx check <slug>` and fix every line it prints, then run it again until none of those is left.' "$LAST"
assert_fixed 'Sort the lines the way review Step 0 does: a 依據 line or a gate line is not apply'"'"'s to fix and does not stop the hand-over.' "$LAST"
assert_fixed 'A line starting `explore.md 步驟` sends the card to `/opsx-workflow:explore <slug>` instead of review.' "$LAST"
# 分支已刪或改名的守衛測試檔（D42）
assert_fixed 'A test file main has that the branch deleted or renamed has no branch version to stage: write main'"'"'s version to its path, `git add <test file>`, run it, remove it with `git rm -f <test file>`, and name each such file in the reply.' "$ROW9"
# 同一行兩輪修不掉就停（D40）
assert_fixed 'When the same line is still printed after two rounds of fixes, stop: write a `type: decision` gate that quotes the line and what you tried, and do not hand to review.' "$LAST"
! grep -qF 'neither stops the hand-over' "$LAST" || fail "交給別站的行不能再說不擋交接"
# 這一步要在交給 review 之前
a="$(grep -nF 'Before handing to review, run `opsx check' "$LAST" | head -1 | cut -d: -f1)"
b="$(grep -nF 'continue to `/opsx-workflow:review <slug>`' "$LAST" | head -1 | cut -d: -f1)"
[ -n "$a" ] && [ -n "$b" ] && [ "$a" -lt "$b" ] || fail "opsx check 要寫在交給 review 之前"

# 使用者核准的新 task 先寫成 D
assert_fixed 'A task the user approved that goes beyond the card'"'"'s Ds is written into design.md as a new D before review, numbered after its largest D, with the 理由 line `使用者 <日期> 核准` and a 依據 line naming where the approval was given; a rule you chose yourself is not written as a D and is left for the logic map to ask' "$ROW11"
assert_fixed 'A task the user approved here follows skeleton row 11'"'"'s rule for approved tasks.' "$BACK"
