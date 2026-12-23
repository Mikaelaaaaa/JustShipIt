#!/usr/bin/env bash
# opsx relaunch <slug> [--repo <top>]：pane 裡的 claude 丟了 dispatch 給的參數（herdr 還原 pane、手動 resume）時，
# /exit 後用 dispatch 同一套參數 --resume 原 session（原 session 不確定是目前帳號開的就開新 session），再送回目前那一站。主殼 relaunch-cmd D1–D5。
# 失敗一律大聲報、pane 留著給人看；不改走 stop 加 dispatch，那會開新 session、丟掉原本的 context。

# shellcheck source=/dev/null
source "$OPSX_ROOT/bin/lib/route.sh"
# shellcheck source=/dev/null
source "$OPSX_ROOT/bin/lib/launch.sh"

opsx_relaunch() {
  local slug="" top=""
  while [ $# -gt 0 ]; do
    case "$1" in
      --repo) top="$2"; shift 2 ;;
      --*) die "relaunch: 不認得的選項 $1" ;;
      *) [ -z "$slug" ] && slug="$1" || die "relaunch: 多餘的參數 $1"; shift ;;
    esac
  done
  [ -n "$slug" ] || die "relaunch: 要給 slug"
  [ -n "$top" ] || top="$(git_toplevel)"
  [ -n "$top" ] || die "relaunch: 不在 git repo 裡，或給 --repo"
  top="$(cd "$top" && pwd -P)"
  local repo; repo="$(basename "$top")"
  command -v herdr >/dev/null || die "relaunch: 找不到 herdr"
  refuse_if_handed "$repo" "$slug" relaunch

  # 成員卡（via @<feature>）與 fan-out 子卡（via <父卡>）沒有自己的 agent：重開代管它的 pane，對它代管的每張卡送話。
  # 代管會巢狀（fan-out 的子卡合併後自己再 fan-out，孫卡 via 子卡、herdr 名與 pane 仍是最上層那張），
  # 所以沿 via 走到沒有 via 的根條目：key、參數、鎖都用根條目；成員是走得到這個根、沒停、沒交接的所有條目。
  # fan-out 時父卡已經歸檔，所以不要求根卡的目錄
  local route name via key="$repo/$slug" members="" tree
  route="$(card_route "$repo" "$slug")" || die "relaunch: 讀不懂 dispatch.json"
  name="${route%%$'\t'*}"; via="${route#*$'\t'}"
  if [ -n "$via" ]; then
    tree="$(OPSX_REPO="$repo" OPSX_SLUG="$slug" OPSX_LIB="$OPSX_ROOT/bin/lib" "$OPSX_PY" -I - "$OPSX_STATE_DIR/dispatch.json" <<'PY'
import os, sys
sys.path.insert(0, os.environ["OPSX_LIB"]); import jsonfile
d = jsonfile.load(sys.argv[1]); repo = os.environ["OPSX_REPO"]
def root(slug):
    path = []
    while True:
        via = (d.get("%s/%s" % (repo, slug)) or {}).get("via")
        if not via:
            return slug
        if slug in path:
            sys.exit("relaunch: dispatch.json 的 via 繞成一圈：%s" % "、".join(path + [slug]))
        path.append(slug)
        slug = via
top = root(os.environ["OPSX_SLUG"])
members = [k.split("/", 1)[1] for k, v in d.items()
           if k.startswith(repo + "/") and v.get("via") and v.get("mode") != "stopped" and not v.get("handed_to")
           and root(k.split("/", 1)[1]) == top]
if not members:
    sys.exit("relaunch: %s/%s 代管的卡都 stopped 或交接了，沒有要送的那一站" % (repo, top))
print(top)
print("\n".join(members))
PY
)" || exit 2
    key="$repo/${tree%%$'\n'*}"; members="${tree#*$'\n'}"
  fi
  local entry pane model mode drive_pid
  entry="$(OPSX_KEY="$key" OPSX_ASKED="$repo/$slug" OPSX_LIB="$OPSX_ROOT/bin/lib" "$OPSX_PY" -I - "$OPSX_STATE_DIR/dispatch.json" <<'PY'
import os, sys
sys.path.insert(0, os.environ["OPSX_LIB"]); import jsonfile
d = jsonfile.load(sys.argv[1]); key = os.environ["OPSX_KEY"]; asked = os.environ["OPSX_ASKED"]
e = d.get(key)
if e is None:
    sys.exit("relaunch: %s 沒派過（dispatch.json 沒有 %s）" % (asked, key))
if e.get("mode") == "stopped":
    sys.exit("relaunch: %s 已經 stopped，pane 不在了；要重開用 opsx dispatch" % key)
# 沒記 agent 的舊條目是 claude（同 coordinate）
if "agent" in e and e["agent"] != "claude":
    sys.exit("relaunch: 只支援 claude，%s 記的 agent 是 %s" % (key, e["agent"]))
missing = [k for k in ("pane", "model", "mode") if not e.get(k)]
if missing:
    sys.exit("relaunch: %s 缺 %s，組不出 dispatch 的啟動參數" % (key, "、".join(missing)))
print("\t".join([e["pane"], e["model"], e["mode"], str(e.get("drive_pid") or "")]))
PY
)" || exit 2
  IFS=$'\t' read -r pane model mode drive_pid <<< "$entry"

  # session id 只在 claude 還活著時拿得到（/exit 之後就沒了），而且 agent list 只能用 pane_id 對
  local agents sid
  agents="$(runtime_list 2>&1)" || die "relaunch: herdr agent list 失敗：$agents"
  sid="$(OPSX_AGENTS="$agents" OPSX_PANE="$pane" "$OPSX_PY" -I - <<'PY'
import json, os, sys
pane = os.environ["OPSX_PANE"]
try:
    agents = json.loads(os.environ["OPSX_AGENTS"])["result"]["agents"]
except (json.JSONDecodeError, KeyError, TypeError) as e:
    sys.exit("relaunch: herdr agent list 讀不懂（%s）" % e)
hit = [a for a in agents if a.get("pane_id") == pane]
if not hit:
    sys.exit("relaunch: herdr agent list 裡沒有 pane %s 的 agent，拿不到 session id；到 pane 看" % pane)
status = hit[0].get("agent_status")
if status not in ("idle", "blocked", "done"):
    sys.exit("relaunch: pane %s 的 agent 是 %s，只對 idle、blocked 或 done 動手" % (pane, status))
session = hit[0].get("agent_session")
if not session or not session.get("value"):
    sys.exit("relaunch: pane %s 的 agent 沒有 agent_session，拿不到 session id" % pane)
print(session["value"])
PY
)" || exit 2

  # 送哪一站先算好：算不出來就在送鍵之前停。單卡送 /<stage> <slug>；代管的卡照 send_to_session 的格式，每張沒停的一句
  local d="$top/openspec/changes/$slug" m stage prompts=()
  [ -d "$d" ] || die "relaunch: 沒有這張卡：$d"
  [ -n "$via" ] || members="$slug"
  for m in $members; do
    if [ ! -d "$top/openspec/changes/$m" ]; then
      # session 自己 /archive 的成員條目不會被標 stopped，略過；不在也沒歸檔才停，否則 stage_name 印 explore，等於對它送 /explore
      if card_archived "$top" "$m"; then continue; fi
      die "relaunch: $key 代管的 $repo/$m 沒有卡目錄、也不在 archive/，dispatch.json 還記著它沒停"
    fi
    stage="$(stage_name "$top" "$m")"
    st_sendable_stage "$top" "$m" "$stage" || die "relaunch: $repo/$m 現在的階段是 ${stage:-（算不出來）}，沒有可送的那一站"
    if [ -z "$via" ]; then prompts+=("/opsx-workflow:$stage $m"); else prompts+=("[$m] /opsx-workflow:$stage $m"); fi
  done
  [ "${#prompts[@]}" -gt 0 ] || die "relaunch: $key 代管的卡都已歸檔，沒有要送的那一站"

  # 參數也在送鍵、kill drive 之前組好：寫 settings 失敗（例如 grants.toml 壞了）時 set -e 在這裡就停
  launch_args claude "$model" "$mode" "$repo" "$name" "$top"
  local -a args=("${LAUNCH_ARGS[@]}")

  # 別的帳號開的 session 用 --resume 會停在「這個對話屬於另一個帳號」畫面：只有確定是同一個帳號才接回，其餘開新 session，送的那一站照樣由卡片檔案算
  local -a resume=()
  local how
  case "$("$OPSX_PY" -I "$OPSX_ROOT/bin/lib/account.py" compare "$OPSX_STATE_DIR/dispatch.json" "$key")" in
    same) resume=(--resume "$sid"); how="接回 session ${sid}" ;;
    other) how="session ${sid} 是另一個帳號開的，開新 session" ;;
    *) how="判斷不出帳號（session ${sid}），開新 session" ;;
  esac

  # 標記從這裡到結束都在；die 也會經過 EXIT
  relaunch_mark "$key" set
  trap "relaunch_mark $(printf '%q' "$key") clear" EXIT

  # drive 在 claude 退出的空窗收到 agent_not_found 會叫 coordinate，coordinate 就把 pane 收掉重派：/exit 前先停它
  if [ -n "$drive_pid" ]; then
    local state=0; drive_pid_state "$drive_pid" "$repo" "$slug" || state=$?
    case "$state" in
      0) kill -USR1 "$drive_pid" || die "relaunch: drive pid $drive_pid kill 不掉，沒送任何鍵"
         say "relaunch: drive pid $drive_pid 已 kill" ;;
      2) say "relaunch: pid $drive_pid 還活著但不是 $slug 的 drive（${DRIVE_PID_CMD}），不 kill" ;;
    esac
  fi
  [ -z "$drive_pid" ] || relaunch_mark "$key" "unset-drive:$drive_pid"

  local out
  # $key 的條目就是上面讀出 $pane 的那一筆，/exit 送到的是同一個 pane
  out="$(runtime_close "$key" exit 2>&1 >/dev/null)" || relaunch_fail "$d" "$key" "$pane" "送 /exit 失敗：$out"

  # /exit 後 shell 還沒回到提示字元（agent_pane_busy）、herdr 還沒放掉名字（agent_name_taken）都重試，共用一個計數；
  # 失敗時不關 tab：那是原本的 pane。dispatch 的 name_taken 是真有人占著，所以這裡不共用 runtime_open
  local try=1
  until out="$(herdr agent start "$name" --kind claude --pane "$pane" -- ${resume[@]+"${resume[@]}"} "${args[@]}" 2>&1)"; do
    case "$out" in
      *agent_pane_busy*|*agent_name_taken*) if [ "$try" -lt 6 ]; then try=$((try + 1)); sleep "${OPSX_DISPATCH_RETRY_SLEEP:-1}"; continue; fi ;;
    esac
    relaunch_fail "$d" "$key" "$pane" "herdr agent start 失敗（第 ${try} 次）：$out"
  done
  # 新 pane 讀的是剛寫的 settings，answer 記下的待 relaunch（MCP 授權）已經補上
  relaunch_mark "$repo/$slug" clear-pending
  # 新 session 是目前帳號開的：條目記成它，下一次 relaunch 才接得回
  [ "${#resume[@]}" -gt 0 ] || relaunch_mark "$key" set-account
  local p
  for p in "${prompts[@]}"; do
    out="$(runtime_prompt "$key" "$p" nowait 2>&1)" || relaunch_fail "$d" "$key" "$pane" "herdr agent prompt「${p}」失敗：$out"
  done
  log_row "$d" 你 已指派 "relaunch：pane ${pane} ${how}，送 ${prompts[*]}" "claude · ${mode} · ${model}"
  say "relaunch: $repo/$slug → pane $pane ${how}，送 ${prompts[*]}"

  # 跟 dispatch 一樣：代管多張卡的 pane 不起 drive；pid 由 drive 自己登記
  if [ -z "$via" ] && [ "$mode" = autopilot ]; then
    local drivelog="$OPSX_STATE_DIR/drive-$repo-$slug.log"
    [ ! -L "$drivelog" ] || relaunch_fail "$d" "$key" "$pane" "refuse to write through symlink: ${drivelog}（pane 已接回，drive 沒起）"
    ( trap '' HUP; exec bash "$OPSX_ROOT/bin/opsx" drive "$slug" --repo "$top" ) < /dev/null >> "$drivelog" 2>&1 &
    say "relaunch: drive 跑起來了（pid $!），log 在 $drivelog"
  fi
}

# 送鍵之後的失敗：pane 可能停在 shell 或半開的 claude，印畫面給人接手、卡上記一列，pane 不關
relaunch_fail() { # <card dir> <卡片身分> <pane（只給訊息用）> <原因>
  local screen
  # pane 已壞時讀畫面會失敗，當成沒輸出，不讓診斷蓋掉原本的錯誤
  screen="$(runtime_read "$2" 2>/dev/null | tail -20)" || screen=""
  [ -n "${screen//[[:space:]]/}" ] || screen="pane 沒有任何輸出"
  log_row "$1" 你 已指派 "relaunch 失敗：$4" "pane $3"
  die "relaunch: $4
pane $3 留著沒關，到 pane 手動處理。pane 畫面（最後 20 行）：
${screen}"
}

# <repo/slug、repo/@feature 或 repo/<父卡>> set|clear|clear-pending|set-account|unset-drive:<pid>：寫或清 dispatch.json 條目的 relaunching_at；clear-pending 清 answer 記的 relaunch_pending；
# set-account 把條目的 account 換成目前帳號，讀不到就拿掉；
# set 兼當鎖：十分鐘內已有標記就拒絕（同一個 pane 的兩次 relaunch 會交錯送鍵），更舊的當成被 kill 的 relaunch 留下的殘留。
# unset-drive 清掉被停的 drive 的 pid：drive 的 USR1 trap 自己會清，這裡不等它結束就先清，pid 已經換人就不動
relaunch_mark() {
  OPSX_KEY="$1" OPSX_OP="$2" OPSX_AT="$(now_iso)" OPSX_LIB="$OPSX_ROOT/bin/lib" "$OPSX_PY" -I - "$OPSX_STATE_DIR/dispatch.json" <<'PY'
import datetime, os, sys
sys.path.insert(0, os.environ["OPSX_LIB"]); import jsonfile
def put(d):
    e = d[os.environ["OPSX_KEY"]]
    op = os.environ["OPSX_OP"]
    if op == "set":
        prev = e.get("relaunching_at")
        at = datetime.datetime.fromisoformat(os.environ["OPSX_AT"])
        if prev and at - datetime.datetime.fromisoformat(prev) < datetime.timedelta(minutes=10):
            sys.exit("relaunch: %s 已經有一個 relaunch 在跑（%s 起），沒送任何鍵；十分鐘後標記還在就是殘留，可以再跑" % (os.environ["OPSX_KEY"], prev))
        e["relaunching_at"] = os.environ["OPSX_AT"]
    elif op == "clear":
        e.pop("relaunching_at", None)
    elif op == "clear-pending":
        e.pop("relaunch_pending", None)
    elif op == "set-account":
        import account
        now = account.current()
        if now:
            e["account"] = now
        else:
            e.pop("account", None)
    elif op.startswith("unset-drive:"):
        if str(e.get("drive_pid")) == op.split(":", 1)[1]:
            e["drive_pid"] = None
    else:
        sys.exit("relaunch_mark: 不認得的操作 %s" % op)
jsonfile.update(sys.argv[1], put)
PY
}
