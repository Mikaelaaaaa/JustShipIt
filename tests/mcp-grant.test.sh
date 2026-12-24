#!/usr/bin/env bash
# MCP 工具授權：approval gate 的 action 是 mcp__<server>__<tool> 清單時，opsx answer 寫卡層或 repo 層，
# autopilot claude pane 的 settings allow 帶上准過的工具，已派出的 claude 卡 relaunch。
# 驗收：specs/mcp-grant/spec.md、specs/grant-action/spec.md「MCP 工具名照常授權」
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
use_fakes herdr ps
export OPSX_FAKE_LOG="$FX/herdr.log"; : > "$OPSX_FAKE_LOG"
export OPSX_DRIVE_MAX=0
export OPSX_DISPATCH_RETRY_SLEEP=0
export OPSX_TEST_HERDR_AGENTS="$FX/agents.json"
SID=329c1d2a-42f9-4e58-a57d-c55ea78ac173
SD="$OPSX_STATE_DIR"; J="$SD/dispatch.json"; PD="${SD}-protected"; GT="$SD/grants.toml"
READ=mcp__claude_ai_Claude_Docs__read; QUERY=mcp__claude_ai_Claude_Docs__query

R="$(mk_repo opsx-workflow)"; C="$R/openspec/changes/c"
mkdir -p "$C"; printf 'schema: opsx\nkind: dev\n' > "$C/.openspec.yaml"; printf -- '- [ ] 1.1 x\n' > "$C/tasks.md"
pane_status() { # <agent_status>：假 herdr 的 agent list 只有這張卡的 pane
  printf '{"id":"cli:agent:list","result":{"agents":[{"agent":"claude","agent_session":{"agent":"claude","kind":"id","source":"herdr:claude","value":"%s"},"agent_status":"%s","pane_id":"w1:pE","tab_id":"w1:tB","workspace_id":"w1"}],"type":"agent_list"}}\n' "$SID" "$1" > "$OPSX_TEST_HERDR_AGENTS"
}
pane_status idle
cd "$R"

entry() { # <agent> [mode] [drive_pid]：dispatch.json 只有這張卡，mode 預設 autopilot，drive_pid 預設 null
  printf '{"opsx-workflow/c":{"pane":"w1:pE","tab":"w1:tB","workspace":"w","workspace_id":"w1","agent":"%s","model":"claude-sonnet-5-5","mode":"%s","worktree":"/x","kind":"dev","branch":"feat/c/mikaela","grants":[],"once":[],"drive_pid":%s,"account":"acct-a"}}' "$1" "${2:-autopilot}" "${3:-null}" > "$J"
  mkdir -p "$CLAUDE_CONFIG_DIR"; printf '{"oauthAccount":{"accountUuid":"acct-a"}}' > "$CLAUDE_CONFIG_DIR/.claude.json"
}
# 假 drive：活著的程序，假 ps 印的命令列是 `…/opsx drive c`，drivepid 認得是這張卡的 drive
sleep 120 >/dev/null 2>&1 & DRIVE=$!
trap 'kill "$DRIVE" 2>/dev/null; rm -rf "$FX"' EXIT
export OPSX_TEST_PS_CMD="bash /x/bin/opsx drive c"
fresh() { # <gate id> <action>：一個 open 的 approval gate，授權檔歸零，claude 卡已派出
  printf '## %s\ntype: approval\naction: %s\nstatus: open\n問題: 讀規格\n' "$1" "$2" > "$C/gates.md"
  rm -f "$PD/authz.json"; printf '# 開頭註解\n\n[repos."opsx-workflow"]\npush = true\n' > "$GT"
  entry claude; : > "$OPSX_FAKE_LOG"
}
card_grants() { python3 -I -c 'import json,sys
try: print(json.dumps(json.load(open(sys.argv[1]))["opsx-workflow/c"].get("grants",[])))
except FileNotFoundError: print("MISSING")' "$PD/authz.json"; }
repo_val() { python3 -I -c 'import tomllib,sys;print(tomllib.load(open(sys.argv[1],"rb"))["repos"]["opsx-workflow"].get(sys.argv[2],"MISSING"))' "$GT" "$1"; }
starts() { grep -c '^agent start ' "$OPSX_FAKE_LOG"; }

# --- action 格式判定：正例寫進卡層 grants ---
fresh g1 "$READ"
out="$(opsx answer c --gate g1 --grant card 允許 2>&1)"; assert_eq "$?" 0 "單支工具卡層: $out"
assert_eq "$(card_grants)" "[\"$READ\"]"
fresh g1 "$READ, $QUERY"
out="$(opsx answer c --gate g1 --grant card 允許 2>&1)"; assert_eq "$?" 0 "兩支工具卡層: $out"
assert_eq "$(card_grants)" "[\"$READ\", \"$QUERY\"]"
grep -q '^status: answered' "$C/gates.md" || fail "准了要把 gate 改成 answered"
# 已有的不重複加
printf '## g9\ntype: approval\naction: %s\nstatus: open\n問題: 再一次\n' "$READ" >> "$C/gates.md"
out="$(opsx answer c --gate g9 --grant card 允許 2>&1)"; assert_eq "$?" 0 "重複准: $out"
assert_eq "$(card_grants)" "[\"$READ\", \"$QUERY\"]" "已有的工具不重複加"

# --- action 格式判定：反例在改檔前拒絕，訊息帶 gate 與值 ---
while IFS='|' read -r action bad; do
  for how in card repo; do
    fresh g1 "$action"; cp "$C/gates.md" "$FX/before.md"; cp "$GT" "$FX/before.toml"
    out="$(opsx answer c --gate g1 --grant "$how" 允許 2>&1)"; [ $? -ne 0 ] || fail "${action}（${how}）要拒絕"
    case "$out" in *g1*) ;; *) fail "${action}（${how}）訊息要含 gate id: $out" ;; esac
    case "$out" in *"裡「${bad}」不是完整"*) ;; *) fail "${action}（${how}）訊息要點名不合格的值「${bad}」: $out" ;; esac
    cmp -s "$C/gates.md" "$FX/before.md" || fail "${action}（${how}）拒絕時 gates.md 不該變"
    cmp -s "$GT" "$FX/before.toml" || fail "${action}（${how}）拒絕時 grants.toml 不該變"
    assert_eq "$(card_grants)" MISSING "${action}（${how}）拒絕時受保護位置不該寫"
  done
done <<ROWS
mcp__claude_ai_Claude_Docs|mcp__claude_ai_Claude_Docs
mcp__claude_ai_Claude_Docs__*|mcp__claude_ai_Claude_Docs__*
mcp____read|mcp____read
$READ, push|push
$READ,|
mcp__a b__read|mcp__a b__read
ROWS

# --- repo 層：每支工具一個 = true 鍵，檔案其他內容照留 ---
fresh g1 "$READ, $QUERY"
out="$(opsx answer c --gate g1 --grant repo 允許 2>&1)"; assert_eq "$?" 0 "repo 層: $out"
assert_eq "$(repo_val push)" True "原有的 push 留著"
assert_eq "$(repo_val "$READ")" True; assert_eq "$(repo_val "$QUERY")" True
assert_grep '^# 開頭註解' "$GT"
assert_eq "$(card_grants)" MISSING "repo 層不寫卡層"
# 手寫的非布林 MCP 值：repo 層重寫 grants.toml 前報錯，不把 "false" 改成 true
fresh g1 push; UPD=mcp__claude_ai_Claude_Docs__update
printf '[repos."other"]\n%s = "false"\n\n[repos."opsx-workflow"]\npush = true\n' "$UPD" > "$GT"; cp "$GT" "$FX/before.toml"
out="$(opsx answer c --gate g1 --grant repo 允許 2>&1)"; [ $? -ne 0 ] || fail "grants.toml 有非布林 MCP 值時 repo 層要拒絕: $out"
case "$out" in *other*"$UPD"*false*) ;; *) fail "訊息要含 repo、鍵與值: $out" ;; esac
cmp -s "$GT" "$FX/before.toml" || fail "拒絕時 grants.toml 不該變：$(cat "$GT")"

# --- MCP 不給這次 ---
fresh g1 "$READ"; cp "$C/gates.md" "$FX/before.md"
out="$(opsx answer c --gate g1 --grant this 允許 2>&1)"; [ $? -ne 0 ] || fail "MCP 的這次要拒絕"
case "$out" in *g1*) ;; *) fail "這次的拒絕訊息要含 gate id: $out" ;; esac
cmp -s "$C/gates.md" "$FX/before.md" || fail "這次被拒時 gate 仍是 open"
assert_no_file "$PD/authz.json"

# --- codex 卡：卡層拒絕、repo 層照寫、不 relaunch ---
fresh g1 "$READ"; entry codex
out="$(opsx answer c --gate g1 --grant card 允許 2>&1)"; [ $? -ne 0 ] || fail "codex 卡的卡層 MCP 授權要拒絕"
case "$out" in *codex*) ;; *) fail "訊息要說 codex: $out" ;; esac
assert_eq "$(card_grants)" MISSING "codex 卡被拒時受保護位置不該寫"
grep -q '^status: open' "$C/gates.md" || fail "codex 卡被拒時 gate 仍是 open"
out="$(opsx answer c --gate g1 --grant repo 允許 2>&1)"; assert_eq "$?" 0 "codex 卡的 repo 層: $out"
assert_eq "$(repo_val "$READ")" True
assert_eq "$(starts)" 0 "codex 卡不 relaunch"
grep -q '^agent prompt c 允許.*這個 pane 讀不到' "$OPSX_FAKE_LOG" || fail "codex 卡的 repo 層答案要說這個 pane 讀不到（D26）：$(cat "$OPSX_FAKE_LOG")"

# --- 沒記 agent 的舊條目當 claude（D22）：卡層照寫並 relaunch ---
fresh g1 "$READ"
python3 -I -c 'import json,sys;d=json.load(open(sys.argv[1]));d["opsx-workflow/c"].pop("agent");json.dump(d,open(sys.argv[1],"w"))' "$J"
out="$(opsx answer c --gate g1 --grant card 允許 2>&1)"; assert_eq "$?" 0 "沒記 agent 的舊條目卡層: $out"
assert_eq "$(card_grants)" "[\"$READ\"]" "沒記 agent 的舊條目照寫卡層"
assert_eq "$(starts)" 1 "沒記 agent 的舊條目當 claude 要 relaunch：$(cat "$OPSX_FAKE_LOG")"

# --- 准了就 relaunch：已派出的 claude 卡，卡層與 repo 層各一次；relaunch 後的 settings 帶著那支工具 ---
SET="$SD/settings/opsx-workflow-c-autopilot.json"
allow_of() { python3 -I -c 'import json,sys;print(json.dumps([a for a in json.load(open(sys.argv[1]))["permissions"].get("allow",[]) if a.startswith("mcp__")]))' "$1"; }
for how in card repo; do
  fresh g1 "$READ"
  out="$(opsx answer c --gate g1 --grant "$how" 允許 2>&1)"; assert_eq "$?" 0 "claude ${how}: $out"
  assert_eq "$(grep -c "^agent start c --kind claude --pane w1:pE -- --resume $SID " "$OPSX_FAKE_LOG")" 1 "${how}：relaunch 一次、接回原 session：$(cat "$OPSX_FAKE_LOG")"
  assert_eq "$(allow_of "$SET")" "[\"$READ\"]" "${how}：relaunch 後的 settings 有這支工具"
  assert_grep '^agent prompt c 允許' "$OPSX_FAKE_LOG"
  assert_not_grep '這個 pane 讀不到' "$OPSX_FAKE_LOG"
  first_start="$(grep -n '^agent start c' "$OPSX_FAKE_LOG" | head -1 | cut -d: -f1)"
  first_prompt="$(grep -n '^agent prompt c 允許' "$OPSX_FAKE_LOG" | head -1 | cut -d: -f1)"
  [ "$first_start" -lt "$first_prompt" ] || fail "${how}：答案要在 relaunch 之後才送：$(cat "$OPSX_FAKE_LOG")"
done

# --- interactive 派出的 claude 卡：settings 不寫 MCP allow。卡層拒絕不改檔（D16）；repo 層照寫、不 relaunch ---
fresh g1 "$READ"; entry claude interactive; cp "$C/gates.md" "$FX/before.md"
out="$(opsx answer c --gate g1 --grant card 允許 2>&1)"; [ $? -ne 0 ] || fail "interactive 卡的卡層 MCP 授權要拒絕: $out"
case "$out" in *interactive*"--grant repo"*) ;; *) fail "訊息要說 interactive 讀不到、改用 --grant repo: $out" ;; esac
assert_eq "$(card_grants)" MISSING "interactive 卡被拒時受保護位置不該寫"
cmp -s "$C/gates.md" "$FX/before.md" || fail "interactive 卡被拒時 gates.md 不該變"
out="$(opsx answer c --gate g1 --grant repo 允許 2>&1)"; assert_eq "$?" 0 "interactive repo: $out"
assert_eq "$(repo_val "$READ")" True "interactive 卡的 repo 層照寫"
assert_eq "$(starts)" 0 "interactive 卡（repo）不 relaunch"
grep -q '^agent prompt c 允許.*這個 pane 讀不到' "$OPSX_FAKE_LOG" || fail "interactive 卡的 repo 層答案要說這個 pane 讀不到（D26）：$(cat "$OPSX_FAKE_LOG")"

# --- relaunch 被拒（pane 還在 working）：授權照寫、記待 relaunch、答案照送並說 drive 會 relaunch，answer 以 0 退出 ---
pending() { python3 -I -c 'import json,sys;print(json.load(open(sys.argv[1]))["opsx-workflow/c"].get("relaunch_pending") or "NONE")' "$J"; }
# 沒有活著的 drive（drive_pid 是 null）：沒人會補 relaunch，不記待 relaunch，非零退出並印指令（D25）
fresh g1 "$READ"; pane_status working
out="$(opsx answer c --gate g1 --grant repo 允許 2>&1)"; [ $? -ne 0 ] || fail "沒有 drive 時 relaunch 被拒要非零: $out"
case "$out" in *"opsx relaunch c"*) ;; *) fail "沒有 drive 時要印 relaunch 指令: $out" ;; esac
assert_eq "$(pending)" NONE "沒有 drive 不記待 relaunch"
# drive 的 pid 已經不在：一樣不記
fresh g1 "$READ"; entry claude autopilot 999999
out="$(opsx answer c --gate g1 --grant repo 允許 2>&1)"; [ $? -ne 0 ] || fail "drive pid 不在時 relaunch 被拒要非零: $out"
assert_eq "$(pending)" NONE "drive pid 不在不記待 relaunch"
# 有活著的 drive：記待 relaunch、退出 0
fresh g1 "$READ"; entry claude autopilot "$DRIVE"
out="$(opsx answer c --gate g1 --grant repo 允許 2>&1)"; assert_eq "$?" 0 "relaunch 被拒時 answer 照常結束: $out"
assert_eq "$(repo_val "$READ")" True "relaunch 被拒前授權已寫"
grep -q '^status: answered' "$C/gates.md" || fail "relaunch 被拒時 gate 仍是 answered"
assert_eq "$(starts)" 0 "working 的 pane 沒被重開"
grep -q '^agent prompt c 允許.*drive 會 relaunch' "$OPSX_FAKE_LOG" || fail "答案要送進 agent 並說 drive 會 relaunch：$(cat "$OPSX_FAKE_LOG")"
[ "$(pending)" != NONE ] || fail "dispatch 條目要記 relaunch_pending：$(cat "$J")"
# pane 閒下來後 relaunch 成功：清掉 relaunch_pending
pane_status idle
out="$(opsx relaunch c 2>&1)"; assert_eq "$?" 0 "待 relaunch 的卡 relaunch: $out"
assert_eq "$(pending)" NONE "relaunch 成功後 relaunch_pending 要清掉"
# relaunch 因別的原因失敗（grants.toml 有只到 server 的鍵）：非零退出、帶 relaunch 的原因、不記待 relaunch
fresh g1 "$READ"; printf '[repos."opsx-workflow"]\nmcp__claude_ai_Claude_Docs = true\n' > "$GT"
out="$(opsx answer c --gate g1 --grant card 允許 2>&1)"; [ $? -ne 0 ] || fail "relaunch 寫 settings 失敗時 answer 要非零: $out"
case "$out" in *mcp__claude_ai_Claude_Docs*) ;; *) fail "訊息要帶 relaunch 失敗的原因: $out" ;; esac
assert_eq "$(pending)" NONE "別的原因失敗不記待 relaunch"

# --- drive 補 relaunch（D11、D20）：跑的是自己這份 opsx，不是 PATH 上的（D29） ---
set_pending() { python3 -I -c 'import json,sys
p=sys.argv[1]; d=json.load(open(p)); d["opsx-workflow/c"]["relaunch_pending"]="2026-12-07T17:00:00+08:00"; json.dump(d,open(p,"w"))' "$J"; }
drive_pid_of() { python3 -I -c 'import json,sys;print(json.load(open(sys.argv[1]))["opsx-workflow/c"].get("drive_pid"))' "$J"; }
mkdir -p "$FX/badbin"; printf '#!/usr/bin/env bash\necho "opsx: PATH 上的舊版" >&2\nexit 1\n' > "$FX/badbin/opsx"; chmod +x "$FX/badbin/opsx"
DLOG="$OPSX_STATE_DIR/drive-opsx-workflow-c.log"
fresh g1 "$READ"; pane_status idle; set_pending; rm -f "$DLOG"
out="$(PATH="$FX/badbin:$PATH" OPSX_DRIVE_MAX=1 OPSX_DRIVE_POLL=0 bash "$OPSX_ROOT/bin/opsx" drive c 2>&1)"; assert_eq "$?" 0 "drive 補 relaunch: $out"
assert_eq "$(starts)" 1 "PATH 上的 opsx 壞了也照樣 relaunch：$out"
assert_eq "$(pending)" NONE "relaunch 成功清掉 relaunch_pending"
assert_not_grep '^## relaunch-failed' "$C/gates.md"
# relaunch 在背景起的新 drive（OPSX_DRIVE_MAX=1）跑完一輪才往下，免得它寫進後面測試的假 herdr log
n=0; until [ -s "$DLOG" ] && [ "$(drive_pid_of)" = None ]; do [ "$n" -lt 100 ] || fail "背景 drive 沒結束：$(cat "$DLOG" 2>/dev/null)"; sleep 0.1; n=$((n + 1)); done
# relaunch 失敗（pane 還在 working）：清記號，寫 relaunch-failed gate 附錯誤原文與指令
fresh g1 "$READ"; pane_status working; set_pending
out="$(OPSX_DRIVE_MAX=1 OPSX_DRIVE_POLL=0 bash "$OPSX_ROOT/bin/opsx" drive c 2>&1)"; assert_eq "$?" 0 "drive 補 relaunch 失敗: $out"
assert_eq "$(pending)" NONE "relaunch 失敗也清掉 relaunch_pending"
assert_grep '^## relaunch-failed-1$' "$C/gates.md"
assert_grep '只對 idle、blocked 或 done 動手' "$C/gates.md"
assert_grep "opsx relaunch c --repo $R" "$C/gates.md"
ended_of() { python3 -I -c 'import json,sys;print(json.load(open(sys.argv[1]))["opsx-workflow/c"].get("drive_ended") or "NONE")' "$J"; }
# relaunch 失敗、開題撞鎖試滿 3 次停下（D10）：drive 在 relaunch 前已放掉 drive_pid，收工原因照樣記下，協調者不再補 drive 重跑 relaunch
fresh g1 "$READ"; pane_status working; set_pending; : > "$OPSX_FAKE_LOG"
export OPSX_GATES_LOCK_SECONDS=1
hold_gates_lock "$C/gates.md" 60
out="$(OPSX_DRIVE_MAX=1 OPSX_DRIVE_POLL=0 bash "$OPSX_ROOT/bin/opsx" drive c 2>&1)"; assert_eq "$?" 0 "relaunch 失敗、開題撞鎖到上限: $out"
release_gates_lock; unset OPSX_GATES_LOCK_SECONDS
case "$(ended_of)" in *鎖*) ;; *) fail "撞鎖停下要記 drive_ended：$(cat "$J")" ;; esac
[ "$(pending)" != NONE ] || fail "題沒寫成要留著 relaunch_pending：$(cat "$J")"
assert_not_grep '^## relaunch-failed' "$C/gates.md"
rm -f "$C/gates.md.lock"
# relaunch 失敗、題因為鎖以外的原因寫不進去（gates.md 是 symlink）：照樣清記號並記收工原因（D12），不再每輪 relaunch
fresh g1 "$READ"; pane_status working; set_pending
rm -f "$C/gates.md"; ln -s "$FX/nowhere-gates" "$C/gates.md"
out="$(OPSX_DRIVE_MAX=1 OPSX_DRIVE_POLL=0 bash "$OPSX_ROOT/bin/opsx" drive c 2>&1)"; assert_eq "$?" 0 "relaunch 失敗、題寫不進去: $out"
assert_eq "$(pending)" NONE "題寫不進去也清掉 relaunch_pending"
[ "$(ended_of)" != NONE ] || fail "題寫不進去要記 drive_ended：$(cat "$J")"
assert_no_file "$FX/nowhere-gates"
rm -f "$C/gates.md"

# --- drive 被人手動停（D30）：有待 relaunch 就清記號、開 relaunch-failed gate；沒有就不寫 ---
printf 'touch "%s/waiting"; n=0; while [ ! -e "%s/release" ] && [ "$n" -lt 50 ]; do sleep 0.1; n=$((n + 1)); done\n' "$FX" "$FX" > "$FX/hold.sh"
stop_drive() { # 起 drive、等它卡在 herdr agent wait，送 TERM；回 drive 的退出碼
  rm -f "$FX/waiting" "$FX/release"
  OPSX_TEST_ON_WAIT="$FX/hold.sh" OPSX_DRIVE_MAX=3 OPSX_DRIVE_POLL=0 bash "$OPSX_ROOT/bin/opsx" drive c > "$FX/drive.out" 2>&1 & local dp=$!
  local n=0; until [ -e "$FX/waiting" ]; do [ "$n" -lt 100 ] || fail "drive 沒走到 agent wait：$(cat "$FX/drive.out")"; sleep 0.1; n=$((n + 1)); done
  kill -TERM "$dp"; local rc=0; wait "$dp" || rc=$?; touch "$FX/release"; return "$rc"
}
fresh g1 "$READ"; pane_status working; set_pending
stop_drive; assert_eq "$?" 143 "TERM 結束：$(cat "$FX/drive.out")"
assert_eq "$(pending)" NONE "手動停的 drive 要清掉 relaunch_pending"
assert_grep '^## relaunch-failed-1$' "$C/gates.md"
assert_grep '^status: open$' "$C/gates.md"
assert_grep '手動停' "$C/gates.md"
assert_grep "opsx relaunch c --repo $R" "$C/gates.md"
fresh g1 "$READ"
stop_drive; assert_eq "$?" 143 "沒有待 relaunch 的 TERM：$(cat "$FX/drive.out")"
assert_not_grep '^## relaunch-failed' "$C/gates.md"
# relaunching_at 超過十分鐘是被強制終止的 relaunch 留下的殘留（D33）：照常清記號、開 gate；十分鐘內算 relaunch 進行中，不動
set_relaunching() { # <幾分鐘前>
  python3 -I -c 'import datetime,json,sys
p=sys.argv[1]; d=json.load(open(p))
d["opsx-workflow/c"]["relaunching_at"]=(datetime.datetime.now(datetime.timezone.utc)-datetime.timedelta(minutes=int(sys.argv[2]))).isoformat(timespec="seconds")
json.dump(d,open(p,"w"))' "$J" "$1"; }
fresh g1 "$READ"; pane_status working; set_pending; set_relaunching 20
stop_drive; assert_eq "$?" 143 "殘留標記的 TERM：$(cat "$FX/drive.out")"
assert_eq "$(pending)" NONE "relaunching_at 是 20 分鐘前要清掉 relaunch_pending"
assert_grep '^## relaunch-failed-1$' "$C/gates.md"
fresh g1 "$READ"; pane_status working; set_pending; set_relaunching 1
stop_drive; assert_eq "$?" 143 "relaunch 進行中的 TERM：$(cat "$FX/drive.out")"
[ "$(pending)" != NONE ] || fail "relaunch 進行中（1 分鐘前）不清 relaunch_pending"
assert_not_grep '^## relaunch-failed' "$C/gates.md"
# 板上的「停止」也是 TERM，但卡停了就不用 relaunch：opsx stop 先清記號再 kill，drive 不開 gate
fresh g1 "$READ"; pane_status working; set_pending; rm -f "$FX/waiting" "$FX/release"
OPSX_TEST_ON_WAIT="$FX/hold.sh" OPSX_DRIVE_MAX=3 OPSX_DRIVE_POLL=0 bash "$OPSX_ROOT/bin/opsx" drive c > "$FX/drive.out" 2>&1 & DP=$!
n=0; until [ -e "$FX/waiting" ]; do [ "$n" -lt 100 ] || fail "drive 沒走到 agent wait：$(cat "$FX/drive.out")"; sleep 0.1; n=$((n + 1)); done
out="$(opsx stop c 2>&1)"; assert_eq "$?" 0 "opsx stop: $out"
wait "$DP"; touch "$FX/release"
assert_eq "$(pending)" NONE "stop 要清掉 relaunch_pending"
assert_not_grep '^## relaunch-failed' "$C/gates.md"

# --- 沒派出不 relaunch，grants.toml 照寫 ---
fresh g1 "$READ"; printf '{}' > "$J"
out="$(opsx answer c --gate g1 --grant repo 允許 2>&1)"; assert_eq "$?" 0 "沒派出的 repo 層: $out"
assert_eq "$(starts)" 0 "沒派出不 relaunch"
assert_eq "$(repo_val "$READ")" True

# --- settings：准過的 MCP 工具進 autopilot allow，每次照授權來源整份重寫 ---
source "$OPSX_ROOT/bin/lib/common.sh"
source "$OPSX_ROOT/bin/lib/python.sh"
opsx_python_load || fail "python 載不起來：$OPSX_PY_ERR"
source "$OPSX_ROOT/bin/lib/launch.sh"
mkdir -p "$PD"
S="$SD/settings/opsx-workflow-s-autopilot.json"; SI="$SD/settings/opsx-workflow-s-interactive.json"
printf '[repos."opsx-workflow"]\npush = true\n%s = true\n' "$READ" > "$GT"
printf '{"opsx-workflow/s":{"grants":["push","%s","%s"]},"other/s":{"grants":["mcp__x__y"]}}' "$QUERY" "$READ" > "$PD/authz.json"
launch_args claude claude-sonnet-5-5 autopilot opsx-workflow s "$R"
assert_eq "$(allow_of "$S")" "[\"$READ\", \"$QUERY\"]" "repo 層與卡層各進一次、別的 repo 的卡不算"
# 手改過的 settings：重派照授權來源整份重寫
printf '{"permissions":{"allow":["mcp__hand__edit"]}}' > "$S"
launch_args claude claude-sonnet-5-5 autopilot opsx-workflow s "$R"
assert_eq "$(allow_of "$S")" "[\"$READ\", \"$QUERY\"]" "重派後 MCP 工具仍在、手改的不在"
# 撤回後重派就沒有；值為 false 的鍵不進 allow
printf '[repos."opsx-workflow"]\n%s = false\n' "$READ" > "$GT"
printf '{"opsx-workflow/s":{"grants":["push"]}}' > "$PD/authz.json"
launch_args claude claude-sonnet-5-5 autopilot opsx-workflow s "$R"
assert_eq "$(allow_of "$S")" '[]' "撤回後與 false 的鍵都不進 allow"
# interactive 不寫 allow
printf '[repos."opsx-workflow"]\n%s = true\n' "$READ" > "$GT"
launch_args claude claude-sonnet-5-5 interactive opsx-workflow s "$R"
python3 -I -c 'import json,sys;p=json.load(open(sys.argv[1]))["permissions"];assert "allow" not in p,p' "$SI" || fail "interactive 不寫 allow"
# grants.toml 手寫了只到 server 的鍵：派工報錯並點名，不把整台 server 放進 allow
printf '[repos."opsx-workflow"]\nmcp__claude_ai_Claude_Docs = true\n' > "$GT"
out="$(write_settings "$S" opsx-workflow "$R/openspec" autopilot s 2>&1)" && fail "不合格的 MCP 鍵要報錯"
case "$out" in *mcp__claude_ai_Claude_Docs*) ;; *) fail "訊息要點名不合格的鍵: $out" ;; esac
# 卡層 grants 裡只到 server 的名字：一樣報錯點名，不放進 allow
printf '[repos."opsx-workflow"]\npush = true\n' > "$GT"
printf '{"opsx-workflow/s":{"grants":["mcp__claude_ai_Claude_Docs"]}}' > "$PD/authz.json"
out="$(write_settings "$S" opsx-workflow "$R/openspec" autopilot s 2>&1)" && fail "卡層不合格的 MCP 名字要報錯"
case "$out" in *mcp__claude_ai_Claude_Docs*) ;; *) fail "訊息要點名卡層不合格的名字: $out" ;; esac
printf '{}' > "$PD/authz.json"
# 代管的 pane（feature session、fan-out）：herdr 名是 f 的成員卡，卡層 MCP 授權都進這個 pane 的 allow；別的 pane 的卡不進
printf '[repos."opsx-workflow"]\npush = true\n' > "$GT"
printf '{"opsx-workflow/@f":{"mode":"autopilot","agent":"claude"},"opsx-workflow/m":{"via":"@f","herdr_name":"f","mode":"autopilot"},"opsx-workflow/x":{"via":"@f","herdr_name":"f","mode":"stopped"},"opsx-workflow/r":{"via":"@f","herdr_name":"f","mode":"autopilot","released_at":"2026-12-07T10:00:00+08:00"},"opsx-workflow/n":{"via":"@g","herdr_name":"g","mode":"autopilot"}}' > "$J"
printf '{"opsx-workflow/m":{"grants":["%s"]},"opsx-workflow/x":{"grants":["mcp__x__stopped"]},"opsx-workflow/r":{"grants":["mcp__x__released"]},"opsx-workflow/n":{"grants":["%s"]}}' "$READ" "$QUERY" > "$PD/authz.json"
SF="$SD/settings/opsx-workflow-f-autopilot.json"
write_settings "$SF" opsx-workflow "$R/openspec" autopilot f || fail "代管 pane 的 settings 寫不出來"
assert_eq "$(allow_of "$SF")" "[\"$READ\"]" "成員卡的卡層 MCP 授權進代管 pane 的 allow，停掉的、已放掉的（D19）與別的 pane 的不進"
printf '{}' > "$J"; printf '{}' > "$PD/authz.json"
# MCP 鍵值不是布林（D10）：報錯並點名鍵與值；false 照舊略過
printf '[repos."opsx-workflow"]\n%s = "true"\n' "$READ" > "$GT"
out="$(write_settings "$S" opsx-workflow "$R/openspec" autopilot s 2>&1)" && fail "字串 true 要報錯"
case "$out" in *"$READ"*"true"*) ;; *) fail "訊息要含鍵名與值（字串）: $out" ;; esac
printf '[repos."opsx-workflow"]\n%s = 1\n' "$READ" > "$GT"
out="$(write_settings "$S" opsx-workflow "$R/openspec" autopilot s 2>&1)" && fail "數字 1 要報錯"
case "$out" in *"$READ"*1*) ;; *) fail "訊息要含鍵名與值（數字）: $out" ;; esac
printf '[repos."opsx-workflow"]\n%s = false\n' "$READ" > "$GT"
out="$(write_settings "$S" opsx-workflow "$R/openspec" autopilot s 2>&1)"; assert_eq "$?" 0 "false 不報錯: $out"
assert_eq "$(allow_of "$S")" '[]' "false 的鍵不進 allow"

echo ok
