#!/usr/bin/env bash
# archive 4b：每次歸檔都重跑 opsx late；判斷不出來（退出 2）時交協調者代跑，gate id 帶分支 head，答案仍判斷不出來時開新 id 的 gate 給使用者。
# 驗收：openspec/changes/reflect-skill-rules/subs/archive-pr-todo-rules/specs/merged-late-commits/spec.md「判斷不出來時交協調者代跑」
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
SK="$OPSX_ROOT/skills/archive/SKILL.md"
assert_file "$SK"
assert_fixed() { grep -qF -- "$1" "$2" || fail "'$1' not in $(basename "$2")"; }
S4B="$FX/s4b"; awk 'index($0,"### 4b.")==1{on=1;print;next} on && /^### /{on=0} on' "$SK" > "$S4B"
[ -s "$S4B" ] || fail "archive 少步驟 4b"

# 每次都重跑，舊答案不蓋過新結果
assert_fixed 'Run `opsx late <name>` on every archive attempt, even when an earlier gate about it is answered: commits may have been pushed, acked or brought into main since, and only a fresh run sees that.' "$S4B"
! grep -qF 'without running `opsx late` again' "$S4B" || fail "不能再跳過重跑 opsx late"
# gate id 帶分支 head，分支多了 commit 舊答案就不算
assert_fixed '`<sha7>` is the first 7 characters of `git rev-parse <remote>/<branch>` after `git fetch <remote> <branch>`, so a commit pushed to the branch later starts from fresh gates.' "$S4B"
assert_fixed 'Otherwise (there is no such gate, or its answer gives no exit code), do not use any other answered `late-check-` gate: write a new `type: decision` gate with the id `late-check-<name>-fetch-<n>`' "$S4B"
! grep -qF 'git rev-parse <branch>`, so' "$S4B" || fail "sha7 不能取本機分支 head"
# fetch 失敗先找既有的 fetch 題（D36）
assert_fixed 'When that fetch fails, look for the `late-check-<name>-fetch-<n>` gate with the largest `<n>` that has no `用過:` line.' "$S4B"
assert_fixed 'Otherwise, while that fetch gate is open, write no new gate and stop; when it is answered with exit 0, continue; with exit 1, show it and stop.' "$S4B"
# fetch 失敗那條路的答覆只算一次（D49）
assert_fixed 'An answer on this path holds for one archive attempt only: once you act on it, add the line `用過: <date>` under that `late-check-<name>-fetch-<n>` gate, so the next failed fetch opens a new one.' "$S4B"
! grep -qF 'late-check-<name>-fetch-archive' "$S4B" || fail "不查就歸檔題的 id 要帶 <n>"
# 開 fetch-<n>-archive 不算照答覆做完，那題答了才標用過（D58）
assert_fixed 'Opening the `late-check-<name>-fetch-<n>-archive` gate is not acting on the exit-2 answer: add `用過:` only after that gate is answered and you have archived or stopped as it says.' "$S4B"
# -user 答覆沒有退出碼時開題補上（D52）
assert_fixed 'When a `-user` answer gives no exit code, write a new gate with the id `late-check-<name>-<sha7>-user-<n>`, `<n>` one more than the largest such number in gates.md, that asks for the exit code, and stop; read the `-user-<n>` gate with the largest `<n>` in place of `-user`, by the same rules.' "$S4B"
! grep -qF 'any other answer stops without archiving' "$S4B" || fail "-user 答覆沒有退出碼時不能只停下不開題"
# 算出 sha7 之後才找 -archive 題（D37、D46）
assert_fixed 'Run that fetch first. Once it succeeds and `<sha7>` is known, look for `## late-check-<name>-<sha7>-archive` before anything else: when it is answered, archive or stop as its answer says; while it is open, stop.' "$S4B"
! grep -qF 'Before anything else on exit 2, look for `## late-check-<name>-<sha7>-archive`' "$S4B" || fail "-archive 題不能在算出 sha7 之前找"
# fetch 題也判斷不出來就問要不要不查就歸檔（D44）
assert_fixed 'When it has a `late-check-<name>-fetch-<n>-archive` gate, read that one instead: when it is answered, archive or stop as its answer says; while it is open, stop.' "$S4B"
assert_fixed 'When it is answered with exit 2, write a `type: decision` gate with the id `late-check-<name>-fetch-<n>-archive`, the same `<n>`, that asks whether to archive without the late-commit check, and stop.' "$S4B"
# -user 也退出 2 時問要不要不查就歸檔（D33）
assert_fixed 'When `late-check-<name>-<sha7>-user` is answered with exit 2 again, write a `type: decision` gate with the id `late-check-<name>-<sha7>-archive` that asks whether to archive without the late-commit check, and archive only when its answer says so.' "$S4B"
# 兩種 -archive 題只等使用者答（D69）
assert_fixed 'Both `-archive` gates, `late-check-<name>-<sha7>-archive` and `late-check-<name>-fetch-<n>-archive`, have no `建議:` line, no `(Recommended)` option and no `by: coordinator` line: archiving without the late-commit check lets through commits nobody has looked at, so only the user answers them, as with `-user`.' "$S4B"
# 第一次退出 2 交協調者（正例）
assert_fixed 'When there is neither, write a `type: decision` gate with the id `late-check-<name>-<sha7>`, `needs: run` and `by: coordinator` whose 建議 is the full command `opsx late <name>`, and stop: do not archive, do not touch the workplan.' "$S4B"
# 開著就不再開
assert_fixed 'When the gate it finds is still open, write no new gate and stop.' "$S4B"
# 答了：照退出碼處理；仍是退出 2 或沒有退出碼就開新 id 的 gate 給使用者（反例）
assert_fixed 'When `late-check-<name>-<sha7>` is answered with exit 0, continue; with exit 1, show it and stop.' "$S4B"
# 「退出 1」的答案只用一次（D61）
assert_fixed 'An exit-1 answer on any `late-check-` gate holds for one archive attempt only: after you show it and stop, add `用過: <date>` under that gate. A gate with a `用過:` line counts as absent: the next attempt writes a new gate with that id plus `-<n>`, `<n>` one more than the largest such number in gates.md, and reads the one with the largest `<n>` in its place by the same rules.' "$S4B"
# 退出 1 的答案之後使用者用 ack 處理、head 沒變：照 opsx late 的判法（bin/lib/late.py 的 late-<sha7> 答了就算 acked）當退出 0，不再為同一個 head 開題（R20.1）
assert_fixed 'Before you show an exit-1 answer and stop, read the `<sha7>` on its `late <N> <sha7> <branch>` line: when gates.md has an answered `## late-<sha7>` gate, the user acked those commits, the same check `opsx late` makes, so treat the answer as exit 0 and continue, and add no `用過:` line.' "$S4B"
assert_fixed 'When its answer carries exit 2 again, or no exit code, write a new `type: decision` gate with the id `late-check-<name>-<sha7>-user` and `needs: run` but no `by: coordinator`, saying the forge cannot be reached from the sandbox or by the coordinator, with the full command as its 建議, and stop; do not read the old answer again.' "$S4B"
assert_fixed 'When `late-check-<name>-<sha7>-user` is answered, handle its exit code the same way.' "$S4B"
# 舊的寫法不留
! grep -qF 'never open a second gate yourself' "$S4B" || fail "答案仍是退出 2 時要開新 id 的 gate 給使用者"
! grep -qF 'Exit 2: it could not tell (the message names the missing field); show it and stop.' "$S4B" || fail "退出 2 不能只顯示後停下"
# 先找使用者那個 gate，再找協調者那個
order="$(awk '{ i = index($0, "look in gates.md for `## late-check-<name>-<sha7>-user`"); j = index($0, "then for `## late-check-<name>-<sha7>`"); print (i > 0 && j > 0 && i < j) ? "yes" : "no" }' "$S4B" | grep -c yes)"
[ "$order" -ge 1 ] || fail "要先找 -user 的 gate、再找協調者的 gate"
