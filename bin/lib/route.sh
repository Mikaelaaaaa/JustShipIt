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
