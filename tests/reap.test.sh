#!/usr/bin/env bash
# opsx reap 與 stop 對已歸檔卡：驗收 specs/opsx-reap/spec.md 全部 Scenario（pane-reaper）
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
use_fakes herdr
export OPSX_FAKE_LOG="$FX/fake.log"; : > "$OPSX_FAKE_LOG"

R="$(mk_repo a)"

# --- stop 對卡目錄已不在（已歸檔）的卡：照樣關 pane、標 stopped、rc 0、不印「卡的目錄不存在」 ---
printf '{"a/gone":{"pane":"w1:p3","mode":"autopilot","drive_pid":null,"worktree":"%s/.claude/worktrees/gone"}}' "$R" > "$OPSX_STATE_DIR/dispatch.json"
out="$(opsx stop gone --repo "$R" 2>&1)"; rc=$?
assert_eq "$rc" 0 "stop 已歸檔的卡: $out"
case "$out" in *"卡的目錄不存在"*) fail "不該印卡的目錄不存在: $out" ;; esac
assert_grep "pane close w1:p3" "$OPSX_FAKE_LOG"
python3 -I -c 'import json,sys;d=json.load(open(sys.argv[1]))["a/gone"];assert d["mode"]=="stopped" and d["stopped_at"],d' "$OPSX_STATE_DIR/dispatch.json" || fail "dispatch.json 要標 stopped"
assert_grep "gone" "$OPSX_STATE_DIR/reap.log"
python3 -I -c 'import json,sys;assert json.load(open(sys.argv[1]))["a/gone"]["pane_closed_at"]' "$OPSX_STATE_DIR/dispatch.json" || fail "pane 關成功要記 pane_closed_at（之後 pane id 被重用時，collect 靠它不認領新的 pane）"
# pane 沒關成：不記 pane_closed_at，這個 pane 之後仍可能是孤兒
printf '{"a/stuck":{"pane":"w1:p4","mode":"autopilot","drive_pid":null}}' > "$OPSX_STATE_DIR/dispatch.json"
OPSX_TEST_PANE_CLOSE_FAIL=pane_busy opsx stop stuck --repo "$R" >/dev/null 2>&1 || fail "stop pane 關不掉也要 rc 0"
python3 -I -c 'import json,sys;d=json.load(open(sys.argv[1]))["a/stuck"];assert d["mode"]=="stopped" and "pane_closed_at" not in d,d' "$OPSX_STATE_DIR/dispatch.json" || fail "pane 關不掉不能記 pane_closed_at"

# ---------- opsx reap：用真的 collect（假 herdr 回 agent list），斷言 herdr 被叫了什麼 ----------
ROOT="$FX/code"; mkdir -p "$ROOT/o/.git" "$ROOT/o/openspec/changes/archive"
O="$(cd "$ROOT/o" && pwd -P)"
mkcard() { # <slug> [額外 inbox 前言行]：活著的卡
  local d="$ROOT/o/openspec/changes/$1"; mkdir -p "$d"
  printf 'schema: opsx\ncreated: 2026-11-05\nkind: dev\n' > "$d/.openspec.yaml"
  printf -- '---\nsource: me\nfound: 2026-11-04\n---\n\n## 一句話\n\n%s\n' "$1" > "$d/inbox.md"
  printf '## 1\n\n- [ ] 1.1 a\n' > "$d/tasks.md"
}
archive() { # <slug>
  local d="$ROOT/o/openspec/changes/archive/2026-11-01-$1"; mkdir -p "$d"
  printf 'schema: opsx\nkind: dev\n' > "$d/.openspec.yaml"; printf '## 一句話\n\n%s\n' "$1" > "$d/inbox.md"
}
agent() { # <pane> <status> <cwd>
  printf '{"agent":"claude","pane_id":"%s","agent_status":"%s","cwd":"%s","foreground_cwd":"%s","terminal_title_stripped":"t-%s"}' "$1" "$2" "$3" "$3" "$1"
}
archive ar; archive ar2; archive p; mkcard st; mkcard q
printf '{"o/ar":{"pane":"w1:p1","mode":"autopilot"},"o/ar2":{"pane":"w1:p8","mode":"autopilot"},"o/st":{"pane":"w1:p3","mode":"stopped"},"o/re":{"pane":"w1:p5","mode":"stopped"},"o/p":{"pane":"w1:pA","mode":"autopilot"},"o/q":{"pane":"w1:pA","mode":"autopilot","via":"p"}}' > "$OPSX_STATE_DIR/dispatch.json"
{ printf '{"id":"cli:agent:list","result":{"agents":['
  agent w1:p1 idle "$O/.claude/worktrees/ar"; printf ','
  agent w1:p8 working "$O/.claude/worktrees/ar2"; printf ','
  agent w1:p3 idle "$O/.claude/worktrees/st"; printf ','
  agent w1:p5 idle /Users/me/notes; printf ','
  agent w1:p7 idle /Users/me/code/rag-demo; printf ','
  agent w1:pA idle "$O/.claude/worktrees/p"
  printf '],"type":"agent_list"}}'; } > "$FX/agents.json"
export HERDR_ENV=1 OPSX_TEST_HERDR_AGENTS="$FX/agents.json"
closed() { grep -c "^pane close $1\$" "$OPSX_FAKE_LOG" || true; }

# 乾跑：只記 DRY，不關、不寫 dispatch.json
: > "$OPSX_FAKE_LOG"; cp "$OPSX_STATE_DIR/dispatch.json" "$FX/dispatch.before"
out="$(opsx reap --root "$ROOT" --dry 2>&1)"; assert_eq "$?" 0 "reap --dry: $out"
case "$out" in *DRY*"w1:p1"*) ;; *) fail "dry 要印 DRY 與 pane：$out" ;; esac
assert_eq "$(grep -c '^pane close' "$OPSX_FAKE_LOG" || true)" 0 "dry 不能關任何 pane"
cmp -s "$OPSX_STATE_DIR/dispatch.json" "$FX/dispatch.before" || fail "dry 不能動 dispatch.json"

# 指定的 pane 不是孤兒：rc 2、訊息含 pane id、不關
: > "$OPSX_FAKE_LOG"
out="$(opsx reap --root "$ROOT" --pane w1:p7 2>&1)"; rc=$?
assert_eq "$rc" 2 "非孤兒要 rc 2: $out"
case "$out" in *w1:p7*) ;; *) fail "訊息要含 pane id：$out" ;; esac
assert_eq "$(grep -c '^pane close' "$OPSX_FAKE_LOG" || true)" 0

# 真的跑：idle 的孤兒關；working 的不關；使用者自己的 pane、pane id 被重用的不關；共用 pane 上還有活卡（q）不關
: > "$OPSX_FAKE_LOG"
out="$(opsx reap --root "$ROOT" 2>&1)"; assert_eq "$?" 0 "reap: $out"
assert_eq "$(closed w1:p1)" 1 "已歸檔 idle 要關"
assert_eq "$(closed w1:p3)" 1 "stopped idle 要關"
assert_eq "$(closed w1:p8)" 0 "working 不關"
assert_eq "$(closed w1:p7)" 0 "不在 opsx worktree 的不關"
assert_eq "$(closed w1:p5)" 0 "pane id 被重用、cwd 不在 opsx worktree 的不關"
assert_eq "$(closed w1:pA)" 0 "共用 pane 上還有活卡 q，不關"
# 留紀錄：dispatch.json 補 reaped_at 條目保留；卡目錄在（st）寫 decisions.tsv；卡目錄不在（已歸檔）寫 reap.log，working 的也記為什麼沒關
python3 -I -c 'import json,sys;d=json.load(open(sys.argv[1]));assert d["o/ar"]["reaped_at"] and d["o/st"]["reaped_at"] and "reaped_at" not in d["o/ar2"] and "reaped_at" not in d["o/p"],d' "$OPSX_STATE_DIR/dispatch.json" || fail "reaped_at 只補在關掉的"
assert_grep "w1:p3" "$ROOT/o/openspec/changes/st/decisions.tsv"
assert_grep "w1:p1" "$OPSX_STATE_DIR/reap.log"
assert_grep "w1:p8.*working" "$OPSX_STATE_DIR/reap.log"

# reap.log 是 symlink（symlink-safe-writes）：拒絕、非 0、目標不變
rm -f "$OPSX_STATE_DIR/reap.log"; printf 'keep me\n' > "$FX/victim"; ln -s "$FX/victim" "$OPSX_STATE_DIR/reap.log"
out="$(opsx reap --root "$ROOT" 2>&1)"; rc=$?
[ $rc -ne 0 ] || fail "reap.log 是 symlink 要非 0：$out"
case "$out" in *reap.log*) ;; *) fail "訊息要含 reap.log：$out" ;; esac
assert_eq "$(cat "$FX/victim")" "keep me" "reap.log 不能附加到 symlink 的目標"
rm -f "$OPSX_STATE_DIR/reap.log"

# 共用 pane：q 也歸檔、p 的 pane 還 idle → 關
rm -rf "$ROOT/o/openspec/changes/q"; archive q
: > "$OPSX_FAKE_LOG"
out="$(opsx reap --root "$ROOT" 2>&1)"; assert_eq "$?" 0 "reap 共用 pane: $out"
assert_eq "$(closed w1:pA)" 1 "兩張都結束了，共用 pane 要關"

# pane 已經不在：herdr pane close 失敗視為已完成，rc 0
archive ar3; printf '{"o/ar3":{"pane":"w1:p9","mode":"autopilot"}}' > "$OPSX_STATE_DIR/dispatch.json"
{ printf '{"id":"cli:agent:list","result":{"agents":['; agent w1:p9 idle "$O/.claude/worktrees/ar3"; printf '],"type":"agent_list"}}'; } > "$FX/agents.json"
out="$(OPSX_TEST_PANE_CLOSE_FAIL=pane_not_found opsx reap --root "$ROOT" 2>&1)"; assert_eq "$?" 0 "pane 已不在: $out"
python3 -I -c 'import json,sys;assert json.load(open(sys.argv[1]))["o/ar3"]["reaped_at"]' "$OPSX_STATE_DIR/dispatch.json" || fail "pane 已不在也算 reaped"

# session 條目 o/@g：成員 m5 的 pane 是舊值，靠 via 查到 session 的 pane w1:pG 保護；m5 歸檔後關 pane，記在 session 條目上
mkcard m5
printf '{"o/@g":{"pane":"w1:pG","mode":"autopilot","worktree":"%s/.claude/worktrees/g"},"o/m5":{"pane":"w1:pOld","mode":"autopilot","worktree":"%s/.claude/worktrees/g","feature":"g","via":"@g","herdr_name":"g"}}' "$O" "$O" > "$OPSX_STATE_DIR/dispatch.json"
{ printf '{"id":"cli:agent:list","result":{"agents":['; agent w1:pG idle "$O/.claude/worktrees/g"; printf '],"type":"agent_list"}}'; } > "$FX/agents.json"
: > "$OPSX_FAKE_LOG"
out="$(opsx reap --root "$ROOT" 2>&1)"; assert_eq "$?" 0 "reap session 有活成員: $out"
assert_eq "$(closed w1:pG)" 0 "session pane 上還有活成員 m5，不關"
rm -rf "$ROOT/o/openspec/changes/m5"; archive m5
: > "$OPSX_FAKE_LOG"
out="$(opsx reap --root "$ROOT" 2>&1)"; assert_eq "$?" 0 "reap session 收完: $out"
assert_eq "$(closed w1:pG)" 1 "成員都收完，session pane 要關"
python3 -I -c 'import json,sys;d=json.load(open(sys.argv[1]));assert d["o/@g"]["reaped_at"] and "reaped_at" not in d["o/m5"],d' "$OPSX_STATE_DIR/dispatch.json" || fail "reaped_at 記在 session 條目"
assert_grep "o/@g w1:pG.*session-done" "$OPSX_STATE_DIR/reap.log"

# 被 reap 收掉的條目（只有 reaped_at，mode 還是 autopilot）不算活的：看板資料不把它當卡的 dispatch，協調者才不會往舊 pane 重開。
# 舊 pane id w1:pR 已被 herdr 發給別的 agent，照舊認領就會拿別人的狀態判這張卡
mkcard rv; mkcard lv
printf '{"o/rv":{"pane":"w1:pR","mode":"autopilot","drive_pid":null,"worktree":"%s/.claude/worktrees/rv","reaped_at":"2026-12-18T09:00:00+08:00"},"o/lv":{"pane":"w1:pL","mode":"autopilot","drive_pid":null,"worktree":"%s/.claude/worktrees/lv"}}' "$O" "$O" > "$OPSX_STATE_DIR/dispatch.json"
{ printf '{"id":"cli:agent:list","result":{"agents":['; agent w1:pR idle /Users/me/notes; printf ','; agent w1:pL working "$O/.claude/worktrees/lv"; printf '],"type":"agent_list"}}'; } > "$FX/agents.json"
J="$(opsx collect --root "$ROOT")"; assert_eq "$?" 0 "collect rc: $J"
assert_eq "$(printf '%s' "$J" | jq -c '.cards[] | select(.slug == "rv") | .dispatch')" null "只有 reaped_at 的條目不是 rv 的 dispatch"
assert_eq "$(printf '%s' "$J" | jq -r '.cards[] | select(.slug == "lv") | .dispatch.pane')" w1:pL "還活著的條目照舊是 lv 的 dispatch"
# live_entry 本身：gate 代跑（gateowed.owed）也靠它判卡有沒有活的 pane
python3 -I -c '
import sys; sys.path.insert(0, sys.argv[1]); import gateowed
e = {"pane": "w1:pR", "mode": "autopilot", "reaped_at": "2026-12-18T09:00:00+08:00"}
assert gateowed.live_entry({"o/rv": e}, "o/rv") is None, "reaped"
assert gateowed.live_entry({"o/lv": {"pane": "w1:pL", "mode": "autopilot"}}, "o/lv") is not None, "live"
assert gateowed.live_entry({}, "o/x") is None, "none"
' "$OPSX_ROOT/bin/lib" || fail "gateowed.live_entry 要把只有 reaped_at 的條目當不活"
rm -rf "$ROOT/o/openspec/changes/rv" "$ROOT/o/openspec/changes/lv"

# collect 之後條目換了 pane（重派）或被刪：不關、不寫 reaped_at、reap.log 記「條目已換 pane」。
# collect 與 close 之間的時間差用假的 opsx 入口模擬：collect 固定判 r/old 的 w1:p9 是孤兒
mkdir -p "$FX/r"
cat > "$FX/fake-opsx" <<EOF
printf '{"orphans":[{"pane":"w1:p9","cwd":"/x","agent_status":"idle","repo":"r","slug":"old","reason":"archived"}],"cards":[],"errors":[],"repo_paths":{"r":"$FX/r"}}'
EOF
reap_direct() { python3 -I "$OPSX_ROOT/bin/lib/reap.py" "$OPSX_STATE_DIR" "$FX/fake-opsx" "$@"; }
printf '{"r/old":{"pane":"w1:p10","mode":"autopilot"}}' > "$OPSX_STATE_DIR/dispatch.json"
: > "$OPSX_FAKE_LOG"; rm -f "$OPSX_STATE_DIR/reap.log"
out="$(reap_direct 2>&1)"; assert_eq "$?" 0 "條目已換 pane: $out"
assert_eq "$(grep -c '^pane close' "$OPSX_FAKE_LOG" || true)" 0 "條目已換 pane 不能關：$(cat "$OPSX_FAKE_LOG")"
python3 -I -c 'import json,sys;assert "reaped_at" not in json.load(open(sys.argv[1]))["r/old"]' "$OPSX_STATE_DIR/dispatch.json" || fail "條目已換 pane 不寫 reaped_at"
assert_grep "r/old.*條目已換 pane" "$OPSX_STATE_DIR/reap.log"
printf '{}' > "$OPSX_STATE_DIR/dispatch.json"
: > "$OPSX_FAKE_LOG"; rm -f "$OPSX_STATE_DIR/reap.log"
out="$(reap_direct 2>&1)"; assert_eq "$?" 0 "條目已刪: $out"
assert_eq "$(grep -c '^pane close' "$OPSX_FAKE_LOG" || true)" 0 "條目已刪不能關：$(cat "$OPSX_FAKE_LOG")"
assert_eq "$(cat "$OPSX_STATE_DIR/dispatch.json")" "{}" "條目已刪不補條目"
assert_grep "r/old.*條目已換 pane" "$OPSX_STATE_DIR/reap.log"
# 同一個 pane：照關，argv 跟遷移前相同
printf '{"r/old":{"pane":"w1:p9","mode":"autopilot"}}' > "$OPSX_STATE_DIR/dispatch.json"
: > "$OPSX_FAKE_LOG"
out="$(reap_direct 2>&1)"; assert_eq "$?" 0 "條目還是同一個 pane: $out"
assert_eq "$(grep '^pane close' "$OPSX_FAKE_LOG")" "pane close w1:p9"
python3 -I -c 'import json,sys;assert json.load(open(sys.argv[1]))["r/old"]["reaped_at"]' "$OPSX_STATE_DIR/dispatch.json" || fail "同一個 pane 關了要寫 reaped_at"

# collect 之後條目被 stop 或另一次 reap 關過（pane id 沒變）：herdr 可能已把這個 id 發給新 pane，不關、不改 reaped_at、reap.log 記一行
printf '{"r/old":{"pane":"w1:p9","mode":"stopped","pane_closed_at":"2026-11-17T10:00:00+08:00"}}' > "$OPSX_STATE_DIR/dispatch.json"
: > "$OPSX_FAKE_LOG"; rm -f "$OPSX_STATE_DIR/reap.log"
out="$(reap_direct 2>&1)"; assert_eq "$?" 0 "條目有 pane_closed_at: $out"
assert_eq "$(grep -c '^pane close' "$OPSX_FAKE_LOG" || true)" 0 "條目有 pane_closed_at 不能關：$(cat "$OPSX_FAKE_LOG")"
python3 -I -c 'import json,sys;assert "reaped_at" not in json.load(open(sys.argv[1]))["r/old"]' "$OPSX_STATE_DIR/dispatch.json" || fail "條目有 pane_closed_at 不寫 reaped_at"
assert_grep "r/old.*已關過" "$OPSX_STATE_DIR/reap.log"
printf '{"r/old":{"pane":"w1:p9","mode":"autopilot","reaped_at":"2026-11-17T10:00:00+08:00"}}' > "$OPSX_STATE_DIR/dispatch.json"
: > "$OPSX_FAKE_LOG"; rm -f "$OPSX_STATE_DIR/reap.log"
out="$(reap_direct 2>&1)"; assert_eq "$?" 0 "條目有 reaped_at: $out"
assert_eq "$(grep -c '^pane close' "$OPSX_FAKE_LOG" || true)" 0 "條目有 reaped_at 不能關：$(cat "$OPSX_FAKE_LOG")"
python3 -I -c 'import json,sys;assert json.load(open(sys.argv[1]))["r/old"]["reaped_at"]=="2026-11-17T10:00:00+08:00"' "$OPSX_STATE_DIR/dispatch.json" || fail "條目有 reaped_at 時原值不變"
assert_grep "r/old.*已關過" "$OPSX_STATE_DIR/reap.log"
printf '{"r/old":{"pane":"w1:p9","mode":"stopped","pane_closed_at":"2026-11-17T10:00:00+08:00","reaped_at":"2026-11-17T10:00:00+08:00"}}' > "$OPSX_STATE_DIR/dispatch.json"
: > "$OPSX_FAKE_LOG"; rm -f "$OPSX_STATE_DIR/reap.log"
out="$(reap_direct 2>&1)"; assert_eq "$?" 0 "兩個欄位都在: $out"
assert_eq "$(grep -c '^pane close' "$OPSX_FAKE_LOG" || true)" 0 "兩個欄位都在不能關：$(cat "$OPSX_FAKE_LOG")"
python3 -I -c 'import json,sys;assert json.load(open(sys.argv[1]))["r/old"]["reaped_at"]=="2026-11-17T10:00:00+08:00"' "$OPSX_STATE_DIR/dispatch.json" || fail "兩個欄位都在時 reaped_at 原值不變"
assert_eq "$(grep -c 'r/old.*已關過' "$OPSX_STATE_DIR/reap.log")" 1 "兩個欄位都在只記一行"
# stop 沒關成：mode stopped 但沒有 pane_closed_at，pane 可能還開著，照關
printf '{"r/old":{"pane":"w1:p9","mode":"stopped"}}' > "$OPSX_STATE_DIR/dispatch.json"
: > "$OPSX_FAKE_LOG"
out="$(reap_direct 2>&1)"; assert_eq "$?" 0 "stop 沒關成: $out"
assert_eq "$(grep '^pane close' "$OPSX_FAKE_LOG")" "pane close w1:p9" "stop 沒關成的條目照關"
python3 -I -c 'import json,sys;assert json.load(open(sys.argv[1]))["r/old"]["reaped_at"]' "$OPSX_STATE_DIR/dispatch.json" || fail "stop 沒關成、關了要寫 reaped_at"

# 孤兒依 agent 狀態關不關（Scenario Outline）：collect 判 r/row 的 w1:p7 是孤兒，原因、dispatch.json 的 mode、agent 狀態照列給
cat > "$FX/fake-opsx-row" <<EOF
cat "$FX/row-collect.json"
EOF
# row <原因> <mode> <狀態> <關的次數> [reap.log 那列要依序含的字]
row() {
  printf '{"orphans":[{"pane":"w1:p7","cwd":"/x","agent_status":"%s","repo":"r","slug":"row","reason":"%s"}],"cards":[],"errors":[],"repo_paths":{"r":"%s/r"}}' "$3" "$1" "$FX" > "$FX/row-collect.json"
  printf '{"r/row":{"pane":"w1:p7","mode":"%s"}}' "$2" > "$OPSX_STATE_DIR/dispatch.json"
  : > "$OPSX_FAKE_LOG"; rm -f "$OPSX_STATE_DIR/reap.log"
  out="$(python3 -I "$OPSX_ROOT/bin/lib/reap.py" "$OPSX_STATE_DIR" "$FX/fake-opsx-row" 2>&1)"; assert_eq "$?" 0 "reap $1 $2 $3: $out"
  assert_eq "$(closed w1:p7)" "$4" "$1 $2 $3 關 $4 次：$(cat "$OPSX_FAKE_LOG")"
  if [ "$4" = 1 ]; then
    python3 -I -c 'import json,sys;assert json.load(open(sys.argv[1]))["r/row"]["reaped_at"]' "$OPSX_STATE_DIR/dispatch.json" || fail "$1 $2 $3 關了要記 reaped_at"
  else
    python3 -I -c 'import json,sys;assert "reaped_at" not in json.load(open(sys.argv[1]))["r/row"]' "$OPSX_STATE_DIR/dispatch.json" || fail "$1 $2 $3 沒關不記 reaped_at"
    assert_grep "r/row w1:p7.*$5" "$OPSX_STATE_DIR/reap.log"
  fi
}
# 一般場景
row archived autopilot done 1
row archived autopilot idle 1
row archived autopilot working 0 working
row archived autopilot blocked 0 blocked
row released autopilot done 1
row session-done autopilot done 1
row archived interactive idle 0 '由人關.*interactive'
# 邊界場景
row card-missing autopilot done 1
row split autopilot done 1
row session-done autopilot idle 1
row archived interactive done 0 '由人關.*interactive'
row card-missing interactive idle 0 '由人關.*interactive'
row split interactive idle 0 '由人關.*interactive'
row waiting-approval interactive idle 0 '由人關.*interactive'
row session-done interactive done 0 '由人關.*interactive'
row session-done interactive idle 0 '由人關.*interactive'
row stopped autopilot done 0 done
row stopped interactive idle 1
row released interactive done 1
row released interactive idle 1
row session-done autopilot working 0 working
# 等使用者審：pane 沒有事要做，停了就關；還在工作的留著
row waiting-approval autopilot idle 1
row waiting-approval autopilot done 1
row waiting-approval autopilot working 0 working

# 條目在 collect 之後被刪、agent done：照常結束、不關，跟 idle 的同一種時間差
printf '{"orphans":[{"pane":"w1:p7","cwd":"/x","agent_status":"done","repo":"r","slug":"row","reason":"archived"}],"cards":[],"errors":[],"repo_paths":{"r":"%s/r"}}' "$FX" > "$FX/row-collect.json"
printf '{}' > "$OPSX_STATE_DIR/dispatch.json"
: > "$OPSX_FAKE_LOG"; rm -f "$OPSX_STATE_DIR/reap.log"
out="$(python3 -I "$OPSX_ROOT/bin/lib/reap.py" "$OPSX_STATE_DIR" "$FX/fake-opsx-row" 2>&1)"; assert_eq "$?" 0 "done 條目已刪: $out"
assert_eq "$(closed w1:p7)" 0 "done 條目已刪不能關：$(cat "$OPSX_FAKE_LOG")"
assert_grep "r/row.*條目已換 pane" "$OPSX_STATE_DIR/reap.log"

echo "ok reap"
