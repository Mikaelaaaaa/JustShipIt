#!/usr/bin/env bash
# 死掉的 worker pane 在原 worktree 重派：login changed、停在空提示滿 10 分鐘、送「繼續」滿 10 分鐘仍停住、用量上限過了 reset 還停著。
# 驗收：openspec/changes/propose-done-to-queue/subs/dead-pane-redispatch/specs/dead-pane-redispatch/spec.md
source "$(dirname "${BASH_SOURCE[0]}")/coordinate-fixture.sh"
AR="$FX/agent-read.txt"; export OPSX_TEST_AGENT_READ="$AR"
SAMPLES="$OPSX_ROOT/tests/fakes/herdr-samples"
ago() { python3 -I -c 'import datetime,sys; print((datetime.datetime.now().astimezone()-datetime.timedelta(minutes=int(sys.argv[1]))).isoformat(timespec="seconds"))' "$1"; }
STOP='Automatic continue stopped · send a prompt to continue'
mkcard c1
WT="$FX/wt/c1"
E='{"mode":"autopilot","agent":"claude","pane":"w5:pAP","worktree":"'"$WT"'","drive_pid":null}'
printf '{"demo/c1":%s}' "$E" > "$DISP"
# pane 活著、idle、cwd 在條目的 worktree 底下：它佔派工名額（live_panes 算進 busy_panes），死掉照樣要重派
AGENTS="$FX/agents.json"; export OPSX_TEST_HERDR_AGENTS="$AGENTS"
printf '{"result":{"agents":[{"agent":"claude","agent_status":"idle","cwd":"%s/sub","pane_id":"w5:pAP"},{"agent":"claude","agent_status":"working","cwd":"/Users/dev/code/rag-demo","pane_id":"w2:p1"}],"type":"agent_list"}}' "$WT" > "$AGENTS"
# 在 apply、agent 閒著、沒有 open gate 的 autopilot 卡：collect 給的 hold 是等協調者
c1() { # [額外欄位，逗號開頭]
  printf '{"slug":"c1","stage":"apply","section":"等待中","hold":"等協調者","dispatch":%s,"agent_status":"idle"%s}' "$E" "${1:-}"
}
screen() { cp "$SAMPLES/$1" "$AR"; }
stops() { count '^opsx stop c1 '; }
redispatched() { count '^opsx dispatch c1 '; }
# expect_redispatch <說明> <原因>
expect_redispatch() {
  round || fail "$1 rc: $(cat "$FX/out")"
  assert_eq "$(stops)" 1 "$1 要 stop：$(cat "$OPSX_FAKE_LOG")"
  assert_eq "$(redispatched)" 1 "$1 要重派：$(cat "$OPSX_FAKE_LOG")"
  grep 'demo/c1' "$LOG" | grep -qF "$2" || fail "$1 的 log 要有一行含卡名與「$2」：$(cat "$LOG")"
}
expect_still() {
  round || fail "$1 rc: $(cat "$FX/out")"
  assert_eq "$(stops)" 0 "$1 不 stop：$(cat "$OPSX_FAKE_LOG")"
  assert_eq "$(redispatched)" 0 "$1 不重派：$(cat "$OPSX_FAKE_LOG")"
}
idle_memo() { printf '{"_empty_prompt":{"demo/c1":"%s"}%s}' "$(ago "$1")" "${2:-}" > "$MEMO"; }

# --- 畫面分類：一次讀取只歸一類 ---
python3 -I - "$OPSX_ROOT/bin/lib" "$SAMPLES" "$STOP" <<'PY' || fail "classify_screen 的案例有錯"
import os, sys
sys.path.insert(0, sys.argv[1])
import coordinate
samples, stop = sys.argv[2], sys.argv[3]
def sample(name):
    with open(os.path.join(samples, name), encoding="utf-8") as f:
        return f.read()
box = "─" * 10
cases = [
    (sample("dead-login-changed.txt"), "login_changed"),
    (sample("dead-empty-prompt.txt"), "empty_prompt"),
    (sample("dead-empty-prompt-agents.txt"), "empty_prompt"),
    ("⏺ x\n%s\n\n%s\n❯ \n%s\n" % (stop, box, box), "auto_continue"),
    ("Usage limit reached · limit resets 7pm\n\n%s\n❯ \n%s\n" % (box, box), "usage_limit"),
    ("⏺ x\n%s\n❯ 打到一半的字\n%s\n" % (box, box), "other"),
    ("⏺ 還在跑，沒有輸入框\n", "other"),
    ("", "other"),
    # 回話裡提到 login changed 不算：要是輸入框上方最後一行的停住訊息
    ("⏺ your login changed earlier\n⏺ 接著做\n%s\n❯ \n%s\n" % (box, box), "empty_prompt"),
]
bad = [(want, coordinate.classify_screen(text)) for text, want in cases if coordinate.classify_screen(text) != want]
for b in bad:
    print("壞案例（要, 得到）：", b)
sys.exit(1 if bad else 0)
PY

# --- 正例：死掉的畫面觸發重派 ---
rm -f "$MEMO"; screen dead-login-changed.txt; cards "[$(c1)]"
expect_redispatch "login changed" "login changed"
assert_eq "$(count '^agent prompt c1 繼續$')" 0 "login changed 不送繼續：$(cat "$OPSX_FAKE_LOG")"

screen dead-empty-prompt.txt; idle_memo 10
expect_redispatch "停在空提示滿 10 分鐘" "停在空提示"
assert_eq "$(memo_get _empty_prompt demo/c1)" "" "重派後空提示計時歸零：$(cat "$MEMO")"
# 畫面看得出 pane 死掉但在 relaunch 中不重派（反例）：同上停在空提示滿 10 分鐘，c1 的條目 2 分鐘前開始 relaunch
RL_AT="$(ago 2)"
ER='{"mode":"autopilot","agent":"claude","pane":"w5:pAP","worktree":"'"$WT"'","drive_pid":null,"relaunching_at":"'"$RL_AT"'"}'
printf '{"demo/c1":%s}' "$ER" > "$DISP"; idle_memo 10
expect_still "停在空提示滿 10 分鐘但 c1 在 relaunch 中"
grep -F ' -- ' "$LOG" | grep 'demo/c1' | grep -qF -- "$RL_AT" || fail "log 要有 -- 行含 demo/c1 與 relaunching_at：$(cat "$LOG")"
assert_eq "$(count '^opsx drive c1 ')" 0 "relaunch 中也不補 drive：$(cat "$OPSX_FAKE_LOG")"
printf '{"demo/c1":%s}' "$E" > "$DISP"

printf '⏺ x\n%s\n' "$STOP" > "$AR"; printf '{"_continued":{"w5:pAP":"%s"}}' "$(ago 10)" > "$MEMO"
expect_redispatch "送繼續滿 10 分鐘仍停住" "繼續後仍停住"
assert_eq "$(count '^agent prompt c1 繼續$')" 0 "改重派就不再送繼續：$(cat "$OPSX_FAKE_LOG")"

screen dead-empty-prompt.txt
printf '{"_usage_limit":{"seen_at":"%s","resets_at":"%s","panes":["w5:pAP"]}}' "$(ago 70)" "$(ago 10)" > "$MEMO"
expect_redispatch "用量上限過了 reset、畫面不再顯示上限" "用量上限已過"
assert_eq "$(memo_get _usage_limit seen_at)" "" "恢復後清掉暫停紀錄：$(cat "$MEMO")"
# 上限訊息沒經重置就離開畫面（捲走、只剩空提示）也算恢復，記下的時刻還沒到照樣當輪救
printf '{"_usage_limit":{"seen_at":"%s","resets_at":"%s","panes":["w5:pAP"]}}' "$(ago 10)" "$(ago -180)" > "$MEMO"
expect_redispatch "只剩空提示、記下的重置時刻未到" "用量上限已過"

# 邊界：輸入框下方的「← 3 agents」不算背景工作
screen dead-empty-prompt-agents.txt; idle_memo 10
expect_redispatch "空提示下方有 ← 3 agents" "停在空提示"

# 第一次看到空提示只起計時
rm -f "$MEMO"; screen dead-empty-prompt.txt
expect_still "第一次看到空提示"
[ -n "$(memo_get _empty_prompt demo/c1)" ] || fail "第一次看到空提示要記起算時刻：$(cat "$MEMO")"
# 畫面不再是空提示就歸零
printf '⏺ x\n%s\n❯ 打到一半\n%s\n' "──────────" "──────────" > "$AR"
expect_still "輸入框有字"
assert_eq "$(memo_get _empty_prompt demo/c1)" "" "不是空提示就清掉計時：$(cat "$MEMO")"

# 暫停中也記下顯示上限的 pane，恢復那輪才知道要救誰
rm -f "$MEMO"; printf 'Usage limit reached · limit resets 7pm\n' > "$AR"
expect_still "剛撞上限"
python3 -I -c 'import json,sys; sys.exit(0 if json.load(open(sys.argv[1]))["_usage_limit"]["panes"] == ["w5:pAP"] else 1)' "$MEMO" \
  || fail "暫停紀錄要記顯示上限的 pane：$(cat "$MEMO")"

# --- 反例：不該重派的卡不動（空提示、idle 滿 10 分鐘） ---
screen dead-empty-prompt.txt
idle_memo 10; cards "[$(c1 ',"open_gates":[{"id":"g1","opened_at":null}]')]"
expect_still "卡有 open gate"
idle_memo 10; cards "[$(c1 ',"hold":"等背景工作"')]"
expect_still "hold 是等背景工作"
ES='{"mode":"stopped","agent":"claude","pane":"w5:pAP","drive_pid":null}'
idle_memo 10; printf '{"demo/c1":%s}' "$ES" > "$DISP"
cards "[{\"slug\":\"c1\",\"stage\":\"apply\",\"section\":\"等待中\",\"hold\":\"等協調者\",\"dispatch\":$ES,\"agent_status\":\"idle\"}]"
expect_still "條目是人停的 stopped"
printf '{"demo/c1":%s}' "$E" > "$DISP"; cards "[$(c1)]"
# 暫停只看這輪畫面：c9 的 pane 顯示上限訊息讓這輪暫停，c1 的 pane 照樣停在空提示
mkcard c9; EL='{"mode":"autopilot","agent":"claude","pane":"w5:pLM","drive_pid":null}'
printf '{"demo/c1":%s,"demo/c9":%s}' "$E" "$EL" > "$DISP"; printf 'Usage limit reached · limit resets 7pm\n' > "$AR.w5:pLM"
cards "[$(c1),{\"slug\":\"c9\",\"stage\":\"apply\",\"section\":\"進行中\",\"dispatch\":$EL,\"agent_status\":\"idle\"}]"
idle_memo 10
expect_still "用量上限還在暫停中"
printf '{"demo/c1":%s}' "$E" > "$DISP"; rm -f "$AR.w5:pLM"; cards "[$(c1)]"
idle_memo 9
expect_still "idle 9 分鐘"
idle_memo 10 ',"_redispatched":{"demo/c1":"'"$(ago 5)"'"}'
expect_still "10 分鐘內已重派過一次"
printf '⏺ x\n%s\n' "$STOP" > "$AR"; printf '{"_continued":{"w5:pAP":"%s"}}' "$(ago 5)" > "$MEMO"
expect_still "送繼續才 5 分鐘"
assert_eq "$(count '^agent prompt c1 繼續$')" 0 "5 分鐘內也不再送繼續：$(cat "$OPSX_FAKE_LOG")"
# babysit 等 CI、explore 等人回話，停在空提示是正常的
screen dead-empty-prompt.txt
idle_memo 10; cards "[$(c1 ',"stage":"babysit"')]"
expect_still "babysit 停在空提示"
idle_memo 10; cards "[$(c1 ',"stage":"explore"')]"
expect_still "explore 停在空提示"
# revive 刻意不動的卡這裡也不動（D45）：drive 交回人在等人；MR 卡住歸 MR 卡住那條路
EH='{"mode":"autopilot","agent":"claude","pane":"w5:pAP","worktree":"'"$WT"'","drive_pid":null,"drive_ended":"交回人"}'
printf '{"demo/c1":%s}' "$EH" > "$DISP"
idle_memo 10; cards "[{\"slug\":\"c1\",\"stage\":\"pr\",\"section\":\"等待中\",\"hold\":\"等協調者\",\"dispatch\":$EH,\"agent_status\":\"idle\"}]"
expect_still "drive 交回人、pr 站停在空提示滿 10 分鐘"
printf '{"demo/c1":%s}' "$E" > "$DISP"
MS='{"url":"https://forge.example/mr/1","head_sha":"abc1234def","state":"open","stuck":"pipeline 紅","error":null,"merged_at":null}'
idle_memo 10; cards "[$(c1 ',"stage":"pr","mr":'"$MS")]"
expect_still "MR 卡住、pr 站停在空提示滿 10 分鐘"
# drive 收工的任何原因都不重派：收工就是 drive 已經判過這張卡不該再推
ended_still() {
  EE='{"mode":"autopilot","agent":"claude","pane":"w5:pAP","worktree":"'"$WT"'","drive_pid":null,"drive_ended":"'"$1"'"}'
  printf '{"demo/c1":%s}' "$EE" > "$DISP"
  idle_memo 10; cards "[{\"slug\":\"c1\",\"stage\":\"apply\",\"section\":\"等待中\",\"hold\":\"等協調者\",\"dispatch\":$EE,\"agent_status\":\"idle\"}]"
  expect_still "drive_ended $1、apply 站停在空提示滿 10 分鐘"
}
ended_still 交回人
ended_still 已合併
ended_still 已拆卡
ended_still 可以合併
ended_still 卡目錄不在
ended_still 不是自己的 agent
ended_still 人手動停
printf '{"demo/c1":%s}' "$E" > "$DISP"
# MR 狀態查不到（error 或升級前沒有 stuck 欄位）：分不出卡住沒有，revive 與重派這輪都不動
stuck_memo() { idle_memo 10 ',"_stuck":{"demo/c1":"'"$(ago 11)"'"}'; }
MQ='{"url":"https://forge.example/mr/1","head_sha":"abc1234def","state":"open","stuck":null,"error":"glab: timeout","merged_at":null}'
stuck_memo; cards "[$(c1 ',"mr":'"$MQ")]"
expect_still "MR 快取帶 error"
assert_eq "$(count '^opsx relaunch c1')" 0 "MR 查不到不 relaunch：$(cat "$OPSX_FAKE_LOG")"
grep 'demo/c1' "$LOG" | grep -qF 'MR 狀態查不到' || fail "log 要記 MR 狀態查不到：$(cat "$LOG")"
# 連續查不到滿 REDISPATCH_MINUTES：通知人一次，再一輪不重送，卡照舊不重開
python3 -I -c 'import json,sys; m=json.load(open(sys.argv[1])); m["_mr_unknown"]["demo/c1"]=sys.argv[2]; json.dump(m,open(sys.argv[1],"w"))' "$MEMO" "$(ago 11)"
: > "$OPSX_FAKE_LOG"; round || fail "rc: $(cat "$FX/out")"
assert_eq "$(grep -c '^notification show \[demo/c1\]' "$OPSX_FAKE_LOG")" 1 "連續查不到要通知一次：$(cat "$OPSX_FAKE_LOG")"
assert_eq "$(count '^opsx relaunch c1')" 0 "通知後照舊不 relaunch"
: > "$OPSX_FAKE_LOG"; round || fail "rc: $(cat "$FX/out")"
assert_eq "$(grep -c '^notification show \[demo/c1\]' "$OPSX_FAKE_LOG")" 0 "同一個原因不重複通知：$(cat "$OPSX_FAKE_LOG")"
MO='{"url":"https://forge.example/mr/1","head_sha":"abc1234def","state":"open","error":null,"merged_at":null}'
stuck_memo; cards "[$(c1 ',"mr":'"$MO")]"
expect_still "MR 快取沒有 stuck 欄位"
MN='{"url":"https://forge.example/mr/1","head_sha":"abc1234def","state":"open","stuck":null,"error":null,"merged_at":null}'
stuck_memo; cards "[$(c1 ',"mr":'"$MN")]"
expect_redispatch "MR 查得到、沒卡住" "停在空提示"
rm -f "$MEMO"
cards "[$(c1)]"
# drive 還活著：可能正睡著等下一次輪詢，停在空提示不算死（D35）；login changed 照舊重派
use_fakes ps
sleep 60 & live=$!
export OPSX_TEST_PS_CMD="bash /x/bin/opsx drive c1"
ED='{"mode":"autopilot","agent":"claude","pane":"w5:pAP","worktree":"'"$WT"'","drive_pid":'"$live"'}'
printf '{"demo/c1":%s}' "$ED" > "$DISP"
idle_memo 10; cards "[{\"slug\":\"c1\",\"stage\":\"apply\",\"section\":\"等待中\",\"hold\":\"等協調者\",\"dispatch\":$ED,\"agent_status\":\"idle\"}]"
expect_still "drive 活著、停在空提示滿 10 分鐘"
# 用量上限恢復那輪也一樣（D38）
printf '{"_usage_limit":{"seen_at":"%s","resets_at":"%s","panes":["w5:pAP"]}}' "$(ago 70)" "$(ago 10)" > "$MEMO"
expect_still "drive 活著、用量上限已過、停在空提示"
screen dead-login-changed.txt; rm -f "$MEMO"
expect_redispatch "drive 活著、login changed" "login changed"
kill "$live"; unset OPSX_TEST_PS_CMD
rm -f "$MEMO"; screen dead-empty-prompt.txt
printf '{"demo/c1":%s}' "$E" > "$DISP"; cards "[$(c1)]"
# 用量上限恢復那輪：暫停時顯示過上限，但這輪畫面正常、或 hold 在等外面，是健康的 pane（兩個條件各缺一個都不算死）
limit_over() { printf '{"_usage_limit":{"seen_at":"%s","resets_at":"%s","panes":["w5:pAP"]}}' "$(ago 70)" "$(ago 10)" > "$MEMO"; }
printf '⏺ x\n%s\n❯ 打到一半\n%s\n' "──────────" "──────────" > "$AR"
limit_over; cards "[$(c1)]"
expect_still "用量上限已過、畫面正常、hold 等協調者"
screen dead-empty-prompt.txt
limit_over; cards "[$(c1 ',"hold":"等 CI"')]"
expect_still "用量上限已過、停在空提示、hold 等 CI"
cards "[$(c1)]"
# 同一輪叫醒過（woken）的 pane 接著會工作：停在空提示滿 10 分鐘也不算死。這裡是補按 Enter 叫醒的
sed 's/^❯$/❯ 跑完了/' "$SAMPLES/dead-empty-prompt.txt" > "$FX/once"
export OPSX_TEST_AGENT_READ_ONCE="$FX/once"
EW='{"mode":"autopilot","agent":"claude","pane":"w5:pAP","worktree":"'"$WT"'","drive_pid":null,"last_prompt":"跑完了","last_prompt_at":"'"$(ago 3)"'"}'
printf '{"demo/c1":%s}' "$EW" > "$DISP"
idle_memo 10; cards "[{\"slug\":\"c1\",\"stage\":\"apply\",\"section\":\"等待中\",\"hold\":\"等協調者\",\"dispatch\":$EW,\"agent_status\":\"idle\"}]"
expect_still "這輪補按 Enter 叫醒過的 pane"
assert_eq "$(count '^pane send-keys w5:pAP enter$')" 1 "這輪要先補按 Enter 叫醒它：$(cat "$OPSX_FAKE_LOG")"
unset OPSX_TEST_AGENT_READ_ONCE
# 不能重派的 pane（互動卡）停在 login changed：照舊送「繼續」，不重派；10 分鐘內不再送（D32）
EI='{"mode":"interactive","agent":"claude","pane":"w5:pAP","worktree":"'"$WT"'","drive_pid":null}'
printf '{"demo/c1":%s}' "$EI" > "$DISP"; rm -f "$MEMO"; screen dead-login-changed.txt
cards "[{\"slug\":\"c1\",\"stage\":\"apply\",\"section\":\"等待中\",\"hold\":\"等協調者\",\"dispatch\":$EI,\"agent_status\":\"idle\"}]"
expect_still "互動卡停在 login changed"
assert_eq "$(count '^agent prompt c1 繼續$')" 1 "互動卡 login changed 要送繼續：$(cat "$OPSX_FAKE_LOG")"
expect_still "互動卡 login changed 第二輪"
assert_eq "$(count '^agent prompt c1 繼續$')" 0 "10 分鐘內不再送繼續：$(cat "$OPSX_FAKE_LOG")"
rm -f "$MEMO"
printf '{"demo/c1":%s}' "$E" > "$DISP"; cards "[$(c1)]"

# --- 共用現有重派的限制：REVIVE_LIMIT、同時上限 ---
screen dead-login-changed.txt
printf '{"_revived":{"demo/c1":{"n":2,"stage":"apply"}}}' > "$MEMO"
expect_still "已重開 REVIVE_LIMIT 次"
grep 'demo/c1' "$LOG" | grep -qF '重開 2 次仍卡住' || fail "達 REVIVE_LIMIT 要記 ?? 給人看：$(cat "$LOG")"
assert_grep 'notification show' "$OPSX_FAKE_LOG"
rm -f "$MEMO"
printf '{"demo/c1":%s,"demo/busy":{"mode":"autopilot","agent":"claude","pane":"w2:p1","worktree":"/Users/dev/code/rag-demo","drive_pid":null}}' "$E" > "$DISP"
printf '1\n' > "$OPSX_STATE_DIR/max-working"
# 卡自己的 pane 活著時換掉不多佔名額；herdr 沒有它的 agent，新 pane 才多佔一個
export OPSX_TEST_HERDR_AGENTS="$SAMPLES/agent-list.json"
expect_still "名額滿了"
grep -qF '達上限 1' "$LOG" || fail "名額滿要記達上限：$(cat "$LOG")"
export OPSX_TEST_HERDR_AGENTS="$AGENTS"
rm -f "$OPSX_STATE_DIR/max-working"; printf '{"demo/c1":%s}' "$E" > "$DISP"
# 重派成功要算一次重開，跟 revive 共用 REVIVE_LIMIT
rm -f "$MEMO"
expect_redispatch "login changed 重派" "login changed"
python3 -I -c 'import json,sys; sys.exit(0 if json.load(open(sys.argv[1]))["_revived"]["demo/c1"]["n"] == 1 else 1)' "$MEMO" \
  || fail "重派後 _revived 要加一：$(cat "$MEMO")"
echo ok
