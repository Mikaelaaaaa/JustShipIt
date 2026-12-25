#!/usr/bin/env bash
# 等待中的卡由 coordinate 負責：每個 hold 的驗證條件，與等待中超過 30 分鐘沒動推協調者（同一張卡同一個 hold 一次）。
# 驗收：openspec/changes/propose-done-to-queue/subs/waiting-hold-owner/specs/waiting-hold-owner/spec.md
source "$(dirname "${BASH_SOURCE[0]}")/coordinate-fixture.sh"
AR="$FX/agent-read.txt"; export OPSX_TEST_AGENT_READ="$AR"
SAMPLES="$OPSX_ROOT/tests/fakes/herdr-samples"
ago() { python3 -I -c 'import datetime,sys; print((datetime.datetime.now().astimezone()-datetime.timedelta(minutes=int(sys.argv[1]))).isoformat(timespec="seconds"))' "$1"; }
BOX='──────────'
# 輸入框上方有一個在跑的 subagent；下方狀態列的 ← N agents 不算
printf '⏺ 等背景的 subagent 跑完\n  general-purpose 1 still running\n%s\n❯ \n%s\n  ⏵⏵ auto mode on · ← 1 agents\n' "$BOX" "$BOX" > "$FX/running.txt"
mkcard w1
# 互動模式：revive 與 dead_pane 不碰它，推協調者只會來自等待中檢查
E='{"mode":"interactive","agent":"claude","pane":"w5:pW","drive_pid":null}'
printf '{"demo/w1":%s}' "$E" > "$DISP"
w1() { # <hold> <最後動靜：幾分鐘前，或 null> [dispatch 條目]
  local moved=null; [ "$2" = null ] || moved="\"$(ago "$2")\""
  printf '{"slug":"w1","stage":"apply","section":"等待中","hold":"%s","last_moved_at":%s,"dispatch":%s,"agent_status":"idle"}' "$1" "$moved" "${3:-$E}"
}
pushes() { count '^notification show \[demo/w1\] 等待中'; }
# expect_pushes <次數> <說明>
expect_pushes() {
  round || fail "$2 rc: $(cat "$FX/out")"
  assert_eq "$(pushes)" "$1" "$2：$(cat "$OPSX_FAKE_LOG")"
}
sent() { printf '{"_notified":{"waiting/demo/w1/%s":"%s"}}' "$1" "$(ago 60)" > "$MEMO"; }

# --- 超過 30 分鐘推一次（hold 等背景工作、畫面上有在跑的 agent，只有時限會推） ---
cp "$FX/running.txt" "$AR"
rm -f "$MEMO"; cards "[$(w1 等背景工作 31)]"
expect_pushes 1 "31 分鐘沒推過"
grep -F '[demo/w1] 等待中' "$OPSX_FAKE_LOG" | grep -F '等背景工作' | grep -qE '3[01] 分鐘' || fail "事件要含卡名、hold、分鐘數：$(cat "$OPSX_FAKE_LOG")"
[ -n "$(memo_get _notified waiting/demo/w1/等背景工作)" ] || fail "去重鍵是 waiting/<卡>/<hold>：$(cat "$MEMO")"
expect_pushes 0 "下一輪同一個 hold 不再推"
rm -f "$MEMO"; cards "[$(w1 等背景工作 20)]"
expect_pushes 0 "20 分鐘"
sent 等背景工作; cards "[$(w1 等背景工作 45)]"
expect_pushes 0 "45 分鐘、這個 hold 已推過"
rm -f "$MEMO"; cards "[$(w1 等背景工作 30)]"
expect_pushes 0 "剛好 30 分鐘不算超過"
sent '等 CI'; cards "[$(w1 等背景工作 31)]"
expect_pushes 1 "推過的是等 CI，hold 變了再推"
assert_eq "$(memo_get _notified 'waiting/demo/w1/等 CI')" "" "hold 變了清掉舊 hold 的鍵：$(cat "$MEMO")"
# 等 CI、等別張卡合併、等 agent 接手只有時限
rm -f "$MEMO"; cards "[$(w1 '等 CI' 31)]"
expect_pushes 1 "等 CI 31 分鐘"
rm -f "$MEMO"; cards "[$(w1 '等 CI' 5)]"
expect_pushes 0 "等 CI 5 分鐘"
rm -f "$MEMO"; cards "[$(w1 '等 agent 接手' 5)]"
expect_pushes 0 "等 agent 接手 5 分鐘"
# 三個時間都沒有：用 dispatch 的 started_at；連它都沒有就記 ?? 並推協調者一次（D29，去重鍵照舊）
ES='{"mode":"interactive","agent":"claude","pane":"w5:pW","drive_pid":null,"started_at":"'"$(ago 40)"'"}'
rm -f "$MEMO"; printf '{"demo/w1":%s}' "$ES" > "$DISP"; cards "[$(w1 等背景工作 null "$ES")]"
expect_pushes 1 "沒有最後動靜、started_at 40 分鐘前"
printf '{"demo/w1":%s}' "$E" > "$DISP"
rm -f "$MEMO"; cards "[$(w1 等背景工作 null)]"
expect_pushes 1 "沒有任何時間、畫面上有在跑的 agent"
grep -F '[demo/w1] 等待中' "$OPSX_FAKE_LOG" | grep -qF '讀不出最後動靜' || fail "事件要說讀不出最後動靜：$(cat "$OPSX_FAKE_LOG")"
grep 'demo/w1' "$LOG" | grep -qF '?? ' || fail "沒有任何時間要記 ??：$(cat "$LOG")"
expect_pushes 0 "沒有任何時間，下一輪同一個 hold 不再推"
rm -f "$MEMO"; cards "[$(w1 '等 CI' null)]"
expect_pushes 1 "沒有任何時間、等 CI"
# 卡離開等待中就清掉鍵，下次再進等待中重新算
sent 等背景工作
cards '[{"slug":"w1","stage":"apply","section":"進行中","hold":null,"last_moved_at":null,"dispatch":'"$E"',"agent_status":"working"}]'
expect_pushes 0 "進行中"
assert_eq "$(memo_get _notified waiting/demo/w1/等背景工作)" "" "離開等待中清掉鍵：$(cat "$MEMO")"

# --- 驗證不成立就推（正例） ---
rm -f "$MEMO"; cards "[$(w1 等協調者 1)]"
expect_pushes 1 "等協調者立刻推"
expect_pushes 0 "等協調者同一個 hold 只推一次"
# 等協調者後面寫了原因的 hold 一樣沒有人在接，標題帶完整的 hold（suite-only-blocker-hidden D3）
# 驗收：suite-only-blocker-hidden specs/opsx-coordinate/spec.md「邏輯表格式不對（正例）」「同一個 hold 不重複推（反例）」
rm -f "$MEMO"; cards "[$(w1 '等協調者：邏輯表格式不對' 1)]"
expect_pushes 1 "等協調者：邏輯表格式不對 立刻推"
grep -F '[demo/w1] 等待中' "$OPSX_FAKE_LOG" | grep -F '等協調者：邏輯表格式不對' | grep -qF '沒有人在接' || fail "標題要帶完整的 hold：$(cat "$OPSX_FAKE_LOG")"
expect_pushes 0 "等協調者：邏輯表格式不對 同一個 hold 只推一次"
# 邏輯表的兩個協調者 hold 重派修不好（D3），推播內文寫出修法（D9）
# 驗收：suite-only-blocker-hidden design D9
FIX='刪 report.md 的 ## 邏輯表 那一行，再跑 /opsx-workflow:pr w1'
for h in '等協調者：邏輯表格式不對' '等協調者：邏輯表沒產'; do
  rm -f "$MEMO"; cards "[$(w1 "$h" 1)]"
  expect_pushes 1 "$h 立刻推"
  grep -F '[demo/w1] 等待中' "$OPSX_FAKE_LOG" | grep -F "$h" | grep -qF "$FIX" || fail "$h 的推播要寫修法：$(cat "$OPSX_FAKE_LOG")"
done
rm -f "$MEMO"; cards "[$(w1 等協調者 1)]"
expect_pushes 1 "沒寫原因的等協調者"
grep -F '[demo/w1] 等待中' "$OPSX_FAKE_LOG" | grep -qF '/opsx-workflow:pr' && fail "沒寫原因的等協調者不給邏輯表的修法：$(cat "$OPSX_FAKE_LOG")"
# autopilot 卡等協調者滿 REDISPATCH_MINUTES：沒寫原因的照舊重派，邏輯表的兩個 hold 不重派（D9）
EA='{"mode":"autopilot","agent":"claude","pane":"w5:pW","drive_pid":null,"drive_ended":"拆卡"}'
printf '{"demo/w1":%s}' "$EA" > "$DISP"
for h in 等協調者 '等協調者：邏輯表格式不對' '等協調者：邏輯表沒產'; do
  printf '{"_stuck":{"demo/w1":"%s"}}' "$(ago 11)" > "$MEMO"; cards "[$(w1 "$h" 20 "$EA")]"
  round || fail "$h autopilot rc: $(cat "$FX/out")"
  want=0; [ "$h" = 等協調者 ] && want=1
  assert_eq "$(count '^opsx dispatch w1')" "$want" "$h 滿 11 分鐘重派次數：$(cat "$OPSX_FAKE_LOG")"
done
printf '{"demo/w1":%s}' "$E" > "$DISP"
cp "$SAMPLES/dead-empty-prompt-agents.txt" "$AR"
rm -f "$MEMO"; cards "[$(w1 等背景工作 1)]"
expect_pushes 1 "等背景工作、輸入框上方沒有在跑的 agent（下方 ← 3 agents 不算）"

# --- 還在等就不推（反例） ---
cp "$FX/running.txt" "$AR"
rm -f "$MEMO"; cards "[$(w1 等背景工作 5)]"
expect_pushes 0 "畫面上有 1 個在跑的 agent、最後動靜 5 分鐘前"
# 別種 subagent（Explore）也算在跑：任何「<名字> 加數字」
printf '⏺ 派了 Explore 去找呼叫端\n  Explore(找 dead_reason 的呼叫端) 2\n%s\n❯ \n%s\n' "$BOX" "$BOX" > "$AR"
rm -f "$MEMO"; cards "[$(w1 等背景工作 5)]"
expect_pushes 0 "畫面上有 Explore 在跑、最後動靜 5 分鐘前"
printf '⏺ Bash(pytest -q)\n  ⎿  Running in the background (↓ to manage)\n%s\n❯ \n%s\n' "$BOX" "$BOX" > "$AR"
rm -f "$MEMO"; cards "[$(w1 等背景工作 5)]"
expect_pushes 0 "畫面上有 running in the background、最後動靜 5 分鐘前"
# 一般 tool 輸出與回話不是在跑的 agent：只有 subagent 列（名字加 (說明) 再接數字）與 running 字樣才算（D23 收窄）
for line in '  ⎿  Read 120 lines (ctrl+r to expand)' '⏺ Read 3 files (ctrl+o to expand)' '⏺ Wrote 42 lines to x' \
            '  ⎿  Running…' '⏺ All 12 tests pass' '⏺ The pipeline is not running yet'; do
  printf '%s\n%s\n❯ \n%s\n' "$line" "$BOX" "$BOX" > "$AR"
  rm -f "$MEMO"; cards "[$(w1 等背景工作 5)]"
  expect_pushes 1 "畫面上只有「${line}」不算在跑"
done
cp "$FX/running.txt" "$AR"
# 畫面讀不到時驗證不了，不推
rm -f "$MEMO"; cards "[$(w1 等背景工作 5)]"
OPSX_TEST_AGENT_READ_FAIL=1 round || fail "畫面讀不到 rc: $(cat "$FX/out")"
assert_eq "$(pushes)" 0 "畫面讀不到不推：$(cat "$OPSX_FAKE_LOG")"
# 使用者往後排是人自己停的，協調者沒有事可做，多久沒動都不推（deferred-to-waiting D1）
printf '{"demo/w1":{"mode":"stopped","stopped_by":"human","agent":"claude","pane":"w5:pW","drive_pid":null}}' > "$DISP"
rm -f "$MEMO"; cards "[$(w1 使用者往後排 120 null)]"
expect_pushes 0 "使用者往後排 120 分鐘"
echo ok
