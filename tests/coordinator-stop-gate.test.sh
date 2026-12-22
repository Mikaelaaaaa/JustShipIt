#!/usr/bin/env bash
# 協調者的 Stop 檢查（hooks/opsx-coordinator-stop.sh）：還有開著的代跑題時擋停，列出 <repo>/<slug> <gate id>；判斷題由一次性 claude 答，不擋。
# 驗收：openspec/changes/coordinator-no-idle-stop/specs/coordinator-stop-gate/spec.md
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
H="$OPSX_ROOT/hooks"
export CLAUDE_PLUGIN_ROOT="$OPSX_ROOT"
mkdir -p "$OPSX_STATE_DIR"

R="$(mk_repo demo)"
C="$R/openspec/changes/card-a"
J="$OPSX_STATE_DIR/coordinator.json"
CHAIN="$OPSX_STATE_DIR/stop-chain/coordinator"
SAID="$OPSX_STATE_DIR/stop-said/coordinator"
ERR="$FX/stop.err"
printf '[[source]]\npath = "%s"\n' "$R" > "$OPSX_STATE_DIR/sources.toml"

# 停一次：stdout 印出來，stderr 進 $ERR，退出碼進 $FX/stop.rc
stop() { # <session_id>
  local rc=0
  printf '{"session_id":"%s","cwd":"%s","hook_event_name":"Stop","stop_hook_active":false}' "$1" "$R" \
    | bash "$H/opsx-coordinator-stop.sh" 2>"$ERR" || rc=$?
  printf '%s' "$rc" > "$FX/stop.rc"
}
rc() { cat "$FX/stop.rc"; }
decision() { [ -z "$1" ] && { echo allow; return; }; printf '%s' "$1" | jq -r '.decision // "allow"'; }
reason() { printf '%s' "$1" | jq -r '.reason'; }
fresh() { # 只留一張空卡 card-a，清掉計數與停住紀錄
  rm -rf "$R/openspec/changes" "$OPSX_STATE_DIR/stop-chain" "$OPSX_STATE_DIR/stop-said"
  mkdir -p "$C"; printf 'schema: opsx\ncreated: 2026-12-11\n' > "$C/.openspec.yaml"
  printf '{"session_id":"coord"}\n' > "$J"
}
dispatched() { # <autopilot|interactive|none>
  if [ "$1" = none ]; then printf '{}' > "$OPSX_STATE_DIR/dispatch.json"
  else printf '{"demo/card-a":{"mode":"%s","pane":"w1:p1","agent":"claude","worktree":"%s"}}' "$1" "$R" > "$OPSX_STATE_DIR/dispatch.json"; fi
}
# coordinate 只在有 sandbox-exec 時代跑（design D16）；測試用一個一定在的執行檔頂替
export OPSX_SANDBOX_EXEC=/usr/bin/true
gate() { # <檔> <id> <type> <status> <其餘欄位，printf %b 展開>
  printf '## %s\ntype: %s\nstatus: %s\n問題: 要怎麼做？\n%b' "$2" "$3" "$4" "$5" > "$1"
}
# 一列 Examples：派工、型別、狀態、其餘欄位、要擋（block）或放行（allow）
row() { # <名字> <派工> <型別> <狀態> <其餘欄位> <block|allow>
  local out
  fresh; dispatched "$2"; gate "$C/gates.md" g1 "$3" "$4" "$5"
  out="$(stop coord)"
  assert_eq "$(decision "$out")" "$6" "$1: $out $(cat "$ERR")"
  if [ "$6" = block ]; then
    reason "$out" | grep -qF 'demo/card-a g1' || fail "$1：擋停訊息要列 demo/card-a g1: $out"
    assert_eq "$(cat "$ERR")" "" "$1：擋停時 stderr 要空"
  fi
}
JUDGE_REC='選項: 照 A 做 (Recommended) | 照 B 做\n建議: 照 A 做\n'
RUN_REC='needs: run\nby: coordinator\n建議: git push origin feat/x\n'

# --- 一般場景 ---
row "autopilot 判斷題交一次性" autopilot decision open "$JUDGE_REC" allow
row "autopilot 代跑題" autopilot decision open "$RUN_REC" block
row "答完的題" autopilot decision answered "$RUN_REC" allow
row "approval" autopilot approval open 'action: push\n建議: 授權 push\n' allow
# --- 邊界場景 ---
row "已轉給使用者" autopilot decision open 'needs: run\nby: user\n建議: git push origin feat/x\n' allow
row "沒派出的判斷題" none decision open "$JUDGE_REC" allow
row "沒派出的代跑題" none decision open "$RUN_REC" allow
row "沒有建議" autopilot decision open '' allow
row "互動模式" interactive decision open "$JUDGE_REC" allow
row "等別張卡" autopilot decision open "${JUDGE_REC}waits-on: card-b\n" allow
# coordinate 自己代跑的白名單測試指令不歸協調者 session（design D5）
row "白名單代跑題" autopilot decision open 'needs: run\nby: coordinator\n建議: pnpm vitest run a.test.ts\n' allow
# 沒有 sandbox-exec 時 coordinate 不代跑，這題照舊歸協調者（design D16）
OPSX_SANDBOX_EXEC="$FX/no-sandbox-exec"
row "白名單代跑題但沒有沙盒" autopilot decision open 'needs: run\nby: coordinator\n建議: pnpm vitest run a.test.ts\n' block
OPSX_SANDBOX_EXEC=/usr/bin/true
# 代跑完答不進去（有 .failed 記號）的白名單題，coordinate 不再跑，照一般代跑題歸協調者（design D21）
MARK="$("$(cat "$OPSX_STATE_DIR/python")" -I -c 'import sys; sys.path.insert(0, sys.argv[1]); import mechshape
print(mechshape.failed_mark(sys.argv[2], "demo/card-a", "g1", "pnpm vitest run a.test.ts"))' "$OPSX_ROOT/bin/lib" "$OPSX_STATE_DIR")"
mkdir -p "$(dirname "$MARK")"; : > "$MARK"
row "白名單代跑題但上次答不進去" autopilot decision open 'needs: run\nby: coordinator\n建議: pnpm vitest run a.test.ts\n' block
rm -f "$MARK"

# --- 子 change 的代跑題也擋停 ---
fresh; dispatched autopilot; mkdir -p "$C/subs/sub-1"; gate "$C/subs/sub-1/gates.md" g2 decision open "$RUN_REC"
out="$(stop coord)"; assert_eq "$(decision "$out")" block "子 change 的代跑題要擋: $out"
reason "$out" | grep -qF 'demo/card-a g2' || fail "子 change 擋停訊息要列 demo/card-a g2: $out"

# --- 已歸檔、人按了停止的卡不擋 ---
fresh; dispatched autopilot
printf '{"demo/2026-12-01-card-z":{"mode":"autopilot","pane":"w1:p1","agent":"claude"}}' > "$OPSX_STATE_DIR/dispatch.json"
mkdir -p "$R/openspec/changes/archive/2026-12-01-card-z"
printf 'schema: opsx\n' > "$R/openspec/changes/archive/2026-12-01-card-z/.openspec.yaml"
gate "$R/openspec/changes/archive/2026-12-01-card-z/gates.md" g1 decision open "$RUN_REC"
out="$(stop coord)"; assert_eq "$(decision "$out")" allow "已歸檔的卡不擋: $out"
fresh; printf '{"demo/card-a":{"mode":"stopped","stopped_by":"human","stopped_mode":"autopilot","pane":"w1:p1"}}' > "$OPSX_STATE_DIR/dispatch.json"
gate "$C/gates.md" g1 decision open "$RUN_REC"
out="$(stop coord)"; assert_eq "$(decision "$out")" allow "人按了停止的卡不擋: $out"

# --- 只檢查協調者 session ---
fresh; dispatched autopilot; gate "$C/gates.md" g1 decision open "$RUN_REC"
out="$(stop coord)"; assert_eq "$(decision "$out")" block "協調者 session 要檢查: $out"
printf 'not toml [[[' > "$OPSX_STATE_DIR/sources.toml"
out="$(stop someone-else)"
assert_eq "$(decision "$out")" allow "非協調者 session 放行: $out"
assert_eq "$(rc)" 0 "非協調者 session 退出 0"
assert_eq "$(cat "$ERR")" "" "非協調者 session stderr 要空"
printf '[[source]]\npath = "%s"\n' "$R" > "$OPSX_STATE_DIR/sources.toml"

# --- 同一組 gate 連續擋三次後放行 ---
fresh; dispatched autopilot; gate "$C/gates.md" g1 decision open "$RUN_REC"
out="$(stop coord)"; assert_eq "$(decision "$out")" block "第 1 次擋"
out="$(stop coord)"; assert_eq "$(decision "$out")" block "第 2 次擋"
out="$(stop coord)"; assert_eq "$(decision "$out")" block "第 3 次擋"
out="$(stop coord)"; assert_eq "$(decision "$out")" allow "第 4 次放行: $out"
assert_file "$SAID"; assert_grep '連續 3 次' "$SAID"
assert_eq "$(sed -n 2p "$SAID" | cut -c1-4)" "$(date +%Y)" "停住紀錄第二行是時間"
out="$(stop coord)"; assert_eq "$(decision "$out")" block "放行後計數歸零，下一次照擋"

# --- gate 組合改變就重新計數 ---
fresh; dispatched autopilot; gate "$C/gates.md" g1 decision open "$RUN_REC"
out="$(stop coord)"; out="$(stop coord)"; out="$(stop coord)"
mkdir -p "$R/openspec/changes/card-b"; printf 'schema: opsx\n' > "$R/openspec/changes/card-b/.openspec.yaml"
gate "$R/openspec/changes/card-b/gates.md" g3 decision open "$RUN_REC"
printf '{"demo/card-a":{"mode":"autopilot","pane":"w1:p1","agent":"claude"},"demo/card-b":{"mode":"autopilot","pane":"w1:p2","agent":"claude"}}' > "$OPSX_STATE_DIR/dispatch.json"
out="$(stop coord)"; assert_eq "$(decision "$out")" block "組合變了要重新計數、照擋: $out"
reason "$out" | grep -qF 'demo/card-a g1' || fail "要同時列 demo/card-a g1: $out"
reason "$out" | grep -qF 'demo/card-b g3' || fail "要同時列 demo/card-b g3: $out"

# --- 沒有歸協調者的 gate 時放行、計數清掉 ---
fresh; dispatched autopilot; gate "$C/gates.md" g1 decision open "$RUN_REC"
out="$(stop coord)"; assert_file "$CHAIN"
gate "$C/gates.md" g1 decision answered "$RUN_REC"
out="$(stop coord)"; assert_eq "$(decision "$out")" allow "沒有歸協調者的 gate 要放行: $out"
assert_no_file "$CHAIN"; assert_eq "$(cat "$ERR")" "" "放行時 stderr 要空"

# --- 讀取錯誤時放行 ---
fresh; dispatched autopilot; gate "$C/gates.md" g1 decision open "$RUN_REC"
printf 'not json' > "$J"
out="$(stop coord)"; assert_eq "$(decision "$out")" allow "身分檔壞了要放行: $out"
assert_eq "$(rc)" 1 "身分檔壞了退出 1"
grep -qF 'coordinator.json' "$ERR" || fail "stderr 要提 coordinator.json: $(cat "$ERR")"

fresh; dispatched autopilot; gate "$C/gates.md" g1 decision open "$RUN_REC"
chmod 000 "$C/gates.md"
out="$(stop coord)"; chmod 644 "$C/gates.md"
assert_eq "$(decision "$out")" allow "gates.md 讀不了要放行: $out"
assert_eq "$(rc)" 1 "gates.md 讀不了退出 1"
grep -qF 'card-a' "$ERR" || fail "stderr 要提 card-a: $(cat "$ERR")"

fresh; dispatched autopilot; gate "$C/gates.md" g1 decision open "$RUN_REC"
chmod 000 "$C/.openspec.yaml"
out="$(stop coord)"; chmod 644 "$C/.openspec.yaml"
assert_eq "$(decision "$out")" allow ".openspec.yaml 讀不了要放行: $out"
grep -qF 'card-a' "$ERR" || fail "stderr 要提 card-a: $(cat "$ERR")"
grep -qF 'Traceback' "$ERR" && fail "stderr 不印 traceback: $(cat "$ERR")"

fresh; dispatched autopilot; gate "$C/gates.md" g1 decision open "$RUN_REC"
rm -f "$J"
out="$(stop coord)"; assert_eq "$(decision "$out")" allow "沒有身分檔要放行: $out"
assert_eq "$(rc)" 0 "沒開過協調者退出 0"
assert_eq "$(cat "$ERR")" "" "沒開過協調者 stderr 要空"
# opsx lead 開過協調者、身分檔卻不在：認不出誰是協調者，放行但說檢查沒跑（coordinator-no-idle-stop D1）
printf 'args 1\nsettings 2\n' > "$OPSX_STATE_DIR/coordinator-launch.cksum"
out="$(stop coord)"; rm -f "$OPSX_STATE_DIR/coordinator-launch.cksum"
assert_eq "$(decision "$out")" allow "開過協調者、沒有身分檔要放行: $out"
assert_eq "$(rc)" 1 "開過協調者、沒有身分檔退出 1（Claude Code 才顯示 stderr）"
grep -F 'coordinator.json' "$ERR" | grep -qF '檢查沒跑' || fail "stderr 要說身分檔不在、檢查沒跑: $(cat "$ERR")"

# --- 略過的 repo 要說出來，其餘照查（邏輯表 R02 選 2A）---
only_demo() { printf '[[source]]\npath = "%s"\n' "$R" > "$OPSX_STATE_DIR/sources.toml"; }
mkdir -p "$FX/one/twin/openspec/changes" "$FX/one/twin/.git" "$FX/two/twin/openspec/changes" "$FX/two/twin/.git"
printf '[[source]]\npath = "%s"\n[[source]]\npath = "%s"\n' "$FX/one/twin" "$FX/two/twin" >> "$OPSX_STATE_DIR/sources.toml"
fresh; dispatched autopilot
out="$(stop coord)"; assert_eq "$(decision "$out")" allow "同名 repo 放行: $out"
assert_eq "$(rc)" 1 "同名 repo 退出 1（Claude Code 才顯示 stderr）"
grep -qF 'twin' "$ERR" || fail "stderr 要提 twin: $(cat "$ERR")"
gate "$C/gates.md" g1 decision open "$RUN_REC"
out="$(stop coord)"; assert_eq "$(decision "$out")" block "其餘 repo 照查、照擋: $out"
reason "$out" | grep -qF 'demo/card-a g1' || fail "擋停訊息要列 demo/card-a g1: $out"
grep -qF 'twin' "$ERR" || fail "擋停時 stderr 也要提 twin: $(cat "$ERR")"
out="$(stop coord)"; out="$(stop coord)"; out="$(stop coord)"
assert_eq "$(decision "$out")" allow "擋滿三次放行: $out"
assert_eq "$(rc)" 1 "擋滿三次放行時有略過的 repo 也退出 1"

only_demo; fresh; dispatched autopilot
mkdir -p "$FX/locked/openspec/changes" "$FX/locked/.git"
printf '[[source]]\npath = "%s"\n' "$FX/locked" >> "$OPSX_STATE_DIR/sources.toml"
chmod 000 "$FX/locked"
out="$(stop coord)"; chmod 755 "$FX/locked"
assert_eq "$(decision "$out")" allow "讀不了的 repo 放行: $out"
assert_eq "$(rc)" 1 "讀不了的 repo 退出 1"
grep -qF 'locked' "$ERR" || fail "stderr 要提 locked: $(cat "$ERR")"

only_demo; fresh; dispatched autopilot
mkdir -p "$FX/plain/openspec/changes"
printf '[[source]]\npath = "%s"\n' "$FX/plain" >> "$OPSX_STATE_DIR/sources.toml"
out="$(stop coord)"; assert_eq "$(rc)" 0 "沒有 .git 的資料夾不算 repo，退出 0: $(cat "$ERR")"
assert_eq "$(cat "$ERR")" "" "沒有 .git 的資料夾不印"
only_demo

# --- hooks.json 掛在 Stop ---
jq -e '.hooks.Stop[].hooks[] | select(.command | contains("opsx-coordinator-stop.sh"))' "$H/hooks.json" >/dev/null || fail "hooks.json 的 Stop 要掛 opsx-coordinator-stop.sh"
echo ok
