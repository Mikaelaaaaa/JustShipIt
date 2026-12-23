#!/usr/bin/env bash
# archive 4b：opsx late 判斷不出來（退出 2）時交協調者代跑，代跑仍退出 2 交使用者。
# 驗收：openspec/changes/reflect-skill-rules/subs/archive-pr-todo-rules/specs/merged-late-commits/spec.md「判斷不出來時交協調者代跑」
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
SK="$OPSX_ROOT/skills/archive/SKILL.md"
assert_file "$SK"
assert_fixed() { grep -qF -- "$1" "$2" || fail "'$1' not in $(basename "$2")"; }
S4B="$FX/s4b"; awk 'index($0,"### 4b.")==1{on=1;print;next} on && /^### /{on=0} on' "$SK" > "$S4B"
[ -s "$S4B" ] || fail "archive 少步驟 4b"

# 第一次退出 2 交協調者（正例）
assert_fixed 'Exit 2: it could not tell (the message names the missing field), usually because the sandbox cannot reach the forge. Write a `type: decision` gate with `needs: run` and `by: coordinator` whose 建議 is the full command `opsx late <name>`, and stop: do not archive, do not touch the workplan.' "$S4B"
# 代跑還是退出 2 交使用者（反例）
assert_fixed 'When the coordinator pastes the result back, handle exit 0 and exit 1 as above; when it is exit 2 again, write a new gate without `by: coordinator`, for the user, and stop.' "$S4B"
# 舊的「顯示後停下」不留
! grep -qF 'Exit 2: it could not tell (the message names the missing field); show it and stop.' "$S4B" || fail "退出 2 不能只顯示後停下"
