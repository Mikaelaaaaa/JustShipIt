#!/usr/bin/env bash
# bin/lib/safefile.py：不跟 symlink 的開檔，與隨機暫存檔加換名。specs/symlink-safe-writes/spec.md。
source "$(dirname "$0")/lib.sh"
PY="$(cat "$OPSX_STATE_DIR/python")"
LIB="$OPSX_ROOT/bin/lib"
D="$FX/sf"; mkdir -p "$D"

mode() { "$PY" -I -c 'import os, sys; print(oct(os.stat(sys.argv[1]).st_mode & 0o777))' "$1"; }
hash_of() { shasum "$1" | cut -d' ' -f1; }
new_victim() { printf 'keep me\n' > "$D/victim"; }

# --- CLI append：建檔、再附加 ---
printf 'one\n' | "$PY" -I "$LIB/safefile.py" append "$D/log" || fail "append rc"
printf 'two\n' | "$PY" -I "$LIB/safefile.py" append "$D/log" || fail "append again rc"
assert_eq "$(cat "$D/log")" "$(printf 'one\ntwo')" "append 要接在後面"

# --- CLI append：路徑是 symlink → 退出碼 2、訊息含路徑、目標不變 ---
new_victim; before="$(hash_of "$D/victim")"
ln -s "$D/victim" "$D/linklog"
printf 'x\n' | "$PY" -I "$LIB/safefile.py" append "$D/linklog" 2> "$D/err"; rc=$?
assert_eq "$rc" 2 "append symlink 要退出 2"
assert_grep "$D/linklog" "$D/err"
assert_eq "$(hash_of "$D/victim")" "$before" "append 不能寫到 symlink 的目標"

# --- CLI append：dangling symlink 也拒絕，目標不會被建出來 ---
ln -s "$D/never-created" "$D/dangling"
printf 'x\n' | "$PY" -I "$LIB/safefile.py" append "$D/dangling" 2>/dev/null; rc=$?
assert_eq "$rc" 2 "dangling symlink 要退出 2"
assert_no_file "$D/never-created"

# --- CLI replace：內容換成 stdin ---
printf 'old\n' > "$D/doc"
printf 'new\n' | "$PY" -I "$LIB/safefile.py" replace "$D/doc" || fail "replace rc"
assert_eq "$(cat "$D/doc")" "new"

# --- Scenario「換名後保留權限」：原檔 0644 → 換名後仍 0644（mkstemp 預設 0600） ---
printf 'old\n' > "$D/gates"; chmod 644 "$D/gates"
printf 'new\n' | "$PY" -I "$LIB/safefile.py" replace "$D/gates" || fail "replace rc"
assert_eq "$(mode "$D/gates")" "0o644" "要保留原檔權限"
printf 'old\n' > "$D/private"; chmod 600 "$D/private"
printf 'new\n' | "$PY" -I "$LIB/safefile.py" replace "$D/private" || fail "replace rc"
assert_eq "$(mode "$D/private")" "0o600" "0600 的原檔要保持 0600"

# --- Scenario「新檔的權限」：umask 022、目標不存在 → 0644 ---
( umask 022; printf 'x\n' | "$PY" -I "$LIB/safefile.py" replace "$D/fresh" ) || fail "replace new rc"
assert_eq "$(mode "$D/fresh")" "0o644" "新檔要是 0666 & ~umask"

# --- Scenario「暫存檔名被占」：舊的固定暫存檔名上的 symlink 不被寫 ---
new_victim; before="$(hash_of "$D/victim")"
printf 'old\n' > "$D/memo.json"
ln -s "$D/victim" "$D/memo.json.tmp"
printf 'fresh\n' | "$PY" -I "$LIB/safefile.py" replace "$D/memo.json" || fail "replace rc"
assert_eq "$(cat "$D/memo.json")" "fresh"
assert_eq "$(hash_of "$D/victim")" "$before" "暫存檔名上的 symlink 不能被寫"
rm -f "$D/memo.json.tmp"

# --- replace 不留暫存檔 ---
leftover="$(ls -A "$D" | grep -c '\.tmp$' || true)"
assert_eq "$leftover" 0 "不留暫存檔"

# --- Scenario「鎖檔是 symlink」（API）：open_lock 拒絕，目標不被截斷 ---
new_victim; before="$(hash_of "$D/victim")"
ln -s "$D/victim" "$D/x.lock"
out="$("$PY" -I -c '
import sys
sys.path.insert(0, sys.argv[1]); import safefile
try:
    safefile.open_lock(sys.argv[2])
except safefile.SymlinkRefused as e:
    print("refused", e)
' "$LIB" "$D/x.lock")"
assert_eq "${out%% *}" refused "open_lock 要丟 SymlinkRefused"
case "$out" in *"$D/x.lock"*) ;; *) fail "訊息要含路徑：$out";; esac
assert_eq "$(hash_of "$D/victim")" "$before" "open_lock 不能截斷 symlink 的目標"

# --- open_lock：一般路徑會建檔，且不截斷已有內容 ---
printf 'content\n' > "$D/real.lock"
"$PY" -I -c '
import sys
sys.path.insert(0, sys.argv[1]); import safefile
safefile.open_lock(sys.argv[2]).close()
' "$LIB" "$D/real.lock" || fail "open_lock 一般檔 rc"
assert_eq "$(cat "$D/real.lock")" "content" "open_lock 不能截斷"

# --- Scenario「鎖檔是 symlink」：jsonfile.update 拒絕，dispatch.json 不被寫、目標不被截斷 ---
new_victim; before="$(hash_of "$D/victim")"
ln -s "$D/victim" "$D/dispatch.json.lock"
out="$("$PY" -I -c '
import sys
sys.path.insert(0, sys.argv[1]); import jsonfile, safefile
def mutate(d): d["k"] = 1
try:
    jsonfile.update(sys.argv[2], mutate)
except safefile.SymlinkRefused as e:
    print("refused", e)
' "$LIB" "$D/dispatch.json")"
assert_eq "${out%% *}" refused "jsonfile.update 要丟 SymlinkRefused"
case "$out" in *dispatch.json.lock*) ;; *) fail "訊息要含 dispatch.json.lock：$out";; esac
assert_eq "$(hash_of "$D/victim")" "$before" "jsonfile.update 不能截斷 symlink 的目標"
assert_no_file "$D/dispatch.json"

# --- CardLock：另一個 process 持鎖時，要鎖的人等到放鎖才進去 ---
mkdir -p "$D/card"; : > "$D/lock-order"
"$PY" -I -c '
import sys, time
sys.path.insert(0, sys.argv[1]); import safefile
with safefile.CardLock(sys.argv[2]):
    open(sys.argv[3], "w").close()
    time.sleep(1)
    open(sys.argv[4], "a").write("release\n")
' "$LIB" "$D/card" "$D/lock-ready" "$D/lock-order" &
for _ in $(seq 100); do [ -e "$D/lock-ready" ] && break; sleep 0.05; done
[ -e "$D/lock-ready" ] || fail "持鎖的 process 沒有拿到鎖"
"$PY" -I -c '
import sys
sys.path.insert(0, sys.argv[1]); import safefile
with safefile.CardLock(sys.argv[2]):
    open(sys.argv[3], "a").write("waiter\n")
' "$LIB" "$D/card" "$D/lock-order" || fail "CardLock 等鎖失敗"
wait
assert_eq "$(cat "$D/lock-order")" "$(printf 'release\nwaiter')" "持鎖者放鎖後，等鎖的才能進去"

# --- CardLock：卡目錄不存在 → 大聲失敗、報出路徑、不建東西 ---
"$PY" -I -c '
import sys
sys.path.insert(0, sys.argv[1]); import safefile
with safefile.CardLock(sys.argv[2]):
    pass
' "$LIB" "$D/no-such-card" 2> "$D/err"; rc=$?
[ "$rc" -ne 0 ] || fail "卡目錄不存在要失敗"
assert_grep "$D/no-such-card" "$D/err"
assert_no_file "$D/no-such-card"

# --- Requirement「drive 與 coordinate 的 log 附加寫入不經 shell 重導向」：檢查與開檔之間不能有空窗 ---
if grep -qE '>> *"\$(out|drivelog)"' "$OPSX_ROOT/bin/lib/coordinate.sh" "$OPSX_ROOT/bin/lib/dispatch.sh" "$OPSX_ROOT/hooks/opsx-herdr-queue.sh"; then
  fail "coordinate.out 與 drive log 的附加要走 opsx_append（safefile.py），不能用 shell 的 >>"
fi
# --- Requirement「gate-timestamp 改寫 gates.md 走 safefile」：不用 mktemp 加 mv ---
if grep -q 'mv "\$tmp"' "$OPSX_ROOT/hooks/gate-timestamp.sh"; then fail "gate-timestamp 改寫 gates.md 要走 opsx_replace，不能 mktemp 加 mv"; fi

# --- exec-append：指令的 stdout 與 stderr 附加到 log；log 是 symlink 時指令不跑、退出 2、目標不變 ---
printf 'keep\n' > "$D/run.log"
"$PY" -I "$LIB/safefile.py" exec-append "$D/run.log" sh -c 'echo out; echo err >&2' || fail "exec-append rc"
assert_eq "$(cat "$D/run.log")" "$(printf 'keep\nout\nerr')" "exec-append 要把 stdout 與 stderr 附加在後面"
new_victim; before="$(hash_of "$D/victim")"; ln -sf "$D/victim" "$D/linkrun"
"$PY" -I "$LIB/safefile.py" exec-append "$D/linkrun" sh -c 'echo evil' 2> "$D/err"; rc=$?
assert_eq "$rc" 2 "exec-append symlink 要退出 2"
assert_grep "$D/linkrun" "$D/err"
assert_eq "$(hash_of "$D/victim")" "$before" "exec-append 不能寫到 symlink 的目標"

# --- gates.md 的寫入者共用 gates.md.lock（revive-relaunch-in-flight specs/gates-md-write-lock）---
# gate_write <寫入者> <時限秒>：用那個寫入者對 $G 開 g2（supersede 是把舊 scenario 題標成被取代）；拿不到鎖印 busy
G="$D/lockcard/gates.md"; mkdir -p "$D/lockcard"
gate_write() {
  "$PY" -I -c '
import datetime, sys, types
sys.path.insert(0, sys.argv[1]); import attempts, coordinate, late, safefile
who, path = sys.argv[2], sys.argv[3]
safefile.GATES_LOCK_SECONDS = float(sys.argv[4])
try:
    if who == "drive-down":
        coordinate.append_gate(path, "## g2\ntype: decision\nstatus: open\n問題: drive 起不來\n")
    elif who == "babysit-stuck":
        attempts.open_gate(path, "abcdef0", "CI 紅", "https://x/mr/1")
    elif who == "late":
        late.open_gate(path, "late-abc1234", [("abc1234def", "後來推的")], "feat/x", "0123456789")
    else:
        r = types.SimpleNamespace(dry=False, now=datetime.datetime.now().astimezone(), log=lambda s: None)
        print("ok" if coordinate.Round.supersede_scenario_gates(r, path, "scenario-drop-new") else "busy")
except safefile.GatesLockBusy as e:
    print("busy", e)
' "$LIB" "$1" "$G" "$2"
}
g1() { printf '## g1\ntype: decision\nstatus: open\n問題: 用哪個\n'; }
# 另一個寫入者拿著鎖時追加 gate（Scenario Outline，正例）：拿鎖的行程 5 秒後把 g1 答掉才放
g1 > "$G"; hold_gates_lock "$G" 5 answer
out="$(gate_write drive-down 10)"; wait_gates_lock
[ -z "$out" ] || fail "drive-down 要等到鎖：$out"
grep -q '^answer: 使用者答的' "$G" && grep -q '^## g2$' "$G" || fail "協調者開 drive-down gate：g1 的答案與 g2 都要在：$(cat "$G")"
g1 > "$G"; hold_gates_lock "$G" 5 answer
out="$(gate_write babysit-stuck 10)"; wait_gates_lock
[ -z "$out" ] || fail "babysit-stuck 要等到鎖：$out"
grep -q '^answer: 使用者答的' "$G" && grep -q '^## babysit-stuck-1$' "$G" || fail "attempts 開 babysit-stuck gate：g1 的答案與新題都要在：$(cat "$G")"
g1 > "$G"; hold_gates_lock "$G" 5 answer
out="$(gate_write late 10)"; wait_gates_lock
[ -z "$out" ] || fail "late 要等到鎖：$out"
grep -q '^answer: 使用者答的' "$G" && grep -q '^## late-abc1234$' "$G" || fail "opsx late 開 gate：g1 的答案與新題都要在：$(cat "$G")"
{ g1; printf '\n## scenario-drop-old\ntype: decision\nstatus: open\n問題: 少了 scenario\n'; } > "$G"; hold_gates_lock "$G" 5 answer
out="$(gate_write supersede 10)"; wait_gates_lock
assert_eq "$out" ok "supersede 要等到鎖"
grep -q '^answer: 使用者答的' "$G" && grep -q '^answer: 被取代' "$G" || fail "標舊 scenario gate 被取代：g1 的答案與被取代都要在：$(cat "$G")"
assert_eq "$(grep -c '^status: open' "$G")" 0 "g1 與舊 scenario 題都不再 open：$(cat "$G")"
# 鎖被占著時不在鎖外寫（反例）：拿著不放、時限 1 秒，四個寫入者都放棄、檔案不變
for who in drive-down babysit-stuck late supersede; do
  { g1; printf '\n## scenario-drop-old\ntype: decision\nstatus: open\n問題: 少了 scenario\n'; } > "$G"; before="$(hash_of "$G")"
  hold_gates_lock "$G" 30
  out="$(gate_write "$who" 1)"
  assert_eq "${out%% *}" busy "$who 拿不到鎖要放棄：$out"
  assert_eq "$(hash_of "$G")" "$before" "$who 拿不到鎖時 gates.md 不變"
  release_gates_lock
done
# CLI append-gate（dispatch 開 install-deps 題）：時限內拿到鎖照常追加；拿不到退出 3、說鎖被占著、檔案不變
g1 > "$G"; hold_gates_lock "$G" 1
printf '\n## install-deps\ntype: decision\nstatus: open\n' | OPSX_GATES_LOCK_SECONDS=5 "$PY" -I "$LIB/safefile.py" append-gate "$G" || fail "append-gate 鎖放掉後要寫得進去"
wait_gates_lock
grep -q '^## install-deps$' "$G" || fail "append-gate 要追加：$(cat "$G")"
before="$(hash_of "$G")"; hold_gates_lock "$G" 30
printf '\n## install-deps-2\n' | OPSX_GATES_LOCK_SECONDS=1 "$PY" -I "$LIB/safefile.py" append-gate "$G" 2> "$D/err"; rc=$?
assert_eq "$rc" 3 "append-gate 拿不到鎖要退出 3"
assert_grep '鎖被占著' "$D/err"
assert_eq "$(hash_of "$G")" "$before" "append-gate 拿不到鎖時 gates.md 不變"
release_gates_lock
# attempts.py next 叫滿了要開 gate 卻拿不到鎖：印 busy（drive 等下一次輪詢），不記開過
mkdir -p "$D/att-state"
printf '{"r/c":{"head":"abc","reasons":{"CI 紅":{"n":2,"at":"2026-12-24T10:00:00+08:00"}}}}' > "$D/att-state/babysit-attempts.json"
g1 > "$G"; hold_gates_lock "$G" 30
out="$(OPSX_GATES_LOCK_SECONDS=1 "$PY" -I "$LIB/attempts.py" next "$D/att-state" r/c "$D/lockcard" abc "CI 紅" https://x/mr/1 2>/dev/null)"
assert_eq "$out" busy "attempts next 拿不到鎖要印 busy"
release_gates_lock
assert_eq "$(OPSX_GATES_LOCK_SECONDS=1 "$PY" -I "$LIB/attempts.py" next "$D/att-state" r/c "$D/lockcard" abc "CI 紅" https://x/mr/1)" gate "鎖放掉後下一次照常開 gate"
grep -q '^## babysit-stuck-1$' "$G" || fail "要開 babysit-stuck-1：$(cat "$G")"

echo "safefile ok"
