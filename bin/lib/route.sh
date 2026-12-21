#!/usr/bin/env bash
# 一張卡的話送給哪個 herdr agent。dispatch.json 該卡的 herdr_name，沒有這個欄位就是 slug（舊條目）。
# 代管卡（有 via）沒有自己的 agent，話送到協調它的 pane；prompt 要帶 slug，pane 才知道轉給哪個 subagent。
# merge / answer / stop 共用。specs/opsx-chain/spec.md「送話給 herdr_name」。

# 印 "<herdr 名>\t<via>"，via 沒有時是空字串
card_route() { # <repo> <slug>
  OPSX_KEY="$1/$2" OPSX_SLUG="$2" "$OPSX_PY" -I - "$OPSX_STATE_DIR/dispatch.json" <<'PY'
import json, os, sys
try:
    d = json.load(open(sys.argv[1]))
except FileNotFoundError:
    d = {}
e = d.get(os.environ["OPSX_KEY"]) or {}
print("%s\t%s" % (e.get("herdr_name") or os.environ["OPSX_SLUG"], e.get("via") or ""))
PY
}

# 卡的 pane 現在怎樣，印 "<live|gone|none>\t<模式>\t<agent>\t<kind>"；停掉的條目印停之前的模式。
# none 是沒派過。herdr 讀不到時算 live：送話失敗會說原因，當成 gone 會在活著的 pane 旁邊再開一個
card_pane() { # <repo> <slug>
  local agents; agents="$(runtime_list 2>/dev/null)" || agents=""
  printf '%s' "$agents" | OPSX_KEY="$1/$2" OPSX_LIB="$OPSX_ROOT/bin/lib" "$OPSX_PY" -I -c '
import json, os, sys
sys.path.insert(0, os.environ["OPSX_LIB"]); import jsonfile
e = jsonfile.load(sys.argv[1]).get(os.environ["OPSX_KEY"])
if not e:
    print("none\t\t\t"); sys.exit()
mode = e["mode"]
closed = mode == "stopped" or e.get("reaped_at") or e.get("pane_closed_at")
try:
    panes = [a.get("pane_id") for a in json.load(sys.stdin)["result"]["agents"]]
except (json.JSONDecodeError, KeyError, TypeError):
    panes = None
live = not closed and (panes is None or e.get("pane") in panes)
if mode == "stopped":
    mode = e.get("stopped_mode") or "autopilot"
print("\t".join(["live" if live else "gone", "interactive" if mode == "interactive" else "autopilot", e.get("agent") or "claude", e.get("kind") or ""]))
' "$OPSX_STATE_DIR/dispatch.json"
}

# pane 不在的卡重新派，沿用原本的 agent、模式與 kind。多的參數照交給 dispatch
card_reopen() { # <top> <repo> <slug> <模式> <agent> <kind> [dispatch 的參數…]
  local top="$1" repo="$2" slug="$3" mode="$4" agent="$5" kind="$6"; shift 6
  # 只標條目，不跑 opsx stop：收掉的 pane id 可能已經發給別的 pane，關下去會關錯
  OPSX_KEY="$repo/$slug" OPSX_AT="$(now_iso)" OPSX_LIB="$OPSX_ROOT/bin/lib" "$OPSX_PY" -I - "$OPSX_STATE_DIR/dispatch.json" <<'PY' || return 1
import os, sys
sys.path.insert(0, os.environ["OPSX_LIB"]); import jsonfile
def put(d):
    e = d[os.environ["OPSX_KEY"]]
    if e["mode"] != "stopped":
        e.update(stopped_mode=e["mode"], stopped_by="coordinate", mode="stopped", drive_pid=None, stopped_at=os.environ["OPSX_AT"])
jsonfile.update(sys.argv[1], put)
PY
  bash "$OPSX_ROOT/bin/opsx" dispatch "$slug" --repo "$top" --agent "$agent" --mode "$mode" ${kind:+--kind "$kind"} "$@"
}

# 讓卡從 <stage> 繼續：pane 在就送下一站，不在就重新派，沒派過的只說下一站
card_continue() { # <top> <repo> <slug> <stage>
  local state mode agent kind route
  IFS=$'\t' read -r state mode agent kind <<< "$(card_pane "$2" "$3")"
  case "$state" in
    none) say "$3 沒派過，接著跑 /opsx-workflow:$4 $3，或 opsx dispatch $3" ;;
    gone) card_reopen "$1" "$2" "$3" "$mode" "$agent" "$kind" ;;
    live)
      route="$(card_route "$2" "$3")" || return 1
      runtime_prompt "$2/$3" "/opsx-workflow:$4 $3" nowait >/dev/null || return 1
      # 代管卡沒有自己的 drive；單卡的 drive 停在等使用者審時收工了，現在補
      if [ "$mode" = autopilot ] && [ -z "${route#*$'\t'}" ]; then bash "$OPSX_ROOT/bin/opsx" drive "$3" --repo "$1" --bg || return 1; fi ;;
    *) warn "讀不懂 $2/$3 的 pane 狀態"; return 1 ;;
  esac
}

# dispatch.json 的 drive_pid 在 drive 被 SIGKILL 或重開機後會留著，pid 之後可能被別的行程重用，所以 kill 前要確認它是這張卡的 drive。
# 回 0：是這張卡的 drive；1：pid 不在；2：活著但不是或讀不到命令列（命令列放在 DRIVE_PID_CMD）。比對規則在 drivepid.py
drive_pid_state() { # <pid> <repo> <slug>
  local out
  out="$("$OPSX_PY" -I "$OPSX_ROOT/bin/lib/drivepid.py" "$1" "$2" "$3")" || die "drive_pid_state: drivepid.py 跑不起來（pid $1）"
  DRIVE_PID_CMD="${out#*$'\t'}"
  case "${out%%$'\t'*}" in
    mine) return 0 ;;
    gone) return 1 ;;
    unknown) DRIVE_PID_CMD="（ps 讀不到）"; return 2 ;;
    *) return 2 ;;
  esac
}

# 續接後父卡那筆留著當紀錄（handed_to），它的 pane 已經歸子卡。印「<handed_at>\t<子卡以、相連>」，沒交接印空行
card_handed() { # <repo> <slug>
  OPSX_KEY="$1/$2" "$OPSX_PY" -I - "$OPSX_STATE_DIR/dispatch.json" <<'PY'
import json, os, sys
try:
    d = json.load(open(sys.argv[1]))
except FileNotFoundError:
    d = {}
e = d.get(os.environ["OPSX_KEY"]) or {}
print("%s\t%s" % (e.get("handed_at") or "", "、".join(e["handed_to"])) if e.get("handed_to") else "")
PY
}

# 對已交接的卡下 merge / relaunch / stop 會打到子卡的 agent，所以拒絕；answer / note 只寫檔不送話，不走這裡
refuse_if_handed() { # <repo> <slug> <command name>
  local handed; handed="$(card_handed "$1" "$2")" || exit 2
  [ -z "$handed" ] || die "$3: $1/$2 已經在 ${handed%%$'\t'*} 交接給 ${handed#*$'\t'}，它的 pane 現在歸子卡；對子卡下指令"
}
