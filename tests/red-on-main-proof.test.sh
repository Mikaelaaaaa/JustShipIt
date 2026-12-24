#!/usr/bin/env bash
# babysit 6b 與 tdd 步驟 4：「main 也紅」與「新案例看過紅」要有實際跑過的證據。
# 驗收：openspec/changes/reflect-skill-rules/subs/run-on-main-rules/specs/red-on-main-proof/spec.md
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
BS="$OPSX_ROOT/skills/babysit/SKILL.md"; TDD="$OPSX_ROOT/skills/tdd/SKILL.md"
assert_file "$BS"; assert_file "$TDD"
assert_fixed() { grep -qF -- "$1" "$2" || fail "'$1' not in $(basename "$2")"; }
# 同一行裡 $2 在 $3 之前
assert_before() { # assert_before <file> <先> <後> <訊息>
  local r; r="$(awk -v a="$2" -v b="$3" 'BEGIN{r="no"} { i = index($0, a); j = index($0, b); if (i > 0 && j > 0 && i < j) r="yes" } END{print r}' "$1")"
  assert_eq "$r" yes "$4"
}
S6B="$FX/s6b"; awk '/^6b\. /{on=1} /^7\. /{on=0} on' "$BS" > "$S6B"
T4="$FX/t4"; grep -E '^4\. \*\*Run the new test before fixing' "$TDD" > "$T4"
for f in "$S6B" "$T4"; do [ -s "$f" ] || fail "section missing: $f"; done

# main 也紅要在 main 上實際跑過（正例與反例）：checkout 的是 <remote>/main，不是 merge-base，只借用 stash 與還原
assert_fixed 'Run it on `<remote>/main` itself, not on the merge base: check out `<remote>/main`, and borrow from the Test agent section of `../apply/SKILL.md` only its stash and restore steps (stash, check out `<remote>/main`, run, check the branch out again, apply the stash); a file whose error text only looks like one seen on main does not count as `main 也紅`.' "$S6B"
! grep -qF 'runs a guard on the base (stash, check out the base' "$S6B" || fail "不能再寫成 check out the base，會被讀成 merge-base"
assert_before "$S6B" 'Run each other red file once more on `<remote>/main` alone.' 'Run it on `<remote>/main` itself, not on the merge base' "在 main 上跑的做法要接在 Run each other red file 那句之後"

# 在 main 上跑不了時交協調者代跑（正例與反例），gate 用固定 id
assert_fixed 'When it cannot run here (this is not the card'"'"'s own worktree, or a git step fails), write a `type: decision` gate with the id `main-red-<sha7>`, `needs: run` and `by: coordinator` whose 建議 is the full command on `<remote>/main`, and do not list that file as `main 也紅` until the answer comes back; when it can run, run it yourself and write no gate.' "$S6B"
# 開著時不重跑全套
assert_fixed 'Before running the suite, look in gates.md for the gate `## main-red-<sha7>` of this head. While it is open, write `全套：pending（等 main 比對：<file>, …；pass=<n> fail=<m>） · <sha7>` under `## MR`, with the counts of the run that opened it, and do not run the suite again.' "$S6B"
assert_fixed 'Once it is answered, take the result of each file from its answer and write the `全套：` line from those counts, without running the suite again.' "$S6B"
assert_before "$S6B" 'look in gates.md for the gate `## main-red-<sha7>`' 'Otherwise (no such line' "找 gate 要在決定重跑全套之前"

# 每個新案例各自看過紅（正例與反例）
assert_fixed 'A case'"'"'s red run counts only when it happens before the edit that turns that case green.' "$T4"
! grep -qF 'The red run counts only when it happens before the first implementation edit.' "$T4" || fail "「第一次改實作前」跟每個案例各自看紅矛盾"
assert_fixed 'In a test file that stops at its first failing assertion, one red run proves only the first case that fails, so every new case, and every new row of a table test, needs its own red.' "$T4"
assert_fixed 'Make the case before it green and run again, or break for a moment the line that row guards; a row you can do neither for is reported 沒看到紅.' "$T4"
