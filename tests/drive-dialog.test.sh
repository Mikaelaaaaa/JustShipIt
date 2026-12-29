#!/usr/bin/env bash
# pane 停在 Claude Code 的信任或權限對話框時，drive 寫 dialog-<n>（needs: run、pane id），不寫 drive-<站>-<n>。
# 驗收：openspec/changes/me-20261117-1421-3/specs/opsx-drive/spec.md
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
FAKES="$OPSX_ROOT/tests/fakes"; mkdir -p "$FX/fakebin"
for f in herdr glab; do printf '#!/usr/bin/env bash\nexec bash "%s/%s" "$@"\n' "$FAKES" "$f" > "$FX/fakebin/$f"; chmod +x "$FX/fakebin/$f"; done
export PATH="$FX/fakebin:$PATH"
export OPSX_FAKE_LOG="$FX/herdr.log"; : > "$OPSX_FAKE_LOG"
export OPSX_DRIVE_POLL=0 OPSX_DRIVE_MAX=20

R="$(mk_repo Acmecorp-CS)"; C="$R/openspec/changes/retry-backoff"; mkdir -p "$C" "$OPSX_STATE_DIR"
KL="$FX/kick.log"; : > "$KL"
cat > "$FX/fakebin/opsx" <<EOF
#!/usr/bin/env bash
if [ "\$1" = coordinate ]; then OPSX_FAKE_LOG="$KL" exec bash "$FAKES/opsx" "\$@"; fi
exec bash "$OPSX_ROOT/bin/opsx" "\$@"
EOF
chmod +x "$FX/fakebin/opsx"
printf 'schema: opsx\nkind: bug-fix\n' > "$C/.openspec.yaml"
reset() {
  printf '## 1\n\n- [ ] 1.1 a\n  - 驗收：R1\n  - 測試：t.py\n' > "$C/tasks.md"; rm -f "$C/gates.md" "$C/status.json" "$C/report.md"
  printf '{"Acmecorp-CS/retry-backoff":{"mode":"drive","pane":"w1:p7","grants":[]}}' > "$OPSX_STATE_DIR/dispatch.json"
  : > "$OPSX_FAKE_LOG"; : > "$KL"; : > "$FX/perr"; : > "$FX/werr"
}
# 假 agent 收到指令不動；drive 等 agent 開工時把卡從 dispatch.json 拿掉，drive 就結束
: > "$FX/noop.sh"; export OPSX_TEST_ON_PROMPT="$FX/noop.sh" OPSX_TEST_PROMPT_ERR="$FX/perr" OPSX_TEST_WAIT_ERR="$FX/werr"
cat > "$FX/on_wait.sh" <<EOF
case "\$*" in *"--until working"*) printf '{}' > "$OPSX_STATE_DIR/dispatch.json" ;; esac
EOF
export OPSX_TEST_ON_WAIT="$FX/on_wait.sh"
TRUST=$'Adding a new directory: /Users/me/.local/state/opsx\nThis session hasn\'t worked here before. Is this a directory you created or one you trust?\n❯ No, exit\n  Yes, add it\n\nEsc to exit · To add it, press ↓ to Yes, then Enter (your text is kept)\n'
PERM_FOOT=$'\n❯ 1. Yes\n  2. No\n\nEsc to cancel'

gate_block() { awk -v id="## $1" '/^## /{on = ($0 == id)} on' "$C/gates.md"; }

# 認得的畫面：Examples 一般場景與邊界場景每一列
row() { # <畫面文字> <gate id 或 無> <種類 或 無>
  reset; export OPSX_TEST_PANE_TEXT="$1"
  out="$(opsx drive retry-backoff --repo "$R" 2>&1)"; assert_eq "$?" 0 "drive rc（$1）: ${out}"
  if [ "$2" = 無 ]; then assert_no_file "$C/gates.md"; return; fi
  assert_grep "^## $2\$" "$C/gates.md"
  case "$2" in
    dialog-*)
      assert_not_grep '^## drive-' "$C/gates.md"
      gate_block "$2" | grep -q '^needs: run$' || fail "$2 要有 needs: run: $(cat "$C/gates.md")"
      gate_block "$2" | grep -q '^status: open$' || fail "$2 要 open: $(cat "$C/gates.md")"
      gate_block "$2" | grep '^問題:' | grep -qF "w1:p7" || fail "問題要有 pane id: $(cat "$C/gates.md")"
      gate_block "$2" | grep '^問題:' | grep -qF "$3" || fail "問題要有種類 $3（$1）: $(cat "$C/gates.md")"
      # needs: run 的題，看板把建議欄原樣當成「在終端機跑這行」顯示（collect.sh 的 recommended 就是建議欄），不畫選項
      gate_block "$2" | grep -qx '建議: 到 pane w1:p7 按 Yes' || fail "建議只寫動作: $(cat "$C/gates.md")"
      gate_block "$2" | grep '^問題:' | grep -qF "打任一字送出" || fail "問題要說按完 Yes 打任一字回題: $(cat "$C/gates.md")"
      gate_block "$2" | grep '^選項:' | grep -qF '|' && fail "dialog gate 只留一個選項（drive 不讀它的答案）: $(cat "$C/gates.md")"
      assert_grep 'opsx coordinate --kick' "$KL" ;;
    *) assert_not_grep '^## dialog-' "$C/gates.md" ;;
  esac
}
row "$TRUST" dialog-1 信任
row "Do you trust this folder?${PERM_FOOT}" dialog-1 信任
row $'This session hasn\'t worked here before. Is this a directory you created or one\nyou trust?\n❯ No, exit\n\nEsc to exit · To add it, press ↓ to Yes, then Enter (your text is kept)' dialog-1 信任
row $'Is this a directory you created or one you trust?\n❯ No, exit\n\nEsc to exit · To add it, press ↓ to Yes, then\nEnter (your text is kept)' dialog-1 信任
row "Do you want to proceed?${PERM_FOOT}" dialog-1 權限
row "Do you want to make this edit to tasks.md?${PERM_FOOT}" dialog-1 權限
row "one you trust? ... Do you want to proceed?${PERM_FOOT}" dialog-1 信任
row "I trust the tests now${PERM_FOOT}" drive-apply-1 無
row $'Do you want to proceed?\n\n> ' drive-apply-1 無
row $'grep: drive.sh: *"Do you want to proceed?"*|*"Esc to"*\n\n> ' drive-apply-1 無
row "pane 尾巴" drive-apply-1 無
row "1 shell still running" 無 無
# 送出後階段沒動時先判對話框：對話框裡的 diff 或指令帶錯誤、背景字樣也不退避、不當背景工作
row $'Edit tasks.md\n- API Error: 529 overloaded\nDo you want to make this edit to tasks.md?'"${PERM_FOOT}" dialog-1 權限
row $'Bash(sleep 5; echo 1 shell still running)\nDo you want to proceed?'"${PERM_FOOT}" dialog-1 權限
reset; export OPSX_TEST_PANE_TEXT="API Error: 500"
out="$(opsx drive retry-backoff --repo "$R" 2>&1)"; assert_eq "$?" 0 "drive rc（只有 API Error）: ${out}"
assert_no_file "$C/gates.md"
printf '%s' "$out" | grep -q '退避' || fail "只有 API Error、沒有對話框底列要退避: $out"
# 對話框裡的 diff 含 rate_limit：不睡退避，寫 dialog-1
reset; export OPSX_TEST_PANE_TEXT=$'Edit drive.sh\n+ *rate_limit*) echo error ;;\nDo you want to make this edit to drive.sh?'"${PERM_FOOT}"
out="$(opsx drive retry-backoff --repo "$R" 2>&1)"; assert_eq "$?" 0 "drive rc（對話框含 rate_limit）: ${out}"
assert_grep '^## dialog-1$' "$C/gates.md"
printf '%s' "$out" | grep -q '退避' && fail "對話框裡的 rate_limit 不退避: $out"
# 背景工作分支也先判對話框：上一輪是背景工作，這一輪 pane 停在對話框
# 送出後兩次讀（判對話框、判背景）是背景工作，之後的讀是指令帶 still running 的權限對話框，不能再當背景工作等下去
reset; export OPSX_TEST_PANE_TEXT=$'Bash(sleep 5; echo 1 shell still running)\nDo you want to proceed?'"${PERM_FOOT}"
printf '1 shell still running\n' > "$FX/pane-bg"; : > "$FX/pane-bg.again"
printf 'case "$*" in *"--until working"*) [ -f "%s" ] || printf "{}" > "%s/dispatch.json" ;; esac\n' "$FX/pane-bg" "$OPSX_STATE_DIR" > "$FX/on_wait_bg.sh"
out="$(OPSX_TEST_PANE_ONCE="$FX/pane-bg" OPSX_TEST_ON_WAIT="$FX/on_wait_bg.sh" opsx drive retry-backoff --repo "$R" 2>&1)"; assert_eq "$?" 0 "drive rc（背景後對話框）: ${out}"
printf '%s' "$out" | grep -q '背景工作' || fail "第一輪要判成背景工作: $out"
assert_grep '^## dialog-1$' "$C/gates.md"
assert_not_grep '^## drive-' "$C/gates.md"

# dispatch.json 沒有 pane：讀不到畫面就判不出對話框，照舊寫 drive-apply-1
reset; export OPSX_TEST_PANE_TEXT="$TRUST"
printf '{"Acmecorp-CS/retry-backoff":{"mode":"drive","grants":[]}}' > "$OPSX_STATE_DIR/dispatch.json"
out="$(opsx drive retry-backoff --repo "$R" 2>&1)"; assert_eq "$?" 0 "drive 沒 pane rc: ${out}"
assert_grep '^## drive-apply-1$' "$C/gates.md"
assert_not_grep '^## dialog-' "$C/gates.md"

# dialog-1 答完（人按了 Yes）：drive 不結束，照常送這一站的指令
reset; export OPSX_TEST_PANE_TEXT="pane 尾巴"
printf '## dialog-1\ntype: decision\nneeds: run\nstatus: open\n' > "$C/gates.md"
cat > "$FX/on_wait_answer.sh" <<EOF
case "\$*" in *"--until working"*) printf '## dialog-1\ntype: decision\nneeds: run\nstatus: answered\nanswer: 已在 pane 按 Yes\n' > "$C/gates.md" ;; esac
EOF
printf 'printf "{}" > "%s/dispatch.json"\n' "$OPSX_STATE_DIR" > "$FX/on_prompt_stop.sh"
out="$(OPSX_TEST_ON_WAIT="$FX/on_wait_answer.sh" OPSX_TEST_ON_PROMPT="$FX/on_prompt_stop.sh" opsx drive retry-backoff --repo "$R" 2>&1)"; assert_eq "$?" 0 "drive 答完 rc: ${out}"
assert_grep '^agent prompt retry-backoff /opsx-workflow:apply retry-backoff --wait$' "$OPSX_FAKE_LOG"
# dialog-1 還開著的那輪只等 agent 開工，階段指令排在等待之後
assert_eq "$(grep -m1 -nE '^agent (prompt|wait retry-backoff --until working)' "$OPSX_FAKE_LOG" | cut -d' ' -f2)" "wait" "gate 開著時先等、不送: $(cat "$OPSX_FAKE_LOG")"

# 舊的 dialog-1 答過了：再遇到時寫 dialog-2
reset; export OPSX_TEST_PANE_TEXT="$TRUST"
printf '## dialog-1\ntype: decision\nneeds: run\nstatus: answered\nanswer: ok\n' > "$C/gates.md"
out="$(opsx drive retry-backoff --repo "$R" 2>&1)"; assert_eq "$?" 0 "drive rc: ${out}"
assert_grep '^## dialog-2$' "$C/gates.md"
gate_block dialog-2 | grep -q '^status: open$' || fail "dialog-2 要 open: $(cat "$C/gates.md")"

# 答過的 drive-apply-1 不影響 dialog 編號
reset; export OPSX_TEST_PANE_TEXT="$TRUST"
printf '## drive-apply-1\ntype: decision\nstatus: answered\nanswer: 重做\n' > "$C/gates.md"
out="$(opsx drive retry-backoff --repo "$R" 2>&1)"; assert_eq "$?" 0 "drive rc: ${out}"
assert_grep '^## dialog-1$' "$C/gates.md"

# herdr 對 prompt 回 agent_blocked、畫面是對話框：不寫 gate，交給協調者的通知，等 agent 回 working
reset; export OPSX_TEST_PANE_TEXT="$TRUST"; printf 'agent_blocked\n' > "$FX/perr"
out="$(opsx drive retry-backoff --repo "$R" 2>&1)"; assert_eq "$?" 0 "drive blocked rc: ${out}"
assert_no_file "$C/gates.md"
assert_grep 'opsx coordinate --kick' "$KL"
assert_grep 'agent wait retry-backoff --until working' "$OPSX_FAKE_LOG"

# drive 開 gate 跟 opsx answer 同時寫 gates.md：在鎖內追加，使用者的答案與新題都留著（正例）
reset; unset OPSX_TEST_PANE_TEXT; export OPSX_TEST_PANE_TEXT="pane 尾巴"
# g1 已答，drive 照常送站、卡住時開題；持有者照 opsx answer 的順序先讀、放鎖前整份寫回，鎖外追加的題會被蓋掉
printf '## g1\ntype: decision\nstatus: answered\nanswer: 舊題\n' > "$C/gates.md"
hold_gates_lock "$C/gates.md" 5 answer
out="$(opsx drive retry-backoff --repo "$R" 2>&1)"; assert_eq "$?" 0 "drive 撞上作答 rc: ${out}"
wait_gates_lock
grep -q '^## drive-apply-1$' "$C/gates.md" || fail "drive 撞上整份寫回也要留下 drive-apply-1：$(cat "$C/gates.md") ／ $out"
assert_grep '^## g1$' "$C/gates.md"

# 鎖一直被占：drive 不在鎖外寫，等下一次輪詢再開；鎖放掉後題照開（反例）
reset; export OPSX_TEST_PANE_TEXT="$TRUST" OPSX_GATES_LOCK_SECONDS=1
printf '## g1\ntype: decision\nstatus: answered\nanswer: 舊題\n' > "$C/gates.md"
hold_gates_lock "$C/gates.md" 60
opsx drive retry-backoff --repo "$R" > "$FX/drive-busy.out" 2>&1 &
drv=$!
n=0; until grep -q '鎖被占著' "$FX/drive-busy.out" || [ "$n" -ge 200 ]; do sleep 0.1; n=$((n + 1)); done
grep -q '鎖被占著' "$FX/drive-busy.out" || fail "鎖被占要說等下一次輪詢: $(cat "$FX/drive-busy.out")"
assert_not_grep '^## dialog-' "$C/gates.md"
release_gates_lock
wait "$drv" || fail "drive 鎖放掉後 rc: $(cat "$FX/drive-busy.out")"
assert_grep '^## dialog-1$' "$C/gates.md"

wait_gone() { # <pid> <最多幾個 0.1 秒>：程序在時限內結束回 0
  local n=0; while kill -0 "$1" 2>/dev/null && [ "$n" -lt "$2" ]; do sleep 0.1; n=$((n + 1)); done
  ! kill -0 "$1" 2>/dev/null
}
card_field() { python3 -I -c 'import json,sys; print(json.load(open(sys.argv[1])).get("Acmecorp-CS/retry-backoff", {}).get(sys.argv[2]) or "")' "$OPSX_STATE_DIR/dispatch.json" "$1"; }

# 等鎖重試時 opsx stop（TERM）停得掉：drive 幾秒內結束，鎖放掉後也不再往卡上寫題（反例）
reset; export OPSX_DRIVE_GATE_TRIES=100
printf '## g1\ntype: decision\nstatus: answered\nanswer: 舊題\n' > "$C/gates.md"
hold_gates_lock "$C/gates.md" 60
opsx drive retry-backoff --repo "$R" > "$FX/drive-term.out" 2>&1 &
drv=$!
n=0; until grep -q '鎖被占著' "$FX/drive-term.out" || [ "$n" -ge 200 ]; do sleep 0.1; n=$((n + 1)); done
kill -TERM "$drv"
wait_gone "$drv" 50 || fail "drive 等鎖時收到 TERM 要在 5 秒內結束: $(cat "$FX/drive-term.out")"
wait "$drv" 2>/dev/null || true
release_gates_lock
sleep 2
assert_not_grep '^## dialog-' "$C/gates.md"

# 等鎖時收到 TERM、卡上有待 relaunch：trap 裡撞鎖不睡覺，題沒寫成就留著 relaunch_pending（反例）
reset
printf '## g1\ntype: decision\nstatus: answered\nanswer: 舊題\n' > "$C/gates.md"
hold_gates_lock "$C/gates.md" 60
opsx drive retry-backoff --repo "$R" > "$FX/drive-pend.out" 2>&1 &
drv=$!
n=0; until grep -q '鎖被占著' "$FX/drive-pend.out" || [ "$n" -ge 200 ]; do sleep 0.1; n=$((n + 1)); done
python3 -I -c 'import json,sys; p=sys.argv[1]; d=json.load(open(p)); d["Acmecorp-CS/retry-backoff"]["relaunch_pending"]=True; json.dump(d, open(p, "w"))' "$OPSX_STATE_DIR/dispatch.json"
kill -TERM "$drv"
wait_gone "$drv" 50 || fail "trap 裡撞鎖不能睡: $(cat "$FX/drive-pend.out")"
wait "$drv" 2>/dev/null || true
assert_eq "$(card_field relaunch_pending)" True "relaunch 題沒寫成要留著 relaunch_pending: $(cat "$OPSX_STATE_DIR/dispatch.json")"
assert_not_grep '^## relaunch-failed-' "$C/gates.md"
# 題沒寫成時看板上沒有它，通知人一次（design D15）
assert_eq "$(grep -c '^notification show .*retry-backoff.*relaunch' "$OPSX_FAKE_LOG")" 1 "trap 裡 relaunch 題撞鎖要通知人一次: $(cat "$OPSX_FAKE_LOG")"
release_gates_lock

# 同上，但 trap 時 gates.md 是 symlink（鎖以外的原因寫不進去）：一樣通知人一次、記號留著（design D17）
reset
printf '## g1\ntype: decision\nstatus: answered\nanswer: 舊題\n' > "$C/gates.md"
hold_gates_lock "$C/gates.md" 60
# poll 拉長：鎖放掉後 drive 還在睡，TERM 落在睡覺時，trap 才是第一個碰到 symlink 的寫入者
OPSX_DRIVE_POLL=30 opsx drive retry-backoff --repo "$R" > "$FX/drive-sym.out" 2>&1 &
drv=$!
n=0; until grep -q '鎖被占著' "$FX/drive-sym.out" || [ "$n" -ge 200 ]; do sleep 0.1; n=$((n + 1)); done
python3 -I -c 'import json,sys; p=sys.argv[1]; d=json.load(open(p)); d["Acmecorp-CS/retry-backoff"]["relaunch_pending"]=True; json.dump(d, open(p, "w"))' "$OPSX_STATE_DIR/dispatch.json"
rm -f "$C/gates.md"; ln -s "$FX/nowhere-gates" "$C/gates.md"
release_gates_lock
kill -TERM "$drv"
wait_gone "$drv" 50 || fail "trap 裡寫不進去不能睡: $(cat "$FX/drive-sym.out")"
wait "$drv" 2>/dev/null || true
assert_eq "$(card_field relaunch_pending)" True "relaunch 題寫不進去要留著 relaunch_pending: $(cat "$OPSX_STATE_DIR/dispatch.json")"
[ ! -e "$FX/nowhere-gates" ] || fail "不能經 symlink 寫: $(cat "$FX/nowhere-gates")"
assert_eq "$(grep -c '^notification show .*retry-backoff.*relaunch' "$OPSX_FAKE_LOG")" 1 "trap 裡 relaunch 題寫不進去要通知人一次: $(cat "$OPSX_FAKE_LOG") $(cat "$FX/drive-sym.out")"
rm -f "$C/gates.md"
unset OPSX_DRIVE_GATE_TRIES

# 鎖一直被占：重試到上限（3 次）就停下 drive、通知人，不無聲一直重試（design D10）
reset
printf '## g1\ntype: decision\nstatus: answered\nanswer: 舊題\n' > "$C/gates.md"
hold_gates_lock "$C/gates.md" 60
out="$(opsx drive retry-backoff --repo "$R" 2>&1)"; assert_eq "$?" 0 "drive 撞鎖到上限 rc: ${out}"
printf '%s' "$out" | grep -q '試了 3 次' || fail "撞鎖到上限要說試了幾次: $out"
assert_grep '^notification show .*retry-backoff' "$OPSX_FAKE_LOG"
assert_not_grep '^## dialog-' "$C/gates.md"
card_field drive_ended | grep -q '鎖' || fail "drive_ended 要記撞鎖停下: $(cat "$OPSX_STATE_DIR/dispatch.json")"
release_gates_lock
unset OPSX_GATES_LOCK_SECONDS

# gaterule：dialog-1 是要人跑的題，drive-apply-1 仍是卡住題
got="$(python3 -I -c 'import sys; sys.path.insert(0, sys.argv[1]); import gaterule
w = {"gate_id": "dialog-1", "needs": "run", "type": "等待決定", "mode": "autopilot"}
s = {"gate_id": "drive-apply-1", "needs": None, "type": "等待決定", "mode": "autopilot"}
print(gaterule.decide(w), gaterule.decide(s))' "$OPSX_ROOT/bin/lib")"
assert_eq "$got" "('human', 'run') ('human', 'stuck')" "gaterule 判斷"
echo "drive-dialog ok"
