#!/usr/bin/env bash
# 測試共用：fixture repo、斷言。source 它。
set -u
: "${OPSX_ROOT:?OPSX_ROOT 未設}"
TMP_BASE="${TMPDIR:-/tmp}"
FX="$(mktemp -d "${TMP_BASE%/}/opsx-test.XXXXXX")"
export OPSX_STATE_DIR="$FX/state"
# 「這個 repo 永遠」的授權只從受保護位置讀（bin/lib/authz.py grants_path）
PGRANTS="$FX/state-protected/grants.toml"; mkdir -p -m 700 "$FX/state-protected"
export OPSX_BIN_DIR="$FX/bin"
# collect 與 timeline 預設掃 $HOME/code/*；測試背景起的 coordinate 不能讀到真的卡與真的 MR 網址
export OPSX_CODE_ROOT="$FX/code"; mkdir -p "$OPSX_CODE_ROOT"
unset OPSX_CARD              # dispatch 的 agent 帶著它跑測試；opsx new 會因此把每張卡當成 agent 開的
export HERDR_ENV=""          # status.sh 的 pane metadata 鏡像認它；collect 不看它
# 測試裡永遠不碰真 herdr：PATH 最前放一支一定失敗的；要成功的測試自己 use_fakes herdr（放得更前）
mkdir -p "$FX/failbin"; printf '#!/usr/bin/env bash\necho "herdr: test isolation, no real herdr" >&2\nexit 1\n' > "$FX/failbin/herdr"; chmod +x "$FX/failbin/herdr"
# orca 同理：opsx init 會 orca repo add，真的 orca 會把 fixture repo 登記進使用者的 Orca。要成功的測試 use_fakes orca
printf '#!/usr/bin/env bash\necho "orca: test isolation, no real orca" >&2\nexit 1\n' > "$FX/failbin/orca"; chmod +x "$FX/failbin/orca"
# 每個測試的 nohup 都是假的、一律失敗：agent 沙盒 pane 裡的真 nohup 就是這樣，產品程式不能靠它起背景程序
printf '#!/usr/bin/env bash\nexec bash "%s/tests/fakes/nohup" "$@"\n' "$OPSX_ROOT" > "$FX/failbin/nohup"; chmod +x "$FX/failbin/nohup"
export OPSX_NONINTERACTIVE=1 # init 不問問題
export OPSX_SUBMIT_SLEEP=0   # 送話給卡之後讀輸入框前不等（bin/lib/submit.py）
export TZ=Asia/Taipei
# init --global 會裝 launchd job：測試永遠不寫真的 ~/Library/LaunchAgents、不叫真的 launchctl。
# 預設當成沒有 launchctl（略過）；要測安裝的檔案自己 use_fakes launchctl 再設 OPSX_LAUNCHCTL=launchctl。
export OPSX_LAUNCH_AGENTS_DIR="$FX/LaunchAgents"
export OPSX_LAUNCHCTL="$FX/no-launchctl"
# init 會改使用者層 Claude Code settings：測試永遠指到 fixture，不碰真的 settings.json。
export CLAUDE_CONFIG_DIR="$FX/claude-config"
trap 'rm -rf "$FX"' EXIT
# opsx init --global 會寫的 python 路徑；opsx 和 hooks 沒有它就不跑
mkdir -p "$OPSX_STATE_DIR"; python3 -I -c 'import sys; print(sys.executable)' > "$OPSX_STATE_DIR/python"
# 測試 helper 自己叫的 python3 也走那一支，不經 pyenv shim（每次多 250 ms 左右，一個檔幾十次）
PATH="$FX/failbin:$(dirname "$(cat "$OPSX_STATE_DIR/python")"):$PATH"; export PATH

fail() { echo "ASSERT FAIL: $*" >&2; exit 1; }
assert_eq() { [ "$1" = "$2" ] || fail "expected [$2] got [$1]${3:+ — $3}"; }
assert_file() { [ -f "$1" ] || fail "missing file $1"; }
assert_no_file() { [ ! -e "$1" ] || fail "should not exist: $1"; }
assert_grep() { grep -q -- "$1" "$2" || fail "'$1' not in $2:
$(cat "$2")"; }
assert_not_grep() { ! grep -q -- "$1" "$2" || fail "'$1' should not be in $2"; }
assert_rc() { local want=$1; shift; "$@" >/dev/null 2>&1; local got=$?; [ $got -eq $want ] || fail "rc $got != $want: $*"; }
# 把 tests/fakes/<name> 放上 PATH（透過可執行的 shim，沙盒不准 chmod plugin 目錄）：use_fakes herdr glab gh
use_fakes() {
  mkdir -p "$FX/fakebin"
  local f; for f in "$@"; do printf '#!/usr/bin/env bash\nexec bash "%s/tests/fakes/%s" "$@"\n' "$OPSX_ROOT" "$f" > "$FX/fakebin/$f"; chmod +x "$FX/fakebin/$f"; done
  export PATH="$FX/fakebin:$PATH"
}
# 假 claude -p（tests/fakes/claude-oneshot）放上 PATH，狀態在 $OPSX_FAKE_CLAUDE_DIR。
# 預設帶 hold 檔：coordinate 起的一次性一直「在跑」，不會在背景改 gates.md 或發通知；要看結果的測試自己刪 hold
use_fake_oneshot() {
  mkdir -p "$FX/oneshotbin" "$FX/claude-oneshot"
  printf '#!/usr/bin/env bash\nexec bash "%s/tests/fakes/claude-oneshot" "$@"\n' "$OPSX_ROOT" > "$FX/oneshotbin/claude"; chmod +x "$FX/oneshotbin/claude"
  export PATH="$FX/oneshotbin:$PATH" OPSX_FAKE_CLAUDE_DIR="$FX/claude-oneshot"
  : > "$OPSX_FAKE_CLAUDE_DIR/hold"
}
# 假 sandbox-exec（coordinate 代跑包在它裡面，design D16）：參數記一行到 $FX/sbx.calls（-p 的 profile 字串記成 <profile>，
# 其他參數照原樣記，好讓測試看得出有人改回 -f）。-p 的字串存檔：預檢（後面接 /usr/bin/true）存到 $FX/sbx.profile.pre，
# 其餘存到 $FX/sbx.profile，分開存測試才比得出兩次是不是同一份。拿掉前兩個參數照跑後面的指令。
# 真的 sandbox-exec 在測試的沙盒裡起不來（巢狀沙盒，exit 71）。
# $FX/sbx-fail 存在時照真的 sandbox-exec 拒收 profile 那樣印錯、exit 65，不跑後面的指令
use_fake_sandbox() {
  mkdir -p "$FX/sbxbin"
  cat > "$FX/sbxbin/sandbox-exec" <<EOF
#!/usr/bin/env bash
if [ "\$1" = -p ]; then printf -- '-p <profile> %s\n' "\${*:3}" >> "$FX/sbx.calls"; else printf '%s\n' "\$*" >> "$FX/sbx.calls"; fi
if [ -f "$FX/sbx-fail" ]; then echo "sandbox-exec: invalid profile" >&2; exit 65; fi
if [ "\$1" = -p ] && [ "\$3" = /usr/bin/true ]; then printf '%s' "\$2" > "$FX/sbx.profile.pre"; elif [ "\$1" = -p ]; then printf '%s' "\$2" > "$FX/sbx.profile"; fi
shift 2
exec "\$@"
EOF
  chmod +x "$FX/sbxbin/sandbox-exec"
  export OPSX_SANDBOX_EXEC="$FX/sbxbin/sandbox-exec"
}
# 假 herdr 的 $OPSX_FAKE_LOG 把參數接成一行，分不出參數邊界。這支放在它前面，另外把每次呼叫的參數用 \x1f 分隔
# 記進 $OPSX_FAKE_LOG.sep，再交給假 herdr。要比對「argv 逐字相同」的測試在 use_fakes herdr 之後呼叫。
use_herdr_argv_log() {
  mkdir -p "$FX/argvbin"
  cat > "$FX/argvbin/herdr" <<'EOF'
#!/usr/bin/env bash
( IFS=$'\x1f'; printf '%s\n' "$*" ) >> "$OPSX_FAKE_LOG.sep"
exec bash "$OPSX_ROOT/tests/fakes/herdr" "$@"
EOF
  chmod +x "$FX/argvbin/herdr"
  export PATH="$FX/argvbin:$PATH"
}
# 背景起 tests/fake_channel.py，等它寫出連線檔：fake_channel <連線檔> <log> <mode 檔>。連線檔要放在 $FX 底下，$FX 清掉它就退出
fake_channel() {
  "$(cat "$OPSX_STATE_DIR/python")" -I "$OPSX_ROOT/tests/fake_channel.py" "$1" "$2" "$3" > /dev/null 2>&1 &
  local n=0; until [ -f "$1" ] || [ "$n" -ge 200 ]; do sleep 0.05; n=$((n + 1)); done
  [ -f "$1" ] || fail "fake channel 沒起來"
}
# pane 監看（bin/lib/panewatch.py）直接連 herdr socket，不經 PATH 上的 herdr：指到不存在的路徑，測試裡起的 watcher 連不上就結束
export HERDR_SOCKET_PATH="$FX/no-herdr.sock"
# 預設當成已有 watcher 在跑：背景程序拿著 pane-watch.lock，coordinate、opsx lead 就不在每個測試起 watcher、往 coordinator.log 寫斷線行。
# 要測起 watcher 的測試先 release_pane_watch。$FX 清掉它就退出。
# 包在子 shell 裡起，holder 就不是測試 shell 的子程序：測試裡裸的 wait 會等每個背景子程序，等不到 $FX 清掉
hold_pane_watch() {
  ( "$(cat "$OPSX_STATE_DIR/python")" -I -c 'import fcntl, os, sys, time
f = open(sys.argv[1], "a")
fcntl.flock(f, fcntl.LOCK_EX)
print("held", os.getpid(), flush=True)
while os.path.isdir(sys.argv[2]):
    time.sleep(1)' "$OPSX_STATE_DIR/pane-watch.lock" "$FX" > "$FX/pane-watch-holder" 2>&1 & )
  local n=0; until grep -q '^held ' "$FX/pane-watch-holder" 2>/dev/null || [ "$n" -ge 200 ]; do sleep 0.05; n=$((n + 1)); done
  grep -q '^held ' "$FX/pane-watch-holder" || fail "pane-watch.lock 沒拿到"
  PANE_WATCH_HOLDER="$(awk '/^held / { print $2 }' "$FX/pane-watch-holder")"
}
# 不是子程序不能 wait：送 TERM 後等它真的結束、鎖放掉
release_pane_watch() {
  kill "$PANE_WATCH_HOLDER"
  local n=0; while kill -0 "$PANE_WATCH_HOLDER" 2>/dev/null && [ "$n" -lt 200 ]; do sleep 0.05; n=$((n + 1)); done
  ! kill -0 "$PANE_WATCH_HOLDER" 2>/dev/null || fail "pane-watch holder 沒結束"
}
hold_pane_watch

# hold_gates_lock <gates.md> <秒> [answer]：另一個行程拿著 <gates.md>.lock <秒> 秒再放；帶 answer 時照 opsx answer 的順序，
# 拿到鎖就讀、放鎖前把讀到的第一個 status: open 改成 answered 整份寫回，這段時間別人在鎖外寫的會被蓋掉。
# 帶 answer-on-wait 時不靠計時：等到另一個行程打開鎖檔（已過了鎖外的讀、正在等鎖）才作答放鎖，<秒> 是最多等多久，
# 等不到就在 $FX/gates-holder 印 no-waiter。
# 拿到鎖才回；跟 hold_pane_watch 一樣不當測試 shell 的子程序。等它放鎖用 wait_gates_lock
hold_gates_lock() {
  rm -f "$FX/gates-holder"
  ( "$(cat "$OPSX_STATE_DIR/python")" -I -c 'import fcntl, os, re, subprocess, sys, time
sys.path.insert(0, sys.argv[1]); import safefile
path, secs, act = sys.argv[2], float(sys.argv[3]), sys.argv[4]
lock = safefile.open_lock(path + ".lock")
fcntl.flock(lock, fcntl.LOCK_EX)
src = open(path, encoding="utf-8").read() if act.startswith("answer") else ""
print("held", os.getpid(), flush=True)
if act == "answer-on-wait":
    deadline = time.monotonic() + secs
    while set(subprocess.run(["lsof", "-t", path + ".lock"], capture_output=True, text=True).stdout.split()) <= {str(os.getpid())}:
        if time.monotonic() >= deadline:
            print("no-waiter", flush=True)
            break
        time.sleep(0.05)
else:
    time.sleep(secs)
if act.startswith("answer"):
    safefile.write_atomic(path, re.sub(r"(?m)^status: open$", "status: answered\nanswer: 使用者答的", src, count=1))' \
      "$OPSX_ROOT/bin/lib" "$1" "$2" "${3:-}" > "$FX/gates-holder" 2>&1 & )
  local n=0; until grep -q '^held ' "$FX/gates-holder" 2>/dev/null || [ "$n" -ge 200 ]; do sleep 0.05; n=$((n + 1)); done
  grep -q '^held ' "$FX/gates-holder" || fail "gates.md.lock 沒拿到：$(cat "$FX/gates-holder")"
  GATES_HOLDER="$(awk '/^held / { print $2 }' "$FX/gates-holder")"
}
# 反例用：持有者拿著很久，斷言完就收掉，不靠計時（機器忙時寫入者光是起 python 就可能超過持有的秒數）
release_gates_lock() { kill "$GATES_HOLDER" 2>/dev/null; wait_gates_lock; }
wait_gates_lock() {
  local n=0; while kill -0 "$GATES_HOLDER" 2>/dev/null && [ "$n" -lt 400 ]; do sleep 0.05; n=$((n + 1)); done
  ! kill -0 "$GATES_HOLDER" 2>/dev/null || fail "gates.md.lock 的持有者沒結束"
}

# 建一個有 .git 的 fixture repo，可選 remote
mk_repo() { # mk_repo <name> [remote-url]
  local d="$FX/$1"; mkdir -p "$d"; git -C "$d" init -q .
  git -C "$d" config user.email t@t; git -C "$d" config user.name t
  git -C "$d" commit -q --allow-empty -m init
  [ -n "${2:-}" ] && git -C "$d" remote add origin "$2"
  true
  ( cd "$d" && pwd -P )   # /tmp 在 macOS 是 /private/tmp 的 symlink，統一用實體路徑比
}
assert_dir() { [ -d "$1" ] || fail "missing dir $1"; }
# 等背景 drive 寫出「跑滿 N 輪」：wait_drive <repo> <slug> [<次數，每次 0.1 秒，預設 300>]。
# drive 從別的出口結束時不會寫這行，所以逾時的訊息附上 log 全文，看得出它停在哪
wait_drive() {
  local f="$OPSX_STATE_DIR/drive-$1-$2.log" max="${3:-300}" n=0
  until grep -q '跑滿 [01] 輪' "$f" 2>/dev/null; do
    n=$((n+1))
    [ $n -lt "$max" ] || fail "drive 沒在背景起來：$f
$(cat "$f" 2>/dev/null || echo '（log 不存在）')"
    sleep 0.1
  done
}
# 建一個 branch 對到卡的 repo：feat/<slug>/mikaela + openspec/changes/<slug>/
mk_change() { # mk_change <repo-dir> <slug>
  mkdir -p "$1/openspec/changes/$2"
  printf 'schema: opsx\ncreated: 2026-11-05\n' > "$1/openspec/changes/$2/.openspec.yaml"
  git -C "$1" checkout -q -b "feat/$2/mikaela" 2>/dev/null || git -C "$1" checkout -q "feat/$2/mikaela"
}
# 卡的 tasks.md 列的每個測試檔寫一筆綠紀錄，給要讓卡算「測試綠」的 fixture 用。
# 它代替一次真的測試執行，fixture repo 裡沒有那些測試檔，所以不經 opsx test-record add（add 會擋不存在的檔），
# 直接用 testrecord.py 的寫入口接一筆跟 hook 寫的同格式的紀錄。
# 紀錄綁在當下的工作樹指紋上，所以 openspec/ 照真的 opsx repo 排除；之後改 openspec/ 以外的檔，紀錄就不算了。
# 第三個參數給 FAIL 就寫紅紀錄：同一個檔最新的那筆算數，紅蓋掉先前的綠
green_records() { # green_records <repo-dir> <slug> [PASS|FAIL]
  local r="$1" slug="$2" result="${3:-PASS}" d py files
  grep -qx 'openspec/' "$r/.git/info/exclude" || printf 'openspec/\n' >> "$r/.git/info/exclude"
  case "$slug" in *--*) d="$r/openspec/changes/${slug%%--*}/subs/${slug#*--}" ;; *) d="$r/openspec/changes/$slug" ;; esac
  py="$(cat "$OPSX_STATE_DIR/python")"
  files="$("$py" -I "$OPSX_ROOT/bin/lib/taskfiles.py" "$d/tasks.md" all)"
  [ -n "$files" ] || return 0
  "$py" -I -c '
import os, sys
sys.path.insert(0, sys.argv[1])
import testrecord as t
cwd, card, result = sys.argv[2:5]
# 紀錄放在主 checkout 名下，跟 opsx test-record 的 git_toplevel 同一套：git common dir 的上一層
top = os.path.realpath(os.path.dirname(t.git(cwd, "rev-parse", "--path-format=absolute", "--git-common-dir").decode("utf-8").strip()))
# tests/run.sh 的紀錄裡 <名>.test.sh 只記 <名>
keys = [f.rsplit("/", 1)[-1][:-len(".test.sh")] if f.endswith(".test.sh") else f for f in sys.argv[5:]]
c = {"passed": 0, "skipped": 0, "failed": 1} if result == "FAIL" else {"passed": 1, "skipped": 0, "failed": 0}
totals = {k: v * len(keys) for k, v in c.items()}
rec = {"at": t.now_iso(), "source": "hook", "cmd": "bash tests/run.sh", "fingerprint": t.fingerprint(t.worktree_top(cwd)),
       "files": {k: dict(c) for k in keys}, "totals": totals}
t.append_record(t.store_path(top, card), rec)' "$OPSX_ROOT/bin/lib" "$r" "$slug" "$result" $files \
    || fail "green_records: $slug 的綠紀錄寫不進去"
}
# 使用者審過這張卡的 MR：卡有自己的分支，report.md 的 MR 網址後面接 審過（分支的 HEAD）與 審後（MR head）兩行。repo 的 .git 可以是空目錄
fx_approve() { # fx_approve <repo-dir> <slug> <審後的 sha>
  local sha r="$1/openspec/changes/$2/report.md"
  [ -f "$1/.git/HEAD" ] || { git -C "$1" init -q . && git -C "$1" -c user.email=t@t -c user.name=t commit -q --allow-empty -m init; } || fail "fx_approve: 建不了 $1"
  git -C "$1" rev-parse -q --verify "refs/heads/feat/$2/mikaela" >/dev/null || git -C "$1" branch "feat/$2/mikaela"
  sha="$(git -C "$1" rev-parse "feat/$2/mikaela")"
  perl -pi -e "s{^(\\S*\\s?https?://\\S+/(?:merge_requests|pull)/\\d+.*)\$}{\$1\n審過：$sha 2026-11-10T13:00:00+08:00\n審後：$3 · 沒變}" "$r"
  grep -q "^審過：$sha" "$r" || fail "fx_approve: $r 沒有 MR 網址"
}
# 跑過 opsx init 的 fixture repo：openspec/ 加 opsx schema，openspec new change --schema opsx 能用
mk_opsx_repo() { # mk_opsx_repo <name>
  local d; d="$(mk_repo "$1")"
  ( cd "$d" && openspec init --tools none "$d" >/dev/null 2>&1 )
  ( source "$OPSX_ROOT/bin/lib/common.sh"; source "$OPSX_ROOT/bin/lib/python.sh"; opsx_python_load; source "$OPSX_ROOT/bin/lib/init.sh"; install_schema "$d" >/dev/null 2>&1 ) || fail "mk_opsx_repo: schema 裝不起來"
  printf '%s' "$d"
}
