#!/usr/bin/env bash
# 單卡重派要看 opsx dispatch 的退出碼：失敗不記 _redispatched、同一輪通知。
# 驗收：openspec/changes/me-20261111-1824/specs/coordinate-redispatch-rc/spec.md
source "$(dirname "${BASH_SOURCE[0]}")/coordinate-fixture.sh"

mkcard u
cards '[{"slug":"u","section":"進行中","dispatch":'"$D"',"agent_status":"unknown"}]'
# 通知送到協調者（agent prompt）或退回桌面通知（協調者不在時 agent get 就知道，不會先試 prompt）都算一次
NOTIFY='^(agent prompt|notification show) '
# 重開的斷言只數「仍卡住」：fixture 的 D 沒有 drive_pid，連跑幾輪時補 drive 的通知會混進來
STUCK_NOTIFY='^(agent prompt|notification show) .*仍卡住'

# dispatch 失敗：不記 _redispatched，通知一次
OPSX_TEST_FAIL_dispatch='herdr tab create 失敗' round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch')" 1 "要試一次重派"
assert_eq "$(memo_get _redispatched demo/u)" "" "失敗不能記 _redispatched：$(cat "$MEMO" 2>/dev/null)"
assert_eq "$(count "$NOTIFY")" 1 "失敗要通知：$(cat "$OPSX_FAKE_LOG")"
grep '??' "$LOG" | grep -q 'demo/u' || fail "要記 ??：$(cat "$LOG")"
# 下一輪還是失敗：不重複通知
OPSX_TEST_FAIL_dispatch='herdr tab create 失敗' round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count "$NOTIFY")" 0 "同一件事不重複通知"

# dispatch 成功：記 _redispatched，不通知
rm -f "$MEMO"
round || fail "rc: $(cat "$FX/out")"
[ -n "$(memo_get _redispatched demo/u)" ] || fail "成功要記 _redispatched：$(cat "$MEMO")"
assert_eq "$(count "$NOTIFY")" 0 "成功不通知"
# 重派沿用卡的派工模式（D7）：互動卡 pane 不在，重派後仍是 interactive，autopilot 卡仍是 autopilot
assert_grep '^opsx dispatch u .*--mode autopilot' "$OPSX_FAKE_LOG"
rm -f "$MEMO"
cards '[{"slug":"u","section":"進行中","dispatch":'"${D/autopilot/interactive}"',"agent_status":"unknown"}]'
round || fail "rc: $(cat "$FX/out")"
assert_grep '^opsx dispatch u .*--mode interactive' "$OPSX_FAKE_LOG"

# idle 太久重開（Scenario Outline，coordinate-revive-stuck-in-progress D2）：等協調者滿 10 分鐘重開，重開 2 次後只通知 lead 一次
ago() { python3 -I -c 'import datetime,sys; print((datetime.datetime.now().astimezone()-datetime.timedelta(minutes=int(sys.argv[1]))).isoformat(timespec="seconds"))' "$1"; }
revived_n() { jq -r '._revived["demo/u"].n // ""' "$MEMO"; }
# drive 已收工（已拆卡）：協調者不補 drive，只看重開的計數（剛補 drive 的那輪不重開，另有案例）
DE="${D/\}/,\"drive_ended\":\"已拆卡\"\}}"
stuck() { # <分鐘> <已重開> <重派次數> <通知次數>
  rm -f "$MEMO"
  printf '{"_stuck":{"demo/u":"%s"},"_revived":{"demo/u":{"n":%s,"stage":"apply"}}}' "$(ago "$1")" "$2" > "$MEMO"
  cards '[{"slug":"u","section":"等待中","hold":"等協調者","dispatch":'"$DE"',"agent_status":"idle"}]'
  round || fail "rc: $(cat "$FX/out")"
  assert_eq "$(count '^opsx dispatch u ')" "$3" "等協調者 $1 分鐘、重開過 $2 次的重派次數：$(cat "$OPSX_FAKE_LOG")"
  assert_eq "$(count "$STUCK_NOTIFY")" "$4" "等協調者 $1 分鐘、重開過 $2 次的通知次數：$(cat "$OPSX_FAKE_LOG")"
}
stuck 15 0 1 0
assert_eq "$(revived_n)" 1 "重開一次記 1：$(cat "$MEMO")"
stuck 15 1 1 0
assert_eq "$(revived_n)" 2 "再重開記 2：$(cat "$MEMO")"
stuck 5 0 0 0
stuck 10 0 1 0
stuck 9 0 0 0
stuck 15 2 0 1
grep -q '重開 2 次仍卡住' "$OPSX_FAKE_LOG" || fail "通知寫重開 2 次仍卡住：$(cat "$OPSX_FAKE_LOG")"
# 重開 2 次後只通知一次（反例）：上一輪已通知過，這輪不重開也不再通知
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch u ')" 0 "重開滿 2 次不再重開"
assert_eq "$(count "$STUCK_NOTIFY")" 0 "已通知過不再通知：$(cat "$OPSX_FAKE_LOG")"
# 這輪剛補起 drive：先讓 drive 推，同一輪不再停掉重派（D2、D50）
rm -f "$MEMO"; printf '{"_stuck":{"demo/u":"%s"}}' "$(ago 15)" > "$MEMO"
cards '[{"slug":"u","section":"等待中","hold":"等協調者","dispatch":'"$D"',"agent_status":"idle"}]'
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx drive u ') $(count '^opsx (dispatch|stop) u ')" "1 0" "剛補 drive 的那輪不重派：$(cat "$OPSX_FAKE_LOG")"
# 進行中名額滿了：重派也要佔名額，不 stop 不 dispatch；等名額的時間不算卡住，計時停在剛滿 10 分鐘（D50）
rm -f "$MEMO"; printf '{"_stuck":{"demo/u":"%s"}}' "$(ago 40)" > "$MEMO"
printf '1\n' > "$OPSX_STATE_DIR/max-working"
mkdir -p "$FX/wt/busy"
printf '{"demo/busy":{"mode":"autopilot","agent":"claude","pane":"w1:p9","drive_pid":null,"worktree":"%s"}}' "$FX/wt/busy" > "$DISP"
printf '{"id":"cli:agent:list","result":{"agents":[{"pane_id":"w1:p9","agent_status":"working","cwd":"%s"}],"type":"agent_list"}}' "$FX/wt/busy" > "$FX/agents.json"
export OPSX_TEST_HERDR_AGENTS="$FX/agents.json"
cards '[{"slug":"u","section":"等待中","hold":"等協調者","dispatch":'"$DE"',"agent_status":"idle"}]'
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx (dispatch|stop) u ')" 0 "名額滿了不重派：$(cat "$OPSX_FAKE_LOG")"
grep -q '達上限 1，demo/u' "$LOG" || fail "要記等名額：$(cat "$LOG")"
assert_eq "$(python3 -I -c 'import datetime,json,sys; s=json.load(open(sys.argv[1]))["_stuck"]["demo/u"]; print(round((datetime.datetime.now().astimezone()-datetime.datetime.fromisoformat(s)).total_seconds()/60))' "$MEMO")" 10 "等名額時計時停在 10 分鐘：$(cat "$MEMO")"
# 名額空出來：下一輪就重派，不用再等 10 分鐘
rm -f "$OPSX_STATE_DIR/max-working" "$DISP"; unset OPSX_TEST_HERDR_AGENTS
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch u ')" 1 "名額空了就重派：$(cat "$OPSX_FAKE_LOG")"
# 補過的 drive 沒起來、這輪開 drive-down：collect 的 open_gates 還沒有這題，revive 這輪也不重派，不再起第二支 drive（D50）
rm -f "$MEMO" "$R/openspec/changes/u/gates.md"
printf '{"_stuck":{"demo/u":"%s"},"_drove":{"demo/u":"%s"}}' "$(ago 15)" "$(ago 20)" > "$MEMO"
cards '[{"slug":"u","section":"等待中","hold":"等協調者","dispatch":'"$D"',"agent_status":"idle"}]'
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(grep -c '^## drive-down-[0-9]*$' "$R/openspec/changes/u/gates.md")" 1 "這輪要開 drive-down：$(cat "$LOG")"
assert_eq "$(count '^opsx (drive|dispatch|stop) u ')" 0 "開 drive-down 那輪不重派：$(cat "$OPSX_FAKE_LOG")"
rm -f "$R/openspec/changes/u/gates.md"
# 第一次看到等協調者：記下時間，不重開
rm -f "$MEMO"
cards '[{"slug":"u","section":"等待中","hold":"等協調者","dispatch":'"$D"',"agent_status":"idle"}]'
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch u ')" 0 "第一次看到不重開"
[ -n "$(memo_get _stuck demo/u)" ] || fail "要記第一次看到的時間：$(cat "$MEMO")"
# 不再等協調者、站別沒動（重派後新 pane 一時在工作）：只清計時，重開次數留著
cards '[{"slug":"u","section":"進行中","hold":null,"dispatch":'"$D"',"agent_status":"working"}]'
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(memo_get _stuck demo/u)" "" "不再等協調者清掉計時：$(cat "$MEMO")"

# 照真實順序跑：卡住 → 重派 → working → 卡住 → 重派 → working → 卡住，第三次卡住只通知一次（R1.2）
age_memo() { jq --arg t "$(ago "$2")" "$1 = \$t" "$MEMO" > "$FX/memo.tmp"; mv "$FX/memo.tmp" "$MEMO"; }
idle_round() { cards '[{"slug":"u","section":"等待中","hold":"等協調者","dispatch":'"$DE"',"agent_status":"idle"}]'; round || fail "rc: $(cat "$FX/out")"; }
work_round() { cards '[{"slug":"u","section":"進行中","hold":null,"stage":"'"${1:-apply}"'","dispatch":'"$DE"',"agent_status":"working"}]'; round || fail "rc: $(cat "$FX/out")"; }
rm -f "$MEMO"; : > "$FX/seq"
idle_round; age_memo '._stuck["demo/u"]' 15
idle_round; count '^opsx dispatch u ' >> "$FX/seq"; age_memo '._redispatched["demo/u"]' 11
work_round
idle_round; age_memo '._stuck["demo/u"]' 15
idle_round; count '^opsx dispatch u ' >> "$FX/seq"; age_memo '._redispatched["demo/u"]' 11
work_round
idle_round; age_memo '._stuck["demo/u"]' 15
idle_round; count '^opsx dispatch u ' >> "$FX/seq"; count "$STUCK_NOTIFY" >> "$FX/seq"
assert_eq "$(tr '\n' ' ' < "$FX/seq")" "1 1 0 1 " "真實循環：重派、重派、第三次卡住通知 lead：$(cat "$MEMO")"
# 站別往前（apply 走到 review）才算恢復：清掉次數與「重開 2 次仍卡住」的通知鍵（R1.1）
work_round review
assert_eq "$(revived_n)" "" "站別往前清掉重開次數：$(cat "$MEMO")"
assert_eq "$(jq -r '[._notified | keys[] | select(startswith("demo/u/stuck-revive/"))] | length' "$MEMO")" 0 "站別往前清掉 stuck-revive 通知鍵：$(cat "$MEMO")"
# 恢復後又卡住、再重開滿 2 次：lead 收到第二次通知
jq --arg t "$(ago 15)" '._stuck["demo/u"] = $t | ._revived["demo/u"] = {"n":2,"stage":"review"}' "$MEMO" > "$FX/memo.tmp"; mv "$FX/memo.tmp" "$MEMO"
cards '[{"slug":"u","section":"等待中","hold":"等協調者","stage":"review","dispatch":'"$DE"',"agent_status":"idle"}]'
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count "$STUCK_NOTIFY")" 1 "恢復後再卡住重開滿 2 次，再通知一次：$(cat "$OPSX_FAKE_LOG")"

# 同一站恢復也算（R3.1）：重開滿 2 次、通知過的卡離開進行中／等待中一輪，再卡住 15 分鐘就重開
printf '{"_revived":{"demo/u":{"n":2,"stage":"apply"}},"_notified":{"demo/u/stuck-revive/2":"%s"}}' "$(ago 30)" > "$MEMO"
cards '[{"slug":"u","section":"待處理","hold":null,"stage":"apply","dispatch":'"$D"',"agent_status":"idle"}]'
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(revived_n)" "" "離開進行中／等待中清掉重開次數：$(cat "$MEMO")"
jq --arg t "$(ago 15)" '._stuck["demo/u"] = $t' "$MEMO" > "$FX/memo.tmp"; mv "$FX/memo.tmp" "$MEMO"
cards '[{"slug":"u","section":"等待中","hold":"等協調者","stage":"apply","dispatch":'"$DE"',"agent_status":"idle"}]'
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch u ')" 1 "同一站恢復後再卡住要重開：$(cat "$OPSX_FAKE_LOG")"

# 站別往回退不歸零（D51）：review 重開 2 次後被退回 apply，再卡住不重開、通知人；紀錄留在 review
printf '{"_stuck":{"demo/u":"%s"},"_revived":{"demo/u":{"n":2,"stage":"review"}}}' "$(ago 15)" > "$MEMO"
cards '[{"slug":"u","section":"等待中","hold":"等協調者","stage":"apply","dispatch":'"$DE"',"agent_status":"idle"}]'
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch u ') $(count "$STUCK_NOTIFY")" "0 1" "退回 apply 不歸零、通知人：$(cat "$OPSX_FAKE_LOG")"
assert_eq "$(jq -r '._revived["demo/u"].stage' "$MEMO")" review "往回退紀錄留在 review：$(cat "$MEMO")"
# 退回後重開 1 次，紀錄仍記到過最遠的 review
printf '{"_stuck":{"demo/u":"%s"},"_revived":{"demo/u":{"n":1,"stage":"review"}}}' "$(ago 15)" > "$MEMO"
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch u ') $(revived_n) $(jq -r '._revived["demo/u"].stage' "$MEMO")" "1 2 review" "退回後重開接著算：$(cat "$MEMO")"

# drive 以交回人收工的卡等協調者滿 15 分鐘也不重開，交回人就等人（D22）；已拆卡這類其他收工原因照常重開
rm -f "$MEMO"; printf '{"_stuck":{"demo/u":"%s"}}' "$(ago 15)" > "$MEMO"
cards '[{"slug":"u","section":"等待中","hold":"等協調者","dispatch":'"${D/\}/,\"drive_ended\":\"交回人\"\}}"',"agent_status":"idle"}]'
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch u ')" 0 "drive 交回人的卡不重開：$(cat "$OPSX_FAKE_LOG")"
rm -f "$MEMO"; printf '{"_stuck":{"demo/u":"%s"}}' "$(ago 15)" > "$MEMO"
cards '[{"slug":"u","section":"等待中","hold":"等協調者","dispatch":'"${D/\}/,\"drive_ended\":\"已拆卡\"\}}"',"agent_status":"idle"}]'
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch u ')" 1 "drive 已拆卡收工的卡照常重開：$(cat "$OPSX_FAKE_LOG")"

# 派出去還在 explore／grill／propose 的 autopilot 卡閒著時在待指派、hold 是 null，滿 10 分鐘照樣重開（R6.2）；agent 在工作（進行中）不重開
# 重開走 relaunch 接回原 session，不開新 session 丟 context（D40）
rm -f "$MEMO"; printf '{"_stuck":{"demo/u":"%s"}}' "$(ago 15)" > "$MEMO"
cards '[{"slug":"u","section":"待指派","hold":null,"stage":"grill","dispatch":'"$DE"',"agent_status":"idle"}]'
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx relaunch u ') $(count '^opsx (dispatch|stop) u ')" "1 0" "grill 站閒著滿 10 分鐘要 relaunch、不重派：$(cat "$OPSX_FAKE_LOG")"
assert_eq "$(revived_n)" 1 "重開記 1，待指派不算離開：$(cat "$MEMO")"
assert_eq "$(jq -r '._relaunched."demo/u" // "none"' "$MEMO")" none "relaunch 成功不記 _relaunched，免得 check_args 當成沒修好：$(cat "$MEMO")"
# relaunch 失敗：記 ??、不算一次重開，通知人
rm -f "$MEMO"; printf '{"_stuck":{"demo/u":"%s"}}' "$(ago 15)" > "$MEMO"
OPSX_TEST_FAIL_relaunch="pane 不在" round || fail "rc: $(cat "$FX/out")"
assert_eq "$(jq -r '._revived."demo/u" // "none"' "$MEMO")" none "relaunch 失敗不算重開：$(cat "$MEMO")"
grep '??' "$LOG" | grep -q 'relaunch' || fail "relaunch 失敗要記 ??：$(cat "$LOG")"
assert_eq "$(count '^notification show \[demo/u\] relaunch 失敗')" 1 "relaunch 失敗要通知：$(cat "$OPSX_FAKE_LOG")"
# 一直失敗只通知一次（同一站）
OPSX_TEST_FAIL_relaunch="pane 不在" round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^notification show .*relaunch 失敗')" 0 "relaunch 同一站失敗只通知一次：$(cat "$OPSX_FAKE_LOG")"
# 失敗後 RELAUNCH_MINUTES 內不再試（D2）
assert_eq "$(count '^opsx relaunch u ')" 0 "relaunch 失敗後節流內不再試：$(cat "$OPSX_FAKE_LOG")"
rm -f "$MEMO"; printf '{"_stuck":{"demo/u":"%s"}}' "$(ago 15)" > "$MEMO"
cards '[{"slug":"u","section":"進行中","hold":null,"stage":"grill","dispatch":'"$D"',"agent_status":"working"}]'
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch u ')" 0 "grill 站在工作不重開：$(cat "$OPSX_FAKE_LOG")"

# --- relaunch 中的 pane 這一輪不動（revive-relaunch-in-flight）---
rl_u() { printf '{"demo/u":{"mode":"autopilot","agent":"claude","pane":"w1:p1","drive_pid":null,"relaunching_at":"%s"}}' "$(ago "$1")" > "$DISP"; }
# relaunch 中 revive 不 relaunch 也不補 drive（反例）：grill 站閒了 15 分鐘、沒有 drive，條目 2 分鐘前開始 relaunch
rm -f "$MEMO"; printf '{"_stuck":{"demo/u":"%s"}}' "$(ago 15)" > "$MEMO"; rl_u 2
RL_AT="$(jq -r '."demo/u".relaunching_at' "$DISP")"
cards '[{"slug":"u","section":"待指派","hold":null,"stage":"grill","dispatch":'"$D"',"agent_status":"idle"}]'
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx relaunch u ') $(count '^opsx drive u ')" "0 0" "relaunch 中不 relaunch、不補 drive：$(cat "$OPSX_FAKE_LOG")"
assert_eq "$(count 'relaunch 失敗')" 0 "relaunch 中不通知 relaunch 失敗：$(cat "$OPSX_FAKE_LOG")"
grep -F ' -- ' "$LOG" | grep 'demo/u' | grep -qF -- "$RL_AT" || fail "log 要有 -- 行含 demo/u 與 relaunching_at：$(cat "$LOG")"
# relaunch 中 apply 以後的卡也不補 drive（反例）：apply、等協調者，條目 1 分鐘前開始 relaunch
rm -f "$MEMO" "$R/openspec/changes/u/gates.md"; rl_u 1
cards '[{"slug":"u","section":"等待中","hold":"等協調者","stage":"apply","dispatch":'"$D"',"agent_status":"idle"}]'
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx drive u ')" 0 "relaunch 中 apply 的卡不補 drive：$(cat "$OPSX_FAKE_LOG")"
[ ! -f "$R/openspec/changes/u/gates.md" ] || fail "relaunch 中不開 drive-down gate：$(cat "$R/openspec/changes/u/gates.md")"
# relaunch 標記過期照常 revive（Scenario Outline，正例＋反例）：drive 已收工，只看 relaunch
rl_revive() { # <站> <分鐘前> <relaunch 次數> <說明>
  rm -f "$MEMO"; printf '{"_stuck":{"demo/u":"%s"}}' "$(ago 15)" > "$MEMO"; rl_u "$2"
  cards '[{"slug":"u","section":"待指派","hold":null,"stage":"'"$1"'","dispatch":'"$DE"',"agent_status":"idle"}]'
  round || fail "rc: $(cat "$FX/out")"
  assert_eq "$(count '^opsx relaunch u ')" "$3" "$4：$(cat "$OPSX_FAKE_LOG")"
}
rl_revive explore 2 0 "標記 2 分鐘前，不 relaunch"
rl_revive grill 11 1 "標記 11 分鐘前，照常 relaunch"
rl_revive propose 9 0 "標記 9 分鐘前仍算 relaunch 中"
rl_revive propose 10 1 "標記滿 10 分鐘當殘留，照常 relaunch"
# relaunch 結束後卡住計時照舊累計（正例）：relaunch 中那輪不重設 _stuck，標記清掉的下一輪滿 10 分鐘就 relaunch
rm -f "$MEMO"; S8="$(ago 11)"; printf '{"_stuck":{"demo/u":"%s"}}' "$S8" > "$MEMO"; rl_u 3
cards '[{"slug":"u","section":"待指派","hold":null,"stage":"grill","dispatch":'"$DE"',"agent_status":"idle"}]'
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx relaunch u ') $(memo_get _stuck demo/u)" "0 $S8" "relaunch 中不 relaunch、計時不重設：$(cat "$MEMO")"
printf '{"demo/u":{"mode":"autopilot","agent":"claude","pane":"w1:p1","drive_pid":null}}' > "$DISP"
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx relaunch u ')" 1 "標記清掉後照舊累計的計時滿了就 relaunch：$(cat "$OPSX_FAKE_LOG")"
rm -f "$MEMO" "$DISP"

# 補 drive 也算這輪派數（R6.1，D5）：7 張沒 drive 的進行中卡同一輪只補 MAX_DISPATCH（6）張，剩下的下輪
mkcard d1 d2 d3 d4 d5 d6 d7; rm -f "$MEMO"
cards "$(jq -nc --argjson d "$D" '[range(1;8) | {slug: "d\(.)", section: "進行中", dispatch: ($d | .pane = "w1:q\(.)"), agent_status: "working"}]')"
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx drive d[0-9] ')" 6 "一輪只補 6 個 drive：$(cat "$OPSX_FAKE_LOG")"
grep -q '這輪派滿' "$LOG" || fail "超過的卡要記下輪補：$(cat "$LOG")"
rm -rf "$R/openspec/changes/d1" "$R/openspec/changes/d2" "$R/openspec/changes/d3" "$R/openspec/changes/d4" "$R/openspec/changes/d5" "$R/openspec/changes/d6" "$R/openspec/changes/d7"

# 有 open gate 的卡等協調者滿 15 分鐘也不重開：卡住的是 gate，重開 pane 解不了（D9）
rm -f "$MEMO"; printf '{"_stuck":{"demo/u":"%s"}}' "$(ago 15)" > "$MEMO"
cards '[{"slug":"u","section":"等待中","hold":"等協調者","open_gates":[{"id":"g1","opened_at":null}],"dispatch":'"$D"',"agent_status":"idle"}]'
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch u ')" 0 "有 open gate 不重開：$(cat "$OPSX_FAKE_LOG")"
rm -f "$MEMO"

# --- coordinate-redispatch：派失敗記時刻與次數、第一次通知、REVIVE_LIMIT 次停派（Scenario Outline，正例＋反例）---
mkcard c1 n1 m1 m2 r1 r2
FAILN='^(agent prompt|notification show) .*派不出去'
LIMITN='^(agent prompt|notification show) .*派了 2 次都失敗，要人看'
fails_n() { jq -r --arg k "demo/$1" '._dispatch_fails[$k] // ""' "$MEMO"; }
failed_at() { jq -r --arg k "demo/$1" '._redispatch_failed[$k] // ""' "$MEMO"; }
fail_memo() { printf '{"_redispatch_failed":{"demo/%s":"%s"},"_dispatch_fails":{"demo/%s":%s}}' "$1" "$(ago "$2")" "$1" "$3"; }
CS='{"demo/c1":{"mode":"stopped","stopped_by":"coordinate","stopped_mode":"autopilot","agent":"claude","pane":"w1:p5"}}'
c1_round() { # <memo JSON> [這輪 opsx dispatch 的失敗訊息]
  printf '%s' "$1" > "$MEMO"; printf '%s' "$CS" > "$DISP"
  cards '[{"slug":"c1","section":"待指派"}]'
  if [ -n "${2:-}" ]; then OPSX_TEST_FAIL_dispatch="$2" round || fail "rc: $(cat "$FX/out")"; else round || fail "rc: $(cat "$FX/out")"; fi
}
c1_round '{}' 'herdr tab create 失敗'
assert_eq "$(count '^opsx dispatch c1 ')" 1 "沒有失敗紀錄：派一次：$(cat "$OPSX_FAKE_LOG")"
assert_eq "$(fails_n c1)" 1 "失敗記次數 1：$(cat "$MEMO")"
[ -n "$(failed_at c1)" ] || fail "失敗記時刻：$(cat "$MEMO")"
assert_eq "$(count "$FAILN")" 1 "第一次失敗通知派不出去：$(cat "$OPSX_FAKE_LOG")"
c1_round "$(fail_memo c1 3 1)"
assert_eq "$(count '^opsx dispatch c1 ')" 0 "3 分鐘前失敗不派：$(cat "$OPSX_FAKE_LOG")"
grep 'demo/c1' "$LOG" | grep -q '重派失敗，10 分鐘後再試' || fail "要記 10 分鐘後再試：$(cat "$LOG")"
c1_round "$(fail_memo c1 12 1)"
assert_eq "$(count '^opsx dispatch c1 ')" 1 "12 分鐘前失敗：派一次：$(cat "$OPSX_FAKE_LOG")"
assert_eq "$(fails_n c1) $(failed_at c1)" " " "派成功清掉時刻與次數：$(cat "$MEMO")"
c1_round "$(fail_memo c1 10 1)" '又失敗'
assert_eq "$(count '^opsx dispatch c1 ')" 1 "剛好 10 分鐘：再派一次：$(cat "$OPSX_FAKE_LOG")"
assert_eq "$(fails_n c1)" 2 "次數記成 2：$(cat "$MEMO")"
assert_eq "$(count "$LIMITN") $(count "$FAILN")" "1 0" "到上限通知要人看一次、不再通知派不出去：$(cat "$OPSX_FAKE_LOG")"
c1_round "$(fail_memo c1 30 2)" '又失敗'
assert_eq "$(count '^opsx dispatch c1 ') $(count "$LIMITN")" "0 0" "到上限停派、不再通知：$(cat "$OPSX_FAKE_LOG")"
grep -qF -- '-- demo/c1 派了 2 次都失敗，不再派，等人處理' "$LOG" || fail "到上限要記派卡失敗到上限：$(cat "$LOG")"
# 派卡失敗上限有自己的常數（specs/coordinate-runtime-edges「派卡失敗上限有自己的常數」）：重開上限改成 1，失敗 1 次的卡照樣重派
python3 -I - "$OPSX_ROOT/bin/lib" "$OPSX_STATE_DIR" <<'PY' || fail "改重開上限不能改到派卡失敗上限"
import datetime, sys
sys.path.insert(0, sys.argv[1])
import coordinate
coordinate.REVIVE_LIMIT = 1
r = coordinate.Round(sys.argv[2], True)
r.dispatch_file = {}
r.memo = {"_dispatch_fails": {"demo/c1": 1}, "_fail_start": {},
          "_redispatch_failed": {"demo/c1": (r.now - datetime.timedelta(minutes=12)).isoformat(timespec="seconds")}}
got = r.redispatch_failed("demo/c1")
assert got is None, "失敗 1 次、重開上限 1：要照樣重派，得到 %r" % got
r.memo["_dispatch_fails"]["demo/c1"] = coordinate.DISPATCH_FAIL_LIMIT
got = r.redispatch_failed("demo/c1")
assert got == "派了 %d 次都失敗" % coordinate.DISPATCH_FAIL_LIMIT, got
assert r.failed_line("demo/c1", got).endswith("不再派，等人處理"), r.failed_line("demo/c1", got)
PY
# 到上限後人在看板重派過（條目的 started_at 跟失敗時記下的不同）：歸零，協調者照常重派（R6.3）
c1_round "$(fail_memo c1 30 1)" '又失敗'
assert_eq "$(fails_n c1) $(jq -r '._fail_start | has("demo/c1")' "$MEMO")" "2 true" "到上限時記下條目的 started_at：$(cat "$MEMO")"
HUMAN='{"demo/c1":{"mode":"stopped","stopped_by":"coordinate","stopped_mode":"autopilot","agent":"claude","pane":"w1:p5","started_at":"2026-12-03T10:00:00+08:00"}}'
printf '%s' "$(jq -c '._fail_start["demo/c1"] = null' "$MEMO")" > "$MEMO.new"
printf '%s' "$HUMAN" > "$DISP"; cards '[{"slug":"c1","section":"待指派"}]'; mv "$MEMO.new" "$MEMO"
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch c1 ')" 1 "人重派過、started_at 換了：照常重派：$(cat "$LOG")"
assert_eq "$(fails_n c1) $(failed_at c1)" " " "人重派過清掉次數與時刻：$(cat "$MEMO")"
# started_at 跟失敗時一樣（人沒重派）：照舊停派
printf '{"_redispatch_failed":{"demo/c1":"%s"},"_dispatch_fails":{"demo/c1":2},"_fail_start":{"demo/c1":"2026-12-03T10:00:00+08:00"}}' "$(ago 30)" > "$MEMO"
printf '%s' "$HUMAN" > "$DISP"; cards '[{"slug":"c1","section":"待指派"}]'
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch c1 ')" 0 "started_at 沒變：照舊停派：$(cat "$OPSX_FAKE_LOG")"

# 第一次派失敗就通知；同一張卡再失敗不重複通知
rm -f "$MEMO"; printf '{}' > "$DISP"
cards '[{"slug":"n1","section":"待指派"}]'
OPSX_TEST_FAIL_dispatch='worktree add 失敗' round || fail "rc: $(cat "$FX/out")"
grep -E "$FAILN" "$OPSX_FAKE_LOG" | grep -q 'worktree add 失敗' || fail "通知內文要含錯誤第一行：$(cat "$OPSX_FAKE_LOG")"
grep -q '?? demo/n1 派不出去' "$LOG" || fail "要記 ?? demo/n1 派不出去：$(cat "$LOG")"
jq --arg t "$(ago 12)" '._redispatch_failed["demo/n1"] = $t' "$MEMO" > "$FX/memo.tmp"; mv "$FX/memo.tmp" "$MEMO"
OPSX_TEST_FAIL_dispatch='worktree add 失敗' round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count "$FAILN") $(count "$LIMITN")" "0 1" "再失敗只送要人看那則：$(cat "$OPSX_FAKE_LOG")"

# 協調者停的卡有 MR 也照重派；人停的卡有 MR 照舊不派
MR='{"iid":12,"url":"https://gitlab.example/demo/-/merge_requests/12","state":"opened","merged_at":null,"stuck":null,"error":null}'
printf '%s' "$(fail_memo m1 15 1)" > "$MEMO"
printf '{"demo/m1":{"mode":"stopped","stopped_by":"coordinate","stopped_mode":"autopilot","agent":"claude","pane":"w1:p6"},"demo/m2":{"mode":"stopped","stopped_by":"human","agent":"claude","pane":"w1:p7"}}' > "$DISP"
cards '[{"slug":"m1","section":"待指派","stage":"review","mr":'"$MR"'},{"slug":"m2","section":"待指派","stage":"review","mr":'"$MR"'}]'
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch m1 ') $(count '^opsx dispatch m2 ')" "1 0" "協調者停有 MR 照派、人停不派：$(cat "$OPSX_FAKE_LOG")"

# 人重派後重開次數從 0 算；協調者自己重派不歸零（started_at 對照 _revived 記下的 start）
rm -f "$MEMO"; printf '{}' > "$DISP"
R1D='{"mode":"autopilot","agent":"claude","pane":"w1:p8","drive_pid":null,"drive_ended":"已拆卡","started_at":"2026-12-01T11:00:00+08:00"}'
printf '{"_stuck":{"demo/r1":"%s"},"_revived":{"demo/r1":{"n":2,"stage":"apply","start":"2026-12-01T10:00:00+08:00"}}}' "$(ago 15)" > "$MEMO"
cards '[{"slug":"r1","section":"等待中","hold":"等協調者","dispatch":'"$R1D"',"agent_status":"idle"}]'
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch r1 ')" 1 "人重派後重開一次：$(cat "$OPSX_FAKE_LOG")"
assert_eq "$(jq -r '._revived["demo/r1"].n' "$MEMO") $(jq -r '._revived["demo/r1"].start' "$MEMO")" "1 null" "次數從 0 算記 1、協調者重派留 start null：$(cat "$MEMO")"
R2D='{"mode":"autopilot","agent":"claude","pane":"w1:p9","drive_pid":null,"drive_ended":"已拆卡","started_at":"2026-12-01T12:00:00+08:00"}'
printf '{"_revived":{"demo/r2":{"n":1,"stage":"apply","start":null}}}' > "$MEMO"
cards '[{"slug":"r2","section":"進行中","hold":null,"dispatch":'"$R2D"',"agent_status":"working"}]'
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(jq -r '._revived["demo/r2"].n' "$MEMO") $(jq -r '._revived["demo/r2"].start' "$MEMO")" "1 2026-12-01T12:00:00+08:00" "協調者自己重派不歸零、記下看到的 started_at：$(cat "$MEMO")"
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(jq -r '._revived["demo/r2"].n' "$MEMO")" 1 "下一輪仍是 1：$(cat "$MEMO")"
rm -f "$MEMO"
echo "coordinate-redispatch-rc ok"
