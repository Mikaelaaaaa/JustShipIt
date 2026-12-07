#!/usr/bin/env bash
# herdr action open-board：起看板 server（已在跑就不重起）+ 開瀏覽器帶 token。herdr-board 5.1、specs/board-plugin。
#   server：python3 herdr-board/server.py --port ${OPSX_BOARD_PORT}（預設 8791），pid 在 $OPSX_STATE_DIR/board-<port>.pid（每個 port 一份），log 在 board.log
#   token：server 第一次啟動寫 $OPSX_STATE_DIR/board-token；拼進 URL，頁面讀一次存 sessionStorage 後抹掉
#   用法：open-board.sh [<repo>/<slug>]，給了就在同一個 fragment 加 card=，網頁開頁後展開那張卡
#   瀏覽器：預設 open / xdg-open；OPSX_BOARD_BROWSER=orca 才開 Orca 內建瀏覽器分頁
set -euo pipefail
card="${1:-}"
# 參數錯不起 server，所以先驗
# slug 照 collect 列出的目錄名收，不套 herdr agent 名的 32 字上限；兩段都會經 quote 編碼
if [ -n "$card" ] && ! [[ "$card" =~ ^[^/]+/[^/]+$ ]]; then
  echo "opsx board: 參數要是 <repo>/<slug>，收到 [$card]" >&2; exit 1
fi
browser="${OPSX_BOARD_BROWSER:-}"
if [ -n "$browser" ] && [ "$browser" != orca ]; then
  echo "opsx board: OPSX_BOARD_BROWSER 只收 orca 或不設，收到 [$browser]" >&2; exit 1
fi
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
state="${OPSX_STATE_DIR:-$HOME/.local/state/opsx}"
port="${OPSX_BOARD_PORT:-8791}"
url="http://127.0.0.1:${port}/"
mkdir -p "$state"
pidfile="$state/board-${port}.pid"; logfile="$state/board.log"

health() { # 本 port healthz 的判讀：pid、legacy、noanswer 或空字串，見 health.py
  python3 -I "$root/herdr-board/scripts/health.py" "${url}healthz"
}

fail_log() { # fail_log <訊息>：起 server 這段的失敗都退出 1，附 board.log 尾巴
  echo "opsx board: $1，看 ${logfile}" >&2; tail -n 20 "$logfile" >&2 || true; exit 1
}

noanswer_exit() { # 有人在聽卻不回 healthz：可能是卡住的自家 server，跟 opsx stop --board 一樣不 kill、pid 檔留著
  [ -z "$pid" ] || echo "opsx board: healthz 沒回應，沒有 kill pid ${pid}，pid 檔留著" >&2
  fail_log "server 起不來（port ${port} 有程式在聽但 healthz 沒回應）"
}

alive() { # 回 healthz 的是 pidfile 那支、token 指紋跟 board-token 檔一致（token 被刪或換過就重起，不然新 tab 永遠 401）
  local pid; pid="$(cat "$pidfile" 2>/dev/null || true)"
  [ -n "$pid" ] && [ -s "$state/board-token" ] && [ "$(python3 -I "$root/herdr-board/scripts/health.py" "${url}healthz" "$state/board-token")" = "$pid" ]
}

open_with() { # open_with <opener>：沒有 GUI session 的 macOS、無頭 Linux 開不了；server 已起好，留著給使用者照網址開
  local rc=0
  "$1" "$open_url" || rc=$?
  [ "$rc" -eq 0 ] || { echo "opsx board: $1 開不了瀏覽器（退出碼 ${rc}），自己開 $open_url" >&2; exit 1; }
}

# 等鎖要比拿著鎖的人停舊 server 加等新 server 的 healthz 還久，不然它還在正常起 server 時這邊就逾時了
stop_wait=5; health_wait=10; lock_wait=$((stop_wait + health_wait + 5)); empty_grace=2
# 兩個 workspace 同時按 open-board：只有一個能進啟動段（mkdir 是原子的）；另一個等它起好
lock="$state/board.lock"
lock_deadline=$((SECONDS + lock_wait)); empty_since=""
until mkdir "$lock" 2>/dev/null; do
  if [ "$SECONDS" -ge "$lock_deadline" ]; then
    holder="$(cat "$lock/pid" 2>/dev/null || true)"
    # 空 pid 可能是別人剛 mkdir 還沒寫 pid：先回去重搶，同一段空了 empty_grace 秒仍是空才當舊版留下的鎖。
    # 每段空 pid 各自計時：讀到非空 pid 或拆完一個鎖就歸零
    if [ -z "$holder" ]; then
      empty_since="${empty_since:-$SECONDS}"
      if [ $((SECONDS - empty_since)) -lt "$empty_grace" ]; then sleep 0.1; continue; fi
    fi
    empty_since=""
    if [ -n "$holder" ] && kill -0 "$holder" 2>/dev/null; then
      echo "opsx board: 啟動鎖 ${lock} 被 pid ${holder} 拿著，${lock_wait} 秒還沒放，等它結束再開一次" >&2; exit 1
    fi
    # 持有者已經不在（沒寫 pid 的是舊版留下的鎖）：拆掉再搶一次。
    # 判死到拆鎖之間別人可能已接手並寫進自己的 pid，鎖裡的 pid 不再是判死的那個就不拆，回頭重新判斷新持有者
    [ "$(cat "$lock/pid" 2>/dev/null || true)" = "$holder" ] || continue
    # 整個目錄改名是原子的，兩支同時接手只有一支改得到。改到的若已是別支剛建的新鎖（pid 不是判死的那個），改回去重新判斷
    stale="$lock.stale.$$"
    mv "$lock" "$stale" 2>/dev/null || continue
    if [ "$(cat "$stale/pid" 2>/dev/null || true)" != "$holder" ]; then
      mv "$stale" "$lock" || { echo "opsx board: 接手啟動鎖時改到別支的新鎖，改不回 ${lock}，留在 ${stale}" >&2; exit 1; }
      continue
    fi
    rm -f "$stale/pid"
    rmdir "$stale" || { echo "opsx board: 接手啟動鎖失敗，${stale} 刪不掉" >&2; exit 1; }
    continue
  fi
  sleep 0.1
done
trap 'rm -f "$lock/pid"; rmdir "$lock" 2>/dev/null' EXIT
printf '%s\n' "$$" > "$lock/pid"
if ! alive; then
  # 下面的判斷都用這一次的答案，前後才不會矛盾
  other="$(health)"
  # 舊版 server 不論 pidfile 記的是不是它都不停
  if [ "$other" = legacy ]; then
    echo "opsx board: port ${port} 上是不回 pid 的舊版 opsx server，先停掉它：kill \$(lsof -tiTCP:${port} -sTCP:LISTEN)，再開一次" >&2; exit 1
  fi
  # pidfile 的 pid 只在 healthz 回的就是它時才是自己的 server（下面停 port 上的 opsx server 那步會停它）；不是就不 kill，pid 可能被別的程式重用
  pid="$(cat "$pidfile" 2>/dev/null || true)"
  [ "$other" != noanswer ] || noanswer_exit
  [ -z "$pid" ] || [ "$other" = "$pid" ] || echo "opsx board: pid $pid 不是本 port 的看板 server，沒有 kill" >&2
  # port 上的 opsx server（pidfile 記的，或沒記到的別支）：停掉它，新 server 才綁得到 port、token 也跟檔案一致
  rm -f "$pidfile"
  if [[ "$other" =~ ^[0-9]+$ ]]; then kill "$other" || fail_log "停不掉 port ${port} 上的 opsx server（pid ${other}）"; fi
  stop_deadline=$((SECONDS + stop_wait))
  until [ -z "$(health)" ] || [ "$SECONDS" -ge "$stop_deadline" ]; do sleep 0.1; done
  [ -z "$(health)" ] || fail_log "port ${port} 上的 opsx server ${stop_wait} 秒內沒停"
  ( trap '' HUP; exec python3 -I "$root/herdr-board/server.py" --port "$port" --state "$state" ) </dev/null >>"$logfile" 2>&1 &
  new=$!
  printf '%s\n' "$new" > "$pidfile"
  health_deadline=$((SECONDS + health_wait))
  until [ "$(health)" = "$new" ]; do
    kill -0 "$new" 2>/dev/null || { rm -f "$pidfile"; fail_log "server 起不來"; }
    [ "$SECONDS" -lt "$health_deadline" ] || fail_log "server ${health_wait} 秒內沒回應"
    sleep 0.1
  done
fi

token="$(cat "$state/board-token" 2>/dev/null || true)"
frag=()   # fragment 不進 server log、不進 Referer
[ -n "$token" ] && frag+=("token=${token}")
[ -n "$card" ] && frag+=("card=$(python3 -I -c 'import sys, urllib.parse; print(urllib.parse.quote(sys.argv[1], safe="/"))' "$card")")
open_url="$url"; [ ${#frag[@]} -gt 0 ] && open_url="${url}#$(IFS='&'; printf '%s' "${frag[*]}")"

orca_fail() { # orca_fail <步驟> <orca stdout>：不退回系統瀏覽器，免得看板開在使用者沒在看的地方
  echo "opsx board: orca $1 失敗，沒有改用系統瀏覽器" >&2
  [ -n "$2" ] && printf '%s\n' "$2" >&2
  cat "$orca_err" >&2; rm -f "$orca_err"; exit 1
}
# 預設系統瀏覽器：herdr server 的環境可能帶著過期的 ORCA_TERMINAL_HANDLE，不能拿它判斷使用者在不在 Orca。
# tab create 不收 --focus，要拿 browserPageId 再 tab switch
if [ "$browser" = orca ]; then
  orca_err="$(mktemp "${TMPDIR:-/tmp}/opsx-orca-tab.XXXXXX")"
  # Orca 的 Electron 殼成功時也在 stderr 印 codesign 雜訊，JSON 只從 stdout 讀
  created="$(orca tab create --url "$open_url" --json 2>"$orca_err")" || orca_fail "tab create" "$created"
  page="$(python3 -I -c '
import json, sys
raw = sys.argv[1]
try:
    d = json.loads(raw)
except json.JSONDecodeError:
    sys.exit("orca tab create 的輸出不是 JSON，拿不到 result.browserPageId")
result = d["result"] if isinstance(d, dict) and "result" in d else None
if not isinstance(result, dict) or "browserPageId" not in result:
    sys.exit("orca tab create 回的 JSON 沒有 result.browserPageId")
page = result["browserPageId"]
if not isinstance(page, str) or not page:
    sys.exit(f"orca tab create 回的 result.browserPageId 不是非空字串：{page!r}")
print(page)
' "$created")" || orca_fail "tab create" "$created"
  switched="$(orca tab switch --page "$page" --focus 2>"$orca_err")" || orca_fail "tab switch" "$switched"
  rm -f "$orca_err"
elif command -v open >/dev/null 2>&1; then open_with open
elif command -v xdg-open >/dev/null 2>&1; then open_with xdg-open
else echo "opsx board: 沒有 open 或 xdg-open，自己開 $open_url" >&2; exit 1; fi
echo "opsx 看板：${url}（server pid $(cat "$pidfile")，log ${logfile}）"
