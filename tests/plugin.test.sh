#!/usr/bin/env bash
# herdr plugin：manifest 可讀、open-board.sh 起 server 一次並開瀏覽器、init --global 做 herdr plugin link。
# 驗收：specs/board-plugin/spec.md「herdr plugin manifest」「open-board action」（herdr-board 5.1）
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
FAKES="$OPSX_ROOT/tests/fakes"; mkdir -p "$FX/fakebin" "$OPSX_STATE_DIR"
printf '#!/usr/bin/env bash\nexec bash "%s/herdr" "$@"\n' "$FAKES" > "$FX/fakebin/herdr"
printf '#!/usr/bin/env bash\nprintf "open %%s\\n" "$*" >> "%s"\n' "$FX/open.log" > "$FX/fakebin/open"   # 假的 macOS open
printf '#!/usr/bin/env bash\nprintf "xdg-open %%s\\n" "$*" >> "%s"\n' "$FX/open.log" > "$FX/fakebin/xdg-open"
# 假的 orca：參數記到 OPSX_TEST_ORCA_LOG；OPSX_TEST_ORCA_FAIL=create|switch 讓那一步失敗，nopage / nullresult / nojson 讓 tab create 以 0 結束但回不能用的 stdout
cat > "$FX/fakebin/orca" <<'SH'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$OPSX_TEST_ORCA_LOG"
echo "codesign noise" >&2   # 真的 Orca Electron 殼成功時 stderr 也有雜訊
case "$1 $2:${OPSX_TEST_ORCA_FAIL:-}" in
  "tab create:create"|"tab switch:switch") echo '{"ok":false}'; echo "runtime_access_denied" >&2; exit 1;;
  "tab create:nopage") echo '{"id":"r1","ok":true,"result":{}}';;
  "tab create:nullresult") echo '{"id":"r1","ok":true,"result":null}';;
  "tab create:nojson") echo 'not json';;
  "tab create:nullpage") echo '{"id":"r1","ok":true,"result":{"browserPageId":null}}';;
  "tab create:emptypage") echo '{"id":"r1","ok":true,"result":{"browserPageId":""}}';;
  "tab create:"*) echo '{"id":"r1","ok":true,"result":{"browserPageId":"page-9"}}';;
  "tab switch:"*) echo '{"id":"r2","ok":true,"result":{}}';;
  *) echo "fake orca: 沒教過 [$*]" >&2; exit 2;;
esac
SH
chmod +x "$FX/fakebin/"*
export PATH="$FX/fakebin:$PATH"
export OPSX_FAKE_LOG="$FX/herdr.log"; : > "$OPSX_FAKE_LOG"; : > "$FX/open.log"
export OPSX_TEST_ORCA_LOG="$FX/orca.log"; : > "$OPSX_TEST_ORCA_LOG"
unset ORCA_TERMINAL_HANDLE OPSX_BOARD_BROWSER OPSX_TEST_ORCA_FAIL   # 跑測試的環境可能帶著它們，下面除了 Orca 段都要走系統瀏覽器
trap 'for f in "$OPSX_STATE_DIR"/board*.pid "$FX"/kill-*.pid; do kill "$(cat "$f" 2>/dev/null)" 2>/dev/null; done; rm -rf "$FX"' EXIT   # 斷言失敗也要把 server 收掉（每個 port 一份 pid 檔，加上測試自己起的占 port 程式）

# --- manifest ---
python3 -I - "$OPSX_ROOT" <<'PY' || fail "manifest"
import os, sys, tomllib
root = sys.argv[1]
m = tomllib.load(open(os.path.join(root, "herdr-plugin.toml"), "rb"))
assert m["id"] == "opsx-board", m["id"]
a = [x for x in m["actions"] if x["id"] == "open-board"]; assert a, m["actions"]
assert os.path.exists(os.path.join(root, a[0]["command"][-1])), a[0]["command"]
b = [x for x in m["actions"] if x["id"] == "open-pane"]; assert b, m["actions"]
assert os.path.exists(os.path.join(root, b[0]["command"][-1])), b[0]["command"]
p = [x for x in m["panes"] if x["id"] == "board"]; assert p, m["panes"]
assert p[0]["placement"] == "split", p[0]
assert p[0]["title"] == "opsx", p[0]   # open-pane.sh 靠這個 label 認出已開的看板 pane
assert os.path.exists(os.path.join(root, p[0]["command"][-1])), p[0]["command"]
PY

# --- herdr-board/scripts 底下每支 *.sh 都能直接執行（manifest 用 bash 呼叫，所以只有直接跑才會露餡）---
for s in "$OPSX_ROOT"/herdr-board/scripts/*.sh; do [ -x "$s" ] || fail "script 不能直接執行: $s"; done

# --- open-pane.sh：本 tab 沒有看板 pane 就在按鍵的 pane 右邊開 split，有就 focus 它 ---
panes() { # panes <tab_id 有 opsx pane 的 tab>：寫一份 herdr pane list，w1:t1 有按鍵的 pane w1:p2
  printf '{"id":"cli:pane:list","result":{"panes":[{"pane_id":"w1:p2","tab_id":"w1:t1","workspace_id":"w1"},{"label":"tsk","pane_id":"w1:p5","tab_id":"w1:t1","workspace_id":"w1"},{"label":"opsx","pane_id":"w1:p7","tab_id":"%s","workspace_id":"w1"}],"type":"pane_list"}}\n' "$1" > "$FX/panes.json"
}
open_pane() { HERDR_BIN_PATH="$FX/fakebin/herdr" HERDR_PANE_ID=w1:p2 HERDR_TAB_ID=w1:t1 HERDR_WORKSPACE_ID=w1 OPSX_TEST_HERDR_PANES="$FX/panes.json" bash "$OPSX_ROOT/herdr-board/scripts/open-pane.sh" 2>&1; }
SPLIT="plugin pane open --plugin opsx-board --entrypoint board --placement split --direction right --target-pane w1:p2 --focus"

panes w1:t9; : > "$OPSX_FAKE_LOG"   # 看板 pane 只在別的 tab；本 tab 的 w1:p5（tsk）前景是 fake 預設的 claude
out="$(open_pane)"; assert_eq "$?" 0 "open-pane 沒開過: $out"
assert_eq "$(cat "$OPSX_FAKE_LOG")" "pane list --workspace w1
pane process-info --pane w1:p5
$SPLIT" "本 tab 沒有看板 pane：查過本 tab 的 pane 後開 split"

# 認看板 pane 看前景行程：pi_sample <pane id> board|claude|shell 把那個 pane 的 process-info 樣本放進 fake herdr 的 OPSX_TEST_PROCESS_INFO_DIR
export OPSX_TEST_PROCESS_INFO_DIR="$FX/process-info"; mkdir -p "$OPSX_TEST_PROCESS_INFO_DIR"
pi_sample() { cp "$FAKES/herdr-samples/process-info-$2.json" "$OPSX_TEST_PROCESS_INFO_DIR/$1.json"; }
# opsx_panes <pane id>…：w1:t1 有按鍵的 pane w1:p2、label 是 tsk 的 w1:p5，再依序加上每個 label 是 opsx 的 pane
opsx_panes() {
  python3 -I - "$FX/panes.json" "$@" <<'PY'
import json, sys
panes = [{"pane_id": "w1:p2", "tab_id": "w1:t1", "workspace_id": "w1"}, {"label": "tsk", "pane_id": "w1:p5", "tab_id": "w1:t1", "workspace_id": "w1"}]
panes += [{"label": "opsx", "pane_id": i, "tab_id": "w1:t1", "workspace_id": "w1"} for i in sys.argv[2:]]
json.dump({"id": "cli:pane:list", "result": {"panes": panes, "type": "pane_list"}}, open(sys.argv[1], "w"))
PY
}

panes w1:t1; : > "$OPSX_FAKE_LOG"; pi_sample w1:p7 board
out="$(open_pane)"; assert_eq "$?" 0 "open-pane 已開: $out"
assert_eq "$(cat "$OPSX_FAKE_LOG")" "pane list --workspace w1
pane process-info --pane w1:p7
plugin pane focus w1:p7" "本 tab 已有看板 pane：查前景行程，只 focus"

# 同名但前景行程不是看板（claude）：不 focus，開新的
opsx_panes w1:p7; pi_sample w1:p7 claude; : > "$OPSX_FAKE_LOG"
out="$(open_pane)"; assert_eq "$?" 0 "open-pane 同名不是看板: $out"
assert_eq "$(cat "$OPSX_FAKE_LOG")" "pane list --workspace w1
pane process-info --pane w1:p7
pane process-info --pane w1:p5
$SPLIT" "同名但不是看板：先查同名的，再查本 tab 其他 pane，都不是就開 split"

# 第一個同名的不是看板，第二個才是：往下找
opsx_panes w1:p6 w1:p7; pi_sample w1:p6 claude; pi_sample w1:p7 board; : > "$OPSX_FAKE_LOG"
out="$(open_pane)"; assert_eq "$?" 0 "open-pane 第二個才是看板: $out"
assert_eq "$(cat "$OPSX_FAKE_LOG")" "pane list --workspace w1
pane process-info --pane w1:p6
pane process-info --pane w1:p7
plugin pane focus w1:p7" "第一個同名的不是看板：接著查第二個"

# 兩個都是看板：只查第一個就停
opsx_panes w1:p7 w1:p8; pi_sample w1:p7 board; pi_sample w1:p8 board; : > "$OPSX_FAKE_LOG"
out="$(open_pane)"; assert_eq "$?" 0 "open-pane 兩個看板: $out"
assert_eq "$(cat "$OPSX_FAKE_LOG")" "pane list --workspace w1
pane process-info --pane w1:p7
plugin pane focus w1:p7" "找到第一個看板就停，不查第二個"

# 前景行程清單是空陣列：開新的
opsx_panes w1:p6; pi_sample w1:p6 empty; pi_sample w1:p5 shell; : > "$OPSX_FAKE_LOG"
out="$(open_pane)"; assert_eq "$?" 0 "open-pane 前景行程清單是空的: $out"
assert_eq "$(cat "$OPSX_FAKE_LOG")" "pane list --workspace w1
pane process-info --pane w1:p6
pane process-info --pane w1:p5
$SPLIT" "前景行程清單是空的：開 split"

# 前景只有 shell：開新的
opsx_panes w1:p6; pi_sample w1:p6 shell; pi_sample w1:p5 shell; : > "$OPSX_FAKE_LOG"
out="$(open_pane)"; assert_eq "$?" 0 "open-pane 只有 shell: $out"
assert_eq "$(cat "$OPSX_FAKE_LOG")" "pane list --workspace w1
pane process-info --pane w1:p6
pane process-info --pane w1:p5
$SPLIT" "前景只有 shell：開 split"

# label 不是 opsx 的 pane 也查前景行程（改過名的看板 pane 也在這裡），前景不是看板就開 split；按鍵的 pane 自己不查
# （panes w1:t9：w1:p5 是 tsk、前景是 shell，w1:p2 是按鍵的 pane）
panes w1:t9; pi_sample w1:p5 shell; : > "$OPSX_FAKE_LOG"
out="$(open_pane)"; assert_eq "$?" 0 "open-pane 沒有同名 pane: $out"
assert_eq "$(cat "$OPSX_FAKE_LOG")" "pane list --workspace w1
pane process-info --pane w1:p5
$SPLIT" "label 不是 opsx 的 pane 查了前景行程，不是看板就開 split"

# pane list 超過 1 MB（超過 macOS 參數總長上限）：JSON 走 stdin，照樣找得到本 tab 的看板 pane
python3 -I - "$FX/panes.json" <<'PY'
import json, sys
panes = [{"label": "tsk", "pane_id": f"w1:q{i}", "tab_id": "w1:t9", "workspace_id": "w1", "cwd": "/x/" + "d" * 500} for i in range(2500)]
panes.append({"label": "opsx", "pane_id": "w1:p7", "tab_id": "w1:t1", "workspace_id": "w1"})
json.dump({"id": "cli:pane:list", "result": {"panes": panes, "type": "pane_list"}}, open(sys.argv[1], "w"))
PY
: > "$OPSX_FAKE_LOG"; pi_sample w1:p7 board
out="$(open_pane)"; assert_eq "$?" 0 "open-pane 大 pane list: $out"
assert_eq "$(cat "$OPSX_FAKE_LOG")" "pane list --workspace w1
pane process-info --pane w1:p7
plugin pane focus w1:p7" "大 pane list：只 focus 本 tab 的看板 pane"

# process-info 失敗：非零結束、stderr 只有 herdr 的錯誤、不印 Python traceback、不開也不 focus
opsx_panes w1:p7 w1:p8; : > "$OPSX_FAKE_LOG"
out="$(HERDR_BIN_PATH="$FX/fakebin/herdr" HERDR_PANE_ID=w1:p2 HERDR_TAB_ID=w1:t1 HERDR_WORKSPACE_ID=w1 OPSX_TEST_HERDR_PANES="$FX/panes.json" OPSX_TEST_PROCESS_INFO_FAIL='pane not found w1:p7' bash "$OPSX_ROOT/herdr-board/scripts/open-pane.sh" 2>"$FX/open-pane.err")"; rc=$?
err="$(cat "$FX/open-pane.err")"
[ "$rc" -ne 0 ] || fail "process-info 失敗要非零結束：$err"
case "$err" in *"pane not found w1:p7"*) ;; *) fail "process-info 失敗，stderr 要有 herdr 的錯誤：$err";; esac
case "$err" in *Traceback*) fail "process-info 失敗時不該印 Python traceback：$err";; esac
assert_eq "$out" "" "process-info 失敗：stdout 是空的"
assert_eq "$(cat "$OPSX_FAKE_LOG")" "pane list --workspace w1
pane process-info --pane w1:p7" "process-info 失敗：不查下一個候選，不開也不 focus"

# pane list 失敗：非零結束、stderr 只有 herdr 的錯誤、不印 Python traceback、不再叫 herdr
: > "$OPSX_FAKE_LOG"
out="$(HERDR_BIN_PATH="$FX/fakebin/herdr" HERDR_PANE_ID=w1:p2 HERDR_TAB_ID=w1:t1 HERDR_WORKSPACE_ID=w1 OPSX_TEST_HERDR_PANE_LIST_FAIL='socket refused /x/herdr.sock' bash "$OPSX_ROOT/herdr-board/scripts/open-pane.sh" 2>"$FX/open-pane.err")"; rc=$?
err="$(cat "$FX/open-pane.err")"
[ "$rc" -ne 0 ] || fail "pane list 失敗要非零結束：$err"
case "$err" in *"socket refused /x/herdr.sock"*) ;; *) fail "pane list 失敗，stderr 要有 herdr 的錯誤：$err";; esac
case "$err" in *Traceback*) fail "pane list 失敗時不該印 Python traceback：$err";; esac
assert_eq "$out" "" "pane list 失敗：stdout 是空的"
assert_eq "$(cat "$OPSX_FAKE_LOG")" "pane list --workspace w1" "pane list 失敗：不開也不 focus pane"

for v in HERDR_PANE_ID HERDR_TAB_ID HERDR_WORKSPACE_ID; do
  : > "$OPSX_FAKE_LOG"
  out="$(HERDR_BIN_PATH="$FX/fakebin/herdr" HERDR_PANE_ID=w1:p2 HERDR_TAB_ID=w1:t1 HERDR_WORKSPACE_ID=w1 env -u "$v" bash "$OPSX_ROOT/herdr-board/scripts/open-pane.sh" 2>&1)"; rc=$?
  [ "$rc" -ne 0 ] || fail "缺 $v 要失敗"
  echo "$out" | grep -q "$v" || fail "缺 $v 的錯誤要寫出變數名: $out"
  assert_eq "$(cat "$OPSX_FAKE_LOG")" "" "缺 $v 不該叫 herdr"
done
: > "$OPSX_FAKE_LOG"

# --- open-board.sh：第一次起 server + 開瀏覽器；第二次只開瀏覽器 ---
port=$(python3 -I -c 'import socket;s=socket.socket();s.bind(("127.0.0.1",0));print(s.getsockname()[1]);s.close()')
export OPSX_BOARD_PORT="$port" HERDR_PANE_ID=p1 HERDR_TAB_ID=t1 HERDR_WORKSPACE_ID=w1
out="$(bash "$OPSX_ROOT/herdr-board/scripts/open-board.sh" 2>&1)"; rc=$?; assert_eq "$rc" 0 "open-board 第一次: $out"
pidf="$OPSX_STATE_DIR/board-$port.pid"
assert_file "$pidf"; pid1="$(cat "$pidf")"
assert_no_file "$OPSX_STATE_DIR/board.pid"
kill -0 "$pid1" || fail "server 沒在跑（pid ${pid1}）"
tok="$(cat "$OPSX_STATE_DIR/board-token")"
assert_grep "http://127.0.0.1:$port/#token=$tok" "$FX/open.log"   # fragment，不進 log / Referer
curl -sf "http://127.0.0.1:$port/healthz" | grep -q '"app": *"opsx-board"' || fail "healthz 要說自己是 opsx-board"
curl -sf "http://127.0.0.1:$port/healthz" >/dev/null || fail "healthz 不通"
out="$(bash "$OPSX_ROOT/herdr-board/scripts/open-board.sh" 2>&1)"; assert_eq "$?" 0 "open-board 第二次: $out"
assert_eq "$(cat "$pidf")" "$pid1" "第二次不該換 pid"
# pane 關掉時整個 process group 收到 SIGHUP：pid 檔記的 server 要活著、還在回 healthz（背景程序不靠 nohup，靠子 shell 忽略 SIGHUP）
kill -HUP "$pid1"; sleep 0.5
kill -0 "$pid1" 2>/dev/null || fail "server 收到 SIGHUP 死了（pid ${pid1}）"
curl -sf "http://127.0.0.1:$port/healthz" >/dev/null || fail "SIGHUP 之後 healthz 不通"
assert_eq "$(grep -c '^open ' "$FX/open.log" || true)" 2 "兩次都要開瀏覽器"
assert_eq "$(grep -c '^listening' "$OPSX_STATE_DIR/board.log" || true)" 1 "只該起過一支 server（沙盒不能 pgrep，數 log 的 listening 行）"
# --- open-board.sh <repo>/<slug>：card= 跟 token 放同一個 fragment（specs/board-plugin「open-board 開單卡」）---
: > "$FX/open.log"
out="$(bash "$OPSX_ROOT/herdr-board/scripts/open-board.sh" opsx-workflow/tui-keys 2>&1)"; assert_eq "$?" 0 "open-board 帶卡: $out"
assert_eq "$(cat "$FX/open.log")" "open http://127.0.0.1:$port/#token=$tok&card=opsx-workflow/tui-keys" "帶卡開網頁"
: > "$FX/open.log"
out="$(bash "$OPSX_ROOT/herdr-board/scripts/open-board.sh" 'a&b#c/tui-keys' 2>&1)"; assert_eq "$?" 0 "open-board repo 含 & #: $out"
assert_eq "$(cat "$FX/open.log")" "open http://127.0.0.1:$port/#token=$tok&card=a%26b%23c/tui-keys" "repo 名要編碼，/ 保留"
: > "$FX/open.log"
out="$(bash "$OPSX_ROOT/herdr-board/scripts/open-board.sh" 2>&1)"; assert_eq "$?" 0 "open-board 不帶卡: $out"
assert_eq "$(cat "$FX/open.log")" "open http://127.0.0.1:$port/#token=$tok" "不帶卡照舊"
for bad in tui-keys /tui-keys opsx-workflow/ opsx-workflow/a/b; do
  : > "$FX/open.log"
  err="$(bash "$OPSX_ROOT/herdr-board/scripts/open-board.sh" "$bad" 2>&1 >/dev/null)"; rc=$?
  [ "$rc" -ne 0 ] || fail "參數 [$bad] 形狀不對要非零結束"
  case "$err" in *"$bad"*) ;; *) fail "stderr 要指出參數 [$bad]：$err";; esac
  assert_eq "$(cat "$FX/open.log")" "" "參數 [$bad] 不對不開瀏覽器"
done
# collect 的 slug 就是目錄名：超過 32 字、數字開頭、大寫都是真的卡，都要開得了
for good in "notification-toast-replays-on-load" "a$(printf 'b%.0s' $(seq 1 40))" 9x Tui-keys; do
  : > "$FX/open.log"
  out="$(bash "$OPSX_ROOT/herdr-board/scripts/open-board.sh" "opsx-workflow/$good" 2>&1)"; assert_eq "$?" 0 "slug [$good] 要開得了: $out"
  assert_eq "$(cat "$FX/open.log")" "open http://127.0.0.1:$port/#token=$tok&card=opsx-workflow/$good" "slug [$good] 帶進 card="
done
# --- OPSX_BOARD_BROWSER=orca：開在 Orca 內建瀏覽器並切過去，不叫系統瀏覽器（specs/orca-board-tab）---
: > "$FX/open.log"; : > "$OPSX_TEST_ORCA_LOG"
out="$(OPSX_BOARD_BROWSER=orca bash "$OPSX_ROOT/herdr-board/scripts/open-board.sh" opsx-workflow/tui-keys 2>&1)"; assert_eq "$?" 0 "OPSX_BOARD_BROWSER=orca 開看板: $out"
assert_eq "$(cat "$OPSX_TEST_ORCA_LOG")" "tab create --url http://127.0.0.1:$port/#token=$tok&card=opsx-workflow/tui-keys --json
tab switch --page page-9 --focus" "Orca 先 tab create 再 tab switch 到回傳的 page"
assert_eq "$(cat "$FX/open.log")" "" "Orca 開成功不叫 open / xdg-open"
case "$out" in *"opsx 看板：http://127.0.0.1:$port/"*) ;; *) fail "Orca 開成功仍要印看板那一行：$out";; esac
# 沒設 OPSX_BOARD_BROWSER（或空字串）：一律 open，不叫 orca；herdr 環境帶著過期的 ORCA_TERMINAL_HANDLE 也一樣
: > "$FX/open.log"; : > "$OPSX_TEST_ORCA_LOG"
out="$(env -u ORCA_TERMINAL_HANDLE bash "$OPSX_ROOT/herdr-board/scripts/open-board.sh" 2>&1)"; assert_eq "$?" 0 "都沒設: $out"
assert_eq "$(cat "$FX/open.log")" "open http://127.0.0.1:$port/#token=$tok" "都沒設照舊 open"
assert_eq "$(cat "$OPSX_TEST_ORCA_LOG")" "" "都沒設不叫 orca"
: > "$FX/open.log"
out="$(ORCA_TERMINAL_HANDLE=term-1 bash "$OPSX_ROOT/herdr-board/scripts/open-board.sh" 2>&1)"; assert_eq "$?" 0 "只有 handle: $out"
assert_eq "$(cat "$FX/open.log")" "open http://127.0.0.1:$port/#token=$tok" "只有 ORCA_TERMINAL_HANDLE 仍走 open"
assert_eq "$(cat "$OPSX_TEST_ORCA_LOG")" "" "只有 ORCA_TERMINAL_HANDLE 不叫 orca"
: > "$FX/open.log"
out="$(OPSX_BOARD_BROWSER= ORCA_TERMINAL_HANDLE=term-1 bash "$OPSX_ROOT/herdr-board/scripts/open-board.sh" 2>&1)"; assert_eq "$?" 0 "OPSX_BOARD_BROWSER 空字串: $out"
assert_eq "$(cat "$FX/open.log")" "open http://127.0.0.1:$port/#token=$tok" "OPSX_BOARD_BROWSER 空字串走 open"
assert_eq "$(cat "$OPSX_TEST_ORCA_LOG")" "" "OPSX_BOARD_BROWSER 空字串不叫 orca"
# 不認得的值：回 1、stderr 寫出那個值、什麼瀏覽器都不開
: > "$FX/open.log"
err="$(OPSX_BOARD_BROWSER=chrome bash "$OPSX_ROOT/herdr-board/scripts/open-board.sh" 2>&1 >/dev/null)"; rc=$?
assert_eq "$rc" 1 "OPSX_BOARD_BROWSER=chrome 要回 1: $err"
case "$err" in *chrome*) ;; *) fail "stderr 要寫出不認得的值 chrome：$err";; esac
assert_eq "$(cat "$FX/open.log")" "" "不認得的值不叫 open"
assert_eq "$(cat "$OPSX_TEST_ORCA_LOG")" "" "不認得的值不叫 orca"
# Orca 任一步失敗：非零結束、orca 的錯誤到 stderr、不退回系統瀏覽器
for f in create switch; do
  : > "$FX/open.log"; : > "$OPSX_TEST_ORCA_LOG"
  err="$(OPSX_BOARD_BROWSER=orca OPSX_TEST_ORCA_FAIL=$f bash "$OPSX_ROOT/herdr-board/scripts/open-board.sh" 2>&1 >/dev/null)"; rc=$?
  [ "$rc" -ne 0 ] || fail "orca tab $f 失敗要非零結束：$err"
  case "$err" in *runtime_access_denied*) ;; *) fail "orca tab $f 失敗，stderr 要有 orca 的錯誤：$err";; esac
  assert_eq "$(cat "$FX/open.log")" "" "orca tab $f 失敗不退回 open / xdg-open"
done
assert_grep "^tab switch --page page-9 --focus\$" "$OPSX_TEST_ORCA_LOG"   # 上一輪是 switch 失敗：tab 已開，仍算失敗
# tab create 以 0 結束但 stdout 不能用：點名 result.browserPageId、附原始輸出，不印 traceback、不退回 open
for f in nopage nullresult nojson nullpage emptypage; do
  : > "$FX/open.log"; : > "$OPSX_TEST_ORCA_LOG"
  err="$(OPSX_BOARD_BROWSER=orca OPSX_TEST_ORCA_FAIL=$f bash "$OPSX_ROOT/herdr-board/scripts/open-board.sh" 2>&1 >/dev/null)"; rc=$?
  [ "$rc" -ne 0 ] || fail "tab create 回 $f 要非零結束：$err"
  case "$err" in *result.browserPageId*) ;; *) fail "tab create 回 $f 時 stderr 要點出 result.browserPageId：$err";; esac
  case "$err" in *Traceback*) fail "tab create 回 $f 時不該印 Python traceback：$err";; esac
  assert_eq "$(cat "$FX/open.log")" "" "tab create 回 $f 不退回 open"
  assert_not_grep "^tab switch" "$OPSX_TEST_ORCA_LOG"
done
# orca 的 stderr 暫存檔不用 state 目錄裡的固定檔名：那個位置被佔掉時 Orca 分支照樣能開
mkdir -p "$OPSX_STATE_DIR/orca-tab.err"; : > "$OPSX_TEST_ORCA_LOG"
out="$(OPSX_BOARD_BROWSER=orca bash "$OPSX_ROOT/herdr-board/scripts/open-board.sh" 2>&1)"; assert_eq "$?" 0 "state 裡有 orca-tab.err 目錄時 Orca 分支: $out"
assert_grep "^tab switch --page page-9 --focus\$" "$OPSX_TEST_ORCA_LOG"
rmdir "$OPSX_STATE_DIR/orca-tab.err"
# --- 沒有 open / xdg-open：非零結束、網址寫到 stderr，呼叫的人（TUI 的 o）才不會當成開好了 ---
mkdir -p "$FX/noopen"
for t in bash dirname cat mkdir seq sleep rm rmdir curl grep tail nohup; do ln -sf "$(command -v "$t")" "$FX/noopen/$t"; done
ln -sf "$(python3 -I -c 'import sys; print(sys.executable)')" "$FX/noopen/python3"
: > "$FX/open.log"
err="$(PATH="$FX/noopen" "$FX/noopen/bash" "$OPSX_ROOT/herdr-board/scripts/open-board.sh" opsx-workflow/tui-keys 2>&1 >/dev/null)"; rc=$?
[ "$rc" -ne 0 ] || fail "沒有 open/xdg-open 要非零結束：$err"
case "$err" in *"自己開 http://127.0.0.1:$port/#token=$tok&card=opsx-workflow/tui-keys"*) ;; *) fail "stderr 要有完整網址：$err";; esac
assert_eq "$(cat "$FX/open.log")" "" "沒有 opener 不該叫到假的 open"
# --- token 檔被刪 → 下一次 open-board 重起 server，新 token ---
rm -f "$OPSX_STATE_DIR/board-token"
out="$(bash "$OPSX_ROOT/herdr-board/scripts/open-board.sh" 2>&1)"; assert_eq "$?" 0 "open-board 第三次: $out"
[ "$(cat "$pidf")" != "$pid1" ] || fail "token 不見了要重起 server"
assert_file "$OPSX_STATE_DIR/board-token"
pid2="$(cat "$pidf")"
sleep 0.3; kill -0 "$pid1" 2>/dev/null && fail "token 不見了要把原本那支 server 殺掉（pid ${pid1}）"
# --- pid 檔指向無關程式（重開機後 pid 被重用）：open-board 不殺它，照常起新 server ---
port3=$(python3 -I -c 'import socket;s=socket.socket();s.bind(("127.0.0.1",0));print(s.getsockname()[1]);s.close()')
pidf3="$OPSX_STATE_DIR/board-$port3.pid"
stray="$(sleep 60 >/dev/null 2>&1 & echo $!)"
printf '%s\n' "$stray" > "$pidf3"
err="$(OPSX_BOARD_PORT="$port3" bash "$OPSX_ROOT/herdr-board/scripts/open-board.sh" 2>&1 >/dev/null)"; assert_eq "$?" 0 "open-board pid 檔指向無關程式: $err"
kill -0 "$stray" 2>/dev/null || fail "open-board 殺了 pid 檔裡的無關程式（pid ${stray}）"
case "$err" in *"pid $stray"*"沒有 kill"*) ;; *) fail "stderr 要說沒有 kill pid ${stray}：$err";; esac
pidC="$(cat "$pidf3")"
[ "$pidC" != "$stray" ] || fail "新 server 的 pid 要寫回 pid 檔"
curl -sf "http://127.0.0.1:$port3/healthz" | grep -q "\"pid\": *$pidC" || fail "port3 的 healthz 要回新 server 的 pid ${pidC}"
kill "$stray"
# --- 另一個 port 再起一個：兩份 pid 紀錄並存，第一個沒被換掉也沒被殺 ---
port2=$(python3 -I -c 'import socket;s=socket.socket();s.bind(("127.0.0.1",0));print(s.getsockname()[1]);s.close()')
pidf2="$OPSX_STATE_DIR/board-$port2.pid"
out="$(OPSX_BOARD_PORT="$port2" bash "$OPSX_ROOT/herdr-board/scripts/open-board.sh" 2>&1)"; assert_eq "$?" 0 "open-board 另一個 port: $out"
assert_file "$pidf2"; pidB="$(cat "$pidf2")"
assert_eq "$(cat "$pidf")" "$pid2" "另一個 port 不該動第一個的 pid 檔"
kill -0 "$pid2" || fail "另一個 port 起來後第一個 server 不見了"
kill -0 "$pidB" || fail "另一個 port 的 server 沒在跑（pid ${pidB}）"
[ "$pidB" != "$pid2" ] || fail "兩個 port 不該共用 pid"
# --- opsx stop --board 只關 OPSX_BOARD_PORT 那一個 ---
out="$(OPSX_BOARD_PORT="$port2" opsx stop --board 2>&1)"; assert_eq "$?" 0 "stop --board 另一個 port: $out"
sleep 0.3; kill -0 "$pidB" 2>/dev/null && fail "stop --board 後該 port 的 server 還活著"
assert_no_file "$pidf2"
kill -0 "$pid2" || fail "stop --board 關到別的 port 的 server"
assert_file "$pidf"
# --- stop --board：本 port 沒有看板 server，pid 檔指向無關程式 → 不殺，只刪 pid 檔 ---
port4=$(python3 -I -c 'import socket;s=socket.socket();s.bind(("127.0.0.1",0));print(s.getsockname()[1]);s.close()')
stray="$(sleep 60 >/dev/null 2>&1 & echo $!)"
printf '%s\n' "$stray" > "$OPSX_STATE_DIR/board-$port4.pid"
out="$(OPSX_BOARD_PORT="$port4" opsx stop --board 2>&1)"; assert_eq "$?" 0 "stop --board 無關程式: $out"
sleep 0.3; kill -0 "$stray" 2>/dev/null || fail "stop --board 殺了 pid 檔裡的無關程式（pid ${stray}）"
assert_no_file "$OPSX_STATE_DIR/board-$port4.pid"
case "$out" in *"沒有 kill pid $stray"*) ;; *) fail "stop --board 要說沒有 kill pid ${stray}：$out";; esac
# --- stop --board：本 port 的 server 在跑，但 pid 檔被改成別的程式 → 停 port 上那支（跟 open-board 同一規則），pid 檔那支不殺 ---
printf '%s\n' "$stray" > "$pidf3"
out="$(OPSX_BOARD_PORT="$port3" opsx stop --board 2>&1)"; assert_eq "$?" 0 "stop --board pid 不符: $out"
sleep 0.3; kill -0 "$stray" 2>/dev/null || fail "pid 不符時 stop --board 殺了無關程式（pid ${stray}）"
kill -0 "$pidC" 2>/dev/null && fail "pid 不符時 stop --board 要停 port 上的看板 server（pid ${pidC}）：$out"
assert_no_file "$pidf3"
case "$out" in *"pid ${pidC}"*"已 kill"*) ;; *) fail "pid 不符時要說停了 port 上的 pid ${pidC}：$out";; esac
kill "$stray"
# --- stop --board：port 上有程式接連線但 healthz 逾時沒回 → 不殺、pid 檔留著（design D10）---
port9=$(python3 -I -c 'import socket;s=socket.socket();s.bind(("127.0.0.1",0));print(s.getsockname()[1]);s.close()')
mute="$(python3 -I -c '
import socket, sys, time
s = socket.socket(); s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
s.bind(("127.0.0.1", int(sys.argv[1]))); s.listen(5)
held = []
while True:
    c, _ = s.accept(); held.append(c)
' "$port9" >/dev/null 2>&1 & echo $!)"
echo "$mute" > "$FX/kill-mute.pid"
for _ in $(seq 1 50); do (exec 3<>"/dev/tcp/127.0.0.1/$port9") 2>/dev/null && break; sleep 0.1; done
printf '%s\n' "$mute" > "$OPSX_STATE_DIR/board-$port9.pid"
# open-board 對同一支卡住的程式也不 kill、pid 檔留著，報起不來（design D12）
: > "$FX/open.log"
err="$(OPSX_BOARD_PORT="$port9" bash "$OPSX_ROOT/herdr-board/scripts/open-board.sh" 2>&1 >/dev/null)"; rc=$?
assert_eq "$rc" 1 "healthz 逾時時 open-board 要回 1: $err"
case "$err" in *"healthz 沒回應，沒有 kill pid $mute"*"server 起不來"*) ;; *) fail "open-board 要說 healthz 沒回應、沒有 kill pid ${mute}，並報起不來：$err";; esac
kill -0 "$mute" 2>/dev/null || fail "healthz 逾時時 open-board 不該 kill pid ${mute}"
assert_eq "$(cat "$OPSX_STATE_DIR/board-$port9.pid")" "$mute" "healthz 逾時時 open-board 不動 pid 檔"
assert_eq "$(cat "$FX/open.log")" "" "healthz 逾時時不開瀏覽器"
out="$(OPSX_BOARD_PORT="$port9" opsx stop --board 2>&1)"; assert_eq "$?" 0 "stop --board healthz 逾時: $out"
sleep 0.3; kill -0 "$mute" 2>/dev/null || fail "healthz 逾時時 stop --board 不該 kill pid ${mute}"
assert_file "$OPSX_STATE_DIR/board-$port9.pid"
case "$out" in *"healthz 沒回應，沒有 kill pid $mute"*) ;; *) fail "stop --board 要說 healthz 沒回應、沒有 kill pid ${mute}：$out";; esac
kill "$mute"; rm -f "$OPSX_STATE_DIR/board-$port9.pid"
# --- 環境設了 proxy：問 127.0.0.1 的 healthz 不走 proxy，open-board 認得自家 server、stop --board 停得掉 ---
port10=$(python3 -I -c 'import socket;s=socket.socket();s.bind(("127.0.0.1",0));print(s.getsockname()[1]);s.close()')
out="$(OPSX_BOARD_PORT="$port10" bash "$OPSX_ROOT/herdr-board/scripts/open-board.sh" 2>&1)"; assert_eq "$?" 0 "proxy 段先起 server: $out"
pid10="$(cat "$OPSX_STATE_DIR/board-$port10.pid")"
err="$(env -u NO_PROXY -u no_proxy http_proxy=http://127.0.0.1:1 HTTP_PROXY=http://127.0.0.1:1 ALL_PROXY=http://127.0.0.1:1 OPSX_BOARD_PORT="$port10" bash "$OPSX_ROOT/herdr-board/scripts/open-board.sh" 2>&1 >/dev/null)"; assert_eq "$?" 0 "設了 proxy 時 open-board: $err"
assert_eq "$(cat "$OPSX_STATE_DIR/board-$port10.pid")" "$pid10" "設了 proxy 時 open-board 不該重起自家 server"
case "$err" in *"沒有 kill"*) fail "設了 proxy 時 open-board 不該把自家 server 當成別人：$err";; esac
out="$(env -u NO_PROXY -u no_proxy http_proxy=http://127.0.0.1:1 HTTP_PROXY=http://127.0.0.1:1 ALL_PROXY=http://127.0.0.1:1 OPSX_BOARD_PORT="$port10" opsx stop --board 2>&1)"; assert_eq "$?" 0 "設了 proxy 時 stop --board: $out"
sleep 0.3; kill -0 "$pid10" 2>/dev/null && fail "設了 proxy 時 stop --board 要停掉 server（pid ${pid10}）：$out"
assert_no_file "$OPSX_STATE_DIR/board-$port10.pid"
# --- stop --board：port 上的程式接了連線就關、不回 healthz → 也算沒回應，不殺、pid 檔留著（design D13）---
port11=$(python3 -I -c 'import socket;s=socket.socket();s.bind(("127.0.0.1",0));print(s.getsockname()[1]);s.close()')
hangup="$(python3 -I -c '
import socket, sys
s = socket.socket(); s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
s.bind(("127.0.0.1", int(sys.argv[1]))); s.listen(5)
while True:
    c, _ = s.accept(); c.recv(4096); c.close()
' "$port11" >/dev/null 2>&1 & echo $!)"
echo "$hangup" > "$FX/kill-hangup.pid"
for _ in $(seq 1 50); do (exec 3<>"/dev/tcp/127.0.0.1/$port11") 2>/dev/null && break; sleep 0.1; done
stray="$(sleep 60 >/dev/null 2>&1 & echo $!)"
printf '%s\n' "$stray" > "$OPSX_STATE_DIR/board-$port11.pid"
out="$(OPSX_BOARD_PORT="$port11" opsx stop --board 2>&1)"; assert_eq "$?" 0 "stop --board 空回應: $out"
sleep 0.3; kill -0 "$stray" 2>/dev/null || fail "空回應時 stop --board 不該 kill pid ${stray}"
assert_file "$OPSX_STATE_DIR/board-$port11.pid"
case "$out" in *"healthz 沒回應，沒有 kill pid $stray"*) ;; *) fail "空回應時 stop --board 要說 healthz 沒回應：$out";; esac
kill "$hangup"; rm -f "$OPSX_STATE_DIR/board-$port11.pid"
# --- stop --board 的身分判讀：healthz 回的 pid 跟 pid 檔不同時停回 healthz 的那支、pid 檔那支不殺；app 不是 opsx-board 都不殺 ---
# token_fp 照本 state 目錄的 board-token 算；第四個參數給 other 時回別的 state 目錄的指紋
cat > "$FX/fakehealth.py" <<'PY'
import hashlib, os, sys
from http.server import BaseHTTPRequestHandler, HTTPServer
token = "other" if sys.argv[4:] == ["other"] else open(os.path.join(os.environ["OPSX_STATE_DIR"], "board-token")).read().strip()
fp = hashlib.sha256(token.encode()).hexdigest()[:12]
body = ('{"ok": true, "app": "%s", "pid": %s, "token_fp": "%s"}' % (sys.argv[2], os.getpid() if sys.argv[3] == "self" else sys.argv[3], fp)).encode()
class H(BaseHTTPRequestHandler):
    def do_GET(self):
        self.send_response(200); self.send_header("Content-Length", str(len(body))); self.end_headers(); self.wfile.write(body)
    def log_message(self, *a):
        pass
HTTPServer(("127.0.0.1", int(sys.argv[1])), H).serve_forever()
PY
port12=$(python3 -I -c 'import socket;s=socket.socket();s.bind(("127.0.0.1",0));print(s.getsockname()[1]);s.close()')
fake="$(python3 -I "$FX/fakehealth.py" "$port12" opsx-board self >/dev/null 2>&1 & echo $!)"
echo "$fake" > "$FX/kill-fake.pid"
for _ in $(seq 1 50); do (exec 3<>"/dev/tcp/127.0.0.1/$port12") 2>/dev/null && break; sleep 0.1; done
printf '%s\n' "$stray" > "$OPSX_STATE_DIR/board-$port12.pid"
out="$(OPSX_BOARD_PORT="$port12" opsx stop --board 2>&1)"; assert_eq "$?" 0 "stop --board pid 不符: $out"
sleep 0.3; kill -0 "$stray" 2>/dev/null || fail "healthz 回 ${fake} 時不該 kill pid 檔的 ${stray}"
kill -0 "$fake" 2>/dev/null && fail "healthz 回 ${fake} 時要 kill 它：$out"
assert_no_file "$OPSX_STATE_DIR/board-$port12.pid"
# 沒有 pid 檔：port 上有看板 server 照樣停
fake="$(python3 -I "$FX/fakehealth.py" "$port12" opsx-board self >/dev/null 2>&1 & echo $!)"
echo "$fake" > "$FX/kill-fake.pid"
for _ in $(seq 1 50); do (exec 3<>"/dev/tcp/127.0.0.1/$port12") 2>/dev/null && break; sleep 0.1; done
out="$(OPSX_BOARD_PORT="$port12" opsx stop --board 2>&1)"; assert_eq "$?" 0 "stop --board 沒有 pid 檔: $out"
sleep 0.3; kill -0 "$fake" 2>/dev/null && fail "沒有 pid 檔、port 上有看板 server 時要 kill 它：$out"
# 同 port 是別的 state 目錄起的看板（token 指紋對不上）：不 kill，說明
fake="$(python3 -I "$FX/fakehealth.py" "$port12" opsx-board self other >/dev/null 2>&1 & echo $!)"
echo "$fake" > "$FX/kill-fake.pid"
for _ in $(seq 1 50); do (exec 3<>"/dev/tcp/127.0.0.1/$port12") 2>/dev/null && break; sleep 0.1; done
out="$(OPSX_BOARD_PORT="$port12" opsx stop --board 2>&1)"; assert_eq "$?" 0 "stop --board 指紋不符: $out"
sleep 0.3; kill -0 "$fake" 2>/dev/null || fail "別的 state 目錄的看板不該被 kill：$out"
case "$out" in *"不是這個 state 目錄起的"*) ;; *) fail "指紋不符要說明：$out";; esac
kill "$fake"; sleep 0.3
# kill 失敗、pid 已經不在：說在 kill 之前已經結束，刪 pid 檔，退出 0
dead="$(sleep 0 >/dev/null 2>&1 & echo $!)"; sleep 0.2
fake="$(python3 -I "$FX/fakehealth.py" "$port12" opsx-board "$dead" >/dev/null 2>&1 & echo $!)"
echo "$fake" > "$FX/kill-fake.pid"
for _ in $(seq 1 50); do (exec 3<>"/dev/tcp/127.0.0.1/$port12") 2>/dev/null && break; sleep 0.1; done
printf '%s\n' "$dead" > "$OPSX_STATE_DIR/board-$port12.pid"
out="$(OPSX_BOARD_PORT="$port12" opsx stop --board 2>&1)"; assert_eq "$?" 0 "kill 前已結束: $out"
case "$out" in *"在 kill 之前已經結束"*) ;; *) fail "kill 前已結束要說明：$out";; esac
case "$out" in *"已 kill"*) fail "kill 失敗不能說已 kill：$out";; esac
assert_no_file "$OPSX_STATE_DIR/board-$port12.pid"
kill "$fake"
# kill 失敗、pid 還在（沒有權限）：說 kill pid 失敗，pid 檔留著，退出 1
fake="$(python3 -I "$FX/fakehealth.py" "$port12" opsx-board 1 >/dev/null 2>&1 & echo $!)"
echo "$fake" > "$FX/kill-fake.pid"
for _ in $(seq 1 50); do (exec 3<>"/dev/tcp/127.0.0.1/$port12") 2>/dev/null && break; sleep 0.1; done
printf '1\n' > "$OPSX_STATE_DIR/board-$port12.pid"
out="$(OPSX_BOARD_PORT="$port12" opsx stop --board 2>&1)"; assert_eq "$?" 1 "kill 不掉要退出 1: $out"
case "$out" in *"kill pid 1 失敗"*) ;; *) fail "kill 不掉要說 kill pid 失敗：$out";; esac
case "$out" in *"已 kill"*) fail "kill 不掉不能說已 kill：$out";; esac
assert_file "$OPSX_STATE_DIR/board-$port12.pid"
rm -f "$OPSX_STATE_DIR/board-$port12.pid"
kill "$fake"
port13=$(python3 -I -c 'import socket;s=socket.socket();s.bind(("127.0.0.1",0));print(s.getsockname()[1]);s.close()')
fake="$(python3 -I "$FX/fakehealth.py" "$port13" other "$stray" >/dev/null 2>&1 & echo $!)"
echo "$fake" > "$FX/kill-fake.pid"
for _ in $(seq 1 50); do (exec 3<>"/dev/tcp/127.0.0.1/$port13") 2>/dev/null && break; sleep 0.1; done
printf '%s\n' "$stray" > "$OPSX_STATE_DIR/board-$port13.pid"
out="$(OPSX_BOARD_PORT="$port13" opsx stop --board 2>&1)"; assert_eq "$?" 0 "stop --board app 不符: $out"
sleep 0.3; kill -0 "$stray" 2>/dev/null || fail "healthz 的 app 不是 opsx-board 時不該 kill pid ${stray}"
kill "$fake" "$stray"
# --- open-board：重起段只在開頭問一次 healthz，之後的判斷都用這次的答案（design D17）---
# 假 server 回前 N 個連線（含下面等它起來的那一次），之後只接不回
cat > "$FX/fading.py" <<'PY'
import os, socket, sys
port, answers = int(sys.argv[1]), int(sys.argv[2])
body = ('{"ok": true, "app": "opsx-board", "pid": %d}' % os.getpid()).encode()
s = socket.socket(); s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
s.bind(("127.0.0.1", port)); s.listen(5)
held, n = [], 0
while True:
    c, _ = s.accept()
    n += 1
    if n > answers:
        held.append(c)
        continue
    try:
        c.recv(4096)
        c.sendall(b"HTTP/1.0 200 OK\r\nContent-Length: %d\r\n\r\n" % len(body) + body)
    except OSError:
        pass
    c.close()
PY
assert_file "$OPSX_STATE_DIR/board-token"
port14=$(python3 -I -c 'import socket;s=socket.socket();s.bind(("127.0.0.1",0));print(s.getsockname()[1]);s.close()')
# 回 3 次：1 次等它起來、alive、重起段開頭；再多問一次就會拿到沒回應
fading="$(python3 -I "$FX/fading.py" "$port14" 3 >/dev/null 2>&1 & echo $!)"
echo "$fading" > "$FX/kill-fading.pid"
for _ in $(seq 1 50); do (exec 3<>"/dev/tcp/127.0.0.1/$port14") 2>/dev/null && break; sleep 0.1; done
stray="$(sleep 60 >/dev/null 2>&1 & echo $!)"
printf '%s\n' "$stray" > "$OPSX_STATE_DIR/board-$port14.pid"
: > "$FX/open.log"
err="$(OPSX_BOARD_PORT="$port14" bash "$OPSX_ROOT/herdr-board/scripts/open-board.sh" 2>&1 >/dev/null)"; rc=$?
assert_eq "$rc" 0 "開頭那次 healthz 認出 port 上的看板，open-board 要停它、起新的: $err"
case "$err" in *"healthz 沒回應"*) fail "開頭那次有回應，之後不該再問出沒回應：$err";; esac
case "$err" in *"pid ${stray} 不是本 port 的看板 server，沒有 kill"*) ;; *) fail "pid 檔的 ${stray} 不是 port 上的看板要說：$err";; esac
sleep 0.3; kill -0 "$fading" 2>/dev/null && fail "port 上的看板 pid ${fading} 該被停掉"
kill -0 "$stray" 2>/dev/null || fail "pid 檔的 ${stray} 不該被 kill"
new14="$(cat "$OPSX_STATE_DIR/board-$port14.pid")"
assert_eq "$(python3 -I "$OPSX_ROOT/herdr-board/scripts/health.py" "http://127.0.0.1:${port14}/healthz")" "$new14" "新 server 要在 port ${port14} 回 healthz"
kill "$new14" "$stray"; rm -f "$OPSX_STATE_DIR/board-$port14.pid"
# --- 舊版留下的單一 board.pid：只刪檔，不殺它記的 pid ---
legacy="$(sleep 60 >/dev/null 2>&1 & echo $!)"   # 在子 shell 起，行程不是本 shell 的子行程：被 kill 後不留 zombie，kill -0 才分得出死活
printf '%s\n' "$legacy" > "$OPSX_STATE_DIR/board.pid"
out="$(opsx stop --board 2>&1)"; assert_eq "$?" 0 "stop --board: $out"
sleep 0.3; kill -0 "$pid2" 2>/dev/null && fail "stop --board 後 server 還活著"
kill -0 "$legacy" 2>/dev/null || fail "stop --board 殺了舊 board.pid 記的 pid ${legacy}"
case "$out" in *"沒驗證身分，沒有 kill pid $legacy"*) ;; *) fail "舊 board.pid 要說沒驗證身分：$out";; esac
kill "$legacy"
assert_no_file "$pidf"
assert_no_file "$OPSX_STATE_DIR/board.pid"
out="$(opsx stop --board 2>&1)"; assert_eq "$?" 0 "stop --board 第二次要是 no-op: $out"

free_port() { python3 -I -c 'import socket;s=socket.socket();s.bind(("127.0.0.1",0));print(s.getsockname()[1]);s.close()'; }
wait_http() { for _ in $(seq 1 50); do curl -s --max-time 1 -o /dev/null "http://127.0.0.1:$1/healthz" && return 0; sleep 0.1; done; fail "port $1 沒起來"; }
healthz_pid() { curl -sf --max-time 1 "http://127.0.0.1:$1/healthz" | python3 -I -c 'import json,sys; print(json.load(sys.stdin)["pid"])'; }
# --- port 被 pidfile 以外的 opsx server 占著：停掉它、起新的，pidfile 記活的 pid（specs/board-plugin「open-board 用 pid 認自己的 server」）---
port3="$(free_port)"; pidf3="$OPSX_STATE_DIR/board-$port3.pid"
# 子 shell 裡起：行程不是本 shell 的子行程，被 kill 後不留 zombie，kill -0 才分得出死活
orphan="$(python3 -I "$OPSX_ROOT/herdr-board/server.py" --port "$port3" --state "$OPSX_STATE_DIR" >>"$FX/orphan.log" 2>&1 & echo $!)"
echo "$orphan" > "$FX/kill-orphan.pid"
wait_http "$port3"
dead="$(sleep 0 >/dev/null 2>&1 & echo $!)"; sleep 0.2
printf '%s\n' "$dead" > "$pidf3"
: > "$FX/open.log"
out="$(OPSX_BOARD_PORT="$port3" bash "$OPSX_ROOT/herdr-board/scripts/open-board.sh" 2>&1)"; assert_eq "$?" 0 "孤兒 server 在 port 上: $out"
sleep 0.3; kill -0 "$orphan" 2>/dev/null && fail "孤兒 opsx server 要被停掉（pid ${orphan}）"
pid3="$(cat "$pidf3")"
kill -0 "$pid3" 2>/dev/null || fail "pidfile 的 pid 要活著（pid ${pid3}）：$out"
assert_eq "$(healthz_pid "$port3")" "$pid3" "pidfile 的 pid 要等於 healthz 回的 pid"
assert_eq "$(cat "$FX/open.log")" "open http://127.0.0.1:$port3/#token=$(cat "$OPSX_STATE_DIR/board-token")" "換掉孤兒後照常開瀏覽器"
out="$(OPSX_BOARD_PORT="$port3" bash "$OPSX_ROOT/herdr-board/scripts/open-board.sh" 2>&1)"; assert_eq "$?" 0 "換掉孤兒後再按一次: $out"
assert_eq "$(cat "$pidf3")" "$pid3" "再按一次不該換 pid"
out="$(OPSX_BOARD_PORT="$port3" opsx stop --board 2>&1)"; assert_eq "$?" 0 "stop --board 關得到換上的 server: $out"
sleep 0.3; kill -0 "$pid3" 2>/dev/null && fail "stop --board 後 server 還活著（pid ${pid3}）"
# --- port 被不是 opsx 的程式占著：不殺它、回 1、印 board.log、不開瀏覽器 ---
port4="$(free_port)"; mkdir -p "$FX/www"
holder="$(python3 -I -m http.server "$port4" --bind 127.0.0.1 --directory "$FX/www" >>"$FX/holder.log" 2>&1 & echo $!)"
echo "$holder" > "$FX/kill-holder.pid"
wait_http "$port4"
: > "$FX/open.log"
err="$(OPSX_BOARD_PORT="$port4" bash "$OPSX_ROOT/herdr-board/scripts/open-board.sh" 2>&1 >/dev/null)"; rc=$?
assert_eq "$rc" 1 "port 被別的程式占著要回 1: $err"
case "$err" in *"Address already in use"*) ;; *) fail "stderr 要有 board.log 的 bind 錯誤：$err";; esac
kill -0 "$holder" 2>/dev/null || fail "不是 opsx 的程式不能被停掉（pid ${holder}）"
assert_eq "$(cat "$FX/open.log")" "" "server 起不來不開瀏覽器"
kill "$holder"
# --- port 上是 healthz 不回 pid 的舊版 opsx server：不猜 pid，回 1 並給停掉它的指令 ---
port5="$(free_port)"
legacy_srv="$(python3 -I -c '
import sys
from http.server import BaseHTTPRequestHandler, HTTPServer
class H(BaseHTTPRequestHandler):
    def do_GET(self):
        body = b"{\"ok\": true, \"app\": \"opsx-board\"}"
        self.send_response(200); self.send_header("Content-Length", str(len(body))); self.end_headers(); self.wfile.write(body)
    def log_message(self, *a):
        pass
HTTPServer(("127.0.0.1", int(sys.argv[1])), H).serve_forever()
' "$port5" >>"$FX/legacy.log" 2>&1 & echo $!)"
echo "$legacy_srv" > "$FX/kill-legacy.pid"
wait_http "$port5"
: > "$FX/open.log"
err="$(OPSX_BOARD_PORT="$port5" bash "$OPSX_ROOT/herdr-board/scripts/open-board.sh" 2>&1 >/dev/null)"; rc=$?
assert_eq "$rc" 1 "舊版 opsx server 占著要回 1: $err"
case "$err" in *"舊版 opsx server"*"lsof -tiTCP:$port5 -sTCP:LISTEN"*) ;; *) fail "stderr 要說是舊版並給停掉它的指令：$err";; esac
kill -0 "$legacy_srv" 2>/dev/null || fail "舊版 server 不該被 open-board 停掉（pid ${legacy_srv}）"
assert_eq "$(cat "$FX/open.log")" "" "舊版占著不開瀏覽器"
# pidfile 記的就是那支舊版（升級後第一次按）：一樣不停它，pidfile 留著
printf '%s\n' "$legacy_srv" > "$OPSX_STATE_DIR/board-$port5.pid"
err="$(OPSX_BOARD_PORT="$port5" bash "$OPSX_ROOT/herdr-board/scripts/open-board.sh" 2>&1 >/dev/null)"; rc=$?
assert_eq "$rc" 1 "pidfile 指到舊版 opsx server 也要回 1: $err"
case "$err" in *"舊版 opsx server"*"lsof -tiTCP:$port5 -sTCP:LISTEN"*) ;; *) fail "pidfile 指到舊版時 stderr 要說是舊版並給停掉它的指令：$err";; esac
kill -0 "$legacy_srv" 2>/dev/null || fail "pidfile 指到的舊版 server 不該被 open-board 停掉（pid ${legacy_srv}）"
assert_eq "$(cat "$OPSX_STATE_DIR/board-$port5.pid")" "$legacy_srv" "舊版占著時 pidfile 不動"
assert_eq "$(cat "$FX/open.log")" "" "pidfile 指到舊版也不開瀏覽器"
# stop --board 遇到舊版：不殺，給停掉它的指令（design D15）
out="$(OPSX_BOARD_PORT="$port5" opsx stop --board 2>&1)"; assert_eq "$?" 0 "stop --board 遇舊版: $out"
case "$out" in *"舊版"*"lsof -tiTCP:$port5 -sTCP:LISTEN"*) ;; *) fail "stop --board 遇舊版要說是舊版並給停掉它的指令：$out";; esac
kill -0 "$legacy_srv" 2>/dev/null || fail "stop --board 不該停掉舊版 server（pid ${legacy_srv}）"
kill "$legacy_srv"
# --- 停不掉、5 秒內沒停：回 1、印 board.log 尾巴、不開瀏覽器 ---
# 假 opsx server：healthz 回 argv[2] 給的 pid（self 是自己的 pid），而且不理 SIGTERM
cat > "$FX/stubborn.py" <<'PY'
import os, signal, sys
from http.server import BaseHTTPRequestHandler, HTTPServer
signal.signal(signal.SIGTERM, signal.SIG_IGN)
pid = os.getpid() if sys.argv[2] == "self" else int(sys.argv[2])
class H(BaseHTTPRequestHandler):
    def do_GET(self):
        body = ('{"ok": true, "app": "opsx-board", "pid": %d}' % pid).encode()
        self.send_response(200); self.send_header("Content-Length", str(len(body))); self.end_headers(); self.wfile.write(body)
    def log_message(self, *a):
        pass
HTTPServer(("127.0.0.1", int(sys.argv[1])), H).serve_forever()
PY
echo "board-log-tail-marker" >> "$OPSX_STATE_DIR/board.log"
port6="$(free_port)"
foreign="$(python3 -I "$FX/stubborn.py" "$port6" 1 >>"$FX/stubborn.log" 2>&1 & echo $!)"
echo "$foreign" > "$FX/kill-foreign.pid"
wait_http "$port6"
: > "$FX/open.log"
err="$(OPSX_BOARD_PORT="$port6" bash "$OPSX_ROOT/herdr-board/scripts/open-board.sh" 2>&1 >/dev/null)"; rc=$?
assert_eq "$rc" 1 "healthz 回停不掉的 pid 要回 1: $err"
case "$err" in *"停不掉 port ${port6}"*"board-log-tail-marker"*) ;; *) fail "stderr 要說停不掉並印 board.log 尾巴：$err";; esac
assert_eq "$(cat "$FX/open.log")" "" "停不掉不開瀏覽器"
kill -9 "$foreign"
port7="$(free_port)"
stubborn="$(python3 -I "$FX/stubborn.py" "$port7" self >>"$FX/stubborn.log" 2>&1 & echo $!)"
echo "$stubborn" > "$FX/kill-stubborn.pid"
wait_http "$port7"
: > "$FX/open.log"
err="$(OPSX_BOARD_PORT="$port7" bash "$OPSX_ROOT/herdr-board/scripts/open-board.sh" 2>&1 >/dev/null)"; rc=$?
assert_eq "$rc" 1 "不理 SIGTERM 的 opsx server 要回 1: $err"
case "$err" in *"5 秒內沒停"*"board-log-tail-marker"*) ;; *) fail "stderr 要說 5 秒內沒停並印 board.log 尾巴：$err";; esac
assert_eq "$(cat "$FX/open.log")" "" "舊 server 沒停不開瀏覽器"
kill -9 "$stubborn"
# --- port 上是不說 HTTP 的程式：health() 當成沒回應，走起不來那條回 1、印 board.log 尾巴，不印 healthz 的 traceback，也不停它 ---
port8="$(free_port)"
raw="$(python3 -I -c '
import socket, sys
s = socket.socket(); s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
s.bind(("127.0.0.1", int(sys.argv[1]))); s.listen(5)
while True:
    c, _ = s.accept(); c.sendall(b"NOTHTTP\r\n"); c.close()
' "$port8" >>"$FX/raw.log" 2>&1 & echo $!)"
echo "$raw" > "$FX/kill-raw.pid"
for _ in $(seq 1 50); do (exec 3<>"/dev/tcp/127.0.0.1/$port8") 2>/dev/null && break; sleep 0.1; done
: > "$FX/open.log"
err="$(OPSX_BOARD_PORT="$port8" bash "$OPSX_ROOT/herdr-board/scripts/open-board.sh" 2>&1 >/dev/null)"; rc=$?
assert_eq "$rc" 1 "不說 HTTP 的程式占著要回 1: $err"
case "$err" in *BadStatusLine*) fail "health() 不該讓 healthz 的例外漏到 stderr：$err";; esac
case "$err" in *"opsx board: server 起不來"*"board-log-tail-marker"*) ;; *) fail "stderr 要說 server 起不來並印 board.log 尾巴：$err";; esac
kill -0 "$raw" 2>/dev/null || fail "不是 opsx 的程式不能被停掉（pid ${raw}）"
assert_eq "$(cat "$FX/open.log")" "" "不說 HTTP 的程式占著不開瀏覽器"
kill -9 "$raw"

# --- open-board 探活比對 token 指紋：一致就沿用，board-token 換了就重起（specs/board-plugin「open-board 探活比對 token 指紋」）---
listening() { grep -c '^listening' "$OPSX_STATE_DIR/board.log" || true; }
port15="$(free_port)"; pidf15="$OPSX_STATE_DIR/board-$port15.pid"
out="$(OPSX_BOARD_PORT="$port15" bash "$OPSX_ROOT/herdr-board/scripts/open-board.sh" 2>&1)"; assert_eq "$?" 0 "指紋段先起 server: $out"
pid15="$(cat "$pidf15")"; n15="$(listening)"
out="$(OPSX_BOARD_PORT="$port15" bash "$OPSX_ROOT/herdr-board/scripts/open-board.sh" 2>&1)"; assert_eq "$?" 0 "token 一致再按一次: $out"
assert_eq "$(cat "$pidf15")" "$pid15" "token 一致時不該換 pid"
assert_eq "$(listening)" "$n15" "token 一致時不該再起 server"
t2="$(python3 -I -c 'import secrets; print(secrets.token_urlsafe(32))')"
printf '%s\n' "$t2" > "$OPSX_STATE_DIR/board-token"
: > "$FX/open.log"
out="$(OPSX_BOARD_PORT="$port15" bash "$OPSX_ROOT/herdr-board/scripts/open-board.sh" 2>&1)"; assert_eq "$?" 0 "board-token 換了: $out"
[ "$(cat "$pidf15")" != "$pid15" ] || fail "server 的 token 跟檔案不同要重起：$out"
sleep 0.3; kill -0 "$pid15" 2>/dev/null && fail "token 不一致時舊 server 要被停掉（pid ${pid15}）"
assert_eq "$(listening)" "$((n15 + 1))" "token 不一致時要多起一支 server"
assert_eq "$(cat "$FX/open.log")" "open http://127.0.0.1:$port15/#token=$t2" "網址要帶新 token"
code="$(curl -s -o /dev/null -w '%{http_code}' --max-time 10 -H "X-Opsx-Token: $t2" "http://127.0.0.1:$port15/api/collect")"
case "$code" in 401|000) fail "新 token 讀 /api/collect 不該回 ${code}";; esac
# --- 瀏覽器開不起來：stderr 說明、退出 1、server 留著（主 change D5）---
mkdir -p "$FX/badopen"; printf '#!/usr/bin/env bash\nexit 3\n' > "$FX/badopen/open"; chmod +x "$FX/badopen/open"
err="$(PATH="$FX/badopen:$PATH" OPSX_BOARD_PORT="$port15" bash "$OPSX_ROOT/herdr-board/scripts/open-board.sh" 2>&1 >/dev/null)"; rc=$?
assert_eq "$rc" 1 "open 回 3 要退出 1: $err"
case "$err" in *"opsx board: open 開不了瀏覽器（退出碼 3），自己開 http://127.0.0.1:$port15/#token=$t2"*) ;; *) fail "open 失敗要說退出碼與網址：$err";; esac
kill -0 "$(cat "$pidf15")" 2>/dev/null || fail "open 失敗時 server 要留著"
curl -sf --max-time 1 "http://127.0.0.1:$port15/healthz" | grep -q '"ok": *true' || fail "open 失敗後 healthz 要回 ok"
mkdir -p "$FX/badxdg"; printf '#!/usr/bin/env bash\nexit 3\n' > "$FX/badxdg/xdg-open"; chmod +x "$FX/badxdg/xdg-open"
err="$(PATH="$FX/noopen:$FX/badxdg" OPSX_BOARD_PORT="$port15" "$FX/noopen/bash" "$OPSX_ROOT/herdr-board/scripts/open-board.sh" 2>&1 >/dev/null)"; rc=$?
assert_eq "$rc" 1 "xdg-open 回 3 要退出 1: $err"
case "$err" in *"opsx board: xdg-open 開不了瀏覽器（退出碼 3），自己開 http://127.0.0.1:$port15/"*) ;; *) fail "xdg-open 失敗要說退出碼與網址：$err";; esac
err="$(OPSX_BOARD_PORT="$port15" bash "$OPSX_ROOT/herdr-board/scripts/open-board.sh" 2>&1 >"$FX/ok.out")"; assert_eq "$?" 0 "open 成功: $err"
case "$err" in *"opsx board:"*) fail "open 成功時 stderr 不該有 opsx board:：$err";; esac
assert_grep "opsx 看板：http://127.0.0.1:$port15/" "$FX/ok.out"
kill "$(cat "$pidf15")"; rm -f "$pidf15"
# --- 啟動鎖：逾時後持有者活著就退出 1 且不刪它的鎖，死了就接手（specs/board-plugin「open-board 的啟動鎖」）---
lockd="$OPSX_STATE_DIR/board.lock"
port16="$(free_port)"
holder16="$(sleep 120 >/dev/null 2>&1 & echo $!)"; echo "$holder16" > "$FX/kill-holder16.pid"
mkdir "$lockd"; printf '%s\n' "$holder16" > "$lockd/pid"
: > "$FX/open.log"
err="$(OPSX_BOARD_PORT="$port16" bash "$OPSX_ROOT/herdr-board/scripts/open-board.sh" 2>&1 >/dev/null)"; rc=$?
assert_eq "$rc" 1 "鎖的持有者還活著要退出 1: $err"
case "$err" in *"$holder16"*) ;; *) fail "stderr 要寫出持有者 pid ${holder16}：$err";; esac
assert_eq "$(cat "$lockd/pid")" "$holder16" "逾時退出不該刪別人的鎖"
assert_no_file "$OPSX_STATE_DIR/board-$port16.pid"
assert_eq "$(cat "$FX/open.log")" "" "沒拿到鎖不開瀏覽器"
kill "$holder16"
dead16="$(sleep 0 >/dev/null 2>&1 & echo $!)"; sleep 0.2
printf '%s\n' "$dead16" > "$lockd/pid"
out="$(OPSX_BOARD_PORT="$port16" bash "$OPSX_ROOT/herdr-board/scripts/open-board.sh" 2>&1)"; assert_eq "$?" 0 "鎖的持有者已死要接手: $out"
case "$out" in *"opsx 看板：http://127.0.0.1:$port16/"*) ;; *) fail "接手後要起 server 並印網址：$out";; esac
[ -d "$lockd" ] && fail "接手的鎖用完要刪掉"
kill "$(cat "$OPSX_STATE_DIR/board-$port16.pid")"; rm -f "$OPSX_STATE_DIR/board-$port16.pid"
# 判定持有者已死之後、拆鎖之前，鎖被別人接手（pid 換成活的）：不拆，回頭重搶，看到新持有者活著就退出 1（D23）
# 假 cat 在第一次讀鎖的 pid 時印出死掉的 pid，接著把檔換成活著的 pid，模擬那段空檔裡別人接手
live16="$(sleep 120 >/dev/null 2>&1 & echo $!)"; echo "$live16" > "$FX/kill-live16.pid"
mkdir -p "$FX/swapcat"
cat > "$FX/swapcat/cat" <<SH
#!/usr/bin/env bash
if [ "\$1" = "$lockd/pid" ] && [ ! -e "$FX/swapcat/done" ]; then
  /bin/cat "\$1"; printf '%s\n' "$live16" > "\$1"; : > "$FX/swapcat/done"; exit 0
fi
exec /bin/cat "\$@"
SH
chmod +x "$FX/swapcat/cat"
dead16b="$(sleep 0 >/dev/null 2>&1 & echo $!)"; sleep 0.2
mkdir "$lockd"; printf '%s\n' "$dead16b" > "$lockd/pid"
port16b="$(free_port)"
err="$(PATH="$FX/swapcat:$PATH" OPSX_BOARD_PORT="$port16b" bash "$OPSX_ROOT/herdr-board/scripts/open-board.sh" 2>&1 >/dev/null)"; rc=$?
[ ! -f "$OPSX_STATE_DIR/board-$port16b.pid" ] || kill "$(/bin/cat "$OPSX_STATE_DIR/board-$port16b.pid")"
assert_eq "$rc" 1 "判死後鎖已換成活的持有者要退出 1: $err"
case "$err" in *"$live16"*) ;; *) fail "stderr 要寫出新持有者 pid ${live16}：$err";; esac
assert_eq "$(cat "$lockd/pid" 2>/dev/null)" "$live16" "鎖已換人時不該拆掉新持有者的鎖"
kill "$live16"; rm -f "$lockd/pid"; rmdir "$lockd"
# 逾時時鎖目錄在、pid 檔還沒寫：可能是別人剛 mkdir 還沒寫 pid，不拆，回頭重搶；稍後寫進活的 pid 就以「被 pid 拿著」退出（D29）
# 假 cat 前兩次讀鎖的 pid 都印空，第二次讀完才把活的 pid 寫進去，模擬兩次讀之間都還沒寫、拆鎖前才寫入
live16c="$(sleep 120 >/dev/null 2>&1 & echo $!)"; echo "$live16c" > "$FX/kill-live16c.pid"
mkdir -p "$FX/latecat"
cat > "$FX/latecat/cat" <<SH
#!/usr/bin/env bash
if [ "\$1" = "$lockd/pid" ] && [ ! -e "$FX/latecat/second" ]; then
  if [ -e "$FX/latecat/first" ]; then printf '%s\n' "$live16c" > "\$1"; : > "$FX/latecat/second"; else : > "$FX/latecat/first"; fi
  exit 0
fi
exec /bin/cat "\$@"
SH
chmod +x "$FX/latecat/cat"
mkdir "$lockd"
port16c="$(free_port)"
err="$(PATH="$FX/latecat:$PATH" OPSX_BOARD_PORT="$port16c" bash "$OPSX_ROOT/herdr-board/scripts/open-board.sh" 2>&1 >/dev/null)"; rc=$?
[ ! -f "$OPSX_STATE_DIR/board-$port16c.pid" ] || kill "$(/bin/cat "$OPSX_STATE_DIR/board-$port16c.pid")"
assert_eq "$rc" 1 "空 pid 稍後寫進活的持有者要退出 1: $err"
case "$err" in *"被 pid $live16c 拿著"*) ;; *) fail "stderr 要寫出新持有者 pid ${live16c}：$err";; esac
assert_eq "$(/bin/cat "$lockd/pid" 2>/dev/null)" "$live16c" "pid 稍後才寫入時不該拆掉持有者的鎖"
kill "$live16c"; rm -f "$lockd/pid"; rmdir "$lockd"
# pid 檔一直沒寫：等過一小段時間當舊版留下的鎖拆掉接手
mkdir "$lockd"
out="$(OPSX_BOARD_PORT="$port16c" bash "$OPSX_ROOT/herdr-board/scripts/open-board.sh" 2>&1)"; assert_eq "$?" 0 "空 pid 的舊版鎖要接手: $out"
case "$out" in *"opsx 看板：http://127.0.0.1:$port16c/"*) ;; *) fail "接手舊版鎖後要起 server 並印網址：$out";; esac
[ -d "$lockd" ] && fail "接手的舊版鎖用完要刪掉"
kill "$(/bin/cat "$OPSX_STATE_DIR/board-$port16c.pid")"; rm -f "$OPSX_STATE_DIR/board-$port16c.pid"
# 拆掉一個空 pid 舊鎖後，重搶時別支剛 mkdir 還沒寫 pid：第二段空 pid 也要等滿寬限，不立刻拆（D29）
# 假 mkdir 在舊鎖拆掉後第一次被叫時替「別支」建鎖、回失敗，0.5 秒後才寫進活的 pid
live16d="$(sleep 120 >/dev/null 2>&1 & echo $!)"; echo "$live16d" > "$FX/kill-live16d.pid"
mkdir -p "$FX/latemkdir"
cat > "$FX/latemkdir/mkdir" <<SH
#!/usr/bin/env bash
if [ "\$1" = "$lockd" ] && [ ! -e "$FX/latemkdir/done" ] && [ ! -d "$lockd" ]; then
  /bin/mkdir "$lockd"; : > "$FX/latemkdir/done"
  ( sleep 0.5; printf '%s\n' "$live16d" > "$lockd/pid" ) >/dev/null 2>&1 &
  exit 1
fi
exec /bin/mkdir "\$@"
SH
chmod +x "$FX/latemkdir/mkdir"
mkdir "$lockd"
port16d="$(free_port)"
err="$(PATH="$FX/latemkdir:$PATH" OPSX_BOARD_PORT="$port16d" bash "$OPSX_ROOT/herdr-board/scripts/open-board.sh" 2>&1 >/dev/null)"; rc=$?
[ ! -f "$OPSX_STATE_DIR/board-$port16d.pid" ] || kill "$(/bin/cat "$OPSX_STATE_DIR/board-$port16d.pid")"
assert_eq "$rc" 1 "拆舊鎖後別支剛搶到、還沒寫 pid 的鎖不該立刻拆: $err"
case "$err" in *"被 pid $live16d 拿著"*) ;; *) fail "stderr 要寫出別支的 pid ${live16d}：$err";; esac
assert_eq "$(/bin/cat "$lockd/pid" 2>/dev/null)" "$live16d" "別支的新鎖要留著"
kill "$live16d"; rm -f "$lockd/pid"; rmdir "$lockd"
# 兩支同時判死同一個持有者：這支重讀 pid 確認後、拆鎖前，另一支已拆掉舊鎖並建好自己的新鎖寫進活的 pid，這支不能拆掉它（D23）
# 假 cat 在第二次讀鎖的 pid（拆前重讀）印出死掉的 pid 之後，替「另一支」換成新鎖
live16e="$(sleep 120 >/dev/null 2>&1 & echo $!)"; echo "$live16e" > "$FX/kill-live16e.pid"
mkdir -p "$FX/racecat"
cat > "$FX/racecat/cat" <<SH
#!/usr/bin/env bash
if [ "\$1" = "$lockd/pid" ] && [ ! -e "$FX/racecat/done" ]; then
  if [ -e "$FX/racecat/first" ]; then
    /bin/cat "\$1"; /bin/rm -f "\$1"; /bin/rmdir "$lockd"; /bin/mkdir "$lockd"; printf '%s\n' "$live16e" > "\$1"; : > "$FX/racecat/done"; exit 0
  fi
  : > "$FX/racecat/first"
fi
exec /bin/cat "\$@"
SH
chmod +x "$FX/racecat/cat"
dead16e="$(sleep 0 >/dev/null 2>&1 & echo $!)"; sleep 0.2
mkdir "$lockd"; printf '%s\n' "$dead16e" > "$lockd/pid"
port16e="$(free_port)"
err="$(PATH="$FX/racecat:$PATH" OPSX_BOARD_PORT="$port16e" bash "$OPSX_ROOT/herdr-board/scripts/open-board.sh" 2>&1 >/dev/null)"; rc=$?
[ ! -f "$OPSX_STATE_DIR/board-$port16e.pid" ] || kill "$(/bin/cat "$OPSX_STATE_DIR/board-$port16e.pid")"
assert_eq "$rc" 1 "另一支已接手時不該拆掉它的新鎖: $err"
case "$err" in *"被 pid $live16e 拿著"*) ;; *) fail "stderr 要寫出另一支的 pid ${live16e}：$err";; esac
assert_eq "$(/bin/cat "$lockd/pid" 2>/dev/null)" "$live16e" "另一支的新鎖要留著"
kill "$live16e"; rm -f "$lockd/pid"; rmdir "$lockd"
# --- 啟動慢的 server（7 秒才回 healthz）：兩支 open-board 同時跑，不互殺、只起一支 ---
slow="$FX/slowroot"; mkdir -p "$slow/herdr-board/scripts"
cp "$OPSX_ROOT/herdr-board/scripts/open-board.sh" "$OPSX_ROOT/herdr-board/scripts/health.py" "$slow/herdr-board/scripts/"
cat > "$slow/herdr-board/server.py" <<PY
import os, sys, time
time.sleep(7)
os.execv(sys.executable, [sys.executable, "-I", "$OPSX_ROOT/herdr-board/server.py", *sys.argv[1:]])
PY
port17="$(free_port)"; n17="$(listening)"
OPSX_BOARD_PORT="$port17" bash "$slow/herdr-board/scripts/open-board.sh" >"$FX/slow1.out" 2>&1 & s1=$!
OPSX_BOARD_PORT="$port17" bash "$slow/herdr-board/scripts/open-board.sh" >"$FX/slow2.out" 2>&1 & s2=$!
wait "$s1"; rc1=$?; wait "$s2"; rc2=$?
assert_eq "$rc1 $rc2" "0 0" "啟動慢時兩支都要成功: $(cat "$FX/slow1.out" "$FX/slow2.out")"
assert_grep "opsx 看板：http://127.0.0.1:$port17/" "$FX/slow1.out"
assert_grep "opsx 看板：http://127.0.0.1:$port17/" "$FX/slow2.out"
assert_eq "$(listening)" "$((n17 + 1))" "啟動慢時只該起一支 server"
kill "$(cat "$OPSX_STATE_DIR/board-$port17.pid")"; rm -f "$OPSX_STATE_DIR/board-$port17.pid"

# --- init --global 做 herdr plugin link（herdr 在 PATH 上才做；已掛就不再 link）---
out="$(opsx init --global 2>&1)"; assert_eq "$?" 0 "init --global: $out"
assert_grep "^plugin link $OPSX_ROOT\$" "$OPSX_FAKE_LOG"
printf '[{"plugin_id":"opsx-board"}]\n' > "$FX/plugin-list.json"; export OPSX_TEST_HERDR_PLUGINS="$FX/plugin-list.json"; : > "$OPSX_FAKE_LOG"
out="$(opsx init --global 2>&1)"; assert_eq "$?" 0; echo "$out" | grep -q '已掛' || fail "已掛要說已掛: $out
log: $(cat "$OPSX_FAKE_LOG")"; assert_not_grep '^plugin link' "$OPSX_FAKE_LOG"
echo ok
