#!/usr/bin/env bash
# opsx test-record add|verdict：測試執行紀錄的寫入與判定。解析、指紋、受保護位置、判定全在 testrecord.py，這裡只收參數、找卡資料夾。
#   add [--source hook|answer] --card <卡> --repo <指令跑的目錄> --cmd <指令>   輸出從 stdin；不是測試指令或認不得輸出時退出 3、不寫
#   verdict <卡> --repo <目錄> [<檔>…]   每檔一行 <檔><TAB>green|red|missing<TAB><原因>；全綠才退出 0
# 卡是 slug，子殼是 <主>--<子>；卡資料夾照 st_card_dir。

opsx_test-record() {
  local verb="${1:-}" card="" dir="" cmd="" cmd_set=0 source=hook top d
  local files=()
  case "$verb" in add|verdict) shift ;; *) die "test-record: 用法 opsx test-record add|verdict …（見 opsx help）" ;; esac
  while [ $# -gt 0 ]; do
    case "$1" in
      --repo) [ $# -ge 2 ] || die "test-record: --repo 要接路徑"; dir="$2"; shift 2 ;;
      --card) [ "$verb" = add ] && [ $# -ge 2 ] || die "test-record: --card 只給 add，且要接卡名"; card="$2"; shift 2 ;;
      --cmd) [ "$verb" = add ] && [ $# -ge 2 ] || die "test-record: --cmd 只給 add，且要接指令"; cmd="$2"; cmd_set=1; shift 2 ;;
      --source) [ "$verb" = add ] && [ $# -ge 2 ] || die "test-record: --source 只給 add，且要接 hook 或 answer"; source="$2"; shift 2 ;;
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
  "$OPSX_PY" -I "$OPSX_ROOT/bin/lib/testrecord.py" add "$top" "$dir" "$card" "$d" "$source" "$cmd"
}
