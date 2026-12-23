#!/usr/bin/env bash
# babysit 6b 與 tdd 步驟 4：「main 也紅」與「新案例看過紅」要有實際跑過的證據。
# 驗收：openspec/changes/reflect-skill-rules/subs/run-on-main-rules/specs/red-on-main-proof/spec.md
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
BS="$OPSX_ROOT/skills/babysit/SKILL.md"; TDD="$OPSX_ROOT/skills/tdd/SKILL.md"
assert_file "$BS"; assert_file "$TDD"
assert_fixed() { grep -qF -- "$1" "$2" || fail "'$1' not in $(basename "$2")"; }
S6B="$FX/s6b"; awk '/^6b\. /{on=1} /^7\. /{on=0} on' "$BS" > "$S6B"
T4="$FX/t4"; grep -E '^4\. \*\*Run the new test before fixing' "$TDD" > "$T4"
for f in "$S6B" "$T4"; do [ -s "$f" ] || fail "section missing: $f"; done

# main 也紅要在 main 上實際跑過（正例與反例）
assert_fixed 'Run it on `<remote>/main` the way the Test agent section of `../apply/SKILL.md` runs a guard on the base (stash, check out the base, run, check the branch out again, apply the stash); a file whose error text only looks like one seen on main does not count as `main 也紅`.' "$S6B"
# 這句接在「Run each other red file once more」之後
a="$(grep -nF 'Run each other red file once more on `<remote>/main` alone.' "$S6B" | head -1 | cut -d: -f1)"
b="$(grep -nF 'the way the Test agent section of `../apply/SKILL.md` runs a guard on the base' "$S6B" | head -1 | cut -d: -f1)"
[ -n "$a" ] && [ -n "$b" ] && [ "$a" -le "$b" ] || fail "在 main 上跑的做法要接在 Run each other red file 那句之後"

# 在 main 上跑不了時交協調者代跑（正例與反例）
assert_fixed 'When it cannot run here (this is not the card'"'"'s own worktree, or a git step fails), write a `type: decision` gate with `needs: run` and `by: coordinator` whose 建議 is the full command on `<remote>/main`, and do not list that file as `main 也紅` until the answer comes back; when it can run, run it yourself and write no gate.' "$S6B"

# 每個新案例各自看過紅（Scenario Outline 的每一列與反例）
assert_fixed 'One red run proves only the first case that fails: a test file stops at its first failing assertion, so every new case, and every new row of a table test, needs its own red.' "$T4"
assert_fixed 'Make the case before it green and run again, or break for a moment the line that row guards; a row you can do neither for is reported 沒看到紅.' "$T4"
