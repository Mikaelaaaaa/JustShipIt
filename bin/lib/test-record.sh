#!/usr/bin/env bash
# opsx test-record add|gate|verdict：測試執行紀錄的寫入與判定。解析、指紋、受保護位置、判定全在 testrecord.py，這裡只收參數、找卡資料夾。
#   add [--source hook|answer] --card <卡> --repo <指令跑的目錄> --cmd <指令>   輸出從 stdin；不是測試指令或認不得輸出時退出 3、不寫
#       [--failed]   指令以非 0 結束：這次的檔都不算綠
#       [--gate <標題> --opened-at <時間>]   現在的內容跟開那個 gate 時不同就退出 4、不寫
#   gate <gates.md 絕對路徑>   開著的 needs: run gate 各記一次卡 worktree 當下的指紋，記過的不動；找不到 worktree 退出 1
#   verdict <卡> --repo <目錄> [<檔>…]   每檔一行 <檔><TAB>green|red|missing<TAB><原因>；全綠才退出 0
# 卡是 slug，子殼是 <主>--<子>；卡資料夾照 st_card_dir。

test_record_gate() { # <gates.md>
  local f="$1" top rest card wt
  case "$f" in /*/openspec/changes/*/gates.md) ;; *) die "test-record: gate 要接 openspec/changes/<卡>/gates.md 的絕對路徑，拿到 $f" ;; esac
  [ -f "$f" ] || die "test-record: $f 不存在"
  top="${f%%/openspec/changes/*}"; rest="${f#"$top"/openspec/changes/}"; card="${rest%/gates.md}"; card="${card/\/subs\//--}"
  wt="$(st_card_worktree "$top" "$card")" || die "test-record: 找不到 $card 的 worktree，沒記下開 gate 時的內容"
  "$OPSX_PY" -I "$OPSX_ROOT/bin/lib/testrecord.py" gate "$top" "$wt" "$card" "$f"
}

opsx_test-record() {
  local verb="${1:-}" card="" dir="" cmd="" cmd_set=0 source=hook gate="" opened_at="" outcome=ok top d
  local files=()
  case "$verb" in
    add|verdict) shift ;;
    gate) [ $# -eq 2 ] || die "test-record: 用法 opsx test-record gate <gates.md>"; test_record_gate "$2"; return ;;
    *) die "test-record: 用法 opsx test-record add|gate|verdict …（見 opsx help）" ;;
  esac
  while [ $# -gt 0 ]; do
    case "$1" in
      --repo) [ $# -ge 2 ] || die "test-record: --repo 要接路徑"; dir="$2"; shift 2 ;;
      --card) [ "$verb" = add ] && [ $# -ge 2 ] || die "test-record: --card 只給 add，且要接卡名"; card="$2"; shift 2 ;;
      --cmd) [ "$verb" = add ] && [ $# -ge 2 ] || die "test-record: --cmd 只給 add，且要接指令"; cmd="$2"; cmd_set=1; shift 2 ;;
      --source) [ "$verb" = add ] && [ $# -ge 2 ] || die "test-record: --source 只給 add，且要接 hook 或 answer"; source="$2"; shift 2 ;;
      --gate) [ "$verb" = add ] && [ $# -ge 2 ] || die "test-record: --gate 只給 add，且要接 gate 標題"; gate="$2"; shift 2 ;;
      --opened-at) [ "$verb" = add ] && [ $# -ge 2 ] || die "test-record: --opened-at 只給 add，且要接時間"; opened_at="$2"; shift 2 ;;
      --failed) [ "$verb" = add ] || die "test-record: --failed 只給 add"; outcome=failed; shift ;;
      -*) die "test-record: 不認得的選項 $1" ;;
      *)
        [ "$verb" = verdict ] || die "test-record: 多餘的參數 $1"
        if [ -z "$card" ]; then card="$1"; else files+=("$1"); fi
        shift ;;
    esac
  done
  [ -n "$card" ] || die "test-record: 沒給卡名"
  [ -n "$dir" ] || die "test-record: 沒給 --repo <目錄>"
  [ -d "$dir" ] || die "test-record: --repo $dir 不是目錄"
  top="$(cd "$dir" && git_toplevel)"
  [ -n "$top" ] || die "test-record: $dir 不在 git repo 裡"
  if [ "$verb" = verdict ]; then
    "$OPSX_PY" -I "$OPSX_ROOT/bin/lib/testrecord.py" verdict "$top" "$dir" "$card" "${files[@]+"${files[@]}"}"
    return
  fi
  [ "$cmd_set" = 1 ] || die "test-record: add 沒給 --cmd <指令>"
  d="$(st_card_dir "$top" "$card")"
  [ -d "$d" ] || die "test-record: 卡資料夾 $d 不存在"
  "$OPSX_PY" -I "$OPSX_ROOT/bin/lib/testrecord.py" add "$top" "$dir" "$card" "$d" "$source" "$cmd" "$gate" "$opened_at" "$outcome"
}
