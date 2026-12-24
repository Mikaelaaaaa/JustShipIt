#!/usr/bin/env bash
# Stop hook：背景工作（Monitor、背景 Bash、背景 subagent）還在跑，或剛答覆完「卡在接」gate 的那一輪，都不算沒接站。
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
H="$OPSX_ROOT/hooks"
export CLAUDE_PLUGIN_ROOT="$OPSX_ROOT"

R="$(mk_repo Acmecorp-AI git@gitlab.example.com:acmecorp/Acmecorp-AI.git)"
C="$R/openspec/changes/eval-core"; mk_change "$R" eval-core
printf 'schema: opsx\ncreated: 2026-11-05\nkind: bug-fix\n' > "$C/.openspec.yaml"
printf '## 已知\n- x\n\n## 待決\n\n## 不做\n' > "$C/explore.md"
printf '## 1. x\n\n- [x] 1.1 a\n- [ ] 1.2 b\n' > "$C/tasks.md"
STOP_STATE="$OPSX_STATE_DIR/stop-chain"
T="$FX/transcript.jsonl"

# sg [transcript]：不給 transcript 就不帶 transcript_path；狀態檔跟著呼叫累積，要重算的 case 自己清
sg() {
  local tp=""; [ -z "${1:-}" ] || tp=",\"transcript_path\":\"$1\""
  printf '{"cwd":"%s","stop_hook_active":false%s}' "$R" "$tp" | bash "$H/openspec-stop-gate.sh" 2>/dev/null; true
}
decision() { [ -z "$1" ] && { echo allow; return; }; printf '%s' "$1" | jq -r '.decision // "allow"'; }
ago() { python3 -I -c 'import datetime, sys; print((datetime.datetime.now(datetime.timezone.utc) - datetime.timedelta(minutes=int(sys.argv[1]))).strftime("%Y-%m-%dT%H:%M:%S.000Z"))' "$1"; }
# 三種啟動記錄與結束通知，形狀取自 Claude Code 2.1.322 的 transcript
start_monitor() { printf '{"type":"user","timestamp":"%s","toolUseResult":{"taskId":"%s","timeoutMs":900000,"persistent":false}}\n' "$(ago "${2:-5}")" "$1"; }
start_bash() { printf '{"type":"user","timestamp":"%s","toolUseResult":{"stdout":"","stderr":"","interrupted":false,"backgroundTaskId":"%s"}}\n' "$(ago "${2:-5}")" "$1"; }
start_agent() { printf '{"type":"user","timestamp":"%s","toolUseResult":{"isAsync":true,"status":"async_launched","agentId":"%s","description":"x"}}\n' "$(ago "${2:-5}")" "$1"; }
notify() { printf '{"type":"queue-operation","operation":"enqueue","timestamp":"%s","content":"<task-notification>\\n<task-id>%s</task-id>\\n<tool-use-id>toolu_x</tool-use-id>\\n<status>%s</status>\\n<summary>x</summary>\\n</task-notification>"}\n' "$(ago "${3:-1}")" "$1" "$2"; }
# SendMessage 續跑既有 subagent 的回傳（真實 transcript 的形狀）
resume_agent() { printf '{"type":"user","timestamp":"%s","toolUseResult":{"success":true,"message":"Resuming agent %s","resumedAgentId":"%s","revivedAgentId":"%s"}}\n' "$(ago "${2:-5}")" "$1" "$1" "$1"; }
stuck_gates() { [ -f "$C/gates.md" ] || { echo 0; return; }; grep -c '^## 卡在接 /apply' "$C/gates.md" || true; }

# --- 正例：三種背景工作各自還在跑，連停三次都放行，不計次、不開 gate ---
for kind in monitor bash agent; do
  rm -rf "$STOP_STATE"; rm -f "$C/gates.md"
  "start_$kind" job1 > "$T"
  for i in 1 2 3; do
    out="$(sg "$T")"; assert_eq "$(decision "$out")" allow "$kind 還在跑第 $i 次要放行: $out"
  done
  assert_no_file "$STOP_STATE/Acmecorp-AI-eval-core"
  assert_eq "$(stuck_gates)" 0 "$kind 還在跑不能開卡在接 gate"
done

# --- 反例：沒有背景工作、沒有 transcript_path、transcript 不存在，都照擋 ---
rm -rf "$STOP_STATE"; : > "$T"
out="$(sg "$T")"; assert_eq "$(decision "$out")" block "沒有背景工作要擋"
printf '%s' "$out" | jq -r '.reason' | grep -q '/opsx-workflow:apply' || fail "要叫 invoke apply: $out"
rm -rf "$STOP_STATE"
out="$(sg)"; assert_eq "$(decision "$out")" block "沒有 transcript_path 要擋"
rm -rf "$STOP_STATE"
out="$(sg "$FX/no-such-transcript.jsonl")"; assert_eq "$(decision "$out")" block "transcript 不存在要擋"

# --- 正例：放行時記下「等背景工作」，不回報協調者 ---
CL="$FX/coord.log"; mkdir -p "$FX/cbin"
printf '#!/usr/bin/env bash\nexec bash "%s/tests/fakes/herdr" "$@"\n' "$OPSX_ROOT" > "$FX/cbin/herdr"; chmod +x "$FX/cbin/herdr"
rm -rf "$STOP_STATE" "$OPSX_STATE_DIR/stop-said"; : > "$CL"; start_monitor job1 > "$T"
printf '{"cwd":"%s","transcript_path":"%s"}' "$R" "$T" | PATH="$FX/cbin:$PATH" OPSX_FAKE_LOG="$CL" OPSX_TEST_COORDINATOR_UP=1 bash "$H/openspec-stop-gate.sh" > /dev/null 2>&1
assert_not_grep '^agent prompt' "$CL"
assert_eq "$(sed -n 1p "$OPSX_STATE_DIR/stop-said/Acmecorp-AI-eval-core")" "等背景工作（apply 站）" "停住紀錄是等背景工作"

# --- Scenario Outline：結束狀態與 120 分鐘上限，每一列一個斷言 ---
row() { # <說明> <allow|block> <啟動分鐘前> [通知 status]
  rm -rf "$STOP_STATE"; rm -f "$C/gates.md"
  start_monitor job1 "$3" > "$T"; [ -z "${4:-}" ] || notify job1 "$4" >> "$T"
  out="$(sg "$T")"; assert_eq "$(decision "$out")" "$2" "$1: $out"
}
row "completed" block 5 completed
row "failed" block 5 failed
row "killed" block 5 killed
row "stopped" block 5 stopped
row "沒有通知" allow 5
row "status 是 running" allow 5 running
row "119 分鐘前啟動" allow 119
row "121 分鐘前啟動" block 121
row "啟動時間在未來" block -10

# 兩個 task-id：終態通知只結束自己那一個
rm -rf "$STOP_STATE"; { start_monitor job1; start_monitor job2; notify job1 completed; } > "$T"
out="$(sg "$T")"; assert_eq "$(decision "$out")" allow "job1 結束 job2 還在跑要放行: $out"
rm -rf "$STOP_STATE"; { start_monitor job1; start_monitor job2; notify job2 completed; } > "$T"
out="$(sg "$T")"; assert_eq "$(decision "$out")" allow "job2 結束 job1 還在跑要放行: $out"
rm -rf "$STOP_STATE"; { start_monitor job1; start_monitor job2; notify job1 completed; notify job2 failed; } > "$T"
out="$(sg "$T")"; assert_eq "$(decision "$out")" block "兩個都結束要擋: $out"
# 前景 subagent 的結果也有 agentId，但 status 不是 async_launched
rm -rf "$STOP_STATE"; printf '{"type":"user","timestamp":"%s","toolUseResult":{"status":"completed","agentId":"fg1"}}\n' "$(ago 5)" > "$T"
out="$(sg "$T")"; assert_eq "$(decision "$out")" block "前景 subagent 不算背景工作: $out"
# 壞行不拖垮整份判斷：截斷的半行、字串型 toolUseResult、沒有毫秒的時間戳
rm -rf "$STOP_STATE"; { printf '{"type":"us\n'; printf '{"type":"user","toolUseResult":"Error: nope"}\n'; start_monitor job1; } > "$T"
out="$(sg "$T")"; assert_eq "$(decision "$out")" allow "壞行旁邊的背景工作仍要放行: $out"
rm -rf "$STOP_STATE"; printf '{"type":"user","timestamp":"%s","toolUseResult":{"taskId":"job1","timeoutMs":900000,"persistent":false}}\n' "$(ago 5 | sed 's/\.000Z$/Z/')" > "$T"
out="$(sg "$T")"; assert_eq "$(decision "$out")" allow "沒有毫秒的時間戳要放行: $out"
rm -rf "$STOP_STATE"; printf '{"type":"us\n' > "$T"
out="$(sg "$T")"; assert_eq "$(decision "$out")" block "只有壞行要擋: $out"

# 20 MB 的 transcript：只讀尾端，要在 hook 的 10 秒上限內判完
rm -rf "$STOP_STATE"; { yes '{"type":"assistant","message":"filler"}' | head -c 20000000; start_monitor job1; } > "$T"
SECONDS=0; out="$(sg "$T")"
assert_eq "$(decision "$out")" allow "大 transcript 尾端的背景工作要放行: $out"
[ "$SECONDS" -le 8 ] || fail "大 transcript 判斷花了 ${SECONDS} 秒，上限 8 秒（hook timeout 10 秒留 2 秒餘量）"

# 7200 秒邊界：直接呼叫函式，now 明給
printf '{"type":"user","timestamp":"2026-11-12T00:00:00.000Z","toolUseResult":{"taskId":"job1","timeoutMs":900000,"persistent":false}}\n' > "$T"
E="$(python3 -I -c 'import datetime; print(int(datetime.datetime(2026, 11, 12, tzinfo=datetime.timezone.utc).timestamp()))')"
running() { ( source "$OPSX_ROOT/bin/lib/stage.sh"; st_background_running "$T" "$1" ); }
assert_rc 0 running "$((E + 7200))"
assert_rc 1 running "$((E + 7201))"
assert_rc 1 running "$((E - 1))"

# 續跑的 subagent 算在跑：結束只認最後一次啟動之後的終態通知（spec stop-gate-background-wait 的 Examples）
bg() { ( source "$OPSX_ROOT/bin/lib/stage.sh"; st_background_running "$T" ); }
{ start_agent A 10; notify A completed 8; resume_agent A 5; } > "$T"; assert_rc 0 bg
{ start_agent A 10; notify A completed 8; resume_agent A 5; notify A completed 2; } > "$T"; assert_rc 1 bg
{ start_agent A 10; notify A failed 8; resume_agent A 5; } > "$T"; assert_rc 0 bg
resume_agent A 5 > "$T"; assert_rc 0 bg
{ start_agent A 10; resume_agent A 5; notify A completed 2; } > "$T"; assert_rc 1 bg
{ start_agent A 10; notify A completed 8; resume_agent B 5; } > "$T"; assert_rc 0 bg
# 結束通知的時間讀不懂（+08:00）：當成沒有時間、算結束（D7）
{ start_agent A 10; notify A completed 8 | sed 's/"timestamp":"\([^"]*\)\.000Z"/"timestamp":"\1+08:00"/'; } > "$T"; assert_rc 1 bg

# --- 取檔案大小：GNU stat 的 -f 是檔案系統狀態，先在 stdout 印多行再失敗；要只讀尾端 8 MB ---
mkdir -p "$FX/gnubin"
printf '#!/usr/bin/env bash\ncase "$1" in\n  -f) printf "  File: \\"%%s\\"\\n    ID: 0 Namelen: 255 Type: apfs\\n" "$3"; exit 1 ;;\n  -c) wc -c < "$3" | tr -d " " ;;\nesac\n' > "$FX/gnubin/stat"; chmod +x "$FX/gnubin/stat"
bgp() { ( PATH="$1:$PATH"; source "$OPSX_ROOT/bin/lib/stage.sh"; st_background_running "$T" ); }
# Monitor 在尾端 8 MB 裡：大小讀對才找得到（大小讀不到時一樣回 1，所以這一段才分得出 stat 的順序）
{ yes '{"type":"assistant","message":"filler"}' | head -c 8200000; printf '\n'; start_monitor job1; } > "$T"
assert_rc 0 bgp "$FX/gnubin"
# Monitor 在開頭、超出尾端 8 MB：只讀尾端就看不到
{ start_monitor job1; yes '{"type":"assistant","message":"filler"}' | head -c 8200000; } > "$T"
assert_rc 1 bgp "$FX/gnubin"
# 大小不是整數（stat 只印出別的東西）：當作沒有背景工作
mkdir -p "$FX/oddbin"
printf '#!/usr/bin/env bash\n[ "$1" = -c ] && { echo "?"; exit 0; }\nexit 1\n' > "$FX/oddbin/stat"; chmod +x "$FX/oddbin/stat"
start_monitor job1 > "$T"
assert_rc 1 bgp "$FX/oddbin"
assert_rc 0 bg

# --- 背景放行不重設擋的次數：擋、擋、背景放行、背景結束、再擋，第 3 次擋之後要開 gate ---
rm -rf "$STOP_STATE"; rm -f "$C/gates.md"; : > "$T"
out="$(sg "$T")"; assert_eq "$(decision "$out")" block "計數 1"
out="$(sg "$T")"; assert_eq "$(decision "$out")" block "計數 2"
start_monitor job1 > "$T"
out="$(sg "$T")"; assert_eq "$out" "" "背景放行"
: > "$T"
out="$(sg "$T")"; assert_eq "$(decision "$out")" block "背景結束後第 3 次擋"
out="$(sg "$T")"; assert_eq "$out" "" "第 3 次之後開 gate 放行"
assert_eq "$(stuck_gates)" 1 "背景放行不能把次數歸零"

# --- 答覆「卡在接」gate 那一輪不計次 ---
rm -rf "$STOP_STATE"; rm -f "$C/gates.md"; : > "$T"
for i in 1 2 3; do out="$(sg "$T")"; assert_eq "$(decision "$out")" block "gate 前第 $i 次擋"; done
out="$(sg "$T")"; assert_eq "$out" "" "擋滿後開 gate 放行"
assert_eq "$(stuck_gates)" 1 "擋滿開一張 gate"
# gate 寫完立刻被答覆（中間沒有別的 Stop）：答覆那一輪擋停但不計次，不開新 gate
sed 's/^status: open$/status: answered/' "$C/gates.md" > "$C/gates.md.new" && mv "$C/gates.md.new" "$C/gates.md"
out="$(sg "$T")"; assert_eq "$(decision "$out")" block "gate 寫完立刻答覆，那一輪仍擋停"
assert_eq "$(stuck_gates)" 1 "答覆那一輪不開新 gate"
read -r _ n gated _ < "$STOP_STATE/Acmecorp-AI-eval-core"; assert_eq "$n $gated" "0 -" "答覆那一輪不計次"
# 答覆那一輪指紋變了（有新 commit）：重新從 1 算
rm -rf "$STOP_STATE"; rm -f "$C/gates.md"
for i in 1 2 3; do out="$(sg "$T")"; done
out="$(sg "$T")"
sed 's/^status: open$/status: answered/' "$C/gates.md" > "$C/gates.md.new" && mv "$C/gates.md.new" "$C/gates.md"
git -C "$R" commit -q --allow-empty -m "feat: answer turn"
out="$(sg "$T")"; assert_eq "$(decision "$out")" block "答覆那一輪有新 commit 仍擋停"
read -r _ n _ < "$STOP_STATE/Acmecorp-AI-eval-core"; assert_eq "$n" 1 "指紋變了從 1 算"
# 還沒答覆的 gate：維持放行，不再開，答覆後那一輪擋停不計次
rm -rf "$STOP_STATE"; rm -f "$C/gates.md"
for i in 1 2 3; do out="$(sg "$T")"; done
out="$(sg "$T")"; assert_eq "$out" "" "擋滿後開 gate 放行（第二輪）"
out="$(sg "$T")"; assert_eq "$out" "" "gate open 時放行"
assert_eq "$(stuck_gates)" 1 "gate open 時不再開"
sed 's/^status: open$/status: answered/' "$C/gates.md" > "$C/gates.md.new" && mv "$C/gates.md.new" "$C/gates.md"
out="$(sg "$T")"; assert_eq "$(decision "$out")" block "答覆那一輪擋停"
assert_eq "$(stuck_gates)" 1 "答覆那一輪不開新 gate"
read -r _ n gated _ < "$STOP_STATE/Acmecorp-AI-eval-core"; assert_eq "$n $gated" "0 -" "答覆那一輪之後次數歸零且不再是 gated"
# 反例：之後仍不接站，照樣擋 3 次再開下一張
for i in 1 2 3; do out="$(sg "$T")"; assert_eq "$(decision "$out")" block "答覆後第 $i 次擋"; done
out="$(sg "$T")"; assert_eq "$out" "" "答覆後擋滿再開 gate 放行"
assert_eq "$(stuck_gates)" 2 "答覆後仍不接站要開第二張"
assert_grep '^## 卡在接 /apply #2' "$C/gates.md"

# --- 只有續跑的 subagent 比終態通知的時間（Scenario Outline）---
# t1 最後一次啟動在 10:00:00.500，now 是 10:10
E10="$(python3 -I -c 'import datetime; print(int(datetime.datetime(2026, 11, 12, 10, 10, tzinfo=datetime.timezone.utc).timestamp()))')"
launch() { # <taskId|backgroundTaskId|resumedAgentId>
  printf '{"type":"user","timestamp":"2026-11-12T10:00:00.500Z","toolUseResult":{"%s":"t1"}}\n' "$1"
}
done_at() { # <通知時間，空就不帶 timestamp>
  local ts=""; [ -z "$1" ] || ts="\"timestamp\":\"2026-11-12T$1Z\","
  printf '{"type":"queue-operation",%s"content":"<task-notification>\\n<task-id>t1</task-id>\\n<status>completed</status>\\n</task-notification>"}\n' "$ts"
}
src_row() { # <啟動來源> <通知時間> <rc：0 在跑、1 不在跑>
  { launch "$1"; done_at "$2"; } > "$T"
  assert_rc "$3" running "$E10"
}
src_row taskId 10:05:00.000 1
src_row resumedAgentId 10:05:00.000 1
src_row resumedAgentId 09:50:00.000 0
src_row taskId 10:00:00.200 1
src_row backgroundTaskId 09:59:59.000 1
src_row resumedAgentId "" 1

# --- babysit 站：先判背景工作，在跑就不查 forge；慢 forge 加大 transcript 也在時限內 ---
RB="$(mk_repo Acmecorp-BS git@gitlab.example.com:acmecorp/Acmecorp-BS.git)"
CB="$RB/openspec/changes/bs-card"; mk_change "$RB" bs-card
printf 'schema: opsx\ncreated: 2026-11-05\nkind: bug-fix\n' > "$CB/.openspec.yaml"
printf '## 已知\n- x\n\n## 待決\n\n## 不做\n' > "$CB/explore.md"
printf '## 1. x\n\n- [x] 1.1 a\n  - 驗收：R\n  - 測試：tests/a.test.sh\n' > "$CB/tasks.md"
printf '{"phase":"apply","step":1,"total":1,"label":"x","tests":"green","at":"2026-11-05T15:00:00+08:00"}' > "$CB/status.json"
printf -- '---\nsource: me\nkind_of_work: planned\n---\n\n## 一句話\n\nx\n' > "$CB/inbox.md"
printf '# report\n\n## MR\nhttps://gitlab.example.com/acmecorp/Acmecorp-BS/-/merge_requests/9\n\n## 邏輯表\nopenspec/changes/bs-card/logic-map.md · abc1234\n' > "$CB/report.md"; fx_approve "$RB" bs-card abc1234def
use_fakes glab
GL="$FX/glab-bs.log"; printf '{"state":"opened","draft":false,"has_conflicts":false,"sha":"abc1234def","head_pipeline":{"status":"success"},"unresolved_discussions_count":0}' > "$FX/mr-bs.json"
sgb() { printf '{"cwd":"%s","stop_hook_active":false,"transcript_path":"%s"}' "$RB" "$T" | OPSX_FAKE_LOG="$GL" OPSX_TEST_GLAB_JSON="$FX/mr-bs.json" OPSX_MR_CACHE_TTL=0 OPSX_TEST_GLAB_SLEEP="${1:-}" bash "$H/openspec-stop-gate.sh" 2>/dev/null; true; }
# 背景 Monitor 在跑：放行、停住紀錄是等背景工作、沒有查 MR
rm -rf "$STOP_STATE"; : > "$GL"; start_monitor job1 > "$T"
out="$(sgb)"; assert_eq "$(decision "$out")" allow "babysit 站背景工作在跑要放行：$out"
assert_eq "$(sed -n 1p "$OPSX_STATE_DIR/stop-said/Acmecorp-BS-bs-card")" "等背景工作（babysit 站）" "babysit 站停住紀錄是等背景工作"
assert_eq "$(grep -c 'mr view' "$GL")" 0 "背景工作在跑時不查 forge：$(cat "$GL")"
# 沒有背景工作、forge 等滿 OPSX_MR_TIMEOUT、20 MB 接近真實的對話行：8 秒內結束
python3 -I -c '
import json, sys
line = json.dumps({"type": "assistant", "timestamp": "2026-11-12T10:00:00.000Z", "message": {"role": "assistant", "content": [{"type": "text", "text": "說明 " * 1500}]}}, ensure_ascii=False) + "\n"
n = 20000000 // len(line.encode()) + 1
with open(sys.argv[1], "w", encoding="utf-8") as f:
    f.write(line * n)
' "$T"
rm -rf "$STOP_STATE"; : > "$GL"
SECONDS=0; out="$(sgb 30)"
[ "$SECONDS" -le 8 ] || fail "babysit 站慢 forge 加大 transcript 花了 ${SECONDS} 秒，上限 8 秒"
assert_eq "$(grep -c 'mr view' "$GL")" 1 "沒有背景工作時照查 forge：$(cat "$GL")"

# --- 同一次 hook 只讀一次 transcript：上面那輪 stop_reason 有輸出，是會讀第二次的路徑；包裝 dd 記下被叫幾次 ---
mkdir -p "$FX/ddbin"; DDL="$FX/dd.log"
printf '#!/usr/bin/env bash\nprintf "dd\\n" >> "%s"\nexec /bin/dd "$@"\n' "$DDL" > "$FX/ddbin/dd"; chmod +x "$FX/ddbin/dd"
rm -rf "$STOP_STATE"; : > "$GL"; : > "$DDL"; : > "$T"
out="$(printf '{"cwd":"%s","stop_hook_active":false,"transcript_path":"%s"}' "$RB" "$T" | PATH="$FX/ddbin:$PATH" OPSX_FAKE_LOG="$GL" OPSX_TEST_GLAB_JSON="$FX/mr-bs.json" OPSX_MR_CACHE_TTL=0 bash "$H/openspec-stop-gate.sh" 2>/dev/null)"
assert_eq "$(decision "$out")" block "babysit 站 stop_reason 有輸出要擋：$out"
assert_eq "$(grep -c '^dd$' "$DDL")" 1 "babysit 站同一次 hook 只讀一次 transcript"

# --- 放行路徑（規格 Scenario：report.md 有 babysit: 行）：慢 forge 加 20 MB transcript 也 8 秒內放行 ---
python3 -I -c '
import json, sys
line = json.dumps({"type": "assistant", "timestamp": "2026-11-12T10:00:00.000Z", "message": {"role": "assistant", "content": [{"type": "text", "text": "說明 " * 1500}]}}, ensure_ascii=False) + "\n"
n = 20000000 // len(line.encode()) + 1
with open(sys.argv[1], "w", encoding="utf-8") as f:
    f.write(line * n)
' "$T"
cp "$CB/report.md" "$FX/report-bs.md"
printf 'babysit: 2026-11-10T14:00:00+08:00\n' >> "$CB/report.md"; green_records "$RB" bs-card
rm -rf "$STOP_STATE" "$OPSX_STATE_DIR/stop-said"; : > "$GL"
SECONDS=0; out="$(sgb 30)"
[ "$SECONDS" -le 8 ] || fail "babysit 站放行路徑慢 forge 加大 transcript 花了 ${SECONDS} 秒，上限 8 秒"
assert_eq "$(decision "$out")" allow "babysit 一輪做完、forge 查不到要放行：$out"
assert_eq "$(sed -n 1p "$OPSX_STATE_DIR/stop-said/Acmecorp-BS-bs-card")" "babysit 一輪做完，查不到 MR 狀態" "forge 查不到的停住紀錄"
assert_eq "$(grep -c 'mr view' "$GL")" 1 "放行路徑 forge 只查一次：$(cat "$GL")"
cp "$FX/report-bs.md" "$CB/report.md"

# --- hook 傳給 forge 的上限扣掉真的已用秒數：讀 transcript 的 dd 慢 3 秒，forge 看到的上限要小於 5 ---
mkdir -p "$FX/slowbin"; TOL="$FX/forge-timeout.log"
printf '#!/usr/bin/env bash\nsleep 3\nexec /bin/dd "$@"\n' > "$FX/slowbin/dd"; chmod +x "$FX/slowbin/dd"
printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$OPSX_MR_TIMEOUT" >> "%s"\nexec "%s/fakebin/glab" "$@"\n' "$TOL" "$FX" > "$FX/slowbin/glab"; chmod +x "$FX/slowbin/glab"
rm -rf "$STOP_STATE"; : > "$GL"; : > "$TOL"; : > "$T"
printf '{"cwd":"%s","stop_hook_active":false,"transcript_path":"%s"}' "$RB" "$T" | PATH="$FX/slowbin:$PATH" OPSX_FAKE_LOG="$GL" OPSX_TEST_GLAB_JSON="$FX/mr-bs.json" OPSX_MR_CACHE_TTL=0 bash "$H/openspec-stop-gate.sh" > /dev/null 2>&1
fto="$(sed -n 1p "$TOL")"
[ -n "$fto" ] && [ "$fto" -le 3 ] || fail "讀 transcript 用了 3 秒，forge 上限要 ≤ 3，實際「${fto}」"

# --- forge 上限依 hook 已用時間（Scenario Outline）：6 減已用，至少 1、最多 5 ---
budget() { ( source "$OPSX_ROOT/bin/lib/mr.sh"; mr_stop_timeout "$1" ); }
budget_row() { assert_eq "$(budget "$1")" "$2" "已用 $1 秒時 forge 上限"; }
budget_row 0 5
budget_row 3 3
budget_row 4 2
budget_row 1 5
budget_row 2 4
budget_row 5 1
budget_row 6 1
budget_row 10 1

# --- transcript 讀不到時當作沒有背景工作（反例）：存在但沒有讀取權限 ---
rm -rf "$STOP_STATE"; rm -f "$C/gates.md"; start_monitor job1 > "$T"; chmod 000 "$T"
out="$(sg "$T")"; chmod 644 "$T"
assert_eq "$(decision "$out")" block "transcript 讀不到要照擋：$out"

echo "stop-gate-background-wait ok"
