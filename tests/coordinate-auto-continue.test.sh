#!/usr/bin/env bash
# 換帳號後停在 Automatic continue stopped 的 pane：coordinate 送「繼續」，暫停中也送，同一個 pane 10 分鐘最多一次；
# 送過 10 分鐘還停著、沒在暫停就改重派，不再送（coordinate-dead-pane.test.sh）；
# 停住訊息在最後一個上限訊息之後的 pane 不算撞上限。
# 驗收：openspec/changes/me-20261118-1102/specs/opsx-coordinate/spec.md「停在 Automatic continue stopped 的 pane 送「繼續」」「用量上限到了就暫停」
source "$(dirname "${BASH_SOURCE[0]}")/coordinate-fixture.sh"
AR="$FX/agent-read.txt"; export OPSX_TEST_AGENT_READ="$AR"
ago() { python3 -I -c 'import datetime,sys; print((datetime.datetime.now().astimezone()-datetime.timedelta(minutes=int(sys.argv[1]))).isoformat(timespec="seconds"))' "$1"; }
STOP='Automatic continue stopped · send a prompt to continue'
conts() { count '^agent prompt c1 繼續$'; }
mkcard c1 q1
# q1 是 workplan 裡的待指派卡（P1）
cat > "$R/openspec/workplan.yaml" <<'EOF'
features:
  - name: fq
    status: active
    depends-on: []
    prs:
      - name: q1
        branch: feat/q1/u
        status: pending
        depends-on: []
        changes:
          - name: q1
            status: pending
EOF
E='{"mode":"autopilot","agent":"claude","pane":"w5:pAP","drive_pid":null}'
printf '{"demo/c1":%s}' "$E" > "$DISP"
c1() { printf '{"slug":"c1","section":"進行中","dispatch":%s,"agent_status":"%s"}' "$E" "${1:-idle}"; }
cards "[$(c1)]"
# 暫停只看這輪畫面：c9 的 pane 顯示上限訊息讓這輪暫停，c1 的 pane 照樣停在 Automatic continue stopped
mkcard c9
EL='{"mode":"autopilot","agent":"claude","pane":"w5:pLM","drive_pid":null}'
c9() { printf '{"slug":"c9","section":"進行中","dispatch":%s,"agent_status":"idle"}' "$EL"; }
limit_on_c9() { printf '{"demo/c1":%s,"demo/c9":%s}' "$E" "$EL" > "$DISP"; printf 'Usage limit reached · limit resets 7pm\n' > "$AR.w5:pLM"; }
limit_off() { printf '{"demo/c1":%s}' "$E" > "$DISP"; rm -f "$AR.w5:pLM"; }

# --- 換帳號後停住的 pane 收到繼續（正例） ---
rm -f "$MEMO"; printf '  ⎿  Interrupted\n%s\n' "$STOP" > "$AR"
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(conts)" 1 "停住的 pane 送一次繼續：$(cat "$OPSX_FAKE_LOG")"
[ -n "$(memo_get _continued w5:pAP)" ] || fail "memo 的 _continued 要記 w5:pAP：$(cat "$MEMO")"
grep ' ok ' "$LOG" | grep -q 'w5:pAP' || fail "log 要有一行 ok 含 pane id：$(cat "$LOG")"
assert_grep '^agent read w5:pAP --source visible --format ansi$' "$OPSX_FAKE_LOG"
assert_eq "$(jq -r '."demo/c1".last_prompt' "$DISP")" 繼續 "繼續經過送出後的輸入框檢查"
# 上框線帶 session 標題的 pane：停住那行之後是帶標題的上框線、輸入框、下框線、狀態列
rm -f "$MEMO"; : > "$OPSX_FAKE_LOG"
printf '  ⎿  Interrupted\n%s\n\n──── c1 session ─\n❯\n────\n  ⏵⏵ auto mode on\n' "$STOP" > "$AR"
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(conts)" 1 "上框線帶標題的 pane 也送一次繼續：$(cat "$OPSX_FAKE_LOG")"
# 送出後的檢查讀得出輸入框、框裡已不是「繼續」才清掉 last_prompt；讀不出輸入框時會留著
assert_eq "$(jq -r '."demo/c1".last_prompt' "$DISP")" null "帶標題的輸入框讀得出，送出確認後清掉 last_prompt"
# 輸入框下方另有帶標題的橫線：輸入框照樣從 ❯ 找到
rm -f "$MEMO"; : > "$OPSX_FAKE_LOG"
printf '  ⎿  Interrupted\n%s\n\n──── c1 session ─\n❯\n────\n  ⏵⏵ auto mode on\n──── Tasks ─\n  ◯ x\n' "$STOP" > "$AR"
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(conts)" 1 "輸入框下方有帶標題的橫線也送一次繼續：$(cat "$OPSX_FAKE_LOG")"

# --- 送繼續的節流：一般場景（3 分鐘、30 分鐘）；邊界（9 分 59 秒、10 分鐘）用判斷式驗，一輪的 now 在測試算時刻之後才取 ---
throttle() { # <幾分鐘前> <次數>
  printf '{"_continued":{"w5:pAP":"%s"}}' "$(ago "$1")" > "$MEMO"
  round || fail "rc: $(cat "$FX/out")"
  assert_eq "$(conts)" "$2" "上次送繼續在 $1 分鐘前：$(cat "$OPSX_FAKE_LOG")"
}
throttle 3 0
throttle 30 0
assert_eq "$(count '^opsx dispatch c1 ')" 1 "送過 30 分鐘還停著改重派：$(cat "$OPSX_FAKE_LOG")"
# 暫停中不重派，照舊再送繼續
printf '{"_continued":{"w5:pAP":"%s"}}' "$(ago 30)" > "$MEMO"
limit_on_c9; cards "[$(c1),$(c9)]"
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(conts)" 1 "暫停中送過 30 分鐘還停著再送一次：$(cat "$OPSX_FAKE_LOG")"
assert_eq "$(count '^opsx dispatch c1 ')" 0 "暫停中不重派"
limit_off; cards "[$(c1)]"
# 畫面續上了就忘掉送過的紀錄，下次停住重新從送繼續開始
printf '{"_continued":{"w5:pAP":"%s"}}' "$(ago 3)" > "$MEMO"; printf '⏺ 接著做\n' > "$AR"
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(memo_get _continued w5:pAP)" "" "續上的 pane 從 _continued 拿掉：$(cat "$MEMO")"
python3 -I - "$OPSX_ROOT/bin/lib" <<'PY' || fail "continue_due 的邊界案例有錯"
import datetime, sys
sys.path.insert(0, sys.argv[1])
import coordinate
now = datetime.datetime(2026, 11, 18, 12, 0, 0, tzinfo=datetime.timezone(datetime.timedelta(hours=8)))
def at(secs):
    return (now - datetime.timedelta(seconds=secs)).isoformat(timespec="seconds")
cases = [(None, True), (at(180), False), (at(599), False), (at(600), True), (at(1800), True)]
bad = [(last, want) for last, want in cases if coordinate.continue_due(last, now) != want]
for b in bad:
    print("壞案例：", b)
sys.exit(1 if bad else 0)
PY

# --- 用量上限暫停中也送繼續（正例），不派卡 ---
rm -f "$MEMO"
printf '%s\n' "$STOP" > "$AR"
limit_on_c9; cards "[$(c1),$(c9),{\"slug\":\"q1\"}]"
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(conts)" 1 "暫停中也送繼續：$(cat "$OPSX_FAKE_LOG")"
assert_eq "$(count '^opsx dispatch')" 0 "暫停中不派卡"
limit_off

# --- 沒有停住訊息不送（反例） ---
rm -f "$MEMO"; printf 'Usage limit reached · continuing automatically at 7pm\n' > "$AR"
cards "[$(c1)]"
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(conts)" 0 "只有上限訊息不送繼續"

# --- working、unknown 的卡不讀畫面，不送 ---
rm -f "$MEMO"; printf '%s\n' "$STOP" > "$AR"
cards "[$(c1 working)]"
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(conts)" 0 "working 不送繼續"

# --- 停住訊息在上限訊息之後不算上限（正例）：照常派卡 ---
rm -f "$MEMO"; printf 'Usage limit reached · limit resets 7pm\n%s\n' "$STOP" > "$AR"
cards "[$(c1),{\"slug\":\"q1\"}]"
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(memo_get _usage_limit seen_at)" "" "停住訊息在後不記暫停：$(cat "$MEMO")"
assert_eq "$(count '^opsx dispatch q1 ')" 1 "停住訊息在後照常派卡：$(cat "$LOG")"
# 暫停中唯一記過訊息的 pane 按了 esc：畫面沒有算數的上限訊息就恢復，記下的時刻還沒到照樣派
printf '{"_usage_limit":{"seen_at":"%s","resets_at":"%s","panes":["w5:pAP"]}}' "$(ago 10)" "$(ago -180)" > "$MEMO"
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(count '^opsx dispatch q1 ')" 1 "esc 後恢復派卡：$(cat "$OPSX_FAKE_LOG")"
assert_eq "$(count '^notification show \[usage-limit\] 用量已重置')" 1 "esc 後送一次恢復通知：$(cat "$OPSX_FAKE_LOG")"
assert_eq "$(memo_get _usage_limit seen_at)" "" "esc 後恢復清掉暫停紀錄：$(cat "$MEMO")"

# --- 送了繼續的 pane 這輪照佔名額：上限 1，c1 被叫醒，q1 不派（specs/dispatch-concurrency「名額滿了協調者不派新卡」） ---
rm -f "$MEMO"; printf '%s\n' "$STOP" > "$AR"; printf '1\n' > "$OPSX_STATE_DIR/max-working"
cards "[$(c1),{\"slug\":\"q1\"}]"
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(conts)" 1 "停住的 pane 送一次繼續：$(cat "$OPSX_FAKE_LOG")"
assert_eq "$(count '^opsx dispatch q1 ')" 0 "送了繼續的 pane 佔名額：$(cat "$OPSX_FAKE_LOG")"
grep -qF '同時在跑 1 個 pane，達上限 1' "$LOG" || fail "要記達上限 1：$(cat "$LOG")"
rm -f "$OPSX_STATE_DIR/max-working"

# --- 上限訊息在停住訊息之後仍算上限（反例） ---
rm -f "$MEMO"; printf '%s\nUsage limit reached again · limit resets 7pm\n' "$STOP" > "$AR"
round || fail "rc: $(cat "$FX/out")"
[ -n "$(memo_get _usage_limit seen_at)" ] || fail "上限訊息在後要記暫停：$(cat "$MEMO")"
assert_eq "$(count '^opsx dispatch')" 0 "上限訊息在後不派卡"

# --- 不在任何 dispatch 條目的 pane 從 _continued 拿掉 ---
printf '{"_continued":{"w9:gone":"%s"}}' "$(ago 3)" > "$MEMO"; printf 'ok\n' > "$AR"
cards "[$(c1)]"
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(memo_get _continued w9:gone)" "" "pane 不在了就拿掉：$(cat "$MEMO")"

# --- 停住訊息要是輸入框上面最後一行內容、從行首開始才算 ---
BOX="$(printf '%.0s─' 1 2 3 4 5 6 7 8 9 10)"
stop_screen() { # <停住訊息那一行> [之後的內容行]：後面接輸入框與狀態列
  printf '%s\n' "$@" > "$AR"; printf '\n%s\n❯ \n%s\n  ⏵⏵ auto mode on (shift+tab to cycle)\n' "$BOX" "$BOX" >> "$AR"
}
cards "[$(c1)]"
once() { # <說明> <預期次數>：沒送過繼續，節流不擋
  rm -f "$MEMO"
  round || fail "$1 rc: $(cat "$FX/out")"
  assert_eq "$(conts)" "$2" "$1：$(cat "$OPSX_FAKE_LOG")"
}
stop_screen "$STOP"; once "停住訊息後只有輸入框與狀態列" 1
stop_screen "$STOP" '' '❯ 繼續' '' '⏺ 好，接著做 R1.2。'; once "停住訊息後已送過繼續、有回話" 0
stop_screen "> $STOP"; once "引用的停住訊息" 0
stop_screen "- $STOP"; once "清單裡的停住訊息" 0
stop_screen "+$STOP"; once "diff 加行的停住訊息" 0
# 跟上限訊息一樣，前面可以是空白、⎿、│
stop_screen '⏺ 上一段回話' "  $STOP"; once "縮排的停住訊息" 1
stop_screen '⏺ 上一段回話' "  ⎿  $STOP"; once "⎿ 開頭的停住訊息" 1

# --- 上限、停住、再一行 toast：停住判斷不成立，就照上限暫停，不送繼續 ---
rm -f "$MEMO"
stop_screen 'Usage limit reached · limit resets 7pm' "$STOP" '                                   copied 49 chars to clipboard'
round || fail "rc: $(cat "$FX/out")"
[ -n "$(memo_get _usage_limit seen_at)" ] || fail "停住判斷不成立要照上限暫停：$(cat "$MEMO")"
assert_eq "$(conts)" 0 "停住判斷不成立不送繼續：$(cat "$OPSX_FAKE_LOG")"

# --- 共用 pane 的另一張卡有 open gate：不送繼續 ---
mkcard c2; stop_screen "$STOP"
printf '{"demo/c1":%s,"demo/c2":%s}' "$E" "$E" > "$DISP"
cards "[$(c1),{\"slug\":\"c2\",\"section\":\"進行中\",\"dispatch\":$E,\"agent_status\":\"idle\",\"open_gates\":[{\"id\":\"g1\"}]}]"
once "同 pane 另一張卡有 open gate" 0
assert_eq "$(count '繼續$')" 0 "共用 pane 的任何一張都不送：$(cat "$OPSX_FAKE_LOG")"
printf '{"demo/c1":%s}' "$E" > "$DISP"; cards "[$(c1)]"

# --- parked、mode stopped、有 open gate 的卡不送繼續 ---
stop_screen "$STOP"
ES='{"mode":"stopped","agent":"claude","pane":"w5:pAP","drive_pid":null}'
printf '{"demo/c1":%s}' "$ES" > "$DISP"
cards "[{\"slug\":\"c1\",\"section\":\"進行中\",\"dispatch\":$ES,\"agent_status\":\"idle\"}]"
once "dispatch 條目是 mode stopped" 0
printf '{"demo/c1":%s}' "$E" > "$DISP"
cards "[{\"slug\":\"c1\",\"section\":\"進行中\",\"dispatch\":$E,\"agent_status\":\"idle\",\"open_gates\":[{\"id\":\"g1\"}]}]"
once "有 open gate" 0
cards "[$(c1)]"
# parked 的卡：settle_parked 會把又派出去的卡移出 _parked，所以直接叫 send_continue
python3 -I - "$OPSX_ROOT/bin/lib" <<'PY' || fail "parked 的卡不該送繼續"
import datetime, sys
sys.path.insert(0, sys.argv[1])
import coordinate
r = coordinate.Round.__new__(coordinate.Round)
r.now = datetime.datetime.now().astimezone()
r.state, r.dry, r.dispatch_file = "/nonexistent", False, {"demo/c1": {"pane": "w5:pAP"}}
r.memo = {"_continued": {}, "_parked": {"demo/c1": {"gate": "g1"}}}
r.screens = {"w5:pAP": "auto_continue"}
c = {"repo": "demo", "slug": "c1", "dispatch": {"pane": "w5:pAP"}, "agent_status": "idle", "open_gates": []}
r.auto_stopped = [c]
sent = []
r.act = lambda args, cwd=None: sent.append(args) or (0, "", "")
r.log = lambda msg: None
r.send_continue([c], False)
sys.exit(1 if sent else 0)
PY

# --- --dry：只記 DRY，不送 ---
rm -f "$MEMO"; printf '%s\n' "$STOP" > "$AR"
round --dry || fail "rc: $(cat "$FX/out")"
assert_eq "$(conts)" 0 "--dry 不送"
assert_grep 'DRY herdr agent prompt c1 繼續$' "$FX/out"

# --- 輸入框下方的 agent 樹很長：停住訊息照樣讀得到（畫面讀 30 行）---
rm -f "$MEMO"; : > "$OPSX_FAKE_LOG"
printf '  ⎿  Interrupted\n%s\n\n────\n❯\n────\n  ⏵⏵ auto mode on\n  ◯ a1\n  ◯ a2\n  ◯ a3\n  ◯ a4\n  ◯ a5\n  ◯ a6\n  ◯ a7\n  ◯ a8\n' "$STOP" > "$AR"
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(conts)" 1 "agent 樹 8 行時仍送繼續：$(cat "$OPSX_FAKE_LOG")"
# --- 往上捲走的舊上限訊息不算：輸入框上方最後 10 行內容裡沒有它 ---
rm -f "$MEMO"; : > "$OPSX_FAKE_LOG"
printf 'Usage limit reached · limit resets 7pm\n⏺ o1\n⏺ o2\n⏺ o3\n⏺ o4\n⏺ o5\n⏺ o6\n⏺ o7\n⏺ o8\n⏺ o9\n⏺ o10\n⏺ o11\n⏺ o12\n────\n❯ 打到一半\n────\n' > "$AR"
round || fail "rc: $(cat "$FX/out")"
assert_eq "$(memo_get _usage_limit seen_at)" "" "捲走的上限訊息不暫停：$(cat "$MEMO")"
grep -q '用量上限到了' "$LOG" && fail "捲走的上限訊息不記暫停：$(cat "$LOG")"
echo ok
