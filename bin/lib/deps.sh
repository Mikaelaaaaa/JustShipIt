#!/usr/bin/env bash
# opsx deps <slug> [--repo <top>]：唯讀。卡的每個 workplan 依賴印一行 <名字><TAB>merged|archived|open，
# 跟 coordinate 判斷可不可派用同一份清單與同一個判斷（chain.py card_deps、dep_state）。apply 開工前照它決定要不要 merge main。

opsx_deps() {
  local slug="" top=""
  while [ $# -gt 0 ]; do
    case "$1" in
      --repo) [ $# -ge 2 ] || die "deps: --repo 要接路徑"; top="$2"; shift 2 ;;
      -*) die "deps: 不認得的選項 $1" ;;
      *) [ -z "$slug" ] && slug="$1" || die "deps: 多餘的參數 $1"; shift ;;
    esac
  done
  [ -n "$slug" ] || die "deps: 用法 opsx deps <slug> [--repo <path>]"
  [ -n "$top" ] || top="$(git_toplevel)"
  [ -n "$top" ] || die "deps: 不在 git repo 裡，或給 --repo"
  [ -d "$top/openspec/changes/$slug" ] || die "deps: $top/openspec/changes/$slug 不存在"
  "$OPSX_PY" -I "$OPSX_ROOT/bin/lib/chain.py" card-deps "$top" "$slug"
}
