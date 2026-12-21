#!/usr/bin/env bash
# 協調者送不到：頻道回 unavailable 記成斷線（memo → collect 的 coordinator_unreachable／_since），斷線與恢復各發一則桌面通知；
# 進行中 0 張且待辦不是空的時候通知「整條線停了」，同一組待辦只通知一次。
# 驗收：openspec/changes/coordinator-channel-down-visible/subs/channel-down-banner/specs/coordinator-reachability/spec.md
# 送達以回執為準：協調者 session 的 UserPromptSubmit hook 把事件行帶的鍵寫進回執檔，上一輪收下、這輪沒回執就是送不到。
# fake channel 預設像健康的 session 一樣寫回執，$FX/chan-mode.noreceipt 在時不寫。
source "$(dirname "${BASH_SOURCE[0]}")/coordinate-fixture.sh"
RCPT="$OPSX_STATE_DIR/coordinator-receipts"

printf '{}' > "$DISP"
CHAN="$OPSX_STATE_DIR/coordinator-channel.json"
fake_channel "$FX/chan.json" "$OPSX_FAKE_LOG" "$FX/chan-mode"
# 沒人在聽的 port：bind 完就關
"$(cat "$OPSX_STATE_DIR/python")" -I -c 'import json, socket, sys
s = socket.socket(); s.bind(("127.0.0.1", 0)); json.dump({"port": s.getsockname()[1], "token": "t1"}, open(sys.argv[1], "w"))' "$FX/chan-dead.json"
mkcard a b c d
A="$R/openspec/changes/a"
# 派工條目標 drive 已收工：coordinate 不補 drive，那則通知不混進這裡數的通知
D='{"mode":"autopilot","agent":"claude","pane":"w1:p1","drive_pid":null,"drive_ended":"拆卡"}'
W='{"mode":"autopilot","agent":"claude","pane":"w1:p2","drive_pid":null,"drive_ended":"拆卡"}'
notes() { grep -cE "^notification show ${1:-}" "$OPSX_FAKE_LOG" || true; }
since() { python3 -I -c 'import json,sys; print(json.load(open(sys.argv[1])).get("_unreachable") or "")' "$MEMO"; }
board() { bash "$OPSX_ROOT/bin/opsx" collect --root "$FX/code" | python3 -I -c 'import json,sys; d=json.load(sys.stdin); print(json.dumps(d["coordinator_unreachable"]), d["coordinator_unreachable_since"])'; }
# run_todos <gate id>…：卡 a 派出去、每個 gate 是不在白名單的代跑題（要協調者處理，經頻道送）；卡 b 在進行中，線沒停
run_todos() {
  : > "$A/gates.md"
  local g; for g in "$@"; do printf '## %s\ntype: decision\nneeds: run\nby: coordinator\nstatus: open\n問題: 跑一下\n建議: make check\n\n' "$g" >> "$A/gates.md"; done
  cards '[{"slug":"a","section":"等待中","dispatch":'"$D"',"agent_status":"idle","waiting":{"type":"等待決定","action":null,"gate_id":"'"$1"'","question":"跑一下","recommended":"make check","needs":"run","by":"coordinator","options":[],"items":[],"waits_on":null}},{"slug":"b","section":"進行中","dispatch":'"$W"',"agent_status":"working"}]'
}
export OPSX_TEST_COORDINATOR_UP=1

# ========== 送不到的幾種樣子（Scenario Outline，反例）：連跑兩輪，since 是第一次判定的時間 ==========
# 狀況|連線檔
while IFS='|' read -r what conn; do
  rm -f "$MEMO" "$CHAN"
  [ "$conn" = none ] || cp "$FX/$conn" "$CHAN"
  run_todos g1
  round || fail "[$what] 第一輪 rc：$(cat "$FX/out")"
  first="$(since)"
  [ -n "$first" ] || fail "[$what] 第一輪就要記斷線：$(cat "$MEMO")"
  round || fail "[$what] 第二輪 rc：$(cat "$FX/out")"
  assert_eq "$(since)" "$first" "[$what] 第二輪 since 不變"
  assert_eq "$(board)" "true $first" "[$what] 看板資料"
done <<'ROWS'
連線檔的 port 沒有人在聽|chan-dead.json
state 目錄沒有 coordinator-channel.json|none
ROWS

# ========== 這輪沒有事件經頻道送也判得出：有待辦（判斷題交一次性，不經頻道）就送只有 token 的探測行 ==========
# judge_only：卡 a 沒派出、有一個交協調者判斷的題；卡 b 在進行中
judge_only() {
  printf '## j1\ntype: decision\nstatus: open\n問題: 用哪個欄位\n建議: A\n\n' > "$A/gates.md"
  cards '[{"slug":"a","section":"等待中"},{"slug":"b","section":"進行中","dispatch":'"$W"',"agent_status":"working"}]'
}
# no_todos：卡 a 在等待中但沒有要協調者處理的 gate，卡 b 在進行中
no_todos() {
  : > "$A/gates.md"
  cards '[{"slug":"a","section":"等待中","dispatch":'"$D"',"agent_status":"idle"},{"slug":"b","section":"進行中","dispatch":'"$W"',"agent_status":"working"}]'
}
rm -f "$MEMO"; cp "$FX/chan-dead.json" "$CHAN"; judge_only
round || fail "沒事件、port 沒人聽 rc：$(cat "$FX/out")"
[ -n "$(since)" ] || fail "這輪沒有事件要送、port 沒人聽也要記斷線：$(cat "$MEMO")"
rm -f "$MEMO"; cp "$FX/chan.json" "$CHAN"; judge_only
round || fail "沒事件、頻道活著 rc：$(cat "$FX/out")"
assert_eq "$(board)" "false None" "探測回事件是空的算送得到"
assert_eq "$(grep -c '^channel t1 $' "$OPSX_FAKE_LOG")" 1 "探測只送 token、不帶事件：$(cat "$OPSX_FAKE_LOG")"
assert_eq "$(grep -cE '^channel t1 .' "$OPSX_FAKE_LOG")" 0 "沒有事件時不推任何事件進 session：$(cat "$OPSX_FAKE_LOG")"
# 協調者不在、沒有待辦、也沒記斷線：不探測，沒人在用協調者就不吵
rm -f "$MEMO"; cp "$FX/chan-dead.json" "$CHAN"; no_todos
unset OPSX_TEST_COORDINATOR_UP
round || fail "沒待辦 rc：$(cat "$FX/out")"
export OPSX_TEST_COORDINATOR_UP=1
assert_eq "$(grep -c '^channel-accept' "$OPSX_FAKE_LOG") $(since)" "0 " "沒待辦不探測、不記斷線：$(cat "$OPSX_FAKE_LOG")"
# 已記斷線、待辦清空：照樣探測，頻道回來就清掉斷線
printf '{"_unreachable":"2026-12-10T11:53:00+08:00"}' > "$MEMO"; cp "$FX/chan.json" "$CHAN"; no_todos
round || fail "斷線後沒待辦 rc：$(cat "$FX/out")"
assert_eq "$(since)" "" "已記斷線時沒待辦也探測，送得到就恢復：$(cat "$OPSX_FAKE_LOG")"
assert_eq "$(notes '協調者已恢復 ')" 1 "恢復通知一次"

# ========== 換帳號 /login 斷線：協調者 session 還開著、頻道斷了，沒有待辦也通知一次，給重開指令（task 2.1）==========
rm -f "$MEMO"; cp "$FX/chan-dead.json" "$CHAN"; no_todos
total=0
for i in 1 2; do
  round || fail "換帳號第 $i 輪 rc：$(cat "$FX/out")"
  total=$((total + $(notes '協調者斷線 --body .*session 還開著.*/login.*關掉它的 pane，再跑：opsx lead')))
done
assert_eq "$total" 1 "session 還開著、頻道斷了要通知一次，帶 opsx lead：$(cat "$OPSX_FAKE_LOG")"

# 協調者 session 不在時不說是換帳號，直接給 opsx lead（反例）
rm -f "$MEMO"; run_todos g1; unset OPSX_TEST_COORDINATOR_UP
round || fail "協調者不在 rc：$(cat "$FX/out")"
export OPSX_TEST_COORDINATOR_UP=1
assert_grep '^notification show 協調者斷線，有 1 件在等 --body 協調者 session 不在，跑：opsx lead' "$OPSX_FAKE_LOG"
assert_not_grep '/login' "$OPSX_FAKE_LOG"

# ========== 斷線當下就叫醒 coordinate，不等 5 分鐘一輪（task 2.1）==========
# serve：起真的 channel server，父程序是一個假的 claude（$CLAUDE_PID）；server 的 pid 在 $FX/srv.pid
export OPSX_CHANNEL_GRACE=0.5
serve() {
  rm -f "$CHAN" "$FX/srv.pid" "$FX/srv.in"; mkfifo "$FX/srv.in"
  bash -c '"$1" -I "$2" "$3" < "$4" > /dev/null 2>&1 & echo $! > "$5"; exec 9> "$4"; while [ -d "$6" ]; do sleep 0.1; done' \
    _ "$(cat "$OPSX_STATE_DIR/python")" "$OPSX_ROOT/bin/lib/channelserver.py" "$CHAN" "$FX/srv.in" "$FX/srv.pid" "$FX" &
  CLAUDE_PID=$!
  local n=0; until [ -f "$CHAN" ] || [ "$n" -ge 100 ]; do sleep 0.1; n=$((n + 1)); done
  assert_file "$CHAN"
}
told() { local n=0; until grep -q '^notification show 協調者斷線' "$OPSX_FAKE_LOG" || [ "$n" -ge "$1" ]; do sleep 0.1; n=$((n + 1)); done; notes '協調者斷線'; }
# session 還活著、server 被殺掉（連清理都沒跑到）
rm -f "$MEMO"; no_todos; serve; : > "$OPSX_FAKE_LOG"
kill -9 "$(cat "$FX/srv.pid")"
assert_eq "$(told 100)" 1 "server 一死就通知，沒有人跑 coordinate：$(cat "$OPSX_FAKE_LOG") $(cat "$LOG")"
kill "$CLAUDE_PID"
# session 自己關掉（反例）：claude 跟 server 一起走，不叫醒
rm -f "$MEMO"; no_todos; serve; : > "$OPSX_FAKE_LOG"
kill -9 "$CLAUDE_PID" "$(cat "$FX/srv.pid")"
assert_eq "$(told 25)" 0 "session 正常關掉不當成斷線叫醒：$(cat "$OPSX_FAKE_LOG")"

# ========== 回執 hook：頻道事件行帶的鍵追加到回執檔，別的 prompt 不寫 ==========
hook_in() { python3 -I -c 'import json,sys; print(json.dumps({"hook_event_name":"UserPromptSubmit","session_id":"s1","prompt":sys.argv[1]}))' "$1"; }
: > "$RCPT"
hook_in '<channel source="opsx-coordinator">
[demo/a] gate g9 跑一下：make check（鍵 demo/a/gate/g9）
</channel>' | bash "$OPSX_ROOT/hooks/opsx-coordinator-receipt.sh" || fail "回執 hook rc 非 0"
assert_eq "$(cat "$RCPT")" "demo/a/gate/g9" "hook 寫下事件的鍵"
hook_in '請看一下 demo/a（鍵 demo/a/gate/g8）' | bash "$OPSX_ROOT/hooks/opsx-coordinator-receipt.sh" || fail "一般 prompt rc 非 0"
hook_in '<channel source="opsx-coordinator">
[opsx] 停住：沒有鍵的一行
</channel>' | bash "$OPSX_ROOT/hooks/opsx-coordinator-receipt.sh" || fail "沒鍵的事件 rc 非 0"
assert_eq "$(cat "$RCPT")" "demo/a/gate/g9" "使用者打的字、沒帶鍵的事件都不寫回執"
hook_in '<channel source="opsx-coordinator">
[demo/m] MR 卡在 CI 紅：看板／MR：https://x/9（鍵 demo/m/mr-stuck/abc/CI 紅）
</channel>' | bash "$OPSX_ROOT/hooks/opsx-coordinator-receipt.sh" || fail "鍵有空白 rc 非 0"
assert_eq "$(tail -n 1 "$RCPT")" "demo/m/mr-stuck/abc/CI 紅" "鍵有空白也照寫"

# ========== 收下又有回執才算送到（正例）==========
rm -f "$MEMO"; : > "$RCPT"; cp "$FX/chan.json" "$CHAN"
run_todos g1
round || fail "收下 rc：$(cat "$FX/out")"
assert_grep '^channel t1 \[demo/a\] gate g1 .*（鍵 demo/a/gate/g1）$' "$OPSX_FAKE_LOG"
round || fail "收下第二輪 rc：$(cat "$FX/out")"
assert_eq "$(board)" "false None" "收下又有回執，看板資料"
assert_eq "$(python3 -I -c 'import json,sys; print(json.load(open(sys.argv[1])).get("_awaiting"))' "$MEMO")" "None" "有回執的鍵不留在待確認"

# ========== 收下但一直沒回執（反例，12-10 的實際情況）：第二輪判定送不到，之後 since 不變 ==========
rm -f "$MEMO"; : > "$RCPT"; touch "$FX/chan-mode.noreceipt"
run_todos g1
round || fail "沒回執第一輪 rc：$(cat "$FX/out")"
assert_eq "$(since)" "" "第一輪剛送出，還不能判"
round || fail "沒回執第二輪 rc：$(cat "$FX/out")"
first="$(since)"
[ -n "$first" ] || fail "上一輪收下、這輪沒回執要記斷線：$(cat "$MEMO") $(cat "$LOG")"
assert_grep '^notification show 協調者斷線，有 1 件在等 --body .*沒有回執' "$OPSX_FAKE_LOG"
assert_grep '^channel t1 \[opsx\] 頻道回執測試' "$OPSX_FAKE_LOG"
# 協調者在忙：判不出，照樣斷線，送得下不算恢復
export OPSX_TEST_COORD_STATUS=working
round || fail "沒回執、協調者在忙 rc：$(cat "$FX/out")"
unset OPSX_TEST_COORD_STATUS
round || fail "沒回執第四輪 rc：$(cat "$FX/out")"
assert_eq "$(board)" "true $first" "沒回執的看板資料，since 是第一次判定的時間"
# 重開協調者後 session 收得到：上一輪的測試事件有回執就恢復
rm -f "$FX/chan-mode.noreceipt"
round || fail "重開後第一輪 rc：$(cat "$FX/out")"
round || fail "重開後第二輪 rc：$(cat "$FX/out")"
assert_eq "$(since)" "" "測試事件有回執就恢復：$(cat "$MEMO")"
assert_grep '^notification show 協調者已恢復' "$OPSX_FAKE_LOG"

# 協調者在忙時上一輪的鍵沒回執不判送不到（事件可能還排在 session 裡）
rm -f "$MEMO"; : > "$RCPT"; touch "$FX/chan-mode.noreceipt"
run_todos g1
round || fail "在忙第一輪 rc：$(cat "$FX/out")"
export OPSX_TEST_COORD_STATUS=working
round || fail "在忙第二輪 rc：$(cat "$FX/out")"
unset OPSX_TEST_COORD_STATUS
assert_eq "$(since)" "" "協調者在忙不判送不到"
rm -f "$FX/chan-mode.noreceipt"

# ========== 斷三輪只通知一次（正例）：待辦 2 件，代跑題本身不再各發桌面通知 ==========
rm -f "$MEMO"; cp "$FX/chan-dead.json" "$CHAN"
run_todos g1 g2
total=0; down=0
for i in 1 2 3; do
  round || fail "斷線第 $i 輪 rc：$(cat "$FX/out")"
  total=$((total + $(notes)))
  down=$((down + $(notes '協調者斷線，有 2 件在等 ')))
  grep '^notification show' "$OPSX_FAKE_LOG" >> "$FX/notes.all" || true
done
assert_eq "$total $down" "1 1" "三輪恰好一則通知，標題是協調者斷線，有 2 件在等：$(cat "$FX/notes.all")"

# ========== 恢復通知一次，之後不再通知（反例）==========
cp "$FX/chan.json" "$CHAN"
up=0; down=0; sent=0
for i in 1 2; do
  round || fail "恢復第 $i 輪 rc：$(cat "$FX/out")"
  up=$((up + $(notes '協調者已恢復 ')))
  down=$((down + $(notes '.*協調者斷線')))
  sent=$((sent + $(grep -c '^channel t1 \[demo/a\] gate g1 ' "$OPSX_FAKE_LOG" || true)))
done
assert_eq "$up $down" "1 0" "恢復恰好一則，沒有斷線通知"
assert_eq "$sent" 1 "斷線期間沒送到的待辦，恢復那輪經頻道補送一次"
assert_eq "$(since)" "" "恢復後 memo 不留斷線"

# ========== 停線條件（Scenario Outline，正例＋反例）==========
# judge_todos <件數>：卡 a 沒派出，每件是交協調者判斷的題（不經頻道）
judge_todos() {
  : > "$A/gates.md"
  local i; for ((i = 1; i <= $1; i++)); do printf '## j%s\ntype: decision\nstatus: open\n問題: 用哪個欄位\n建議: A\n\n' "$i" >> "$A/gates.md"; done
}
# working_cards <張數>：卡 b、c、d 依序在進行中
working_cards() {
  local out='{"slug":"a","section":"等待中"}' s n=0
  for s in b c d; do
    [ "$n" -lt "$1" ] || break
    out="$out"',{"slug":"'"$s"'","section":"進行中","dispatch":'"$W"',"agent_status":"working"}'; n=$((n + 1))
  done
  cards "[$out]"
}
# 進行中|待辦|通知
while IFS='|' read -r busy todos want; do
  rm -f "$MEMO"
  judge_todos "$todos"; working_cards "$busy"
  round || fail "[$busy/$todos] rc：$(cat "$FX/out")"
  assert_eq "$(notes '整條線停了')" "$want" "[進行中 $busy 待辦 $todos] 整條線停了的通知數：$(cat "$OPSX_FAKE_LOG")"
done <<'ROWS'
0|1|1
2|1|0
0|0|0
1|3|0
ROWS
rm -f "$MEMO"; judge_todos 1; working_cards 0
round || fail "原因 rc：$(cat "$FX/out")"
assert_grep '^notification show 整條線停了，原因：demo/a 停在 gate j1 --body 用哪個欄位' "$OPSX_FAKE_LOG"

# ========== 同一組待辦不重複通知（反例）==========
rm -f "$MEMO"; judge_todos 1; working_cards 0
total=0
for i in 1 2 3; do
  round || fail "同一組第 $i 輪 rc：$(cat "$FX/out")"
  total=$((total + $(notes '整條線停了')))
done
assert_eq "$total" 1 "同一組待辦三輪只通知一次"

echo "coordinator-reachability ok"
