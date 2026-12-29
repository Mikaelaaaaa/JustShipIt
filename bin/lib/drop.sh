#!/usr/bin/env bash
# opsx drop <slug> [--repo <path>] -- <理由>：捨棄一張卡，理由必填單行。
# 給 repo：.openspec.yaml 寫 outcome: declined、inbox.md 尾端加 ## 捨棄理由、decisions.tsv 記一行，再 openspec archive。
#   收件卡沒有 explore.md，所以 archive 要的「不做」就寫在 ## 捨棄理由。還派著（dispatch.json 有、不是 stopped）的卡要先停止，派在當前 pane 的除外。
# 不給 repo：對象是待分類 <state>/unfiled/<slug>.md，移到 unfiled/dropped/，不刪，誤按還找得回來；
#   附件資料夾 unfiled/<slug>/ 一起移成 dropped/ 裡跟 .md 同名的資料夾。
# specs/board-actions「捨棄」。

opsx_drop() {
  local slug="" top="" reason=""
  while [ $# -gt 0 ]; do
    case "$1" in
      --repo) top="$2"; shift 2 ;;
      --) shift; reason="$*"; break ;;
      -*) die "drop: 不認得的選項 $1" ;;
      *) [ -z "$slug" ] || die "drop: 用法 opsx drop <slug> [--repo <path>] -- <理由>"; slug="$1"; shift ;;
    esac
  done
  [ -n "$slug" ] || die "drop: 用法 opsx drop <slug> [--repo <path>] -- <理由>"
  [[ "$slug" =~ ^[a-z][a-z0-9_-]{0,31}$ ]] || die "drop: slug 不合格：$slug"
  single_line "$reason"
  reason="$(printf '%s' "$reason" | sed -E 's/^[[:space:]]+//; s/[[:space:]]+$//')"

  if [ -z "$top" ]; then
    local src="$OPSX_STATE_DIR/unfiled/$slug.md"
    [ -f "$src" ] || die "drop: 待分類裡沒有 ${slug}（${src}）"
    local dropped="$OPSX_STATE_DIR/unfiled/dropped" dest="$slug" n=1
    mkdir -p "$dropped"
    while [ -e "$dropped/$dest.md" ] || [ -e "$dropped/$dest" ]; do n=$((n+1)); dest="$slug-$n"; done
    printf '\n## 捨棄理由\n\n%s\n' "$reason" >> "$src"
    mv -n "$src" "$dropped/$dest.md"
    [ ! -d "$OPSX_STATE_DIR/unfiled/$slug" ] || mv -n "$OPSX_STATE_DIR/unfiled/$slug" "$dropped/$dest"
    say "drop: 待分類 $slug 移到 unfiled/dropped/$dest.md"
    return
  fi

  top="$(opsx_repo_top "$top")"
  local repo d; repo="$(basename "$top")"; d="$top/openspec/changes/$slug"
  [ -d "$d" ] || die "drop: 沒有這張卡：$d"
  closing_ready drop "$top" "$slug"
  # 併入的項目只活在這張卡的 inbox.md：歸檔之後 split-out 找不到，等於跟著一起丟掉。舊卡可能沒有 inbox.md。
  local ids=""
  [ ! -f "$d/inbox.md" ] || ids="$("$OPSX_PY" -I "$OPSX_ROOT/bin/lib/inboxmerge.py" ids "$d")" || die "drop: 讀不了 $d/inbox.md 的併入段（上面是原因）"
  [ -z "$ids" ] || die "drop: $repo/$slug 還有併入的項目（${ids//$'\n'/ }），先用 opsx split-out $slug <id> 拆出來再捨棄"

  # 預檢之後才併進來的段，只有卡鎖內的重查擋得住；鎖要到 archive 結束才放，等鎖的 opsx merge-card 才會報併不進而不是跟著歸檔
  local rc=0 left
  closing_argv "$top" "$slug" "捨棄：$reason" declined
  "$OPSX_PY" -I "$OPSX_ROOT/bin/lib/inboxmerge.py" drop "$d" "$reason" -- "${CLOSING_ARGV[@]}" || rc=$?
  case "$rc" in
    0) ;;
    3)
      left="$(closing_left "$top" "$slug")"
      [ -n "$left" ] || die "drop: 記 decisions.tsv 或 openspec archive $slug 失敗，或歸檔後卡還在（上面是原因）；$d 已還原成捨棄前的樣子"
      die "drop: openspec archive $slug 沒把卡搬走（上面是原因）；drop 寫的 .openspec.yaml、inbox.md、decisions.tsv 已還原，但歸檔區留有副本；歸檔指令可能已刪掉卡目錄裡的其他檔，先把 $d 缺的檔從副本搬回來，再手動刪副本，不刪的話今天再捨棄會撞名：${left}" ;;
    4)
      closing_done drop "$repo" "$slug"
      die "drop: $repo/$slug 已捨棄並歸檔，但 workplan 沒拿掉它（上面是原因）；手動把它的 PR 與別張卡 depends-on 裡的它刪掉，不然依賴它的卡會一直等" ;;
    *) die "drop: 沒有捨棄 $repo/${slug}（上面是原因）" ;;
  esac
  closing_done drop "$repo" "$slug"
  say "drop: $repo/$slug 已捨棄並歸檔"
}

# ---- 收掉一張卡（捨棄、併到別張）共用：closing_ready 預檢、closing_argv 歸檔指令、closing_left 失敗時留下的副本、closing_done 收尾 ----

closing_ready() { # <指令名> <top> <slug>：還派著、或今天歸檔會撞名就 die；設 CLOSING_SELF（派在當前 pane）與 CLOSING_HAD（原有的同名歸檔）
  local cmd="$1" top="$2" slug="$3" repo; repo="$(basename "$2")"
  local f="$OPSX_STATE_DIR/dispatch.json" mode=""
  [ -f "$f" ] && mode="$(OPSX_KEY="$repo/$slug" "$OPSX_PY" -I -c 'import json,os,sys;e=json.load(open(sys.argv[1])).get(os.environ["OPSX_KEY"]);print("" if e is None else e.get("mode") or "running")' "$f")"
  # 例外：卡派在當前 pane（explore 判重複、merge-card 併掉自己）。opsx stop 會關掉自己的 pane，所以放行，
  # 歸檔後條目才標 stopped、pane 不關，由 reap 收。已交接的母卡（handed_to）與代管的子卡（via）的 pane 屬於別的卡或 session，不算自己。
  # slug 已驗過以小寫字母開頭，key 不會是 @ session
  CLOSING_SELF=""
  if [ -n "$mode" ] && [ "$mode" != stopped ]; then
    [ -n "${HERDR_PANE_ID:-}" ] && [ "$(OPSX_KEY="$repo/$slug" "$OPSX_PY" -I -c 'import json,os,sys;e=json.load(open(sys.argv[1]))[os.environ["OPSX_KEY"]];print("" if e.get("handed_to") or e.get("via") else e.get("pane") or "")' "$f")" = "$HERDR_PANE_ID" ] \
      || die "$cmd: $repo/$slug 還派著（${mode}），先在板上按停止或 opsx stop $slug"
    CLOSING_SELF=1
  fi
  # openspec archive 撞到同名目錄會拒絕，那時理由已經寫進卡；所以先查。
  # openspec 用 UTC 日期命名歸檔目錄（new Date().toISOString()），這裡也取 UTC 日期，不用本地日期，也不用可被換掉的 date 指令
  local arch
  arch="$top/openspec/changes/archive/$("$OPSX_PY" -I -c 'import datetime; print(datetime.datetime.now(datetime.timezone.utc).date())')-$slug"
  [ ! -e "$arch" ] || die "$cmd: 已有同名歸檔 ${arch}，openspec archive 會撞名；$repo/$slug 沒有改動"
  # 歸檔指令複製後刪除中途失敗時會在 archive/ 留下副本；記下原有的，失敗時才分得出哪些是這次留下的
  CLOSING_HAD="$(closing_archives "$top" "$slug")"
}

closing_archives() { # <top> <slug>：這個卡名的歸檔目錄，一行一個
  local a
  for a in "$1"/openspec/changes/archive/[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]-"$2"; do [ ! -e "$a" ] || printf '%s\n' "$a"; done
}

closing_argv() { # <top> <slug> <decisions.tsv 的文字> <證據>：設 CLOSING_ARGV，先記一列再歸檔
  # 「你」的列由 opsx 自己寫：opsx log 子命令拒收這個 who，所以直接呼叫 log_row
  CLOSING_ARGV=(bash -c 'source "$1/bin/lib/common.sh" && source "$1/bin/lib/python.sh" && opsx_python_load && source "$1/bin/lib/log.sh" && log_row "$4/openspec/changes/$2" 你 已決定 "$3" "$5" && cd "$4" && openspec archive "$2" --yes --skip-specs >&2'
    opsx-close "$OPSX_ROOT" "$2" "$3" "$1" "$4")
}

closing_left() { # <top> <slug>：closing_ready 之後才出現的同名歸檔，空白分隔
  local a left=""
  while IFS= read -r a; do
    [ -z "$a" ] || [[ $'\n'"$CLOSING_HAD"$'\n' == *$'\n'"$a"$'\n'* ]] || left="$left $a"
  done <<< "$(closing_archives "$1" "$2")"
  printf '%s' "${left# }"
}

closing_done() { # <指令名> <repo> <slug>：派在當前 pane 的卡標 stopped
  local cmd="$1" repo="$2" slug="$3" f="$OPSX_STATE_DIR/dispatch.json"
  if [ -n "$CLOSING_SELF" ]; then
    # stopped_by 不記 coordinate：那是 coordinate 會重派的停法
    OPSX_KEY="$repo/$slug" OPSX_AT="$(now_iso)" OPSX_LIB="$OPSX_ROOT/bin/lib" "$OPSX_PY" -I - "$f" <<'PY' || die "$cmd: $repo/$slug 已歸檔，但 dispatch.json 沒標成 stopped（上面是原因）；pane 照舊由 reap 收"
import os, sys
sys.path.insert(0, os.environ["OPSX_LIB"]); import authz, jsonfile
def put(d):
    e = d[os.environ["OPSX_KEY"]]
    e["stopped_mode"] = e["mode"]; e["stopped_by"] = "self"
    e["mode"] = "stopped"; e["drive_pid"] = None; e["stopped_at"] = os.environ["OPSX_AT"]
jsonfile.update(sys.argv[1], put)
authz.stop_mode(os.path.dirname(sys.argv[1]), os.environ["OPSX_KEY"])
PY
  fi
}
