#!/usr/bin/env bash
# bin/lib/panewatch.py：卡片 pane 進入 blocked 時經協調者 channel 送一行；單例鎖；herdr 斷線就結束。
# herdr 換成 tests/fake_herdr_events.py（事件從 FIFO 讀），channel 是 tests/fake_channel.py。
# 驗收：openspec/changes/board-driven-automation/subs/pane-watcher/specs/opsx-pane-watch/spec.md（opsx lead 與 coordinate 起 watcher 的列在 lead、coordinate 測試）
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
use_fakes herdr
export OPSX_FAKE_LOG="$FX/herdr.log"
PY="$(cat "$OPSX_STATE_DIR/python")"
CHAN="$OPSX_STATE_DIR/coordinator-channel.json"
CLOG="$FX/chan.log"
LOG="$OPSX_STATE_DIR/coordinator.log"
DISP="$OPSX_STATE_DIR/dispatch.json"
DRIVER="$OPSX_ROOT/tests/fake_herdr_events.py"
LINE1='[r/c1] 卡住：pane 在等確認（herdr blocked）'
GONE='?? pane-watch：herdr 連線斷了，等 coordinate 補起'
# lib.sh 起的 holder 不是測試 shell 的子程序：測試裡裸的 wait 不等它；它拿著鎖，release 之後放掉
assert_eq "$(jobs -p)" "" "source lib.sh 後沒有背景子程序"
"$PY" -I -c 'import fcntl, sys
f = open(sys.argv[1], "a")
try:
    fcntl.flock(f, fcntl.LOCK_EX | fcntl.LOCK_NB)
except BlockingIOError:
    sys.exit(0)
sys.exit("holder 沒拿著 pane-watch.lock")' "$OPSX_STATE_DIR/pane-watch.lock" || fail "holder 要拿著 pane-watch.lock"
release_pane_watch
"$PY" -I -c 'import fcntl, sys
fcntl.flock(open(sys.argv[1], "a"), fcntl.LOCK_EX | fcntl.LOCK_NB)' "$OPSX_STATE_DIR/pane-watch.lock" || fail "release_pane_watch 之後鎖要放掉"
fake_channel "$FX/chan.json" "$CLOG" "$FX/chan-mode"

reset() {
  : > "$CLOG"; : > "$OPSX_FAKE_LOG"; : > "$LOG"; : > "$FX/conn"
  printf 'w1:p0 w1:p1\n' > "$FX/panes"
  rm -f "$FX/chan-mode"; cp "$FX/chan.json" "$CHAN"
  printf '{"r/c1": {"pane": "w1:p1", "mode": "autopilot", "worktree": "%s/c1"}}\n' "$WT" > "$DISP"
}
# 卡片 pane 的 agent cwd：w1:p1 在 c1 的 worktree、w1:p9 在 c2 的；card_of 只認 cwd 在條目 worktree 底下的條目（pane id 會被重用）
WT="$FX/wt"; mkdir -p "$WT/c1" "$WT/c2" "$WT/old"
printf '{"result":{"agents":[{"pane_id":"w1:p1","agent_status":"blocked","cwd":"%s/c1"},{"pane_id":"w1:p9","agent_status":"blocked","cwd":"%s/c2"},{"pane_id":"w1:p0","agent_status":"idle","cwd":"%s"}],"type":"agent_list"}}\n' "$WT" "$WT" "$FX" > "$FX/agents.json"
export OPSX_TEST_HERDR_AGENTS="$FX/agents.json"
# 背景起 watcher，事件從新的 FIFO $FX/ev 讀；fd 3 是寫端，關掉就是 herdr 斷線。
# 讀寫模式開 FIFO 不等讀的一端，watcher 一起來就掛掉時測試不會卡住。等 watcher 開好 FIFO 才回：
# 它還沒開就關掉寫端，FIFO 裡的事件會被丟掉、watcher 永遠等不到寫端
start() {
  rm -f "$FX/ev"; mkfifo "$FX/ev"
  "$PY" -I "$DRIVER" "$OPSX_STATE_DIR" "$FX/ev" "$FX/conn" "$FX/panes" > "$FX/watch.out" 2>&1 &
  WPID=$!
  exec 3<> "$FX/ev"
  wait_for 'connect events.subscribe' "$FX/conn"
}
ev() { printf '%s\n' "$1" >&3; }
status() { ev "{\"data\":{\"agent\":\"claude\",\"agent_status\":\"$2\",\"pane_id\":\"$1\",\"workspace_id\":\"w1\"},\"event\":\"pane.agent_status_changed\"}"; }
created() { ev "{\"data\":{\"pane\":{\"agent_status\":\"unknown\",\"pane_id\":\"$1\",\"tab_id\":\"w1:t9\",\"workspace_id\":\"w1\"},\"type\":\"pane_created\"},\"event\":\"pane_created\"}"; }
finish() { exec 3>&-; wait "$WPID"; WRC=$?; }
sent() { grep -cxF "channel t1 $1" "$CLOG" || true; }
wait_for() { # <固定字串> <檔>
  local n=0; until grep -qF -- "$1" "$2" 2>/dev/null || [ "$n" -ge 200 ]; do sleep 0.05; n=$((n + 1)); done
  grep -qF -- "$1" "$2" || fail "等不到 $1：$(cat "$2")"
}

# --- 狀態與 pane 決定送不送（Scenario Outline，正例＋反例） ---
row() { # <pane> <狀態> <期望行數> <說明>
  reset; start; status "$1" "$2"; finish
  assert_eq "$WRC" 0 "$4：watcher 退出碼"
  assert_eq "$(sent "$LINE1")" "$3" "$4：$(cat "$CLOG")"
  [ "$3" = 1 ] || assert_eq "$(grep -c '^channel ' "$CLOG" || true)" 0 "$4：不送任何一行"
}
row w1:p1 blocked 1 "卡片 pane 進入 blocked"
assert_grep '^connect events.subscribe w1:p0 w1:p1$' "$FX/conn"
assert_eq "$(grep -c '^notification show' "$OPSX_FAKE_LOG" || true)" 0 "channel 收下不發桌面通知"
row w1:p1 idle 0 "idle"
row w1:p1 done 0 "done"
row w1:p1 working 0 "working"
row w1:p0 blocked 0 "協調者自己的 pane"
row w1:p7 blocked 0 "dispatch.json 沒有這個 pane"
# dispatch.json 不存在：當成沒有卡片 pane
reset; rm -f "$DISP"; start; status w1:p1 blocked; finish
assert_eq "$(grep -c '^channel ' "$CLOG" || true)" 0 "沒有 dispatch.json 不送"

# --- 每進入一次 blocked 送一次（正例） ---
reset; start; status w1:p1 blocked; status w1:p1 working; status w1:p1 blocked; finish
assert_eq "$(sent "$LINE1")" 2 "blocked、working、blocked 送兩行：$(cat "$CLOG")"

# --- 同一個 pane 有多筆條目：跳過 stopped、handed_to、<repo>/@<feature> session、cwd 不在 worktree 的，報 started_at 最晚的那筆（D15） ---
LINE2='[r/c2] 卡住：pane 在等確認（herdr blocked）'
reset; printf '{"r/c1": {"pane": "w1:p1", "handed_to": "r/c2", "worktree": "%s/c1"}, "r/c2": {"pane": "w1:p1", "via": "r/c1", "worktree": "%s/c1"}}\n' "$WT" "$WT" > "$DISP"
start; status w1:p1 blocked; finish
assert_eq "$(sent "$LINE2")" 1 "母卡 handed_to 加子卡同 pane 報子卡：$(cat "$CLOG")"
assert_eq "$(grep -c '^channel ' "$CLOG" || true)" 1 "母卡 handed_to 只送子卡一行"
reset; printf '{"r/c1": {"pane": "w1:p1", "mode": "stopped", "worktree": "%s/c1"}, "r/c2": {"pane": "w1:p1", "mode": "autopilot", "worktree": "%s/c1"}}\n' "$WT" "$WT" > "$DISP"
start; status w1:p1 blocked; finish
assert_eq "$(sent "$LINE2")" 1 "stopped 舊條目和新條目同 pane 報新卡：$(cat "$CLOG")"
assert_eq "$(grep -c '^channel ' "$CLOG" || true)" 1 "stopped 舊條目不送"
reset; printf '{"r/@feat": {"pane": "w1:p1", "worktree": "%s/c1"}}\n' "$WT" > "$DISP"
start; status w1:p1 blocked; finish
assert_eq "$(grep -c '^channel ' "$CLOG" || true)" 0 "<repo>/@<feature> session 的條目不送"
reset; printf '{"r/c1": {"pane": "w1:p1", "via": "@feat", "worktree": "%s/c1", "started_at": "2026-12-01T09:00:00+08:00"}, "r/@feat": {"pane": "w1:p1", "worktree": "%s/c1", "started_at": "2026-12-01T10:00:00+08:00"}}\n' "$WT" "$WT" > "$DISP"
start; status w1:p1 blocked; finish
assert_eq "$(sent "$LINE1")" 1 "session 條目與成員同 pane 報成員：$(cat "$CLOG")"
assert_eq "$(grep -c '^channel ' "$CLOG" || true)" 1 "session 條目不送"
# pane id 被重用：舊條目還活著但 pane 上 agent 的 cwd 不在它的 worktree，不報它
reset; printf '{"r/old": {"pane": "w1:p1", "mode": "autopilot", "worktree": "%s/old"}}\n' "$WT" > "$DISP"
start; status w1:p1 blocked; finish
assert_eq "$(grep -c '^channel ' "$CLOG" || true)" 0 "cwd 不在條目 worktree 的舊條目不送：$(cat "$CLOG")"
# 兩筆活條目同 pane，檔案順序跟 started_at 相反：報 started_at 較晚的
reset; printf '{"r/c2": {"pane": "w1:p1", "worktree": "%s/c1", "started_at": "2026-12-01T10:00:00+08:00"}, "r/c1": {"pane": "w1:p1", "worktree": "%s/c1", "started_at": "2026-12-01T09:00:00+08:00"}}\n' "$WT" "$WT" > "$DISP"
start; status w1:p1 blocked; finish
assert_eq "$(sent "$LINE2")" 1 "報 started_at 較晚的 r/c2：$(cat "$CLOG")"
assert_eq "$(grep -c '^channel ' "$CLOG" || true)" 1 "只送一行"

# --- watcher 起來之後才派出的 pane：補訂時重新列 pane，herdr 對已關掉的 pane 回 pane_not_found ---
reset; start
printf 'w1:p0 w1:p1 w1:p9\n' > "$FX/panes"; created w1:p9
wait_for 'connect events.subscribe w1:p0 w1:p1 w1:p9' "$FX/conn"
printf '{"r/c1": {"pane": "w1:p1", "worktree": "%s/c1"}, "r/c2": {"pane": "w1:p9", "worktree": "%s/c2"}}\n' "$WT" "$WT" > "$DISP"
status w1:p9 blocked; finish
assert_eq "$(sent '[r/c2] 卡住：pane 在等確認（herdr blocked）')" 1 "新派出的卡片 pane：$(cat "$CLOG")"
assert_eq "$(grep -c '^channel ' "$CLOG" || true)" 1 "只送 r/c2 那一行"
reset; start
printf 'w1:p0 w1:p1 w1:p8\n' > "$FX/panes"; created w1:p8
wait_for 'connect events.subscribe w1:p0 w1:p1 w1:p8' "$FX/conn"
status w1:p8 blocked; finish
assert_eq "$(grep -c '^channel ' "$CLOG" || true)" 0 "新出現但不是卡片的 pane 不送"
# 中間關掉的 pane 不再訂：補訂照 herdr 現在的 pane 清單
reset; start
printf 'w1:p1 w1:p9\n' > "$FX/panes"; created w1:p9
wait_for 'connect events.subscribe w1:p1 w1:p9' "$FX/conn"
status w1:p1 blocked; finish
assert_eq "$(sent "$LINE1")" 1 "關掉 pane 之後照常送：$(cat "$CLOG")"

# --- channel 收不到退回桌面通知 ---
reset; rm -f "$CHAN"; start; status w1:p1 blocked; finish
assert_eq "$(grep -c '^notification show' "$OPSX_FAKE_LOG" || true)" 1 "沒有連線檔發一次桌面通知：$(cat "$OPSX_FAKE_LOG")"
assert_grep "^notification show \[r/c1\] 卡住：pane 在等確認（herdr blocked） · .*協調者 opsx-coordinator 對不到活著的 pane" "$OPSX_FAKE_LOG"
assert_grep '?? .*\[r/c1\] 卡住' "$LOG"
# 逾時（反例）：只記 log，不發桌面、不重送
reset; printf 'silent\n' > "$FX/chan-mode"; start; status w1:p1 blocked; finish
assert_eq "$(grep -c '^notification show' "$OPSX_FAKE_LOG" || true)" 0 "逾時不發桌面通知"
assert_grep '?? .*\[r/c1\] 卡住' "$LOG"
assert_eq "$(grep -c '^channel-accept$' "$CLOG")" 1 "逾時不重送"

# --- 同時只有一個 watcher ---
reset; start
kill -0 "$WPID" 2>/dev/null || fail "第一個 watcher 要持續執行"
: > "$FX/conn2"
"$PY" -I "$DRIVER" "$OPSX_STATE_DIR" "$FX/ev-none" "$FX/conn2" "$FX/panes" > /dev/null 2>&1
assert_eq "$?" 0 "已有一個在跑時第二個以 0 結束"
assert_eq "$(cat "$FX/conn2")" "" "第二個不連 herdr"
kill -0 "$WPID" 2>/dev/null || fail "第二個起過之後第一個要照常執行"
status w1:p1 blocked
# --- 連線中途斷掉（正例）：記 log、以 0 結束，鎖跟著放掉 ---
finish
assert_eq "$WRC" 0 "斷線以 0 結束"
assert_eq "$(sent "$LINE1")" 1 "第二個起過之後第一個照常送"
assert_grep "$GONE" "$LOG"
"$PY" -I -c 'import fcntl, sys; fcntl.flock(open(sys.argv[1], "a"), fcntl.LOCK_EX | fcntl.LOCK_NB)' "$OPSX_STATE_DIR/pane-watch.lock" \
  || fail "watcher 結束後鎖要放掉"

# --- 一開始就連不上不重試（反例） ---
reset; mv "$FX/panes" "$FX/panes.off"
"$PY" -I "$DRIVER" "$OPSX_STATE_DIR" "$FX/ev-none" "$FX/conn" "$FX/panes" > /dev/null 2>&1
assert_eq "$?" 0 "連不上以 0 結束"
assert_eq "$(cat "$FX/conn")" "connect pane.list" "只試連一次"
assert_grep "$GONE" "$LOG"
mv "$FX/panes.off" "$FX/panes"

# --- herdr 推來讀不懂的行：記 log、結束，等 coordinate 補起 ---
reset; start; ev 'not json'; finish
assert_eq "$WRC" 0 "讀不懂的行以 0 結束"
assert_grep "$GONE" "$LOG"

echo ok
