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
assert_fixed 'Run it on `<remote>/main` itself, not on the merge base: follow every stash and restore step of the Test agent section of `../apply/SKILL.md` (the detached-HEAD check, `git stash push -u -m <unique tag>`, finding the entry'"'"'s SHA by that tag, `git stash apply <sha>`, and dropping the entry by its tag only after the changes are back), and change only what it checks out: `<remote>/main`. A file whose error text only looks like one seen on main does not count as `main 也紅`.' "$S6B"
! grep -qF 'runs a guard on the base (stash, check out the base' "$S6B" || fail "不能再寫成 check out the base，會被讀成 merge-base"
! grep -qF 'only its stash and restore steps (stash, check out' "$S6B" || fail "不能只列簡化的 stash 步驟，會漏掉 tag 與 drop"
assert_before "$S6B" 'Run each other red file once more on `<remote>/main` alone.' 'Run it on `<remote>/main` itself, not on the merge base' "在 main 上跑的做法要接在 Run each other red file 那句之後"

# 在 main 上跑不了時開 gate 給使用者（正例與反例），gate 用固定 id，不交協調者
assert_fixed 'When it cannot run here (this is not the card'"'"'s own worktree, or a git step fails), write a `type: decision` gate with the id `main-red-<sha7>` and `needs: run`, without `by: coordinator`: the coordinator would run it in this card'"'"'s worktree, which is on the branch, and it hands any non-zero exit to the user anyway.' "$S6B"
assert_fixed 'Its 建議 runs the file in a checkout made with `git worktree add --detach <scratch dir> <remote>/main` and asks that the answer name the commit it ran on and give the exit code and the output.' "$S6B"
assert_fixed 'Do not list that file as `main 也紅` until the answer comes back. An answer that ran on `<remote>/main` and exited non-zero makes it `main 也紅`; one that exited 0 makes it this card'"'"'s failure.' "$S6B"
assert_fixed 'When it can run here, run it yourself and write no gate.' "$S6B"
! grep -qF 'gate with the id `main-red-<sha7>`, `needs: run` and `by: coordinator`' "$S6B" || fail "main-red gate 不能交協調者"
# 有補問題時讀號碼最大的那題（D38）
assert_fixed 'When gates.md also has `## main-red-<sha7>-<n>` gates, read the one with the largest `<n>` in place of `main-red-<sha7>`, by the same open and answered rules.' "$S6B"
# pending 也不寫可合併結論（D45）
assert_fixed 'The result is a merge condition: while the suite is still running, while the line is a `全套：pending` line, or while it holds a failure of this card'"'"'s own, write no mergeable verdict.' "$S6B"
# 答覆的 commit 要等於現在的 main（D50）
assert_fixed 'An answer whose commit is not the first 7 characters of `git rev-parse <remote>/main` after `git fetch <remote> main` counts for neither too: write a new gate with the id `main-red-<sha7>-<n>` that asks to run the file again on that commit.' "$S6B"
# 答案沒附 commit 或退出碼不採信（D34）
assert_fixed 'An answer that names no commit, or gives no exit code, counts for neither: do not list the file as `main 也紅`, and write a new gate with the id `main-red-<sha7>-<n>` that asks for the missing commit or exit code.' "$S6B"
# 開著時不重跑全套
assert_fixed 'Before running the suite, look in gates.md for the gate `## main-red-<sha7>` of this head.' "$S6B"
assert_fixed 'While it is open, write `全套：pending（等 main 比對：<file>, …；pass=<n> fail=<m>） · <sha7>` under `## MR`, with the counts of the run that opened it, and do not run the suite again.' "$S6B"
assert_fixed 'Once it is answered, take the result of each file from its answer and write the `全套：` line from those counts, without running the suite again.' "$S6B"
assert_before "$S6B" 'look in gates.md for the gate `## main-red-<sha7>`' 'Otherwise (no such line' "找 gate 要在決定重跑全套之前"

# 每個新案例各自看過紅（正例與反例）
assert_fixed 'A case'"'"'s red run counts only when it happens before the edit that turns that case green.' "$T4"
! grep -qF 'The red run counts only when it happens before the first implementation edit.' "$T4" || fail "「第一次改實作前」跟每個案例各自看紅矛盾"
assert_fixed 'In a test file that stops at its first failing assertion, one red run proves only the first case that fails, so every new case, and every new row of a table test, needs its own red.' "$T4"
assert_fixed 'Make the case before it green and run again, or break for a moment the line that row guards; a row you can do neither for is reported 沒看到紅.' "$T4"
