#!/usr/bin/env bash
# archive 4b：opsx late 判斷不出來（退出 2）時交協調者代跑，gate 用固定 id，下一次先找它；協調者跑不過時 gate 轉給使用者，archive 不開第二個。
# 驗收：openspec/changes/reflect-skill-rules/subs/archive-pr-todo-rules/specs/merged-late-commits/spec.md「判斷不出來時交協調者代跑」
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
SK="$OPSX_ROOT/skills/archive/SKILL.md"
assert_file "$SK"
assert_fixed() { grep -qF -- "$1" "$2" || fail "'$1' not in $(basename "$2")"; }
S4B="$FX/s4b"; awk 'index($0,"### 4b.")==1{on=1;print;next} on && /^### /{on=0} on' "$SK" > "$S4B"
[ -s "$S4B" ] || fail "archive 少步驟 4b"

# 跑之前先找固定 id 的 gate
assert_fixed 'Before you run `opsx late <name>`, look in gates.md for the gate `## late-check-<name>`.' "$S4B"
assert_fixed 'When it is answered, take the exit code from its answer and handle it as below, without running `opsx late` again.' "$S4B"
assert_fixed 'When it is still open, write no new gate and stop.' "$S4B"
# 第一次退出 2 交協調者（正例）
assert_fixed 'Exit 2: it could not tell (the message names the missing field), usually because the sandbox cannot reach the forge. Write a `type: decision` gate with the id `late-check-<name>`, `needs: run` and `by: coordinator` whose 建議 is the full command `opsx late <name>`, and stop: do not archive, do not touch the workplan.' "$S4B"
# 代跑還是退出 2 交使用者（反例）：轉給使用者是協調者做的，archive 照答案的退出碼處理、不開第二個 gate
assert_fixed 'When the coordinator'"'"'s run exits non-zero, it deletes the gate'"'"'s `by: coordinator` line and the same gate waits for the user (`../lead/SKILL.md` duty 2), so the answer may come from either: handle whatever exit code it carries by the rules here, and never open a second gate yourself.' "$S4B"
assert_fixed 'An answer that carries exit 2 again means that run could not tell either: show it and stop, without archiving.' "$S4B"
# 舊的寫法不留：自己再開不帶 by: coordinator 的 gate、或退出 2 只顯示後停下
! grep -qF 'write a new gate without `by: coordinator`' "$S4B" || fail "archive 不自己開第二個 gate"
! grep -qF 'Exit 2: it could not tell (the message names the missing field); show it and stop.' "$S4B" || fail "退出 2 不能只顯示後停下"
# 找 gate 的句子在跑 opsx late 的規則之前
order="$(awk '{ i = index($0, "look in gates.md for the gate `## late-check-<name>`"); j = index($0, "Exit 0 ("); print (i > 0 && j > 0 && i < j) ? "yes" : "no" }' "$S4B" | grep -c yes)"
[ "$order" -ge 1 ] || fail "要先找 gate、再照退出碼處理"
