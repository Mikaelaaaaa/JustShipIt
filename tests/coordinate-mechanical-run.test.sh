#!/usr/bin/env bash
# coordinate 自己跑白名單形狀的 run 待辦：argv 比對、在卡的 worktree 背景跑、跑完照實 opsx answer；不在白名單的照舊交協調者 session。
# 驗收：openspec/changes/coordinator-channel-down-visible/subs/coordinate-runs-mechanical-gates/specs/coordinate-mechanical-run/spec.md
source "$(dirname "${BASH_SOURCE[0]}")/coordinate-fixture.sh"

# fake opsx 把這兩個子命令交給真的 opsx：gates.md 真的被答、vitest 鎖真的拿
export OPSX_TEST_REAL="answer vitest-queue"
mkcard a
A="$R/openspec/changes/a"
WT="$(cd "$FX" && pwd -P)/wt-a"; mkdir -p "$WT"
printf '{"demo/a":{"mode":"autopilot","agent":"claude","pane":"w1:p1","drive_pid":null,"worktree":"%s"}}' "$WT" > "$DISP"

# fake pnpm：記 cwd 與參數；$FX/pnpm-hold 在就等它消失（最多 30 秒）；印 $FX/pnpm-out、以 $FX/pnpm-rc 結束
mkdir -p "$FX/pnpmbin"
cat > "$FX/pnpmbin/pnpm" <<EOF
#!/usr/bin/env bash
printf '%s|%s\n' "\$(pwd -P)" "\$*" >> "$FX/pnpm.calls"
n=0; while [ -f "$FX/pnpm-hold" ] && [ \$n -lt 300 ]; do sleep 0.1; n=\$((n + 1)); done
[ ! -f "$FX/pnpm-out" ] || cat "$FX/pnpm-out"
exit "\$(cat "$FX/pnpm-rc")"
EOF
chmod +x "$FX/pnpmbin/pnpm"
export PATH="$FX/pnpmbin:$PATH"

# run_gate <建議>：卡 a 的 run 待辦 g1（needs: run、by: coordinator）
run_gate() {
  printf '## g1\ntype: decision\nneeds: run\nby: coordinator\nstatus: open\n問題: 跑測試\n建議: %s\n' "$1" > "$A/gates.md"
  cards '[{"slug":"a","section":"等待中","dispatch":'"$D"',"agent_status":"idle","waiting":{"type":"等待決定","gate_id":"g1","question":"跑測試","recommended":"'"$1"'","options":[],"items":[],"needs":"run","by":"coordinator","waits_on":null,"action":null}}]'
  rm -f "$FX/pnpm.calls" "$FX/pnpm-hold"; printf '0' > "$FX/pnpm-rc"; : > "$FX/pnpm-out"
}
# wait_for <檔> <grep pattern>：最多等 20 秒
wait_for() { local n=0; until grep -q -- "$2" "$1" 2>/dev/null || [ "$n" -ge 200 ]; do sleep 0.1; n=$((n + 1)); done; grep -q -- "$2" "$1" 2>/dev/null; }
answer_of() { sed -n 's/^answer: //p' "$A/gates.md"; }
calls() { if [ -f "$FX/pnpm.calls" ]; then grep -c . "$FX/pnpm.calls"; else echo 0; fi; }

# ========== 指令形狀判定（Scenario Outline，正例＋反例）==========
# 建議|是否執行
while IFS='|' read -r rec want; do
  run_gate "$rec"
  round || fail "[$rec] rc：$(cat "$FX/out")"
  if [ "$want" = 執行 ]; then
    grep -q '代跑 demo/a g1' "$LOG" || fail "[$rec] 要代跑：$(cat "$LOG")"
    wait_for "$A/gates.md" '^status: answered' || fail "[$rec] 跑完要作答：$(cat "$A/gates.md") $(cat "$LOG")"
    assert_eq "$(calls)" 1 "[$rec] fake pnpm 叫一次"
    assert_eq "$(cat "$FX/pnpm.calls")" "$WT|${rec#pnpm }" "[$rec] 在卡的 worktree 照 argv 跑"
  else
    ! grep -q '代跑 demo/a g1' "$LOG" || fail "[$rec] 不在白名單不能代跑：$(cat "$LOG")"
    grep -q 'gate g1' "$LOG" || fail "[$rec] 照舊記一行給協調者或人：$(cat "$LOG")"
    grep -q '^status: open' "$A/gates.md" || fail "[$rec] gate 不能被答：$(cat "$A/gates.md")"
    assert_eq "$(calls)" 0 "[$rec] fake pnpm 不能被叫"
  fi
done <<'ROWS'
pnpm vitest run packages/db/a.test.ts|執行
pnpm exec vitest run a.test.ts b.test.ts|執行
pnpm exec tsc --noEmit -p apps/web|執行
pnpm typecheck:budget|執行
git push gitlab HEAD|不執行
pnpm vitest run a.test.ts; rm -rf x|不執行
pnpm vitest run $(cat list)|不執行
TEST_DATABASE_URL=postgres://x pnpm vitest run a.test.ts|不執行
pnpm vitest run --project ring3 a.test.ts|不執行
pnpm vitest run ../other/a.test.ts|不執行
pnpm vitest|不執行
ROWS

# ========== 一輪不等測試跑完（正例）==========
run_gate "pnpm vitest run a.test.ts"
: > "$FX/pnpm-hold"
t0=$SECONDS
round || fail "背景跑 rc：$(cat "$FX/out")"
[ $((SECONDS - t0)) -lt 5 ] || fail "一輪要在 5 秒內結束，花了 $((SECONDS - t0)) 秒"
grep -q '代跑 demo/a g1' "$LOG" || fail "log 要有代跑 demo/a g1：$(cat "$LOG")"
wait_for "$FX/pnpm.calls" . || fail "fake pnpm 沒被叫"
assert_eq "$(cut -d'|' -f1 "$FX/pnpm.calls")" "$WT" "fake pnpm 的 cwd 是卡的 worktree"

# ========== 正在跑的不重起（反例）==========
round || fail "第二輪 rc：$(cat "$FX/out")"
! grep -q 'ok   代跑 demo/a g1' "$LOG" || fail "還在跑的不能重起：$(cat "$LOG")"
assert_eq "$(calls)" 1 "fake pnpm 只被叫過一次"
rm -f "$FX/pnpm-hold"
wait_for "$A/gates.md" '^status: answered' || fail "放行後要作答：$(cat "$LOG")"
assert_eq "$(calls)" 1 "放行後 fake pnpm 仍只被叫過一次"

# ========== 綠與紅都照實作答（Scenario Outline，正例）==========
# exit|輸出（/ 分行）|答案片段
while IFS='|' read -r rc out want; do
  run_gate "pnpm vitest run a.test.ts"
  printf '%s' "$rc" > "$FX/pnpm-rc"
  printf '%s\n' "${out// \/ /$'\n'}" > "$FX/pnpm-out"
  round || fail "[exit $rc] rc：$(cat "$FX/out")"
  wait_for "$A/gates.md" '^status: answered' || fail "[exit $rc] 要作答：$(cat "$LOG")"
  case "$(answer_of)" in "協調者代跑：pnpm vitest run a.test.ts → "*"$want"*) ;; *) fail "[exit $rc] 答案要含 $want：$(answer_of)" ;; esac
done <<'ROWS'
0|Test Files  1 passed (1) / Tests  3 passed (3)|exit 0；Test Files  1 passed (1)；Tests  3 passed (3)
1|Test Files  1 failed (1) / Tests  1 failed (3) / FAIL a.test.ts > 匯出 > 空集合|exit 1；Test Files  1 failed (1)；Tests  1 failed (3)；紅例：匯出 > 空集合
127|pnpm: command not found|exit 127
ROWS

# ========== 跑的期間被答掉不覆寫（反例）==========
run_gate "pnpm vitest run a.test.ts"
: > "$FX/pnpm-hold"
round || fail "被答掉 rc：$(cat "$FX/out")"
wait_for "$FX/pnpm.calls" . || fail "fake pnpm 沒被叫"
bash "$OPSX_ROOT/bin/opsx" answer a --gate g1 --repo "$R" -- 使用者自己答 > "$FX/user-answer" 2>&1 || fail "使用者作答失敗：$(cat "$FX/user-answer")"
rm -f "$FX/pnpm-hold"
wait_for "$LOG" 'g1.*已答，不覆寫' || fail "log 要記已答，不覆寫：$(cat "$LOG")"
assert_eq "$(answer_of)" "使用者自己答" "g1 的答案還是使用者的"

# ========== 頻道死掉一輪內答完（正例）／改回桌面通知要紅（反例）==========
export OPSX_TEST_COORDINATOR_UP=1
"$(cat "$OPSX_STATE_DIR/python")" -I -c 'import json, socket, sys
s = socket.socket(); s.bind(("127.0.0.1", 0)); json.dump({"port": s.getsockname()[1], "token": "t1"}, open(sys.argv[1], "w"))' "$OPSX_STATE_DIR/coordinator-channel.json"
run_gate "pnpm vitest run a.test.ts"
round || fail "頻道死掉 rc：$(cat "$FX/out")"
wait_for "$A/gates.md" '^status: answered' || fail "頻道死掉也要一輪內答完：$(cat "$LOG")"
! grep -q 'agent prompt opsx-coordinator' "$OPSX_FAKE_LOG" || fail "不對協調者 pane 送輸入：$(cat "$OPSX_FAKE_LOG")"
! grep -q '^notification show .*gate g1' "$OPSX_FAKE_LOG" || fail "白名單 gate 不發桌面通知：$(cat "$OPSX_FAKE_LOG")"

! grep -q Traceback "$OPSX_STATE_DIR/mechrun.out" || fail "子程序不該丟例外：$(cat "$OPSX_STATE_DIR/mechrun.out")"

echo "coordinate-mechanical-run ok"
