#!/usr/bin/env bash
# bin/lib/channelserver.py：協調者的 channel MCP server。起真的 server，stdin 餵 JSON-RPC、讀 stdout，送件端照連線檔連 TCP。
# 驗收：openspec/changes/board-driven-automation/subs/channel-server/specs/coordinator-channel/spec.md
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
PY="$(cat "$OPSX_STATE_DIR/python")"
SRV="$OPSX_ROOT/bin/lib/channelserver.py"
CONN="$OPSX_STATE_DIR/coordinator-channel.json"
INIT='{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-11-25","capabilities":{},"clientInfo":{"name":"t","version":"0"}}}'

wait_for() { # <說明> <條件指令…>：最多等 10 秒
  local what="$1" n=0; shift
  until "$@" || [ "$n" -ge 200 ]; do sleep 0.05; n=$((n + 1)); done
  "$@" || fail "等不到：$what"
}
start() { # <名> <fd>：起一個 server，stdin 接 fifo（開在 fd 上），stdout 寫 $FX/<名>.out
  mkfifo "$FX/$1.in"
  "$PY" -I "$SRV" "$CONN" < "$FX/$1.in" > "$FX/$1.out" 2> "$FX/$1.err" &
  SPID=$!
  eval "exec $2>\"\$FX/\$1.in\""
}
feed() { printf '%s\n' "$2" >&"$1"; } # <fd> <一行 JSON-RPC>
lines() { [ -f "$1" ] && [ "$(wc -l < "$1" | tr -d ' ')" -ge "$2" ]; }
field() { "$PY" -I -c 'import json, sys; print(json.load(open(sys.argv[1]))[sys.argv[2]])' "$CONN" "$1"; }
reply() { # <out 檔> <id>：印 stdout 上那個 id 的回應（一行 JSON）
  "$PY" -I -c 'import json, sys
for raw in open(sys.argv[1], encoding="utf-8"):
    m = json.loads(raw)
    if str(m.get("id")) == sys.argv[2]:
        print(raw.rstrip("\n"))' "$1" "$2"
}
jget() { "$PY" -I -c 'import json, sys
v = json.loads(sys.argv[1])
for k in sys.argv[2:]:
    v = v[k]
print(json.dumps(v, ensure_ascii=False, sort_keys=True))' "$@"; }
send() { # <一行，不含換行>：照連線檔連 port，送這一行加換行，印 server 的回覆
  "$PY" -I -c 'import json, socket, sys
c = json.load(open(sys.argv[1]))
s = socket.create_connection(("127.0.0.1", c["port"]), timeout=10)
s.sendall(sys.argv[2].encode() + b"\n")
print(s.makefile("rb").readline().decode().rstrip("\n"))' "$CONN" "$1"
}
pushes() { grep -c '"notifications/claude/channel"' "$1" || true; }
contents() { "$PY" -I -c 'import json, sys
for raw in open(sys.argv[1], encoding="utf-8"):
    m = json.loads(raw)
    if m.get("method") == "notifications/claude/channel":
        print(m["params"]["content"])' "$1"; }

# --- server/discover 回 method not found，之後照樣能 initialize（D10，反例） ---
start a 3
feed 3 '{"jsonrpc":"2.0","id":"server-discover-probe-1","method":"server/discover","params":{"_meta":{"protocolVersion":"2026-07-28"}}}'
wait_for "server/discover 的回應" lines "$FX/a.out" 1
assert_eq "$(jget "$(reply "$FX/a.out" server-discover-probe-1)" error code)" -32601 "server/discover 回 -32601"
kill -0 "$SPID" 2>/dev/null || fail "server/discover 之後 server 不能退出"
feed 3 "$INIT"
wait_for "initialize 的回應" lines "$FX/a.out" 2
R="$(reply "$FX/a.out" 1)"

# --- initialize 的 capabilities（正例）、不提供 tool 與 permission relay（反例）、照 client 要的 2025-11-25 回（D10） ---
assert_eq "$(jget "$R" result capabilities)" '{"experimental": {"claude/channel": {}}}' "只宣告 claude/channel，沒有 tools 與 claude/channel/permission"
assert_eq "$(jget "$R" result protocolVersion)" '"2025-11-25"' "protocolVersion 照 client 要的回"
assert_eq "$(jget "$R" result serverInfo name)" '"opsx-coordinator"' "server 名"
feed 3 '{"jsonrpc":"2.0","method":"notifications/initialized"}'
feed 3 '{"jsonrpc":"2.0","id":2,"method":"tools/list"}'
feed 3 '{"jsonrpc":"2.0","id":3,"method":"ping"}'
feed 3 '{"jsonrpc":"2.0","id":4,"method":"resources/list"}'
wait_for "tools/list、ping、resources/list 的回應" lines "$FX/a.out" 5
assert_eq "$(jget "$(reply "$FX/a.out" 2)" result)" '{"tools": []}' "tools/list 回空清單"
assert_eq "$(jget "$(reply "$FX/a.out" 3)" result)" '{}' "ping 回空物件"
assert_eq "$(jget "$(reply "$FX/a.out" 4)" error code)" -32601 "不認得的 request 回 -32601"
assert_eq "$(wc -l < "$FX/a.out" | tr -d ' ')" 5 "initialized 通知不回"

# --- 連線檔的內容與權限（正例） ---
wait_for "連線檔" test -f "$CONN"
assert_eq "$(stat -f '%Lp' "$CONN")" 600 "連線檔權限"
PORT="$(field port)"; T="$(field token)"
"$PY" -I -c 'import json, re, sys
c = json.load(open(sys.argv[1]))
assert sorted(c) == ["port", "token"], c
assert type(c["port"]) is int, c
assert re.fullmatch("[0-9a-f]{32}", c["token"]), c' "$CONN" || fail "連線檔內容：$(cat "$CONN")"
assert_eq "$(lsof -nP -a -p "$SPID" -iTCP -sTCP:LISTEN -Fn | grep '^n')" "n127.0.0.1:$PORT" "只在 127.0.0.1 上聽"
assert_eq "$(ls -A "$OPSX_STATE_DIR" | grep -c 'coordinator-channel' || true)" 1 "沒有留下暫存檔"

# --- 送一行（Scenario Outline，一般場景與邊界場景） ---
row() { # <行> <回覆 ok|error> <通知：none 或 content> <說明>
  local before got; before="$(pushes "$FX/a.out")"
  got="$(send "$1")"
  case "$2" in
    ok) assert_eq "$got" ok "$4 的回覆"
      assert_eq "$(pushes "$FX/a.out")" $((before + 1)) "$4 推一則"
      assert_eq "$(contents "$FX/a.out" | tail -n 1)" "$3" "$4 的 content" ;;
    error) case "$got" in "error: "*) ;; *) fail "$4 要回 error: 開頭，拿到 [$got]" ;; esac
      assert_eq "$(pushes "$FX/a.out")" "$before" "$4 不推" ;;
  esac
}
row "$T [c] 停住：gate split" ok "[c] 停住：gate split" "正確 token"
row "X [c] 停住" error none "token 不對"
row "[c] 停住" error none "缺 token"
row "$T" error none "事件是空的"
assert_eq "$(send "$T")" "error: 事件是空的" "只有 token 的探測回這一句"
A65536="$("$PY" -I -c 'print("a" * 65536)')"
row "$T $A65536" ok "$A65536" "剛好在上限"
assert_eq "$(contents "$FX/a.out" | tail -n 1 | tr -d '\n' | wc -c | tr -d ' ')" 65536 "content 長 65536 bytes"
row "$T ${A65536}a" error none "超過上限一個 byte"
assert_eq "$(pushes "$FX/a.out")" 2 "整段一共推兩則"

# 送件端連上後不送換行：server 逾時關掉它、不推，之後的連線照收
"$PY" -I -c 'import json, socket, sys
c = json.load(open(sys.argv[1]))
s = socket.create_connection(("127.0.0.1", c["port"]))
s.sendall(sys.argv[2].encode() + b" half")
print(s.makefile("rb").readline().decode().rstrip("\n"))' "$CONN" "$T" > "$FX/slow" &
SLOW=$!
sleep 0.2 # 讓慢的送件端先連上，排在 accept 的前面
assert_eq "$(send "$T [c] 慢的之後")" ok "慢的送件端逾時後，後面的連線照收"
wait "$SLOW"
assert_eq "$(cat "$FX/slow")" "" "逾時的連線沒有回覆"
assert_eq "$(contents "$FX/a.out" | grep -c half || true)" 0 "逾時的連線不推"
assert_eq "$(pushes "$FX/a.out")" 3 "慢的之後那則有推"

# 送件端送半行後 RST：accept 執行緒不死，之後的連線照收（R1.2）
"$PY" -I -c 'import json, socket, struct, sys, time
c = json.load(open(sys.argv[1]))
s = socket.create_connection(("127.0.0.1", c["port"]))
s.sendall(sys.argv[2].encode() + b" half")
time.sleep(0.2)
s.setsockopt(socket.SOL_SOCKET, socket.SO_LINGER, struct.pack("ii", 1, 0))
s.close()' "$CONN" "$T"
sleep 0.2
assert_eq "$(send "$T [c] RST 之後" 2>/dev/null)" ok "送半行就 RST 的送件端之後，後面的連線照收"

# --- 已有活的 server（反例） ---
cp "$CONN" "$FX/conn.before"
"$PY" -I "$SRV" "$CONN" < /dev/null > "$FX/b.out" 2> "$FX/b.err"; rc=$?
[ "$rc" -ne 0 ] || fail "第二個 server 要非零退出"
assert_grep "$CONN" "$FX/b.err"
cmp -s "$CONN" "$FX/conn.before" || fail "第二個 server 動了連線檔"
assert_eq "$(send "$T [c] 第二個起過之後")" ok "第一個 server 仍收"

# --- Claude Code 走了（正例） ---
exec 3>&-
wait "$SPID" || fail "stdin 關掉後 server 要 0 退出：$(cat "$FX/a.err")"
assert_no_file "$CONN"

# --- 每次啟動換 token（正例） ---
start c 4
feed 4 "$INIT"
wait_for "第二次起的連線檔" test -f "$CONN"
[ "$(field token)" != "$T" ] || fail "第二次起的 token 跟上一次一樣"
exec 4>&-
wait "$SPID" || fail "第二個 server 退出碼"
assert_no_file "$CONN"

# --- 換掉沒人聽的舊連線檔（正例） ---
DEAD="$("$PY" -I -c 'import socket
s = socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1])')"
printf '{"port": %s, "token": "%s"}' "$DEAD" 00000000000000000000000000000000 > "$CONN"
cp "$CONN" "$FX/conn.stale"
start d 5
feed 5 "$INIT"
wait_for "換掉的連線檔" bash -c '! cmp -s "$1" "$2"' _ "$CONN" "$FX/conn.stale"
[ "$(field token)" != 00000000000000000000000000000000 ] || fail "token 沒換"
assert_eq "$(send "$(field token) [c] 換檔之後")" ok "用新的連線檔送一行"
exec 5>&-
wait "$SPID" || fail "第三個 server 退出碼"

# --- 結束時連線檔已是別支 server 的：不刪（R1.3，D11） ---
start e 6
feed 6 "$INIT"
wait_for "第四次起的連線檔" test -f "$CONN"
printf '{"port": 1, "token": "%s"}' 11111111111111111111111111111111 > "$CONN"
cp "$CONN" "$FX/conn.other"
exec 6>&-
wait "$SPID" || fail "第四個 server 退出碼"
assert_file "$CONN"
cmp -s "$CONN" "$FX/conn.other" || fail "別支 server 的連線檔被動了：$(cat "$CONN")"
rm -f "$CONN"

# --- 連線檔指向一收到連線就 RST 的 port：當舊檔照常起來（R1.1） ---
"$PY" -I -c 'import os, socket, struct, sys
s = socket.socket(); s.bind(("127.0.0.1", 0)); s.listen(8); s.settimeout(1)
with open(sys.argv[1] + ".tmp", "w") as f:
    f.write(str(s.getsockname()[1]))
os.replace(sys.argv[1] + ".tmp", sys.argv[1])
while os.path.isdir(sys.argv[2]):
    try:
        c, _ = s.accept()
    except TimeoutError:
        continue
    c.setsockopt(socket.SOL_SOCKET, socket.SO_LINGER, struct.pack("ii", 1, 0))
    c.close()' "$FX/rst.port" "$FX" > /dev/null 2>&1 &
wait_for "RST listener 的 port" test -f "$FX/rst.port"
printf '{"port": %s, "token": "%s"}' "$(cat "$FX/rst.port")" 00000000000000000000000000000000 > "$CONN"
cp "$CONN" "$FX/conn.rst"
start f 7
feed 7 "$INIT"
wait_for "RST 舊檔被換掉" bash -c '! cmp -s "$1" "$2"' _ "$CONN" "$FX/conn.rst"
assert_eq "$(send "$(field token) [c] RST 舊檔之後")" ok "換掉 RST 舊檔後送一行"
exec 7>&-
wait "$SPID" || fail "第五個 server 退出碼：$(cat "$FX/f.err")"

# --- 連線檔是非 UTF-8 位元組：當舊檔照常起來（R1.1） ---
printf '\377\376{"port": 1}' > "$CONN"
cp "$CONN" "$FX/conn.bytes"
start g 8
feed 8 "$INIT"
wait_for "非 UTF-8 舊檔被換掉" bash -c '! cmp -s "$1" "$2"' _ "$CONN" "$FX/conn.bytes"
assert_eq "$(send "$(field token) [c] 非 UTF-8 舊檔之後")" ok "換掉非 UTF-8 舊檔後送一行"
exec 8>&-
wait "$SPID" || fail "第六個 server 退出碼：$(cat "$FX/g.err")"

# --- 探活時連線被對方關掉的其他錯誤（BrokenPipe、ConnectionAborted）：當舊檔，不帶 traceback 結束（R4.2） ---
printf '{"port": 1, "token": "%s"}' 00000000000000000000000000000000 > "$FX/conn.closed"
assert_eq "$("$PY" -I -c 'import sys
sys.path.insert(0, sys.argv[1])
import channelserver
class Closed:
    def __init__(self, exc): self.exc = exc
    def __enter__(self): return self
    def __exit__(self, *a): return False
    def sendall(self, data): raise self.exc()
out = []
for exc in (BrokenPipeError, ConnectionAbortedError):
    channelserver.socket.create_connection = lambda addr, timeout=None, exc=exc: Closed(exc)
    out.append("%s=%s" % (exc.__name__, channelserver.other_server_alive(sys.argv[2])))
print(" ".join(out))' "$OPSX_ROOT/bin/lib" "$FX/conn.closed" 2>&1)" "BrokenPipeError=False ConnectionAbortedError=False" "探活時對方先關掉連線當舊檔"

# 參數不對：非零退出
"$PY" -I "$SRV" < /dev/null > /dev/null 2>&1 && fail "少連線檔路徑要非零"

echo ok
